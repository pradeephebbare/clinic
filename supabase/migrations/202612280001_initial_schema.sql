-- =============================================================================
-- MedStock: Clinic Inventory & Supply Management
-- Migration 0001: Core Schema, Enums, Constraints, Indexes, and Audit Triggers
-- =============================================================================
-- Notes on denormalization and consistency:
--   1. batches.current_quantity is a transactional running balance kept strictly
--      consistent with SUM(stock_movements.quantity_delta) for that batch.
--      Direct client writes to batches (quantity fields) and stock_movements are
--      blocked by RLS; all mutations go through SECURITY DEFINER RPCs using
--      SELECT ... FOR UPDATE row locking inside a single database transaction.
--   2. purchase_order_lines.received_quantity is updated strictly inside the
--      receive_purchase_order() RPC with FOR UPDATE locking to prevent
--      double-counting or over-receiving across concurrent requests.
--   3. Supplier balances (invoiced, paid, outstanding) are NEVER stored as
--      editable columns; they are derived via SQL views grouped by currency.
-- =============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- -----------------------------------------------------------------------------
-- ENUMS
-- -----------------------------------------------------------------------------
CREATE TYPE public.clinic_role AS ENUM ('owner', 'manager', 'staff', 'viewer');

CREATE TYPE public.batch_status AS ENUM ('active', 'quarantined', 'depleted', 'archived');

CREATE TYPE public.movement_type AS ENUM (
  'receive',
  'use',
  'transfer_out',
  'transfer_in',
  'return_to_supplier',
  'damage',
  'loss',
  'correction',
  'quarantine',
  'release_quarantine'
);

CREATE TYPE public.po_status AS ENUM (
  'draft',
  'submitted',
  'partially_received',
  'received',
  'cancelled'
);

CREATE TYPE public.invoice_status AS ENUM ('open', 'partial', 'paid', 'void');

CREATE TYPE public.payment_method AS ENUM (
  'bank_transfer',
  'card',
  'cash',
  'cheque',
  'upi',
  'other'
);

CREATE TYPE public.invitation_status AS ENUM ('pending', 'accepted', 'revoked', 'expired');

-- -----------------------------------------------------------------------------
-- UTILITY TRIGGER FOR updated_at
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = timezone('utc', now());
  RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- 1. PROFILES (1:1 with auth.users)
-- -----------------------------------------------------------------------------
CREATE TABLE public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email text NOT NULL,
  full_name text NOT NULL DEFAULT '',
  phone text,
  avatar_url text,
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc', now())
);

CREATE INDEX idx_profiles_email ON public.profiles (lower(email));

CREATE TRIGGER trg_profiles_updated_at
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Auto-create profile when a user signs up through Supabase Auth
CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.profiles (id, email, full_name)
  VALUES (
    NEW.id,
    coalesce(NEW.email, ''),
    coalesce(NEW.raw_user_meta_data ->> 'full_name', split_part(coalesce(NEW.email, ''), '@', 1))
  )
  ON CONFLICT (id) DO UPDATE
    SET email = EXCLUDED.email,
        full_name = CASE
          WHEN public.profiles.full_name = '' THEN EXCLUDED.full_name
          ELSE public.profiles.full_name
        END;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_auth_user();

-- -----------------------------------------------------------------------------
-- 2. CLINICS (Tenant root)
-- -----------------------------------------------------------------------------
CREATE TABLE public.clinics (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (char_length(trim(name)) BETWEEN 2 AND 120),
  code text,
  address text,
  phone text,
  email text,
  timezone text NOT NULL DEFAULT 'UTC',
  default_currency char(3) NOT NULL DEFAULT 'USD' CHECK (default_currency ~ '^[A-Z]{3}$'),
  expiry_warning_days integer NOT NULL DEFAULT 30 CHECK (expiry_warning_days BETWEEN 1 AND 365),
  allow_negative_stock boolean NOT NULL DEFAULT false,
  is_demo boolean NOT NULL DEFAULT false,
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc', now())
);

CREATE TRIGGER trg_clinics_updated_at
  BEFORE UPDATE ON public.clinics
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- -----------------------------------------------------------------------------
-- 3. CLINIC MEMBERSHIPS & INVITATIONS
-- -----------------------------------------------------------------------------
CREATE TABLE public.clinic_memberships (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id uuid NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  role public.clinic_role NOT NULL DEFAULT 'staff',
  is_active boolean NOT NULL DEFAULT true,
  invited_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  UNIQUE (clinic_id, user_id)
);

