-- =============================================================================
-- MedStock: Migration 0003 - Atomic Transactional RPCs & Audit Triggers
-- =============================================================================
-- All stock mutations, PO receipts, invitations, role changes, clinic settings,
-- and supplier financial postings run inside SECURITY DEFINER functions with
-- explicit auth.uid() + clinic membership + role checks and locked search_path.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- INTERNAL AUDIT HELPER
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.write_audit_log(
  p_clinic_id uuid,
  p_action text,
  p_entity_type text,
  p_entity_id uuid,
  p_summary text,
  p_metadata jsonb DEFAULT '{}'::jsonb
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.audit_logs (
    clinic_id, actor_id, action, entity_type, entity_id, summary, metadata
  ) VALUES (
    p_clinic_id, auth.uid(), p_action, p_entity_type, p_entity_id, p_summary, coalesce(p_metadata, '{}'::jsonb)
  );
END;
$$;

-- Revoke direct execution from public clients
REVOKE ALL ON FUNCTION public.write_audit_log(uuid, text, text, uuid, text, jsonb) FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- AUTOMATIC AUDIT TRIGGERS FOR ITEMS & SUPPLIERS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.audit_item_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.audit_logs (clinic_id, actor_id, action, entity_type, entity_id, summary, metadata)
    VALUES (NEW.clinic_id, auth.uid(), 'item.created', 'item', NEW.id,
      format('Added item %s (%s)', NEW.name, NEW.sku),
      jsonb_build_object('sku', NEW.sku, 'reorder_threshold', NEW.reorder_threshold));
  ELSIF TG_OP = 'UPDATE' THEN
    INSERT INTO public.audit_logs (clinic_id, actor_id, action, entity_type, entity_id, summary, metadata)
    VALUES (NEW.clinic_id, auth.uid(),
      CASE WHEN OLD.is_active AND NOT NEW.is_active THEN 'item.archived'
           WHEN NOT OLD.is_active AND NEW.is_active THEN 'item.restored'
           ELSE 'item.updated' END,
      'item', NEW.id,
      format('Updated item %s (%s)', NEW.name, NEW.sku),
      jsonb_build_object(
        'before', jsonb_build_object('name', OLD.name, 'reorder_threshold', OLD.reorder_threshold, 'is_active', OLD.is_active, 'requires_refrigeration', OLD.requires_refrigeration),
        'after', jsonb_build_object('name', NEW.name, 'reorder_threshold', NEW.reorder_threshold, 'is_active', NEW.is_active, 'requires_refrigeration', NEW.requires_refrigeration)
      ));
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_items_audit
  AFTER INSERT OR UPDATE ON public.items
  FOR EACH ROW EXECUTE FUNCTION public.audit_item_change();

CREATE OR REPLACE FUNCTION public.audit_supplier_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.audit_logs (clinic_id, actor_id, action, entity_type, entity_id, summary, metadata)
    VALUES (NEW.clinic_id, auth.uid(), 'supplier.created', 'supplier', NEW.id,
      format('Added supplier %s', NEW.name),
      jsonb_build_object('currency', NEW.default_currency));
  ELSIF TG_OP = 'UPDATE' THEN
    INSERT INTO public.audit_logs (clinic_id, actor_id, action, entity_type, entity_id, summary, metadata)
    VALUES (NEW.clinic_id, auth.uid(),
      CASE WHEN OLD.is_active AND NOT NEW.is_active THEN 'supplier.archived'
           WHEN NOT OLD.is_active AND NEW.is_active THEN 'supplier.restored'
           ELSE 'supplier.updated' END,
      'supplier', NEW.id,
      format('Updated supplier %s', NEW.name),
      jsonb_build_object('is_active', NEW.is_active, 'default_currency', NEW.default_currency));
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_suppliers_audit
  AFTER INSERT OR UPDATE ON public.suppliers
  FOR EACH ROW EXECUTE FUNCTION public.audit_supplier_change();

-- -----------------------------------------------------------------------------
-- 1. CREATE CLINIC WITH OWNER (Onboarding)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_clinic_with_owner(
  p_name text,
  p_code text DEFAULT NULL,
  p_timezone text DEFAULT 'UTC',
  p_currency char(3) DEFAULT 'USD',
  p_expiry_warning_days integer DEFAULT 30,
  p_allow_negative_stock boolean DEFAULT false,
  p_address text DEFAULT NULL,
  p_phone text DEFAULT NULL,
  p_email text DEFAULT NULL
)
RETURNS public.clinics
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_clinic public.clinics;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  IF char_length(trim(coalesce(p_name, ''))) < 2 THEN
    RAISE EXCEPTION 'Clinic name must be at least 2 characters.' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.clinics (
    name, code, timezone, default_currency, expiry_warning_days,
    allow_negative_stock, address, phone, email, created_by
  ) VALUES (
    trim(p_name),
    nullif(trim(coalesce(p_code, '')), ''),
    coalesce(nullif(trim(p_timezone), ''), 'UTC'),
    upper(coalesce(p_currency, 'USD'))::char(3),
    coalesce(p_expiry_warning_days, 30),
    coalesce(p_allow_negative_stock, false),
    nullif(trim(coalesce(p_address, '')), ''),
    nullif(trim(coalesce(p_phone, '')), ''),
    nullif(trim(coalesce(p_email, '')), ''),
    v_user_id
  )
  RETURNING * INTO v_clinic;

  INSERT INTO public.clinic_memberships (clinic_id, user_id, role, is_active, invited_by)
  VALUES (v_clinic.id, v_user_id, 'owner', true, v_user_id);

  -- Starter categories to make onboarding immediately useful
  INSERT INTO public.categories (clinic_id, name, description)
  VALUES
    (v_clinic.id, 'Medications', 'Prescription and over-the-counter medicines'),
    (v_clinic.id, 'Vaccines & Cold Chain', 'Temperature-sensitive vaccines and biologics'),
    (v_clinic.id, 'Consumables', 'Syringes, gloves, gauze, swabs, and single-use items'),
    (v_clinic.id, 'Diagnostics', 'Rapid tests, strips, and lab reagents')
  ON CONFLICT DO NOTHING;

  PERFORM public.write_audit_log(
    v_clinic.id,
    'clinic.created',
    'clinic',
    v_clinic.id,
    format('Created clinic %s', v_clinic.name),
    jsonb_build_object('currency', v_clinic.default_currency, 'timezone', v_clinic.timezone)
  );

  RETURN v_clinic;
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. UPDATE CLINIC SETTINGS (Owner only)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.update_clinic_settings(
  p_clinic_id uuid,
  p_name text,
  p_code text,
  p_address text,
  p_phone text,
  p_email text,
  p_timezone text,
  p_default_currency char(3),
  p_expiry_warning_days integer,
  p_allow_negative_stock boolean
)
RETURNS public.clinics
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_before public.clinics;
  v_after public.clinics;
BEGIN
  IF NOT public.is_clinic_owner(p_clinic_id) THEN
    RAISE EXCEPTION 'Only clinic owners can update clinic settings.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_before FROM public.clinics WHERE id = p_clinic_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Clinic not found.' USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.clinics
  SET name = trim(p_name),
      code = nullif(trim(coalesce(p_code, '')), ''),
      address = nullif(trim(coalesce(p_address, '')), ''),
      phone = nullif(trim(coalesce(p_phone, '')), ''),
      email = nullif(trim(coalesce(p_email, '')), ''),
      timezone = trim(p_timezone),
      default_currency = upper(p_default_currency)::char(3),
      expiry_warning_days = p_expiry_warning_days,
      allow_negative_stock = p_allow_negative_stock
  WHERE id = p_clinic_id
  RETURNING * INTO v_after;

  PERFORM public.write_audit_log(
    p_clinic_id,
    'settings.updated',
    'clinic',
    p_clinic_id,
    format('Updated clinic settings for %s', v_after.name),
    jsonb_build_object(
      'before', jsonb_build_object(
        'name', v_before.name,
        'timezone', v_before.timezone,
        'default_currency', v_before.default_currency,
        'expiry_warning_days', v_before.expiry_warning_days,
        'allow_negative_stock', v_before.allow_negative_stock
      ),
      'after', jsonb_build_object(
        'name', v_after.name,
        'timezone', v_after.timezone,
        'default_currency', v_after.default_currency,
        'expiry_warning_days', v_after.expiry_warning_days,
        'allow_negative_stock', v_after.allow_negative_stock
      )
    )
  );

  RETURN v_after;
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. TEAM INVITATIONS & MEMBERSHIP MANAGEMENT
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.invite_clinic_member(
  p_clinic_id uuid,
  p_email text,
  p_role public.clinic_role
)
RETURNS public.clinic_invitations
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_inv public.clinic_invitations;
  v_clean_email text := lower(trim(coalesce(p_email, '')));
BEGIN
  IF NOT public.is_clinic_owner(p_clinic_id) THEN
    RAISE EXCEPTION 'Only clinic owners can invite staff.' USING ERRCODE = '42501';
  END IF;

  IF v_clean_email = '' OR position('@' IN v_clean_email) = 0 THEN
    RAISE EXCEPTION 'Please provide a valid email address.' USING ERRCODE = '22023';
  END IF;

  IF p_role = 'owner' THEN
    RAISE EXCEPTION 'Cannot invite directly as owner. Promote an existing member if needed.' USING ERRCODE = '22023';
  END IF;

  -- Check if already an active member
  IF EXISTS (
    SELECT 1
    FROM public.clinic_memberships cm
    JOIN public.profiles p ON p.id = cm.user_id
    WHERE cm.clinic_id = p_clinic_id
      AND lower(p.email) = v_clean_email
      AND cm.is_active = true
  ) THEN
    RAISE EXCEPTION 'A user with this email is already an active member of this clinic.' USING ERRCODE = '23505';
  END IF;

  -- Revoke any expired pending invite for the same email first
  UPDATE public.clinic_invitations
  SET status = 'expired'
  WHERE clinic_id = p_clinic_id
    AND lower(email) = v_clean_email
    AND status = 'pending'
    AND expires_at <= timezone('utc', now());

  INSERT INTO public.clinic_invitations (clinic_id, email, role, invited_by)
  VALUES (p_clinic_id, v_clean_email, p_role, auth.uid())
  RETURNING * INTO v_inv;

  PERFORM public.write_audit_log(
    p_clinic_id,
    'team.invited',
    'clinic_invitation',
    v_inv.id,
    format('Invited %s as %s', v_clean_email, p_role),
    jsonb_build_object('email', v_clean_email, 'role', p_role, 'expires_at', v_inv.expires_at)
  );

  RETURN v_inv;
END;
$$;

CREATE OR REPLACE FUNCTION public.accept_clinic_invitation(p_token uuid)
RETURNS public.clinic_memberships
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_user_email text := lower(coalesce(auth.jwt() ->> 'email', ''));
  v_inv public.clinic_invitations;
  v_membership public.clinic_memberships;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Please sign in to accept this invitation.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_inv
  FROM public.clinic_invitations
  WHERE token = p_token
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invitation not found.' USING ERRCODE = 'P0002';
  END IF;

  IF v_inv.status <> 'pending' THEN
    RAISE EXCEPTION 'This invitation is no longer active (%).', v_inv.status USING ERRCODE = '22023';
  END IF;

  IF v_inv.expires_at <= timezone('utc', now()) THEN
    UPDATE public.clinic_invitations SET status = 'expired' WHERE id = v_inv.id;
    RAISE EXCEPTION 'This invitation has expired.' USING ERRCODE = '22023';
  END IF;

  IF lower(v_inv.email) <> v_user_email THEN
    RAISE EXCEPTION 'This invitation was issued to a different email address (%).', v_inv.email USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.clinic_memberships (clinic_id, user_id, role, is_active, invited_by)
  VALUES (v_inv.clinic_id, v_user_id, v_inv.role, true, v_inv.invited_by)
  ON CONFLICT (clinic_id, user_id) DO UPDATE
    SET role = EXCLUDED.role,
        is_active = true
  RETURNING * INTO v_membership;

  UPDATE public.clinic_invitations
  SET status = 'accepted',
      accepted_by = v_user_id
  WHERE id = v_inv.id;

  PERFORM public.write_audit_log(
    v_inv.clinic_id,
    'team.invitation_accepted',
    'clinic_membership',
    v_membership.id,
    format('%s joined the clinic as %s', v_user_email, v_inv.role),
    jsonb_build_object('email', v_user_email, 'role', v_inv.role)
  );

  RETURN v_membership;
END;
$$;

CREATE OR REPLACE FUNCTION public.revoke_clinic_invitation(p_invitation_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_inv public.clinic_invitations;
BEGIN
  SELECT * INTO v_inv FROM public.clinic_invitations WHERE id = p_invitation_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invitation not found.' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.is_clinic_owner(v_inv.clinic_id) THEN
    RAISE EXCEPTION 'Only clinic owners can revoke invitations.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.clinic_invitations
  SET status = 'revoked'
  WHERE id = p_invitation_id AND status = 'pending';

  PERFORM public.write_audit_log(
    v_inv.clinic_id,
    'team.invitation_revoked',
    'clinic_invitation',
    v_inv.id,
    format('Revoked invitation for %s', v_inv.email),
    jsonb_build_object('email', v_inv.email)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.update_member_role(
  p_membership_id uuid,
  p_new_role public.clinic_role
)
RETURNS public.clinic_memberships
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_member public.clinic_memberships;
  v_owner_count integer;
  v_old_role public.clinic_role;
BEGIN
  SELECT * INTO v_member FROM public.clinic_memberships WHERE id = p_membership_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Member not found.' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.is_clinic_owner(v_member.clinic_id) THEN
    RAISE EXCEPTION 'Only clinic owners can change member roles.' USING ERRCODE = '42501';
  END IF;

  v_old_role := v_member.role;
  IF v_old_role = 'owner' AND p_new_role <> 'owner' THEN
    SELECT count(*) INTO v_owner_count
    FROM public.clinic_memberships
    WHERE clinic_id = v_member.clinic_id AND role = 'owner' AND is_active = true;
    IF v_owner_count <= 1 THEN
      RAISE EXCEPTION 'Cannot demote the last active owner of the clinic.' USING ERRCODE = '22023';
    END IF;
  END IF;

  UPDATE public.clinic_memberships
  SET role = p_new_role
  WHERE id = p_membership_id
  RETURNING * INTO v_member;

  PERFORM public.write_audit_log(
    v_member.clinic_id,
    'team.role_changed',
    'clinic_membership',
    v_member.id,
    format('Changed member role from %s to %s', v_old_role, p_new_role),
    jsonb_build_object('user_id', v_member.user_id, 'before_role', v_old_role, 'after_role', p_new_role)
  );

  RETURN v_member;
END;
$$;

CREATE OR REPLACE FUNCTION public.set_member_active(
  p_membership_id uuid,
  p_is_active boolean
)
RETURNS public.clinic_memberships
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_member public.clinic_memberships;
  v_owner_count integer;
BEGIN
  SELECT * INTO v_member FROM public.clinic_memberships WHERE id = p_membership_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Member not found.' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.is_clinic_owner(v_member.clinic_id) THEN
    RAISE EXCEPTION 'Only clinic owners can deactivate or reactivate members.' USING ERRCODE = '42501';
  END IF;

  IF v_member.role = 'owner' AND NOT p_is_active THEN
    SELECT count(*) INTO v_owner_count
    FROM public.clinic_memberships
    WHERE clinic_id = v_member.clinic_id AND role = 'owner' AND is_active = true;
    IF v_owner_count <= 1 THEN
      RAISE EXCEPTION 'Cannot deactivate the last active owner of the clinic.' USING ERRCODE = '22023';
    END IF;
  END IF;

  UPDATE public.clinic_memberships
  SET is_active = p_is_active
  WHERE id = p_membership_id
  RETURNING * INTO v_member;

  PERFORM public.write_audit_log(
    v_member.clinic_id,
    CASE WHEN p_is_active THEN 'team.member_reactivated' ELSE 'team.member_deactivated' END,
    'clinic_membership',
    v_member.id,
    format('%s team member', CASE WHEN p_is_active THEN 'Reactivated' ELSE 'Deactivated' END),
    jsonb_build_object('user_id', v_member.user_id, 'is_active', p_is_active)
  );

  RETURN v_member;
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. RECEIVE STOCK BATCH (Atomic create/add + immutable movement + audit)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.receive_stock_batch(
  p_clinic_id uuid,
  p_item_id uuid,
  p_batch_number text,
  p_quantity numeric,
  p_unit_cost numeric DEFAULT 0,
  p_currency char(3) DEFAULT NULL,
  p_supplier_id uuid DEFAULT NULL,
  p_received_date date DEFAULT CURRENT_DATE,
  p_expiry_date date DEFAULT NULL,
  p_notes text DEFAULT NULL,
  p_reference text DEFAULT NULL,
  p_attachment_path text DEFAULT NULL,
  p_attachment_name text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_batch public.batches;
  v_item public.items;
  v_clinic public.clinics;
  v_currency char(3);
  v_movement_id uuid;
  v_qty_before numeric(14, 3);
  v_qty_after numeric(14, 3);
  v_clean_lot text := trim(coalesce(p_batch_number, ''));
BEGIN
  IF NOT public.can_operate_stock(p_clinic_id) THEN
    RAISE EXCEPTION 'You do not have permission to receive stock for this clinic.' USING ERRCODE = '42501';
  END IF;

  IF p_quantity IS NULL OR p_quantity <= 0 THEN
    RAISE EXCEPTION 'Received quantity must be greater than zero.' USING ERRCODE = '22023';
  END IF;

  IF coalesce(p_unit_cost, 0) < 0 THEN
    RAISE EXCEPTION 'Unit cost cannot be negative.' USING ERRCODE = '22023';
  END IF;

  IF v_clean_lot = '' THEN
    RAISE EXCEPTION 'Batch/lot number is required.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_clinic FROM public.clinics WHERE id = p_clinic_id;
  SELECT * INTO v_item FROM public.items WHERE id = p_item_id AND clinic_id = p_clinic_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Item not found in this clinic.' USING ERRCODE = 'P0002';
  END IF;

  IF p_supplier_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.suppliers WHERE id = p_supplier_id AND clinic_id = p_clinic_id
  ) THEN
    RAISE EXCEPTION 'Supplier not found in this clinic.' USING ERRCODE = 'P0002';
  END IF;

  v_currency := upper(coalesce(p_currency, v_clinic.default_currency))::char(3);

  -- Lock existing batch if same lot number already exists for this item
  SELECT * INTO v_batch
  FROM public.batches
  WHERE clinic_id = p_clinic_id
    AND item_id = p_item_id
    AND lower(trim(batch_number)) = lower(v_clean_lot)
  FOR UPDATE;

  IF FOUND THEN
    v_qty_before := v_batch.current_quantity;
    v_qty_after := v_qty_before + p_quantity;

    UPDATE public.batches
    SET quantity_received = quantity_received + p_quantity,
        current_quantity = v_qty_after,
        expiry_date = coalesce(p_expiry_date, expiry_date),
        supplier_id = coalesce(p_supplier_id, supplier_id),
        unit_cost = CASE WHEN p_unit_cost > 0 THEN p_unit_cost ELSE unit_cost END,
        currency = CASE WHEN p_unit_cost > 0 THEN v_currency ELSE currency END,
        status = CASE WHEN status = 'depleted' AND v_qty_after > 0 THEN 'active' ELSE status END,
        attachment_path = coalesce(p_attachment_path, attachment_path),
        attachment_name = coalesce(p_attachment_name, attachment_name),
        notes = coalesce(nullif(trim(coalesce(p_notes, '')), ''), notes)
    WHERE id = v_batch.id
    RETURNING * INTO v_batch;
  ELSE
    v_qty_before := 0;
    v_qty_after := p_quantity;

    INSERT INTO public.batches (
      clinic_id, item_id, supplier_id, batch_number, expiry_date, received_date,
      quantity_received, current_quantity, unit_cost, currency, status,
      attachment_path, attachment_name, notes, created_by
    ) VALUES (
      p_clinic_id, p_item_id, p_supplier_id, v_clean_lot, p_expiry_date, coalesce(p_received_date, CURRENT_DATE),
      p_quantity, p_quantity, coalesce(p_unit_cost, 0), v_currency, 'active',
      p_attachment_path, p_attachment_name, nullif(trim(coalesce(p_notes, '')), ''), auth.uid()
    )
    RETURNING * INTO v_batch;
  END IF;

  INSERT INTO public.stock_movements (
    clinic_id, item_id, batch_id, supplier_id, movement_type,
    quantity_delta, quantity_before, quantity_after,
    unit_cost, currency, reason, reference, performed_by
  ) VALUES (
    p_clinic_id, p_item_id, v_batch.id, p_supplier_id, 'receive',
    p_quantity, v_qty_before, v_qty_after,
    p_unit_cost, v_currency,
    nullif(trim(coalesce(p_notes, '')), ''),
    nullif(trim(coalesce(p_reference, '')), ''),
    auth.uid()
  )
  RETURNING id INTO v_movement_id;

  PERFORM public.write_audit_log(
    p_clinic_id,
    'stock.received',
    'batch',
    v_batch.id,
    format('Received %s %s of %s (Batch %s)', p_quantity, v_item.unit_of_measure, v_item.name, v_batch.batch_number),
    jsonb_build_object('item_id', p_item_id, 'quantity', p_quantity, 'movement_id', v_movement_id)
  );

  RETURN jsonb_build_object(
    'batch_id', v_batch.id,
    'movement_id', v_movement_id,
    'current_quantity', v_qty_after
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. RECORD STOCK MOVEMENT (Atomic issue/transfer/return/damage/loss/correction/quarantine)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.record_stock_movement(
  p_clinic_id uuid,
  p_batch_id uuid,
  p_movement_type public.movement_type,
  p_quantity numeric,
  p_reason text DEFAULT NULL,
  p_reference text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_clinic public.clinics;
  v_batch public.batches;
  v_item public.items;
  v_qty_before numeric(14, 3);
  v_qty_after numeric(14, 3);
  v_delta numeric(14, 3);
  v_new_status public.batch_status;
  v_movement_id uuid;
  v_clean_reason text := nullif(trim(coalesce(p_reason, '')), '');
BEGIN
  IF NOT public.can_operate_stock(p_clinic_id) THEN
    RAISE EXCEPTION 'You do not have permission to record stock movements.' USING ERRCODE = '42501';
  END IF;

  IF p_movement_type = 'receive' THEN
    RAISE EXCEPTION 'Use receive_stock_batch() to receive new stock.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_clinic FROM public.clinics WHERE id = p_clinic_id;
  SELECT * INTO v_batch FROM public.batches WHERE id = p_batch_id AND clinic_id = p_clinic_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Batch not found in this clinic.' USING ERRCODE = 'P0002';
  END IF;

  SELECT * INTO v_item FROM public.items WHERE id = v_batch.item_id;

  v_qty_before := v_batch.current_quantity;
  v_new_status := v_batch.status;

  IF p_movement_type = 'quarantine' THEN
    IF v_clean_reason IS NULL THEN
      RAISE EXCEPTION 'A reason is required when quarantining stock.' USING ERRCODE = '22023';
    END IF;
    IF v_batch.status = 'quarantined' THEN
      RAISE EXCEPTION 'Batch is already quarantined.' USING ERRCODE = '22023';
    END IF;
    v_delta := 0;
    v_qty_after := v_qty_before;
    v_new_status := 'quarantined';
  ELSIF p_movement_type = 'release_quarantine' THEN
    IF NOT public.can_manage_clinic(p_clinic_id) THEN
      RAISE EXCEPTION 'Only clinic owners or managers can release quarantined stock.' USING ERRCODE = '42501';
    END IF;
    IF v_clean_reason IS NULL THEN
      RAISE EXCEPTION 'A reason is required when releasing quarantined stock.' USING ERRCODE = '22023';
    END IF;
    IF v_batch.status <> 'quarantined' THEN
      RAISE EXCEPTION 'Batch is not currently quarantined.' USING ERRCODE = '22023';
    END IF;
    v_delta := 0;
    v_qty_after := v_qty_before;
    v_new_status := CASE WHEN v_qty_after = 0 THEN 'depleted' ELSE 'active' END;
  ELSIF p_movement_type = 'correction' THEN
    IF NOT public.can_manage_clinic(p_clinic_id) THEN
      RAISE EXCEPTION 'Only clinic owners or managers can perform manual stock corrections.' USING ERRCODE = '42501';
    END IF;
    IF v_clean_reason IS NULL THEN
      RAISE EXCEPTION 'A reason is required for manual stock corrections.' USING ERRCODE = '22023';
    END IF;
    IF p_quantity IS NULL OR p_quantity = 0 THEN
      RAISE EXCEPTION 'Correction quantity delta cannot be zero.' USING ERRCODE = '22023';
    END IF;
    v_delta := p_quantity;
    v_qty_after := v_qty_before + v_delta;
  ELSIF p_movement_type = 'transfer_in' THEN
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
      RAISE EXCEPTION 'Quantity must be greater than zero.' USING ERRCODE = '22023';
    END IF;
    v_delta := p_quantity;
    v_qty_after := v_qty_before + v_delta;
    IF v_batch.status = 'depleted' AND v_qty_after > 0 THEN
      v_new_status := 'active';
    END IF;
  ELSE
    -- Outbound movements: use, transfer_out, return_to_supplier, damage, loss
    IF p_quantity IS NULL OR p_quantity <= 0 THEN
      RAISE EXCEPTION 'Quantity must be greater than zero.' USING ERRCODE = '22023';
    END IF;
    IF v_batch.status = 'quarantined' AND p_movement_type IN ('use', 'transfer_out') THEN
      RAISE EXCEPTION 'Cannot issue or transfer quarantined stock. Release quarantine first.' USING ERRCODE = '22023';
    END IF;
    IF p_movement_type IN ('damage', 'loss', 'return_to_supplier') AND v_clean_reason IS NULL THEN
      RAISE EXCEPTION 'A reason is required for % movements.', replace(p_movement_type::text, '_', ' ') USING ERRCODE = '22023';
    END IF;
    v_delta := -abs(p_quantity);
    v_qty_after := v_qty_before + v_delta;
  END IF;

  IF v_qty_after < 0 AND NOT v_clinic.allow_negative_stock THEN
    RAISE EXCEPTION 'Insufficient stock in batch % (available: %, requested change: %). Negative stock is disabled in clinic settings.',
      v_batch.batch_number, v_qty_before, v_delta
      USING ERRCODE = '22023';
  END IF;

  IF p_movement_type NOT IN ('quarantine', 'release_quarantine') AND v_batch.status <> 'quarantined' THEN
    v_new_status := CASE
      WHEN v_qty_after = 0 THEN 'depleted'
      WHEN v_qty_after > 0 AND v_batch.status = 'depleted' THEN 'active'
      ELSE v_batch.status
    END;
  END IF;

  UPDATE public.batches
  SET current_quantity = v_qty_after,
      status = v_new_status
  WHERE id = v_batch.id;

  INSERT INTO public.stock_movements (
    clinic_id, item_id, batch_id, supplier_id, movement_type,
    quantity_delta, quantity_before, quantity_after,
    unit_cost, currency, reason, reference, performed_by
  ) VALUES (
    p_clinic_id, v_batch.item_id, v_batch.id, v_batch.supplier_id, p_movement_type,
    v_delta, v_qty_before, v_qty_after,
    v_batch.unit_cost, v_batch.currency, v_clean_reason,
    nullif(trim(coalesce(p_reference, '')), ''),
    auth.uid()
  )
  RETURNING id INTO v_movement_id;

  IF p_movement_type IN ('correction', 'quarantine', 'release_quarantine', 'damage', 'loss') THEN
    PERFORM public.write_audit_log(
      p_clinic_id,
      'stock.' || p_movement_type::text,
      'batch',
      v_batch.id,
      format('%s on %s (Batch %s): %s -> %s',
        replace(initcap(p_movement_type::text), '_', ' '),
        v_item.name, v_batch.batch_number, v_qty_before, v_qty_after),
      jsonb_build_object('delta', v_delta, 'reason', v_clean_reason, 'movement_id', v_movement_id)
    );
  END IF;

  RETURN jsonb_build_object(
    'batch_id', v_batch.id,
    'movement_id', v_movement_id,
    'quantity_before', v_qty_before,
    'quantity_after', v_qty_after,
    'status', v_new_status
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.update_batch_attachment(
  p_batch_id uuid,
  p_attachment_path text,
  p_attachment_name text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_batch public.batches;
BEGIN
  SELECT * INTO v_batch FROM public.batches WHERE id = p_batch_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Batch not found.' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.can_operate_stock(v_batch.clinic_id) THEN
    RAISE EXCEPTION 'Permission denied.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.batches
  SET attachment_path = p_attachment_path,
      attachment_name = p_attachment_name
  WHERE id = p_batch_id;
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. PURCHASE ORDERS: CREATE, STATUS TRANSITION, PARTIAL/FULL RECEIVE
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_purchase_order_with_lines(
  p_clinic_id uuid,
  p_supplier_id uuid,
  p_po_number text,
  p_currency char(3),
  p_order_date date,
  p_expected_delivery_date date,
  p_notes text,
  p_submit boolean,
  p_lines jsonb
)
RETURNS public.purchase_orders
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_po public.purchase_orders;
  v_line jsonb;
  v_line_count integer := 0;
  v_item_id uuid;
  v_qty numeric(14, 3);
  v_cost numeric(14, 4);
BEGIN
  IF NOT public.can_manage_clinic(p_clinic_id) THEN
    RAISE EXCEPTION 'Only clinic owners or managers can create purchase orders.' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.suppliers WHERE id = p_supplier_id AND clinic_id = p_clinic_id) THEN
    RAISE EXCEPTION 'Supplier not found in this clinic.' USING ERRCODE = 'P0002';
  END IF;

  IF p_lines IS NULL OR jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) = 0 THEN
    RAISE EXCEPTION 'Purchase order must include at least one item.' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.purchase_orders (
    clinic_id, supplier_id, po_number, status, currency,
    order_date, expected_delivery_date, notes, submitted_at, created_by
  ) VALUES (
    p_clinic_id,
    p_supplier_id,
    trim(p_po_number),
    CASE WHEN coalesce(p_submit, false) THEN 'submitted' ELSE 'draft' END,
    upper(p_currency)::char(3),
    coalesce(p_order_date, CURRENT_DATE),
    p_expected_delivery_date,
    nullif(trim(coalesce(p_notes, '')), ''),
    CASE WHEN coalesce(p_submit, false) THEN timezone('utc', now()) ELSE NULL END,
    auth.uid()
  )
  RETURNING * INTO v_po;

  FOR v_line IN SELECT * FROM jsonb_array_elements(p_lines)
  LOOP
    v_item_id := (v_line ->> 'item_id')::uuid;
    v_qty := (v_line ->> 'ordered_quantity')::numeric(14, 3);
    v_cost := coalesce((v_line ->> 'expected_unit_cost')::numeric(14, 4), 0);

    IF v_qty IS NULL OR v_qty <= 0 THEN
      RAISE EXCEPTION 'Line quantity must be greater than zero.' USING ERRCODE = '22023';
    END IF;
    IF v_cost < 0 THEN
      RAISE EXCEPTION 'Expected unit cost cannot be negative.' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.purchase_order_lines (
      clinic_id, purchase_order_id, item_id, ordered_quantity, expected_unit_cost, notes
    ) VALUES (
      p_clinic_id, v_po.id, v_item_id, v_qty, v_cost, nullif(trim(coalesce(v_line ->> 'notes', '')), '')
    );
    v_line_count := v_line_count + 1;
  END LOOP;

  PERFORM public.write_audit_log(
    p_clinic_id,
    CASE WHEN p_submit THEN 'po.submitted' ELSE 'po.created' END,
    'purchase_order',
    v_po.id,
    format('Created PO %s (%s lines, status: %s)', v_po.po_number, v_line_count, v_po.status),
    jsonb_build_object('po_number', v_po.po_number, 'status', v_po.status, 'line_count', v_line_count)
  );

  RETURN v_po;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_purchase_order_status(
  p_po_id uuid,
  p_new_status public.po_status
)
RETURNS public.purchase_orders
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_po public.purchase_orders;
BEGIN
  SELECT * INTO v_po FROM public.purchase_orders WHERE id = p_po_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Purchase order not found.' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.can_manage_clinic(v_po.clinic_id) THEN
    RAISE EXCEPTION 'Only clinic owners or managers can update purchase order status.' USING ERRCODE = '42501';
  END IF;

  IF p_new_status = 'submitted' THEN
    IF v_po.status <> 'draft' THEN
      RAISE EXCEPTION 'Only draft purchase orders can be submitted.' USING ERRCODE = '22023';
    END IF;
    UPDATE public.purchase_orders
    SET status = 'submitted', submitted_at = timezone('utc', now())
    WHERE id = p_po_id
    RETURNING * INTO v_po;
  ELSIF p_new_status = 'cancelled' THEN
    IF v_po.status IN ('received', 'cancelled') THEN
      RAISE EXCEPTION 'Cannot cancel a % purchase order.', v_po.status USING ERRCODE = '22023';
    END IF;
    IF EXISTS (
      SELECT 1 FROM public.purchase_order_lines
      WHERE purchase_order_id = p_po_id AND received_quantity > 0
    ) THEN
      RAISE EXCEPTION 'Cannot cancel a purchase order that already has received stock.' USING ERRCODE = '22023';
    END IF;
    UPDATE public.purchase_orders
    SET status = 'cancelled', cancelled_at = timezone('utc', now())
    WHERE id = p_po_id
    RETURNING * INTO v_po;
  ELSE
    RAISE EXCEPTION 'Use receive_purchase_order() for receiving transitions.' USING ERRCODE = '22023';
  END IF;

  PERFORM public.write_audit_log(
    v_po.clinic_id,
    'po.' || p_new_status::text,
    'purchase_order',
    v_po.id,
    format('Updated PO %s status to %s', v_po.po_number, p_new_status),
    jsonb_build_object('po_number', v_po.po_number, 'status', p_new_status)
  );

  RETURN v_po;
END;
$$;

-- Atomic partial or full purchase order receipt into batch-tracked inventory
CREATE OR REPLACE FUNCTION public.receive_purchase_order(
  p_po_id uuid,
  p_received_date date,
  p_notes text,
  p_receipts jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_po public.purchase_orders;
  v_line public.purchase_order_lines;
  v_batch public.batches;
  v_item public.items;
  v_rec jsonb;
  v_line_id uuid;
  v_qty numeric(14, 3);
  v_cost numeric(14, 4);
  v_lot text;
  v_expiry date;
  v_qty_before numeric(14, 3);
  v_qty_after numeric(14, 3);
  v_received_count integer := 0;
  v_remaining numeric(14, 3);
  v_new_po_status public.po_status;
  v_total_pending numeric(14, 3);
  v_total_received numeric(14, 3);
BEGIN
  SELECT * INTO v_po FROM public.purchase_orders WHERE id = p_po_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Purchase order not found.' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.can_operate_stock(v_po.clinic_id) THEN
    RAISE EXCEPTION 'You do not have permission to receive purchase orders.' USING ERRCODE = '42501';
  END IF;

  IF v_po.status NOT IN ('submitted', 'partially_received') THEN
    RAISE EXCEPTION 'Only submitted or partially received purchase orders can be received (current: %).', v_po.status
      USING ERRCODE = '22023';
  END IF;

  IF p_receipts IS NULL OR jsonb_typeof(p_receipts) <> 'array' OR jsonb_array_length(p_receipts) = 0 THEN
    RAISE EXCEPTION 'Provide at least one line item to receive.' USING ERRCODE = '22023';
  END IF;

  FOR v_rec IN SELECT * FROM jsonb_array_elements(p_receipts)
  LOOP
    v_qty := coalesce((v_rec ->> 'quantity')::numeric(14, 3), 0);
    IF v_qty <= 0 THEN
      CONTINUE;
    END IF;

    v_line_id := (v_rec ->> 'line_id')::uuid;
    v_lot := trim(coalesce(v_rec ->> 'batch_number', ''));
    v_expiry := nullif(v_rec ->> 'expiry_date', '')::date;

    IF v_lot = '' THEN
      RAISE EXCEPTION 'Batch/lot number is required for every received line.' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_line
    FROM public.purchase_order_lines
    WHERE id = v_line_id AND purchase_order_id = p_po_id
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Purchase order line % not found.', v_line_id USING ERRCODE = 'P0002';
    END IF;

    v_remaining := v_line.ordered_quantity - v_line.received_quantity;
    IF v_qty > v_remaining THEN
      RAISE EXCEPTION 'Cannot receive % units; only % units remain pending on this PO line.', v_qty, v_remaining
        USING ERRCODE = '22023';
    END IF;

    v_cost := coalesce((v_rec ->> 'unit_cost')::numeric(14, 4), v_line.expected_unit_cost);
    IF v_cost < 0 THEN
      RAISE EXCEPTION 'Unit cost cannot be negative.' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_item FROM public.items WHERE id = v_line.item_id;

    -- Lock or create batch
    SELECT * INTO v_batch
    FROM public.batches
    WHERE clinic_id = v_po.clinic_id
      AND item_id = v_line.item_id
      AND lower(trim(batch_number)) = lower(v_lot)
    FOR UPDATE;

    IF FOUND THEN
      v_qty_before := v_batch.current_quantity;
      v_qty_after := v_qty_before + v_qty;

      UPDATE public.batches
      SET quantity_received = quantity_received + v_qty,
          current_quantity = v_qty_after,
          expiry_date = coalesce(v_expiry, expiry_date),
          supplier_id = coalesce(v_po.supplier_id, supplier_id),
          purchase_order_line_id = coalesce(purchase_order_line_id, v_line.id),
          unit_cost = CASE WHEN v_cost > 0 THEN v_cost ELSE unit_cost END,
          currency = v_po.currency,
          status = CASE WHEN status = 'depleted' AND v_qty_after > 0 THEN 'active' ELSE status END
      WHERE id = v_batch.id
      RETURNING * INTO v_batch;
    ELSE
      v_qty_before := 0;
      v_qty_after := v_qty;

      INSERT INTO public.batches (
        clinic_id, item_id, supplier_id, purchase_order_line_id,
        batch_number, expiry_date, received_date,
        quantity_received, current_quantity, unit_cost, currency,
        status, notes, created_by
      ) VALUES (
        v_po.clinic_id, v_line.item_id, v_po.supplier_id, v_line.id,
        v_lot, v_expiry, coalesce(p_received_date, CURRENT_DATE),
        v_qty, v_qty, v_cost, v_po.currency,
        'active', nullif(trim(coalesce(p_notes, '')), ''), auth.uid()
      )
      RETURNING * INTO v_batch;
    END IF;

    -- Record immutable stock movement linked to the PO
    INSERT INTO public.stock_movements (
      clinic_id, item_id, batch_id, purchase_order_id, supplier_id,
      movement_type, quantity_delta, quantity_before, quantity_after,
      unit_cost, currency, reason, reference, performed_by
    ) VALUES (
      v_po.clinic_id, v_line.item_id, v_batch.id, v_po.id, v_po.supplier_id,
      'receive', v_qty, v_qty_before, v_qty_after,
      v_cost, v_po.currency,
      coalesce(nullif(trim(coalesce(p_notes, '')), ''), format('Received against %s', v_po.po_number)),
      v_po.po_number,
      auth.uid()
    );

    -- Update PO line received quantity (bounded by CHECK received_quantity <= ordered_quantity)
    UPDATE public.purchase_order_lines
    SET received_quantity = received_quantity + v_qty
    WHERE id = v_line.id;

    v_received_count := v_received_count + 1;
  END LOOP;

  IF v_received_count = 0 THEN
    RAISE EXCEPTION 'Enter a positive quantity for at least one line item.' USING ERRCODE = '22023';
  END IF;

  SELECT
    coalesce(sum(ordered_quantity - received_quantity), 0),
    coalesce(sum(received_quantity), 0)
  INTO v_total_pending, v_total_received
  FROM public.purchase_order_lines
  WHERE purchase_order_id = p_po_id;

  v_new_po_status := CASE
    WHEN v_total_pending = 0 THEN 'received'
    WHEN v_total_received > 0 THEN 'partially_received'
    ELSE v_po.status
  END;

  UPDATE public.purchase_orders
  SET status = v_new_po_status
  WHERE id = p_po_id;

  PERFORM public.write_audit_log(
    v_po.clinic_id,
    'po.received',
    'purchase_order',
    v_po.id,
    format('Received %s line(s) on PO %s (status: %s)', v_received_count, v_po.po_number, v_new_po_status),
    jsonb_build_object('po_number', v_po.po_number, 'status', v_new_po_status, 'lines_received', v_received_count)
  );

  RETURN jsonb_build_object(
    'purchase_order_id', v_po.id,
    'status', v_new_po_status,
    'lines_received', v_received_count,
    'pending_quantity', v_total_pending
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. SUPPLIER INVOICES & PAYMENTS (Owner/Manager only)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.record_supplier_invoice(
  p_clinic_id uuid,
  p_supplier_id uuid,
  p_invoice_number text,
  p_total_amount numeric,
  p_currency char(3),
  p_invoice_date date DEFAULT CURRENT_DATE,
  p_due_date date DEFAULT NULL,
  p_purchase_order_id uuid DEFAULT NULL,
  p_notes text DEFAULT NULL,
  p_attachment_path text DEFAULT NULL,
  p_attachment_name text DEFAULT NULL
)
RETURNS public.supplier_invoices
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_inv public.supplier_invoices;
BEGIN
  IF NOT public.can_view_financials(p_clinic_id) THEN
    RAISE EXCEPTION 'Only clinic owners or managers can record supplier invoices.' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.supplier_invoices (
    clinic_id, supplier_id, purchase_order_id, invoice_number,
    invoice_date, due_date, currency, total_amount,
    attachment_path, attachment_name, notes, created_by
  ) VALUES (
    p_clinic_id, p_supplier_id, p_purchase_order_id, trim(p_invoice_number),
    coalesce(p_invoice_date, CURRENT_DATE), p_due_date,
    upper(p_currency)::char(3), p_total_amount,
    p_attachment_path, p_attachment_name, nullif(trim(coalesce(p_notes, '')), ''), auth.uid()
  )
  RETURNING * INTO v_inv;

  PERFORM public.write_audit_log(
    p_clinic_id,
    'supplier.invoice_recorded',
    'supplier_invoice',
    v_inv.id,
    format('Recorded invoice %s (%s %s)', v_inv.invoice_number, v_inv.currency, v_inv.total_amount),
    jsonb_build_object('supplier_id', p_supplier_id, 'amount', v_inv.total_amount, 'currency', v_inv.currency)
  );

  RETURN v_inv;
END;
$$;

CREATE OR REPLACE FUNCTION public.void_supplier_invoice(
  p_invoice_id uuid,
  p_reason text
)
RETURNS public.supplier_invoices
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_inv public.supplier_invoices;
BEGIN
  SELECT * INTO v_inv FROM public.supplier_invoices WHERE id = p_invoice_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Invoice not found.' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.can_view_financials(v_inv.clinic_id) THEN
    RAISE EXCEPTION 'Only clinic owners or managers can void invoices.' USING ERRCODE = '42501';
  END IF;

  IF EXISTS (SELECT 1 FROM public.supplier_payments WHERE invoice_id = p_invoice_id) THEN
    RAISE EXCEPTION 'Cannot void an invoice that has recorded payments.' USING ERRCODE = '22023';
  END IF;

  UPDATE public.supplier_invoices
  SET is_void = true,
      notes = concat_ws(E'\n', notes, format('[VOIDED]: %s', coalesce(nullif(trim(p_reason), ''), 'No reason provided')))
  WHERE id = p_invoice_id
  RETURNING * INTO v_inv;

  PERFORM public.write_audit_log(
    v_inv.clinic_id,
    'supplier.invoice_voided',
    'supplier_invoice',
    v_inv.id,
    format('Voided invoice %s', v_inv.invoice_number),
    jsonb_build_object('reason', p_reason)
  );

  RETURN v_inv;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_supplier_payment(
  p_clinic_id uuid,
  p_supplier_id uuid,
  p_invoice_id uuid,
  p_amount numeric,
  p_currency char(3),
  p_payment_date date DEFAULT CURRENT_DATE,
  p_method public.payment_method DEFAULT 'bank_transfer',
  p_reference text DEFAULT NULL,
  p_notes text DEFAULT NULL
)
RETURNS public.supplier_payments
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_pay public.supplier_payments;
BEGIN
  IF NOT public.can_view_financials(p_clinic_id) THEN
    RAISE EXCEPTION 'Only clinic owners or managers can record supplier payments.' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.supplier_payments (
    clinic_id, supplier_id, invoice_id, payment_date,
    amount, currency, method, reference, notes, created_by
  ) VALUES (
    p_clinic_id, p_supplier_id, p_invoice_id, coalesce(p_payment_date, CURRENT_DATE),
    p_amount, upper(p_currency)::char(3), p_method,
    nullif(trim(coalesce(p_reference, '')), ''),
    nullif(trim(coalesce(p_notes, '')), ''),
    auth.uid()
  )
  RETURNING * INTO v_pay;

  PERFORM public.write_audit_log(
    p_clinic_id,
    'supplier.payment_recorded',
    'supplier_payment',
    v_pay.id,
    format('Recorded payment of %s %s via %s', v_pay.currency, v_pay.amount, v_pay.method),
    jsonb_build_object('supplier_id', p_supplier_id, 'invoice_id', p_invoice_id, 'amount', v_pay.amount, 'currency', v_pay.currency)
  );

  RETURN v_pay;
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. DASHBOARD SUMMARY RPC (Real DB metrics, respects expiry window & roles)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_clinic_dashboard_summary(p_clinic_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_warning_days integer;
  v_active_items bigint;
  v_low_stock_items bigint;
  v_expiring_batches bigint;
  v_expired_batches bigint;
  v_quarantined_batches bigint;
  v_open_pos bigint;
  v_balances jsonb := '[]'::jsonb;
  v_can_fin boolean;
BEGIN
  IF NOT public.is_clinic_member(p_clinic_id) THEN
    RAISE EXCEPTION 'Access denied for this clinic.' USING ERRCODE = '42501';
  END IF;

  v_can_fin := public.can_view_financials(p_clinic_id);

  SELECT expiry_warning_days INTO v_warning_days
  FROM public.clinics WHERE id = p_clinic_id;

  SELECT
    count(*) FILTER (WHERE is_active),
    count(*) FILTER (WHERE is_active AND usable_quantity <= reorder_threshold)
  INTO v_active_items, v_low_stock_items
  FROM public.item_stock_summary
  WHERE clinic_id = p_clinic_id;

  SELECT
    count(*) FILTER (
      WHERE status = 'active'
        AND current_quantity > 0
        AND expiry_date IS NOT NULL
        AND expiry_date >= CURRENT_DATE
        AND expiry_date <= (CURRENT_DATE + v_warning_days)
    ),
    count(*) FILTER (
      WHERE status = 'active'
        AND current_quantity > 0
        AND expiry_date IS NOT NULL
        AND expiry_date < CURRENT_DATE
    ),
    count(*) FILTER (
      WHERE status = 'quarantined'
        AND current_quantity > 0
    )
  INTO v_expiring_batches, v_expired_batches, v_quarantined_batches
  FROM public.batches
  WHERE clinic_id = p_clinic_id;

  SELECT count(*) INTO v_open_pos
  FROM public.purchase_orders
  WHERE clinic_id = p_clinic_id
    AND status IN ('draft', 'submitted', 'partially_received');

  IF v_can_fin THEN
    SELECT coalesce(jsonb_agg(
      jsonb_build_object(
        'currency', currency,
        'outstanding', total_outstanding
      ) ORDER BY currency
    ), '[]'::jsonb)
    INTO v_balances
    FROM (
      SELECT currency, sum(outstanding_balance) AS total_outstanding
      FROM public.supplier_balance_summary
      WHERE clinic_id = p_clinic_id
      GROUP BY currency
      HAVING sum(outstanding_balance) <> 0
    ) b;
  END IF;

  RETURN jsonb_build_object(
    'expiry_warning_days', v_warning_days,
    'active_items', v_active_items,
    'low_stock_items', v_low_stock_items,
    'expiring_batches', v_expiring_batches,
    'expired_batches', v_expired_batches,
    'quarantined_batches', v_quarantined_batches,
    'open_purchase_orders', v_open_pos,
    'supplier_balances', v_balances,
    'can_view_financials', v_can_fin
  );
END;
$$;
