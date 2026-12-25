import React, { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Crown, Edit3, Lock, Sparkles, Swords, UserPlus } from 'lucide-react';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { CountryFlag } from '../components/CountryFlag';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { AvatarUploadModal } from '../components/AvatarUploadModal';

export const HumanProfilePage: React.FC = () => {
  const { userId = '' } = useParams();
  const { user, refreshUser } = useAuth();
  const [data, setData] = useState<any | null>(null);
  const [matches, setMatches] = useState<any[]>([]);
  const [tab, setTab] = useState<'overview' | 'games' | 'stats' | 'kingdoms'>('overview');
  const [editOpen, setEditOpen] = useState(false);
  const [avatarOpen, setAvatarOpen] = useState(false);
  const [dispName, setDispName] = useState('');
  const [bio, setBio] = useState('');
  const [countryCode, setCountryCode] = useState('UN');
  const [showCountry, setShowCountry] = useState(true);
  const [showRecent, setShowRecent] = useState(true);
  const [allowChallenges, setAllowChallenges] = useState(true);
  const [saving, setSaving] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);

  const isMe = Boolean(user && user.id === userId);

  const load = async () => {
    try {
      const p = await apiRequest<any>(`/api/v1/profiles/${userId}`);
      setData(p);
      setDispName(p.displayName ?? p.username ?? '');
      setBio(p.bio ?? p.profile?.bio ?? '');
      setCountryCode(p.countryCode ?? 'UN');
      if (p.canViewRecentGames) {
        apiRequest<{ matches?: any[] }>(`/api/v1/profiles/${userId}/matches?page=1&limit=20`)
          .then((mh) => setMatches(mh.matches ?? []))
          .catch(() => {});
      }
    } catch (e: any) { setErr(e.message); }
  };

  useEffect(() => { setErr(null); setNotice(null); void load(); }, [userId]);

  if (err) return <div className="notice notice-error">{err}</div>;
  if (!data) return <div className="card"><div className="skeleton" style={{ width: '55%' }} /></div>;

  const prog = data.onlineProgression ?? {};
  const totalGames = Number(prog.verifiedRankedGames ?? 0);
  const wins = Number(prog.verifiedRankedWins ?? 0);
  const losses = Number(prog.losses ?? 0);
  const draws = Number(prog.draws ?? 0);
  const winPct = totalGames > 0 ? Math.round((wins / totalGames) * 1000) / 10 : 0;
  const memberSince = data.createdAt ? new Date(data.createdAt).toLocaleDateString(undefined, { month: 'short', year: 'numeric' }) : '';

  const saveProfile = async () => {
    setSaving(true); setErr(null); setNotice(null);
    try {
      await apiRequest('/api/v1/profiles/me', {
        method: 'PUT',
        body: {
          displayName: dispName.trim(),
          bio: bio.trim(),
          countryCode,
          privacySettings: { showCountry, showRecentGames: showRecent, allowChallenges },
        },
      });
      await refreshUser();
      await load();
      setEditOpen(false);
      setNotice('Profile saved.');
    } catch (e: any) { setErr(e.message); }
    finally { setSaving(false); }
  };

  return (
    <div>
      {notice && <div className="notice notice-ok" style={{ marginBottom: 12 }}>{notice}</div>}

      {/* Professional Profile Header */}
      <div className="profile-hero">
        <div style={{ display: 'flex', alignItems: 'center', gap: 16, minWidth: 0 }}>
          <button
            type="button"
            onClick={() => isMe && setAvatarOpen(true)}
            style={{ background: 'none', border: 'none', padding: 0, cursor: isMe ? 'pointer' : 'default' }}
            title={isMe ? 'Change profile photo' : data.displayName}
          >
            <PlayerAvatar
              userId={data.userId ?? userId}
              avatarVersion={data.avatarVersion ?? data.profile?.avatarVersion}
              displayName={data.displayName}
              size={76}
              isMe={isMe}
            />
          </button>
          <div style={{ minWidth: 0 }}>
            <h1 style={{ margin: 0, fontSize: '1.45rem', display: 'flex', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
              <CountryFlag code={data.countryCode ?? data.profile?.countryCode} width={22} height={16} />
              <span>{data.displayName}</span>
              <span className={`badge ${data.online ? 'badge-ok' : ''}`}>{data.online ? 'Online' : 'Offline'}</span>
            </h1>
            <div className="page-sub">
              @{data.username} · Lv {data.playerLevel ?? data.profile?.playerLevel ?? 1}
              {memberSince ? ` · Joined ${memberSince}` : ''}
            </div>
            {(data.bio || data.profile?.bio) && (
              <div className="small secondary" style={{ marginTop: 4 }}>{data.bio || data.profile?.bio}</div>
            )}
          </div>
        </div>

        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
          {isMe ? (
            <>
              <button className="btn btn-sm" onClick={() => setAvatarOpen(true)}>Photo</button>
              <button className="btn btn-primary btn-sm" onClick={() => {
                setShowCountry(user?.profile.privacySettings?.showCountry ?? true);
                setShowRecent(user?.profile.privacySettings?.showRecentGames ?? true);
                setAllowChallenges(user?.profile.privacySettings?.allowChallenges ?? true);
                setEditOpen(true);
              }}>
                <Edit3 size={14} /> Edit Profile
              </button>
            </>
          ) : data.isFriend ? (
            <button className="btn btn-primary btn-sm" onClick={async () => {
              try {
                await apiRequest(`/api/v1/friends/${userId}/challenge`, {
                  method: 'POST',
                  body: { timeControlLabel: '5+0', initialSeconds: 300, incrementSeconds: 0 },
                });
                setNotice(`Challenge sent to ${data.displayName} (5+0).`);
              } catch (e: any) { setErr(e.message); }
            }}>
              <Swords size={14} /> Challenge 5+0
            </button>
          ) : user && !data.hasPendingRequest && !data.isBlocked ? (
            <button className="btn btn-sm" onClick={async () => {
              try {
                await apiRequest('/api/v1/friends/requests', { method: 'POST', body: { receiverId: userId } });
                setNotice('Friend request sent.');
                void load();
              } catch (e: any) { setErr(e.message); }
            }}>
              <UserPlus size={14} /> Add Friend
            </button>
          ) : null}
        </div>
      </div>

      {/* Compact Profile Tabs */}
      <div className="tabs profile-tabs-row">
        <button className={`tab ${tab === 'overview' ? 'active' : ''}`} onClick={() => setTab('overview')}>Overview</button>
        <button className={`tab ${tab === 'games' ? 'active' : ''}`} onClick={() => setTab('games')}>Games ({matches.length})</button>
        <button className={`tab ${tab === 'stats' ? 'active' : ''}`} onClick={() => setTab('stats')}>Statistics</button>
        <button className={`tab ${tab === 'kingdoms' ? 'active' : ''}`} onClick={() => setTab('kingdoms')}>Kingdoms ({data.ownedKingdomsCount ?? 0}/27)</button>
      </div>

      {tab === 'overview' && (
        <div className="grid grid-4">
          {(['bullet', 'blitz', 'rapid', 'classical'] as const).map((cat) => (
            <div key={cat} className="card">
              <div className="tiny muted">{cat[0].toUpperCase() + cat.slice(1)}</div>
              <div style={{ fontSize: '1.5rem', fontWeight: 900 }}>
                {Math.round(data.ratings?.[cat]?.rating ?? 1200)}
                {data.ratings?.[cat]?.provisional ? <span className="muted small" title="Provisional rating"> ?</span> : null}
              </div>
              <div className="tiny muted">{data.ratings?.[cat]?.gamesPlayed ?? 0} ranked games</div>
            </div>
          ))}
        </div>
      )}

      {tab === 'stats' && (
        <div className="grid grid-2">
          <div className="card">
            <h3 style={{ marginTop: 0 }}>Official Human Record</h3>
            <div className="small">Verified Ranked Games: <strong>{totalGames}</strong></div>
            <div className="small">Wins / Draws / Losses: <strong>{wins} / {draws} / {losses}</strong></div>
            <div className="small">Win Rate: <strong>{winPct}%</strong></div>
          </div>
          <div className="card">
            <h3 style={{ marginTop: 0 }}>White vs Black</h3>
            <div className="small">As White: <strong>{data.sideStats?.white?.wins ?? 0}W · {data.sideStats?.white?.draws ?? 0}D · {data.sideStats?.white?.losses ?? 0}L</strong></div>
            <div className="small">As Black: <strong>{data.sideStats?.black?.wins ?? 0}W · {data.sideStats?.black?.draws ?? 0}D · {data.sideStats?.black?.losses ?? 0}L</strong></div>
          </div>
        </div>
      )}

      {tab === 'games' && (
        <div className="card" style={{ padding: 0 }}>
          {!data.canViewRecentGames ? (
            <div className="small muted" style={{ padding: 20 }}>This player keeps recent games private.</div>
          ) : matches.length === 0 ? (
            <div className="small muted" style={{ padding: 20 }}>No completed games yet.</div>
          ) : matches.map((m) => (
            <div key={m.id} className="review-list-row">
              <div className="small">
                <strong>{m.timeControlLabel}</strong> · {m.mode?.replace('_', ' ')} · {m.outcome?.replace('_', ' ') ?? m.status} · {Math.ceil((m.totalPlies ?? m.moves?.length ?? 0) / 2)} moves
              </div>
              {m.status === 'completed' && (
                <Link to={`/review?matchId=${encodeURIComponent(m.id)}`} className="btn btn-sm">Review</Link>
              )}
            </div>
          ))}
        </div>
      )}

      {tab === 'kingdoms' && (
        <div className="card">
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
            <div>
              <strong>{data.ownedKingdomsCount ?? 0} / 27 Kingdoms Unlocked</strong>
              <div className="tiny muted">Titles: {(data.titles ?? []).map((t: any) => t.label ?? t).join(', ') || 'None yet'}</div>
            </div>
            <Link to="/campaign" className="btn btn-sm">View Kingdoms</Link>
          </div>
        </div>
      )}

      {editOpen && isMe && (
        <div className="modal-backdrop" onClick={() => setEditOpen(false)}>
          <div className="modal-card" onClick={(e) => e.stopPropagation()} style={{ maxWidth: 440 }}>
            <h3 style={{ marginTop: 0 }}>Edit Profile</h3>
            <label className="label">Display Name</label>
            <input className="input" value={dispName} onChange={(e) => setDispName(e.target.value)} maxLength={32} style={{ marginBottom: 10 }} />
            <label className="label">Biography (optional)</label>
            <textarea className="textarea" rows={3} value={bio} onChange={(e) => setBio(e.target.value)} maxLength={240} placeholder="Favorite openings, goals, chess notes…" style={{ marginBottom: 10 }} />
            <label className="label">Country Code (ISO 2-letter)</label>
            <input className="input" value={countryCode} onChange={(e) => setCountryCode(e.target.value.toUpperCase().slice(0, 2))} maxLength={2} style={{ marginBottom: 12 }} />
            <label className="tiny secondary" style={{ display: 'flex', gap: 7, alignItems: 'center', marginBottom: 6 }}>
              <input type="checkbox" checked={showCountry} onChange={(e) => setShowCountry(e.target.checked)} /> Show country flag publicly
            </label>
            <label className="tiny secondary" style={{ display: 'flex', gap: 7, alignItems: 'center', marginBottom: 6 }}>
              <input type="checkbox" checked={showRecent} onChange={(e) => setShowRecent(e.target.checked)} /> Allow others to view recent games
            </label>
            <label className="tiny secondary" style={{ display: 'flex', gap: 7, alignItems: 'center', marginBottom: 14 }}>
              <input type="checkbox" checked={allowChallenges} onChange={(e) => setAllowChallenges(e.target.checked)} /> Allow friend challenges
            </label>
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8 }}>
              <button className="btn" onClick={() => setEditOpen(false)}>Cancel</button>
              <button className="btn btn-primary" disabled={saving} onClick={saveProfile}>{saving ? 'Saving…' : 'Save'}</button>
            </div>
          </div>
        </div>
      )}

      <AvatarUploadModal
        open={avatarOpen}
        hasCustomAvatar={Number(data.avatarVersion ?? 0) > 0}
        onClose={() => setAvatarOpen(false)}
        onUpdated={() => { void refreshUser(); void load(); }}
      />
    </div>
  );
};