CREATE INDEX idx_clinic_memberships_user ON public.clinic_memberships (user_id, is_active);
CREATE INDEX idx_clinic_memberships_clinic ON public.clinic_memberships (clinic_id, is_active);

CREATE TRIGGER trg_clinic_memberships_updated_at
  BEFORE UPDATE ON public.clinic_memberships
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.clinic_invitations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id uuid NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  email text NOT NULL,
  role public.clinic_role NOT NULL CHECK (role <> 'owner'),
  token uuid NOT NULL DEFAULT gen_random_uuid(),
  status public.invitation_status NOT NULL DEFAULT 'pending',
  invited_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  accepted_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  expires_at timestamptz NOT NULL DEFAULT (timezone('utc', now()) + interval '7 days'),
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc', now())
);

CREATE UNIQUE INDEX idx_clinic_invitations_token ON public.clinic_invitations (token);
CREATE INDEX idx_clinic_invitations_clinic_status ON public.clinic_invitations (clinic_id, status);
CREATE UNIQUE INDEX idx_clinic_invitations_pending_email
  ON public.clinic_invitations (clinic_id, lower(email))
  WHERE status = 'pending';

CREATE TRIGGER trg_clinic_invitations_updated_at
  BEFORE UPDATE ON public.clinic_invitations
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- -----------------------------------------------------------------------------
-- 4. CATEGORIES
-- -----------------------------------------------------------------------------
CREATE TABLE public.categories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id uuid NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  name text NOT NULL CHECK (char_length(trim(name)) BETWEEN 1 AND 80),
  description text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc', now())
);

CREATE UNIQUE INDEX idx_categories_clinic_name ON public.categories (clinic_id, lower(trim(name)));

CREATE TRIGGER trg_categories_updated_at
  BEFORE UPDATE ON public.categories
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- -----------------------------------------------------------------------------
-- 5. SUPPLIERS
-- -----------------------------------------------------------------------------
CREATE TABLE public.suppliers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id uuid NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  name text NOT NULL CHECK (char_length(trim(name)) BETWEEN 1 AND 120),
  contact_person text,
  phone text,
  email text,
  address text,
  default_currency char(3) NOT NULL DEFAULT 'USD' CHECK (default_currency ~ '^[A-Z]{3}$'),
  payment_terms_days integer NOT NULL DEFAULT 30 CHECK (payment_terms_days BETWEEN 0 AND 365),
  notes text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc', now())
);

CREATE INDEX idx_suppliers_clinic_active ON public.suppliers (clinic_id, is_active);
CREATE UNIQUE INDEX idx_suppliers_clinic_name ON public.suppliers (clinic_id, lower(trim(name)));

CREATE TRIGGER trg_suppliers_updated_at
  BEFORE UPDATE ON public.suppliers
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- -----------------------------------------------------------------------------
-- 6. ITEMS (Catalog / SKU)
-- -----------------------------------------------------------------------------
CREATE TABLE public.items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id uuid NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  category_id uuid REFERENCES public.categories(id) ON DELETE SET NULL,
  preferred_supplier_id uuid REFERENCES public.suppliers(id) ON DELETE SET NULL,
  sku text NOT NULL CHECK (char_length(trim(sku)) BETWEEN 1 AND 64),
  name text NOT NULL CHECK (char_length(trim(name)) BETWEEN 1 AND 160),
  description text,
  unit_of_measure text NOT NULL DEFAULT 'unit' CHECK (char_length(trim(unit_of_measure)) BETWEEN 1 AND 40),
  pack_size text,
  reorder_threshold numeric(14, 3) NOT NULL DEFAULT 0 CHECK (reorder_threshold >= 0),
  storage_instructions text,
  requires_refrigeration boolean NOT NULL DEFAULT false,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc', now())
);

CREATE UNIQUE INDEX idx_items_clinic_sku ON public.items (clinic_id, lower(trim(sku)));
CREATE INDEX idx_items_clinic_active ON public.items (clinic_id, is_active);
CREATE INDEX idx_items_clinic_category ON public.items (clinic_id, category_id);
CREATE INDEX idx_items_clinic_supplier ON public.items (clinic_id, preferred_supplier_id);

