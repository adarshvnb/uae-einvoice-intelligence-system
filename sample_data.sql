-- Generic fictional sample data (run after schema.sql)
USE uae_einvoice;

INSERT INTO tolerance_rules (rule_name,qty_tolerance_pct,rate_tolerance_pct,amount_tolerance_aed,vat_tolerance_aed) VALUES
('DEFAULT',0,1.00,10.00,0.05),('PERISHABLES',2.00,1.00,25.00,0.05);

INSERT INTO suppliers (supplier_id,supplier_code,supplier_name,trn,peppol_id,asp_name,email,whatsapp,payment_terms_days) VALUES
(1,'SUP001','Sample Dairy Trading LLC','100000000000001','0235:100000000000001','Sample ASP','accounts@sample-dairy.example','+971500000001',30),
(2,'SUP002','Example Foods Distribution LLC','100000000000002','0235:100000000000002','Sample ASP','finance@example-foods.example','+971500000002',45),
(3,'SUP003','Demo Grocery Wholesale LLC','100000000000003','0235:100000000000003','Demo ASP','billing@demo-grocery.example','+971500000003',30);

INSERT INTO items (item_id,item_code,item_name,barcode,category,uom,standard_cost,vat_rate) VALUES
(1,'ITM001','Fresh Milk 1L','6291000000011','Dairy','PCS',5.25,5),
(2,'ITM002','Basmati Rice 5kg','6291000000028','Dry Goods','BAG',42.00,5),
(3,'ITM003','Sunflower Oil 1.5L','6291000000035','Dry Goods','PCS',11.50,5),
(4,'ITM004','Brown Eggs 30pcs','6291000000042','Dairy','TRAY',18.75,5),
(5,'ITM005','Whole Wheat Bread 600g','6291000000059','Bakery','PCS',4.50,5),
(6,'ITM006','Chicken Breast 1kg','6291000000066','Frozen','KG',16.90,5);

INSERT INTO supplier_item_mapping (supplier_id,item_id,supplier_item_code,supplier_item_name,supplier_barcode,match_method,confidence,is_verified) VALUES
(1,1,'D-MILK1','Fresh Milk Full Cream 1 Litre','6291000000011','BARCODE',1.0000,1),
(2,2,'F-RICE5','Basmati Rice 5kg Bag',NULL,'FUZZY',0.9231,1),
(3,3,'G-OIL15','Sunflower Cooking Oil 1.5 L',NULL,'FUZZY',0.8889,0),
(1,4,'D-EGG30','Brown Eggs Tray 30',NULL,'FUZZY',0.8710,1),
(3,5,'G-BRD600','Whole Wheat Bread 600 gm',NULL,'FUZZY',0.9000,0);

INSERT INTO purchase_orders (po_id,po_number,supplier_id,po_date,expected_date,status,total_amount,created_by) VALUES
(1,'PO-5001',1,'2026-12-01','2026-12-03','RECEIVED',1050.00,'Buyer A'),
(2,'PO-5002',2,'2026-12-02','2026-12-05','RECEIVED',4200.00,'Buyer A'),
(3,'PO-5003',3,'2026-12-03','2026-12-06','PARTIALLY_RECEIVED',575.00,'Buyer B'),
(4,'PO-5004',1,'2026-12-10','2026-12-12','APPROVED',750.00,'Buyer B');

INSERT INTO po_items (po_item_id,po_id,item_id,qty_ordered,unit_rate,vat_rate) VALUES
(1,1,1,200,5.25,5),(2,2,2,100,42.00,5),(3,3,3,50,11.50,5),(4,4,4,40,18.75,5);

