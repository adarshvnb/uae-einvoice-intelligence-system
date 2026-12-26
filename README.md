# UAE E-Invoice Intelligence System

Advanced **3-way matching** for UAE e-invoicing: Purchase Order (PO) vs Goods Receipt Note (GRN) vs E-Invoice, built for the Peppol / Accredited Service Provider (ASP) / PINT AE model. MySQL + Python, with generic sample data only.

> Illustrative portfolio project. Confirm current UAE Ministry of Finance / FTA requirements, PINT AE specifications and ASP onboarding rules before production use.

## UAE e-invoicing flow

```mermaid
flowchart LR
    A[Supplier ERP] -->|PINT AE UBL XML| B[Supplier ASP]
    B -->|Peppol network| C[Buyer ASP]
    C -->|Validated e-invoice| D[This system]
    D --> E[Parse UBL: header, lines, VAT, TRN]
    E --> F{Duplicate check}
    F -->|Duplicate| G[Reject + WhatsApp alert]
    F -->|New| H[Fuzzy item mapping / barcode]
    H --> I[3-way match: PO, GRN, invoice qty/rate/VAT]
    I --> J{Within tolerance?}
    J -->|Yes| K[Auto-approve for payment]
    J -->|No| L[Approval workflow + variation report]
    L --> M[WhatsApp alert to approver]
    K --> N[Supplier scorecard and price history]
    L --> N
```

## Features

- **PINT AE / UBL 2.1 parsing** - invoice ID, date, supplier/buyer TRN, lines, VAT (5% standard in sample data), totals.
- **Fuzzy item matching** - `difflib` confidence maps supplier descriptions to master items; stored in `supplier_item_mapping`.
- **3-way matching** - PO qty/rate, GRN received qty, invoice qty/rate/VAT; variances in `match_results`.
- **Tolerance auto-approval** - configurable `tolerance_rules` (qty %, rate %, absolute AED).
- **Duplicate detection** - unique `(supplier_id, supplier_invoice_no)` plus parser fingerprint.
- **Approval workflow + WhatsApp alerts** - `approval_workflow`, message generator, `whatsapp_alerts` outbox.
- **Analytics** - variation report, supplier scorecard, price trend, pending approvals, savings from errors; 15+ queries.

## Architecture

```mermaid
flowchart TD
    XML[sample_einvoice.xml / ASP inbox] --> P[einvoice_parser.py]
    P --> DB[(MySQL schema.sql)]
    DB --> V[views_procedures_triggers.sql]
    DB --> Q[queries.sql]
    P --> W[WhatsApp alert generator]
    W --> OUT[(whatsapp_alerts)]
```

| File | Purpose |
|---|---|
| `schema.sql` | Tables, keys, duplicate constraint, scorecard view |
| `sample_data.sql` | Generic suppliers, items, POs, GRNs, invoices, matches |
| `queries.sql` | 15+ analytics queries |
| `views_procedures_triggers.sql` | Views, procedures, triggers |
| `einvoice_parser.py` | UBL parser, fuzzy match, 3-way match, alerts (stdlib only) |
| `sample_einvoice.xml` | Example PINT AE-style UBL invoice |
| `.env.example` | ASP/Peppol, DB, WhatsApp placeholders |

## Example variation report

| Invoice | Item | PO rate | Invoice rate | GRN qty | Invoice qty | Variance AED | Status |
|---|---|---:|---:|---:|---:|---:|---|
| INV-1002 | Basmati Rice 5kg | 42.00 | 45.50 | 100 | 100 | +350.00 | PENDING_APPROVAL |
| INV-1003 | Sunflower Oil 1.5L | 11.50 | 11.50 | 48 | 50 | +23.00 | PENDING_APPROVAL |
| INV-1001 | Fresh Milk 1L | 5.25 | 5.25 | 200 | 200 | 0.00 | AUTO_APPROVED |

## Setup

```bash
mysql -u root -p < schema.sql
mysql -u root -p uae_einvoice < sample_data.sql
mysql -u root -p uae_einvoice < views_procedures_triggers.sql
mysql -u root -p uae_einvoice < queries.sql
python3 einvoice_parser.py sample_einvoice.xml
cp .env.example .env
```

## Matching rules (sample defaults)

| Rule | Default |
|---|---|
| Quantity tolerance | 0% - invoice qty must not exceed GRN qty |
| Rate tolerance | 1% of PO rate |
| Absolute tolerance | AED 10 per invoice |
| VAT check | taxable amount x VAT rate (5% standard) |
| Fuzzy auto-map | confidence >= 0.75 |

## Roadmap

ASP webhook ingestion, credit-note matching, partial GRNs, OCR fallback, dashboard.

## Licence

MIT - sample data is fictional.
