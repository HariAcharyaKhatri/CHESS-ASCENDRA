import React, { useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { Camera } from 'lucide-react';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { CountryFlag } from '../components/CountryFlag';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { AvatarUploadModal } from '../components/AvatarUploadModal';
import { suggestCountryFromLocale } from '../utils/countrySuggest';
import { loadGameplayPrefs, saveGameplayPrefs, type GameplayPrefs } from '../utils/gameplayPrefs';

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
  const [avatarOpen, setAvatarOpen] = useState(false);
  const [gPrefs, setGPrefs] = useState<GameplayPrefs>(() => loadGameplayPrefs());
  const [countrySuggestion, setCountrySuggestion] = useState<{ code: string; name: string } | null>(() => suggestCountryFromLocale());

  const updateGPrefs = (patch: Partial<GameplayPrefs>) => {
    const next = { ...gPrefs, ...patch };
    setGPrefs(next);
    saveGameplayPrefs(next);
  };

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

  const legalLinks = (
    <div className="card" style={{ marginBottom: 14 }}>
      <h3 style={{ marginTop: 0 }}>Legal &amp; Privacy Policies</h3>
      <div className="chip-row">
        <Link to="/legal/terms_of_service" className="chip">Terms of Service</Link>
        <Link to="/legal/privacy_policy" className="chip">Privacy Policy</Link>
        <Link to="/legal/fair_play_policy" className="chip">Fair Play</Link>
        <Link to="/legal/ai_opponent_policy" className="chip">AI Policy</Link>
        <Link to="/legal/community_guidelines" className="chip">Community</Link>
        <Link to="/legal/account_deletion_policy" className="chip">Deletion Policy</Link>
        <Link to="/legal/open_source_licenses" className="chip">Open-Source Licenses</Link>
      </div>
    </div>
  );

  if (!user) {
    return (
      <div style={{ maxWidth: 680 }}>
        <div className="page-header"><h1>Settings</h1></div>
        <div className="card" style={{ marginBottom: 14 }}>
          <p className="secondary small" style={{ marginTop: 0 }}>Sign in to edit your profile, photo, country, privacy settings, or delete your account.</p>
          <Link to="/login" className="btn btn-primary btn-sm">Sign In</Link>
        </div>
        <div className="card" style={{ marginBottom: 14 }}>
        <h3 style={{ marginTop: 0 }}>Board &amp; Gameplay Preferences</h3>
        <div className="grid" style={{ gap: 10 }}>
          <div>
            <label className="label">Piece Interaction</label>
            <select className="select" value={gPrefs.interactionMode} onChange={(e) => updateGPrefs({ interactionMode: e.target.value as GameplayPrefs['interactionMode'] })}>
              <option value="both">Tap and Drag (Default)</option>
              <option value="tap">Tap Only</option>
              <option value="drag">Drag Only</option>
            </select>
          </div>
          <label className="small secondary"><input type="checkbox" checked={gPrefs.enablePremoves} onChange={(e) => updateGPrefs({ enablePremoves: e.target.checked })} /> Enable Single Premove while waiting</label>
          <label className="small secondary"><input type="checkbox" checked={gPrefs.autoQueen} onChange={(e) => updateGPrefs({ autoQueen: e.target.checked })} /> Auto-Queen on pawn promotion</label>
          <label className="small secondary"><input type="checkbox" checked={gPrefs.animateMoves} onChange={(e) => updateGPrefs({ animateMoves: e.target.checked })} /> Smooth piece move animations (125 ms)</label>
        </div>
      </div>

      {legalLinks}
      </div>
    );
  }

  const avatarVersion = (user.profile as any).avatarVersion ?? 0;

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
      setMsg('Saved and synchronized with Android.');
    } catch (e: any) { setErr(e.message); }
  };

  const confirmDelete = async () => {
    setErr(null);
    try {
      await apiRequest('/api/v1/account', { method: 'DELETE', body: { password: delPw, confirmText: delText, reason: 'self_service_web' } });
      logout();
      nav('/');
    } catch (e: any) { setErr(e.message); }
  };

  return (
    <div style={{ maxWidth: 700 }}>
      <div className="page-header"><h1>Settings &amp; Privacy</h1></div>
      {msg && <div className="notice notice-ok" style={{ marginBottom: 10 }}>{msg}</div>}
      {err && <div className="notice notice-error" style={{ marginBottom: 10 }}>{err}</div>}

      <div className="card" style={{ marginBottom: 14 }}>
        <h3 style={{ marginTop: 0 }}>Profile &amp; Photo</h3>
        <div style={{ display: 'flex', alignItems: 'center', gap: 14, marginBottom: 14, flexWrap: 'wrap' }}>
          <PlayerAvatar userId={user.id} avatarVersion={avatarVersion} displayName={user.profile.displayName} size={72} isMe />
          <div>
            <button className="btn btn-sm" onClick={() => setAvatarOpen(true)}>
              <Camera size={14} /> {avatarVersion > 0 ? 'Change Photo' : 'Upload Photo'}
            </button>
            <div className="tiny muted" style={{ marginTop: 4 }}>256×256 WebP (max 40 KB) · EXIF/GPS stripped · Shared across Android &amp; Web.</div>
          </div>
        </div>
        <div className="grid">
          <div><label className="label">Display Name</label><input className="input" value={displayName} onChange={(e) => setDisplayName(e.target.value)} /></div>
          <div>
            <label className="label">Country (optional — never inferred from GPS or names)</label>
            {countryCode === 'UN' && countrySuggestion && (
              <div className="notice tiny" style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8, marginBottom: 8 }}>
                <span style={{ display: 'inline-flex', alignItems: 'center', gap: 6 }}>
                  <CountryFlag code={countrySuggestion.code} width={16} height={12} />
                  Suggested from browser locale: <strong>{countrySuggestion.name}</strong>
                </span>
                <span style={{ display: 'flex', gap: 6 }}>
                  <button type="button" className="btn btn-primary btn-sm" onClick={() => { setCountryCode(countrySuggestion.code); setCountrySuggestion(null); }}>Use</button>
                  <button type="button" className="btn btn-sm" onClick={() => setCountrySuggestion(null)}>Dismiss</button>
                </span>
              </div>
            )}
            <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
              <CountryFlag code={countryCode} width={26} height={19} />
              <select className="select" value={countryCode} onChange={(e) => setCountryCode(e.target.value)}>
                {countries.map((c) => <option key={c.code} value={c.code}>{c.name} ({c.code})</option>)}
              </select>
            </div>
          </div>
          <div><label className="label">Favorite Opening</label><input className="input" value={favOpening} onChange={(e) => setFavOpening(e.target.value)} placeholder="e.g. Sicilian Defense" /></div>
          <label className="small secondary"><input type="checkbox" checked={showCountry} onChange={(e) => setShowCountry(e.target.checked)} /> Show country flag publicly</label>
          <label className="small secondary"><input type="checkbox" checked={showRecent} onChange={(e) => setShowRecent(e.target.checked)} /> Show recent games on profile</label>
          <div><button className="btn btn-primary btn-sm" onClick={saveProfile}>Save Profile</button></div>
        </div>
      </div>

      <div className="card" style={{ marginBottom: 14 }}>
        <h3 style={{ marginTop: 0 }}>Board &amp; Gameplay Preferences</h3>
        <div className="grid" style={{ gap: 10 }}>
          <div>
            <label className="label">Piece Interaction</label>
            <select className="select" value={gPrefs.interactionMode} onChange={(e) => updateGPrefs({ interactionMode: e.target.value as GameplayPrefs['interactionMode'] })}>
              <option value="both">Tap and Drag (Default)</option>
              <option value="tap">Tap Only</option>
              <option value="drag">Drag Only</option>
            </select>
          </div>
          <label className="small secondary"><input type="checkbox" checked={gPrefs.enablePremoves} onChange={(e) => updateGPrefs({ enablePremoves: e.target.checked })} /> Enable Single Premove while waiting</label>
          <label className="small secondary"><input type="checkbox" checked={gPrefs.autoQueen} onChange={(e) => updateGPrefs({ autoQueen: e.target.checked })} /> Auto-Queen on pawn promotion</label>
          <label className="small secondary"><input type="checkbox" checked={gPrefs.animateMoves} onChange={(e) => updateGPrefs({ animateMoves: e.target.checked })} /> Smooth piece move animations (125 ms)</label>
        </div>
      </div>

      {legalLinks}

      <div className="card">
        <h3 style={{ marginTop: 0, color: 'var(--danger)' }}>Account Deletion</h3>
        <p className="secondary small">Permanently removes your email, password hash, profile photo, social links, country, and identifiers. Completed game PGNs remain anonymized.</p>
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

      <AvatarUploadModal
        open={avatarOpen}
        hasCustomAvatar={avatarVersion > 0}
        onClose={() => setAvatarOpen(false)}
        onUpdated={async (info) => {
          await refreshUser();
          setMsg(info.avatarVersion > 0
            ? `Profile photo saved (${((info.masterSizeBytes ?? 0) / 1024).toFixed(1)} KB master, ${((info.thumbSizeBytes ?? 0) / 1024).toFixed(1)} KB thumb).`
            : 'Profile photo removed.');
        }}
      />
    </div>
  );
};
