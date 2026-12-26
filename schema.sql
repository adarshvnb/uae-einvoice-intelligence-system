-- UAE E-Invoice Intelligence System - MySQL 8 schema
-- Generic sample project: Peppol / ASP / PINT AE 3-way matching
CREATE DATABASE IF NOT EXISTS uae_einvoice CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE uae_einvoice;
SET FOREIGN_KEY_CHECKS=0;
DROP TABLE IF EXISTS whatsapp_alerts, approval_workflow, match_results, e_invoice_items, e_invoices, grn_items, goods_receipts, po_items, purchase_orders, price_history, supplier_item_mapping, tolerance_rules, items, suppliers;
SET FOREIGN_KEY_CHECKS=1;

CREATE TABLE suppliers (
  supplier_id INT AUTO_INCREMENT PRIMARY KEY,
  supplier_code VARCHAR(30) NOT NULL UNIQUE,
  supplier_name VARCHAR(200) NOT NULL,
  trn VARCHAR(15) UNIQUE COMMENT 'UAE Tax Registration Number (sample)',
  peppol_id VARCHAR(100), asp_name VARCHAR(100),
  email VARCHAR(150), phone VARCHAR(30), whatsapp VARCHAR(30),
  payment_terms_days INT DEFAULT 30,
  is_active TINYINT(1) DEFAULT 1,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

CREATE TABLE items (
  item_id INT AUTO_INCREMENT PRIMARY KEY,
  item_code VARCHAR(30) NOT NULL UNIQUE,
  item_name VARCHAR(200) NOT NULL,
  barcode VARCHAR(50) UNIQUE,
  category VARCHAR(80), uom VARCHAR(20) DEFAULT 'PCS',
  standard_cost DECIMAL(12,2), vat_rate DECIMAL(5,2) DEFAULT 5.00,
  is_active TINYINT(1) DEFAULT 1
) ENGINE=InnoDB;

CREATE TABLE supplier_item_mapping (
  mapping_id INT AUTO_INCREMENT PRIMARY KEY,
  supplier_id INT NOT NULL, item_id INT NOT NULL,
  supplier_item_code VARCHAR(80), supplier_item_name VARCHAR(250) NOT NULL,
  supplier_barcode VARCHAR(50),
  match_method ENUM('BARCODE','CODE','FUZZY','MANUAL') DEFAULT 'FUZZY',
  confidence DECIMAL(5,4) NOT NULL DEFAULT 0 COMMENT '0.0000-1.0000 fuzzy confidence',
  is_verified TINYINT(1) DEFAULT 0,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_supplier_desc (supplier_id, supplier_item_name),
  CONSTRAINT fk_map_supplier FOREIGN KEY (supplier_id) REFERENCES suppliers(supplier_id),
  CONSTRAINT fk_map_item FOREIGN KEY (item_id) REFERENCES items(item_id),
  CHECK (confidence BETWEEN 0 AND 1)
) ENGINE=InnoDB;

CREATE TABLE purchase_orders (
  po_id INT AUTO_INCREMENT PRIMARY KEY,
  po_number VARCHAR(40) NOT NULL UNIQUE,
  supplier_id INT NOT NULL, po_date DATE NOT NULL,
  expected_date DATE, currency CHAR(3) DEFAULT 'AED',
  status ENUM('DRAFT','APPROVED','PARTIALLY_RECEIVED','RECEIVED','CLOSED','CANCELLED') DEFAULT 'APPROVED',
  total_amount DECIMAL(14,2) DEFAULT 0,
  created_by VARCHAR(80),
  CONSTRAINT fk_po_supplier FOREIGN KEY (supplier_id) REFERENCES suppliers(supplier_id)
) ENGINE=InnoDB;

CREATE TABLE po_items (
  po_item_id INT AUTO_INCREMENT PRIMARY KEY,
  po_id INT NOT NULL, item_id INT NOT NULL,
  qty_ordered DECIMAL(12,3) NOT NULL, unit_rate DECIMAL(12,2) NOT NULL,
  vat_rate DECIMAL(5,2) DEFAULT 5.00,
  line_total DECIMAL(14,2) GENERATED ALWAYS AS (qty_ordered*unit_rate) STORED,
  UNIQUE KEY uq_po_item (po_id,item_id),
  CONSTRAINT fk_poi_po FOREIGN KEY (po_id) REFERENCES purchase_orders(po_id) ON DELETE CASCADE,
  CONSTRAINT fk_poi_item FOREIGN KEY (item_id) REFERENCES items(item_id)
) ENGINE=InnoDB;

CREATE TABLE goods_receipts (
  grn_id INT AUTO_INCREMENT PRIMARY KEY,
  grn_number VARCHAR(40) NOT NULL UNIQUE,
  po_id INT NOT NULL, received_date DATE NOT NULL,
  received_by VARCHAR(80), warehouse VARCHAR(80),
  status ENUM('DRAFT','POSTED','REVERSED') DEFAULT 'POSTED',
  CONSTRAINT fk_grn_po FOREIGN KEY (po_id) REFERENCES purchase_orders(po_id)
) ENGINE=InnoDB;

CREATE TABLE grn_items (
  grn_item_id INT AUTO_INCREMENT PRIMARY KEY,
  grn_id INT NOT NULL, po_item_id INT NOT NULL, item_id INT NOT NULL,
  qty_received DECIMAL(12,3) NOT NULL, qty_rejected DECIMAL(12,3) DEFAULT 0,
  expiry_date DATE, batch_no VARCHAR(50),
  CONSTRAINT fk_grni_grn FOREIGN KEY (grn_id) REFERENCES goods_receipts(grn_id) ON DELETE CASCADE,
  CONSTRAINT fk_grni_poi FOREIGN KEY (po_item_id) REFERENCES po_items(po_item_id),
  CONSTRAINT fk_grni_item FOREIGN KEY (item_id) REFERENCES items(item_id)
) ENGINE=InnoDB;

CREATE TABLE e_invoices (
  invoice_id INT AUTO_INCREMENT PRIMARY KEY,
  supplier_id INT NOT NULL,
  supplier_invoice_no VARCHAR(60) NOT NULL,
  po_id INT NULL,
  invoice_date DATE NOT NULL, due_date DATE,
  currency CHAR(3) DEFAULT 'AED',
  supplier_trn VARCHAR(15), buyer_trn VARCHAR(15),
  peppol_message_id VARCHAR(120), asp_reference VARCHAR(120),
  document_type ENUM('INVOICE','CREDIT_NOTE') DEFAULT 'INVOICE',
  taxable_amount DECIMAL(14,2) DEFAULT 0, vat_amount DECIMAL(14,2) DEFAULT 0,
  total_amount DECIMAL(14,2) DEFAULT 0,
  xml_hash CHAR(64) COMMENT 'SHA-256 fingerprint for duplicate detection',
  status ENUM('RECEIVED','MATCHED','AUTO_APPROVED','PENDING_APPROVAL','APPROVED','REJECTED','PAID','DUPLICATE') DEFAULT 'RECEIVED',
  received_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  -- Duplicate check: same supplier can never submit the same invoice number twice
  UNIQUE KEY uq_duplicate_invoice (supplier_id, supplier_invoice_no),
  UNIQUE KEY uq_xml_hash (xml_hash),
  CONSTRAINT fk_inv_supplier FOREIGN KEY (supplier_id) REFERENCES suppliers(supplier_id),
  CONSTRAINT fk_inv_po FOREIGN KEY (po_id) REFERENCES purchase_orders(po_id)
) ENGINE=InnoDB;

CREATE TABLE e_invoice_items (
  invoice_item_id INT AUTO_INCREMENT PRIMARY KEY,
  invoice_id INT NOT NULL, item_id INT NULL,
  supplier_item_name VARCHAR(250) NOT NULL, supplier_item_code VARCHAR(80), barcode VARCHAR(50),
  qty DECIMAL(12,3) NOT NULL, unit_rate DECIMAL(12,2) NOT NULL,
  vat_rate DECIMAL(5,2) DEFAULT 5.00, vat_amount DECIMAL(12,2) DEFAULT 0,
  line_total DECIMAL(14,2) GENERATED ALWAYS AS (qty*unit_rate) STORED,
  mapping_confidence DECIMAL(5,4),
  CONSTRAINT fk_invi_inv FOREIGN KEY (invoice_id) REFERENCES e_invoices(invoice_id) ON DELETE CASCADE,
  CONSTRAINT fk_invi_item FOREIGN KEY (item_id) REFERENCES items(item_id)
) ENGINE=InnoDB;

CREATE TABLE tolerance_rules (
  rule_id INT AUTO_INCREMENT PRIMARY KEY,
  rule_name VARCHAR(100) NOT NULL UNIQUE,
  qty_tolerance_pct DECIMAL(6,2) DEFAULT 0,
  rate_tolerance_pct DECIMAL(6,2) DEFAULT 1.00,
  amount_tolerance_aed DECIMAL(12,2) DEFAULT 10.00,
  vat_tolerance_aed DECIMAL(12,2) DEFAULT 0.05,
  auto_approve TINYINT(1) DEFAULT 1, is_active TINYINT(1) DEFAULT 1
) ENGINE=InnoDB;

CREATE TABLE match_results (
  match_id INT AUTO_INCREMENT PRIMARY KEY,
  invoice_id INT NOT NULL, invoice_item_id INT NOT NULL,
  po_item_id INT NULL, item_id INT NULL,
  po_qty DECIMAL(12,3), grn_qty DECIMAL(12,3), invoice_qty DECIMAL(12,3),
  po_rate DECIMAL(12,2), invoice_rate DECIMAL(12,2),
  qty_variance DECIMAL(12,3), rate_variance DECIMAL(12,2),
  amount_variance DECIMAL(14,2) COMMENT 'Positive = supplier overcharged vs PO/GRN',
  vat_variance DECIMAL(12,2) DEFAULT 0,
  match_status ENUM('MATCHED','QTY_VARIANCE','RATE_VARIANCE','QTY_AND_RATE_VARIANCE','VAT_VARIANCE','NO_PO','NO_GRN','UNMAPPED_ITEM') NOT NULL,
  within_tolerance TINYINT(1) DEFAULT 0,
  matched_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT fk_mr_inv FOREIGN KEY (invoice_id) REFERENCES e_invoices(invoice_id) ON DELETE CASCADE,
  CONSTRAINT fk_mr_invi FOREIGN KEY (invoice_item_id) REFERENCES e_invoice_items(invoice_item_id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE approval_workflow (
  approval_id INT AUTO_INCREMENT PRIMARY KEY,
  invoice_id INT NOT NULL, level_no INT NOT NULL DEFAULT 1,
  approver_role VARCHAR(60) NOT NULL, approver_name VARCHAR(100),
  status ENUM('PENDING','APPROVED','REJECTED','ESCALATED') DEFAULT 'PENDING',
  reason VARCHAR(250), acted_at TIMESTAMP NULL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT fk_aw_inv FOREIGN KEY (invoice_id) REFERENCES e_invoices(invoice_id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE price_history (
  price_id INT AUTO_INCREMENT PRIMARY KEY,
  supplier_id INT NOT NULL, item_id INT NOT NULL,
  unit_rate DECIMAL(12,2) NOT NULL, source ENUM('PO','INVOICE','GRN') DEFAULT 'INVOICE',
  reference_no VARCHAR(60), effective_date DATE NOT NULL,
  CONSTRAINT fk_ph_supplier FOREIGN KEY (supplier_id) REFERENCES suppliers(supplier_id),
  CONSTRAINT fk_ph_item FOREIGN KEY (item_id) REFERENCES items(item_id),
  INDEX idx_price_trend (item_id, effective_date)
) ENGINE=InnoDB;

CREATE TABLE whatsapp_alerts (
  alert_id INT AUTO_INCREMENT PRIMARY KEY,
  invoice_id INT NULL, recipient VARCHAR(30) NOT NULL,
  alert_type ENUM('VARIANCE','DUPLICATE','PENDING_APPROVAL','AUTO_APPROVED','PRICE_INCREASE') NOT NULL,
  message TEXT NOT NULL,
  status ENUM('QUEUED','SENT','FAILED') DEFAULT 'QUEUED',
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP, sent_at TIMESTAMP NULL,
  CONSTRAINT fk_wa_inv FOREIGN KEY (invoice_id) REFERENCES e_invoices(invoice_id) ON DELETE SET NULL
) ENGINE=InnoDB;

CREATE OR REPLACE VIEW supplier_scorecard AS
SELECT s.supplier_id, s.supplier_name,
  COUNT(DISTINCT e.invoice_id) AS total_invoices,
  SUM(e.status='AUTO_APPROVED') AS auto_approved,
  SUM(e.status='PENDING_APPROVAL') AS pending_approval,
  SUM(e.status='REJECTED') AS rejected,
  COALESCE(SUM(m.amount_variance),0) AS total_variance_aed,
  COALESCE(SUM(CASE WHEN m.amount_variance>0 THEN m.amount_variance ELSE 0 END),0) AS overcharge_caught_aed,
  ROUND(100*SUM(m.match_status='MATCHED')/NULLIF(COUNT(m.match_id),0),2) AS match_rate_pct
FROM suppliers s
LEFT JOIN e_invoices e ON e.supplier_id=s.supplier_id
LEFT JOIN match_results m ON m.invoice_id=e.invoice_id
GROUP BY s.supplier_id, s.supplier_name;
