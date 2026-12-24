import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Chess } from 'chess.js';
import { io, type Socket } from 'socket.io-client';
import { ChevronDown, Cpu, Flag, Handshake, RotateCw, SlidersHorizontal, Swords, Users } from 'lucide-react';
import { ACTIVE_MATCH_KEY, API_BASE_URL, getStoredToken } from '../services/api';
import { useAuth } from '../services/authContext';
import { soundService } from '../services/soundService';
import { ChessBoard, computeCapturedMaterial, pieceUrl } from '../components/ChessBoard';
import { PostGameResultModal } from '../components/PostGameResultModal';

type TimeCat = 'bullet' | 'blitz' | 'rapid' | 'classical';

interface TimePreset {
  label: string;
  category: TimeCat;
  initialSeconds: number;
  incrementSeconds: number;
}

const PRESETS: TimePreset[] = [
  { label: '1+0', category: 'bullet', initialSeconds: 60, incrementSeconds: 0 },
  { label: '1+1', category: 'bullet', initialSeconds: 60, incrementSeconds: 1 },
  { label: '2+1', category: 'bullet', initialSeconds: 120, incrementSeconds: 1 },
  { label: '3+0', category: 'blitz', initialSeconds: 180, incrementSeconds: 0 },
  { label: '3+2', category: 'blitz', initialSeconds: 180, incrementSeconds: 2 },
  { label: '5+0', category: 'blitz', initialSeconds: 300, incrementSeconds: 0 },
  { label: '5+5', category: 'blitz', initialSeconds: 300, incrementSeconds: 5 },
  { label: '10+0', category: 'rapid', initialSeconds: 600, incrementSeconds: 0 },
  { label: '15+10', category: 'rapid', initialSeconds: 900, incrementSeconds: 10 },
  { label: '30+0', category: 'classical', initialSeconds: 1800, incrementSeconds: 0 },
  { label: '60+0', category: 'classical', initialSeconds: 3600, incrementSeconds: 0 },
];

const START_FEN = new Chess().fen();

function fmtClock(ms: number): string {
  const s = Math.max(0, Math.floor(ms / 1000));
  const m = Math.floor(s / 60);
  const rem = s % 60;
  return `${m}:${String(rem).padStart(2, '0')}`;
}

function catForSeconds(sec: number): TimeCat {
  return sec <= 120 ? 'bullet' : sec <= 300 ? 'blitz' : sec <= 900 ? 'rapid' : 'classical';
}

