import type { BatchStatus, ClinicRole, MovementType, PoStatus } from '@/types/database';

export const CURRENCIES = [
  'USD',
  'EUR',
  'GBP',
  'INR',
  'CAD',
  'AUD',
  'SGD',
  'AED',
  'JPY',
  'ZAR',
] as const;

export const COMMON_TIMEZONES = [
  'UTC',
  'America/New_York',
  'America/Chicago',
  'America/Denver',
  'America/Los_Angeles',
  'America/Toronto',
  'Europe/London',
  'Europe/Paris',
  'Europe/Berlin',
  'Asia/Kolkata',
  'Asia/Dubai',
  'Asia/Singapore',
  'Asia/Tokyo',
  'Australia/Sydney',
] as const;

export function formatCurrency(amount: number | string | null | undefined, currency = 'USD'): string {
  const num = Number(amount ?? 0);
  const code = (currency || 'USD').trim().toUpperCase();
  try {
    return new Intl.NumberFormat(undefined, {
      style: 'currency',
      currency: code,
      minimumFractionDigits: code === 'JPY' ? 0 : 2,
      maximumFractionDigits: code === 'JPY' ? 0 : 2,
    }).format(Number.isFinite(num) ? num : 0);
  } catch {
    return `${code} ${num.toFixed(2)}`;
  }
}

export function formatQuantity(qty: number | string | null | undefined, unit?: string): string {
  const num = Number(qty ?? 0);
  const formatted = new Intl.NumberFormat(undefined, {
    maximumFractionDigits: 3,
  }).format(Number.isFinite(num) ? num : 0);
  return unit ? `${formatted} ${unit}` : formatted;
}

export function formatDate(dateStr: string | null | undefined, timezone?: string): string {
  if (!dateStr) return '—';
  // Preserve pure YYYY-MM-DD dates without timezone day-shift
  if (/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) {
    const [y, m, d] = dateStr.split('-').map(Number);
    const dt = new Date(Date.UTC(y, m - 1, d));
    return new Intl.DateTimeFormat(undefined, {
      year: 'numeric',
      month: 'short',
      day: 'numeric',
      timeZone: 'UTC',
    }).format(dt);
  }
  const dt = new Date(dateStr);
  if (Number.isNaN(dt.getTime())) return '—';
  try {
    return new Intl.DateTimeFormat(undefined, {
      year: 'numeric',
      month: 'short',
      day: 'numeric',
      timeZone: timezone || undefined,
    }).format(dt);
  } catch {
    return dt.toLocaleDateString();
  }
}

export function formatDateTime(dateStr: string | null | undefined, timezone?: string): string {
  if (!dateStr) return '—';
  const dt = new Date(dateStr);
  if (Number.isNaN(dt.getTime())) return '—';
  try {
    return new Intl.DateTimeFormat(undefined, {
      year: 'numeric',
      month: 'short',
      day: 'numeric',
      hour: '2-digit',
      minute: '2-digit',
      timeZone: timezone || undefined,
    }).format(dt);
  } catch {
    return dt.toLocaleString();
  }
}

export function todayIsoDate(): string {
  const d = new Date();
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${y}-${m}-${day}`;
}

export function daysUntilDate(dateStr: string | null | undefined): number | null {
  if (!dateStr) return null;
  const [y, m, d] = dateStr.slice(0, 10).split('-').map(Number);
  if (!y || !m || !d) return null;
  const now = new Date();
  const todayUtc = Date.UTC(now.getFullYear(), now.getMonth(), now.getDate());
  const targetUtc = Date.UTC(y, m - 1, d);
  return Math.round((targetUtc - todayUtc) / 86_400_000);
}

export type ExpiryState = 'none' | 'expired' | 'expiring_soon' | 'ok';

export function getExpiryState(
  expiryDate: string | null | undefined,
  warningDays: number,
): ExpiryState {
  const days = daysUntilDate(expiryDate);
  if (days === null) return 'none';
  if (days < 0) return 'expired';
  if (days <= warningDays) return 'expiring_soon';
  return 'ok';
}

export function movementLabel(type: MovementType): string {
  const map: Record<MovementType, string> = {
    receive: 'Received',
    use: 'Used / Dispensed',
    transfer_out: 'Transfer Out',
    transfer_in: 'Transfer In',
    return_to_supplier: 'Return to Supplier',
    damage: 'Damage',
    loss: 'Loss',
    correction: 'Correction',
    quarantine: 'Quarantined',
    release_quarantine: 'Released from Quarantine',
  };
  return map[type] ?? type;
}

export function poStatusLabel(status: PoStatus): string {
  const map: Record<PoStatus, string> = {
    draft: 'Draft',
    submitted: 'Submitted',
    partially_received: 'Partially Received',
    received: 'Received',
    cancelled: 'Cancelled',
  };
  return map[status] ?? status;
}

export function batchStatusLabel(status: BatchStatus): string {
  const map: Record<BatchStatus, string> = {
    active: 'Active',
    quarantined: 'Quarantined',
    depleted: 'Depleted',
    archived: 'Archived',
  };
  return map[status] ?? status;
}

export function roleLabel(role: ClinicRole): string {
  const map: Record<ClinicRole, string> = {
    owner: 'Owner',
    manager: 'Manager',
    staff: 'Staff',
    viewer: 'Viewer (Read-only)',
  };
  return map[role] ?? role;
}

export function roleDescription(role: ClinicRole): string {
  const map: Record<ClinicRole, string> = {
    owner: 'Full access to clinic settings, team, financials, suppliers, and inventory.',
    manager: 'Manage catalog, POs, suppliers, invoices/payments, corrections, and all reports.',
    staff: 'Receive stock, record usage, transfers, damage/loss, quarantine, and receive POs.',
    viewer: 'Read-only access to inventory, expiry alerts, and non-financial movements.',
  };
  return map[role] ?? '';
}

export function canManage(role: ClinicRole | null | undefined): boolean {
  return role === 'owner' || role === 'manager';
}

export function canOperate(role: ClinicRole | null | undefined): boolean {
  return role === 'owner' || role === 'manager' || role === 'staff';
}

export function canViewFinancials(role: ClinicRole | null | undefined): boolean {
  return role === 'owner' || role === 'manager';
}

export function isOwner(role: ClinicRole | null | undefined): boolean {
  return role === 'owner';
}

/** Friendly mapping for common Supabase / Postgres errors. */
export function getErrorMessage(error: unknown): string {
  if (!error) return 'An unexpected error occurred.';
  if (typeof error === 'string') return error;
  if (error instanceof Error) {
    const msg = error.message;
    if (msg.includes('Failed to fetch') || msg.includes('NetworkError')) {
      return 'Network error: could not reach the server. Please check your internet connection and try again.';
    }
    if (msg.includes('Invalid login credentials')) {
      return 'Incorrect email or password. Please try again.';
    }
    if (msg.includes('Email not confirmed')) {
      return 'Please verify your email address using the link sent to your inbox before signing in.';
    }
    if (msg.includes('User already registered')) {
      return 'An account with this email already exists. Try signing in or resetting your password.';
    }
    if (msg.includes('JWT expired') || msg.includes('session')) {
      return 'Your session has expired. Please sign in again.';
    }
    return msg;
  }
  if (typeof error === 'object' && 'message' in error && typeof error.message === 'string') {
    const msg = error.message;
    if (msg.includes('duplicate key')) {
      return 'A record with this unique identifier already exists.';
    }
    return msg;
  }
  return 'An unexpected error occurred.';
}
