-- =============================================================================
-- MedStock: DEMO SEED DATA (Harborview Family Clinic — DEMO)
-- =============================================================================
-- IMPORTANT:
--   * All records created by this script belong to a clearly marked DEMO clinic
--     (is_demo = true, name = "Harborview Family Clinic (DEMO)").
--   * This seed is idempotent (safe to re-run).
--   * After running this seed, sign up via the app UI, then run the snippet at
--     the bottom of this file in the Supabase SQL Editor (replacing YOUR_EMAIL)
--     to attach your user as owner of the demo clinic.
-- =============================================================================

DO $$
DECLARE
  v_clinic_id uuid := '11111111-1111-4111-8111-111111111111';

  v_cat_meds uuid := '22222222-2222-4222-8222-222222222201';
  v_cat_vax  uuid := '22222222-2222-4222-8222-222222222202';
  v_cat_cons uuid := '22222222-2222-4222-8222-222222222203';
  v_cat_diag uuid := '22222222-2222-4222-8222-222222222204';

  v_sup_apex uuid := '33333333-3333-4333-8333-333333333301';
  v_sup_cold uuid := '33333333-3333-4333-8333-333333333302';
  v_sup_meds uuid := '33333333-3333-4333-8333-333333333303';

  v_item_amox   uuid := '44444444-4444-4444-8444-444444444401';
  v_item_para   uuid := '44444444-4444-4444-8444-444444444402';
  v_item_insul  uuid := '44444444-4444-4444-8444-444444444403';
  v_item_flu    uuid := '44444444-4444-4444-8444-444444444404';
  v_item_gloves uuid := '44444444-4444-4444-8444-444444444405';
  v_item_syr    uuid := '44444444-4444-4444-8444-444444444406';
  v_item_strep  uuid := '44444444-4444-4444-8444-444444444407';
  v_item_epi    uuid := '44444444-4444-4444-8444-444444444408';

  v_b_amox_1 uuid := '55555555-5555-4555-8555-555555555501';
  v_b_amox_2 uuid := '55555555-5555-4555-8555-555555555502';
  v_b_para_1 uuid := '55555555-5555-4555-8555-555555555503';
  v_b_ins_1  uuid := '55555555-5555-4555-8555-555555555504';
  v_b_flu_1  uuid := '55555555-5555-4555-8555-555555555505';
  v_b_glv_1  uuid := '55555555-5555-4555-8555-555555555506';
  v_b_syr_1  uuid := '55555555-5555-4555-8555-555555555507';
  v_b_str_1  uuid := '55555555-5555-4555-8555-555555555508';
  v_b_epi_1  uuid := '55555555-5555-4555-8555-555555555509';

  v_po_1 uuid := '66666666-6666-4666-8666-666666666601';
  v_po_2 uuid := '66666666-6666-4666-8666-666666666602';

  v_po1_l1 uuid := '66666666-6666-4666-8666-666666666701';
  v_po1_l2 uuid := '66666666-6666-4666-8666-666666666702';
  v_po2_l1 uuid := '66666666-6666-4666-8666-666666666703';

  v_inv_1 uuid := '77777777-7777-4777-8777-777777777701';
  v_inv_2 uuid := '77777777-7777-4777-8777-777777777702';
  v_inv_3 uuid := '77777777-7777-4777-8777-777777777703';
