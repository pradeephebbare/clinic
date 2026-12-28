import { createClient, type SupabaseClient } from '@supabase/supabase-js';

const supabaseUrl = import.meta.env.VITE_SUPABASE_URL?.trim();
const supabaseAnonKey = import.meta.env.VITE_SUPABASE_ANON_KEY?.trim();

export const isSupabaseConfigured = Boolean(
  supabaseUrl &&
    supabaseAnonKey &&
    !supabaseUrl.includes('YOUR_PROJECT_REF') &&
    !supabaseAnonKey.includes('your-public-anon-key'),
);

// Guard against accidentally placing a service_role key in browser env vars.
if (supabaseAnonKey && supabaseAnonKey.toLowerCase().includes('service_role')) {
  throw new Error(
    'Security error: Do not expose a Supabase service_role key in browser environment variables.',
  );
}

// Always instantiate a client (with harmless placeholder when unconfigured so imports never crash);
// the UI checks `isSupabaseConfigured` and renders clear setup instructions if missing.
export const supabase: SupabaseClient = createClient(
  supabaseUrl || 'http://127.0.0.1:54321',
  supabaseAnonKey || 'placeholder-anon-key',
  {
    auth: {
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: true,
    },
  },
);

export const APP_URL =
  import.meta.env.VITE_APP_URL?.trim() ||
  (typeof window !== 'undefined' ? window.location.origin : 'http://localhost:5173');

export const STORAGE_BUCKET = 'batch-documents';

/** Upload a PDF/image attachment into the clinic-scoped private storage bucket. */
export async function uploadClinicDocument(
  clinicId: string,
  folder: 'batches' | 'invoices',
  file: File,
): Promise<{ path: string; name: string }> {
  const allowed = ['application/pdf', 'image/jpeg', 'image/png', 'image/webp'];
  if (!allowed.includes(file.type)) {
    throw new Error('Only PDF, JPG, PNG, or WebP files are allowed.');
  }
  if (file.size > 10 * 1024 * 1024) {
    throw new Error('File must be 10 MB or smaller.');
  }

  const safeName = file.name.replace(/[^a-zA-Z0-9._-]/g, '_');
  const uniquePrefix = crypto.randomUUID().slice(0, 8);
  const path = `${clinicId}/${folder}/${uniquePrefix}-${safeName}`;

  const { error } = await supabase.storage.from(STORAGE_BUCKET).upload(path, file, {
    cacheControl: '3600',
    upsert: false,
    contentType: file.type,
  });

  if (error) {
    throw new Error(`Upload failed: ${error.message}`);
  }
  return { path, name: file.name };
}

/** Generate a short-lived signed URL for viewing a private attachment. */
export async function createSignedDocumentUrl(path: string): Promise<string> {
  const { data, error } = await supabase.storage
    .from(STORAGE_BUCKET)
    .createSignedUrl(path, 300);
  if (error || !data?.signedUrl) {
    throw new Error(error?.message || 'Unable to generate download link.');
  }
  return data.signedUrl;
}
