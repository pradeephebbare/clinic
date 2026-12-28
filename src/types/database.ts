// Strictly typed representations matching the Supabase SQL schema.
// You can regenerate full types from a live/local database via:
//   npm run gen:types

export type ClinicRole = 'owner' | 'manager' | 'staff' | 'viewer';
export type BatchStatus = 'active' | 'quarantined' | 'depleted' | 'archived';
export type MovementType =
  | 'receive'
  | 'use'
  | 'transfer_out'
  | 'transfer_in'
  | 'return_to_supplier'
  | 'damage'
  | 'loss'
  | 'correction'
  | 'quarantine'
  | 'release_quarantine';
export type PoStatus = 'draft' | 'submitted' | 'partially_received' | 'received' | 'cancelled';
export type PaymentMethod = 'bank_transfer' | 'card' | 'cash' | 'cheque' | 'upi' | 'other';
export type InvitationStatus = 'pending' | 'accepted' | 'revoked' | 'expired';

export interface Profile {
  id: string;
  email: string;
  full_name: string;
  phone: string | null;
  avatar_url: string | null;
  created_at: string;
  updated_at: string;
}

export interface Clinic {
  id: string;
  name: string;
  code: string | null;
  address: string | null;
  phone: string | null;
  email: string | null;
  timezone: string;
  default_currency: string;
  expiry_warning_days: number;
  allow_negative_stock: boolean;
  is_demo: boolean;
  is_active: boolean;
  created_by: string | null;
  created_at: string;
  updated_at: string;
}

export interface ClinicMembership {
  id: string;
  clinic_id: string;
  user_id: string;
  role: ClinicRole;
  is_active: boolean;
  invited_by: string | null;
  created_at: string;
  updated_at: string;
  clinic?: Clinic;
  profile?: Profile;
}

export interface ClinicInvitation {
  id: string;
  clinic_id: string;
  email: string;
  role: Exclude<ClinicRole, 'owner'>;
  token: string;
  status: InvitationStatus;
  invited_by: string | null;
  accepted_by: string | null;
  expires_at: string;
  created_at: string;
  updated_at: string;
}

export interface Category {
  id: string;
  clinic_id: string;
  name: string;
  description: string | null;
  is_active: boolean;
  created_at: string;
  updated_at: string;
}

export interface Supplier {
  id: string;
  clinic_id: string;
  name: string;
  contact_person: string | null;
  phone: string | null;
  email: string | null;
  address: string | null;
  default_currency: string;
  payment_terms_days: number;
  notes: string | null;
  is_active: boolean;
  created_at: string;
  updated_at: string;
}

export interface Item {
  id: string;
  clinic_id: string;
  category_id: string | null;
  preferred_supplier_id: string | null;
  sku: string;
  name: string;
  description: string | null;
  unit_of_measure: string;
  pack_size: string | null;
  reorder_threshold: number;
  storage_instructions: string | null;
  requires_refrigeration: boolean;
  is_active: boolean;
  created_at: string;
  updated_at: string;
}

export interface ItemStockSummary {
  item_id: string;
  clinic_id: string;
  sku: string;
  name: string;
  category_id: string | null;
  preferred_supplier_id: string | null;
  unit_of_measure: string;
  pack_size: string | null;
  reorder_threshold: number;
  requires_refrigeration: boolean;
  is_active: boolean;
  usable_quantity: number;
  total_active_quantity: number;
  expired_quantity: number;
  quarantined_quantity: number;
  expiring_soon_quantity: number;
  next_expiry_date: string | null;
  active_batch_count: number;
}

export interface Batch {
  id: string;
  clinic_id: string;
  item_id: string;
  supplier_id: string | null;
  purchase_order_line_id: string | null;
  batch_number: string;
  expiry_date: string | null;
  received_date: string;
  quantity_received: number;
  current_quantity: number;
  unit_cost: number;
  currency: string;
  status: BatchStatus;
  attachment_path: string | null;
  attachment_name: string | null;
  notes: string | null;
  created_by: string | null;
  created_at: string;
  updated_at: string;
  item?: Pick<Item, 'id' | 'name' | 'sku' | 'unit_of_measure' | 'requires_refrigeration'>;
  supplier?: Pick<Supplier, 'id' | 'name'> | null;
}

