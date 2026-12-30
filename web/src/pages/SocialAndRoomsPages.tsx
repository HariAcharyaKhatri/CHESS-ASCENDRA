import React, { useEffect, useRef, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { Check, Copy, Swords } from 'lucide-react';
import { CATEGORY_LABEL, classifyTimeControl, matchModeIsRanked, matchModeLabel } from '../chess/timeCategory';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { useRealtime } from '../services/realtimeContext';
import { CountryFlag } from '../components/CountryFlag';
import { PlayerAvatar } from '../components/PlayerAvatar';

const CHALLENGE_PRESETS = [
  { label: '1+0', initialSeconds: 60, incrementSeconds: 0 },
  { label: '3+2', initialSeconds: 180, incrementSeconds: 2 },
  { label: '5+0', initialSeconds: 300, incrementSeconds: 0 },
  { label: '10+0', initialSeconds: 600, incrementSeconds: 0 },
  { label: '15+10', initialSeconds: 900, incrementSeconds: 10 },
  { label: '30+0', initialSeconds: 1800, incrementSeconds: 0 },
  { label: '60+0', initialSeconds: 3600, incrementSeconds: 0 },
];

export const FriendsPage: React.FC = () => {
  const { user, loading: authLoading, sessionError, refreshUser } = useAuth();
  const {
    incomingChallenges,
    outgoingChallenges,
    respondChallenge,
    refreshChallenges,
    challengeStatus, socket, connected,
  } = useRealtime();
  const [tab, setTab] = useState<'friends' | 'requests' | 'challenges' | 'alerts' | 'blocked'>('friends');
  const [challengeNow, setChallengeNow] = useState(Date.now());
  useEffect(() => {
    if (!incomingChallenges.length && !outgoingChallenges.length) return;
    setChallengeNow(Date.now());
    const timer = setInterval(() => setChallengeNow(Date.now()), 1000);
    return () => clearInterval(timer);
  }, [incomingChallenges.length, outgoingChallenges.length]);
  const secondsLeft = (expiresAt: string) => Math.max(0, Math.ceil((Date.parse(expiresAt) - challengeNow) / 1000));
  const [friendsStore, setFriends] = useState<any[]>([]);
  const [blockedStore, setBlocked] = useState<any[]>([]);
  const [blockedPending, setBlockedLoading] = useState(true);
  const [blockedOwner, setBlockedOwner] = useState('');
  const [blockedLoadError, setBlockedError] = useState<string | null>(null);
  const [incomingStore, setIncoming] = useState<any[]>([]);
  const [outgoingStore, setOutgoing] = useState<any[]>([]);
  const [alertsStore, setAlerts] = useState<any[]>([]);
  const [pending, setLoading] = useState({ friends: true, requests: true, alerts: true });
  const [loadOwner, setLoadOwner] = useState('');
  const [loadErrors, setLoadErrors] = useState<Partial<Record<'friends'|'requests'|'alerts',string>>>({});
  const currentOwner = user?.id ?? '';
  const ownerRef = useRef(currentOwner); ownerRef.current = currentOwner;
  const generationRef = useRef(0), blockedGeneration = useRef(0);
  const loaded = Boolean(currentOwner && currentOwner === loadOwner);
  const friendsLoading = !loaded || pending.friends;
  const requestsLoading = !loaded || pending.requests;
  const alertsLoading = !loaded || pending.alerts;
  const errors = loaded ? loadErrors : {};
  const loadError = Object.values(errors).join(' • ');
  const friends = loaded && !friendsLoading && !errors.friends ? friendsStore : [];
  const incoming = loaded && !requestsLoading && !errors.requests ? incomingStore : [];
  const outgoing = loaded && !requestsLoading && !errors.requests ? outgoingStore : [];
  const alerts = loaded && !alertsLoading && !errors.alerts ? alertsStore : [];
  const blockedLoading = blockedPending || blockedOwner !== currentOwner;
  const blockedError = blockedOwner === currentOwner ? blockedLoadError : null;
  const blocked = !blockedLoading && !blockedError ? blockedStore : [];
  const challengesLoading = challengeStatus === 'loading' || challengeStatus === 'idle';
  const challengesError = challengeStatus === 'error';

  const [sending, setSending] = useState<string[]>([]);
  const [challengeMode, setChallengeMode] = useState<'ranked' | 'casual'>('ranked');
  const [selectedTc, setSelectedTc] = useState(CHALLENGE_PRESETS[2]);
  const [query, setQuery] = useState('');
  const [results, setResults] = useState<any[]>([]);
  const searchGeneration = useRef(0);
  const [searching, setSearching] = useState(false);
  const [searchTerm, setSearchTerm] = useState<string | null>(null);
  const [searchError, setSearchError] = useState<string | null>(null);
  const [searchOwner, setSearchOwner] = useState('');
  const visibleResults = searchOwner === currentOwner && searchTerm === query.trim() ? results : [];
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);

  const loadAll = async () => {
    if (!currentOwner || ownerRef.current !== currentOwner) return;
    const generation = ++generationRef.current;
    const current = () => ownerRef.current === currentOwner && generationRef.current === generation;
    setLoadOwner(currentOwner); setLoading({friends:true,requests:true,alerts:true}); setLoadErrors({});
    setFriends([]); setIncoming([]); setOutgoing([]); setAlerts([]);
    const section = async (key: 'friends'|'requests'|'alerts', path: string, apply: (data:any) => void) => {
      try { const data = await apiRequest(path); if (current()) apply(data); }
      catch { if (current()) setLoadErrors(prev => ({...prev,[key]: `Could not load ${key}.`})); }
      finally { if (current()) setLoading(prev => ({...prev,[key]:false})); }
    };
    await Promise.all([
      section('friends','/api/v1/friends',d=>setFriends(d.friends ?? [])),
      section('requests','/api/v1/friends/requests',d=>{setIncoming(d.incoming ?? []);setOutgoing(d.outgoing ?? []);}),
      section('alerts','/api/v1/notifications',d=>setAlerts(d.notifications ?? []))
    ]);
  };

  useEffect(() => {
    setQuery(''); setSearchTerm(null); setSearchError(null); setSearching(false); setResults([]);
    setErr(null); setMsg(null); setSending([]);
    void loadAll();
    if (currentOwner) void refreshChallenges();
    return () => { generationRef.current++; searchGeneration.current++; };
  }, [currentOwner]);

  useEffect(() => {
    if (!currentOwner) return;
    const refresh = () => void loadAll();
    socket?.on('friend:request', refresh);
    socket?.on('friend:accepted', refresh);
    socket?.on('friend:changed', refresh);
    window.addEventListener('focus', refresh);
    return () => { socket?.off('friend:request', refresh); socket?.off('friend:accepted', refresh); socket?.off('friend:changed', refresh); window.removeEventListener('focus', refresh); };
  }, [currentOwner, socket]);
  const previousSocialTab = useRef(tab);
  const previousConnected = useRef(connected);
  useEffect(() => {
    const changed = previousSocialTab.current !== tab;
    const reconnected = connected && !previousConnected.current;
    previousSocialTab.current = tab; previousConnected.current = connected;
    if (currentOwner && (reconnected || (changed && ['friends','requests','alerts'].includes(tab)))) void loadAll();
  }, [tab, connected]);
  const loadBlocked = async () => {
    if (!currentOwner || ownerRef.current !== currentOwner) return;
    const generation = ++blockedGeneration.current;
    const current = () => ownerRef.current === currentOwner && blockedGeneration.current === generation;
    setBlockedOwner(currentOwner); setBlockedLoading(true); setBlockedError(null); setBlocked([]);
    try {
      const data = await apiRequest('/api/v1/users/me/blocked');
      if (current()) setBlocked(data.users ?? []);
    } catch (e: any) {
      if (current()) setBlockedError(e?.message || 'Could not load blocked players.');
    } finally {
      if (current()) setBlockedLoading(false);
    }
  };
  useEffect(() => {
    if (currentOwner && tab === 'blocked') void loadBlocked();
    return () => { blockedGeneration.current++; };
  }, [currentOwner, tab]);

  const searchUsers = async () => {
    const term = query.trim();
    if (!term || !currentOwner) return;
    const generation = ++searchGeneration.current;
    const current = () => ownerRef.current === currentOwner && generation === searchGeneration.current;
    setSearchOwner(currentOwner); setSearching(true); setSearchError(null); setSearchTerm(null); setResults([]);
    try {
      const d = await apiRequest(`/api/v1/users/search?q=${encodeURIComponent(term)}`);
      if (current()) { setResults(d.users ?? []); setSearchTerm(term); }
    } catch (e: any) { if (current()) setSearchError(e?.message || 'Could not search players.'); }
    finally { if (current()) setSearching(false); }
  };

  if (authLoading && !user) return <div className="card" role="status">Loading your profile…</div>;
  if (sessionError && !user) return <div className="notice notice-error" role="alert">{sessionError} <button className="btn btn-sm" onClick={() => void refreshUser()}>Retry sign-in</button></div>;
  if (!user) {
    return (
      <div className="card" style={{ maxWidth: 460, margin: '24px auto', textAlign: 'center' }}>
        <h2 style={{ marginTop: 0 }}>Social Hub</h2>
        <p className="secondary small">Sign in to manage friends, direct challenges, and alerts.</p>
        <Link to="/login" className="btn btn-primary">Sign In</Link>
      </div>
    );
  }

  return (
    <div className="social-page">
      <div className="page-header">
        <div>
          <h1>Social</h1>
          <div className="page-sub">Friends, requests, direct challenges &amp; alerts.</div>
        </div>
        <Link to="/rooms" className="btn btn-sm">Private Room</Link>
      </div>

      <div className="tabs social-tabs-row" style={{ marginBottom: 14 }}>
        <button className={`tab ${tab === 'friends' ? 'active' : ''}`} onClick={() => setTab('friends')}>
          Friends{friends.length > 0 ? <span className="tab-count">{friends.length}</span> : null}
        </button>
        <button className={`tab ${tab === 'requests' ? 'active' : ''}`} onClick={() => setTab('requests')}>
          Requests{incoming.length > 0 ? <span className="tab-count">{incoming.length}</span> : null}
        </button>
        <button className={`tab ${tab === 'challenges' ? 'active' : ''}`} onClick={() => setTab('challenges')}>
          Challenges{incomingChallenges.length > 0 ? <span className="tab-count">{incomingChallenges.length}</span> : null}
        </button>
        <button className={`tab ${tab === 'alerts' ? 'active' : ''}`} onClick={() => setTab('alerts')}>
          Alerts{alerts.length > 0 ? <span className="tab-count">{alerts.length}</span> : null}
        </button>
        <button className={`tab ${tab === 'blocked' ? 'active' : ''}`} onClick={() => setTab('blocked')}>Blocked</button>
      </div>

      {msg && <div className="notice notice-ok" role="status" style={{ marginBottom: 10 }}>{msg}</div>}
      {loadError && (
        <div className="notice notice-error" role="alert" style={{ marginBottom: 10, display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 10, flexWrap: 'wrap' }}>
          <span>{loadError}</span>
          <button type="button" className="btn btn-sm" aria-label="Retry social data" onClick={() => void loadAll()}>Retry</button>
        </div>
      )}
      {err && <div className="notice notice-error" role="alert" style={{ marginBottom: 10 }}>{err}</div>}

      {tab === 'friends' && (
        <div className="grid grid-2">
          <div className="card">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8, marginBottom: 10, flexWrap: 'wrap' }}>
              <h3 style={{ margin: 0 }}>Your Friends</h3>
              <select
                className="select"
                style={{ width: 'auto', minHeight: 34, padding: '0 8px' }}
                aria-label="Challenge time control"
                value={selectedTc.label}
                onChange={(e) => {
                  const hit = CHALLENGE_PRESETS.find((p) => p.label === e.target.value);
                  if (hit) setSelectedTc(hit);
                }}
              >
                {CHALLENGE_PRESETS.map((p) => (
                  <option key={p.label} value={p.label}>{p.label} {CATEGORY_LABEL[classifyTimeControl(p.initialSeconds, p.incrementSeconds)]}</option>
                ))}
              </select>
              <select className="select" aria-label="Challenge mode" style={{ width: 'auto' }} value={challengeMode} onChange={e => setChallengeMode(e.target.value === 'ranked' ? 'ranked' : 'casual')}>
                <option value="ranked">Rated</option><option value="casual">Casual</option>
              </select>
            </div>
            <p className="tiny muted">{challengeMode === 'ranked' ? 'Rated games may change your time-control Elo.' : 'Casual games do not change competitive rating.'}</p>
            {friendsLoading && friends.length === 0 ? (
              <div role="status" aria-live="polite" style={{ display: 'flex', flexDirection: 'column', gap: 8, padding: '8px 0' }}>
                <div className="skeleton" style={{ width: '80%' }} />
                <div className="skeleton" style={{ width: '65%' }} />
                <span className="tiny muted">Loading friends…</span>
              </div>
            ) : errors.friends && friends.length === 0 ? (
              <p className="muted small">Friends could not be loaded. Use Retry above.</p>
            ) : friends.length === 0 ? (
              <p className="muted small">No friends added yet.</p>
            ) : friends.map((f) => {
              const fid = f.userId ?? f.id;
              const pendingChallenge = outgoingChallenges.find(c => c.opponentId === fid && Date.parse(c.expiresAt) > Date.now());
              const isSending = sending.includes(fid);
              return (
                <div key={fid} className="social-list-row" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '8px 0', borderBottom: '1px solid var(--border-subtle)', gap: 8 }}>
                  <Link to={`/profile/${fid}`} className="social-friend-identity">
                    <PlayerAvatar userId={fid} displayName={f.username} size={28} />
                    <span className="social-friend-name">
                      <strong>{f.username}</strong>{' '}
                      <span className="tiny muted">{f.online ? '● Online' : 'Offline'}</span>
                    </span>
                  </Link>
                  <button
                    className="btn btn-primary btn-sm"
                    disabled={Boolean(pendingChallenge) || isSending}
                    aria-label={pendingChallenge ? `Challenge pending for ${f.username}` : `Challenge ${f.username} to a ${challengeMode === 'ranked' ? 'rated' : 'casual'} ${selectedTc.label} game`}
                    onClick={async () => {
                      if (pendingChallenge || isSending) return;
                      setSending(prev => [...prev, fid]);
                      setErr(null);
                      try {
                        const result = await apiRequest(`/api/v1/friends/${fid}/challenge`, {
                          method: 'POST',
                          body: {
                            timeControlLabel: selectedTc.label,
                            initialSeconds: selectedTc.initialSeconds,
                            incrementSeconds: selectedTc.incrementSeconds,
                            mode: challengeMode,
                          },
                        });
                        setMsg(`Challenge pending for ${f.username} (${result.timeControlLabel ?? selectedTc.label} · ${matchModeLabel(result.mode)}).`);
                        await refreshChallenges();
                      } catch (e: any) {
                        setErr(e.message);
                      } finally {
                        setSending(prev => prev.filter(id => id !== fid));
                      }
                    }}
                  >
                    <Swords size={13} /> {pendingChallenge ? 'Pending' : isSending ? 'Sending…' : `Challenge ${selectedTc.label} ${challengeMode === 'ranked' ? 'Rated' : 'Casual'}`}
                  </button>
                </div>
              );
            })}
          </div>
          <div className="card">
            <h3 style={{ marginTop: 0 }}>Find Players</h3>
            <form className="social-search-row" onSubmit={e => { e.preventDefault(); void searchUsers(); }}>
              <input className="input" aria-label="Search username" placeholder="Search username…" value={query} onChange={e => {
                ++searchGeneration.current; setQuery(e.target.value); setResults([]); setSearching(false); setSearchTerm(null); setSearchError(null);
              }} />
              <button type="submit" className="btn btn-sm" disabled={searching || !query.trim()}>{searching ? 'Searching…' : 'Search'}</button>
            </form>
            {searchOwner === currentOwner && (searching ? (
              <div className="tiny muted" role="status">Searching players…</div>
            ) : searchError ? (
              <div className="notice notice-error" role="alert">{searchError} <button type="button" className="btn btn-sm" onClick={() => void searchUsers()}>Retry search</button></div>
            ) : searchTerm === query.trim() && visibleResults.length === 0 ? (
              <div className="tiny muted">No players matched &ldquo;{searchTerm}&rdquo;.</div>
            ) : null)}
            {visibleResults.map((u) => (
              <div key={u.id} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '7px 0', borderBottom: '1px solid var(--border-subtle)' }}>
                <span><strong>{u.username}</strong> <span className="muted tiny">{u.playerCode}</span></span>
                <button
                  className="btn btn-sm"
                  onClick={async () => {
                    setErr(null);
                    try {
                      await apiRequest('/api/v1/friends/requests', { method: 'POST', body: { receiverId: u.id } });
                      setMsg(`Request sent to ${u.username}.`);
                      void loadAll();
                    } catch (e: any) {
                      setErr(e.message);
                    }
                  }}
                >
                  Add
                </button>
              </div>
            ))}
          </div>
        </div>
      )}

      {tab === 'requests' && (
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Incoming{(requestsLoading || errors.requests) ? '' : ` (${incoming.length})`}</h3>
          {requestsLoading && incoming.length === 0 ? (
            <p className="muted small" role="status">Loading friend requests…</p>
          ) : errors.requests ? <p className="small muted">Friend requests unavailable. Use Retry above.</p> : incoming.length === 0 ? (
            <p className="muted small">No pending incoming requests.</p>
          ) : incoming.map((r) => (
            <div key={r.id} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '8px 0', borderBottom: '1px solid var(--border-subtle)' }}>
              <strong>{r.username}</strong>
              <div style={{ display: 'flex', gap: 6 }}>
                <button className="btn btn-primary btn-sm" onClick={async () => {
                  try {
                    await apiRequest(`/api/v1/friends/requests/${r.id}/respond`, { method: 'POST', body: { accept: true } });
                    setMsg(`You are now friends with ${r.username}.`);
                    void loadAll();
                  } catch (e: any) { setErr(e.message); }
                }}>Accept</button>
                <button className="btn btn-sm" onClick={async () => {
                  try {
                    await apiRequest(`/api/v1/friends/requests/${r.id}/respond`, { method: 'POST', body: { accept: false } });
                    void loadAll();
                  } catch (e: any) { setErr(e.message); }
                }}>Decline</button>
              </div>
            </div>
          ))}
          <h3 style={{ marginTop: 14 }}>Outgoing{(requestsLoading || errors.requests) ? '' : ` (${outgoing.length})`}</h3>
          {requestsLoading && outgoing.length === 0 ? (
            <p className="muted tiny" role="status">Loading outgoing requests…</p>
          ) : errors.requests ? <p className="small muted">Outgoing requests unavailable.</p> : outgoing.length === 0 ? <p className="muted tiny">None.</p> : outgoing.map((r) => <div key={r.id} className="small muted">{r.username} (pending)</div>)}
        </div>
      )}

      {tab === 'challenges' && (
        <div className="grid grid-2">
          <div className="card">
            <h3 style={{ marginTop: 0 }}>Incoming{(challengesLoading || challengesError) ? '' : ` (${incomingChallenges.length})`}</h3>
            {challengesLoading ? (
              <p className="muted small" role="status">Loading incoming challenges…</p>
            ) : challengesError ? <div className="notice notice-error" role="alert">Could not load challenges. <button className="btn btn-sm" onClick={() => void refreshChallenges()}>Retry challenges</button></div> : incomingChallenges.length === 0 ? (
              <p className="muted small">No pending incoming challenges.</p>
            ) : incomingChallenges.map((c) => (
              <div key={c.id} className="social-list-row" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '8px 0', borderBottom: '1px solid var(--border-subtle)', gap: 8 }}>
                <div style={{ display: 'flex', alignItems: 'center', gap: 8, minWidth: 0 }}>
                  <PlayerAvatar userId={c.challengerId} avatarVersion={c.challengerAvatarVersion} displayName={c.challengerDisplayName} size={30} />
                  <div style={{ minWidth: 0 }}>
                    <div style={{ display: 'flex', alignItems: 'center', gap: 5, fontWeight: 700 }}>
                      <CountryFlag code={c.challengerCountryCode} width={16} height={12} />
                      <span>{c.challengerDisplayName}</span>
                    </div>
                    <div className="tiny muted">{c.timeControlLabel} · Rating {c.challengerRating} · {matchModeLabel(c.mode)}</div>
                    <span className="badge badge-gold" aria-label="Challenge time remaining">{secondsLeft(c.expiresAt)}s left</span>
                  </div>
                </div>
                <div style={{ display: 'flex', gap: 6 }}>
                  <button className="btn btn-primary btn-sm" onClick={() => void respondChallenge(c.id, true, matchModeIsRanked(c.mode) ? 'ranked' : 'casual')}>{matchModeIsRanked(c.mode) ? 'Accept Ranked' : 'Accept'}</button>
                  <button className="btn btn-sm" onClick={() => void respondChallenge(c.id, false)}>Decline</button>
                </div>
              </div>
            ))}
          </div>

          <div className="card">
            <h3 style={{ marginTop: 0 }}>Outgoing{(challengesLoading || challengesError) ? '' : ` (${outgoingChallenges.length})`}</h3>
            {challengesLoading ? (
              <p className="muted small" role="status">Loading outgoing challenges…</p>
            ) : challengesError ? <p className="small muted">Outgoing challenges unavailable.</p> : outgoingChallenges.length === 0 ? (
              <p className="muted small">No outgoing challenges.</p>
            ) : outgoingChallenges.map((c) => (
              <div key={c.id} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '8px 0', borderBottom: '1px solid var(--border-subtle)' }}>
                <div><strong>{c.username ?? 'Friend'}</strong><div className="small muted">{c.timeControlLabel} · {matchModeLabel(c.mode)} · Waiting for acceptance</div><span className="badge badge-gold" aria-label="Challenge time remaining">{secondsLeft(c.expiresAt)}s left</span></div>
                <button className="btn btn-sm" onClick={async () => {
                  try {
                    await apiRequest(`/api/v1/friends/challenges/${c.id}/respond`, { method: 'POST', body: { accept: false } });
                    void refreshChallenges();
                  } catch (e: any) { setErr(e.message); }
                }}>Cancel</button>
              </div>
            ))}
          </div>
        </div>
      )}

      {tab === 'blocked' && (
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Blocked players</h3>
          <p className="small secondary">Blocked players cannot send requests or join online matches with you. Unblocking does not restore friendship.</p>
          {blockedLoading ? (
            <p className="small muted" role="status">Loading blocked players…</p>
          ) : blockedError ? (
            <div className="notice notice-error" role="alert" style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 10 }}>
              <span>{blockedError}</span>
              <button type="button" className="btn btn-sm" aria-label="Retry blocked players" onClick={() => void loadBlocked()}>Retry</button>
            </div>
          ) : blocked.length === 0 ? <p className="small muted">No blocked players.</p> : blocked.map(b => (
            <div key={b.id} style={{display:'flex',alignItems:'center',justifyContent:'space-between',gap:8,padding:'8px 0'}}>
              <span><strong>{b.displayName}</strong> <span className="tiny muted">@{b.username}</span></span>
              <button className="btn btn-sm" onClick={async () => {
                try { await apiRequest(`/api/v1/users/${b.id}/block`, { method: 'DELETE' }); await loadBlocked(); }
                catch (e: any) { setBlockedError(e.message); }
              }}>Unblock</button>
            </div>
          ))}
        </div>
      )}
      {tab === 'alerts' && (
        <div className="card">
          {alertsLoading && alerts.length === 0 ? (
            <p className="muted small" role="status">Loading alerts…</p>
          ) : errors.alerts ? <p className="small muted">Alerts unavailable. Use Retry above.</p> : alerts.length === 0 ? <p className="muted small">No alerts.</p> : alerts.map((a, i) => (
            <div key={a.id ?? i} style={{ padding: '8px 0', borderBottom: '1px solid var(--border-subtle)' }} className="small">
              <strong>{a.title ?? a.type}</strong> — {a.message}
            </div>
          ))}
        </div>
      )}
    </div>
  );
};

