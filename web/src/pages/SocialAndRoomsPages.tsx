import React, { useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';

export const FriendsPage: React.FC = () => {
  const { user } = useAuth();
  const [tab, setTab] = useState<'friends' | 'requests' | 'challenges' | 'alerts'>('friends');
  const [friends, setFriends] = useState<any[]>([]);
  const [incoming, setIncoming] = useState<any[]>([]);
  const [outgoing, setOutgoing] = useState<any[]>([]);
  const [challenges, setChallenges] = useState<any[]>([]);
  const [alerts, setAlerts] = useState<any[]>([]);
  const [query, setQuery] = useState('');
  const [results, setResults] = useState<any[]>([]);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const nav = useNavigate();

  const loadAll = async () => {
    if (!user) return;
    try {
      const [f, r, c, n] = await Promise.all([
        apiRequest('/api/v1/friends'),
        apiRequest('/api/v1/friends/requests'),
        apiRequest('/api/v1/friends/challenges'),
        apiRequest('/api/v1/notifications'),
      ]);
      setFriends(f.friends ?? []);
      setIncoming(r.incoming ?? []);
      setOutgoing(r.outgoing ?? []);
      setChallenges(c.incoming ?? c.challenges ?? []);
      setAlerts(n.notifications ?? []);
    } catch (e: any) {
      setErr(e.message);
    }
  };

  useEffect(() => { void loadAll(); }, [user]);

  const searchUsers = async () => {
    if (!query.trim()) return;
    try {
      const d = await apiRequest(`/api/v1/users/search?q=${encodeURIComponent(query.trim())}`);
      setResults(d.users ?? []);
    } catch (e: any) {
      setErr(e.message);
    }
  };

  if (!user) return <div className="card">Please <Link to="/login">sign in</Link> to manage friends, challenges, and alerts.</div>;

  return (
    <div>
      <div className="page-header"><h1>Friends, Challenges & Alerts</h1></div>
      <div className="chip-row" style={{ marginBottom: 14 }}>
        <button className={`chip ${tab === 'friends' ? 'active' : ''}`} onClick={() => setTab('friends')}>Friends ({friends.length})</button>
        <button className={`chip ${tab === 'requests' ? 'active' : ''}`} onClick={() => setTab('requests')}>Requests ({incoming.length})</button>
        <button className={`chip ${tab === 'challenges' ? 'active' : ''}`} onClick={() => setTab('challenges')}>Challenges ({challenges.length})</button>
        <button className={`chip ${tab === 'alerts' ? 'active' : ''}`} onClick={() => setTab('alerts')}>Alerts ({alerts.length})</button>
      </div>
      {msg && <div className="notice notice-ok" style={{ marginBottom: 10 }}>{msg}</div>}
      {err && <div className="notice notice-error" style={{ marginBottom: 10 }}>{err}</div>}

      {tab === 'friends' && (
        <div className="grid grid-2">
          <div className="card">
            <h3 style={{ marginTop: 0 }}>Your Friends</h3>
            {friends.length === 0 ? <p className="muted small">No friends added yet.</p> : friends.map((f) => (
              <div key={f.userId ?? f.id} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '8px 0', borderBottom: '1px solid var(--border)' }}>
                <Link to={`/profile/${f.userId ?? f.id}`}><strong>{f.username}</strong></Link>
                <button
                  className="btn btn-primary btn-sm"
                  onClick={async () => {
                    try {
                      await apiRequest(`/api/v1/friends/${f.userId ?? f.id}/challenge`, {
                        method: 'POST',
                        body: { timeControlLabel: '5+0', initialSeconds: 300, incrementSeconds: 0 },
                      });
                      setMsg(`Challenge sent to ${f.username} (5+0).`);
                    } catch (e: any) { setErr(e.message); }
                  }}
                >
                  Challenge 5+0
                </button>
              </div>
            ))}
          </div>
          <div className="card">
            <h3 style={{ marginTop: 0 }}>Find Players</h3>
            <div style={{ display: 'flex', gap: 6, marginBottom: 10 }}>
              <input className="input" placeholder="Search username…" value={query} onChange={(e) => setQuery(e.target.value)} />
              <button className="btn btn-sm" onClick={searchUsers}>Search</button>
            </div>
            {results.map((u) => (
              <div key={u.id} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '7px 0', borderBottom: '1px solid var(--border)' }}>
                <span><strong>{u.username}</strong> <span className="muted small">{u.playerCode}</span></span>
                <button
                  className="btn btn-sm"
                  onClick={async () => {
                    try {
                      await apiRequest('/api/v1/friends/requests', { method: 'POST', body: { receiverId: u.id } });
                      setMsg(`Friend request sent to ${u.username}.`);
                      void loadAll();
                    } catch (e: any) { setErr(e.message); }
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
          {incoming.length === 0 ? <p className="muted small">None.</p> : incoming.map((r) => (
            <div key={r.id} style={{ display: 'flex', justifyContent: 'space-between', padding: '8px 0', borderBottom: '1px solid var(--border)' }}>
              <strong>{r.username}</strong>
              <div style={{ display: 'flex', gap: 6 }}>
                <button className="btn btn-primary btn-sm" onClick={async () => { await apiRequest(`/api/v1/friends/requests/${r.id}/respond`, { method: 'POST', body: { action: 'accept' } }); void loadAll(); }}>Accept</button>
                <button className="btn btn-sm" onClick={async () => { await apiRequest(`/api/v1/friends/requests/${r.id}/respond`, { method: 'POST', body: { action: 'reject' } }); void loadAll(); }}>Decline</button>
              </div>
            </div>
          ))}
          <h3 style={{ marginTop: 14 }}>Outgoing ({outgoing.length})</h3>
          {outgoing.map((r) => <div key={r.id} className="small muted">{r.username} (pending)</div>)}
        </div>
      )}

      {tab === 'challenges' && (
        <div className="card">
          {challenges.length === 0 ? <p className="muted small">No pending direct challenges.</p> : challenges.map((c) => (
            <div key={c.id} style={{ display: 'flex', justifyContent: 'space-between', padding: '8px 0', borderBottom: '1px solid var(--border)' }}>
              <span><strong>{c.challengerUsername ?? 'Player'}</strong> · {c.timeControlLabel}</span>
              <div style={{ display: 'flex', gap: 6 }}>
                <button
                  className="btn btn-primary btn-sm"
                  onClick={async () => {
                    const res = await apiRequest(`/api/v1/friends/challenges/${c.id}/respond`, { method: 'POST', body: { action: 'accept' } });
                    if (res.match?.id) nav(`/play?matchId=${res.match.id}`);
                    else void loadAll();
                  }}
                >
                  Accept
                </button>
                <button className="btn btn-sm" onClick={async () => { await apiRequest(`/api/v1/friends/challenges/${c.id}/respond`, { method: 'POST', body: { action: 'decline' } }); void loadAll(); }}>Decline</button>
              </div>
            </div>
          ))}
        </div>
      )}

      {tab === 'alerts' && (
        <div className="card">
          {alerts.length === 0 ? <p className="muted small">No alerts.</p> : alerts.map((a, i) => (
            <div key={a.id ?? i} style={{ padding: '8px 0', borderBottom: '1px solid var(--border)' }} className="small">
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
  const [joinCode, setJoinCode] = useState('');
  const [tc, setTc] = useState({ label: '5+0', initialSeconds: 300, incrementSeconds: 0 });
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);

  if (!user) return <div className="card">Please <Link to="/login">sign in</Link> to create or join private rooms.</div>;

  const createRoom = async () => {
    setBusy(true); setErr(null); setMsg(null);
    try {
      if (room?.roomCode) {
        await apiRequest(`/api/v1/rooms/${room.roomCode}`, { method: 'DELETE' }).catch(() => {});
      }
      const created = await apiRequest('/api/v1/rooms', {
        method: 'POST',
        body: { timeControlLabel: tc.label, initialSeconds: tc.initialSeconds, incrementSeconds: tc.incrementSeconds },
      });
      setRoom(created);
      setMsg('Room ready. Share the code below — regenerate anytime in place.');
    } catch (e: any) { setErr(e.message); } finally { setBusy(false); }
  };

  const joinRoom = async () => {
    if (!joinCode.trim()) return;
    setBusy(true); setErr(null);
    try {
      const res = await apiRequest(`/api/v1/rooms/${encodeURIComponent(joinCode.trim().toUpperCase())}/join`, { method: 'POST' });
      const matchId = res.match?.id ?? res.matchId;
      if (matchId) nav(`/play?matchId=${matchId}`);
      else setMsg('Joined room.');
    } catch (e: any) { setErr(e.message); } finally { setBusy(false); }
  };

  return (
    <div style={{ maxWidth: 680 }}>
      <div className="page-header"><h1>Private Rooms</h1></div>
      {msg && <div className="notice notice-ok" style={{ marginBottom: 10 }}>{msg}</div>}
      {err && <div className="notice notice-error" style={{ marginBottom: 10 }}>{err}</div>}
      <div className="grid grid-2">
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Create / Regenerate Room</h3>
          <select
            className="select"
            style={{ marginBottom: 10 }}
            value={tc.label}
            onChange={(e) => {
              const map: Record<string, { label: string; initialSeconds: number; incrementSeconds: number }> = {
                '1+0': { label: '1+0', initialSeconds: 60, incrementSeconds: 0 },
                '3+2': { label: '3+2', initialSeconds: 180, incrementSeconds: 2 },
                '5+0': { label: '5+0', initialSeconds: 300, incrementSeconds: 0 },
                '10+0': { label: '10+0', initialSeconds: 600, incrementSeconds: 0 },
                '15+10': { label: '15+10', initialSeconds: 900, incrementSeconds: 10 },
              };
              setTc(map[e.target.value]);
            }}
          >
            <option value="1+0">1+0 (Bullet)</option>
            <option value="3+2">3+2 (Blitz)</option>
            <option value="5+0">5+0 (Blitz)</option>
            <option value="10+0">10+0 (Rapid)</option>
            <option value="15+10">15+10 (Rapid)</option>
          </select>
          <button className="btn btn-primary" disabled={busy} onClick={createRoom}>
            {room ? 'Generate New Room ID' : 'Create Private Room'}
          </button>
          {room?.roomCode && (
            <div className="card-elevated" style={{ marginTop: 12 }}>
              <div className="small muted">Active Room ID ({room.timeControlLabel})</div>
              <div style={{ fontSize: '1.5rem', fontWeight: 900, letterSpacing: '0.12em', margin: '6px 0' }}>{room.roomCode}</div>
              <button className="btn btn-sm" onClick={() => { navigator.clipboard?.writeText(room.roomCode); setMsg('Copied room code!'); }}>Copy Code</button>
            </div>
          )}
        </div>
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Join Room</h3>
          <input className="input" placeholder="Enter Room Code" value={joinCode} onChange={(e) => setJoinCode(e.target.value)} style={{ marginBottom: 10 }} />
          <button className="btn btn-primary" disabled={busy || !joinCode.trim()} onClick={joinRoom}>Join Match</button>
        </div>
      </div>
    </div>
  );
};
