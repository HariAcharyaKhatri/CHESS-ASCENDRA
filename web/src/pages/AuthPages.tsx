import { SkillPlacement, type Placement } from '../components/SkillPlacement';
import React, { useEffect, useRef, useState } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { ApiError, apiRequest, getStoredToken, type AccountRestrictionNotice } from '../services/api';
import { useAuth } from '../services/authContext';
import { COUNTRY_NAMES } from '../data/countries';
import { CountryFlag } from '../components/CountryFlag';
import { suggestCountryFromLocale } from '../utils/countrySuggest';

function buildReturnUrl(params: URLSearchParams): string {
  const next = params.get('next');
  if (!next || !next.startsWith('/')) return '/';
  const carry = new URLSearchParams();
  for (const k of ['tc', 'mode']) {
    const v = params.get(k);
    if (v) carry.set(k, v);
  }
  const qs = carry.toString();
  return qs ? `${next}${next.includes('?') ? '&' : '?'}${qs}` : next;
}

// A slow auth request may finish after navigation or a sign-in in another
// tab. Never replace the newer session, even if the original request succeeded.
function useAuthAttempt() {
  const mounted = useRef(false);
  const pending = useRef(false);
  useEffect(() => {
    mounted.current = true;
    return () => { mounted.current = false; };
  }, []);
  return {
    begin(expectedToken: string | null) {
      if (!mounted.current || pending.current || getStoredToken() !== expectedToken) return null;
      pending.current = true;
      return {
        current: () => mounted.current && getStoredToken() === expectedToken,
        mounted: () => mounted.current,
        finish: () => { pending.current = false; },
      };
    },
  };
}

