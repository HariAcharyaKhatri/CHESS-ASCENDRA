import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Chess } from 'chess.js';
import { io, type Socket } from 'socket.io-client';
import { ACTIVE_MATCH_KEY, API_BASE_URL, getStoredToken } from '../services/api';
import { useAuth } from '../services/authContext';
import { ChessBoard } from '../components/ChessBoard';

type TimeCat = 'bullet' | 'blitz' | 'rapid' | 'classical';

const PRESETS: Array<{ label: string; category: TimeCat; initialSeconds: number; incrementSeconds: number }> = [
  { label: '1+0', category: 'bullet', initialSeconds: 60, incrementSeconds: 0 },
  { label: '2+1', category: 'bullet', initialSeconds: 120, incrementSeconds: 1 },
  { label: '3+0', category: 'blitz', initialSeconds: 180, incrementSeconds: 0 },
  { label: '3+2', category: 'blitz', initialSeconds: 180, incrementSeconds: 2 },
  { label: '5+0', category: 'blitz', initialSeconds: 300, incrementSeconds: 0 },
  { label: '10+0', category: 'rapid', initialSeconds: 600, incrementSeconds: 0 },
  { label: '15+10', category: 'rapid', initialSeconds: 900, incrementSeconds: 10 },
  { label: '30+0', category: 'classical', initialSeconds: 1800, incrementSeconds: 0 },
];

function fmtClock(ms: number): string {
  const s = Math.max(0, Math.floor(ms / 1000));
  const m = Math.floor(s / 60);
  const rem = s % 60;
  return `${m}:${String(rem).padStart(2, '0')}`;
}

