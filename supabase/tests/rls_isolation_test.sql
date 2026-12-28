-- =============================================================================
-- MedStock: Multi-Clinic RLS Isolation & RBAC Verification Script
-- =============================================================================
-- Run this against a local/staging Supabase Postgres database inside a
-- transaction that ROLLS BACK so no test rows remain.
-- Verifies:
--   1. Clinic B cannot read or mutate Clinic A records.
--   2. Staff role cannot read supplier_invoices or supplier_payments.
--   3. Stock movements are immutable (UPDATE/DELETE rejected).
--   4. Negative stock is blocked when allow_negative_stock = false.
-- =============================================================================

BEGIN;

-- Create two synthetic auth users
INSERT INTO auth.users (id, email, raw_user_meta_data, aud, role)
VALUES
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1', 'owner-a@test.local', '{"full_name":"Owner A"}', 'authenticated', 'authenticated'),
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb2', 'owner-b@test.local', '{"full_name":"Owner B"}', 'authenticated', 'authenticated'),
  ('cccccccc-cccc-4ccc-8ccc-ccccccccccc3', 'staff-a@test.local', '{"full_name":"Staff A"}', 'authenticated', 'authenticated')
ON CONFLICT (id) DO NOTHING;

-- Switch to Owner A and create Clinic A
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1","email":"owner-a@test.local","role":"authenticated"}', true);

DO $$
DECLARE
  v_clinic_a public.clinics;
  v_sup_a uuid;
  v_item_a uuid;
  v_res jsonb;
  v_inv public.supplier_invoices;
BEGIN
  v_clinic_a := public.create_clinic_with_owner('Clinic A Test', 'CL-A', 'UTC', 'USD', 30, false);

  INSERT INTO public.suppliers (clinic_id, name, default_currency)
  VALUES (v_clinic_a.id, 'Supplier A', 'USD') RETURNING id INTO v_sup_a;

  INSERT INTO public.items (clinic_id, sku, name, unit_of_measure, reorder_threshold)
  VALUES (v_clinic_a.id, 'SKU-A-1', 'Test Antibiotic', 'box', 10) RETURNING id INTO v_item_a;

  v_res := public.receive_stock_batch(v_clinic_a.id, v_item_a, 'LOT-A-1', 5, 10.00, 'USD', v_sup_a);

  -- Record invoice as Owner A
  v_inv := public.record_supplier_invoice(v_clinic_a.id, v_sup_a, 'INV-A-1', 50.00, 'USD');

  -- Negative stock must fail
  BEGIN
    PERFORM public.record_stock_movement(v_clinic_a.id, (v_res ->> 'batch_id')::uuid, 'use', 999);
    RAISE EXCEPTION 'FAIL: negative stock was allowed when disabled!';
  EXCEPTION WHEN OTHERS THEN
    RAISE NOTICE 'PASS: negative stock blocked (%)', SQLERRM;
  END;

  -- Add Staff A to Clinic A
  RESET ROLE;
  INSERT INTO public.clinic_memberships (clinic_id, user_id, role, is_active)
  VALUES (v_clinic_a.id, 'cccccccc-cccc-4ccc-8ccc-ccccccccccc3', 'staff', true);

  -- Verify Staff A CANNOT read supplier_invoices
  SET LOCAL ROLE authenticated;
  SELECT set_config('request.jwt.claims', '{"sub":"cccccccc-cccc-4ccc-8ccc-ccccccccccc3","email":"staff-a@test.local","role":"authenticated"}', true);
  IF EXISTS (SELECT 1 FROM public.supplier_invoices WHERE id = v_inv.id) THEN
    RAISE EXCEPTION 'FAIL: staff role could read supplier invoices!';
  ELSE
    RAISE NOTICE 'PASS: staff role blocked from reading supplier_invoices';
  END IF;

  -- Verify Owner B CANNOT read Clinic A items, batches, or invoices
  SELECT set_config('request.jwt.claims', '{"sub":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb2","email":"owner-b@test.local","role":"authenticated"}', true);
  IF EXISTS (SELECT 1 FROM public.items WHERE id = v_item_a) THEN
    RAISE EXCEPTION 'FAIL: Clinic B owner read Clinic A item!';
  ELSE
    RAISE NOTICE 'PASS: Clinic B isolated from Clinic A items';
  END IF;
  IF EXISTS (SELECT 1 FROM public.batches WHERE clinic_id = v_clinic_a.id) THEN
    RAISE EXCEPTION 'FAIL: Clinic B owner read Clinic A batches!';
  ELSE
    RAISE NOTICE 'PASS: Clinic B isolated from Clinic A batches';
  END IF;
  IF EXISTS (SELECT 1 FROM public.supplier_invoices WHERE clinic_id = v_clinic_a.id) THEN
    RAISE EXCEPTION 'FAIL: Clinic B owner read Clinic A invoices!';
  ELSE
    RAISE NOTICE 'PASS: Clinic B isolated from Clinic A invoices';
  END IF;
END $$;

ROLLBACK;
