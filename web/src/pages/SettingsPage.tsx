import { changedProfileFields } from '../utils/profileChanges';
import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { Chess } from 'chess.js';
import {
  Accessibility,
  BarChart3,
  Bell,
  Camera,
  ChevronLeft,
  Gamepad2,
  Grid3X3,
  Lock,
  Mic,
  Monitor,
  Scale,
  Search,
  ShieldAlert,
  User,
  Users,
  Volume2,
} from 'lucide-react';
import { apiRequest, getStoredToken } from '../services/api';
import { useAuth } from '../services/authContext';
import { useThemePrefs } from '../services/themeContext';
import { vibrationSupported } from '../utils/useGameControls';
import { soundService } from '../services/soundService';
import { ChessBoard } from '../components/ChessBoard';
import { CountryFlag } from '../components/CountryFlag';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { AvatarUploadModal } from '../components/AvatarUploadModal';
import { suggestCountryFromLocale } from '../utils/countrySuggest';
import { COUNTRY_NAMES } from '../data/countries';
import { loadGameplayPrefs, saveGameplayPrefs, GAMEPLAY_PREFS_EVENT, type GameplayPrefs } from '../utils/gameplayPrefs';
import { APP_THEMES, BOARD_THEMES, SOUND_PACKS } from '../utils/themeSystem';

type SectionId =
  | 'board'
  | 'gameplay'
  | 'profile'
  | 'interface'
  | 'social'
  | 'notifications'
  | 'voice'
  | 'review'
  | 'account'
  | 'accessibility'
  | 'legal';

const SECTIONS: Array<{ id: SectionId; label: string; keywords: string; icon: React.ReactNode }> = [
  { id: 'board', label: 'Board & Pieces', keywords: 'board pieces sounds themes colors coordinates legal highlights preview', icon: <Grid3X3 size={16} /> },
  { id: 'gameplay', label: 'Gameplay', keywords: 'drag tap premove auto queen animation speed', icon: <Gamepad2 size={16} /> },
  { id: 'profile', label: 'Profile', keywords: 'avatar photo bio username country flag opening', icon: <User size={16} /> },
  { id: 'interface', label: 'Interface', keywords: 'app theme dark light classic olive obsidian emerald midnight blue royal gold graphite ivory ratings relic', icon: <Monitor size={16} /> },
  { id: 'social', label: 'Social', keywords: 'privacy friends challenges messages chat country', icon: <Users size={16} /> },
  { id: 'notifications', label: 'Notifications', keywords: 'alerts challenges friends game over low time', icon: <Bell size={16} /> },
  { id: 'voice', label: 'Voice Chess', keywords: 'microphone speech vosk hands free blindfold android', icon: <Mic size={16} /> },
  { id: 'review', label: 'Game Review', keywords: 'stockfish eval bar arrow auto start free ads', icon: <BarChart3 size={16} /> },
  { id: 'account', label: 'Account', keywords: 'password recovery delete logout security', icon: <ShieldAlert size={16} /> },
  { id: 'accessibility', label: 'Accessibility', keywords: 'contrast reduced motion coordinates highlights', icon: <Accessibility size={16} /> },
  { id: 'legal', label: 'Legal & About', keywords: 'terms privacy fair play ai licenses version', icon: <Scale size={16} /> },
];

const PREVIEW_FEN = new Chess().fen();

