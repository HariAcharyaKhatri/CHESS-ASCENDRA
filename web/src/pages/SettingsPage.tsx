import React, { useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';

export const SettingsPage: React.FC = () => {
  const { user, refreshUser, logout } = useAuth();
  const nav = useNavigate();
  const [countries, setCountries] = useState<Array<{ code: string; name: string; flag: string }>>([]);
  const [displayName, setDisplayName] = useState('');
  const [countryCode, setCountryCode] = useState('UN');
  const [favOpening, setFavOpening] = useState('');
  const [showCountry, setShowCountry] = useState(true);
  const [showRecent, setShowRecent] = useState(true);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [delPw, setDelPw] = useState('');
  const [delText, setDelText] = useState('');
  const [showDelete, setShowDelete] = useState(false);

  useEffect(() => {
    apiRequest('/api/v1/countries', { auth: false }).then((d) => setCountries(d.countries ?? [])).catch(() => {});
  }, []);

  useEffect(() => {
    if (!user) return;
    setDisplayName(user.profile.displayName);
    setCountryCode(user.profile.countryCode || 'UN');
    setFavOpening(user.profile.favoriteOpening || '');
    setShowCountry(user.profile.privacySettings?.showCountry ?? true);
    setShowRecent(user.profile.privacySettings?.showRecentGames ?? true);
  }, [user]);

  if (!user) {
    return (
      <div className="card">
        <p>Please <Link to="/login">sign in</Link> to manage your profile and account settings.</p>
        <div className="chip-row" style={{ marginTop: 10 }}>
          <Link to="/legal/terms_of_service" className="chip">Terms</Link>
          <Link to="/legal/privacy_policy" className="chip">Privacy</Link>
          <Link to="/legal/open_source_licenses" className="chip">Licenses</Link>
        </div>
      </div>
    );
  }

  const saveProfile = async () => {
    setErr(null); setMsg(null);
    try {
      await apiRequest('/api/v1/profiles/me', {
        method: 'PUT',
        body: {
          displayName: displayName.trim(),
          countryCode,
          favoriteOpening: favOpening.trim(),
          privacySettings: { showCountry, showRecentGames: showRecent, allowChallenges: true },
        },
      });
      await refreshUser();
      setMsg('Profile settings saved and synchronized with Android.');
    } catch (e: any) { setErr(e.message); }
  };

  const confirmDelete = async () => {
    setErr(null);
    try {
      await apiRequest('/api/v1/account', {
        method: 'DELETE',
        body: { password: delPw, confirmText: delText, reason: 'self_service_web' },
      });
      logout();
      nav('/');
    } catch (e: any) { setErr(e.message); }
  };

  return (
    <div style={{ maxWidth: 700 }}>
      <div className="page-header"><h1>Settings, Legal & Privacy</h1></div>
      {msg && <div className="notice notice-ok" style={{ marginBottom: 10 }}>{msg}</div>}
      {err && <div className="notice notice-error" style={{ marginBottom: 10 }}>{err}</div>}

      <div className="card" style={{ marginBottom: 14 }}>
        <h3 style={{ marginTop: 0 }}>Profile</h3>
        <div className="grid">
          <div>
            <label className="label">Display Name</label>
            <input className="input" value={displayName} onChange={(e) => setDisplayName(e.target.value)} />
          </div>
          <div>
            <label className="label">Country (Optional — never inferred from GPS/IP)</label>
            <select className="select" value={countryCode} onChange={(e) => setCountryCode(e.target.value)}>
              {countries.map((c) => <option key={c.code} value={c.code}>{c.flag} {c.name} ({c.code})</option>)}
            </select>
          </div>
          <div>
            <label className="label">Favorite Opening</label>
            <input className="input" value={favOpening} onChange={(e) => setFavOpening(e.target.value)} placeholder="e.g. Sicilian Defense" />
          </div>
          <label className="small"><input type="checkbox" checked={showCountry} onChange={(e) => setShowCountry(e.target.checked)} /> Show country flag on public profile & leaderboards</label>
          <label className="small"><input type="checkbox" checked={showRecent} onChange={(e) => setShowRecent(e.target.checked)} /> Allow others to view recent games</label>
          <div><button className="btn btn-primary btn-sm" onClick={saveProfile}>Save Profile</button></div>
        </div>
      </div>

      <div className="card" style={{ marginBottom: 14 }}>
        <h3 style={{ marginTop: 0 }}>Legal & Privacy Documents</h3>
        <div className="chip-row">
          <Link to="/legal/terms_of_service" className="chip">Terms of Service</Link>
          <Link to="/legal/privacy_policy" className="chip">Privacy Policy</Link>
          <Link to="/legal/fair_play_policy" className="chip">Fair Play Policy</Link>
          <Link to="/legal/ai_opponent_policy" className="chip">AI Opponent Policy</Link>
          <Link to="/legal/community_guidelines" className="chip">Community Guidelines</Link>
          <Link to="/legal/account_deletion_policy" className="chip">Deletion Policy</Link>
          <Link to="/legal/open_source_licenses" className="chip">Open-Source Licenses</Link>
        </div>
      </div>

      <div className="card">
        <h3 style={{ marginTop: 0, color: 'var(--danger)' }}>Account Deletion</h3>
        <p className="muted small">Permanently removes your email, password hash, social links, country, and profile identifiers. Completed game PGNs remain anonymized.</p>
        {!showDelete ? (
          <button className="btn btn-danger btn-sm" onClick={() => setShowDelete(true)}>Delete My Account…</button>
        ) : (
          <div className="grid">
            <input className="input" type="password" placeholder="Current password" value={delPw} onChange={(e) => setDelPw(e.target.value)} />
            <input className="input" placeholder="Type DELETE to confirm" value={delText} onChange={(e) => setDelText(e.target.value)} />
            <div style={{ display: 'flex', gap: 8 }}>
              <button className="btn btn-danger btn-sm" disabled={delText !== 'DELETE'} onClick={confirmDelete}>Permanently Delete</button>
              <button className="btn btn-sm" onClick={() => setShowDelete(false)}>Cancel</button>
            </div>
          </div>
        )}
      </div>
    </div>
  );
};
