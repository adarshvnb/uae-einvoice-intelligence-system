"""UAE e-invoice (PINT AE / UBL 2.1) parser and 3-way matcher.

Stdlib only. Usage: python3 einvoice_parser.py sample_einvoice.xml
Parses UBL XML, fuzzy-maps supplier item names to master items (difflib),
runs PO vs GRN vs invoice matching with tolerance auto-approval, checks
duplicates, and generates a WhatsApp alert message.
"""
import difflib
import hashlib
import json
import re
import sys
import xml.etree.ElementTree as ET

NS = {
    "cbc": "urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2",
    "cac": "urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2",
}

# Generic master data (mirrors sample_data.sql)
MASTER_ITEMS = [
    {"item_id": 1, "item_code": "ITM001", "item_name": "Fresh Milk 1L", "barcode": "6291000000011"},
    {"item_id": 2, "item_code": "ITM002", "item_name": "Basmati Rice 5kg", "barcode": "6291000000028"},
    {"item_id": 3, "item_code": "ITM003", "item_name": "Sunflower Oil 1.5L", "barcode": "6291000000035"},
    {"item_id": 4, "item_code": "ITM004", "item_name": "Brown Eggs 30pcs", "barcode": "6291000000042"},
    {"item_id": 5, "item_code": "ITM005", "item_name": "Whole Wheat Bread 600g", "barcode": "6291000000059"},
]
# PO rate/qty and GRN received qty per master item_id
PO_GRN = {
    1: {"po_number": "PO-5001", "po_qty": 200, "po_rate": 5.25, "grn_qty": 200},
    2: {"po_number": "PO-5002", "po_qty": 100, "po_rate": 42.00, "grn_qty": 100},
    3: {"po_number": "PO-5003", "po_qty": 50, "po_rate": 11.50, "grn_qty": 48},
}
TOLERANCE = {"qty_pct": 0.0, "rate_pct": 1.0, "amount_aed": 10.00, "vat_aed": 0.05}
FUZZY_THRESHOLD = 0.75
# In production load from e_invoices: (supplier_trn, invoice_no) already seen
SEEN_INVOICES = {("100000000000001", "INV-1001")}


def text(el, path, default=""):
    node = el.find(path, NS) if el is not None else None
    return node.text.strip() if node is not None and node.text else default


def num(el, path, default=0.0):
    try:
        return float(text(el, path, str(default)))
    except ValueError:
        return default


def parse_ubl_invoice(path):
    """Parse a PINT AE-style UBL Invoice into a plain dict."""
    root = ET.parse(path).getroot()
    supplier = root.find("cac:AccountingSupplierParty/cac:Party", NS)
    buyer = root.find("cac:AccountingCustomerParty/cac:Party", NS)
    lines = []
    for line in root.findall("cac:InvoiceLine", NS):
        item = line.find("cac:Item", NS)
        lines.append({
            "line_id": text(line, "cbc:ID"),
            "supplier_item_name": text(item, "cbc:Name"),
            "supplier_item_code": text(item, "cac:SellersItemIdentification/cbc:ID"),
            "barcode": text(item, "cac:StandardItemIdentification/cbc:ID"),
            "qty": num(line, "cbc:InvoicedQuantity"),
            "unit_rate": num(line, "cac:Price/cbc:PriceAmount"),
            "vat_rate": num(item, "cac:ClassifiedTaxCategory/cbc:Percent", 5.0),
            "line_extension": num(line, "cbc:LineExtensionAmount"),
        })
    return {
        "invoice_no": text(root, "cbc:ID"),
        "issue_date": text(root, "cbc:IssueDate"),
        "due_date": text(root, "cbc:DueDate"),
        "currency": text(root, "cbc:DocumentCurrencyCode", "AED"),
        "po_reference": text(root, "cac:OrderReference/cbc:ID"),
        "supplier_name": text(supplier, "cac:PartyName/cbc:Name"),
        "supplier_trn": text(supplier, "cac:PartyTaxScheme/cbc:CompanyID"),
        "buyer_name": text(buyer, "cac:PartyName/cbc:Name"),
        "buyer_trn": text(buyer, "cac:PartyTaxScheme/cbc:CompanyID"),
        "taxable_amount": num(root, "cac:LegalMonetaryTotal/cbc:TaxExclusiveAmount"),
        "vat_amount": num(root, "cac:TaxTotal/cbc:TaxAmount"),
        "total_amount": num(root, "cac:LegalMonetaryTotal/cbc:PayableAmount"),
        "lines": lines,
    }


def normalise(name):
    name = name.lower().replace("litre", "l").replace("liter", "l")
    return re.sub(r"[^a-z0-9. ]", " ", re.sub(r"\s+", " ", name)).strip()


def fuzzy_match_item(supplier_name, barcode=""):
    """Barcode exact match first, else difflib confidence vs master names."""
    for item in MASTER_ITEMS:
        if barcode and barcode == item["barcode"]:
            return {**item, "confidence": 1.0, "method": "BARCODE"}
    best, best_score = None, 0.0
    for item in MASTER_ITEMS:
        score = difflib.SequenceMatcher(None, normalise(supplier_name),
                                        normalise(item["item_name"])).ratio()
        if score > best_score:
            best, best_score = item, score
    if best and best_score >= FUZZY_THRESHOLD:
        return {**best, "confidence": round(best_score, 4), "method": "FUZZY"}
    return {"item_id": None, "item_name": None,
            "confidence": round(best_score, 4), "method": "UNMAPPED"}