export const SettingsPage: React.FC = () => {
  const { user, token, refreshUser, confirmAvatarVersion, logout, setSession } = useAuth();
  const { prefs, draftPrefs, activePrefs, setDraftPatch, applyDraft, cancelDraft, updateImmediate, resetToDefault } = useThemePrefs();
  const nav = useNavigate();

  const [activeSection, setActiveSection] = useState<SectionId>('board');
  const [mobileDetailOpen, setMobileDetailOpen] = useState(false);
  const [search, setSearch] = useState('');
  const [boardTab, setBoardTab] = useState<'boards' | 'pieces' | 'sounds'>('boards');
  const [bots, setBots] = useState<Array<{ id: string; armyId: string; armyName: string; kingName: string; targetElo: number }>>([]);
  const [countries, setCountries] = useState<Array<{ code: string; name: string }>>(() => Object.entries(COUNTRY_NAMES).map(([code, name]) => ({ code, name })));

  const [displayName, setDisplayName] = useState('');
  const [bio, setBio] = useState('');
  const [countryCode, setCountryCode] = useState('UN');
  const [favOpening, setFavOpening] = useState('');
  const [showCountry, setShowCountry] = useState(true);
  const [showRecent, setShowRecent] = useState(true);
  const [allowChallenges, setAllowChallenges] = useState(true);
  const profileBaseline = useRef<{ owner: string; displayName: string; bio: string; countryCode: string; favoriteOpening: string } | null>(null);
  const privacyBaseline = useRef({ showCountry: true, showRecentGames: true, allowChallenges: true });
  const passwordBusy = useRef(false);
  const [passwordSaving, setPasswordSaving] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [curPw, setCurPw] = useState('');
  const [newPw, setNewPw] = useState('');
  const [delPw, setDelPw] = useState('');
  const [delText, setDelText] = useState('');
  const [showDelete, setShowDelete] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const deletionScope = useRef<{ owner: string | undefined; token: string | null; busy: boolean } | null>(null);
  useLayoutEffect(() => {
    const scope = { owner: user?.id, token: token ?? null, busy: false };
    deletionScope.current = scope;
    setDelPw(''); setDelText(''); setShowDelete(false); setDeleting(false);
    passwordBusy.current = false; setPasswordSaving(false);
    setCurPw(''); setNewPw(''); setErr(null); setMsg(null);
    return () => { if (deletionScope.current === scope) deletionScope.current = null; };
  }, [user?.id, token]);
  const [avatarOpen, setAvatarOpen] = useState(false);
  const [gPrefs, setGPrefs] = useState<GameplayPrefs>(() => loadGameplayPrefs());
  useEffect(()=>{const refresh=()=>setGPrefs(loadGameplayPrefs());window.addEventListener(GAMEPLAY_PREFS_EVENT,refresh);return()=>window.removeEventListener(GAMEPLAY_PREFS_EVENT,refresh)},[]);
  const [countrySuggestion, setCountrySuggestion] = useState<{ code: string; name: string } | null>(() => suggestCountryFromLocale());

  const updateGPrefs = (patch: Partial<GameplayPrefs>) => {
    const next = { ...gPrefs, ...patch };
    setGPrefs(next);
    saveGameplayPrefs(next);
    void updateImmediate(patch as any);
  };

  useEffect(() => {
    apiRequest<{ countries?: any[] }>('/api/v1/countries', { auth: false }).then((d) => { if (d.countries?.length) setCountries(d.countries); }).catch(() => {});
    apiRequest<{ bots?: any[] }>('/api/v1/config/registry', { auth: false }).then((d) => setBots(d.bots ?? [])).catch(() => {});
  }, []);

  useEffect(() => {
    if (!user) { profileBaseline.current = null; return; }
    const next = {
      owner: user.id,
      displayName: user.profile.displayName,
      bio: user.profile.bio ?? '',
      countryCode: user.profile.countryCode || 'UN',
      favoriteOpening: user.profile.favoriteOpening || '',
    };
    const previous = profileBaseline.current;
    const sameOwner = previous?.owner === next.owner;
    // Refresh clean fields, but never discard an in-progress edit for this owner.
    setDisplayName(value => sameOwner && value !== previous?.displayName ? value : next.displayName);
    setBio(value => sameOwner && value !== previous?.bio ? value : next.bio);
    setCountryCode(value => sameOwner && value !== previous?.countryCode ? value : next.countryCode);
    setFavOpening(value => sameOwner && value !== previous?.favoriteOpening ? value : next.favoriteOpening);
    profileBaseline.current = next;
    privacyBaseline.current = {
      showCountry: user.profile.privacySettings?.showCountry ?? true,
      showRecentGames: user.profile.privacySettings?.showRecentGames ?? true,
      allowChallenges: user.profile.privacySettings?.allowChallenges ?? true,
    };
    setShowCountry(user.profile.privacySettings?.showCountry ?? true);
    setShowRecent(user.profile.privacySettings?.showRecentGames ?? true);
    setAllowChallenges(user.profile.privacySettings?.allowChallenges ?? true);
  }, [user]);

  const filteredSections = useMemo(() => {
    const q = search.trim().toLowerCase();
    if (!q) return SECTIONS;
    return SECTIONS.filter((s) => s.label.toLowerCase().includes(q) || s.keywords.includes(q));
  }, [search]);

  const selectSection = (id: SectionId) => {
    setActiveSection(id);
    setMobileDetailOpen(true);
    setMsg(null);
    setErr(null);
  };

  const saveProfile = async () => {
    setErr(null); setMsg(null);
    try {
      await apiRequest('/api/v1/profiles/me', {
        method: 'PUT',
        body: {
          ...changedProfileFields({
            displayName: displayName.trim(), bio: bio.trim(), countryCode,
            favoriteOpening: favOpening.trim(),
          }, profileBaseline.current?.owner === user?.id && profileBaseline.current
            ? profileBaseline.current
            : { displayName: displayName.trim(), bio: bio.trim(), countryCode, favoriteOpening: favOpening.trim() }),
          privacySettings: Object.fromEntries(Object.entries({
            showCountry, showRecentGames: showRecent, allowChallenges,
          }).filter(([key, value]) => privacyBaseline.current[key as keyof typeof privacyBaseline.current] !== value)),
        },
      });
      await refreshUser();
      setMsg('Profile saved and synchronized across Android & Web.');
    } catch (e: any) { setErr(e.message); }
  };

  const handleChangePassword = async () => {
    const scope = deletionScope.current;
    if (!scope || passwordBusy.current) return;
    passwordBusy.current = true; setPasswordSaving(true);
    const current = () => deletionScope.current === scope && getStoredToken() === token;
    setErr(null); setMsg(null);
    try {
      const result = await apiRequest('/api/v1/auth/change-password', { method: 'POST', body: { currentPassword: curPw, newPassword: newPw } });
      if (!current() || result.user?.id !== user?.id) return;
      setSession(result.token, result.user);
      setCurPw(''); setNewPw('');
      setMsg('Password updated. Other sessions invalidated.');
    } catch (e: any) { if (current()) setErr(e.message); }
    finally {
      if (deletionScope.current === scope) {
        passwordBusy.current = false; setPasswordSaving(false);
      }
    }
  };

  const confirmDelete = async () => {
    const scope = deletionScope.current;
    const current = () => Boolean(scope?.owner && scope.token &&
      deletionScope.current === scope && getStoredToken() === scope.token);
    if (!scope || scope.busy || !current() || delText !== 'DELETE' || !delPw) return;
    scope.busy = true;
    setDeleting(true); setErr(null);
    try {
      await apiRequest('/api/v1/account', { method: 'DELETE', body: { password: delPw, confirmText: delText, reason: 'self_service_web' } });
      // The request was authorized for the captured account, not a session
      // that may have replaced it while the server was processing deletion.
      if (!current()) return;
      logout();
      nav('/');
    } catch (e: any) {
      if (current()) setErr(e.message);
    } finally {
      if (current()) { scope.busy = false; setDeleting(false); }
    }
  };

  const hasUnsavedPreview = draftPrefs !== null;
  const avatarVersion = user?.profile.avatarVersion ?? 0;

  return (
    <div className="settings-page">
      <div className="page-header" style={{ marginBottom: 12 }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
          {mobileDetailOpen && (
            <button type="button" className="btn btn-sm settings-mobile-back" onClick={() => setMobileDetailOpen(false)}>
              <ChevronLeft size={16} /> Back
            </button>
          )}
          <div>
            <h1 style={{ margin: 0 }}>Settings</h1>
            <div className="page-sub">Account preferences sync across Android &amp; Web; device controls stay local.</div>
          </div>
        </div>
      </div>

      {msg && <div className="notice notice-ok" style={{ marginBottom: 10 }}>{msg}</div>}
      {err && <div className="notice notice-error" style={{ marginBottom: 10 }}>{err}</div>}

      <div className={`settings-shell ${mobileDetailOpen ? 'show-detail' : 'show-list'}`}>
        {/* Searchable Settings Sidebar */}
        <aside className="settings-nav-card">
          <div className="settings-search-wrap">
            <Search size={15} className="muted" />
            <input
              className="settings-search"
              placeholder="Search Settings"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              aria-label="Search settings"
            />
          </div>
          <div className="settings-nav-list">
            {filteredSections.map((s) => (
              <button
                key={s.id}
                type="button"
                className={`settings-nav-item ${activeSection === s.id ? 'active' : ''}`}
                onClick={() => selectSection(s.id)}
              >
                {s.icon}
                <span>{s.label}</span>
              </button>
            ))}
            {filteredSections.length === 0 && (
              <div className="tiny muted" style={{ padding: 12 }}>No settings match "{search}".</div>
            )}
          </div>
        </aside>

        {/* Settings Detail Content */}
        <section className="settings-detail-card">
          {activeSection === 'board' && (
            <div>
              <h2 style={{ marginTop: 0 }}>Board &amp; Pieces</h2>
              <p className="small secondary" style={{ marginTop: -6 }}>
                Customize your board, piece set, and sound pack independently with live preview.
              </p>
              <div className="tabs" style={{ marginBottom: 14 }}>
                <button type="button" className={`tab ${boardTab === 'boards' ? 'active' : ''}`} onClick={() => setBoardTab('boards')}>Boards</button>
                <button type="button" className={`tab ${boardTab === 'pieces' ? 'active' : ''}`} onClick={() => setBoardTab('pieces')}>Pieces</button>
                <button type="button" className={`tab ${boardTab === 'sounds' ? 'active' : ''}`} onClick={() => setBoardTab('sounds')}>Sounds</button>
              </div>

              <div className="settings-preview-grid">
                <div>
                  {boardTab === 'boards' && (
                    <div className="cosmetic-grid">
                      {BOARD_THEMES.map((b) => {
                        const sel = activePrefs.boardTheme === b.id;
                        return (
                          <button
                            key={b.id}
                            type="button"
                            className={`cosmetic-swatch-card ${sel ? 'selected' : ''}`}
                            onClick={() => setDraftPatch({ boardTheme: b.id })}
                          >
                            <span className="board-mini-swatch">
                              <i style={{ background: b.light }} />
                              <i style={{ background: b.dark }} />
                              <i style={{ background: b.dark }} />
                              <i style={{ background: b.light }} />
                            </span>
                            <span className="tiny" style={{ fontWeight: 700 }}>{b.name}</span>
                          </button>
                        );
                      })}
                    </div>
                  )}

                  {boardTab === 'pieces' && (
                    <div className="grid" style={{ gap: 10 }}>
                      <div className="card-elevated small">
                        <strong>Standard Classic (Equipped)</strong>
                        <div className="tiny muted">Default tournament pieces available everywhere on Web &amp; Android.</div>
                      </div>
                      <div className="tiny muted" style={{ fontWeight: 700, textTransform: 'uppercase' }}>Kingdom Rewards (Android WebP Sets)</div>
                      <div className="cosmetic-grid">
                        {bots.slice(0, 12).map((b) => {
                          const owned = Boolean(user?.ownedArmyIds.includes(b.armyId));
                          return (
                            <div key={b.id} className="cosmetic-swatch-card" style={{ opacity: owned ? 1 : 0.72, cursor: 'default' }}>
                              {!owned && <Lock size={13} className="cosmetic-lock-icon" />}
                              <strong className="tiny">{b.armyName}</strong>
                              <span className="tiny muted">{owned ? 'Unlocked' : `Defeat ${b.kingName} (${b.targetElo})`}</span>
                            </div>
                          );
                        })}
                      </div>
                    </div>
                  )}

                  {boardTab === 'sounds' && (
                    <div className="grid" style={{ gap: 8 }}>
                      {SOUND_PACKS.map((sp) => {
                        const sel = activePrefs.soundPack === sp.id;
                        return (
                          <button
                            key={sp.id}
                            type="button"
                            className={`settings-radio-row ${sel ? 'selected' : ''}`}
                            onClick={() => {
                              setDraftPatch({ soundPack: sp.id });
                              soundService.setPack(sp.id);
                              if (sp.id !== 'silent') soundService.playMove();
                            }}
                          >
                            <Volume2 size={16} />
                            <div style={{ flex: 1, textAlign: 'left' }}>
                              <div className="small" style={{ fontWeight: 700 }}>{sp.name}</div>
                              <div className="tiny muted">{sp.description}</div>
                            </div>
                            <span className={`badge ${sel ? 'badge-ok' : ''}`}>{sel ? 'Selected' : 'Preview'}</span>
                          </button>
                        );
                      })}
                    </div>
                  )}

                  <div className="settings-action-bar">
                    <button type="button" className="btn btn-sm" onClick={() => { cancelDraft(); setMsg('Preview cancelled.'); }} disabled={!hasUnsavedPreview}>Cancel</button>
                    <button type="button" className="btn btn-sm" onClick={async () => { await resetToDefault(); setMsg('Reset to default theme, board, and sound.'); }}>Reset to Default</button>
                    <button type="button" className="btn btn-primary btn-sm" onClick={async () => { await applyDraft(); setMsg('Board & theme settings applied.'); }} disabled={!hasUnsavedPreview}>Apply</button>
                  </div>
                </div>

                <div className="settings-live-preview">
                  <div className="tiny muted" style={{ marginBottom: 6, fontWeight: 700 }}>LIVE PREVIEW</div>
                  <div style={{ maxWidth: 250 }}>
                    <ChessBoard fen={PREVIEW_FEN} interactive={false} animateMoves={false} />
                  </div>
                  <div className="tiny secondary" style={{ marginTop: 8 }}>
                    Theme: <strong>{APP_THEMES.find((t) => t.id === activePrefs.appTheme)?.name}</strong> · Board: <strong>{BOARD_THEMES.find((b) => b.id === activePrefs.boardTheme)?.name}</strong>
                  </div>
                </div>
              </div>
            </div>
          )}

          {activeSection === 'interface' && (
            <div>
              <h2 style={{ marginTop: 0 }}>Interface &amp; Application Themes</h2>
              <p className="small secondary" style={{ marginTop: -6 }}>
                Preview any of the 6 official CHESS ASCENDRA themes live, then click Apply to save across Android &amp; Web.
              </p>
              <div className="theme-grid">
                {APP_THEMES.map((t) => {
                  const sel = activePrefs.appTheme === t.id;
                  return (
                    <button
                      key={t.id}
                      type="button"
                      className={`theme-card ${sel ? 'selected' : ''}`}
                      onClick={() => setDraftPatch({ appTheme: t.id })}
                    >
                      <div className="theme-swatch-strip">
                        <span style={{ background: t.nav }} />
                        <span style={{ background: t.bg }} />
                        <span style={{ background: t.surface }} />
                        <span style={{ background: t.primary }} />
                        <span style={{ background: t.gold }} />
                      </div>
                      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 8 }}>
                        <strong className="small">{t.name}</strong>
                        <span className={`badge ${sel ? 'badge-ok' : ''}`}>{t.isLight ? 'Light' : 'Dark'}</span>
                      </div>
                      <div className="tiny muted" style={{ textAlign: 'left', marginTop: 3 }}>{t.description}</div>
                    </button>
                  );
                })}
              </div>
              <div className="grid" style={{ gap: 8, marginTop: 14 }}>
                <label className="settings-toggle-row">
                  <span>Show player ratings during games</span>
                  <input type="checkbox" checked={activePrefs.showPlayerRatings} onChange={(e) => void updateImmediate({ showPlayerRatings: e.target.checked })} />
                </label>
                <label className="settings-toggle-row">
                  <span>Show Relic badges beside usernames</span>
                  <input type="checkbox" checked={activePrefs.showRelicBadges} onChange={(e) => void updateImmediate({ showRelicBadges: e.target.checked })} />
                </label>
              </div>
              <div className="settings-action-bar">
                <button type="button" className="btn btn-sm" onClick={() => { cancelDraft(); setMsg('Theme preview reverted.'); }} disabled={!hasUnsavedPreview}>Cancel</button>
                <button type="button" className="btn btn-sm" onClick={async () => { await resetToDefault(); setMsg('Reset to Obsidian Emerald default.'); }}>Reset to Default</button>
                <button type="button" className="btn btn-primary btn-sm" onClick={async () => { await applyDraft(); setMsg('Theme saved.'); }} disabled={!hasUnsavedPreview}>Apply Theme</button>
              </div>
            </div>
          )}

          {activeSection === 'gameplay' && (
            <div className="grid" style={{ gap: 12 }}>
              <h2 style={{ margin: 0 }}>Gameplay</h2>
              <div>
                <label className="label">Piece Interaction Mode</label>
                <select className="select" value={gPrefs.interactionMode} onChange={(e) => updateGPrefs({ interactionMode: e.target.value as GameplayPrefs['interactionMode'] })}>
                  <option value="both">Tap and Drag (Default)</option>
                  <option value="tap">Tap Only</option>
                  <option value="drag">Drag Only</option>
                </select>
              </div>
              <label className="settings-toggle-row">
                <span>Enable premoves while waiting for opponent</span>
                <input type="checkbox" checked={gPrefs.enablePremoves} onChange={(e) => updateGPrefs({ enablePremoves: e.target.checked })} />
              </label>
              <div>
                <label className="label">Premove queue</label>
                <select className="select" aria-label="Premove queue size" value={gPrefs.premoveLimit} disabled={!gPrefs.enablePremoves} onChange={e => updateGPrefs({ premoveLimit: e.target.value === '5' ? 5 : 1 })}>
                  <option value={1}>Single premove</option><option value={5}>Multiple premoves</option>
                </select>
              </div>
              {vibrationSupported() && <label className="settings-toggle-row">
                <span>Vibration on move</span><input type="checkbox" checked={gPrefs.vibration} onChange={e => updateGPrefs({ vibration: e.target.checked })}/>
              </label>}
              <label className="settings-toggle-row">
                <span>Auto-Queen on pawn promotion</span>
                <input type="checkbox" checked={gPrefs.autoQueen} onChange={(e) => updateGPrefs({ autoQueen: e.target.checked })} />
              </label>
              <div className="tiny muted">Move highlighting and animations are automatic; reduced motion remains available in Accessibility.</div>
              <div>
                <label className="label">Animation Speed ({prefs.animationSpeed.toFixed(1)}×)</label>
                <input
                  type="range"
                  min={0.5}
                  max={2.0}
                  step={0.5}
                  value={prefs.animationSpeed}
                  onChange={(e) => void updateImmediate({ animationSpeed: Number(e.target.value) })}
                />
              </div>
            </div>
          )}

          {activeSection === 'profile' && (
            <div>
              <h2 style={{ marginTop: 0 }}>Public Profile</h2>
              {!user ? (
                <div className="card-elevated">
                  <p className="small secondary" style={{ marginTop: 0 }}>Sign in to edit your avatar, display name, bio, and country flag.</p>
                  <Link to="/login" className="btn btn-primary btn-sm">Sign In</Link>
                </div>
              ) : (
                <div className="grid" style={{ gap: 12 }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: 14, flexWrap: 'wrap' }}>
                    <PlayerAvatar userId={user.id} avatarVersion={avatarVersion} displayName={user.profile.displayName} size={72} isMe />
                    <div>
                      <button type="button" className="btn btn-sm" onClick={() => setAvatarOpen(true)}>
                        <Camera size={14} /> {avatarVersion > 0 ? 'Change Photo' : 'Upload Photo'}
                      </button>
                      <div className="tiny muted" style={{ marginTop: 4 }}>256×256 WebP (max 40 KB) · EXIF/GPS stripped · Shared across Android &amp; Web.</div>
                    </div>
                  </div>
                  <div><label className="label" htmlFor="settings-display-name">Display Name</label><input id="settings-display-name" className="input" value={displayName} onChange={(e) => setDisplayName(e.target.value)} maxLength={32} /></div>
                  <div><label className="label" htmlFor="settings-bio">Bio</label><textarea id="settings-bio" className="textarea" rows={3} value={bio} onChange={(e) => setBio(e.target.value)} maxLength={240} placeholder="Your short bio appears on your public profile." /></div>
                  <div>
                    <label className="label" htmlFor="settings-country">Country / Region</label>
                    <div className="tiny muted" style={{marginBottom:6}}>Editable. Never inferred from GPS or name.</div>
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
                      <select id="settings-country" className="select" value={countryCode} onChange={(e) => setCountryCode(e.target.value)}>
                        {countries.map((c) => <option key={c.code} value={c.code}>{c.name} ({c.code})</option>)}
                      </select>
                    </div>
                  </div>
                  <div><label className="label" htmlFor="settings-opening">Favorite Opening</label><input id="settings-opening" className="input" value={favOpening} onChange={(e) => setFavOpening(e.target.value)} placeholder="e.g. Sicilian Defense" /></div>
                  <div><button type="button" className="btn btn-primary btn-sm" onClick={saveProfile}>Save Profile</button></div>
                </div>
              )}
            </div>
          )}

          {activeSection === 'social' && (
            <div className="grid" style={{ gap: 10 }}>
              <h2 style={{ margin: 0 }}>Social &amp; Privacy</h2>
              <label className="settings-toggle-row">
                <span>Show country flag publicly</span>
                <input type="checkbox" checked={showCountry} onChange={(e) => setShowCountry(e.target.checked)} disabled={!user} />
              </label>
              <label className="settings-toggle-row">
                <span>Show recent games on public profile</span>
                <input type="checkbox" checked={showRecent} onChange={(e) => setShowRecent(e.target.checked)} disabled={!user} />
              </label>
              <label className="settings-toggle-row">
                <span>Allow direct challenges from friends</span>
                <input type="checkbox" checked={allowChallenges} onChange={(e) => setAllowChallenges(e.target.checked)} disabled={!user} />
              </label>
              <div>
                <label className="label">Direct Messages Scope</label>
                <select className="select" value={prefs.directMessagesScope} onChange={(e) => void updateImmediate({ directMessagesScope: e.target.value as any })}>
                  <option value="friends">Friends Only</option>
                  <option value="nobody">Nobody</option>
                  <option value="everyone">Everyone</option>
                </select>
              </div>
              {user && <div><button type="button" className="btn btn-primary btn-sm" onClick={saveProfile}>Save Privacy Settings</button></div>}
            </div>
          )}

          {activeSection === 'notifications' && (
            <div className="grid" style={{ gap: 10 }}>
              <h2 style={{ margin: 0 }}>Notifications</h2>
              <label className="settings-toggle-row">
                <span>Incoming friend challenges</span>
                <input type="checkbox" checked={prefs.notifyChallenges} onChange={(e) => void updateImmediate({ notifyChallenges: e.target.checked })} />
              </label>
              <label className="settings-toggle-row">
                <span>Friend requests</span>
                <input type="checkbox" checked={prefs.notifyFriendRequests} onChange={(e) => void updateImmediate({ notifyFriendRequests: e.target.checked })} />
              </label>
              <label className="settings-toggle-row">
                <span>Game completed summaries</span>
                <input type="checkbox" checked={prefs.notifyGameOver} onChange={(e) => void updateImmediate({ notifyGameOver: e.target.checked })} />
              </label>
              <label className="settings-toggle-row">
                <span>Low-time warnings</span>
                <input type="checkbox" checked disabled aria-label="Low time warning is always enabled" />
              </label>
            </div>
          )}

          {activeSection === 'voice' && (
            <div className="grid" style={{ gap: 10 }}>
              <h2 style={{ margin: 0 }}>Voice Chess</h2>
              <div className="notice">
                Hands-free Voice Chess (with offline Vosk grammar and Android speech recognition) runs natively on the Android app to avoid browser microphone quirks.
              </div>
              <div className="card-elevated small">
                <div><strong>Safety &amp; Fair-Play Rules:</strong></div>
                <ul className="tiny secondary" style={{ margin: '6px 0 0', paddingLeft: 18 }}>
                  <li>Microphone always starts <strong>OFF</strong> on every new game.</li>
                  <li>Allowed only in <strong>untimed</strong> or <strong>&gt; 10 min base time</strong> games.</li>
                  <li>Clarification chips deduplicate identical source squares and allow immediate escape with any new complete command.</li>
                  <li>Recognizer transcript, parser interpretation, and execution status are shown separately.</li>
                </ul>
              </div>
              <div><Link to="/download" className="btn btn-primary btn-sm">Download Android APK</Link></div>
            </div>
          )}

          {activeSection === 'review' && (
            <div className="grid" style={{ gap: 10 }}>
              <h2 style={{ margin: 0 }}>Game Review</h2>
              <label className="settings-toggle-row">
                <span>Automatically start review when opening a completed game</span>
                <input type="checkbox" checked={prefs.reviewAutoStart} onChange={(e) => void updateImmediate({ reviewAutoStart: e.target.checked })} />
              </label>
              <label className="settings-toggle-row">
                <span>Show evaluation bar during analysis</span>
                <input type="checkbox" checked={prefs.reviewShowEvalBar} onChange={(e) => void updateImmediate({ reviewShowEvalBar: e.target.checked })} />
              </label>
              <label className="settings-toggle-row">
                <span>Show best-move arrow during review</span>
                <input type="checkbox" checked={prefs.reviewShowBestArrow} onChange={(e) => void updateImmediate({ reviewShowBestArrow: e.target.checked })} />
              </label>
              <div className="tiny muted">Game Review is 100% free with zero advertisements (`Stockfish 18 Full NNUE` lazy download with bundled `Lite` fallback).</div>
            </div>
          )}

          {activeSection === 'account' && (
            <div className="grid" style={{ gap: 12 }}>
              <h2 style={{ margin: 0 }}>Account &amp; Security</h2>
              {!user ? (
                <div className="card-elevated">
                  <p className="small secondary" style={{ marginTop: 0 }}>Sign in to manage password or delete your account.</p>
                  <Link to="/login" className="btn btn-primary btn-sm">Sign In</Link>
                </div>
              ) : (
                <>
                  <div className="card-elevated">
                    <div className="small" style={{ fontWeight: 700, marginBottom: 8 }}>Change Password</div>
                    <div className="grid" style={{ gap: 8 }}>
                      <input className="input" type="password" placeholder="Current password" value={curPw} onChange={(e) => setCurPw(e.target.value)} />
                      <input className="input" type="password" placeholder="New password (min 8 chars)" value={newPw} onChange={(e) => setNewPw(e.target.value)} />
                      <div><button type="button" className="btn btn-sm" onClick={handleChangePassword} disabled={passwordSaving || !curPw || newPw.length < 8}>{passwordSaving ? 'Updating…' : 'Update Password'}</button></div>
                    </div>
                  </div>
                  <div className="notice tiny">
                    Self-service email password reset is prepared using single-use hashed tokens, but automated SMTP email delivery is not configured on free hosting yet.
                  </div>
                  <div className="card-elevated">
                    <div className="small" style={{ fontWeight: 700, color: 'var(--danger)', marginBottom: 6 }}>Delete Account</div>
                    <p className="tiny secondary" style={{ marginTop: 0 }}>Permanently removes personal info, photo, social links, and identifiers. Completed PGNs remain anonymized.</p>
                    {!showDelete ? (
                      <button type="button" className="btn btn-danger btn-sm" onClick={() => setShowDelete(true)}>Delete My Account…</button>
                    ) : (
                      <div className="grid" style={{ gap: 8 }}>
                        <input className="input" type="password" placeholder="Current password" value={delPw} disabled={deleting} onChange={(e) => setDelPw(e.target.value)} />
                        <input className="input" placeholder="Type DELETE to confirm" value={delText} disabled={deleting} onChange={(e) => setDelText(e.target.value)} />
                        <div style={{ display: 'flex', gap: 8 }}>
                          <button type="button" className="btn btn-danger btn-sm" disabled={deleting || !delPw || delText !== 'DELETE'} onClick={confirmDelete}>{deleting ? 'Deleting…' : 'Permanently Delete'}</button>
                          <button type="button" className="btn btn-sm" disabled={deleting} onClick={() => { setShowDelete(false); setDelPw(''); setDelText(''); }}>Cancel</button>
                        </div>
                      </div>
                    )}
                  </div>
                </>
              )}
            </div>
          )}

          {activeSection === 'accessibility' && (
            <div className="grid" style={{ gap: 10 }}>
              <h2 style={{ margin: 0 }}>Accessibility</h2>
              <label className="settings-toggle-row">
                <span>High-Contrast Mode</span>
                <input type="checkbox" checked={prefs.highContrast} onChange={(e) => void updateImmediate({ highContrast: e.target.checked })} />
              </label>
              <label className="settings-toggle-row">
                <span>Reduced Motion (disables glide &amp; decorative motion)</span>
                <input type="checkbox" checked={prefs.reducedMotion} onChange={(e) => void updateImmediate({ reducedMotion: e.target.checked })} />
              </label>
              <label className="settings-toggle-row">
                <span>Show Board Coordinates (a–h, 1–8)</span>
                <input type="checkbox" checked={prefs.showCoordinates} onChange={(e) => void updateImmediate({ showCoordinates: e.target.checked })} />
              </label>
              <label className="settings-toggle-row">
                <span>Show Legal Move Highlights</span>
                <input type="checkbox" checked disabled aria-label="Legal move indicators always enabled" />
              </label>
            </div>
          )}

          {activeSection === 'legal' && (
            <div className="grid" style={{ gap: 12 }}>
              <h2 style={{ margin: 0 }}>Legal &amp; About</h2>
              <div className="chip-row">
                <Link to="/legal/terms_of_service" className="chip">Terms of Service</Link>
                <Link to="/legal/privacy_policy" className="chip">Privacy Policy</Link>
                <Link to="/legal/fair_play_policy" className="chip">Fair Play</Link>
                <Link to="/legal/ai_opponent_policy" className="chip">AI Policy</Link>
                <Link to="/legal/community_guidelines" className="chip">Community</Link>
                <Link to="/legal/account_deletion_policy" className="chip">Deletion Policy</Link>
                <Link to="/legal/open_source_licenses" className="chip">Open-Source Licenses</Link>
              </div>
              <div className="card-elevated small">
                <div><strong>Chess Ascendra</strong> — Defeat. Unlock. Ascend.</div>
                <div className="tiny muted">Ad-free · Zero paid subscriptions · Cross-platform Android &amp; Web</div>
                <div className="tiny muted">Opening frequencies adapted from the <a href="https://database.lichess.org/broadcast/" target="_blank" rel="noreferrer">Lichess broadcast database</a> · <a href="https://creativecommons.org/licenses/by-sa/4.0/" target="_blank" rel="noreferrer">CC BY-SA 4.0</a>.</div>
              </div>
            </div>
          )}
        </section>
      </div>

      {user && (
        <AvatarUploadModal
          open={avatarOpen}
          hasCustomAvatar={avatarVersion > 0}
          onClose={() => setAvatarOpen(false)}
          onUpdated={(info) => {
            if (!confirmAvatarVersion(user.id, token, info.avatarVersion)) return;
            void refreshUser();
            setMsg(info.avatarVersion > 0
              ? `Profile photo saved (${((info.masterSizeBytes ?? 0) / 1024).toFixed(1)} KB master, ${((info.thumbSizeBytes ?? 0) / 1024).toFixed(1)} KB thumb).`
              : 'Profile photo removed.');
          }}
        />
      )}
    </div>
  );
};