export const PlayOnlinePage: React.FC = () => {
  const { user, refreshUser } = useAuth();
  const [params] = useSearchParams();
  const socketRef = useRef<Socket | null>(null);
  const prevPlyRef = useRef<number>(0);

  const [connected, setConnected] = useState(false);
  const [status, setStatus] = useState<'idle' | 'queued' | 'playing' | 'ended'>('idle');
  const [selectedPreset, setSelectedPreset] = useState<TimePreset>(PRESETS[8]); // 15+10 Rapid default (matches mockup!)
  const [showPicker, setShowPicker] = useState(false);
  const [showCustom, setShowCustom] = useState(false);
  const [customMin, setCustomMin] = useState(10);
  const [customInc, setCustomInc] = useState(5);
  const [mode, setMode] = useState<'ranked' | 'casual'>('ranked');
  const [humanOnly, setHumanOnly] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [fallbackOffer, setFallbackOffer] = useState<any | null>(null);
  const [match, setMatch] = useState<any | null>(null);
  const [flipped, setFlipped] = useState(false);
  const [drawIncoming, setDrawIncoming] = useState(false);
  const [drawSent, setDrawSent] = useState(false);
  const [whiteMs, setWhiteMs] = useState(900_000);
  const [blackMs, setBlackMs] = useState(900_000);
  const [resignPrompt, setResignPrompt] = useState(false);
  const [resultOpen, setResultOpen] = useState(false);
  const [premove, setPremove] = useState<{ from: string; to: string } | null>(null);
  const [aiMatchedNotice, setAiMatchedNotice] = useState<any | null>(null);
  const [authPrompt, setAuthPrompt] = useState(false);

  const myColor: 'white' | 'black' = useMemo(() => {
    if (!match || !user) return 'white';
    return match.whiteUserId === user.id ? 'white' : 'black';
  }, [match, user]);

  useEffect(() => {
    const token = getStoredToken();
    if (!user || !token) return;
    const s = io(API_BASE_URL, { auth: { token }, transports: ['websocket', 'polling'] });
    socketRef.current = s;

    const applyMatch = (payload: any, ended = false) => {
      const m = payload.match ?? payload;
      if (!m?.id) return;
      const merged = { ...m, participants: payload.participants ?? m.participants };
      const plyCount = (m.moves ?? []).length;
      if (plyCount > prevPlyRef.current) {
        const lastSan = String(m.moves[plyCount - 1]?.san ?? '');
        if (lastSan.includes('#') || ended) soundService.playGameEnd();
        else if (lastSan.includes('+')) soundService.playCheck();
        else if (lastSan.includes('O-O')) soundService.playCastle();
        else if (lastSan.includes('x')) soundService.playCapture();
        else soundService.playMove();
        prevPlyRef.current = plyCount;
        setDrawSent(false);
      }
      setMatch(merged);
      setWhiteMs(m.whiteTimeMs ?? m.initialSeconds * 1000);
      setBlackMs(m.blackTimeMs ?? m.initialSeconds * 1000);
      setFallbackOffer(null);
      if (ended || m.status !== 'active') {
        setStatus('ended');
        setDrawIncoming(false);
        setPremove(null);
        setResultOpen(true);
        soundService.playGameEnd();
        try { localStorage.removeItem(ACTIVE_MATCH_KEY); } catch {}
        void refreshUser();
      } else {
        setStatus('playing');
        setFlipped(m.blackUserId === user.id);
        try { localStorage.setItem(ACTIVE_MATCH_KEY, m.id); } catch {}
      }
    };

    s.on('connect', () => {
      setConnected(true);
      setErrorMsg(null);
      const joinId = params.get('matchId') || (() => {
        try { return localStorage.getItem(ACTIVE_MATCH_KEY); } catch { return null; }
      })();
      if (joinId) s.emit('match:join', { matchId: joinId });
    });
    s.on('disconnect', () => setConnected(false));
    s.on('connect_error', (err) => setErrorMsg(`Connection error: ${err.message}`));
    s.on('error', (err: any) => setErrorMsg(err?.message ?? 'Action rejected by server.'));
    s.on('matchmaking:queued', () => { setStatus('queued'); setFallbackOffer(null); setErrorMsg(null); });
    s.on('matchmaking:fallback_ready', (data) => setFallbackOffer(data));
    s.on('matchmaking:matched', (data) => { prevPlyRef.current = 0; applyMatch(data); });
    s.on('matchmaking:ai_matched', (data) => { setStatus('idle'); setAiMatchedNotice(data); });
    s.on('match:state', (data) => { prevPlyRef.current = (data.moves ?? []).length; applyMatch(data); });
    s.on('match:moved', (data) => applyMatch(data));
    s.on('match:ended', (data) => applyMatch(data, true));
    s.on('match:draw_offered', (data) => { if (data.by !== user.id) setDrawIncoming(true); });
    s.on('match:draw_declined', () => { setDrawIncoming(false); setDrawSent(false); });

    return () => {
      s.removeAllListeners();
      s.disconnect();
      socketRef.current = null;
    };
  }, [user, params, refreshUser]);

  // Execute queued premove if it becomes my turn and the move is legal.
  useEffect(() => {
    if (status !== 'playing' || !match || !premove) return;
    const fen = match.currentFen || START_FEN;
    const turn = fen.split(' ')[1] === 'b' ? 'black' : 'white';
    if (turn !== myColor) return;
    try {
      const g = new Chess(fen);
      const mv = g.move({ from: premove.from, to: premove.to, promotion: 'q' });
      if (mv) {
        socketRef.current?.emit('match:move', { matchId: match.id, uci: `${mv.from}${mv.to}${mv.promotion ?? ''}` });
      }
    } catch {}
    setPremove(null);
  }, [status, match, premove, myColor]);

  // Authoritative-synced ticking clock (flags via match:claim_timeout).
  useEffect(() => {
    if (status !== 'playing' || !match || match.initialSeconds <= 0) return;
    const turn = (match.currentFen?.split(' ')[1] ?? 'w') as 'w' | 'b';
    const timer = setInterval(() => {
      if (turn === 'w') {
        setWhiteMs((prev) => {
          const next = Math.max(0, prev - 250);
          if (next === 0 && prev > 0) socketRef.current?.emit('match:claim_timeout', { matchId: match.id });
          return next;
        });
      } else {
        setBlackMs((prev) => {
          const next = Math.max(0, prev - 250);
          if (next === 0 && prev > 0) socketRef.current?.emit('match:claim_timeout', { matchId: match.id });
          return next;
        });
      }
    }, 250);
    return () => clearInterval(timer);
  }, [status, match]);

  const joinQueue = () => {
    if (!user) { setAuthPrompt(true); return; }
    setErrorMsg(null);
    setAiMatchedNotice(null);
    setShowPicker(false);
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
    socketRef.current?.emit('match:move', { matchId: match.id, uci: `${from}${to}${promotion ?? ''}` });
  };

  const fen = match?.currentFen || START_FEN;
  const turn = fen.split(' ')[1] === 'b' ? 'black' : 'white';
  const myTurn = status === 'playing' && turn === myColor;
  const mat = useMemo(() => computeCapturedMaterial(fen), [fen]);
  const lastMove = useMemo(() => {
    const moves = match?.moves ?? [];
    if (!moves.length) return null;
    const u = String(moves[moves.length - 1].uci ?? '');
    return u.length >= 4 ? { from: u.slice(0, 2), to: u.slice(2, 4) } : null;
  }, [match]);

  const pWhite = match?.participants?.white ?? {
    displayName: status === 'idle' ? (user?.profile.displayName ?? 'Your profile') : 'White',
    rating: user?.ratings?.[selectedPreset.category]?.rating ?? 1200,
    countryFlag: user?.profile.countryFlag ?? '',
  };
  const pBlack = match?.participants?.black ?? {
    displayName: 'Opponent',
    rating: status === 'idle' ? 1600 : '',
    countryFlag: '',
  };
  const topSide = flipped ? 'white' : 'black';
  const botSide = flipped ? 'black' : 'white';
  const topPlayer = topSide === 'white' ? pWhite : pBlack;
  const botPlayer = botSide === 'white' ? pWhite : pBlack;
  const topMs = status === 'idle' ? selectedPreset.initialSeconds * 1000 : (topSide === 'white' ? whiteMs : blackMs);
  const botMs = status === 'idle' ? selectedPreset.initialSeconds * 1000 : (botSide === 'white' ? whiteMs : blackMs);
  const topCaps = topSide === 'white' ? mat.whiteCaptured : mat.blackCaptured;
  const botCaps = botSide === 'white' ? mat.whiteCaptured : mat.blackCaptured;
  const topAdv = topSide === 'white' ? mat.whiteAdv : mat.blackAdv;
  const botAdv = botSide === 'white' ? mat.whiteAdv : mat.blackAdv;

  const outcomeTitle = useMemo(() => {
    if (!match || match.status === 'active') return '';
    if (match.outcome === 'draw') return 'Draw';
    const won = (match.outcome === 'white_win' && myColor === 'white') || (match.outcome === 'black_win' && myColor === 'black');
    return won ? 'Victory!' : 'Defeat';
  }, [match, myColor]);

  const scoreLabel = match?.outcome === 'white_win' ? '1 – 0' : match?.outcome === 'black_win' ? '0 – 1' : '½ – ½';

  return (
    <div>
      {errorMsg && <div className="notice notice-error" style={{ marginBottom: 12 }}>{errorMsg}</div>}
      {aiMatchedNotice && (
        <div className="notice" style={{ marginBottom: 12 }}>
          AI fallback ready: <strong>{aiMatchedNotice.aiOpponent?.displayName}</strong> <span className="badge badge-ai">AI</span> ({Math.round(aiMatchedNotice.aiOpponent?.rating ?? 1200)}).{' '}
          <Link to={`/computer?aiId=${aiMatchedNotice.aiOpponent?.id}`}>Launch AI Game →</Link>
        </div>
      )}

      <div className="play-layout">
        {/* Left/Center: Chessboard & Player Bars */}
        <div className="board-col">
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
            <h1 style={{ margin: 0, fontSize: '1.3rem', fontWeight: 800 }}>Play Chess</h1>
            <span className={`badge ${connected ? 'badge-ok' : ''}`}>
              {user ? (connected ? 'Online' : 'Reconnecting…') : 'Guest Preview'}
            </span>
          </div>

          <div className="player-bar">
            <div className="player-meta">
              <div className="player-avatar">{topPlayer.countryFlag || '♟'}</div>
              <div style={{ minWidth: 0 }}>
                <div className="player-name">
                  {topPlayer.displayName} {topPlayer.rating ? <span className="muted" style={{ fontWeight: 600 }}>· {Math.round(topPlayer.rating)}</span> : null}
                </div>
                <div className="captured-row">
                  {topCaps.map((p, i) => <img key={i} src={pieceUrl(topSide === 'white' ? 'b' : 'w', p)} alt={p} />)}
                  {topAdv > 0 && <span style={{ marginLeft: 3, fontWeight: 700 }}>+{topAdv}</span>}
                </div>
              </div>
            </div>
            <div className={`player-clock ${status === 'playing' && turn === topSide ? 'active' : ''} ${status === 'playing' && topMs < 20000 ? 'low' : ''}`}>
              {fmtClock(topMs)}
            </div>
          </div>

          <ChessBoard
            fen={fen}
            flipped={flipped}
            interactive={myTurn}
            allowPremove={status === 'playing' && !myTurn}
            premove={premove}
            lastMove={lastMove}
            onMove={handleMove}
            onPremove={(f, t) => setPremove({ from: f, to: t })}
          />

          <div className="player-bar">
            <div className="player-meta">
              <div className="player-avatar me">{botPlayer.countryFlag || '♙'}</div>
              <div style={{ minWidth: 0 }}>
                <div className="player-name">
                  {botPlayer.displayName} {botPlayer.rating ? <span className="muted" style={{ fontWeight: 600 }}>· {Math.round(botPlayer.rating)}</span> : null}
                </div>
                <div className="captured-row">
                  {botCaps.map((p, i) => <img key={i} src={pieceUrl(botSide === 'white' ? 'b' : 'w', p)} alt={p} />)}
                  {botAdv > 0 && <span style={{ marginLeft: 3, fontWeight: 700 }}>+{botAdv}</span>}
                </div>
              </div>
            </div>
            <div className={`player-clock ${status === 'idle' || (status === 'playing' && turn === botSide) ? 'active' : ''} ${status === 'playing' && botMs < 20000 ? 'low' : ''}`}>
              {fmtClock(botMs)}
            </div>
          </div>
        </div>

        {/* Right: New Game Panel (idle/queued) OR Active Match Controls */}
        {status === 'idle' || status === 'queued' ? (
          <div className="side-panel">
            <div style={{ fontSize: '1.25rem', fontWeight: 800, textAlign: 'center', marginBottom: 4 }}>New Game</div>

            <button
              className="btn btn-block"
              style={{ justifyContent: 'space-between', minHeight: 44, background: 'var(--elevated)' }}
              onClick={() => setShowPicker(!showPicker)}
              disabled={status === 'queued'}
            >
              <span>{selectedPreset.label} {selectedPreset.category[0].toUpperCase() + selectedPreset.category.slice(1)}</span>
              <ChevronDown size={16} />
            </button>

            {showPicker && (
              <div className="card-elevated" style={{ padding: 10 }}>
                {(['bullet', 'blitz', 'rapid', 'classical'] as const).map((cat) => (
                  <div key={cat} style={{ marginBottom: 8 }}>
                    <div className="tiny muted" style={{ fontWeight: 700, textTransform: 'uppercase', marginBottom: 4 }}>{cat}</div>
                    <div className="chip-row">
                      {PRESETS.filter((p) => p.category === cat).map((p) => (
                        <button
                          key={p.label}
                          className={`chip ${selectedPreset.label === p.label ? 'active' : ''}`}
                          onClick={() => { setSelectedPreset(p); setShowPicker(false); }}
                        >
                          {p.label}
                        </button>
                      ))}
                    </div>
                  </div>
                ))}
              </div>
            )}

            <div className="tabs" style={{ width: '100%', display: 'grid', gridTemplateColumns: '1fr 1fr' }}>
              <button className={`tab ${mode === 'ranked' ? 'active' : ''}`} onClick={() => setMode('ranked')} disabled={status === 'queued'}>Ranked</button>
              <button className={`tab ${mode === 'casual' ? 'active' : ''}`} onClick={() => setMode('casual')} disabled={status === 'queued'}>Casual</button>
            </div>

            {status === 'idle' ? (
              <button className="btn btn-primary btn-lg btn-block" onClick={joinQueue}>
                <Swords size={18} /> Play
              </button>
            ) : (
              <div className="card-elevated">
                <div style={{ fontWeight: 700, textAlign: 'center', marginBottom: 6 }}>
                  Searching {selectedPreset.label} ({mode})…
                </div>
                {fallbackOffer && (
                  <div style={{ marginTop: 8, paddingTop: 8, borderTop: '1px solid var(--border-subtle)' }}>
                    <div className="tiny muted">No human matched after {fallbackOffer.waitSeconds}s.</div>
                    <div className="small" style={{ fontWeight: 700, margin: '4px 0 8px' }}>
                      {fallbackOffer.aiOpponent?.countryFlag} {fallbackOffer.aiOpponent?.displayName}{' '}
                      <span className="badge badge-ai">AI</span> ({Math.round(fallbackOffer.aiOpponent?.rating ?? 1200)})
                    </div>
                    <button className="btn btn-primary btn-sm btn-block" onClick={() => socketRef.current?.emit('matchmaking:accept_ai', { aiIdentityId: fallbackOffer.aiOpponent?.id })}>
                      Play AI Opponent
                    </button>
                  </div>
                )}
                <button className="btn btn-danger btn-sm btn-block" style={{ marginTop: 8 }} onClick={leaveQueue}>Cancel Search</button>
              </div>
            )}

            <Link to="/rooms" className="btn btn-block"><Users size={16} /> Play a Friend</Link>
            <Link to="/computer" className="btn btn-block"><Cpu size={16} /> Play Computer</Link>
            <button className="btn btn-block" onClick={() => setShowCustom(!showCustom)}>
              <SlidersHorizontal size={16} /> Custom Game
            </button>

            {showCustom && (
              <div className="card-elevated grid" style={{ gap: 8 }}>
                <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
                  <div>
                    <label className="label">Minutes</label>
                    <input className="input" type="number" min={1} max={120} value={customMin} onChange={(e) => setCustomMin(Math.max(1, Number(e.target.value)))} />
                  </div>
                  <div>
                    <label className="label">Increment (s)</label>
                    <input className="input" type="number" min={0} max={120} value={customInc} onChange={(e) => setCustomInc(Math.max(0, Number(e.target.value)))} />
                  </div>
                </div>
                <label className="tiny secondary" style={{ display: 'flex', gap: 6, alignItems: 'center', cursor: 'pointer' }}>
                  <input type="checkbox" checked={humanOnly} onChange={(e) => setHumanOnly(e.target.checked)} />
                  Human-only queue (disable AI fallback offer)
                </label>
                <button
                  className="btn btn-primary btn-sm"
                  onClick={() => {
                    const sec = customMin * 60;
                    setSelectedPreset({ label: `${customMin}+${customInc}`, category: catForSeconds(sec), initialSeconds: sec, incrementSeconds: customInc });
                    setShowCustom(false);
                  }}
                >
                  Apply Custom Control
                </button>
              </div>
            )}

            <div className="tiny muted" style={{ textAlign: 'center', marginTop: 4 }}>
              Human-first: Bullet 5s · Blitz 10s · Rapid 15s · Classical 30s. Never swaps human for AI mid-game.
            </div>
          </div>
        ) : (
          <div className="side-panel">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <strong>{match?.timeControlLabel} · {match?.mode?.replace('_', ' ')}</strong>
              <button className="btn btn-sm btn-ghost" onClick={() => setFlipped(!flipped)} title="Flip board"><RotateCw size={15} /></button>
            </div>

            {status === 'ended' && (
              <button className="btn btn-primary btn-block" onClick={() => setResultOpen(true)}>
                View Result ({scoreLabel})
              </button>
            )}

            {premove && (
              <div className="notice tiny" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <span>Premove queued: {premove.from}→{premove.to}</span>
                <button className="btn btn-sm btn-ghost" onClick={() => setPremove(null)}>Clear</button>
              </div>
            )}

            {drawIncoming && status === 'playing' && (
              <div className="notice">
                Opponent offered a draw.
                <div style={{ display: 'flex', gap: 6, marginTop: 6 }}>
                  <button className="btn btn-primary btn-sm" onClick={() => socketRef.current?.emit('match:accept_draw', { matchId: match.id })}>Accept</button>
                  <button className="btn btn-sm" onClick={() => { socketRef.current?.emit('match:decline_draw', { matchId: match.id }); setDrawIncoming(false); }}>Decline</button>
                </div>
              </div>
            )}

            <div className="move-strip" style={{ minHeight: 160 }}>
              {Array.from({ length: Math.ceil((match?.moves?.length ?? 0) / 2) }).map((_, i) => (
                <React.Fragment key={i}>
                  <div className="muted">{i + 1}.</div>
                  <div className="move-cell">{match.moves[i * 2]?.san ?? ''}</div>
                  <div className="move-cell">{match.moves[i * 2 + 1]?.san ?? ''}</div>
                </React.Fragment>
              ))}
            </div>

            {status === 'playing' && (
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
                <button className="btn btn-sm" disabled={drawSent} onClick={() => { socketRef.current?.emit('match:offer_draw', { matchId: match.id }); setDrawSent(true); }}>
                  <Handshake size={15} /> {drawSent ? 'Draw Sent' : 'Draw'}
                </button>
                <button className="btn btn-danger btn-sm" onClick={() => setResignPrompt(true)}>
                  <Flag size={15} /> Resign
                </button>
              </div>
            )}
            {status === 'ended' && (
              <button className="btn btn-sm btn-block" onClick={() => { setStatus('idle'); setMatch(null); setResultOpen(false); }}>New Game</button>
            )}
          </div>
        )}
      </div>

      {authPrompt && (
        <div className="modal-backdrop" onClick={() => setAuthPrompt(false)}>
          <div className="modal-card" onClick={(e) => e.stopPropagation()}>
            <h3 style={{ marginTop: 0 }}>Sign In to Play Online</h3>
            <p className="secondary small">Online multiplayer shares your account, ratings, and PGN history across Android and Web.</p>
            <div style={{ display: 'flex', gap: 8, justifyContent: 'flex-end' }}>
              <button className="btn" onClick={() => setAuthPrompt(false)}>Cancel</button>
              <Link to="/register" className="btn">Create Account</Link>
              <Link to="/login" className="btn btn-primary">Sign In</Link>
            </div>
          </div>
        </div>
      )}

      {resignPrompt && (
        <div className="modal-backdrop" onClick={() => setResignPrompt(false)}>
          <div className="modal-card" onClick={(e) => e.stopPropagation()}>
            <h3 style={{ marginTop: 0 }}>Confirm Resignation</h3>
            <p className="secondary small">Are you sure you want to resign this match? This ends the game immediately.</p>
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8 }}>
              <button className="btn" onClick={() => setResignPrompt(false)}>Cancel</button>
              <button className="btn btn-danger" onClick={() => { socketRef.current?.emit('match:resign', { matchId: match.id }); setResignPrompt(false); }}>
                Resign Match
              </button>
            </div>
          </div>
        </div>
      )}

      <PostGameResultModal
        open={resultOpen && status === 'ended' && Boolean(match)}
        onClose={() => setResultOpen(false)}
        title={outcomeTitle}
        subtitle={`Ended by ${match?.terminationReason ?? 'completion'}`}
        scoreLabel={scoreLabel}
        whiteName={pWhite.displayName}
        blackName={pBlack.displayName}
        whiteRating={pWhite.rating ? String(Math.round(pWhite.rating)) : undefined}
        blackRating={pBlack.rating ? String(Math.round(pBlack.rating)) : undefined}
        ratingDelta={myColor === 'white' ? match?.ratingDeltaWhite : match?.ratingDeltaBlack}
        xpAwarded={myColor === 'white' ? match?.xpAwardedWhite : match?.xpAwardedBlack}
        apAwarded={myColor === 'white' ? match?.apAwardedWhite : match?.apAwardedBlack}
        opening={match?.openingName}
        moveCount={(match?.moves ?? []).length}
        durationLabel={match?.durationSeconds ? `${match.durationSeconds}s` : null}
        pgn={match?.pgn ?? ''}
        reviewHref={match?.id ? `/review?matchId=${match.id}` : undefined}
        analysisHref={match?.id ? `/analysis` : undefined}
        opponentProfileHref={myColor === 'white' ? (match?.blackUserId ? `/profile/${match.blackUserId}` : undefined) : (match?.whiteUserId ? `/profile/${match.whiteUserId}` : undefined)}
        onNewGame={() => { setStatus('idle'); setMatch(null); }}
      />
    </div>
  );
};
