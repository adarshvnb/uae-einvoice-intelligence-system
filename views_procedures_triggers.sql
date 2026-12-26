-- Views, stored procedures and triggers (MySQL 8)
USE uae_einvoice;

CREATE OR REPLACE VIEW variation_report AS
SELECT e.invoice_id, e.supplier_invoice_no, e.invoice_date, s.supplier_name, i.item_name,
 m.po_qty, m.grn_qty, m.invoice_qty, m.po_rate, m.invoice_rate,
 m.qty_variance, m.rate_variance, m.amount_variance, m.vat_variance,
 m.match_status, m.within_tolerance, e.status AS invoice_status
FROM match_results m
JOIN e_invoices e ON e.invoice_id=m.invoice_id
JOIN suppliers s ON s.supplier_id=e.supplier_id
LEFT JOIN items i ON i.item_id=m.item_id;

CREATE OR REPLACE VIEW pending_approvals AS
SELECT a.approval_id, e.supplier_invoice_no, s.supplier_name, e.total_amount,
 a.level_no, a.approver_role, a.reason, a.created_at
FROM approval_workflow a
JOIN e_invoices e ON e.invoice_id=a.invoice_id
JOIN suppliers s ON s.supplier_id=e.supplier_id
WHERE a.status='PENDING';

CREATE OR REPLACE VIEW po_grn_invoice_status AS
SELECT po.po_number, s.supplier_name, po.status AS po_status,
 COUNT(DISTINCT g.grn_id) grn_count, COUNT(DISTINCT e.invoice_id) invoice_count,
 po.total_amount po_value, COALESCE(SUM(DISTINCT e.total_amount),0) invoiced_value
FROM purchase_orders po
JOIN suppliers s ON s.supplier_id=po.supplier_id
LEFT JOIN goods_receipts g ON g.po_id=po.po_id
LEFT JOIN e_invoices e ON e.po_id=po.po_id
GROUP BY po.po_id, po.po_number, s.supplier_name, po.status, po.total_amount;

DELIMITER $$
DROP PROCEDURE IF EXISTS run_three_way_match$$
CREATE PROCEDURE run_three_way_match(IN p_invoice_id INT)
BEGIN
  DECLARE v_rate_tol DECIMAL(6,2); DECLARE v_amt_tol DECIMAL(12,2);
  SELECT rate_tolerance_pct, amount_tolerance_aed INTO v_rate_tol, v_amt_tol
    FROM tolerance_rules WHERE rule_name='DEFAULT' AND is_active=1;
  DELETE FROM match_results WHERE invoice_id=p_invoice_id;
  INSERT INTO match_results (invoice_id,invoice_item_id,po_item_id,item_id,po_qty,grn_qty,
    invoice_qty,po_rate,invoice_rate,qty_variance,rate_variance,amount_variance,vat_variance,
    match_status,within_tolerance)
  SELECT ei.invoice_id, ei.invoice_item_id, poi.po_item_id, ei.item_id,
    poi.qty_ordered, COALESCE(grn.qty_received,0), ei.qty, poi.unit_rate, ei.unit_rate,
    ei.qty-COALESCE(grn.qty_received,0), ei.unit_rate-poi.unit_rate,
    (ei.qty*ei.unit_rate)-(LEAST(ei.qty,COALESCE(grn.qty_received,0))*poi.unit_rate),
    ei.vat_amount-(ei.qty*ei.unit_rate*ei.vat_rate/100),
    CASE WHEN ei.item_id IS NULL THEN 'UNMAPPED_ITEM'
         WHEN poi.po_item_id IS NULL THEN 'NO_PO'
         WHEN grn.qty_received IS NULL THEN 'NO_GRN'
         WHEN ei.qty>grn.qty_received AND ABS(ei.unit_rate-poi.unit_rate)>poi.unit_rate*v_rate_tol/100 THEN 'QTY_AND_RATE_VARIANCE'
         WHEN ei.qty>grn.qty_received THEN 'QTY_VARIANCE'
         WHEN ABS(ei.unit_rate-poi.unit_rate)>poi.unit_rate*v_rate_tol/100 THEN 'RATE_VARIANCE'
         ELSE 'MATCHED' END,
    CASE WHEN ei.qty<=COALESCE(grn.qty_received,0)
          AND ABS(ei.unit_rate-poi.unit_rate)<=poi.unit_rate*v_rate_tol/100 THEN 1 ELSE 0 END
  FROM e_invoice_items ei
  JOIN e_invoices e ON e.invoice_id=ei.invoice_id
  LEFT JOIN po_items poi ON poi.po_id=e.po_id AND poi.item_id=ei.item_id
  LEFT JOIN (SELECT po_item_id, SUM(qty_received) qty_received FROM grn_items GROUP BY po_item_id) grn
    ON grn.po_item_id=poi.po_item_id
  WHERE ei.invoice_id=p_invoice_id;
  -- Auto-approve if every line is within tolerance and total variance is small
  UPDATE e_invoices SET status=CASE
    WHEN (SELECT COUNT(*) FROM match_results WHERE invoice_id=p_invoice_id AND within_tolerance=0)=0
     AND ABS((SELECT COALESCE(SUM(amount_variance),0) FROM match_results WHERE invoice_id=p_invoice_id))<=v_amt_tol
    THEN 'AUTO_APPROVED' ELSE 'PENDING_APPROVAL' END
  WHERE invoice_id=p_invoice_id;
  INSERT INTO approval_workflow (invoice_id,level_no,approver_role,reason)
  SELECT p_invoice_id,1,'Finance Manager','Out-of-tolerance 3-way match variance'
  FROM e_invoices WHERE invoice_id=p_invoice_id AND status='PENDING_APPROVAL';
