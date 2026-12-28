-- =============================================================================
-- MedStock: Migration 0002 - Row Level Security (RLS) & Storage Bucket Policies
-- =============================================================================
-- Multi-tenant security model:
--   * Every clinic-scoped table enforces membership via SECURITY DEFINER helpers
--     with locked search_path = public.
--   * Role checks enforce write & financial visibility boundaries in PostgreSQL,
--     NOT just in the browser.
--   * Direct client mutation of stock_movements, audit_logs, and batch quantities
--     is blocked; all stock transitions happen through atomic RPC functions.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- SECURITY DEFINER ROLE & MEMBERSHIP HELPERS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_clinic_role(p_clinic_id uuid)
RETURNS public.clinic_role
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT cm.role
  FROM public.clinic_memberships cm
  JOIN public.clinics c ON c.id = cm.clinic_id
  WHERE cm.clinic_id = p_clinic_id
    AND cm.user_id = auth.uid()
    AND cm.is_active = true
    AND c.is_active = true
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.is_clinic_member(p_clinic_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.get_clinic_role(p_clinic_id) IS NOT NULL;
$$;

CREATE OR REPLACE FUNCTION public.has_clinic_role(p_clinic_id uuid, p_roles public.clinic_role[])
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT coalesce(public.get_clinic_role(p_clinic_id) = ANY(p_roles), false);
$$;

CREATE OR REPLACE FUNCTION public.can_operate_stock(p_clinic_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.has_clinic_role(p_clinic_id, ARRAY['owner', 'manager', 'staff']::public.clinic_role[]);
$$;

CREATE OR REPLACE FUNCTION public.can_manage_clinic(p_clinic_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.has_clinic_role(p_clinic_id, ARRAY['owner', 'manager']::public.clinic_role[]);
$$;

CREATE OR REPLACE FUNCTION public.is_clinic_owner(p_clinic_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.has_clinic_role(p_clinic_id, ARRAY['owner']::public.clinic_role[]);
$$;

CREATE OR REPLACE FUNCTION public.can_view_financials(p_clinic_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT public.has_clinic_role(p_clinic_id, ARRAY['owner', 'manager']::public.clinic_role[]);
$$;

CREATE OR REPLACE FUNCTION public.shares_clinic_with_user(p_target_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.clinic_memberships mine
    JOIN public.clinic_memberships theirs ON theirs.clinic_id = mine.clinic_id
    WHERE mine.user_id = auth.uid()
      AND mine.is_active = true
      AND theirs.user_id = p_target_user_id
  );
$$;

-- -----------------------------------------------------------------------------
-- ENABLE RLS ON ALL TABLES
-- -----------------------------------------------------------------------------
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clinics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clinic_memberships ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clinic_invitations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.suppliers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.purchase_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.purchase_order_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stock_movements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.supplier_invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.supplier_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

-- -----------------------------------------------------------------------------
-- PROFILES
-- -----------------------------------------------------------------------------
CREATE POLICY "profiles_select_self_or_colleague"
  ON public.profiles FOR SELECT
  TO authenticated
  USING (id = auth.uid() OR public.shares_clinic_with_user(id));

CREATE POLICY "profiles_update_self"
  ON public.profiles FOR UPDATE
  TO authenticated
  USING (id = auth.uid())
  WITH CHECK (id = auth.uid());

-- -----------------------------------------------------------------------------
-- CLINICS
-- -----------------------------------------------------------------------------
CREATE POLICY "clinics_select_member"
  ON public.clinics FOR SELECT
  TO authenticated
  USING (public.is_clinic_member(id));

-- Clinic creation happens via create_clinic_with_owner() RPC so ownership is atomic
CREATE POLICY "clinics_update_owner"
  ON public.clinics FOR UPDATE
  TO authenticated
  USING (public.is_clinic_owner(id))
  WITH CHECK (public.is_clinic_owner(id));

-- -----------------------------------------------------------------------------
-- CLINIC MEMBERSHIPS
-- -----------------------------------------------------------------------------
CREATE POLICY "memberships_select_same_clinic"
  ON public.clinic_memberships FOR SELECT
  TO authenticated
  USING (user_id = auth.uid() OR public.is_clinic_member(clinic_id));

-- Mutations go through SECURITY DEFINER RPCs to protect owner continuity & audit logs

-- -----------------------------------------------------------------------------
-- CLINIC INVITATIONS
-- -----------------------------------------------------------------------------
CREATE POLICY "invitations_select_owner_or_recipient"
  ON public.clinic_invitations FOR SELECT
  TO authenticated
  USING (
    public.is_clinic_owner(clinic_id)
    OR lower(email) = lower(coalesce(auth.jwt() ->> 'email', ''))
  );

CREATE POLICY "invitations_insert_owner"
  ON public.clinic_invitations FOR INSERT
  TO authenticated
  WITH CHECK (public.is_clinic_owner(clinic_id) AND role <> 'owner');

CREATE POLICY "invitations_update_owner"
  ON public.clinic_invitations FOR UPDATE
  TO authenticated
  USING (public.is_clinic_owner(clinic_id))
  WITH CHECK (public.is_clinic_owner(clinic_id));

-- -----------------------------------------------------------------------------
-- CATEGORIES
-- -----------------------------------------------------------------------------
CREATE POLICY "categories_select_member"
  ON public.categories FOR SELECT
  TO authenticated
  USING (public.is_clinic_member(clinic_id));

CREATE POLICY "categories_insert_manager"
  ON public.categories FOR INSERT
  TO authenticated
  WITH CHECK (public.can_manage_clinic(clinic_id));

CREATE POLICY "categories_update_manager"
  ON public.categories FOR UPDATE
  TO authenticated
  USING (public.can_manage_clinic(clinic_id))
  WITH CHECK (public.can_manage_clinic(clinic_id));

-- -----------------------------------------------------------------------------
-- SUPPLIERS
-- -----------------------------------------------------------------------------
CREATE POLICY "suppliers_select_member"
  ON public.suppliers FOR SELECT
  TO authenticated
  USING (public.is_clinic_member(clinic_id));

CREATE POLICY "suppliers_insert_manager"
  ON public.suppliers FOR INSERT
  TO authenticated
  WITH CHECK (public.can_manage_clinic(clinic_id));

CREATE POLICY "suppliers_update_manager"
  ON public.suppliers FOR UPDATE
  TO authenticated
  USING (public.can_manage_clinic(clinic_id))
  WITH CHECK (public.can_manage_clinic(clinic_id));

-- -----------------------------------------------------------------------------
-- ITEMS
-- -----------------------------------------------------------------------------
CREATE POLICY "items_select_member"
  ON public.items FOR SELECT
  TO authenticated
  USING (public.is_clinic_member(clinic_id));

CREATE POLICY "items_insert_manager"
  ON public.items FOR INSERT
  TO authenticated
  WITH CHECK (public.can_manage_clinic(clinic_id));

CREATE POLICY "items_update_manager"
  ON public.items FOR UPDATE
  TO authenticated
  USING (public.can_manage_clinic(clinic_id))
  WITH CHECK (public.can_manage_clinic(clinic_id));

-- -----------------------------------------------------------------------------
-- PURCHASE ORDERS & LINES
-- -----------------------------------------------------------------------------
CREATE POLICY "po_select_member"
  ON public.purchase_orders FOR SELECT
  TO authenticated
  USING (public.is_clinic_member(clinic_id));

CREATE POLICY "po_insert_manager"
  ON public.purchase_orders FOR INSERT
  TO authenticated
  WITH CHECK (public.can_manage_clinic(clinic_id));

CREATE POLICY "po_update_manager"
  ON public.purchase_orders FOR UPDATE
  TO authenticated
  USING (public.can_manage_clinic(clinic_id))
  WITH CHECK (public.can_manage_clinic(clinic_id));

CREATE POLICY "po_lines_select_member"
  ON public.purchase_order_lines FOR SELECT
  TO authenticated
  USING (public.is_clinic_member(clinic_id));

CREATE POLICY "po_lines_insert_manager"
  ON public.purchase_order_lines FOR INSERT
  TO authenticated
  WITH CHECK (public.can_manage_clinic(clinic_id));

CREATE POLICY "po_lines_update_manager"
  ON public.purchase_order_lines FOR UPDATE
  TO authenticated
  USING (public.can_manage_clinic(clinic_id))
  WITH CHECK (public.can_manage_clinic(clinic_id));

-- -----------------------------------------------------------------------------
-- BATCHES (SELECT for members; writes strictly via atomic RPCs)
-- -----------------------------------------------------------------------------
CREATE POLICY "batches_select_member"
  ON public.batches FOR SELECT
  TO authenticated
  USING (public.is_clinic_member(clinic_id));

-- Allow updating ONLY metadata (attachment/notes) via RPC or keep direct writes closed
-- All quantity/status changes go through receive_stock_batch / record_stock_movement / receive_purchase_order.

-- -----------------------------------------------------------------------------
-- STOCK MOVEMENTS (Strictly read-only for clients; immutable ledger)
-- -----------------------------------------------------------------------------
CREATE POLICY "stock_movements_select_member"
  ON public.stock_movements FOR SELECT
  TO authenticated
  USING (public.is_clinic_member(clinic_id));

-- -----------------------------------------------------------------------------
-- SUPPLIER INVOICES & PAYMENTS (Financial data: owner & manager ONLY)
-- -----------------------------------------------------------------------------
CREATE POLICY "invoices_select_financial_roles"
  ON public.supplier_invoices FOR SELECT
  TO authenticated
  USING (public.can_view_financials(clinic_id));

CREATE POLICY "invoices_insert_financial_roles"
  ON public.supplier_invoices FOR INSERT
  TO authenticated
  WITH CHECK (public.can_view_financials(clinic_id));

CREATE POLICY "invoices_update_financial_roles"
  ON public.supplier_invoices FOR UPDATE
  TO authenticated
  USING (public.can_view_financials(clinic_id))
  WITH CHECK (public.can_view_financials(clinic_id));

CREATE POLICY "payments_select_financial_roles"
  ON public.supplier_payments FOR SELECT
  TO authenticated
  USING (public.can_view_financials(clinic_id));

CREATE POLICY "payments_insert_financial_roles"
  ON public.supplier_payments FOR INSERT
  TO authenticated
  WITH CHECK (public.can_view_financials(clinic_id));

-- -----------------------------------------------------------------------------
-- AUDIT LOGS (Owner & manager read-only; written by server RPCs/triggers)
-- -----------------------------------------------------------------------------
CREATE POLICY "audit_logs_select_manager"
  ON public.audit_logs FOR SELECT
  TO authenticated
  USING (public.can_manage_clinic(clinic_id));

-- -----------------------------------------------------------------------------
-- STORAGE BUCKET: batch-documents (private, clinic-scoped folder structure)
-- Path convention: {clinic_id}/{entity_type}/{filename}
-- -----------------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'batch-documents',
  'batch-documents',
  false,
  10485760,
  ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO UPDATE
  SET public = false,
      file_size_limit = EXCLUDED.file_size_limit,
      allowed_mime_types = EXCLUDED.allowed_mime_types;

CREATE POLICY "batch_docs_select_clinic_member"
  ON storage.objects FOR SELECT
  TO authenticated
  USING (
    bucket_id = 'batch-documents'
    AND (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND public.is_clinic_member(((storage.foldername(name))[1])::uuid)
  );

CREATE POLICY "batch_docs_insert_stock_operator"
  ON storage.objects FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'batch-documents'
    AND (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND public.can_operate_stock(((storage.foldername(name))[1])::uuid)
  );

CREATE POLICY "batch_docs_update_manager"
  ON storage.objects FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'batch-documents'
    AND (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND public.can_manage_clinic(((storage.foldername(name))[1])::uuid)
  );

CREATE POLICY "batch_docs_delete_owner"
  ON storage.objects FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'batch-documents'
    AND (storage.foldername(name))[1] ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    AND public.is_clinic_owner(((storage.foldername(name))[1])::uuid)
  );