INSERT INTO goods_receipts (grn_id,grn_number,po_id,received_date,received_by,warehouse) VALUES
(1,'GRN-7001',1,'2026-12-03','Storekeeper A','Main Store'),
(2,'GRN-7002',2,'2026-12-05','Storekeeper A','Main Store'),
(3,'GRN-7003',3,'2026-12-06','Storekeeper B','Main Store');
-- GRN-7003 short-delivers oil: 48 received vs 50 ordered/invoiced
INSERT INTO grn_items (grn_id,po_item_id,item_id,qty_received,qty_rejected) VALUES
(1,1,1,200,0),(2,2,2,100,0),(3,3,3,48,2);

INSERT INTO e_invoices (invoice_id,supplier_id,supplier_invoice_no,po_id,invoice_date,due_date,supplier_trn,buyer_trn,peppol_message_id,taxable_amount,vat_amount,total_amount,xml_hash,status) VALUES
(1,1,'INV-1001',1,'2026-12-03','2027-01-02','100000000000001','100000000000099','msg-sample-001',1050.00,52.50,1102.50,SHA2('INV-1001-sample',256),'AUTO_APPROVED'),
(2,2,'INV-1002',2,'2026-12-05','2027-01-19','100000000000002','100000000000099','msg-sample-002',4550.00,227.50,4777.50,SHA2('INV-1002-sample',256),'PENDING_APPROVAL'),
(3,3,'INV-1003',3,'2026-12-06','2027-01-05','100000000000003','100000000000099','msg-sample-003',575.00,28.75,603.75,SHA2('INV-1003-sample',256),'PENDING_APPROVAL');

INSERT INTO e_invoice_items (invoice_item_id,invoice_id,item_id,supplier_item_name,qty,unit_rate,vat_rate,vat_amount,mapping_confidence) VALUES
(1,1,1,'Fresh Milk Full Cream 1 Litre',200,5.25,5,52.50,1.0000),
(2,2,2,'Basmati Rice 5kg Bag',100,45.50,5,227.50,0.9231),
(3,3,3,'Sunflower Cooking Oil 1.5 L',50,11.50,5,28.75,0.8889);

INSERT INTO match_results (invoice_id,invoice_item_id,po_item_id,item_id,po_qty,grn_qty,invoice_qty,po_rate,invoice_rate,qty_variance,rate_variance,amount_variance,vat_variance,match_status,within_tolerance) VALUES
(1,1,1,1,200,200,200,5.25,5.25,0,0,0,0,'MATCHED',1),
(2,2,2,2,100,100,100,42.00,45.50,0,3.50,350.00,17.50,'RATE_VARIANCE',0),
(3,3,3,3,50,48,50,11.50,11.50,2,0,23.00,1.15,'QTY_VARIANCE',0);

INSERT INTO approval_workflow (invoice_id,level_no,approver_role,status,reason) VALUES
(2,1,'Finance Manager','PENDING','Rate variance AED 350.00 above tolerance'),
(3,1,'Finance Manager','PENDING','Invoiced 50 but GRN received 48');

INSERT INTO price_history (supplier_id,item_id,unit_rate,source,reference_no,effective_date) VALUES
(2,2,39.50,'INVOICE','INV-0901','2026-09-05'),(2,2,40.75,'INVOICE','INV-0950','2026-10-05'),
(2,2,42.00,'PO','PO-5002','2026-12-02'),(2,2,45.50,'INVOICE','INV-1002','2026-12-05'),
(1,1,5.00,'INVOICE','INV-0910','2026-10-03'),(1,1,5.25,'INVOICE','INV-1001','2026-12-03'),
(3,3,11.00,'INVOICE','INV-0920','2026-10-06'),(3,3,11.50,'INVOICE','INV-1003','2026-12-06');

INSERT INTO whatsapp_alerts (invoice_id,recipient,alert_type,message,status) VALUES
(2,'+971500000010','VARIANCE','E-invoice INV-1002: Basmati Rice 5kg rate AED 45.50 vs PO AED 42.00. Variance AED 350.00. Approval required.','QUEUED'),
(3,'+971500000010','PENDING_APPROVAL','E-invoice INV-1003: invoiced 50, GRN received 48. Variance AED 23.00. Approval required.','QUEUED');
