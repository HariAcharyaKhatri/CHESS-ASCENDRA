import React, { useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import {
  Award,
  BarChart3,
  Clock,
  Cpu,
  Crown,
  Flame,
  Hourglass,
  KeyRound,
  Swords,
  Users,
  Zap,
} from 'lucide-react';
import { Chess } from 'chess.js';
import { ACTIVE_MATCH_KEY, apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { useRealtime } from '../services/realtimeContext';
import { ChessBoard } from '../components/ChessBoard';
import { CountryFlag } from '../components/CountryFlag';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { GameHistoryTable, type HistoryMatchRow } from '../components/GameHistoryTable';

const START_FEN = new Chess().fen();
const QUICK_PRESETS = [
  { label: '1+0', name: '1+0', cat: 'bullet' },
  { label: '2+1', name: '2+1', cat: 'bullet' },
  { label: '5+0', name: '5+0', cat: 'blitz' },
  { label: '10+0', name: '10+0', cat: 'rapid' },
];

function fmtClock(ms: number): string {
  const s = Math.max(0, Math.floor(ms / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

function relicInfo(wins: number) {
  if (wins >= 500) return { name: 'Ascendant Relic', next: null, target: 500 };
  if (wins >= 250) return { name: 'Obsidian Relic', next: 'Ascendant', target: 500 };
  if (wins >= 100) return { name: 'Gold Relic', next: 'Obsidian', target: 250 };
  if (wins >= 50) return { name: 'Silver Relic', next: 'Gold', target: 100 };
  if (wins >= 10) return { name: 'Bronze Relic', next: 'Silver', target: 50 };
  return { name: 'Unranked', next: 'Bronze', target: 10 };
}

export const HomePage: React.FC = () => {
  const { user } = useAuth();
  const { connected, incomingChallenges } = useRealtime();
  const nav = useNavigate();
  const [selectedTc, setSelectedTc] = useState('5+0');
  const [recentMatches, setRecentMatches] = useState<HistoryMatchRow[]>([]);
  const [recoverableMatch, setRecoverableMatch] = useState<any | null>(null);
  const [friends, setFriends] = useState<Array<{ id: string; username: string; online: boolean }>>([]);
  const [nextBot, setNextBot] = useState<{ kingName: string; armyName: string; targetElo: number } | null>(null);

  useEffect(() => {
    apiRequest<{ bots?: Array<{ kingName: string; armyName: string; targetElo: number }> }>('/api/v1/config/registry', { auth: false })
      .then((d) => {
        const list = d.bots ?? [];
        const highest = user?.profile.highestDefeatedBotElo ?? 0;
        const found = list.find((b) => b.targetElo > highest) ?? list[list.length - 1] ?? null;
        setNextBot(found);
      })
      .catch(() => {});
  }, [user?.profile.highestDefeatedBotElo]);

  useEffect(() => {
    if (!user) {
      setRecoverableMatch(null);
      setRecentMatches([]);
      setFriends([]);
      return;
    }
    apiRequest<{ matches: HistoryMatchRow[] }>('/api/v1/matches')
      .then((d) => {
        const list = d.matches ?? [];
        setRecentMatches(list);
        const live = list.find(
          (m: any) =>
            (m.status === 'active' || m.status === 'waiting_for_players') &&
            Number(m.initialSeconds ?? 0) >= 600,
        );
        setRecoverableMatch(live ?? null);
        if (!live) {
          try { localStorage.removeItem(ACTIVE_MATCH_KEY); } catch {}
        }
      })
      .catch(() => {});
    apiRequest<{ friends: Array<{ id: string; username: string; online: boolean }> }>('/api/v1/friends')
      .then((d) => setFriends(d.friends ?? []))
      .catch(() => {});
  }, [user]);

  const latestCompleted = recentMatches.find((m) => m.status === 'completed') ?? null;
  const completedRows = recentMatches.filter((m) => m.status === 'completed').slice(0, 6);
  const wins = user?.onlineProgression.verifiedRankedWins ?? 0;
  const relic = relicInfo(wins);
  const oppMeta = recoverableMatch
    ? (recoverableMatch.whiteUserId === user?.id
      ? recoverableMatch.participants?.black
      : recoverableMatch.participants?.white)
    : null;

  const latestFen = (latestCompleted as any)?.currentFen || START_FEN;
  const latestOpp = latestCompleted
    ? (latestCompleted.whiteUserId === user?.id
      ? latestCompleted.participants?.black
      : latestCompleted.participants?.white)
    : null;

  return (
    <div className="dash-root">
      {/* Compact Identity Strip (No Oversized Hero!) */}
      <div className="dash-identity-bar">
        {user ? (
          <Link to={`/profile/${user.id}`} className="dash-identity-user">
            <PlayerAvatar userId={user.id} avatarVersion={user.profile.avatarVersion} displayName={user.profile.displayName} size={34} isMe />
            <CountryFlag code={user.profile.countryCode} width={18} height={13} />
            <span className="dash-username">{user.profile.displayName}</span>
            <span className="badge badge-gold"><Award size={11} /> {relic.name}</span>
          </Link>
        ) : (
          <div className="dash-identity-user">
            <span className="dash-username">Chess Ascendra</span>
            <span className="tiny muted">Defeat. Unlock. Ascend.</span>
          </div>
        )}
        <div className="dash-identity-right">
          {user ? (
            <>
              <span className="tiny muted">Lv {user.profile.playerLevel} · {user.profile.totalXp} XP · {user.profile.apBalance} AP</span>
              <span className="badge">{user.ownedArmyIds.length}/27 Kingdoms</span>
            </>
          ) : (
            <div style={{ display: 'flex', gap: 6 }}>
              <Link to="/login" className="btn btn-sm">Sign In</Link>
              <Link to="/register" className="btn btn-primary btn-sm">Create Account</Link>
            </div>
          )}
        </div>
      </div>

      {/* Main Dashboard Grid: Content + Compact Right Rail */}
      <div className="dash-grid">
        <div className="dash-main">
          {/* Ongoing >=10m match recovery card */}
          {recoverableMatch && user && (
            <div className="recovery-card">
              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 10, flexWrap: 'wrap' }}>
                <div style={{ display: 'flex', alignItems: 'center', gap: 10, minWidth: 0 }}>
                  <PlayerAvatar userId={oppMeta?.id} avatarVersion={oppMeta?.avatarVersion} displayName={oppMeta?.displayName ?? 'Opponent'} size={34} />
                  <div style={{ minWidth: 0 }}>
                    <div style={{ fontWeight: 800, fontSize: '0.9rem', display: 'flex', alignItems: 'center', gap: 6 }}>
                      <CountryFlag code={oppMeta?.countryCode ?? 'UN'} width={15} height={11} />
                      <span>Ongoing {recoverableMatch.timeControlLabel} vs {oppMeta?.displayName ?? 'Opponent'}</span>
                    </div>
                    <div className="tiny muted">
                      {fmtClock(recoverableMatch.whiteUserId === user.id ? recoverableMatch.whiteTimeMs : recoverableMatch.blackTimeMs)} /{' '}
                      {fmtClock(recoverableMatch.whiteUserId === user.id ? recoverableMatch.blackTimeMs : recoverableMatch.whiteTimeMs)} · {connected ? 'Connected' : 'Reconnecting'}
                    </div>
                  </div>
                </div>
                <Link to={`/play?matchId=${recoverableMatch.id}`} className="btn btn-primary btn-sm">
                  <Swords size={15} /> Enter Game
                </Link>
              </div>
            </div>
          )}

          {/* Top Action & Featured Previews Panel (Reference-inspired compact layout) */}
          <div className="dash-top-panel">
            {/* Quick Online Matchmaking Launcher */}
            <div className="dash-launcher">
              <div className="tiny muted" style={{ fontWeight: 700, textTransform: 'uppercase', letterSpacing: '0.06em' }}>
                Play Online
              </div>
              <div className="dash-tc-row">
                {QUICK_PRESETS.map((p) => (
                  <button
                    key={p.label}
                    type="button"
                    className={`dash-tc-btn ${selectedTc === p.label ? 'active' : ''}`}
                    onClick={() => setSelectedTc(p.label)}
                  >
                    {p.label}
                  </button>
                ))}
              </div>
              <button
                type="button"
                className="btn btn-primary btn-lg btn-block"
                onClick={() => nav(`/play?tc=${encodeURIComponent(selectedTc)}`)}
              >
                <Swords size={18} /> Start Game
              </button>
              <div className="dash-quick-links">
                <Link to="/bots" className="btn btn-block dash-mode-btn">
                  <Cpu size={16} /> Play Bots
                </Link>
                <Link to="/friends" className="btn btn-block dash-mode-btn">
                  <Users size={16} /> Play a Friend
                </Link>
                <Link to="/rooms" className="btn btn-block dash-mode-btn">
                  <KeyRound size={16} /> Private Room
                </Link>
                <Link to="/local" className="btn btn-block dash-mode-btn">
                  <Swords size={16} /> Pass &amp; Play
                </Link>
              </div>
            </div>

            {/* Featured Card 1: Kingdom Conquest Progress */}
            <div className="dash-feature-card">
              <div className="dash-mini-board">
                <ChessBoard fen={START_FEN} interactive={false} animateMoves={false} />
              </div>
              <div className="dash-feature-meta">
                <div className="dash-feature-title">
                  <Crown size={15} style={{ color: 'var(--gold)' }} />
                  <span>{nextBot ? `${nextBot.kingName} (${nextBot.targetElo})` : 'Rise of Kings'}</span>
                </div>
                <div className="tiny muted">
                  {user ? `${user.ownedArmyIds.length}/27 Kingdoms unlocked` : '27 Kingdoms · 100–3200 Elo'}
                </div>
              </div>
              <Link to="/campaign" className="btn btn-sm btn-block">Continue Conquest</Link>
            </div>

            {/* Featured Card 2: Latest Completed Game & Review */}
            <div className="dash-feature-card">
              <div className="dash-mini-board">
                <ChessBoard fen={latestFen} interactive={false} animateMoves={false} />
              </div>
              <div className="dash-feature-meta">
                <div className="dash-feature-title">
                  <BarChart3 size={15} style={{ color: 'var(--accent)' }} />
                  <span>{latestCompleted ? `vs ${latestOpp?.displayName ?? 'Opponent'}` : 'Game Review'}</span>
                </div>
                <div className="tiny muted">
                  {latestCompleted
                    ? `${latestCompleted.timeControlLabel ?? 'Match'} · ${Math.ceil((latestCompleted.totalPlies ?? latestCompleted.moves?.length ?? 0) / 2)} moves`
                    : 'Automatic Stockfish review'}
                </div>
              </div>
              <Link
                to={latestCompleted ? `/review?matchId=${encodeURIComponent(latestCompleted.id)}` : '/review'}
                className="btn btn-sm btn-block"
              >
                {latestCompleted ? 'Review Game' : 'Open Review'}
              </Link>
            </div>
          </div>

          {/* Compact Recent Game History */}
          <div className="card card-tight">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
              <h2 style={{ margin: 0, fontSize: '1rem', fontWeight: 800 }}>Game History</h2>
              <Link to="/history" className="tiny">View All Games →</Link>
            </div>
            <GameHistoryTable
              matches={completedRows}
              viewerUserId={user?.id}
              compact
              emptyText={user ? 'Play your first online or bot game to build your history.' : 'Sign in to view your synchronized game history.'}
            />
          </div>
        </div>

        {/* Compact Right Sidebar */}
        <aside className="dash-rail">
          {/* Real Ratings Card */}
          <div className="card card-tight">
            <div className="dash-rail-head">
              <span>Stats</span>
              <Link to={user ? `/profile/${user.id}` : '/login'} className="tiny">Profile →</Link>
            </div>
            <div className="dash-stat-list">
              <div className="dash-stat-row">
                <span className="dash-stat-label"><Zap size={14} style={{ color: '#E0B35F' }} /> Bullet</span>
                <strong>{user ? Math.round(user.ratings.bullet.rating) : '—'}</strong>
              </div>
              <div className="dash-stat-row">
                <span className="dash-stat-label"><Flame size={14} style={{ color: '#E07A5F' }} /> Blitz</span>
                <strong>{user ? Math.round(user.ratings.blitz.rating) : '—'}</strong>
              </div>
              <div className="dash-stat-row">
                <span className="dash-stat-label"><Clock size={14} style={{ color: 'var(--accent)' }} /> Rapid</span>
                <strong>{user ? Math.round(user.ratings.rapid.rating) : '—'}</strong>
              </div>
              <div className="dash-stat-row">
                <span className="dash-stat-label"><Hourglass size={14} style={{ color: '#7AB2FF' }} /> Classical</span>
                <strong>{user ? Math.round(user.ratings.classical.rating) : '—'}</strong>
              </div>
              <div className="dash-stat-row">
                <span className="dash-stat-label"><Cpu size={14} style={{ color: 'var(--muted)' }} /> AI Practice</span>
                <strong>{user?.profile.aiPracticeRatings?.rapid ? Math.round(user.profile.aiPracticeRatings.rapid.rating) : '—'}</strong>
              </div>
            </div>
          </div>

          {/* Friends & Pending Challenges */}
          <div className="card card-tight">
            <div className="dash-rail-head">
              <span>Friends {user ? `(${friends.length})` : ''}</span>
              <Link to="/friends" className="tiny">
                {incomingChallenges.length > 0 ? `${incomingChallenges.length} pending →` : 'Manage →'}
              </Link>
            </div>
            {user && friends.length > 0 ? (
              <div className="dash-friends-strip">
                {friends.slice(0, 6).map((f) => (
                  <Link key={f.id} to={`/profile/${f.id}`} className="dash-friend-item" title={f.username}>
                    <PlayerAvatar userId={f.id} displayName={f.username} size={36} />
                    <span className="tiny">{f.username.slice(0, 8)}</span>
                  </Link>
                ))}
              </div>
            ) : (
              <div className="tiny muted" style={{ marginBottom: 8 }}>
                {user ? 'Add friends to send direct 1v1 challenges.' : 'Sign in to view friends and challenges.'}
              </div>
            )}
            <Link to="/friends" className="btn btn-sm btn-block">
              <Users size={14} /> Play a Friend
            </Link>
          </div>

          {/* Earned Relics & Achievements */}
          <div className="card card-tight">
            <div className="dash-rail-head">
              <span>Relics &amp; Awards</span>
              <Link to="/ranks" className="tiny">Ranks →</Link>
            </div>
            <div style={{ display: 'flex', alignItems: 'center', gap: 10, marginBottom: 8 }}>
              <div className="dash-relic-icon">
                <Award size={19} style={{ color: 'var(--gold)' }} />
              </div>
              <div style={{ minWidth: 0 }}>
                <div style={{ fontWeight: 700, fontSize: '0.9rem' }}>{relic.name}</div>
                <div className="tiny muted">
                  {relic.next ? `${wins}/${relic.target} ranked wins to ${relic.next}` : `${wins} verified ranked wins`}
                </div>
              </div>
            </div>
            <div className="dash-progress-track">
              <div className="dash-progress-fill" style={{ width: `${Math.min(100, (wins / relic.target) * 100)}%` }} />
            </div>
          </div>
        </aside>
      </div>
    </div>
  );
};
