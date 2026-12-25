import React, { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { BarChart3, BookOpen, Crown, Download, Swords, Trophy, Users } from 'lucide-react';
import { Chess } from 'chess.js';
import { ACTIVE_MATCH_KEY, apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { ChessBoard } from '../components/ChessBoard';
import { CountryFlag } from '../components/CountryFlag';
import { PlayerAvatar } from '../components/PlayerAvatar';

const START_FEN = new Chess().fen();

export const HomePage: React.FC = () => {
  const { user } = useAuth();
  const [recentMatches, setRecentMatches] = useState<any[]>([]);
  const [activeMatchId, setActiveMatchId] = useState<string | null>(() => {
    try { return localStorage.getItem(ACTIVE_MATCH_KEY); } catch { return null; }
  });
  const [pendingJobsCount, setPendingJobsCount] = useState(0);

  useEffect(() => {
    if (!user) return;
    apiRequest<{ matches: any[] }>('/api/v1/matches')
      .then((d) => {
        const list = d.matches ?? [];
        setRecentMatches(list.slice(0, 5));
        const live = list.find((m) => m.status === 'active');
        if (live) setActiveMatchId(live.id);
      })
      .catch(() => {});
    apiRequest<{ jobs: any[] }>('/api/v1/reviews/jobs/pending?limit=5')
      .then((d) => setPendingJobsCount((d.jobs ?? []).length))
      .catch(() => {});
  }, [user]);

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

            {activeMatchId && user && (
              <Link to={`/play?matchId=${activeMatchId}`} className="btn btn-primary btn-lg btn-block">
                <Swords size={19} /> Resume Active Game
              </Link>
            )}

            <Link to="/play" className={`btn ${activeMatchId && user ? '' : 'btn-primary btn-lg'} btn-block`}>
              <Swords size={19} /> Play Online
            </Link>
            <Link to="/rooms" className="btn btn-block">
              <Users size={17} /> Play a Friend
            </Link>
            <Link to="/review" className="btn btn-block" style={{ justifyContent: 'space-between' }}>
              <span style={{ display: 'inline-flex', alignItems: 'center', gap: 7 }}><BarChart3 size={17} /> Game Review</span>
              {pendingJobsCount > 0 && <span className="badge badge-gold">{pendingJobsCount}</span>}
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
                      ) : (
                        <Link to={`/play?matchId=${m.id}`} className="btn btn-primary btn-sm">Resume</Link>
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