export const AiProfilePage: React.FC = () => {
  const { aiId = '' } = useParams();
  const [ai, setAi] = useState<any | null>(null);
  const [err, setErr] = useState<string | null>(null);

  useEffect(() => {
    apiRequest(`/api/v1/ai/opponents/${aiId}`, { auth: false }).then(setAi).catch((e: any) => setErr(e.message));
  }, [aiId]);

  if (err) return <div className="notice notice-error">{err}</div>;
  if (!ai) return <div className="card"><div className="skeleton" style={{ width: '55%' }} /></div>;

  return (
    <div>
      <div className="page-header">
        <div style={{ display: 'flex', alignItems: 'center', gap: 14 }}>
          <PlayerAvatar displayName={ai.displayName} isAi size={60} />
          <div>
            <h1 style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
              <CountryFlag code={ai.countryCode} width={22} height={16} />
              <span>{ai.displayName}</span>
              <span className="badge badge-ai">AI</span>
            </h1>
            <div className="page-sub">{ai.handle} · {ai.personality} · Calibrated target {ai.calibratedStrengthElo}</div>
          </div>
        </div>
        <Link to="/play" className="btn btn-primary btn-sm">Play Online</Link>
      </div>
      <div className="notice" style={{ marginBottom: 14 }}>
        Fictional AI opponent. Country flag and biography are fictional profile attributes — not a real human player. AI opponents are paired automatically during human-first matchmaking when no human joins.
      </div>
      <div className="card" style={{ marginBottom: 14 }}>
        <p style={{ margin: 0 }}>{ai.bio}</p>
        <div className="tiny muted" style={{ marginTop: 8 }}>Preferred Openings: {(ai.openingPreferences ?? []).join(', ')}</div>
      </div>
      <div className="grid grid-4" style={{ marginBottom: 14 }}>
        {(['bullet', 'blitz', 'rapid', 'classical'] as const).map((cat) => (
          <div key={cat} className="card">
            <div className="tiny muted">{cat[0].toUpperCase() + cat.slice(1)} Rating</div>
            <div style={{ fontSize: '1.4rem', fontWeight: 900 }}>{Math.round(ai.ratings?.[cat]?.rating ?? ai.calibratedStrengthElo)}</div>
            <div className="tiny muted">Peak {Math.round(ai.peakRatings?.[cat] ?? ai.calibratedStrengthElo)} · {ai.statsByTimeControl?.[cat]?.games ?? 0}g</div>
          </div>
        ))}
      </div>
      <div className="card small">
        Total Games: <strong>{ai.totalGames}</strong> · Wins: <strong>{ai.wins}</strong> · Losses: <strong>{ai.losses}</strong> · Draws: <strong>{ai.draws}</strong>
      </div>
    </div>
  );
};