export const LoginPage: React.FC = () => {
  const { setSession, token } = useAuth();
  const authAttempt = useAuthAttempt();
  const nav = useNavigate();
  const [params] = useSearchParams();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [restriction,setRestriction]=useState<AccountRestrictionNotice|null>(null);
  const [forgotMsg, setForgotMsg] = useState<string | null>(null);
  const [resetOpen, setResetOpen] = useState(false);
  const [resetToken, setResetToken] = useState('');
  const [newPassword, setNewPassword] = useState('');
  const submitReset = async (e: React.FormEvent) => {
    e.preventDefault(); setErr(null); setBusy(true);
    try {
      const result = await apiRequest('/api/v1/auth/reset-password', { method: 'POST', auth: false, body: { token: resetToken.trim(), newPassword } });
      setForgotMsg(result.message); setResetOpen(false); setResetToken(''); setNewPassword('');
    } catch (error: any) { setErr(error.message || 'Password reset failed.'); }
    finally { setBusy(false); }
  };
  const registerHref = params.toString() ? `/register?${params.toString()}` : '/register';

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (busy) return;
    const attempt = authAttempt.begin(token);
    if (!attempt) {
      if (getStoredToken() !== token) setErr('Session changed. Reopen the form to continue.');
      return;
    }
    setErr(null); setRestriction(null); setBusy(true);
    try {
      const data = await apiRequest('/api/v1/auth/login', { method: 'POST', auth: false, body: { email: email.trim(), password } });
      if (!attempt.current()) return;
      setSession(data.token, data.user);
      nav(buildReturnUrl(params));
    } catch (e: unknown) {
      if (attempt.current()) {
        if(e instanceof ApiError && e.code==='ACCOUNT_RESTRICTION')setRestriction(e.restriction??{});
        setErr(e instanceof Error?e.message:'Sign in failed.');
      }
    } finally {
      attempt.finish();
      if (attempt.mounted()) setBusy(false);
    }
  };

  const handleForgot = async () => {
    if (!email.trim()) { setErr('Enter your email above first.'); return; }
    setErr(null); setBusy(true);
    try {
      const res = await apiRequest('/api/v1/auth/forgot-password', { method: 'POST', auth: false, body: { email: email.trim() } });
      setForgotMsg(res.message);
      if (res.emailDeliveryConfigured) setResetOpen(true);
    } catch (e: any) { setErr(e.message); }
    finally { setBusy(false); }
  };

  return (
    <div style={{ maxWidth: 420, margin: '28px auto' }}>
      <div className="card">
        <div style={{ textAlign: 'center', marginBottom: 14 }}>
          <img src="./brand/crest.webp" alt="" className="brand-auth-crest" />
          <div style={{ fontSize: '0.72rem', fontWeight: 800, letterSpacing: '0.14em', color: 'var(--accent)', marginBottom: 4 }}>CHESS ASCENDRA</div>
          <h1 style={{ margin: 0, fontSize: '1.35rem' }}>Sign In</h1>
          <p className="secondary small" style={{ margin: '4px 0 0' }}>Same account across Android &amp; Web.</p>
        </div>
        {params.get('emailChanged')==='1' && <div className="notice" style={{ marginBottom: 12 }}>Email verified and changed. Sign in with your new address.{params.get('noticeUnavailable')==='1'?' Notification to the previous email could not be delivered.':''}</div>}
        {restriction?<div className="notice notice-error" role="alert" style={{marginBottom:12}}>
          <strong>Account restricted</strong><p>{restriction.message||err||'Account access is currently restricted.'}</p>
          {restriction.reasonCategory&&<p>Reason: {restriction.reasonCategory.replaceAll('_',' ')}</p>}
          {restriction.expiresAt===null&&restriction.reasonCategory?<p>Duration: Until revoked</p>:restriction.expiresAt&&<p>Until: {new Date(restriction.expiresAt).toLocaleString()}</p>}
          <Link to="/support">Submit an appeal</Link>
        </div>:err&&<div className="notice notice-error" style={{marginBottom:12}}>{err}</div>}
        {forgotMsg && <div className="notice" style={{ marginBottom: 12 }}>{forgotMsg}</div>}
        <p className="secondary small"><Link to="/support">Need help or appeal an account restriction?</Link></p>
        <form onSubmit={submit} className="grid">
          <div>
            <label className="label" htmlFor="auth-email">Email</label>
            <input id="auth-email" className="input" type="email" value={email} onChange={(e) => setEmail(e.target.value)} required autoComplete="email" />
          </div>
          <div>
            <label className="label">Password</label>
            <input className="input" type="password" value={password} onChange={(e) => setPassword(e.target.value)} required autoComplete="current-password" />
          </div>
          <button className="btn btn-primary btn-lg" type="submit" disabled={busy}>{busy ? 'Signing in…' : 'Sign In'}</button>
        </form>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 14 }} className="small">
          <button type="button" className="btn btn-ghost btn-sm" onClick={handleForgot} disabled={busy}>Forgot password?</button>
          <Link to={registerHref}>Create account</Link>
        </div>
        <button type="button" className="btn btn-ghost btn-sm" onClick={() => setResetOpen(v => !v)}>I have a recovery token</button>
        {resetOpen && <form onSubmit={submitReset} className="grid">
          <label className="label">Recovery token<input className="input" value={resetToken} onChange={e => setResetToken(e.target.value)} required minLength={20} autoComplete="off" /></label>
          <label className="label">New password<input className="input" type="password" value={newPassword} onChange={e => setNewPassword(e.target.value)} required minLength={8} maxLength={128} autoComplete="new-password" /></label>
          <button type="submit" className="btn btn-primary" disabled={busy}>Reset password</button>
        </form>}
      </div>
    </div>
  );
};

