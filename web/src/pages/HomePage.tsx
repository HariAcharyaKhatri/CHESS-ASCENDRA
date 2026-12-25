import React, { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { BarChart3, BookOpen, Crown, Download, Swords, Trophy, Users } from 'lucide-react';
import { Chess } from 'chess.js';
import { ACTIVE_MATCH_KEY, apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { useRealtime } from '../services/realtimeContext';
import { ChessBoard } from '../components/ChessBoard';
import { CountryFlag } from '../components/CountryFlag';
import { PlayerAvatar } from '../components/PlayerAvatar';

const START_FEN = new Chess().fen();

function fmtClock(ms: number): string {
  const s = Math.max(0, Math.floor(ms / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

export const HomePage: React.FC = () => {
  const { user } = useAuth();
  const { connected } = useRealtime();
  const [recentMatches, setRecentMatches] = useState<any[]>([]);
  const [recoverableMatch, setRecoverableMatch] = useState<any | null>(null);
  const [pendingJobsCount, setPendingJobsCount] = useState(0);

  useEffect(() => {
    if (!user) {
      setRecoverableMatch(null);
      setRecentMatches([]);
      return;
    }
    apiRequest<{ matches: any[] }>('/api/v1/matches')
      .then((d) => {
        const list = d.matches ?? [];
        setRecentMatches(list.slice(0, 5));
        // Phase 8: Active-game recovery ONLY when initial base time >= 600s (10 min)!
        const live = list.find(
          (m) =>
            (m.status === 'active' || m.status === 'waiting_for_players') &&
            Number(m.initialSeconds ?? 0) >= 600,
        );
        setRecoverableMatch(live ?? null);
        if (!live) {
          try { localStorage.removeItem(ACTIVE_MATCH_KEY); } catch {}
        }
      })
      .catch(() => {});
    apiRequest<{ jobs: any[] }>('/api/v1/reviews/jobs/pending?limit=5')
      .then((d) => setPendingJobsCount((d.jobs ?? []).length))
      .catch(() => {});
  }, [user]);

  const oppMeta = recoverableMatch
    ? (recoverableMatch.whiteUserId === user?.id
      ? recoverableMatch.participants?.black
      : recoverableMatch.participants?.white)
    : null;
  const oppClockMs = recoverableMatch
    ? (recoverableMatch.whiteUserId === user?.id ? recoverableMatch.blackTimeMs : recoverableMatch.whiteTimeMs)
    : 0;
  const myClockMs = recoverableMatch
    ? (recoverableMatch.whiteUserId === user?.id ? recoverableMatch.whiteTimeMs : recoverableMatch.blackTimeMs)
    : 0;

  return (
    <div>
      <div className="play-layout">
        {/* Central Live Board Column */}
        <div className="board-col">
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 4 }}>
            <h1 style={{ margin: 0, fontSize: '1.35rem', fontWeight: 800 }}>
              {user ? `Welcome, ${user.profile.displayName}` : 'Play Chess'}
            </h1>
            {user && (
              <span className="badge badge-gold">
                <Crown size={12} /> {user.ownedArmyIds.length}/27 Kingdoms
              </span>
            )}
          </div>

          <div className="player-bar">
            <div className="player-meta">
              <PlayerAvatar displayName="Opponent" size={34} />
              <div className="player-name">Opponent <span className="muted" style={{ fontWeight: 600 }}>· Ready</span></div>
            </div>
            <div className="player-clock">15:00</div>
          </div>

          <ChessBoard fen={START_FEN} interactive={false} />

          <div className="player-bar">
            <div className="player-meta">
              <PlayerAvatar
                userId={user?.id}
                avatarVersion={(user?.profile as any)?.avatarVersion}
                displayName={user?.profile.displayName ?? 'Your Profile'}
                size={34}
                isMe
              />
              <div className="player-name" style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                {user && <CountryFlag code={user.profile.countryCode} width={18} height={13} />}
                <span>{user ? user.profile.displayName : 'Your Profile'}</span>
                <span className="muted" style={{ fontWeight: 600 }}>
                  · {user ? Math.round(user.ratings.rapid.rating) : 1200}
                </span>
              </div>
            </div>
            <div className="player-clock active">15:00</div>
          </div>
        </div>

        {/* Right Action Dashboard */}
        <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
          <div className="side-panel">
            <div style={{ fontSize: '1.15rem', fontWeight: 800, marginBottom: 2 }}>
              Quick Start
            </div>

            {recoverableMatch && user && (
              <div className="recovery-card">
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 6 }}>
                  <span className="badge badge-gold">Ongoing Match · {recoverableMatch.timeControlLabel}</span>
                  <span className={`tiny ${connected ? 'muted' : ''}`}>{connected ? 'Connected' : 'Reconnecting'}</span>
                </div>
                <div style={{ display: 'flex', alignItems: 'center', gap: 9, marginBottom: 8 }}>
                  <PlayerAvatar
                    userId={oppMeta?.id}
                    avatarVersion={oppMeta?.avatarVersion}
                    displayName={oppMeta?.displayName ?? 'Opponent'}
                    size={32}
                  />
                  <div style={{ minWidth: 0, flex: 1 }}>
                    <div style={{ display: 'flex', alignItems: 'center', gap: 5, fontWeight: 700, fontSize: '0.88rem' }}>
                      <CountryFlag code={oppMeta?.countryCode ?? 'UN'} width={16} height={12} />
                      <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                        {oppMeta?.displayName ?? 'Opponent'}
                      </span>
                    </div>
                    <div className="tiny muted">
                      {recoverableMatch.mode.replace('_', ' ')} · You {fmtClock(myClockMs)} / Opp {fmtClock(oppClockMs)}
                    </div>
                  </div>
                </div>
                <Link to={`/play?matchId=${recoverableMatch.id}`} className="btn btn-primary btn-block">
                  <Swords size={17} /> Enter Game
                </Link>
              </div>
            )}

            <Link to="/play" className={`btn ${recoverableMatch && user ? '' : 'btn-primary btn-lg'} btn-block`}>
              <Swords size={19} /> Play Online
            </Link>
            <Link to="/rooms" className="btn btn-block">
              <Users size={17} /> Play a Friend
            </Link>
            <Link to="/review" className="btn btn-block" style={{ position: 'relative' }}>
              <BarChart3 size={17} /> Game Review
              {pendingJobsCount > 0 && (
                <span className="badge badge-gold" style={{ position: 'absolute', right: 10 }}>{pendingJobsCount}</span>
              )}
            </Link>
            <Link to="/analysis" className="btn btn-block">
              <BookOpen size={17} /> Analysis Board
            </Link>
          </div>

          {user ? (
            <div className="card card-tight">
              <div className="tiny muted" style={{ fontWeight: 700, textTransform: 'uppercase', letterSpacing: '0.07em', marginBottom: 8 }}>
                Your Ratings
              </div>
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
                {(['bullet', 'blitz', 'rapid', 'classical'] as const).map((cat) => (
                  <div key={cat} className="card-elevated" style={{ padding: '8px 10px' }}>
                    <div className="tiny muted">{cat[0].toUpperCase() + cat.slice(1)}</div>
                    <div style={{ fontSize: '1.15rem', fontWeight: 800 }}>
                      {Math.round(user.ratings[cat].rating)}
                      {user.ratings[cat].provisional && <span className="muted tiny" title="Provisional rating"> ?</span>}
                    </div>
                  </div>
                ))}
              </div>
              <div className="tiny muted" style={{ marginTop: 8 }}>
                {user.profile.totalXp} XP · {user.profile.apBalance} AP · {user.onlineProgression.verifiedRankedGames} ranked games
              </div>
            </div>
          ) : (
            <div className="card card-tight">
              <div style={{ fontWeight: 700, marginBottom: 4 }}>One Account · Android &amp; Web</div>
              <div className="small secondary" style={{ marginBottom: 10 }}>
                Sign in with your existing Chess Ascendra account to sync ratings, PGNs, friends, and unlocked kingdoms.
              </div>
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
                <Link to="/login" className="btn btn-sm">Sign In</Link>
                <Link to="/register" className="btn btn-primary btn-sm">Register</Link>
              </div>
            </div>
          )}

          <div className="grid" style={{ gap: 8 }}>
            <Link to="/ranks" className="action-tile">
              <div className="action-icon"><Trophy size={18} /></div>
              <div>
                <div style={{ fontWeight: 700, fontSize: '0.9rem' }}>Leaderboards</div>
                <div className="tiny muted">Humans · AI · Combined</div>
              </div>
            </Link>
            <Link to="/download" className="action-tile">
              <div className="action-icon" style={{ background: 'rgba(200, 171, 114, 0.16)', color: 'var(--gold)' }}><Download size={18} /></div>
              <div>
                <div style={{ fontWeight: 700, fontSize: '0.9rem' }}>Android App APK</div>
                <div className="tiny muted">27 fantasy armies &amp; Voice Chess</div>
              </div>
            </Link>
          </div>
        </div>
      </div>

      {/* Recent Games Strip (logged-in only) */}
      {user && recentMatches.length > 0 && (
        <div className="card" style={{ marginTop: 20 }}>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 10 }}>
            <h2 style={{ margin: 0, fontSize: '1.05rem' }}>Recent Games</h2>
            <Link to="/history" className="small">View all →</Link>
          </div>
          <div className="table-wrap">
            <table className="data-table">
              <thead><tr><th>Mode</th><th>Control</th><th>Result</th><th>Moves</th><th>Review</th></tr></thead>
              <tbody>
                {recentMatches.map((m) => (
                  <tr key={m.id}>
                    <td>{m.mode.replace('_', ' ')}</td>
                    <td>{m.timeControlLabel}</td>
                    <td>{m.outcome ? m.outcome.replace('_', ' ') : m.status}</td>
                    <td>{m.moves?.length ?? 0}</td>
                    <td>
                      {m.status === 'completed' ? (
                        <Link to={`/review?matchId=${m.id}`} className="btn btn-sm">Review</Link>
                      ) : Number(m.initialSeconds ?? 0) >= 600 ? (
                        <Link to={`/play?matchId=${m.id}`} className="btn btn-primary btn-sm">Enter Game</Link>
                      ) : (
                        <span className="tiny muted">Live</span>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}
    </div>
  );
};