CREATE TRIGGER trg_items_updated_at
  BEFORE UPDATE ON public.items
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- -----------------------------------------------------------------------------
-- 7. PURCHASE ORDERS & LINES
-- -----------------------------------------------------------------------------
CREATE TABLE public.purchase_orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id uuid NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  supplier_id uuid NOT NULL REFERENCES public.suppliers(id) ON DELETE RESTRICT,
  po_number text NOT NULL CHECK (char_length(trim(po_number)) BETWEEN 1 AND 64),
  status public.po_status NOT NULL DEFAULT 'draft',
  currency char(3) NOT NULL DEFAULT 'USD' CHECK (currency ~ '^[A-Z]{3}$'),
  order_date date NOT NULL DEFAULT CURRENT_DATE,
  expected_delivery_date date,
  notes text,
  submitted_at timestamptz,
  cancelled_at timestamptz,
  created_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  CHECK (expected_delivery_date IS NULL OR expected_delivery_date >= order_date)
);

CREATE UNIQUE INDEX idx_po_clinic_number ON public.purchase_orders (clinic_id, lower(trim(po_number)));
CREATE INDEX idx_po_clinic_status ON public.purchase_orders (clinic_id, status);
CREATE INDEX idx_po_clinic_supplier ON public.purchase_orders (clinic_id, supplier_id);

CREATE TRIGGER trg_purchase_orders_updated_at
  BEFORE UPDATE ON public.purchase_orders
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.purchase_order_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id uuid NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  purchase_order_id uuid NOT NULL REFERENCES public.purchase_orders(id) ON DELETE CASCADE,
  item_id uuid NOT NULL REFERENCES public.items(id) ON DELETE RESTRICT,
  ordered_quantity numeric(14, 3) NOT NULL CHECK (ordered_quantity > 0),
  received_quantity numeric(14, 3) NOT NULL DEFAULT 0 CHECK (received_quantity >= 0),
  expected_unit_cost numeric(14, 4) NOT NULL DEFAULT 0 CHECK (expected_unit_cost >= 0),
  notes text,
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  CHECK (received_quantity <= ordered_quantity)
);

CREATE INDEX idx_po_lines_order ON public.purchase_order_lines (purchase_order_id);
CREATE INDEX idx_po_lines_clinic_item ON public.purchase_order_lines (clinic_id, item_id);

CREATE TRIGGER trg_purchase_order_lines_updated_at
  BEFORE UPDATE ON public.purchase_order_lines
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- -----------------------------------------------------------------------------
-- 8. BATCHES (Lots tracked per item)
-- -----------------------------------------------------------------------------
CREATE TABLE public.batches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id uuid NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  item_id uuid NOT NULL REFERENCES public.items(id) ON DELETE RESTRICT,
  supplier_id uuid REFERENCES public.suppliers(id) ON DELETE SET NULL,
  purchase_order_line_id uuid REFERENCES public.purchase_order_lines(id) ON DELETE SET NULL,
  batch_number text NOT NULL CHECK (char_length(trim(batch_number)) BETWEEN 1 AND 80),
  expiry_date date,
  received_date date NOT NULL DEFAULT CURRENT_DATE,
  quantity_received numeric(14, 3) NOT NULL CHECK (quantity_received >= 0),
  -- Maintained exclusively by atomic SECURITY DEFINER RPCs with FOR UPDATE locking
  current_quantity numeric(14, 3) NOT NULL DEFAULT 0,
  unit_cost numeric(14, 4) NOT NULL DEFAULT 0 CHECK (unit_cost >= 0),
  currency char(3) NOT NULL DEFAULT 'USD' CHECK (currency ~ '^[A-Z]{3}$'),
  status public.batch_status NOT NULL DEFAULT 'active',
  attachment_path text,
  attachment_name text,
  notes text,
  created_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc', now())
);

CREATE UNIQUE INDEX idx_batches_clinic_item_lot
  ON public.batches (clinic_id, item_id, lower(trim(batch_number)));
CREATE INDEX idx_batches_clinic_expiry ON public.batches (clinic_id, expiry_date) WHERE status <> 'archived';
CREATE INDEX idx_batches_clinic_item_status ON public.batches (clinic_id, item_id, status);
CREATE INDEX idx_batches_clinic_supplier ON public.batches (clinic_id, supplier_id);