export const PrivateRoomsPage: React.FC = () => {
  const { user } = useAuth();
  const nav = useNavigate();
  const [room, setRoom] = useState<any | null>(null);
  const inspectingGeneration = useRef(0);
  const replacingRoom = useRef(false);
  const copyTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  useEffect(() => () => { if (copyTimer.current) clearTimeout(copyTimer.current); }, []);
  const [joinCode, setJoinCode] = useState('');
  const [roomMode, setRoomMode] = useState<'ranked' | 'casual'>('casual');
  const [joinPreview, setJoinPreview] = useState<any | null>(null);
  const [tc, setTc] = useState({ label: '5+0', initialSeconds: 300, incrementSeconds: 0 });
  const [busy, setBusy] = useState(false);
  const [copied, setCopied] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);

  useEffect(() => {
    if (!room?.roomCode || !user?.id) return;
    let cancelled = false;
    let inFlight = false;
    const code = room.roomCode;
    const poll = async () => {
      if (cancelled || inFlight) return;
      inFlight = true;
      try {
        const result = await apiRequest(`/api/v1/rooms/${encodeURIComponent(code)}`);
        if (!cancelled && result.match?.id) nav(`/play?matchId=${encodeURIComponent(result.match.id)}`, { replace: true });
      } catch (e: any) {
        if (!cancelled && !replacingRoom.current && e.status === 404) {
          setRoom(null);
          setMsg(null);
          setErr('Room expired. Generate a new room ID.');
        }
      } finally {
        inFlight = false;
      }
    };
    const timer = setInterval(() => void poll(), 3000);
    void poll();
    return () => { cancelled = true; clearInterval(timer); };
  }, [room?.roomCode, user?.id, nav]);

  if (!user) {
    return (
      <div className="card" style={{ maxWidth: 460, margin: '24px auto', textAlign: 'center' }}>
        <h2 style={{ marginTop: 0 }}>Private Rooms</h2>
        <p className="secondary small">Sign in to create or join a private room with any friend.</p>
        <Link to="/login" className="btn btn-primary">Sign In</Link>
      </div>
    );
  }

  const createRoom = async () => {
    setBusy(true); setErr(null); setMsg(null);
    try {
      if (room?.roomCode) {
        replacingRoom.current = true;
        const path = `/api/v1/rooms/${encodeURIComponent(room.roomCode)}`;
        const result = await apiRequest<{ cancelled: boolean }>(path, { method: 'DELETE' });
        if (!result.cancelled) {
          // The old code may have started a match while the host clicked Replace.
          // Only a confirmed missing/expired room is safe to replace.
          let existing;
          let missing = false;
          try { existing = await apiRequest(path); }
          catch (e: any) { if (e.status !== 404) throw e; missing = true; }
          if (existing?.match?.id) {
            nav(`/play?matchId=${encodeURIComponent(existing.match.id)}`, { replace: true });
            return;
          }
          if (!missing) throw new Error('The existing room could not be cancelled. Try again.');
        }
        setRoom(null);
      }
      setCopied(false);
      const created = await apiRequest('/api/v1/rooms', {
        method: 'POST',
        body: { timeControlLabel: tc.label, initialSeconds: tc.initialSeconds, incrementSeconds: tc.incrementSeconds, mode: roomMode },
      });
      setRoom(created);
      setMsg('Room created! Share the code below.');
    } catch (e: any) { setErr(e.message); } finally { replacingRoom.current = false; setBusy(false); }
  };

  const copyCode = async () => {
    if (!room?.roomCode) return;
    setCopied(false);
    setErr(null);
    if (copyTimer.current) clearTimeout(copyTimer.current);
    try {
      if (!navigator.clipboard?.writeText) throw new Error('Clipboard unavailable');
      await navigator.clipboard.writeText(room.roomCode);
      setCopied(true);
      copyTimer.current = setTimeout(() => setCopied(false), 1500);
    } catch {
      setErr('Could not access the clipboard. Select and copy the room code manually.');
    }
  };

  const previewRoom = async () => {
    if (!joinCode.trim()) return;
    const code = joinCode.trim().toUpperCase();
    const generation = ++inspectingGeneration.current;
    setBusy(true); setErr(null); setJoinPreview(null);
    try {
      const result = await apiRequest(`/api/v1/rooms/${encodeURIComponent(code)}`);
      if (generation !== inspectingGeneration.current) return;
      const candidate = result.room;
      const resumable = candidate?.status === 'started' && candidate.guestUserId === user?.id &&
        result.match?.id === candidate.matchId && ['waiting_for_players', 'active'].includes(result.match?.status);
      if (!candidate || candidate.roomCode !== code || (candidate.status !== 'open' && !resumable)) throw new Error('This room is not available.');
      setJoinPreview({ ...candidate, resumable });
    } catch (e: any) { if (generation === inspectingGeneration.current) setErr(e.message); } finally { setBusy(false); }
  };
  const joinRoom = async () => {
    if (!joinPreview || joinPreview.roomCode !== joinCode.trim().toUpperCase()) return;
    setBusy(true); setErr(null);
    try {
      const res = await apiRequest(`/api/v1/rooms/${encodeURIComponent(joinPreview.roomCode)}/join`, { method: 'POST', body: {
        mode: matchModeIsRanked(joinPreview.mode) ? 'ranked' : 'casual',
      } });
      const matchId = res.match?.id ?? res.matchId;
      if (matchId) nav(`/play?matchId=${encodeURIComponent(matchId)}`); else setMsg('Joined room.');
    } catch (e: any) { setErr(e.message); } finally { setBusy(false); }
  };

  return (
    <div style={{ maxWidth: 720 }}>
      <div className="page-header"><h1>Private Room</h1></div>
      {msg && <div className="notice notice-ok" role="status" style={{ marginBottom: 10 }}>{msg}</div>}
      {err && <div className="notice notice-error" role="alert" style={{ marginBottom: 10 }}>{err}</div>}
      <div className="grid grid-2">
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Host a Match</h3>
          <label className="label">Time Control</label>
          <select className="select" style={{ marginBottom: 10 }} value={tc.label} onChange={(e) => {
            const map: Record<string, { label: string; initialSeconds: number; incrementSeconds: number }> = {
              '1+0': { label: '1+0', initialSeconds: 60, incrementSeconds: 0 },
              '3+2': { label: '3+2', initialSeconds: 180, incrementSeconds: 2 },
              '5+0': { label: '5+0', initialSeconds: 300, incrementSeconds: 0 },
              '10+0': { label: '10+0', initialSeconds: 600, incrementSeconds: 0 },
              '15+10': { label: '15+10', initialSeconds: 900, incrementSeconds: 10 },
              '30+0': { label: '30+0', initialSeconds: 1800, incrementSeconds: 0 },
              '60+0': { label: '60+0', initialSeconds: 3600, incrementSeconds: 0 },
            };
            setTc(map[e.target.value]);
          }}>
            <option value="1+0">1+0 Bullet</option>
            <option value="3+2">3+2 Blitz</option>
            <option value="5+0">5+0 Blitz</option>
            <option value="10+0">10+0 Rapid</option>
            <option value="15+10">15+10 Rapid</option>
            <option value="30+0">30+0 Rapid</option><option value="60+0">60+0 Classical</option>
          </select>
          <label className="label">Match type</label>
          <select className="select" style={{ marginBottom: 10 }} aria-label="Room match type" value={roomMode} onChange={e => setRoomMode(e.target.value === 'ranked' ? 'ranked' : 'casual')}>
            <option value="casual">Casual (unrated)</option><option value="ranked">Ranked (category Elo)</option>
          </select>
          <button className="btn btn-primary btn-block" disabled={busy} onClick={createRoom}>
            {room ? 'Generate New Room ID' : 'Create Private Room'}
          </button>
          {room?.roomCode && (
            <div className="card-elevated" style={{ marginTop: 12, textAlign: 'center' }}>
              <div className="tiny muted">Active Room ({room.timeControlLabel} · {matchModeLabel(room.mode)}) · expires after 30 min unused</div>
              {(tc.label !== room.timeControlLabel || matchModeIsRanked(room.mode) !== (roomMode === 'ranked')) && <p className="tiny muted">Generate a new ID to use {tc.label} · {matchModeLabel(roomMode)}.</p>}
              <div style={{ fontSize: '1.6rem', fontWeight: 900, letterSpacing: '0.14em', margin: '6px 0', color: 'var(--accent)' }}>{room.roomCode}</div>
              <button className="btn btn-sm" disabled={busy} onClick={() => void copyCode()}>
                {copied ? <Check size={14} /> : <Copy size={14} />} {copied ? 'Copied!' : 'Copy Code'}
              </button>
            </div>
          )}
        </div>
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Join a Room</h3>
          <label className="label">Room Code</label>
          <input className="input" placeholder="e.g. A1B2C3" value={joinCode} onChange={(e) => { ++inspectingGeneration.current; setJoinCode(e.target.value.toUpperCase()); setJoinPreview(null); }} style={{ marginBottom: 10 }} />
          <button className="btn btn-block" disabled={busy || !joinCode.trim()} onClick={previewRoom}>Inspect Room</button>
          {joinPreview && <div className="card-elevated" style={{ marginTop: 10 }}>
            <strong>{joinPreview.timeControlLabel} · {matchModeLabel(joinPreview.mode)}</strong>
            <p className="tiny muted">{matchModeIsRanked(joinPreview.mode) ? 'This is a ranked match. Your category rating may change.' : 'Casual match; competitive rating will not change.'}</p>
            <button className="btn btn-primary btn-block" disabled={busy} onClick={joinRoom}>{joinPreview.resumable ? 'Resume Match' : `Join ${matchModeLabel(joinPreview.mode)} Match`}</button>
          </div>}
        </div>
      </div>
    </div>
  );
};
