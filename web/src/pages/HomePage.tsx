import { createHomeConnectionMonitor } from '../services/homeConnectionMonitor';
import '../styles/gameplay-phase12.css';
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
import { CATEGORY_LABEL, RATED_CATEGORIES } from '../chess/timeCategory';
import { ACTIVE_MATCH_KEY, apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { useRealtime } from '../services/realtimeContext';
import { ChessBoard } from '../components/ChessBoard';
import { CountryFlag } from '../components/CountryFlag';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { GameHistoryTable, type HistoryMatchRow } from '../components/GameHistoryTable';
import { kingdomAvatar } from '../utils/kingdomArt';
import { formatPlayButtonLabel, loadPlayPref, savePlayPref } from '../utils/playPrefs';
import { loadReviewBookmark } from '../chess/reviewInsights';
import { classifyTimeControl } from '../chess/timeCategory';

const START_FEN = new Chess().fen();
const QUICK_PRESETS = [
  { label: '1+0', name: '1+0', cat: 'bullet', initialSeconds: 60, incrementSeconds: 0 },
  { label: '3+2', name: '3+2', cat: 'blitz', initialSeconds: 180, incrementSeconds: 2 },
  { label: '10+0', name: '10+0', cat: 'rapid', initialSeconds: 600, incrementSeconds: 0 },
  { label: '15+10', name: '15+10', cat: 'rapid', initialSeconds: 900, incrementSeconds: 10 },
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
  const { user, loading: authLoading, sessionError, refreshUser } = useAuth();
  const { connected, incomingChallenges } = useRealtime();
  const nav = useNavigate();
  const [onlineAvailable, setOnlineAvailable] = useState(false);
  const [notice, setNotice] = useState('');
  useEffect(() => {
    const monitor = createHomeConnectionMonitor(
      () => apiRequest<{ status: string }>('/api/v1/health', { auth: false, timeoutMs: 6000 }),
      () => navigator.onLine,
      setOnlineAvailable,
    );
    const online = () => { void monitor.check(); };
    void monitor.check();
    window.addEventListener('online', online);
    window.addEventListener('offline', monitor.offline);
    const timer = window.setInterval(online, 30000);
    return () => {
      monitor.dispose(); clearInterval(timer);
      window.removeEventListener('online', online); window.removeEventListener('offline', monitor.offline);
    };
  }, []);
  useEffect(() => {
    if (!notice) return;
    const timer = window.setTimeout(() => setNotice(''), 3000);
    return () => clearTimeout(timer);
  }, [notice]);
  const canPlayOnline = () => {
    if (onlineAvailable && navigator.onLine) return true;
    setNotice(navigator.onLine ? 'Server unavailable. Please try again later.' : 'No internet connection.');
    return false;
  };
  const [playPref, setPlayPref] = useState(() => loadPlayPref());
  const selectedTc = playPref.label;
  const updatePreset = (label: string) => {
    const matchPreset = QUICK_PRESETS.find((p) => p.label === label);
    if (!matchPreset) return;
    const next = {
      label: matchPreset.label,
      initialSeconds: matchPreset.initialSeconds,
      incrementSeconds: matchPreset.incrementSeconds,
      category: classifyTimeControl(matchPreset.initialSeconds, matchPreset.incrementSeconds),
      mode: playPref.mode,
    };
    setPlayPref(next);
    savePlayPref(next);
  };
  const updateMode = (nextMode: 'ranked' | 'casual') => {
    const next = { ...playPref, mode: nextMode };
    setPlayPref(next);
    savePlayPref(next);
  };
  const [matchesStore, setRecentMatches] = useState<HistoryMatchRow[]>([]);
  const [matchesPending, setMatchesLoading] = useState(true);
  const [matchesLoadError, setMatchesError] = useState<string | null>(null);
  const [recoverableStore, setRecoverableMatch] = useState<any | null>(null);
  const [friendsStore, setFriends] = useState<Array<{ id: string; username: string; displayName?: string; avatarVersion?: number; online: boolean }>>([]);
  const [friendsPending, setFriendsLoading] = useState(true);
  const [friendsLoadError, setFriendsError] = useState<string | null>(null);
  const [nextBot, setNextBot] = useState<{ kingName: string; armyName: string; armyId?: string; targetElo: number } | null>(null);
  const [registryError, setRegistryError] = useState(false);
  const [reloadNonce, setReloadNonce] = useState(0);
  const [loadKey, setLoadKey] = useState('');
  const scopeKey = user ? user.id + ':' + reloadNonce : '';
  const fresh = Boolean(scopeKey && loadKey === scopeKey);
  const matchesLoading = Boolean(user && (!fresh || matchesPending));
  const friendsLoading = Boolean(user && (!fresh || friendsPending));
  const matchesError = fresh ? matchesLoadError : null;
  const friendsError = fresh ? friendsLoadError : null;
  const recentMatches = fresh && !matchesLoading && !matchesError ? matchesStore : [];
  const recoverableMatch = fresh && !matchesLoading && !matchesError ? recoverableStore : null;
  const friends = fresh && !friendsLoading && !friendsError ? friendsStore : [];

  useEffect(() => {
    let cancelled = false;
    setNextBot(null); setRegistryError(false);
    apiRequest<{ bots?: Array<{ kingName: string; armyName: string; armyId?: string; targetElo: number }> }>('/api/v1/config/registry', { auth: false })
      .then((d) => {
        const list = d.bots ?? [];
        const highest = user?.profile.highestDefeatedBotElo ?? 0;
        const found = list.find((b) => b.targetElo > highest) ?? list[list.length - 1] ?? null;
        if (!cancelled) setNextBot(found);
      })
      .catch(() => { if (!cancelled) setRegistryError(true); });
    return () => { cancelled = true; };
  }, [user?.id, user?.profile.highestDefeatedBotElo, reloadNonce]);

  useEffect(() => {
    setLoadKey(scopeKey);
    if (!user) {
      setRecoverableMatch(null);
      setRecentMatches([]);
      setMatchesLoading(false);
      setMatchesError(null);
      setFriends([]);
      setFriendsLoading(false);
      setFriendsError(null);
      return;
    }
    let cancelled = false;
    setRecentMatches([]); setRecoverableMatch(null); setFriends([]);
    setMatchesLoading(true);
    setMatchesError(null);
    setFriendsLoading(true);
    setFriendsError(null);
    apiRequest<{ matches: HistoryMatchRow[] }>('/api/v1/matches')
      .then((d) => {
        if (cancelled) return;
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
      .catch((e: any) => {
        if (!cancelled) setMatchesError(e?.message || 'Could not load recent games.');
      })
      .finally(() => {
        if (!cancelled) setMatchesLoading(false);
      });
    apiRequest<{ friends: Array<{ id: string; username: string; displayName?: string; avatarVersion?: number; online: boolean }> }>('/api/v1/friends')
      .then((d) => { if (!cancelled) setFriends(d.friends ?? []); })
      .catch((e: any) => {
        if (!cancelled) setFriendsError(e?.message || 'Could not load friends.');
      })
      .finally(() => {
        if (!cancelled) setFriendsLoading(false);
      });
    return () => { cancelled = true; };
  }, [user, reloadNonce]);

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
  const latestBookmark = user && latestCompleted ? loadReviewBookmark(user.id, latestCompleted.id) : null;
  const hasRecoverable = Boolean(recoverableMatch && user);

  if (authLoading && !user) return <div className="card" role="status">Loading your profile…</div>;
  if (sessionError && !user) return <div className="notice notice-error" role="alert"><span>{sessionError}</span> <button className="btn btn-sm" onClick={() => void refreshUser()}>Retry sign-in</button></div>;

  return (
    <>
    {notice && <div className="connection-toast" role="status">{notice}</div>}
    <div className="dash-root">
      <div className="home-heading">
        <div className="rating-eyebrow">YOUR ARENA</div>
        <h1>Ready to play?</h1>
      </div>
      {/* Compact Identity Strip (No Oversized Hero!) */}
      <div className="dash-identity-bar">
        {user ? (
          <Link to={`/profile/${user.id}`} className="dash-identity-user">
            <PlayerAvatar userId={user.id} avatarVersion={user.profile.avatarVersion} displayName={user.profile.displayName} size={34} isMe />
            <CountryFlag code={user.profile.countryCode} width={18} height={13} />
            <span className="dash-username">{user.profile.displayName}</span>
            {user.ratings.rapid && <span className="tiny secondary">Rapid {Math.round(user.ratings.rapid.rating)}</span>}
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
                Quick Match
              </div>
              <div className="dash-tc-row">
                {QUICK_PRESETS.map((p) => (
                  <button
                    key={p.label}
                    type="button"
                    className={`dash-tc-btn ${selectedTc === p.label ? 'active' : ''}`}
                    aria-pressed={selectedTc === p.label}
                    onClick={() => updatePreset(p.label)}
                  >
                    {p.label}
                  </button>
                ))}
              </div>
              <div className="home-mode-toggle" role="group" aria-label="Game mode">
                <button
                  type="button"
                  className={`home-mode-btn ${playPref.mode === 'ranked' ? 'active' : ''}`}
                  aria-pressed={playPref.mode === 'ranked'}
                  onClick={() => updateMode('ranked')}
                >
                  Ranked
                </button>
                <button
                  type="button"
                  className={`home-mode-btn ${playPref.mode === 'casual' ? 'active' : ''}`}
                  aria-pressed={playPref.mode === 'casual'}
                  onClick={() => updateMode('casual')}
                >
                  Casual
                </button>
              </div>
              <button
                type="button"
                className={`btn ${hasRecoverable ? '' : 'btn-primary'} btn-lg btn-block ${onlineAvailable ? '' : 'connection-unavailable'}`}
                onClick={() => { if (canPlayOnline()) nav(`/play?tc=${encodeURIComponent(selectedTc)}&mode=${playPref.mode}`); }}
              >
                <Swords size={18} /> {formatPlayButtonLabel(playPref)}
              </button>
              <div className="dash-quick-links">
                <Link to="/bots" className="btn btn-block dash-mode-btn">
                  <Cpu size={16} /> Play Bots
                </Link>
                <button type="button" className={`btn btn-block dash-mode-btn ${onlineAvailable ? '' : 'connection-unavailable'}`} onClick={() => { if (canPlayOnline()) nav('/friends'); }}>
                  <Users size={16} /> Play a Friend
                </button>
                <button type="button" className={`btn btn-block dash-mode-btn ${onlineAvailable ? '' : 'connection-unavailable'}`} onClick={() => { if (canPlayOnline()) nav('/rooms'); }}>
                  <KeyRound size={16} /> Private Room
                </button>
                <Link to="/local" className="btn btn-block dash-mode-btn">
                  <Swords size={16} /> Pass &amp; Play
                </Link>
              </div>
            </div>

            {/* Featured Card 1: Kingdom Conquest Progress */}
            <div className="dash-feature-card home-kingdom-card">
              <div className="home-feature-art">
                {kingdomAvatar(nextBot?.armyId) ? <img src={kingdomAvatar(nextBot?.armyId)} alt="" /> : <Crown size={58} />}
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
              {registryError && <p className="tiny muted" role="status">Could not load next kingdom. <button className="btn btn-sm" onClick={() => setReloadNonce(n => n+1)}>Retry kingdom</button></p>}
              <Link to="/campaign" className="btn btn-sm btn-block">Continue Conquest</Link>
            </div>

            {/* Featured Card 2: Latest Completed Game & Review */}
            <div className="dash-feature-card">
              {latestCompleted ? <div className="dash-mini-board">
                <ChessBoard fen={latestFen} interactive={false} animateMoves={false} />
              </div> : <div className="home-feature-art"><BarChart3 size={52} /></div>}
              <div className="dash-feature-meta">
                <div className="dash-feature-title">
                  <BarChart3 size={15} style={{ color: 'var(--accent)' }} />
                  <span>
                    {matchesLoading
                      ? 'Loading latest game…'
                      : latestCompleted
                        ? `vs ${latestOpp?.displayName ?? 'Opponent'}`
                        : 'Game Review'}
                  </span>
                </div>
                <div className="tiny muted">
                  {matchesLoading
                    ? 'Fetching recent matches'
                    : matchesError
                      ? 'Could not load recent matches'
                      : latestCompleted
                        ? `${latestCompleted.timeControlLabel ?? 'Match'} · ${Math.ceil((latestCompleted.totalPlies ?? latestCompleted.moves?.length ?? 0) / 2)} moves`
                        : 'Automatic Stockfish review'}
                </div>
              </div>
              <Link
                to={latestCompleted ? `/review?matchId=${encodeURIComponent(latestCompleted.id)}` : '/review'}
                className="btn btn-sm btn-block"
              >
                {latestBookmark
                  ? `Continue review · ${latestBookmark.moveLabel}`
                  : latestCompleted
                    ? 'Review Game'
                    : 'Open Review'}
              </Link>
            </div>
          </div>

          {/* Compact Recent Game History */}
          <div className="card card-tight">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
              <h2 style={{ margin: 0, fontSize: '1rem', fontWeight: 800 }}>Game History</h2>
              <Link to="/history" className="tiny">View All Games →</Link>
            </div>
            {matchesLoading ? (
              <div role="status" aria-live="polite" style={{ padding: '14px 4px', display: 'flex', flexDirection: 'column', gap: 8 }}>
                <div className="skeleton" style={{ width: '92%' }} />
                <div className="skeleton" style={{ width: '78%' }} />
                <span className="sr-only">Loading recent games…</span>
              </div>
            ) : matchesError ? (
              <div className="notice notice-error" role="alert" style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 8, flexWrap: 'wrap' }}>
                <span>Could not load recent games: {matchesError}</span>
                <button type="button" className="btn btn-sm" aria-label="Retry recent games" onClick={() => setReloadNonce((n) => n + 1)}>Retry</button>
              </div>
            ) : (
              <GameHistoryTable
                matches={completedRows}
                viewerUserId={user?.id}
                compact
                emptyText={user ? 'Play your first online or bot game to build your history.' : 'Sign in to view your synchronized game history.'}
              />
            )}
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
            <div className="category-rating-grid compact">
              {RATED_CATEGORIES.map(cat => <Link key={cat} to={`/ranks?category=${cat}`} className="category-rating-tile">
                <span className="tiny secondary">{CATEGORY_LABEL[cat]}</span>
                <strong>{user?.ratings?.[cat] ? Math.round(user.ratings[cat]!.rating).toLocaleString() : '—'}</strong>
              </Link>)}
            </div>
            <Link to="/ranks" className="btn btn-sm btn-block" style={{marginTop:8}}>Leaderboards</Link>
          </div>

          {!friendsLoading && !friendsError && (
          <div className="card card-tight">
            <div className="dash-rail-head">
              <span>Friends{user ? ` (${friends.length})` : ''}</span>
              <Link to="/friends" className="tiny">
                {incomingChallenges.length > 0 ? `${incomingChallenges.length} pending →` : 'Manage →'}
              </Link>
            </div>
            {user && friends.length > 0 ? (
              <div className="dash-friends-strip">
                {friends.slice(0, 6).map((f) => (
                  <Link key={f.id} to={`/profile/${f.id}`} className="dash-friend-item" title={f.username}>
                    <PlayerAvatar userId={f.id} avatarVersion={f.avatarVersion} displayName={f.displayName ?? f.username} size={36} />
                    <span className="tiny">{f.username}</span>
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
          )}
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
    </>
  );
};