export const RegisterPage: React.FC = () => {
  const { setSession, user, token } = useAuth();
  const authAttempt = useAuthAttempt();
  const nav = useNavigate();
  const [params] = useSearchParams();
  const [username, setUsername] = useState('');
  const [countryChoice, setCountryChoice] = useState<string | null>(null);
  const [suggestedCountry] = useState(() => suggestCountryFromLocale()?.code ?? 'UN');
  // Preserve existing guest preferences, including an explicit Unspecified.
  const countryCode = countryChoice ?? (user?.isGuest ? user.profile.countryCode ?? 'UN' : suggestedCountry);
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [placement, setPlacement] = useState<Placement | null>(null);
  const [acceptedTerms, setAcceptedTerms] = useState(false); // Strictly unchecked by default!
  const [availMsg, setAvailMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [legalDocs, setLegalDocs] = useState<Array<{ docType: string; version: string; contentHash: string; publicationStatus: string }>>([]);
  const [legalLoading, setLegalLoading] = useState(true);
  const [legalError, setLegalError] = useState(false);
  const [legalRetry, setLegalRetry] = useState(0);
  const requiredDocs = ['terms_of_service', 'privacy_policy'] as const;
  const legalAcceptances = requiredDocs.flatMap(docType => {
    const doc = legalDocs.find(d => d.docType === docType && d.version && /^[a-f0-9]{64}$/i.test(d.contentHash));
    return doc ? [{docType,version:doc.version,contentHash:doc.contentHash,clientPlatform:'web',appVersion:'1.0.0-web'}] : [];
  });
  const legalReady = !legalLoading && !legalError && legalAcceptances.length === requiredDocs.length;

  useEffect(() => {
    let cancelled = false;
    setLegalLoading(true); setLegalError(false); setLegalDocs([]); setAcceptedTerms(false);
    apiRequest('/api/v1/legal/documents', { auth: false })
      .then(d => { if (!cancelled) {
        if (!Array.isArray(d.documents)) throw new Error('Invalid legal documents');
        const valid = d.documents.filter((doc: any) => doc &&
          ['terms_of_service','privacy_policy'].includes(doc.docType) &&
          typeof doc.version === 'string' && doc.version.length > 0 && doc.version.length <= 32 &&
          typeof doc.contentHash === 'string' && /^[a-f0-9]{64}$/i.test(doc.contentHash));
        if (!['terms_of_service','privacy_policy'].every(dt => valid.some((doc: any) => doc.docType === dt))) {
          throw new Error('Invalid legal documents');
        }
        setLegalDocs(valid);
      } })
      .catch(() => { if (!cancelled) setLegalError(true); })
      .finally(() => { if (!cancelled) setLegalLoading(false); });
    return () => { cancelled = true; };
  }, [legalRetry]);

  useEffect(() => {
    const trimmed = username.trim();
    if (!trimmed) { setAvailMsg(null); return; }
    let cancelled = false;
    setAvailMsg(null);
    const t = setTimeout(async () => {
      try {
        const r = await apiRequest(`/api/v1/auth/username-availability?username=${encodeURIComponent(trimmed)}`, { auth: false });
        if (!cancelled) setAvailMsg({ ok: Boolean(r.available), text: r.available ? 'Username available.' : (r.error || 'Unavailable.') });
      } catch { if (!cancelled) setAvailMsg(null); }
    }, 300);
    return () => { cancelled = true; clearTimeout(t); };
  }, [username]);

  const hasDraft = legalDocs.some((d) => d.docType === 'terms_of_service' && d.publicationStatus === 'draft');

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (busy) return;
    if (!placement || (['advanced', 'master'].includes(placement.level) && placement.answers?.length !== 3)) { setErr('Choose a level and complete any required puzzles.'); return; }
    if (!legalReady) { setErr('Could not verify current terms. Please retry.'); return; }
    if (!acceptedTerms) { setErr('Please check the agreement box first.'); return; }
    if (token && !user) { setErr('Wait for the existing session to be verified before registering, so guest progress is not lost.'); return; }
    const attempt = authAttempt.begin(token);
    if (!attempt) {
      if (getStoredToken() !== token) setErr('Session changed. Reopen the form to continue.');
      return;
    }
    setErr(null); setBusy(true);
    try {
      // The backend validates both hashes and records consent with the actual
      // newly created/upgraded account, before returning a session token.
      const data = await apiRequest('/api/v1/auth/register', { method: 'POST', auth: user?.isGuest === true, body: {
        username: username.trim(), email: email.trim(), password,
        countryCode: user?.isGuest && countryChoice === null ? undefined : countryCode, legalAcceptances, placement,
      } });
      if (!attempt.current()) return;
      setSession(data.token, data.user);
      nav(buildReturnUrl(params));
    } catch (e: unknown) {
      if (attempt.current()) {
        setErr(e instanceof Error ? e.message : 'Registration failed.');
        if (e instanceof ApiError && e.code === 'LEGAL_HASH_MISMATCH') {
          setAcceptedTerms(false); setLegalRetry(v => v + 1);
        }
      }
    } finally {
      attempt.finish();
      if (attempt.mounted()) setBusy(false);
    }
  };

  return (
    <div style={{ maxWidth: 460, margin: '20px auto' }}>
      <div className="card">
        <div style={{ textAlign: 'center', marginBottom: 10 }}>
          <img src="./brand/crest.webp" alt="" className="brand-auth-crest" style={{ height: 48 }} />
          <div style={{ fontSize: '0.7rem', fontWeight: 800, letterSpacing: '0.14em', color: 'var(--accent)', marginBottom: 2 }}>CHESS ASCENDRA</div>
          <h1 style={{ margin: 0, fontSize: '1.35rem' }}>{user?.isGuest ? 'Keep your guest progress' : 'Create Account'}</h1>
        </div>
        <p className="secondary small" style={{ textAlign: 'center', marginTop: 0 }}>Start with a letter. 3–24 letters, numbers or underscores; no spaces.</p>
        {hasDraft && (
          <div className="notice" style={{ marginBottom: 12 }}>
            <strong>Draft Notice:</strong> Terms &amp; Privacy v1.0 are draft pending operator contacts. Offline chess welcomes players of all ages.
          </div>
        )}
        {err && <div className="notice notice-error" style={{ marginBottom: 12 }}>{err}</div>}
        {legalLoading && <p role="status" className="small muted">Loading current terms and privacy policy…</p>}
        {!legalLoading && !legalReady && <div role="alert" className="notice notice-error">Could not load current terms. <button type="button" className="btn btn-sm" onClick={() => setLegalRetry(v => v + 1)}>Retry</button></div>}
        <form onSubmit={submit} className="grid">
          <div>
            <label className="label" htmlFor="register-username">Username</label>
            <input id="register-username" className="input" value={username} onChange={(e) => setUsername(e.target.value)} required minLength={3} maxLength={24} pattern="[A-Za-z][A-Za-z0-9_]*" placeholder="e.g. Hari_99" />
            {availMsg && <div className="tiny" style={{ marginTop: 4, color: availMsg.ok ? 'var(--success)' : 'var(--danger)' }}>{availMsg.text}</div>}
          </div>
          <div>
            <label className="label" htmlFor="auth-email">Email</label>
            <input id="auth-email" className="input" type="email" value={email} onChange={(e) => setEmail(e.target.value)} required autoComplete="email" />
          </div>
          <div>
            <label className="label" htmlFor="register-password">Password</label>
            <input id="register-password" aria-describedby="register-password-help" className="input" type="password" value={password} onChange={(e) => setPassword(e.target.value)} required minLength={8} autoComplete="new-password" />
            <div id="register-password-help" className="tiny muted" style={{marginTop:4}}>At least 8 characters</div>
          </div>
          <div>
            <label className="label" htmlFor="register-country">Country / Region (optional)</label>
            <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
              <CountryFlag code={countryCode} width={26} height={19} />
              <select id="register-country" className="select" value={countryCode} onChange={e => setCountryChoice(e.target.value)}>
                {Object.entries(COUNTRY_NAMES).map(([code, name]) => <option key={code} value={code}>{name}</option>)}
              </select>
            </div>
            <div className="tiny muted" style={{ marginTop: 4 }}>Suggested from browser region when available. Change or choose International / Unspecified. You can change or hide your flag in Settings anytime.</div>
          </div>
          <SkillPlacement value={placement} onChange={setPlacement} />
          <div className="card-elevated small">
            <label style={{ display: 'flex', gap: 10, alignItems: 'flex-start', cursor: 'pointer' }}>
              <input type="checkbox" disabled={!legalReady || busy} checked={acceptedTerms} onChange={(e) => setAcceptedTerms(e.target.checked)} style={{ marginTop: 3 }} />
              <span>
                I agree to the <Link to="/legal/terms_of_service" target="_blank">Terms of Service</Link> and acknowledge the{' '}
                <Link to="/legal/privacy_policy" target="_blank">Privacy Policy</Link>. See also{' '}
                <Link to="/legal/fair_play_policy" target="_blank">Fair Play</Link> &amp;{' '}
                <Link to="/legal/ai_opponent_policy" target="_blank">AI Policy</Link>.
              </span>
            </label>
          </div>
          <button className="btn btn-primary btn-lg" type="submit" disabled={busy || !acceptedTerms || !legalReady}>
            {busy ? 'Creating…' : 'Accept & Create Account'}
          </button>
        </form>
        <div className="small muted" style={{ marginTop: 12, textAlign: 'center' }}>
          Already on Android? <Link to="/login">Sign in here</Link>.
        </div>
      </div>
    </div>
  );
};