export interface StockMovement {
  id: string;
  clinic_id: string;
  item_id: string;
  batch_id: string;
  purchase_order_id: string | null;
  supplier_id: string | null;
  movement_type: MovementType;
  quantity_delta: number;
  quantity_before: number;
  quantity_after: number;
  unit_cost: number | null;
  currency: string | null;
  reason: string | null;
  reference: string | null;
  performed_by: string | null;
  performed_at: string;
  created_at: string;
  item?: Pick<Item, 'id' | 'name' | 'sku' | 'unit_of_measure'>;
  batch?: Pick<Batch, 'id' | 'batch_number' | 'expiry_date'>;
  supplier?: Pick<Supplier, 'id' | 'name'> | null;
  performer?: Pick<Profile, 'id' | 'full_name' | 'email'> | null;
}

export interface PurchaseOrder {
  id: string;
  clinic_id: string;
  supplier_id: string;
  po_number: string;
  status: PoStatus;
  currency: string;
  order_date: string;
  expected_delivery_date: string | null;
  notes: string | null;
  submitted_at: string | null;
  cancelled_at: string | null;
  created_by: string | null;
  created_at: string;
  updated_at: string;
  supplier?: Pick<Supplier, 'id' | 'name' | 'default_currency'>;
  lines?: PurchaseOrderLine[];
}

export interface PurchaseOrderLine {
  id: string;
  clinic_id: string;
  purchase_order_id: string;
  item_id: string;
  ordered_quantity: number;
  received_quantity: number;
  expected_unit_cost: number;
  notes: string | null;
  created_at: string;
  updated_at: string;
  item?: Pick<Item, 'id' | 'name' | 'sku' | 'unit_of_measure'>;
}

export interface SupplierInvoice {
  id: string;
  clinic_id: string;
  supplier_id: string;
  purchase_order_id: string | null;
  invoice_number: string;
  invoice_date: string;
  due_date: string | null;
  currency: string;
  total_amount: number;
  is_void: boolean;
  attachment_path: string | null;
  attachment_name: string | null;
  notes: string | null;
  created_by: string | null;
  created_at: string;
  updated_at: string;
  supplier?: Pick<Supplier, 'id' | 'name'>;
}

export interface SupplierPayment {
  id: string;
  clinic_id: string;
  supplier_id: string;
  invoice_id: string | null;
  payment_date: string;
  amount: number;
  currency: string;
  method: PaymentMethod;
  reference: string | null;
  notes: string | null;
  created_by: string | null;
  created_at: string;
  supplier?: Pick<Supplier, 'id' | 'name'>;
  invoice?: Pick<SupplierInvoice, 'id' | 'invoice_number'> | null;
}

export interface SupplierBalanceSummary {
  clinic_id: string;
  supplier_id: string;
  currency: string;
  total_invoiced: number;
  total_paid: number;
  outstanding_balance: number;
  invoice_count: number;
  payment_count: number;
  earliest_due_date: string | null;
}

export interface AuditLog {
  id: string;
  clinic_id: string;
  actor_id: string | null;
  action: string;
  entity_type: string;
  entity_id: string | null;
  summary: string;
  metadata: Record<string, unknown>;
  created_at: string;
  actor?: Pick<Profile, 'id' | 'full_name' | 'email'> | null;
}

export interface DashboardSummary {
  expiry_warning_days: number;
  active_items: number;
  low_stock_items: number;
  expiring_batches: number;
  expired_batches: number;
  quarantined_batches: number;
  open_purchase_orders: number;
  supplier_balances: Array<{ currency: string; outstanding: number }>;
  can_view_financials: boolean;
}