END$$

DROP PROCEDURE IF EXISTS approve_invoice$$
CREATE PROCEDURE approve_invoice(IN p_invoice_id INT, IN p_approver VARCHAR(100), IN p_decision VARCHAR(10))
BEGIN
  UPDATE approval_workflow SET status=p_decision, approver_name=p_approver, acted_at=NOW()
   WHERE invoice_id=p_invoice_id AND status='PENDING';
  UPDATE e_invoices SET status=CASE WHEN p_decision='APPROVED' THEN 'APPROVED' ELSE 'REJECTED' END
   WHERE invoice_id=p_invoice_id;
END$$
DELIMITER ;

-- Keep price_history updated from every invoice line
DROP TRIGGER IF EXISTS trg_price_history;
DELIMITER $$
CREATE TRIGGER trg_price_history AFTER INSERT ON e_invoice_items FOR EACH ROW
BEGIN
  IF NEW.item_id IS NOT NULL THEN
    INSERT INTO price_history (supplier_id,item_id,unit_rate,source,reference_no,effective_date)
    SELECT supplier_id, NEW.item_id, NEW.unit_rate, 'INVOICE', supplier_invoice_no, invoice_date
    FROM e_invoices WHERE invoice_id=NEW.invoice_id;
  END IF;
END$$

-- Queue a WhatsApp alert whenever a variance is recorded
DROP TRIGGER IF EXISTS trg_variance_whatsapp$$
CREATE TRIGGER trg_variance_whatsapp AFTER INSERT ON match_results FOR EACH ROW
BEGIN
  IF NEW.within_tolerance=0 THEN
    INSERT INTO whatsapp_alerts (invoice_id,recipient,alert_type,message)
    SELECT NEW.invoice_id, '+971500000010', 'VARIANCE',
      CONCAT('E-invoice ',e.supplier_invoice_no,': ',NEW.match_status,
             ' variance AED ',FORMAT(NEW.amount_variance,2),'. Approval required.')
    FROM e_invoices e WHERE e.invoice_id=NEW.invoice_id;
  END IF;
END$$
DELIMITER ;

-- Example: CALL run_three_way_match(2); SELECT * FROM variation_report;
