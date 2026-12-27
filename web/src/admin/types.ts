export type Row = Record<string, unknown>;
export const categories = ['bullet', 'blitz', 'rapid', 'classical'] as const;
export type Category = typeof categories[number];
export interface ListResult {
  items: Row[];
  total: number;
  page?: number;
  limit?: number;
  [key: string]: unknown;
}
export interface PrivilegedSession {
  sessionToken: string;
  expiresAt: string;
  idleTimeoutSeconds: number;
  stepUpExpiresAt: string;
}
export interface AdminRequest {
  <T = Row>(path: string, options?: { method?: string; body?: unknown; signal?: AbortSignal }): Promise<T>;
}
export interface Field {
  key: string;
  label: string;
  type?: 'text' | 'textarea' | 'number' | 'select' | 'datetime-local' | 'multi';
  choices?: { value: string; label: string; image?: string; color?: string }[];
  initial?: string;
  placeholder?: string;
  required?: boolean;
  min?: number;
  max?: number;
}
export interface Action {
  title: string;
  explanation?: string;
  path: string;
  method?: 'POST' | 'DELETE' | 'PATCH';
  fields?: Field[];
  payload?: Record<string, unknown>;
  transform?: (values: Record<string, string | string[]>) => Record<string, unknown>;
  danger?: boolean;
  reason?: boolean;
  onSuccess?: (response: unknown) => void;
  confirmation?: string;
}
export const row = (v: unknown): Row => v && typeof v === 'object' && !Array.isArray(v) ? v as Row : {};
export const rows = (v: unknown): Row[] => Array.isArray(v) ? v.map(row) : [];
export function textOf(value: unknown, fallback = '—'): string {
  if (value === null || value === undefined || value === '') return fallback;
  if (typeof value === 'boolean') return value ? 'Yes' : 'No';
  if (typeof value === 'number') return Number.isFinite(value) ? String(value) : fallback;
  if (typeof value === 'string') return value;
  return fallback;
}
export function titleCase(s: string) { return s.replace(/([a-z])([A-Z])/g, '$1 $2').replace(/_/g, ' ').replace(/(^|\s)\S/g, x => x.toUpperCase()); }
export function dateOf(value: unknown): string {
  if (value === null || value === undefined || value === '') return '—';
  const d = new Date(typeof value === 'number' ? value : String(value));
  return Number.isNaN(d.getTime()) ? '—' : d.toLocaleString(undefined, { dateStyle: 'medium', timeStyle: 'short' });
}
export function numeric(value: unknown): string {
  return typeof value === 'number' && Number.isFinite(value) ? new Intl.NumberFormat(undefined, { maximumFractionDigits: 1 }).format(value) : '—';
}
export function minutes(value: unknown) {
  if (typeof value !== 'number' || !Number.isFinite(value)) return '—';
  const s = Math.max(0, Math.floor(value / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2,'0')}`;
}
export const idOf = (item: Row) => String(item.id ?? '');
export const opts = (values: readonly string[]) => values.map(value => ({ value, label: titleCase(value) }));
