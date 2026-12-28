import { z } from 'zod';

export const loginSchema = z.object({
  email: z.string().trim().email('Enter a valid email address.'),
  password: z.string().min(6, 'Password must be at least 6 characters.'),
});

export const signupSchema = z
  .object({
    fullName: z.string().trim().min(2, 'Enter your full name.').max(100),
    email: z.string().trim().email('Enter a valid email address.'),
    password: z.string().min(8, 'Password must be at least 8 characters.'),
    confirmPassword: z.string(),
  })
  .refine((d) => d.password === d.confirmPassword, {
    message: 'Passwords do not match.',
    path: ['confirmPassword'],
  });

export const clinicSchema = z.object({
  name: z.string().trim().min(2, 'Clinic name must be at least 2 characters.').max(120),
  code: z.string().trim().max(32).optional().or(z.literal('')),
  address: z.string().trim().max(300).optional().or(z.literal('')),
  phone: z.string().trim().max(40).optional().or(z.literal('')),
  email: z.string().trim().email('Enter a valid email.').optional().or(z.literal('')),
  timezone: z.string().trim().min(1, 'Select a timezone.'),
  default_currency: z.string().trim().length(3, 'Use a 3-letter currency code.'),
  expiry_warning_days: z.coerce
    .number()
    .int('Must be a whole number.')
    .min(1, 'Minimum 1 day.')
    .max(365, 'Maximum 365 days.'),
  allow_negative_stock: z.boolean(),
});

export const itemSchema = z.object({
  name: z.string().trim().min(2, 'Item name is required.').max(160),
  sku: z.string().trim().min(1, 'SKU or internal code is required.').max(64),
  category_id: z.string().optional().or(z.literal('')),
  preferred_supplier_id: z.string().optional().or(z.literal('')),
  description: z.string().trim().max(600).optional().or(z.literal('')),
  unit_of_measure: z.string().trim().min(1, 'Unit is required.').max(40),
  pack_size: z.string().trim().max(80).optional().or(z.literal('')),
  reorder_threshold: z.coerce.number().min(0, 'Must be 0 or greater.'),
  storage_instructions: z.string().trim().max(400).optional().or(z.literal('')),
  requires_refrigeration: z.boolean(),
});

export const supplierSchema = z.object({
  name: z.string().trim().min(2, 'Supplier name is required.').max(120),
  contact_person: z.string().trim().max(120).optional().or(z.literal('')),
  phone: z.string().trim().max(40).optional().or(z.literal('')),
  email: z.string().trim().email('Enter a valid email.').optional().or(z.literal('')),
  address: z.string().trim().max(300).optional().or(z.literal('')),
  default_currency: z.string().trim().length(3, 'Use a 3-letter currency code.'),
  payment_terms_days: z.coerce.number().int().min(0).max(365),
  notes: z.string().trim().max(600).optional().or(z.literal('')),
});

export const receiveStockSchema = z.object({
  item_id: z.string().uuid('Select an item.'),
  batch_number: z.string().trim().min(1, 'Batch/lot number is required.').max(80),
  quantity: z.coerce.number().positive('Quantity must be greater than zero.'),
  unit_cost: z.coerce.number().min(0, 'Cost cannot be negative.'),
  currency: z.string().trim().length(3),
  supplier_id: z.string().optional().or(z.literal('')),
  received_date: z.string().min(1, 'Received date is required.'),
  expiry_date: z.string().optional().or(z.literal('')),
  reference: z.string().trim().max(120).optional().or(z.literal('')),
  notes: z.string().trim().max(500).optional().or(z.literal('')),
});
