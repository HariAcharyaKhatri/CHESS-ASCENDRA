export const API_BASE_URL: string =
  (import.meta.env.VITE_API_URL as string | undefined)?.replace(/\/+$/, '') ||
  'https://chess-ascendra.onrender.com';

export const TOKEN_KEY = 'ascendra_jwt';
export const ACTIVE_MATCH_KEY = 'ascendra_active_match_id';

export function getStoredToken(): string | null {
  try {
    return localStorage.getItem(TOKEN_KEY);
  } catch {
    return null;
  }
}

export function setStoredToken(token: string | null): void {
  try {
    if (token) localStorage.setItem(TOKEN_KEY, token);
    else localStorage.removeItem(TOKEN_KEY);
  } catch {
    // ignore storage errors
  }
}

export interface AccountRestrictionNotice { reasonCategory?:string; expiresAt?:string|null; message?:string|null }
export class ApiError extends Error {
  constructor(public status: number, message: string, public code?: string, public restriction?:AccountRestrictionNotice) {
    super(message);
  }
}

export async function apiRequest<T = any>(
  path: string,
  options: { method?: string; body?: unknown; auth?: boolean; timeoutMs?: number } = {},
): Promise<T> {
  const headers: Record<string, string> = { 'Content-Type': 'application/json' };
  const token = getStoredToken();
  if (token && options.auth !== false) {
    headers.Authorization = `Bearer ${token}`;
  }
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout>;
  const deadline = new Promise<never>((_, reject) => {
    timer = setTimeout(() => {
      reject(new ApiError(408, 'Connection timed out. Retry when available. If this was a change, verify its result before retrying.', 'REQUEST_TIMEOUT'));
      controller.abort();
    }, options.timeoutMs ?? 60_000);
  });
  try {
  return await Promise.race([deadline, (async () => {
  const res = await fetch(`${API_BASE_URL}${path}`, {
    signal: controller.signal,
    method: options.method ?? 'GET',
    headers,
    body: options.body !== undefined ? JSON.stringify(options.body) : undefined,
  });
  const text = await res.text();
  let json: any = {};
  try {
    json = text ? JSON.parse(text) : {};
  } catch {
    json = { error: text || 'Unexpected response' };
  }
  if (!res.ok) {
    const restriction:AccountRestrictionNotice|undefined=json?.code==='ACCOUNT_RESTRICTION'&&json?.restriction&&typeof json.restriction==='object'
      ? {reasonCategory:typeof json.restriction.reasonCategory==='string'?json.restriction.reasonCategory:undefined,
         expiresAt:typeof json.restriction.expiresAt==='string'?json.restriction.expiresAt:null,
         message:typeof json.restriction.message==='string'?json.restriction.message:null}
      :undefined;
    throw new ApiError(res.status, json?.error ?? `HTTP ${res.status}`, json?.code, restriction);
  }
  return json as T;
  })()]);
  } finally { clearTimeout(timer!); }
}
