-- 15+ analytics queries (MySQL 8)
USE uae_einvoice;

-- 1. Variation report: every non-matched line, biggest AED impact first
SELECT e.supplier_invoice_no, s.supplier_name, i.item_name, m.po_qty, m.grn_qty, m.invoice_qty,
 m.po_rate, m.invoice_rate, m.qty_variance, m.rate_variance, m.amount_variance, m.match_status
FROM match_results m JOIN e_invoices e ON e.invoice_id=m.invoice_id
JOIN suppliers s ON s.supplier_id=e.supplier_id LEFT JOIN items i ON i.item_id=m.item_id
WHERE m.match_status<>'MATCHED' ORDER BY ABS(m.amount_variance) DESC;

-- 2. Supplier scorecard
SELECT * FROM supplier_scorecard ORDER BY match_rate_pct ASC, overcharge_caught_aed DESC;

-- 3. Price trend per item/supplier with change vs previous price
SELECT i.item_name, s.supplier_name, p.effective_date, p.unit_rate,
 LAG(p.unit_rate) OVER (PARTITION BY p.item_id,p.supplier_id ORDER BY p.effective_date) AS prev_rate,
 ROUND(100*(p.unit_rate-LAG(p.unit_rate) OVER (PARTITION BY p.item_id,p.supplier_id ORDER BY p.effective_date))
   /NULLIF(LAG(p.unit_rate) OVER (PARTITION BY p.item_id,p.supplier_id ORDER BY p.effective_date),0),2) AS change_pct
FROM price_history p JOIN items i ON i.item_id=p.item_id JOIN suppliers s ON s.supplier_id=p.supplier_id
ORDER BY i.item_name, p.effective_date;

-- 4. Pending approvals with age
SELECT a.approval_id, e.supplier_invoice_no, s.supplier_name, e.total_amount, a.approver_role,
 a.reason, DATEDIFF(CURDATE(),e.invoice_date) AS days_pending
FROM approval_workflow a JOIN e_invoices e ON e.invoice_id=a.invoice_id
JOIN suppliers s ON s.supplier_id=e.supplier_id WHERE a.status='PENDING' ORDER BY days_pending DESC;

-- 5. Savings from errors caught before payment
SELECT COALESCE(SUM(CASE WHEN amount_variance>0 THEN amount_variance ELSE 0 END),0) AS overcharge_caught_aed,
 COALESCE(SUM(CASE WHEN vat_variance>0 THEN vat_variance ELSE 0 END),0) AS excess_vat_caught_aed,
 COUNT(*) AS variance_lines FROM match_results WHERE within_tolerance=0;

-- 6. Auto-approval rate by supplier
SELECT s.supplier_name, COUNT(*) invoices,
 ROUND(100*SUM(e.status='AUTO_APPROVED')/COUNT(*),2) auto_approval_pct
FROM e_invoices e JOIN suppliers s ON s.supplier_id=e.supplier_id GROUP BY s.supplier_name;

-- 7. Rate variances above 1% tolerance
SELECT e.supplier_invoice_no, i.item_name, m.po_rate, m.invoice_rate,
 ROUND(100*(m.invoice_rate-m.po_rate)/NULLIF(m.po_rate,0),2) rate_change_pct, m.amount_variance
FROM match_results m JOIN e_invoices e ON e.invoice_id=m.invoice_id LEFT JOIN items i ON i.item_id=m.item_id
WHERE m.po_rate>0 AND ABS(m.invoice_rate-m.po_rate)/m.po_rate>0.01;

-- 8. Short deliveries invoiced in full (invoice qty > GRN qty)
SELECT e.supplier_invoice_no, i.item_name, m.grn_qty, m.invoice_qty, m.qty_variance, m.amount_variance
FROM match_results m JOIN e_invoices e ON e.invoice_id=m.invoice_id LEFT JOIN items i ON i.item_id=m.item_id
WHERE m.invoice_qty>m.grn_qty;

-- 9. VAT summary by month (input VAT review)
SELECT DATE_FORMAT(invoice_date,'%Y-%m') month, SUM(taxable_amount) taxable_aed,
 SUM(vat_amount) vat_aed, SUM(total_amount) total_aed FROM e_invoices GROUP BY month ORDER BY month;

-- 10. VAT arithmetic check: expected vs charged
SELECT e.supplier_invoice_no, ei.supplier_item_name, ei.qty*ei.unit_rate*ei.vat_rate/100 expected_vat,
 ei.vat_amount charged_vat, ei.vat_amount-(ei.qty*ei.unit_rate*ei.vat_rate/100) vat_diff
FROM e_invoice_items ei JOIN e_invoices e ON e.invoice_id=ei.invoice_id
WHERE ABS(ei.vat_amount-(ei.qty*ei.unit_rate*ei.vat_rate/100))>0.05;

-- 11. Duplicate-risk scan (should be empty due to unique constraint; checks near-duplicates)
SELECT supplier_id, total_amount, invoice_date, COUNT(*) cnt FROM e_invoices
GROUP BY supplier_id,total_amount,invoice_date HAVING COUNT(*)>1;

-- 12. Unmapped / low-confidence fuzzy mappings needing review
SELECT s.supplier_name, m.supplier_item_name, i.item_name mapped_to, m.confidence, m.match_method
FROM supplier_item_mapping m JOIN suppliers s ON s.supplier_id=m.supplier_id
JOIN items i ON i.item_id=m.item_id WHERE m.is_verified=0 OR m.confidence<0.85 ORDER BY m.confidence;

-- 13. Open POs awaiting GRN or invoice
SELECT po.po_number, s.supplier_name, po.po_date, po.status, po.total_amount
FROM purchase_orders po JOIN suppliers s ON s.supplier_id=po.supplier_id
WHERE po.status IN ('APPROVED','PARTIALLY_RECEIVED') ORDER BY po.po_date;

-- 14. Top items by purchase value
SELECT i.item_name, SUM(ei.qty) total_qty, SUM(ei.line_total) total_value_aed
FROM e_invoice_items ei JOIN items i ON i.item_id=ei.item_id
GROUP BY i.item_name ORDER BY total_value_aed DESC LIMIT 10;

-- 15. Invoices due in next 7 days (approved only)
SELECT e.supplier_invoice_no, s.supplier_name, e.due_date, e.total_amount
FROM e_invoices e JOIN suppliers s ON s.supplier_id=e.supplier_id
WHERE e.status IN ('AUTO_APPROVED','APPROVED') AND e.due_date BETWEEN CURDATE() AND CURDATE()+INTERVAL 7 DAY;

-- 16. WhatsApp alert queue
SELECT alert_id, recipient, alert_type, message, created_at FROM whatsapp_alerts
WHERE status='QUEUED' ORDER BY created_at;

-- 17. Monthly variance trend
SELECT DATE_FORMAT(e.invoice_date,'%Y-%m') month, SUM(m.amount_variance) variance_aed,
 SUM(m.match_status='MATCHED') matched_lines, COUNT(*) total_lines
FROM match_results m JOIN e_invoices e ON e.invoice_id=m.invoice_id GROUP BY month ORDER BY month;