BEGIN
  IF EXISTS (SELECT 1 FROM public.clinics WHERE id = v_clinic_id) THEN
    RAISE NOTICE 'Demo clinic already seeded — skipping duplicate inserts.';
    RETURN;
  END IF;

  -- Demo Clinic
  INSERT INTO public.clinics (
    id, name, code, address, phone, email, timezone, default_currency,
    expiry_warning_days, allow_negative_stock, is_demo
  ) VALUES (
    v_clinic_id,
    'Harborview Family Clinic (DEMO)',
    'DEMO-HFC',
    '420 Harbor Avenue, Suite 210',
    '+1 (555) 234-8900',
    'inventory-demo@harborviewclinic.example',
    'America/New_York',
    'USD',
    30,
    false,
    true
  );

  -- Categories
  INSERT INTO public.categories (id, clinic_id, name, description) VALUES
    (v_cat_meds, v_clinic_id, 'Medications', 'Oral and injectable clinic medications'),
    (v_cat_vax,  v_clinic_id, 'Vaccines & Cold Chain', 'Refrigerated vaccines, insulin, and biologics'),
    (v_cat_cons, v_clinic_id, 'Consumables', 'Gloves, syringes, dressings, and disposables'),
    (v_cat_diag, v_clinic_id, 'Diagnostics', 'Rapid test kits and point-of-care strips');

  -- Suppliers
  INSERT INTO public.suppliers (id, clinic_id, name, contact_person, phone, email, address, default_currency, payment_terms_days, notes) VALUES
    (v_sup_apex, v_clinic_id, 'Apex Pharma Distributors (DEMO)', 'Hannah Brooks', '+1 (555) 301-1122', 'orders@apexpharma.example', '88 Commerce Blvd', 'USD', 30, 'Primary medication and consumable vendor.'),
    (v_sup_cold, v_clinic_id, 'Nordic ColdChain Bio (DEMO)', 'David Chen', '+1 (555) 402-8877', 'coldchain@nordicbio.example', '19 Biopark Way', 'USD', 15, 'Validates 2–8°C delivery logs on every shipment.'),
    (v_sup_meds, v_clinic_id, 'MedLine Diagnostics EU (DEMO)', 'Claire Moreau', '+44 20 7946 0192', 'supply@medlinediag.example', '14 Regent Wharf, London', 'EUR', 30, 'European rapid test supplier (billed in EUR).');

  -- Items
  INSERT INTO public.items (id, clinic_id, category_id, preferred_supplier_id, sku, name, description, unit_of_measure, pack_size, reorder_threshold, storage_instructions, requires_refrigeration) VALUES
    (v_item_amox,   v_clinic_id, v_cat_meds, v_sup_apex, 'MED-AMX-500', 'Amoxicillin 500mg Capsules', 'Broad-spectrum penicillin antibiotic capsules', 'box', '100 caps/box', 15, 'Store below 25°C in a dry cabinet.', false),
    (v_item_para,   v_clinic_id, v_cat_meds, v_sup_apex, 'MED-PCM-500', 'Paracetamol 500mg Tablets', 'Analgesic & antipyretic tablets', 'box', '100 tabs/box', 20, 'Room temperature, away from direct sunlight.', false),
    (v_item_insul,  v_clinic_id, v_cat_vax,  v_sup_cold, 'VAX-INS-100', 'Insulin Glargine 100 U/mL', 'Prefilled basal insulin pens', 'pen', '5 pens/carton', 12, 'Keep refrigerated at 2–8°C. Do not freeze.', true),
    (v_item_flu,    v_clinic_id, v_cat_vax,  v_sup_cold, 'VAX-FLU-26',  'Quadrivalent Flu Vaccine', 'Seasonal influenza vaccine prefilled syringes', 'dose', '10 doses/box', 25, 'Cold chain 2–8°C strictly monitored.', true),
    (v_item_gloves, v_clinic_id, v_cat_cons, v_sup_apex, 'CON-GLV-M',   'Nitrile Exam Gloves (Medium)', 'Powder-free disposable exam gloves', 'box', '100 gloves/box', 30, 'Cool dry storage.', false),
    (v_item_syr,    v_clinic_id, v_cat_cons, v_sup_apex, 'CON-SYR-5ML', 'Sterile Syringes 5mL Luer Lock', 'Single-use sterile syringes without needle', 'box', '100 units/box', 10, 'Keep sealed until point of use.', false),
    (v_item_strep,  v_clinic_id, v_cat_diag, v_sup_meds, 'DIA-STR-25',  'Strep A Rapid Antigen Kit', 'Lateral flow throat swab diagnostic kit', 'kit', '25 tests/kit', 8, 'Store at 4–30°C.', false),
    (v_item_epi,    v_clinic_id, v_cat_meds, v_sup_apex, 'MED-EPI-03',  'Epinephrine Auto-Injector 0.3mg', 'Emergency anaphylaxis treatment', 'unit', '2-pack', 6, 'Store at 20–25°C; inspect solution clarity monthly.', false);

  -- Batches (covering healthy, expiring within 30 days, expired, quarantined, and low-stock)
  INSERT INTO public.batches (id, clinic_id, item_id, supplier_id, batch_number, expiry_date, received_date, quantity_received, current_quantity, unit_cost, currency, status, notes) VALUES
    (v_b_amox_1, v_clinic_id, v_item_amox,   v_sup_apex, 'AMX-2026-A1', CURRENT_DATE + 18,  CURRENT_DATE - 75, 20, 8,  11.50, 'USD', 'active', 'Use first (FEFO priority).'),
    (v_b_amox_2, v_clinic_id, v_item_amox,   v_sup_apex, 'AMX-2026-B4', CURRENT_DATE + 240, CURRENT_DATE - 10, 25, 25, 12.00, 'USD', 'active', 'Fresh reserve batch.'),
    (v_b_para_1, v_clinic_id, v_item_para,   v_sup_apex, 'PCM-2026-09', CURRENT_DATE + 380, CURRENT_DATE - 20, 50, 38, 4.20,  'USD', 'active', 'Main dispensary shelf.'),
    (v_b_ins_1,  v_clinic_id, v_item_insul,  v_sup_cold, 'INS-26-C03',  CURRENT_DATE + 12,  CURRENT_DATE - 60, 15, 7,  42.00, 'USD', 'active', 'Expiring soon & below reorder threshold.'),
    (v_b_flu_1,  v_clinic_id, v_item_flu,    v_sup_cold, 'FLU-25-Q88',  CURRENT_DATE + 95,  CURRENT_DATE - 22, 20, 10, 18.75, 'USD', 'quarantined', 'Held pending fridge excursion review (9.4°C alarm).'),
    (v_b_glv_1,  v_clinic_id, v_item_gloves, v_sup_apex, 'GLV-2027-02', CURRENT_DATE + 420, CURRENT_DATE - 35, 60, 22, 6.80,  'USD', 'active', 'Below reorder threshold — reorder queued.'),
    (v_b_syr_1,  v_clinic_id, v_item_syr,    v_sup_apex, 'SYR-2027-11', CURRENT_DATE + 540, CURRENT_DATE - 14, 30, 28, 9.40,  'USD', 'active', NULL),
    (v_b_str_1,  v_clinic_id, v_item_strep,  v_sup_meds, 'STR-25-OLD',  CURRENT_DATE - 8,   CURRENT_DATE - 180, 10, 3, 28.00, 'EUR', 'active', 'Expired — remove from clinical circulation and log disposal.'),
    (v_b_epi_1,  v_clinic_id, v_item_epi,    v_sup_apex, 'EPI-26-EM1',  CURRENT_DATE + 150, CURRENT_DATE - 40, 8,  5,  112.00,'USD', 'active', 'Crash cart reserve; below minimum threshold.');

  -- Immutable Stock Movements matching batch quantities
  INSERT INTO public.stock_movements (clinic_id, item_id, batch_id, supplier_id, movement_type, quantity_delta, quantity_before, quantity_after, unit_cost, currency, reason, reference, performed_at) VALUES
    (v_clinic_id, v_item_amox,   v_b_amox_1, v_sup_apex, 'receive',    20,  0,  20, 11.50, 'USD', 'Initial delivery (DEMO)', 'PO-DEMO-099', timezone('utc', now()) - interval '75 days'),
    (v_clinic_id, v_item_amox,   v_b_amox_1, v_sup_apex, 'use',       -12, 20,  8,  11.50, 'USD', 'Outpatient dispensing', 'OPD-DISP', timezone('utc', now()) - interval '4 days'),
    (v_clinic_id, v_item_amox,   v_b_amox_2, v_sup_apex, 'receive',    25,  0,  25, 12.00, 'USD', 'Scheduled restock (DEMO)', 'PO-DEMO-100', timezone('utc', now()) - interval '10 days'),
    (v_clinic_id, v_item_para,   v_b_para_1, v_sup_apex, 'receive',    50,  0,  50, 4.20,  'USD', 'Monthly stock delivery', 'PO-DEMO-100', timezone('utc', now()) - interval '20 days'),
    (v_clinic_id, v_item_para,   v_b_para_1, v_sup_apex, 'use',       -12, 50,  38, 4.20,  'USD', 'Ward & clinic dispensing', NULL, timezone('utc', now()) - interval '2 days'),
    (v_clinic_id, v_item_insul,  v_b_ins_1,  v_sup_cold, 'receive',    15,  0,  15, 42.00, 'USD', 'Cold-chain delivery verified 4.1°C', NULL, timezone('utc', now()) - interval '60 days'),
    (v_clinic_id, v_item_insul,  v_b_ins_1,  v_sup_cold, 'use',        -8, 15,  7,  42.00, 'USD', 'Diabetes clinic patients', NULL, timezone('utc', now()) - interval '3 days'),
    (v_clinic_id, v_item_flu,    v_b_flu_1,  v_sup_cold, 'receive',    20,  0,  20, 18.75, 'USD', 'Seasonal vaccine allocation', NULL, timezone('utc', now()) - interval '22 days'),
    (v_clinic_id, v_item_flu,    v_b_flu_1,  v_sup_cold, 'use',       -10, 20,  10, 18.75, 'USD', 'Staff & patient immunization', NULL, timezone('utc', now()) - interval '6 days'),
    (v_clinic_id, v_item_flu,    v_b_flu_1,  v_sup_cold, 'quarantine',  0, 10,  10, 18.75, 'USD', 'Fridge temperature alarm reached 9.4°C overnight', 'QA-TEMP-014', timezone('utc', now()) - interval '1 day'),
    (v_clinic_id, v_item_gloves, v_b_glv_1,  v_sup_apex, 'receive',    60,  0,  60, 6.80,  'USD', 'Bulk consumables receipt', NULL, timezone('utc', now()) - interval '35 days'),
    (v_clinic_id, v_item_gloves, v_b_glv_1,  v_sup_apex, 'use',       -38, 60,  22, 6.80,  'USD', 'Exam rooms usage', NULL, timezone('utc', now()) - interval '1 day'),
    (v_clinic_id, v_item_syr,    v_b_syr_1,  v_sup_apex, 'receive',    30,  0,  30, 9.40,  'USD', 'Standard supply delivery', NULL, timezone('utc', now()) - interval '14 days'),
    (v_clinic_id, v_item_syr,    v_b_syr_1,  v_sup_apex, 'damage',     -2, 30,  28, 9.40,  'USD', 'Two outer boxes crushed during shelving', NULL, timezone('utc', now()) - interval '5 days'),
    (v_clinic_id, v_item_strep,  v_b_str_1,  v_sup_meds, 'receive',    10,  0,  10, 28.00, 'EUR', 'Diagnostic kits import', NULL, timezone('utc', now()) - interval '180 days'),
    (v_clinic_id, v_item_strep,  v_b_str_1,  v_sup_meds, 'use',        -7, 10,  3,  28.00, 'EUR', 'Rapid testing clinic', NULL, timezone('utc', now()) - interval '25 days'),
    (v_clinic_id, v_item_epi,    v_b_epi_1,  v_sup_apex, 'receive',     8,  0,  8,  112.00,'USD', 'Emergency stock replenishment', NULL, timezone('utc', now()) - interval '40 days'),
    (v_clinic_id, v_item_epi,    v_b_epi_1,  v_sup_apex, 'use',        -3,  8,  5,  112.00,'USD', 'Replaced expired room kits', NULL, timezone('utc', now()) - interval '7 days');

  -- Purchase Orders (1 partially received, 1 submitted)
  INSERT INTO public.purchase_orders (id, clinic_id, supplier_id, po_number, status, currency, order_date, expected_delivery_date, notes, submitted_at) VALUES
    (v_po_1, v_clinic_id, v_sup_apex, 'PO-DEMO-101', 'partially_received', 'USD', CURRENT_DATE - 7, CURRENT_DATE + 2, 'Restock gloves and epinephrine auto-injectors.', timezone('utc', now()) - interval '7 days'),
    (v_po_2, v_clinic_id, v_sup_cold, 'PO-DEMO-102', 'submitted', 'USD', CURRENT_DATE - 2, CURRENT_DATE + 4, 'Urgent insulin cold-chain replenishment.', timezone('utc', now()) - interval '2 days');

  INSERT INTO public.purchase_order_lines (id, clinic_id, purchase_order_id, item_id, ordered_quantity, received_quantity, expected_unit_cost, notes) VALUES
    (v_po1_l1, v_clinic_id, v_po_1, v_item_gloves, 40, 20, 6.80, 'Deliver remaining 20 boxes on Friday.'),
    (v_po1_l2, v_clinic_id, v_po_1, v_item_epi,    6,  0,  110.00, 'Backordered from supplier warehouse.'),
    (v_po2_l1, v_clinic_id, v_po_2, v_item_insul,  20, 0,  42.00, 'Include temperature logger sheet.');

  -- Supplier Invoices & Payments (separate USD & EUR demonstrating multi-currency separation)
  INSERT INTO public.supplier_invoices (id, clinic_id, supplier_id, purchase_order_id, invoice_number, invoice_date, due_date, currency, total_amount, notes) VALUES
    (v_inv_1, v_clinic_id, v_sup_apex, v_po_1, 'INV-APEX-8812', CURRENT_DATE - 12, CURRENT_DATE + 18, 'USD', 1450.00, 'Partial shipment + prior consumables.'),
    (v_inv_2, v_clinic_id, v_sup_cold, NULL,   'INV-NORD-331',  CURRENT_DATE - 20, CURRENT_DATE - 5,  'USD', 630.00,  'Insulin Glargine batch INS-26-C03.'),
    (v_inv_3, v_clinic_id, v_sup_meds, NULL,   'INV-MEDL-902',  CURRENT_DATE - 18, CURRENT_DATE + 12, 'EUR', 280.00,  'Strep A rapid antigen kits (EUR).');

  INSERT INTO public.supplier_payments (clinic_id, supplier_id, invoice_id, payment_date, amount, currency, method, reference, notes) VALUES
    (v_clinic_id, v_sup_apex, v_inv_1, CURRENT_DATE - 5, 800.00, 'USD', 'bank_transfer', 'ACH-449012', 'Partial settlement of INV-APEX-8812.'),
    (v_clinic_id, v_sup_cold, v_inv_2, CURRENT_DATE - 9, 630.00, 'USD', 'card',          'VISA-9921',  'Paid in full.');

  -- Audit Logs
  INSERT INTO public.audit_logs (clinic_id, action, entity_type, entity_id, summary, metadata) VALUES
    (v_clinic_id, 'clinic.created', 'clinic', v_clinic_id, 'Initialized Harborview Family Clinic (DEMO)', jsonb_build_object('is_demo', true)),
    (v_clinic_id, 'stock.quarantine', 'batch', v_b_flu_1, 'Quarantined Quadrivalent Flu Vaccine (Batch FLU-25-Q88)', jsonb_build_object('reason', 'Fridge temperature alarm reached 9.4°C')),
    (v_clinic_id, 'supplier.payment_recorded', 'supplier_payment', NULL, 'Recorded payment of USD 800.00 to Apex Pharma Distributors (DEMO)', jsonb_build_object('reference', 'ACH-449012'));
END $$;

-- =============================================================================
-- OPTIONAL: Attach your own signed-up account as owner of the DEMO clinic.
-- Uncomment and replace 'you@example.com' before running in Supabase SQL Editor.
-- =============================================================================
-- INSERT INTO public.clinic_memberships (clinic_id, user_id, role, is_active)
-- SELECT '11111111-1111-4111-8111-111111111111', p.id, 'owner', true
-- FROM public.profiles p
-- WHERE lower(p.email) = lower('you@example.com')
-- ON CONFLICT (clinic_id, user_id) DO UPDATE SET role = 'owner', is_active = true;
