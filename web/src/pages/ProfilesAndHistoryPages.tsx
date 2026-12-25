import React, { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Crown, Lock, Sparkles } from 'lucide-react';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { CountryFlag } from '../components/CountryFlag';
import { PlayerAvatar } from '../components/PlayerAvatar';

export const HumanProfilePage: React.FC = () => {
  const { userId = '' } = useParams();
  const [data, setData] = useState<any | null>(null);
  const [err, setErr] = useState<string | null>(null);

  useEffect(() => {
    apiRequest(`/api/v1/profiles/${userId}`).then(setData).catch((e: any) => setErr(e.message));
  }, [userId]);

  if (err) return <div className="notice notice-error">{err}</div>;
  if (!data) return <div className="card"><div className="skeleton" style={{ width: '55%' }} /></div>;

  return (
    <div>
      <div className="page-header">
        <div style={{ display: 'flex', alignItems: 'center', gap: 14 }}>
          <PlayerAvatar userId={data.userId ?? userId} avatarVersion={data.avatarVersion} displayName={data.displayName} size={64} />
          <div>
            <h1 style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
              <CountryFlag code={data.countryCode} width={22} height={16} />
              <span>{data.displayName}</span>
            </h1>
            <div className="page-sub">@{data.username} · Lv {data.playerLevel} · {data.favoriteOpening || 'No opening set'}</div>
          </div>
        </div>
        <span className="badge">HUMAN</span>
      </div>
      <div className="grid grid-4">
        {(['bullet', 'blitz', 'rapid', 'classical'] as const).map((cat) => (
          <div key={cat} className="card">
            <div className="tiny muted">{cat[0].toUpperCase() + cat.slice(1)}</div>
            <div style={{ fontSize: '1.45rem', fontWeight: 900 }}>
              {Math.round(data.ratings?.[cat]?.rating ?? 1200)}
              {data.ratings?.[cat]?.provisional ? <span className="muted small" title="Provisional rating"> ?</span> : null}
            </div>
            <div className="tiny muted">{data.ratings?.[cat]?.gamesPlayed ?? 0} games</div>
          </div>
        ))}
      </div>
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
                <td>{m.moves?.length ?? m.totalPlies ?? 0}</td>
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
