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
  const { user } = useAuth();
  const {
    incomingChallenges,
    outgoingChallenges,
    respondChallenge,
    refreshChallenges,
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
  const [friends, setFriends] = useState<any[]>([]);
  const [blocked, setBlocked] = useState<any[]>([]);
  const [blockedError, setBlockedError] = useState<string | null>(null);
  const [incoming, setIncoming] = useState<any[]>([]);
  const [outgoing, setOutgoing] = useState<any[]>([]);
  const [alerts, setAlerts] = useState<any[]>([]);
  const [sending, setSending] = useState<string[]>([]);
  const [challengeMode, setChallengeMode] = useState<'ranked' | 'casual'>('ranked');
  const [selectedTc, setSelectedTc] = useState(CHALLENGE_PRESETS[2]);
  const [query, setQuery] = useState('');
  const [results, setResults] = useState<any[]>([]);
  const searchGeneration = useRef(0);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);

  const loadAll = async () => {
    if (!user) return;
    try {
      const [f, r, n] = await Promise.all([
        apiRequest('/api/v1/friends'),
        apiRequest('/api/v1/friends/requests'),
        apiRequest('/api/v1/notifications'),
      ]);
      setFriends(f.friends ?? []);
      setIncoming(r.incoming ?? []);
      setOutgoing(r.outgoing ?? []);
      setAlerts(n.notifications ?? []);
      await refreshChallenges();
    } catch (e: any) { setErr(e.message); }
  };

  useEffect(() => { void loadAll(); }, [user]);
  const loadBlocked = async () => {
    try {
      setBlockedError(null);
      const data = await apiRequest('/api/v1/users/me/blocked');
      setBlocked(data.users ?? []);
    } catch (e: any) { setBlockedError(e.message); }
  };
  useEffect(() => { setBlocked([]); if (user && tab === 'blocked') void loadBlocked(); }, [user, tab]);

  const searchUsers = async () => {
    const term = query.trim();
    if (!term) return;
    const generation = ++searchGeneration.current;
    setErr(null);
    setResults([]);
    try {
      const d = await apiRequest(`/api/v1/users/search?q=${encodeURIComponent(term)}`);
      if (generation === searchGeneration.current) setResults(d.users ?? []);
    } catch (e: any) { if (generation === searchGeneration.current) setErr(e.message); }
  };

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
    <div>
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

      {msg && <div className="notice notice-ok" style={{ marginBottom: 10 }}>{msg}</div>}
      {err && <div className="notice notice-error" style={{ marginBottom: 10 }}>{err}</div>}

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
            {friends.length === 0 ? (
              <p className="muted small">No friends added yet.</p>
            ) : friends.map((f) => {
              const fid = f.userId ?? f.id;
              const pendingChallenge = outgoingChallenges.find(c => c.opponentId === fid && Date.parse(c.expiresAt) > Date.now());
              const isSending = sending.includes(fid);
              return (
                <div key={fid} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '8px 0', borderBottom: '1px solid var(--border-subtle)', gap: 8 }}>
                  <Link to={`/profile/${fid}`} style={{ display: 'flex', alignItems: 'center', gap: 8, minWidth: 0 }}>
                    <PlayerAvatar userId={fid} displayName={f.username} size={28} />
                    <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                      <strong>{f.username}</strong>{' '}
                      <span className="tiny muted">{f.online ? '● Online' : 'Offline'}</span>
                    </span>
                  </Link>
                  <button
                    className="btn btn-primary btn-sm"
                    disabled={Boolean(pendingChallenge) || isSending}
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
                    <Swords size={13} /> {pendingChallenge ? 'Pending' : isSending ? 'Sending…' : selectedTc.label}
                  </button>
                </div>
              );
            })}
          </div>
          <div className="card">
            <h3 style={{ marginTop: 0 }}>Find Players</h3>
            <div style={{ display: 'flex', gap: 6, marginBottom: 10 }}>
              <input className="input" placeholder="Search username…" value={query} onChange={(e) => { ++searchGeneration.current; setQuery(e.target.value); setResults([]); }} />
              <button className="btn btn-sm" onClick={searchUsers}>Search</button>
            </div>
            {results.map((u) => (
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
          <h3 style={{ marginTop: 0 }}>Incoming ({incoming.length})</h3>
          {incoming.length === 0 ? (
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
          <h3 style={{ marginTop: 14 }}>Outgoing ({outgoing.length})</h3>
          {outgoing.length === 0 ? <p className="muted tiny">None.</p> : outgoing.map((r) => <div key={r.id} className="small muted">{r.username} (pending)</div>)}
        </div>
      )}

      {tab === 'challenges' && (
        <div className="grid grid-2">
          <div className="card">
            <h3 style={{ marginTop: 0 }}>Incoming ({incomingChallenges.length})</h3>
            {incomingChallenges.length === 0 ? (
              <p className="muted small">No pending incoming challenges.</p>
            ) : incomingChallenges.map((c) => (
              <div key={c.id} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '8px 0', borderBottom: '1px solid var(--border-subtle)', gap: 8 }}>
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
            <h3 style={{ marginTop: 0 }}>Outgoing ({outgoingChallenges.length})</h3>
            {outgoingChallenges.length === 0 ? (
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
          {blockedError ? <p className="notice notice-error">{blockedError}</p> : blocked.length === 0 ? <p className="small muted">No blocked players.</p> : blocked.map(b => (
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
          {alerts.length === 0 ? <p className="muted small">No alerts.</p> : alerts.map((a, i) => (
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
    if (!room?.roomCode || !user) return;
    let cancelled = false;
    const code = room.roomCode;
    const poll = async () => {
      try {
        const result = await apiRequest(`/api/v1/rooms/${encodeURIComponent(code)}`);
        if (!cancelled && result.match?.id) nav(`/play?matchId=${encodeURIComponent(result.match.id)}`, { replace: true });
      } catch (e: any) {
        if (!cancelled && !replacingRoom.current && e.status === 404) {
          setRoom(null);
          setMsg(null);
          setErr('Room expired. Generate a new room ID.');
        }
      }
    };
    const timer = setInterval(() => void poll(), 3000);
    void poll();
    return () => { cancelled = true; clearInterval(timer); };
  }, [room?.roomCode, user, nav]);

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
      if (!result.room || result.room.roomCode !== code || result.room.status !== 'open') throw new Error('This room is not available.');
      setJoinPreview(result.room);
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
      {msg && <div className="notice notice-ok" style={{ marginBottom: 10 }}>{msg}</div>}
      {err && <div className="notice notice-error" style={{ marginBottom: 10 }}>{err}</div>}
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
            <button className="btn btn-primary btn-block" disabled={busy} onClick={joinRoom}>Join {matchModeLabel(joinPreview.mode)} Match</button>
          </div>}
        </div>
      </div>
    </div>
  );
};