CREATE TRIGGER trg_batches_updated_at
  BEFORE UPDATE ON public.batches
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- -----------------------------------------------------------------------------
-- 9. STOCK MOVEMENTS (Strictly immutable audit ledger)
-- -----------------------------------------------------------------------------
CREATE TABLE public.stock_movements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id uuid NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  item_id uuid NOT NULL REFERENCES public.items(id) ON DELETE RESTRICT,
  batch_id uuid NOT NULL REFERENCES public.batches(id) ON DELETE RESTRICT,
  purchase_order_id uuid REFERENCES public.purchase_orders(id) ON DELETE SET NULL,
  supplier_id uuid REFERENCES public.suppliers(id) ON DELETE SET NULL,
  movement_type public.movement_type NOT NULL,
  quantity_delta numeric(14, 3) NOT NULL,
  quantity_before numeric(14, 3) NOT NULL,
  quantity_after numeric(14, 3) NOT NULL,
  unit_cost numeric(14, 4) CHECK (unit_cost IS NULL OR unit_cost >= 0),
  currency char(3) CHECK (currency IS NULL OR currency ~ '^[A-Z]{3}$'),
  reason text,
  reference text,
  performed_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  performed_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  CHECK (quantity_after = quantity_before + quantity_delta)
);

CREATE INDEX idx_movements_clinic_performed_at ON public.stock_movements (clinic_id, performed_at DESC);
CREATE INDEX idx_movements_clinic_item ON public.stock_movements (clinic_id, item_id, performed_at DESC);
CREATE INDEX idx_movements_clinic_batch ON public.stock_movements (clinic_id, batch_id, performed_at DESC);
CREATE INDEX idx_movements_clinic_type ON public.stock_movements (clinic_id, movement_type);

-- Enforce immutability of stock_movements even for privileged database roles
CREATE OR REPLACE FUNCTION public.prevent_immutable_modification()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'Records in % are immutable and cannot be modified or deleted.', TG_TABLE_NAME
    USING ERRCODE = '42501';
END;
$$;

CREATE TRIGGER trg_stock_movements_immutable
  BEFORE UPDATE OR DELETE ON public.stock_movements
  FOR EACH ROW EXECUTE FUNCTION public.prevent_immutable_modification();

-- -----------------------------------------------------------------------------
-- 10. SUPPLIER INVOICES & PAYMENTS
-- -----------------------------------------------------------------------------
CREATE TABLE public.supplier_invoices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id uuid NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  supplier_id uuid NOT NULL REFERENCES public.suppliers(id) ON DELETE RESTRICT,
  purchase_order_id uuid REFERENCES public.purchase_orders(id) ON DELETE SET NULL,
  invoice_number text NOT NULL CHECK (char_length(trim(invoice_number)) BETWEEN 1 AND 80),
  invoice_date date NOT NULL DEFAULT CURRENT_DATE,
  due_date date,
  currency char(3) NOT NULL DEFAULT 'USD' CHECK (currency ~ '^[A-Z]{3}$'),
  total_amount numeric(14, 2) NOT NULL CHECK (total_amount >= 0),
  is_void boolean NOT NULL DEFAULT false,
  attachment_path text,
  attachment_name text,
  notes text,
  created_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  updated_at timestamptz NOT NULL DEFAULT timezone('utc', now()),
  CHECK (due_date IS NULL OR due_date >= invoice_date)
);

CREATE UNIQUE INDEX idx_supplier_invoices_clinic_num
  ON public.supplier_invoices (clinic_id, supplier_id, lower(trim(invoice_number)));
CREATE INDEX idx_supplier_invoices_clinic_supplier ON public.supplier_invoices (clinic_id, supplier_id);
CREATE INDEX idx_supplier_invoices_clinic_due ON public.supplier_invoices (clinic_id, due_date) WHERE NOT is_void;

CREATE TRIGGER trg_supplier_invoices_updated_at
  BEFORE UPDATE ON public.supplier_invoices
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

CREATE TABLE public.supplier_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id uuid NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  supplier_id uuid NOT NULL REFERENCES public.suppliers(id) ON DELETE RESTRICT,
  invoice_id uuid REFERENCES public.supplier_invoices(id) ON DELETE RESTRICT,
  payment_date date NOT NULL DEFAULT CURRENT_DATE,
  amount numeric(14, 2) NOT NULL CHECK (amount > 0),
  currency char(3) NOT NULL DEFAULT 'USD' CHECK (currency ~ '^[A-Z]{3}$'),
  method public.payment_method NOT NULL DEFAULT 'bank_transfer',
  reference text,
  notes text,
  created_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now())
);

CREATE INDEX idx_supplier_payments_clinic_supplier ON public.supplier_payments (clinic_id, supplier_id, payment_date DESC);
CREATE INDEX idx_supplier_payments_invoice ON public.supplier_payments (invoice_id);

-- Prevent currency mismatch between a payment and its linked invoice
CREATE OR REPLACE FUNCTION public.validate_payment_currency()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
  v_invoice_currency char(3);
  v_invoice_clinic uuid;
  v_invoice_supplier uuid;
  v_invoice_void boolean;
