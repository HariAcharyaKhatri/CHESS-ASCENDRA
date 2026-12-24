import React, { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Crown } from 'lucide-react';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';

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
        <div>
          <h1>{data.countryFlag} {data.displayName}</h1>
          <div className="page-sub">@{data.username} · Lv {data.playerLevel} · {data.favoriteOpening || 'No opening set'}</div>
        </div>
        <span className="badge">HUMAN</span>
      </div>
      <div className="grid grid-4">
        {(['bullet', 'blitz', 'rapid', 'classical'] as const).map((cat) => (
          <div key={cat} className="card">
            <div className="tiny muted">{cat[0].toUpperCase() + cat.slice(1)}</div>
            <div style={{ fontSize: '1.45rem', fontWeight: 900 }}>
              {Math.round(data.ratings?.[cat]?.rating ?? 1200)}
              {data.ratings?.[cat]?.provisional ? <span className="muted small"> ?</span> : null}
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
        <div>
          <h1>{ai.countryFlag} {ai.displayName} <span className="badge badge-ai">AI</span></h1>
          <div className="page-sub">{ai.handle} · {ai.personality} · Engine target {ai.calibratedStrengthElo}</div>
        </div>
        <Link to={`/computer?aiId=${ai.id}`} className="btn btn-primary btn-sm">Challenge AI</Link>
      </div>
      <div className="notice" style={{ marginBottom: 14 }}>
        Fictional AI opponent. Country flag and biography are fictional profile attributes — not a real human player.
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

  return (
    <div>
      <div className="page-header">
        <div>
          <h1><Crown size={20} style={{ color: 'var(--gold)', verticalAlign: '-3px' }} /> Kingdoms (27 Campaign Kings)</h1>
          <div className="page-sub">Synchronized progression preview. Full custom fantasy pieces &amp; sound packs play natively on Android.</div>
        </div>
        <Link to="/download" className="btn btn-primary btn-sm">Get Android App</Link>
      </div>
      {user && (
        <div className="notice notice-ok" style={{ marginBottom: 14 }}>
          Unlocked: <strong>{user.ownedArmyIds.length}/27</strong> armies · Highest King ELO defeated: <strong>{user.profile.highestDefeatedBotElo}</strong> · Verified human ranked games: <strong>{user.onlineProgression.verifiedRankedGames}</strong> (Veteran: 10,000 games / 4,000 wins, no win-rate %).
        </div>
      )}
      <div className="grid grid-3">
        {bots.map((b) => {
          const owned = user?.ownedArmyIds.includes(b.armyId);
          return (
            <div key={b.id} className="card card-tight">
              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <strong>{b.kingName}</strong>
                <span className={`badge ${owned ? 'badge-ok' : 'badge-gold'}`}>{b.targetElo}</span>
              </div>
              <div className="tiny secondary">{b.armyName} · {b.personality}</div>
              <div className="tiny muted" style={{ marginTop: 4 }}>
                {owned ? '✓ Unlocked' : b.isFinalBoss ? '3 Conquest wins / AP / 10k+4k Veteran' : b.requiredOnlineGamesGate > 0 ? `Gate: ${b.requiredOnlineGamesGate} online game` : 'Sequential Conquest'}
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
};
