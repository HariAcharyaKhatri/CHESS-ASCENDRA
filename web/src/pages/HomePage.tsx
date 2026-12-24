import React, { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';

export const HomePage: React.FC = () => {
  const { user } = useAuth();
  const [health, setHealth] = useState<{ status: string; persistence: string; realtime: string; botsCount: number } | null>(null);
  const [healthErr, setHealthErr] = useState(false);

  useEffect(() => {
    apiRequest('/api/v1/health', { auth: false })
      .then((d) => setHealth(d))
      .catch(() => setHealthErr(true));
  }, []);

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>CHESS ASCENDRA</h1>
          <div className="muted small">Defeat. Unlock. Ascend. · Cross-platform competitive chess, 27 campaign kings, 220 AI opponents & Stockfish WASM review.</div>
        </div>
        <span className={`badge ${health?.status === 'ok' ? 'badge-ai' : healthErr ? 'badge-danger' : ''}`}>
          {health?.status === 'ok' ? 'Backend Online' : healthErr ? 'Backend Waking / Offline' : 'Checking server…'}
        </span>
      </div>

      {user ? (
        <div className="grid grid-4" style={{ marginBottom: 16 }}>
          <div className="card">
            <div className="muted small">Player</div>
            <div style={{ fontWeight: 800, fontSize: '1.1rem' }}>
              {user.profile.countryFlag} {user.profile.displayName}
            </div>
            <div className="muted small">@{user.username} · Lv {user.profile.playerLevel}</div>
          </div>
          <div className="card">
            <div className="muted small">Blitz / Rapid</div>
            <div style={{ fontWeight: 800, fontSize: '1.15rem' }}>
              {Math.round(user.ratings.blitz.rating)} / {Math.round(user.ratings.rapid.rating)}
            </div>
            <div className="muted small">Bullet {Math.round(user.ratings.bullet.rating)} · Classical {Math.round(user.ratings.classical.rating)}</div>
          </div>
          <div className="card">
            <div className="muted small">Progression</div>
            <div style={{ fontWeight: 800, fontSize: '1.15rem' }}>{user.profile.totalXp} XP · {user.profile.apBalance} AP</div>
            <div className="muted small">{user.ownedArmyIds.length}/27 armies unlocked</div>
          </div>
          <div className="card">
            <div className="muted small">Ranked Games</div>
            <div style={{ fontWeight: 800, fontSize: '1.15rem' }}>{user.onlineProgression.verifiedRankedGames}</div>
            <div className="muted small">{user.onlineProgression.verifiedRankedWins} verified wins</div>
          </div>
        </div>
      ) : (
        <div className="card" style={{ marginBottom: 16, display: 'flex', flexWrap: 'wrap', gap: 12, alignItems: 'center', justifyContent: 'space-between' }}>
          <div>
            <div style={{ fontWeight: 800, fontSize: '1.08rem' }}>One Account Across Android & Web</div>
            <div className="muted small">Sign in with your existing Chess Ascendra account or create one to play cross-platform ranked games, save PGNs, and sync leaderboards.</div>
          </div>
          <div style={{ display: 'flex', gap: 8 }}>
            <Link to="/login" className="btn">Sign In</Link>
            <Link to="/register" className="btn btn-primary">Create Account</Link>
          </div>
        </div>
      )}

      <div className="grid grid-3">
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Play Online</h3>
          <p className="muted small">Real-time Bullet, Blitz, Rapid & Classical multiplayer synced with Android. Human-first matchmaking with optional AI fallback.</p>
          <Link to="/play" className="btn btn-primary btn-sm">Find Match</Link>
        </div>
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Play Computer</h3>
          <p className="muted small">Challenge 220 fictional online AI opponents (plus 5-bot pilot filter) powered locally in your browser by Stockfish WASM.</p>
          <Link to="/computer" className="btn btn-sm">Choose Opponent</Link>
        </div>
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Game Review (Web)</h3>
          <p className="muted small">Advanced browser-only Stockfish analysis: PGN/FEN import, eval graph, WDL, ECO openings, Chess.com/Lichess imports & shared cache.</p>
          <Link to="/review" className="btn btn-sm">Open Review</Link>
        </div>
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Analysis Board</h3>
          <p className="muted small">Interactive board with MultiPV variations, best-move arrows, and live WDL. Strictly disabled during active competitive games.</p>
          <Link to="/analysis" className="btn btn-sm">Analyze</Link>
        </div>
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Leaderboards</h3>
          <p className="muted small">Separate Humans (default), AI (220 bots), and All Players rankings with tied ranks, country filters, and AI badges.</p>
          <Link to="/ranks" className="btn btn-sm">View Ranks</Link>
        </div>
        <div className="card">
          <h3 style={{ marginTop: 0 }}>Android App Download</h3>
          <p className="muted small">Install the production-signed Android APK with all 27 fantasy armies, custom sounds, and Hands-Free Voice Chess.</p>
          <Link to="/download" className="btn btn-sm">Download APK</Link>
        </div>
      </div>

      <div className="card" style={{ marginTop: 16 }}>
        <div style={{ display: 'flex', flexWrap: 'wrap', justifyContent: 'space-between', gap: 10, alignItems: 'center' }}>
          <div className="small muted">
            <strong>Transparency:</strong> Ads are disabled (<code>advertisementsEnabled = false</code>) and core Game Review is free. AI opponents are clearly marked as fictional identities.
          </div>
          <div style={{ display: 'flex', gap: 12 }} className="small">
            <Link to="/legal/terms_of_service">Terms</Link>
            <Link to="/legal/privacy_policy">Privacy</Link>
            <Link to="/legal/fair_play_policy">Fair Play</Link>
            <Link to="/legal/ai_opponent_policy">AI Policy</Link>
            <Link to="/legal/open_source_licenses">Licenses</Link>
          </div>
        </div>
      </div>
    </div>
  );
};