BEGIN
  IF NEW.invoice_id IS NOT NULL THEN
    SELECT currency, clinic_id, supplier_id, is_void
      INTO v_invoice_currency, v_invoice_clinic, v_invoice_supplier, v_invoice_void
    FROM public.supplier_invoices
    WHERE id = NEW.invoice_id;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Linked invoice does not exist.';
    END IF;
    IF v_invoice_clinic <> NEW.clinic_id THEN
      RAISE EXCEPTION 'Invoice belongs to a different clinic.';
    END IF;
    IF v_invoice_supplier <> NEW.supplier_id THEN
      RAISE EXCEPTION 'Invoice belongs to a different supplier.';
    END IF;
    IF v_invoice_void THEN
      RAISE EXCEPTION 'Cannot record a payment against a voided invoice.';
    END IF;
    IF v_invoice_currency <> NEW.currency THEN
      RAISE EXCEPTION 'Payment currency (%) must match invoice currency (%).', NEW.currency, v_invoice_currency;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_supplier_payments_validate
  BEFORE INSERT OR UPDATE ON public.supplier_payments
  FOR EACH ROW EXECUTE FUNCTION public.validate_payment_currency();

-- -----------------------------------------------------------------------------
-- 11. AUDIT LOGS (Immutable record of critical actions)
-- -----------------------------------------------------------------------------
CREATE TABLE public.audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  clinic_id uuid NOT NULL REFERENCES public.clinics(id) ON DELETE CASCADE,
  actor_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  action text NOT NULL,
  entity_type text NOT NULL,
  entity_id uuid,
  summary text NOT NULL,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT timezone('utc', now())
);

CREATE INDEX idx_audit_logs_clinic_created ON public.audit_logs (clinic_id, created_at DESC);
CREATE INDEX idx_audit_logs_clinic_entity ON public.audit_logs (clinic_id, entity_type, entity_id);

CREATE TRIGGER trg_audit_logs_immutable
  BEFORE UPDATE OR DELETE ON public.audit_logs
  FOR EACH ROW EXECUTE FUNCTION public.prevent_immutable_modification();

-- -----------------------------------------------------------------------------
-- 12. TENANT-CONSISTENCY TRIGGERS (Prevent cross-clinic FK spoofing)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.enforce_same_clinic_item()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.category_id IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.categories WHERE id = NEW.category_id AND clinic_id = NEW.clinic_id) THEN
      RAISE EXCEPTION 'Category must belong to the same clinic.';
    END IF;
  END IF;
  IF NEW.preferred_supplier_id IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.suppliers WHERE id = NEW.preferred_supplier_id AND clinic_id = NEW.clinic_id) THEN
      RAISE EXCEPTION 'Preferred supplier must belong to the same clinic.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_items_same_clinic
  BEFORE INSERT OR UPDATE ON public.items
  FOR EACH ROW EXECUTE FUNCTION public.enforce_same_clinic_item();

CREATE OR REPLACE FUNCTION public.enforce_same_clinic_batch()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.items WHERE id = NEW.item_id AND clinic_id = NEW.clinic_id) THEN
    RAISE EXCEPTION 'Item must belong to the same clinic.';
  END IF;
  IF NEW.supplier_id IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.suppliers WHERE id = NEW.supplier_id AND clinic_id = NEW.clinic_id) THEN
      RAISE EXCEPTION 'Supplier must belong to the same clinic.';
    END IF;
  END IF;
  IF NEW.purchase_order_line_id IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.purchase_order_lines WHERE id = NEW.purchase_order_line_id AND clinic_id = NEW.clinic_id) THEN
      RAISE EXCEPTION 'Purchase order line must belong to the same clinic.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_batches_same_clinic
  BEFORE INSERT OR UPDATE ON public.batches
  FOR EACH ROW EXECUTE FUNCTION public.enforce_same_clinic_batch();

CREATE OR REPLACE FUNCTION public.enforce_same_clinic_po_line()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.purchase_orders WHERE id = NEW.purchase_order_id AND clinic_id = NEW.clinic_id) THEN
    RAISE EXCEPTION 'Purchase order must belong to the same clinic.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.items WHERE id = NEW.item_id AND clinic_id = NEW.clinic_id) THEN
    RAISE EXCEPTION 'Item must belong to the same clinic.';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_po_lines_same_clinic
  BEFORE INSERT OR UPDATE ON public.purchase_order_lines
  FOR EACH ROW EXECUTE FUNCTION public.enforce_same_clinic_po_line();