def duplicate_check(invoice, xml_bytes):
    fingerprint = hashlib.sha256(xml_bytes).hexdigest()
    key = (invoice["supplier_trn"], invoice["invoice_no"])
    return {"is_duplicate": key in SEEN_INVOICES, "xml_hash": fingerprint,
            "key": list(key), "note": "Also enforced by UNIQUE(supplier_id, supplier_invoice_no)"}


def three_way_match(invoice):
    """Compare each invoice line with PO (qty/rate) and GRN (received qty) + VAT."""
    results = []
    for line in invoice["lines"]:
        mapping = fuzzy_match_item(line["supplier_item_name"], line["barcode"])
        po = PO_GRN.get(mapping["item_id"], {})
        po_qty, grn_qty = po.get("po_qty", 0), po.get("grn_qty", 0)
        po_rate, inv_qty, inv_rate = po.get("po_rate", 0), line["qty"], line["unit_rate"]
        expected_vat = round(inv_qty * inv_rate * line["vat_rate"] / 100, 2)
        charged_vat = round(line["line_extension"] * line["vat_rate"] / 100, 2)
        amount_variance = round(inv_qty * inv_rate - min(inv_qty, grn_qty) * po_rate, 2)
        qty_ok = inv_qty <= grn_qty * (1 + TOLERANCE["qty_pct"] / 100)
        rate_ok = po_rate > 0 and abs(inv_rate - po_rate) <= po_rate * TOLERANCE["rate_pct"] / 100
        vat_ok = abs(charged_vat - expected_vat) <= TOLERANCE["vat_aed"]
        if mapping["item_id"] is None:
            status = "UNMAPPED_ITEM"
        elif not po:
            status = "NO_PO"
        elif not qty_ok and not rate_ok:
            status = "QTY_AND_RATE_VARIANCE"
        elif not qty_ok:
            status = "QTY_VARIANCE"
        elif not rate_ok:
            status = "RATE_VARIANCE"
        elif not vat_ok:
            status = "VAT_VARIANCE"
        else:
            status = "MATCHED"
        results.append({
            "supplier_item_name": line["supplier_item_name"],
            "mapped_item": mapping["item_name"], "confidence": mapping["confidence"],
            "match_method": mapping["method"], "po_number": po.get("po_number"),
            "po_qty": po_qty, "grn_qty": grn_qty, "invoice_qty": inv_qty,
            "po_rate": po_rate, "invoice_rate": inv_rate,
            "qty_variance": inv_qty - grn_qty,
            "rate_variance": round(inv_rate - po_rate, 2),
            "amount_variance_aed": amount_variance,
            "expected_vat_aed": expected_vat, "vat_rate": line["vat_rate"],
            "status": status, "within_tolerance": status == "MATCHED",
        })
    total_variance = round(sum(r["amount_variance_aed"] for r in results), 2)
    auto = all(r["within_tolerance"] for r in results) and abs(total_variance) <= TOLERANCE["amount_aed"]
    return {"lines": results, "total_variance_aed": total_variance,
            "decision": "AUTO_APPROVED" if auto else "PENDING_APPROVAL"}


def whatsapp_message(invoice, match, duplicate):
    if duplicate["is_duplicate"]:
        return (f"DUPLICATE e-invoice blocked: {invoice['invoice_no']} from "
                f"{invoice['supplier_name']} (TRN {invoice['supplier_trn']}).")
    bad = [r for r in match["lines"] if not r["within_tolerance"]]
    if not bad:
        return (f"E-invoice {invoice['invoice_no']} auto-approved: "
                f"{invoice['currency']} {invoice['total_amount']:,.2f}, 3-way match OK.")
    details = "; ".join(
        f"{r['mapped_item'] or r['supplier_item_name']}: {r['status']} "
        f"(PO AED {r['po_rate']:.2f} vs invoice AED {r['invoice_rate']:.2f}, "
        f"GRN qty {r['grn_qty']:g} vs invoice qty {r['invoice_qty']:g}, "
        f"variance AED {r['amount_variance_aed']:,.2f})" for r in bad)
    return (f"Approval required - e-invoice {invoice['invoice_no']} from "
            f"{invoice['supplier_name']}, total {invoice['currency']} "
            f"{invoice['total_amount']:,.2f}. {details}. "
            f"Total variance AED {match['total_variance_aed']:,.2f}.")


def main(argv):
    path = argv[1] if len(argv) > 1 else "sample_einvoice.xml"
    with open(path, "rb") as fh:
        xml_bytes = fh.read()
    invoice = parse_ubl_invoice(path)
    duplicate = duplicate_check(invoice, xml_bytes)
    match = three_way_match(invoice)
    report = {"invoice": invoice, "duplicate_check": duplicate,
              "three_way_match": match,
              "whatsapp_alert": whatsapp_message(invoice, match, duplicate)}
    print(json.dumps(report, indent=2))
    print("\nWhatsApp alert:\n" + report["whatsapp_alert"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