export const PlayOnlinePage: React.FC = () => {
  const { user } = useAuth();
  const [params] = useSearchParams();
  const socketRef = useRef<Socket | null>(null);
  const [connected, setConnected] = useState(false);
  const [status, setStatus] = useState<'idle' | 'queued' | 'playing' | 'ended'>('idle');
  const [selectedPreset, setSelectedPreset] = useState(PRESETS[4]);
  const [mode, setMode] = useState<'ranked' | 'casual'>('ranked');
  const [humanOnly, setHumanOnly] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [fallbackOffer, setFallbackOffer] = useState<any | null>(null);
  const [match, setMatch] = useState<any | null>(null);
  const [flipped, setFlipped] = useState(false);
  const [drawIncoming, setDrawIncoming] = useState(false);
  const [whiteMs, setWhiteMs] = useState(300000);
  const [blackMs, setBlackMs] = useState(300000);
  const [resignPrompt, setResignPrompt] = useState(false);
  const [aiMatchedNotice, setAiMatchedNotice] = useState<any | null>(null);

  const myColor: 'white' | 'black' = useMemo(() => {
    if (!match || !user) return 'white';
    return match.whiteUserId === user.id ? 'white' : 'black';
  }, [match, user]);

  useEffect(() => {
    const token = getStoredToken();
    if (!user || !token) return;
    const s = io(API_BASE_URL, {
      auth: { token },
      transports: ['websocket', 'polling'],
    });
    socketRef.current = s;

    const applyMatch = (payload: any, ended = false) => {
      const m = payload.match ?? payload;
      if (!m?.id) return;
      const merged = { ...m, participants: payload.participants ?? m.participants };
      setMatch(merged);
      setWhiteMs(m.whiteTimeMs ?? m.initialSeconds * 1000);
      setBlackMs(m.blackTimeMs ?? m.initialSeconds * 1000);
      setFallbackOffer(null);
      if (ended || m.status !== 'active') {
        setStatus('ended');
        setDrawIncoming(false);
        try { localStorage.removeItem(ACTIVE_MATCH_KEY); } catch {}
      } else {
        setStatus('playing');
        setFlipped(m.blackUserId === user.id);
        try { localStorage.setItem(ACTIVE_MATCH_KEY, m.id); } catch {}
      }
    };

    s.on('connect', () => {
      setConnected(true);
      const joinId = params.get('matchId') || (() => {
        try { return localStorage.getItem(ACTIVE_MATCH_KEY); } catch { return null; }
      })();
      if (joinId) {
        s.emit('match:join', { matchId: joinId });
      }
    });
    s.on('disconnect', () => setConnected(false));
    s.on('connect_error', (err) => setErrorMsg(`Realtime connection error: ${err.message}`));
    s.on('error', (err: any) => setErrorMsg(err?.message ?? 'Server rejected action.'));
    s.on('matchmaking:queued', () => {
      setStatus('queued');
      setFallbackOffer(null);
      setErrorMsg(null);
    });
    s.on('matchmaking:fallback_ready', (data) => setFallbackOffer(data));
    s.on('matchmaking:matched', (data) => applyMatch(data));
    s.on('matchmaking:ai_matched', (data) => {
      setStatus('idle');
      setAiMatchedNotice(data);
    });
    s.on('match:state', (data) => applyMatch(data));
    s.on('match:moved', (data) => applyMatch(data));
    s.on('match:ended', (data) => applyMatch(data, true));
    s.on('match:draw_offered', (data) => {
      if (data.by !== user.id) setDrawIncoming(true);
    });
    s.on('match:draw_declined', () => setDrawIncoming(false));

    return () => {
      s.disconnect();
      socketRef.current = null;
    };
  }, [user, params]);

  // Smooth local clock ticking for active timed match (server remains authoritative!).
  useEffect(() => {
    if (status !== 'playing' || !match || match.initialSeconds <= 0) return;
    const turn = (match.currentFen?.split(' ')[1] ?? 'w') as 'w' | 'b';
    const timer = setInterval(() => {
      if (turn === 'w') {
        setWhiteMs((prev) => {
          const next = Math.max(0, prev - 250);
          if (next === 0) socketRef.current?.emit('match:claim_timeout', { matchId: match.id });
          return next;
        });
      } else {
        setBlackMs((prev) => {
          const next = Math.max(0, prev - 250);
          if (next === 0) socketRef.current?.emit('match:claim_timeout', { matchId: match.id });
          return next;
        });
      }
    }, 250);
    return () => clearInterval(timer);
  }, [status, match]);

  const joinQueue = () => {
    setErrorMsg(null);
    setAiMatchedNotice(null);
    socketRef.current?.emit('matchmaking:join', {
      mode,
      timeCategory: selectedPreset.category,
      timeControlLabel: selectedPreset.label,
      initialSeconds: selectedPreset.initialSeconds,
      incrementSeconds: selectedPreset.incrementSeconds,
      humanOnly,
    });
  };

  const leaveQueue = () => {
    socketRef.current?.emit('matchmaking:leave');
    setStatus('idle');
    setFallbackOffer(null);
  };

  const handleMove = (from: string, to: string, promotion?: string) => {
    if (status !== 'playing' || !match) return;
    const uci = `${from}${to}${promotion ?? ''}`;
    socketRef.current?.emit('match:move', { matchId: match.id, uci });
  };

  const lastMove = useMemo(() => {
    const moves = match?.moves ?? [];
    if (moves.length === 0) return null;
    const uci = String(moves[moves.length - 1].uci ?? '');
    if (uci.length < 4) return null;
    return { from: uci.slice(0, 2), to: uci.slice(2, 4) };
  }, [match]);

  if (!user) {
    return (
      <div className="card" style={{ maxWidth: 480, margin: '28px auto' }}>
        <h2 style={{ marginTop: 0 }}>Sign In Required for Online Multiplayer</h2>
        <p className="muted small">Cross-platform ranked & casual games share your existing Chess Ascendra account.</p>
        <div style={{ display: 'flex', gap: 8 }}>
          <Link to="/login" className="btn btn-primary">Sign In</Link>
          <Link to="/register" className="btn">Create Account</Link>
        </div>
      </div>
    );
  }

  const pWhite = match?.participants?.white ?? { displayName: 'White', rating: '', countryFlag: '🏳️' };
  const pBlack = match?.participants?.black ?? { displayName: 'Black', rating: '', countryFlag: '🏳️' };
  const topPlayer = flipped ? pWhite : pBlack;
  const botPlayer = flipped ? pBlack : pWhite;
  const topMs = flipped ? whiteMs : blackMs;
  const botMs = flipped ? blackMs : whiteMs;
  const fen = match?.currentFen || new Chess().fen();
  const turn = fen.split(' ')[1] === 'b' ? 'black' : 'white';
  const myTurn = status === 'playing' && turn === myColor;

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Play Online</h1>
          <div className="muted small">Cross-platform Android ↔ Web multiplayer · Authoritative server clocks & rules · Zero engine hints during active play.</div>
        </div>
        <span className={`badge ${connected ? 'badge-ai' : 'badge-danger'}`}>
          {connected ? 'Socket Connected' : 'Connecting…'}
        </span>
      </div>

      {errorMsg && <div className="notice notice-error" style={{ marginBottom: 12 }}>{errorMsg}</div>}
      {aiMatchedNotice && (
        <div className="notice" style={{ marginBottom: 12 }}>
          AI fallback assigned: <strong>{aiMatchedNotice.aiOpponent?.displayName}</strong>{' '}
          <span className="badge badge-ai">AI</span> ({Math.round(aiMatchedNotice.aiOpponent?.rating ?? 1200)}).{' '}
          <Link to={`/computer?aiId=${aiMatchedNotice.aiOpponent?.id}&tc=${encodeURIComponent(aiMatchedNotice.timeControlLabel)}`}>
            Launch AI Game Now →
          </Link>
        </div>
      )}

      {status === 'idle' || status === 'queued' ? (
        <div className="grid grid-2">
          <div className="card">
            <h3 style={{ marginTop: 0 }}>Time Control</h3>
            <div className="chip-row" style={{ marginBottom: 14 }}>
              {PRESETS.map((p) => (
                <button
                  key={p.label}
                  className={`chip ${selectedPreset.label === p.label ? 'active' : ''}`}
                  onClick={() => setSelectedPreset(p)}
                  disabled={status === 'queued'}
                >
                  {p.label} <span className="muted">({p.category})</span>
                </button>
              ))}
            </div>
            <div className="chip-row" style={{ marginBottom: 14 }}>
              <button className={`chip ${mode === 'ranked' ? 'active' : ''}`} onClick={() => setMode('ranked')} disabled={status === 'queued'}>Ranked</button>
              <button className={`chip ${mode === 'casual' ? 'active' : ''}`} onClick={() => setMode('casual')} disabled={status === 'queued'}>Casual</button>
              <button className={`chip ${humanOnly ? 'active' : ''}`} onClick={() => setHumanOnly(!humanOnly)} disabled={status === 'queued'}>
                {humanOnly ? 'Human Only: ON' : 'Human-First + AI Offer'}
              </button>
            </div>
            <div style={{ display: 'flex', gap: 8 }}>
              {status === 'idle' ? (
                <button className="btn btn-primary" disabled={!connected} onClick={joinQueue}>Find Opponent</button>
              ) : (
                <button className="btn btn-danger" onClick={leaveQueue}>Cancel Search</button>
              )}
              <Link to="/rooms" className="btn">Private Room</Link>
              <Link to="/friends" className="btn">Challenge Friend</Link>
            </div>
            <p className="muted small" style={{ marginBottom: 0, marginTop: 10 }}>
              Human-first thresholds: Bullet 5s · Blitz 10s · Rapid 15s · Classical 30s. A human opponent is never silently replaced with an AI during a game.
            </p>
          </div>

          <div className="card">
            <h3 style={{ marginTop: 0 }}>Matchmaking Status</h3>
            {status === 'idle' ? (
              <p className="muted small">Ready to pair across Android and Web clients. Any active match you refresh out of will automatically reconnect here.</p>
            ) : (
              <div>
                <p><strong>Searching for a {selectedPreset.label} {mode} opponent…</strong></p>
                {fallbackOffer && (
                  <div className="card-elevated" style={{ marginTop: 10 }}>
                    <div className="small muted">No human matched after {fallbackOffer.waitSeconds}s (range ±{fallbackOffer.searchRange}).</div>
                    <div style={{ margin: '6px 0', fontWeight: 800 }}>
                      {fallbackOffer.aiOpponent?.countryFlag} {fallbackOffer.aiOpponent?.displayName}{' '}
                      <span className="badge badge-ai">AI</span> ({Math.round(fallbackOffer.aiOpponent?.rating ?? 1200)})
                    </div>
                    <div style={{ display: 'flex', gap: 8, marginTop: 8 }}>
                      <button className="btn btn-primary btn-sm" onClick={() => socketRef.current?.emit('matchmaking:accept_ai', { aiIdentityId: fallbackOffer.aiOpponent?.id })}>
                        Play AI Opponent
                      </button>
                      <button className="btn btn-sm" onClick={() => setFallbackOffer(null)}>Keep Waiting</button>
                      <button className="btn btn-danger btn-sm" onClick={leaveQueue}>Cancel</button>
                    </div>
                  </div>
                )}
              </div>
            )}
          </div>
        </div>
      ) : (
        <div className="board-layout">
          <div className="board-col">
            <div className="player-bar">
              <div>
                <strong>{topPlayer.countryFlag} {topPlayer.displayName}</strong>{' '}
                {topPlayer.rating && <span className="muted small">({Math.round(topPlayer.rating)})</span>}
              </div>
              <div className={`player-clock ${((flipped ? 'white' : 'black') === turn && status === 'playing') ? 'active' : ''} ${topMs < 20000 ? 'low' : ''}`}>
                {fmtClock(topMs)}
              </div>
            </div>

            <ChessBoard
              fen={fen}
              flipped={flipped}
              interactive={myTurn}
              lastMove={lastMove}
              onMove={handleMove}
            />

            <div className="player-bar">
              <div>
                <strong>{botPlayer.countryFlag} {botPlayer.displayName}</strong>{' '}
                {botPlayer.rating && <span className="muted small">({Math.round(botPlayer.rating)})</span>}
              </div>
              <div className={`player-clock ${((flipped ? 'black' : 'white') === turn && status === 'playing') ? 'active' : ''} ${botMs < 20000 ? 'low' : ''}`}>
                {fmtClock(botMs)}
              </div>
            </div>
          </div>

          <div className="card">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 10 }}>
              <strong>{match?.timeControlLabel} · {match?.mode?.replace('_', ' ')}</strong>
              <button className="btn btn-sm" onClick={() => setFlipped(!flipped)}>Flip</button>
            </div>

            {status === 'ended' && (
              <div className="notice notice-ok" style={{ marginBottom: 12 }}>
                <strong>Game Ended:</strong> {match?.outcome?.replace('_', ' ')} ({match?.terminationReason})
                <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, marginTop: 8 }}>
                  <Link to={`/review?matchId=${match?.id}`} className="btn btn-primary btn-sm">Game Review</Link>
                  <button
                    className="btn btn-sm"
                    onClick={() => navigator.clipboard?.writeText(match?.pgn ?? '')}
                  >
                    Copy PGN
                  </button>
                  <button className="btn btn-sm" onClick={() => { setStatus('idle'); setMatch(null); }}>New Game</button>
                </div>
              </div>
            )}

            {drawIncoming && status === 'playing' && (
              <div className="notice" style={{ marginBottom: 10 }}>
                Opponent offered a draw.
                <div style={{ display: 'flex', gap: 8, marginTop: 6 }}>
                  <button className="btn btn-primary btn-sm" onClick={() => socketRef.current?.emit('match:accept_draw', { matchId: match.id })}>Accept</button>
                  <button className="btn btn-sm" onClick={() => { socketRef.current?.emit('match:decline_draw', { matchId: match.id }); setDrawIncoming(false); }}>Decline</button>
                </div>
              </div>
            )}

            <div className="move-strip" style={{ marginBottom: 12 }}>
              {Array.from({ length: Math.ceil((match?.moves?.length ?? 0) / 2) }).map((_, i) => (
                <React.Fragment key={i}>
                  <div className="muted">{i + 1}.</div>
                  <div className="move-cell">{match.moves[i * 2]?.san ?? ''}</div>
                  <div className="move-cell">{match.moves[i * 2 + 1]?.san ?? ''}</div>
                </React.Fragment>
              ))}
            </div>

            {status === 'playing' && (
              <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8 }}>
                <button className="btn btn-sm" onClick={() => socketRef.current?.emit('match:offer_draw', { matchId: match.id })}>Offer Draw</button>
                <button className="btn btn-danger btn-sm" onClick={() => setResignPrompt(true)}>Resign</button>
              </div>
            )}
          </div>
        </div>
      )}

      {resignPrompt && (
        <div className="modal-backdrop" onClick={() => setResignPrompt(false)}>
          <div className="modal-card" onClick={(e) => e.stopPropagation()}>
            <h3 style={{ marginTop: 0 }}>Confirm Resignation</h3>
            <p className="muted small">Are you sure you want to resign this match? This ends the game immediately.</p>
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8 }}>
              <button className="btn" onClick={() => setResignPrompt(false)}>Cancel</button>
              <button
                className="btn btn-danger"
                onClick={() => {
                  socketRef.current?.emit('match:resign', { matchId: match.id });
                  setResignPrompt(false);
                }}
              >
                Resign Match
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};