-- -----------------------------------------------------------------------------
-- 13. DERIVED VIEWS (security_invoker = true so caller RLS applies!)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW public.item_stock_summary
WITH (security_invoker = true)
AS
SELECT
  i.id AS item_id,
  i.clinic_id,
  i.sku,
  i.name,
  i.category_id,
  i.preferred_supplier_id,
  i.unit_of_measure,
  i.pack_size,
  i.reorder_threshold,
  i.requires_refrigeration,
  i.is_active,
  -- Usable stock: active batches that have NOT expired and have positive quantity
  coalesce(sum(
    CASE
      WHEN b.status = 'active' AND (b.expiry_date IS NULL OR b.expiry_date >= CURRENT_DATE) AND b.current_quantity > 0
      THEN b.current_quantity
      ELSE 0
    END
  ), 0) AS usable_quantity,
  -- Net stock across active non-archived batches (can show negative if allowed)
  coalesce(sum(
    CASE WHEN b.status = 'active' THEN b.current_quantity ELSE 0 END
  ), 0) AS total_active_quantity,
  coalesce(sum(
    CASE
      WHEN b.status = 'active' AND b.expiry_date IS NOT NULL AND b.expiry_date < CURRENT_DATE AND b.current_quantity > 0
      THEN b.current_quantity
      ELSE 0
    END
  ), 0) AS expired_quantity,
  coalesce(sum(
    CASE
      WHEN b.status = 'quarantined' AND b.current_quantity > 0
      THEN b.current_quantity
      ELSE 0
    END
  ), 0) AS quarantined_quantity,
  coalesce(sum(
    CASE
      WHEN b.status = 'active'
       AND b.expiry_date IS NOT NULL
       AND b.expiry_date >= CURRENT_DATE
       AND b.expiry_date <= (CURRENT_DATE + c.expiry_warning_days)
       AND b.current_quantity > 0
      THEN b.current_quantity
      ELSE 0
    END
  ), 0) AS expiring_soon_quantity,
  min(
    CASE
      WHEN b.status = 'active' AND b.current_quantity > 0 AND b.expiry_date >= CURRENT_DATE
      THEN b.expiry_date
    END
  ) AS next_expiry_date,
  count(DISTINCT b.id) FILTER (WHERE b.status IN ('active', 'quarantined') AND b.current_quantity > 0) AS active_batch_count
FROM public.items i
JOIN public.clinics c ON c.id = i.clinic_id
LEFT JOIN public.batches b ON b.item_id = i.id AND b.clinic_id = i.clinic_id
GROUP BY i.id, c.expiry_warning_days;

-- Supplier balances grouped strictly by (clinic_id, supplier_id, currency)
-- Never mixes currencies into one total.
CREATE OR REPLACE VIEW public.supplier_balance_summary
WITH (security_invoker = true)
AS
WITH inv AS (
  SELECT
    clinic_id,
    supplier_id,
    currency,
    coalesce(sum(total_amount), 0) AS total_invoiced,
    count(*) AS invoice_count,
    min(due_date) FILTER (WHERE due_date IS NOT NULL) AS earliest_due_date
  FROM public.supplier_invoices
  WHERE NOT is_void
  GROUP BY clinic_id, supplier_id, currency
),
pay AS (
  SELECT
    clinic_id,
    supplier_id,
    currency,
    coalesce(sum(amount), 0) AS total_paid,
    count(*) AS payment_count
  FROM public.supplier_payments
  GROUP BY clinic_id, supplier_id, currency
),
keys AS (
  SELECT clinic_id, supplier_id, currency FROM inv
  UNION
  SELECT clinic_id, supplier_id, currency FROM pay
)
SELECT
  k.clinic_id,
  k.supplier_id,
  k.currency,
  coalesce(inv.total_invoiced, 0)::numeric(14, 2) AS total_invoiced,
  coalesce(pay.total_paid, 0)::numeric(14, 2) AS total_paid,
  (coalesce(inv.total_invoiced, 0) - coalesce(pay.total_paid, 0))::numeric(14, 2) AS outstanding_balance,
  coalesce(inv.invoice_count, 0)::bigint AS invoice_count,
  coalesce(pay.payment_count, 0)::bigint AS payment_count,
  inv.earliest_due_date
FROM keys k
LEFT JOIN inv USING (clinic_id, supplier_id, currency)
LEFT JOIN pay USING (clinic_id, supplier_id, currency);