export const GameHistoryPage: React.FC = () => {
  const { user } = useAuth();
  const [matches, setMatches] = useState<any[]>([]);
  const [err, setErr] = useState<string | null>(null);

  useEffect(() => {
    if (!user) return;
    apiRequest(`/api/v1/profiles/${user.id}/matches`).then((d) => setMatches(d.matches ?? [])).catch((e: any) => setErr(e.message));
  }, [user]);

  if (!user) return <div className="card" style={{ maxWidth: 460, margin: '24px auto', textAlign: 'center' }}><h2 style={{ marginTop: 0 }}>Game History</h2><p className="secondary small">Sign in to inspect your synchronized PGN history.</p><Link to="/login" className="btn btn-primary">Sign In</Link></div>;

  return (
    <div>
      <div className="page-header"><h1>Game History</h1></div>
      {err && <div className="notice notice-error" style={{ marginBottom: 10 }}>{err}</div>}
      <div className="card table-wrap" style={{ padding: 0 }}>
        <table className="data-table">
          <thead><tr><th>Date</th><th>Mode</th><th>Control</th><th>Result</th><th>Moves</th><th>Actions</th></tr></thead>
          <tbody>
            {matches.length === 0 ? (
              <tr><td colSpan={6} className="muted" style={{ textAlign: 'center', padding: 22 }}>No completed games yet.</td></tr>
            ) : matches.map((m) => (
              <tr key={m.id}>
                <td>{(m.createdAt ?? '').slice(0, 10)}</td>
                <td>{m.mode?.replace('_', ' ')}</td>
                <td>{m.timeControlLabel}</td>
                <td>{m.outcome?.replace('_', ' ') ?? m.status}</td>
                <td>{Math.ceil((m.moves?.length ?? m.totalPlies ?? 0) / 2)}</td>
                <td style={{ display: 'flex', gap: 6 }}>
                  {m.status === 'completed' && <Link to={`/review?matchId=${m.id}`} className="btn btn-primary btn-sm">Review</Link>}
                  <button className="btn btn-sm" onClick={() => navigator.clipboard?.writeText(m.pgn ?? '')}>Copy PGN</button>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
};

export const CampaignPage: React.FC = () => {
  const { user } = useAuth();
  const [bots, setBots] = useState<any[]>([]);

  useEffect(() => {
    apiRequest('/api/v1/config/registry', { auth: false }).then((d) => setBots(d.bots ?? [])).catch(() => {});
  }, []);

  const highestDefeated = user?.profile.highestDefeatedBotElo ?? 0;
  const currentIdx = Math.max(0, bots.findIndex((b) => b.targetElo > highestDefeated));

  return (
    <div className="kingdom-stage">
      {/* Layered Depth Kingdom Hero Banner (GPU-composited SVG path + floating crest) */}
      <div className="kingdom-hero">
        <svg
          viewBox="0 0 600 120"
          preserveAspectRatio="none"
          style={{ position: 'absolute', inset: 0, width: '100%', height: '100%', opacity: 0.24, pointerEvents: 'none' }}
        >
          <path d="M 0 90 C 120 20, 220 110, 320 55 S 480 20, 600 45" fill="none" stroke="#C8AB72" strokeWidth="2.5" className="campaign-path-dash" />
        </svg>
        <div style={{ position: 'relative', display: 'flex', flexWrap: 'wrap', justifyContent: 'space-between', alignItems: 'center', gap: 14 }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: 14 }}>
            <div className="kingdom-crest-float relic-shine">
              <Crown size={20} style={{ color: 'var(--gold)' }} />
            </div>
            <div>
              <h1 style={{ margin: 0, fontSize: '1.45rem' }}>Kingdoms Campaign</h1>
              <div className="page-sub">27 official Kings (100 → 3200 ELO). Full fantasy piece sets &amp; custom sound packs play on Android.</div>
            </div>
          </div>
          <Link to="/download" className="btn btn-primary btn-sm">Play on Android</Link>
        </div>
        {user && (
          <div className="chip-row" style={{ marginTop: 12, position: 'relative' }}>
            <span className="badge badge-ok relic-shine"><Sparkles size={11} /> {user.ownedArmyIds.length}/27 Armies</span>
            <span className="badge badge-gold">Highest King: {highestDefeated} ELO</span>
            <span className="badge">Human Ranked: {user.onlineProgression.verifiedRankedGames} games</span>
          </div>
        )}
      </div>

      {/* Connected 3D Perspective Cards Grid */}
      <div className="grid grid-3" style={{ gap: 14 }}>
        {bots.map((b, idx) => {
          const owned = Boolean(user?.ownedArmyIds.includes(b.armyId));
          const isCurrent = idx === currentIdx && !owned;
          const gateLocked = b.requiredOnlineGamesGate > 0 && (user?.onlineProgression.verifiedRankedGames ?? 0) < b.requiredOnlineGamesGate;
          return (
            <div
              key={b.id}
              className={`kingdom-card ${owned ? 'unlocked relic-shine' : ''} ${isCurrent ? 'current' : ''}`}
              style={{ animationDelay: `${Math.min(idx * 25, 420)}ms` }}
            >
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 6 }}>
                <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  <span style={{
                    width: 24, height: 24, borderRadius: 7, fontSize: '0.72rem', fontWeight: 800,
                    display: 'grid', placeItems: 'center',
                    background: owned ? 'var(--primary-soft)' : isCurrent ? 'rgba(200,171,114,0.2)' : 'var(--sidebar)',
                    color: owned ? 'var(--accent)' : isCurrent ? 'var(--gold)' : 'var(--muted)',
                  }}>{idx + 1}</span>
                  <strong style={{ fontSize: '0.98rem' }}>{b.kingName}</strong>
                </div>
                <span className={`badge ${owned ? 'badge-ok' : isCurrent ? 'badge-gold' : ''}`}>{b.targetElo}</span>
              </div>
              <div className="small secondary">{b.armyName}</div>
              <div className="tiny muted" style={{ marginTop: 2 }}>{b.personality}</div>
              <div className="tiny muted" style={{ marginTop: 8, display: 'flex', alignItems: 'center', gap: 5 }}>
                {owned ? (
                  <span style={{ color: 'var(--accent)', fontWeight: 700 }}>✓ Unlocked</span>
                ) : gateLocked ? (
                  <><Lock size={11} /> Online gate: {b.requiredOnlineGamesGate} {b.requiredOnlineGamesGate === 1 ? 'game' : 'games'} (practice anytime)</>
                ) : b.isFinalBoss ? (
                  <span style={{ color: 'var(--gold)' }}>3 Conquest wins / AP / 10k+4k Veteran</span>
                ) : isCurrent ? (
                  <span style={{ color: 'var(--gold)', fontWeight: 700 }}>★ Current Challenge</span>
                ) : (
                  'Sequential Conquest'
                )}
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
};
