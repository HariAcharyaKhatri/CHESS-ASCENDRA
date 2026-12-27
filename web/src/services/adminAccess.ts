import { useEffect, useState } from 'react';
import { API_BASE_URL, ApiError } from './api';
import { useAuth } from './authContext';

const DESKTOP = '(min-width: 1024px)';
export function isAdminDesktop(): boolean {
  if (typeof window.matchMedia !== 'function') return false;
  const ua = navigator.userAgent || '';
  const mobile = (navigator as Navigator & { userAgentData?: { mobile?: boolean } }).userAgentData?.mobile;
  const masqueradingTablet = navigator.platform==='MacIntel' && navigator.maxTouchPoints>1;
  return !mobile && !masqueradingTablet && !/Android|iPhone|iPad|iPod|Windows Phone|Mobile/i.test(ua) &&
    window.matchMedia(DESKTOP).matches;
}

export async function secureAdminRequest<T>(
  bearer: string, path: string, opts: { method?: string; body?: unknown; adminSession?: string; signal?: AbortSignal } = {},
): Promise<T> {
  // There is no privileged token in browser storage. Only the in-memory
  // short-lived token in AdminConsole is accepted by the backend.
  const headers: Record<string, string> = { Authorization: `Bearer ${bearer}`, Accept: 'application/json' };
  if (opts.body !== undefined) headers['Content-Type'] = 'application/json';
  if (opts.adminSession) headers['X-Ascendra-Admin-Session'] = opts.adminSession;
  const response = await fetch(`${API_BASE_URL}/api/v1/admin${path}`, {
    method: opts.method ?? 'GET', headers, body: opts.body === undefined ? undefined : JSON.stringify(opts.body),
    signal: opts.signal, cache: 'no-store', credentials: 'omit', redirect: 'error',
  });
  let data: any = {};
  try { if(response.status!==204)data = await response.json(); } catch { if(response.ok)throw new ApiError(502,'Server returned an invalid administrative response.'); }
  if (!response.ok) throw new ApiError(response.status, typeof data?.error === 'string' ? data.error : `Request failed (${response.status})`, data?.code);
  return data as T;
}

export function useAdminAccess() {
  const { user, token, loading } = useAuth();
  const [desktop, setDesktop] = useState(isAdminDesktop);
  const [state, setState] = useState<{ bearer: string; id: string; eligible: boolean; configured: boolean } | null>(null);
  const [failed, setFailed] = useState(false);
  const [checking, setChecking] = useState(false);
  const [refresh, setRefresh] = useState(0);
  useEffect(() => {
    if (!window.matchMedia) return;
    const media = window.matchMedia(DESKTOP);
    let timer:ReturnType<typeof setTimeout>|undefined;
    const sync = () => {if(timer)clearTimeout(timer);timer=setTimeout(()=>setDesktop(isAdminDesktop()),180);};
    media.addEventListener?.('change', sync);
    window.addEventListener('resize', sync);
    sync();
    return () => { if(timer)clearTimeout(timer);media.removeEventListener?.('change', sync); window.removeEventListener('resize', sync); };
  }, []);
  useEffect(() => {
    setState(null);
    setFailed(false);
    if (!desktop || !user || user.isGuest || !token) { setChecking(false); return; }
    const controller = new AbortController();
    const id = user.id;
    setChecking(true);
    void secureAdminRequest<{ eligible: boolean; configured: boolean }>(token, '/access', { signal: controller.signal }).then(r => {
      if (!controller.signal.aborted) {
        setState({ bearer: token, id, eligible: r?.eligible === true, configured: r?.configured === true });
      }
    }).catch(() => {
      if (!controller.signal.aborted) setFailed(true);
    }).finally(() => { if (!controller.signal.aborted) setChecking(false); });
    return () => controller.abort();
  }, [desktop, user?.id, user?.isGuest, token, refresh]);
  const matched = desktop && user && !user.isGuest && state?.id === user.id && state.bearer === token;
  return { desktop, eligible: !!matched && state?.eligible === true, configured: !!matched && state?.configured === true,
    checking: !!(desktop && user && !user.isGuest && token && (checking || (!matched && !failed))), failed,
    retry: () => setRefresh(n => n + 1) };
}
