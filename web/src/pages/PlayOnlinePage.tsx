import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { Chess } from 'chess.js';
import { ChevronDown, Flag, Handshake, RotateCw, SlidersHorizontal, Swords, Users } from 'lucide-react';
import { ACTIVE_MATCH_KEY, apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { useRealtime } from '../services/realtimeContext';
import { soundService } from '../services/soundService';
import { ChessBoard, computeCapturedMaterial, pieceUrl } from '../components/ChessBoard';
import { CountryFlag } from '../components/CountryFlag';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { PostGameResultModal } from '../components/PostGameResultModal';
import { StockfishWorkerClient } from '../engine/stockfishWorker';
import { scoreToCentipawns } from '../chess/accuracyCore.mjs';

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
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}
function catForSeconds(sec: number): TimeCat {
  return sec <= 120 ? 'bullet' : sec <= 300 ? 'blitz' : sec <= 900 ? 'rapid' : 'classical';
}

export const PlayOnlinePage: React.FC = () => {
  const { user, refreshUser } = useAuth();
  const {
    socket,
    connected,
    setIsInActiveGame,
    lastAbortedMatchId,
    clearLastAbortedMatchId,
  } = useRealtime();
  const [params] = useSearchParams();
  const nav = useNavigate();
  const sfRef = useRef<StockfishWorkerClient | null>(null);
  const prevPlyRef = useRef<number>(0);
  const readySentRef = useRef<string | null>(null);

  const initialPreset = useMemo(() => {
    const tcParam = params.get('tc');
    if (tcParam) {
      const hit = PRESETS.find((p) => p.label === tcParam);
      if (hit) return hit;
      const m = tcParam.match(/^(\d+)\+(\d+)$/);
      if (m) {
        const min = Math.max(1, Math.min(120, Number(m[1])));
        const inc = Math.max(0, Math.min(120, Number(m[2])));
        return { label: `${min}+${inc}`, category: catForSeconds(min * 60), initialSeconds: min * 60, incrementSeconds: inc };
      }
    }
    return PRESETS[8]; // 15+10 Rapid default
  }, [params]);

  const [status, setStatus] = useState<'idle' | 'queued' | 'waiting_ready' | 'playing_human' | 'playing_ai' | 'ended'>('idle');
  const [selectedPreset, setSelectedPreset] = useState<TimePreset>(initialPreset);
  const [showPicker, setShowPicker] = useState(false);
  const [showCustom, setShowCustom] = useState(false);
  const [customMin, setCustomMin] = useState(10);
  const [customInc, setCustomInc] = useState(5);
  const [mode, setMode] = useState<'ranked' | 'casual'>(params.get('mode') === 'casual' ? 'casual' : 'ranked');
  const [humanOnly, setHumanOnly] = useState(params.get('humanOnly') === '1');
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [infoMsg, setInfoMsg] = useState<string | null>(null);
  const [opponentDiscSeconds, setOpponentDiscSeconds] = useState<number | null>(null);
  const [match, setMatch] = useState<any | null>(null);
  const [aiGame, setAiGame] = useState<{
    opponent: any;
    color: 'white' | 'black';
    preset: TimePreset;
    chess: Chess;
    uciMoves: string[];
    sanMoves: string[];
    thinking: boolean;
    outcome: 'white_win' | 'black_win' | 'draw' | null;
    terminationReason: string | null;
    savedNote: string | null;
  } | null>(null);
  const [flipped, setFlipped] = useState(false);
  const [drawIncoming, setDrawIncoming] = useState(false);
  const [drawSent, setDrawSent] = useState(false);
  const [whiteMs, setWhiteMs] = useState(initialPreset.initialSeconds * 1000);
  const [blackMs, setBlackMs] = useState(initialPreset.initialSeconds * 1000);
  const [resignPrompt, setResignPrompt] = useState(false);
  const [resultOpen, setResultOpen] = useState(false);
  const [premove, setPremove] = useState<{ from: string; to: string } | null>(null);

  useEffect(() => { setSelectedPreset(initialPreset); }, [initialPreset]);
  useEffect(() => () => sfRef.current?.dispose(), []);

  const myColor: 'white' | 'black' = useMemo(() => {
    if (status === 'playing_ai' || (status === 'ended' && aiGame)) return aiGame?.color ?? 'white';
    if (!match || !user) return 'white';
    return match.whiteUserId === user.id ? 'white' : 'black';
  }, [status, aiGame, match, user]);

  // Helper: execute Stockfish 18 Lite human-like move for automatic AI fallback match
  const runAiTurn = async (opp: any, chessInst: Chess, ucis: string[], sans: string[], color: 'white' | 'black', preset: TimePreset) => {
    setAiGame((prev) => (prev ? { ...prev, thinking: true } : prev));
    try {
      if (!sfRef.current) sfRef.current = new StockfishWorkerClient('lite');
      const elo = opp.calibratedStrengthElo ?? 1200;
      const multipv = elo < 1900 ? 3 : 1;
      const skill = Math.max(0, Math.min(20, Math.round((elo - 400) / 110)));
      const res = await sfRef.current.analyze({
        fen: chessInst.fen(),
        skillLevel: skill,
        multipv,
        movetimeMs: Math.min(550, opp.engineConfig?.movetimeMs ?? 300),
      });
      let chosen = res.bestMove;
      if (res.lines.length > 1 && elo < 1900) {
        const temp = opp.engineConfig?.topMoveTemperature ?? 0.6;
        const sign = chessInst.turn() === 'w' ? 1 : -1;
        const roll = Math.random();
        const blunder = opp.engineConfig?.blunderRate ?? 0.05;
        const inacc = opp.engineConfig?.inaccuracyRate ?? 0.12;
        if (roll < blunder && res.lines[2]?.pv?.[0]) chosen = res.lines[2].pv[0];
        else if (roll < blunder + inacc && res.lines[1]?.pv?.[0]) chosen = res.lines[1].pv[0];
        else {
          const scores = res.lines.map((l) => (scoreToCentipawns(l.score) * sign) / (100 * Math.max(0.25, temp)));
          const maxS = Math.max(...scores);
          const weights = scores.map((s) => Math.exp(Math.max(-10, s - maxS)));
          const sumW = weights.reduce((a, b) => a + b, 0);
          let pick = Math.random() * sumW;
          for (let i = 0; i < res.lines.length; i++) {
            pick -= weights[i];
            if (pick <= 0 && res.lines[i].pv?.[0]) { chosen = res.lines[i].pv[0]; break; }
          }
        }
      }
      const next = new Chess(chessInst.fen());
      const mv = next.move({ from: chosen.slice(0, 2), to: chosen.slice(2, 4), promotion: chosen[4] || undefined });
      if (mv) {
        if (mv.san.includes('+')) soundService.playCheck();
        else if (mv.san.includes('O-O')) soundService.playCastle();
        else if (mv.captured) soundService.playCapture();
        else soundService.playMove();
        const nu = [...ucis, `${mv.from}${mv.to}${mv.promotion ?? ''}`];
        const ns = [...sans, mv.san];
        finishOrUpdateAi(next, nu, ns, opp, color, preset);
      }
    } catch {
      const next = new Chess(chessInst.fen());
      const legal = next.moves({ verbose: true });
      if (legal.length > 0) {
        const pick = legal[Math.floor(Math.random() * legal.length)];
        next.move(pick);
        finishOrUpdateAi(next, [...ucis, `${pick.from}${pick.to}${pick.promotion ?? ''}`], [...sans, pick.san], opp, color, preset);
      }
    } finally {
      setAiGame((prev) => (prev ? { ...prev, thinking: false } : prev));
    }
  };

  const persistAiMatch = async (opp: any, color: 'white' | 'black', preset: TimePreset, ucis: string[], declaredResult: 'win' | 'loss' | 'draw', reason: string) => {
    if (!user || ucis.length < 4) return;
    try {
      await apiRequest('/api/v1/ai/matches/complete', {
        method: 'POST',
        body: {
          aiIdentityId: opp.id,
          matchClassification: 'HUMAN_VS_AI_PRACTICE',
          timeCategory: preset.category,
          timeControlLabel: preset.label,
          initialSeconds: preset.initialSeconds,
          incrementSeconds: preset.incrementSeconds,
          playerColor: color,
          uciMoves: ucis,
          terminationReason: reason,
          declaredResult,
          idempotencyKey: `web-auto-ai-${Date.now()}-${Math.random().toString(36).slice(2)}`,
        },
      });
      setAiGame((prev) => (prev ? { ...prev, savedNote: 'Practice AI game saved. Official human competitive ratings unaffected.' } : prev));
    } catch { /* non-fatal */ }
  };

  const finishOrUpdateAi = (g: Chess, ucis: string[], sans: string[], opp: any, color: 'white' | 'black', preset: TimePreset) => {
    if (g.isGameOver()) {
      soundService.playGameEnd();
      let outcome: 'white_win' | 'black_win' | 'draw' = 'draw';
      let reason = 'draw';
      let decl: 'win' | 'loss' | 'draw' = 'draw';
      if (g.isCheckmate()) {
        const winner = g.turn() === 'w' ? 'black' : 'white';
        outcome = winner === 'white' ? 'white_win' : 'black_win';
        reason = 'checkmate';
        decl = winner === color ? 'win' : 'loss';
      } else if (g.isStalemate()) reason = 'stalemate';
      else if (g.isThreefoldRepetition()) reason = 'repetition';
      else if (g.isInsufficientMaterial()) reason = 'insufficient_material';
      setAiGame({ opponent: opp, color, preset, chess: g, uciMoves: ucis, sanMoves: sans, thinking: false, outcome, terminationReason: reason, savedNote: null });
      setStatus('ended');
      setResultOpen(true);
      void persistAiMatch(opp, color, preset, ucis, decl, reason);
      return true;
    }
    setAiGame({ opponent: opp, color, preset, chess: g, uciMoves: ucis, sanMoves: sans, thinking: false, outcome: null, terminationReason: null, savedNote: null });
    return false;
  };

  useEffect(() => {
    setIsInActiveGame(status === 'playing_human' || status === 'playing_ai' || status === 'waiting_ready');
    return () => setIsInActiveGame(false);
  }, [status, setIsInActiveGame]);

  // Warn player when leaving an active short (<10m) game that cannot be recovered from Home
  useEffect(() => {
    if (status !== 'playing_human' || !match || Number(match.initialSeconds ?? 0) >= 600) return;
    const onUnload = (e: BeforeUnloadEvent) => {
      e.preventDefault();
      e.returnValue = 'Short games (<10 min) cannot be resumed from Home after leaving.';
    };
    window.addEventListener('beforeunload', onUnload);
    return () => window.removeEventListener('beforeunload', onUnload);
  }, [status, match]);

  // React to global abort events received on RealtimeContext
  useEffect(() => {
    if (!lastAbortedMatchId) return;
    if (match?.id === lastAbortedMatchId || params.get('matchId') === lastAbortedMatchId) {
      setMatch(null);
      setStatus('idle');
      setOpponentDiscSeconds(null);
      setResultOpen(false);
      setDrawIncoming(false);
      setDrawSent(false);
      setInfoMsg('Game aborted before both sides completed a move. No ratings or history saved.');
      clearLastAbortedMatchId();
    }
  }, [lastAbortedMatchId, match?.id, params, clearLastAbortedMatchId]);

  useEffect(() => {
    if (!user || !socket) return;
    const s = socket;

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
      setAiGame(null);
      setMatch(merged);
      setErrorMsg(null);
      setWhiteMs(m.whiteTimeMs ?? m.initialSeconds * 1000);
      setBlackMs(m.blackTimeMs ?? m.initialSeconds * 1000);
      setFlipped(m.blackUserId === user.id);

      if (m.status === 'aborted') {
        setStatus('idle');
        setMatch(null);
        setOpponentDiscSeconds(null);
        setDrawIncoming(false);
        setPremove(null);
        setResultOpen(false);
        setInfoMsg('Game aborted — no ratings or history recorded.');
        try { localStorage.removeItem(ACTIVE_MATCH_KEY); } catch {}
        return;
      }

      if (ended || m.status === 'completed' || m.status === 'invalidated') {
        setStatus('ended');
        setOpponentDiscSeconds(null);
        setDrawIncoming(false);
        setPremove(null);
        setResultOpen(true);
        soundService.playGameEnd();
        try { localStorage.removeItem(ACTIVE_MATCH_KEY); } catch {}
        void refreshUser();
      } else if (m.status === 'waiting_for_players') {
        setStatus('waiting_ready');
        setInfoMsg('Waiting for opponent to join… Clocks start once both players are ready.');
        if (readySentRef.current !== m.id) {
          readySentRef.current = m.id;
          s.emit('match:ready', { matchId: m.id });
        }
      } else {
        setStatus('playing_human');
        setInfoMsg(null);
        if (Number(m.initialSeconds ?? 0) >= 600) {
          try { localStorage.setItem(ACTIVE_MATCH_KEY, m.id); } catch {}
        }
      }
    };

    const joinRequestedMatch = () => {
      const joinId = params.get('matchId');
      if (joinId) {
        s.emit('match:join', { matchId: joinId });
        if (readySentRef.current !== joinId) {
          readySentRef.current = joinId;
          s.emit('match:ready', { matchId: joinId });
        }
        apiRequest<any>(`/api/v1/matches/${encodeURIComponent(joinId)}`)
          .then((res) => {
            if (res?.id) applyMatch(res, res.status === 'completed');
          })
          .catch(() => {});
      }
    };

    if (s.connected) joinRequestedMatch();

    const onConnect = () => {
      setErrorMsg(null);
      readySentRef.current = null;
      joinRequestedMatch();
    };
    const onConnectErr = (err: Error) => setErrorMsg(`Connection error: ${err.message}`);
    const onErr = (err: any) => setErrorMsg(err?.message ?? 'Action rejected by server.');
    const onQueued = () => { setStatus('queued'); setErrorMsg(null); setInfoMsg(null); };
    const onMatched = (data: any) => {
      prevPlyRef.current = 0;
      applyMatch(data);
      const mid = data.matchId ?? data.match?.id;
      if (mid) s.emit('match:ready', { matchId: mid });
    };
    const onStarted = (data: any) => {
      setInfoMsg(null);
      setOpponentDiscSeconds(null);
      applyMatch(data);
    };
    const onAiMatched = (data: any) => {
      const preset: TimePreset = {
        label: data.timeControlLabel,
        category: data.timeCategory,
        initialSeconds: data.initialSeconds,
        incrementSeconds: data.incrementSeconds,
      };
      const color: 'white' | 'black' = data.color === 'black' ? 'black' : 'white';
      const fresh = new Chess();
      setMatch(null);
      setInfoMsg(null);
      setWhiteMs(preset.initialSeconds * 1000);
      setBlackMs(preset.initialSeconds * 1000);
      setFlipped(color === 'black');
      setResultOpen(false);
      setAiGame({ opponent: data.aiOpponent, color, preset, chess: fresh, uciMoves: [], sanMoves: [], thinking: false, outcome: null, terminationReason: null, savedNote: null });
      setStatus('playing_ai');
      if (color === 'black') void runAiTurn(data.aiOpponent, fresh, [], [], color, preset);
    };
    const onState = (data: any) => { prevPlyRef.current = (data.moves ?? []).length; applyMatch(data); };
    const onMoved = (data: any) => applyMatch(data);
    const onEnded = (data: any) => applyMatch(data, true);
    const onDrawOffered = (data: any) => { if (data.by !== user.id) setDrawIncoming(true); };
    const onDrawDeclined = () => { setDrawIncoming(false); setDrawSent(false); };
    const onOppDisc = (data: any) => {
      if (data?.userId && data.userId !== user.id) {
        const secs = Math.max(1, Math.round((Number(data.deadlineMs ?? Date.now() + 20_000) - Date.now()) / 1000));
        setOpponentDiscSeconds(secs);
      }
    };
    const onOppReconn = (data: any) => {
      if (data?.userId && data.userId !== user.id) setOpponentDiscSeconds(null);
    };

    s.on('connect', onConnect);
    s.on('connect_error', onConnectErr);
    s.on('error', onErr);
    s.on('matchmaking:queued', onQueued);
    s.on('matchmaking:matched', onMatched);
    s.on('match:started', onStarted);
    s.on('matchmaking:ai_matched', onAiMatched);
    s.on('match:state', onState);
    s.on('match:moved', onMoved);
    s.on('match:ended', onEnded);
    s.on('match:draw_offered', onDrawOffered);
    s.on('match:draw_declined', onDrawDeclined);
    s.on('match:opponent_disconnected', onOppDisc);
    s.on('match:opponent_reconnected', onOppReconn);

    return () => {
      s.off('connect', onConnect);
      s.off('connect_error', onConnectErr);
      s.off('error', onErr);
      s.off('matchmaking:queued', onQueued);
      s.off('matchmaking:matched', onMatched);
      s.off('match:started', onStarted);
      s.off('matchmaking:ai_matched', onAiMatched);
      s.off('match:state', onState);
      s.off('match:moved', onMoved);
      s.off('match:ended', onEnded);
      s.off('match:draw_offered', onDrawOffered);
      s.off('match:draw_declined', onDrawDeclined);
      s.off('match:opponent_disconnected', onOppReconn);
      s.off('match:opponent_reconnected', onOppReconn);
    };
  }, [user, socket, params, refreshUser]);

  // Execute premove (human online game only)
  useEffect(() => {
    if (status !== 'playing_human' || !match || !premove) return;
    const fen = match.currentFen || START_FEN;
    const turn = fen.split(' ')[1] === 'b' ? 'black' : 'white';
    if (turn !== myColor) return;
    try {
      const g = new Chess(fen);
      const mv = g.move({ from: premove.from, to: premove.to, promotion: 'q' });
      if (mv) socket?.emit('match:move', { matchId: match.id, uci: `${mv.from}${mv.to}${mv.promotion ?? ''}` });
    } catch {}
    setPremove(null);
  }, [status, match, premove, myColor, socket]);

  // Countdown opponent disconnect grace period
  useEffect(() => {
    if (opponentDiscSeconds == null || opponentDiscSeconds <= 0) return;
    const t = setInterval(() => {
      setOpponentDiscSeconds((p) => (p != null && p > 0 ? p - 1 : 0));
    }, 1000);
    return () => clearInterval(t);
  }, [opponentDiscSeconds]);

  // Ticking clocks (ONLY when status === 'playing_human' or 'playing_ai' — NEVER during waiting_ready!)
  useEffect(() => {
    if (status === 'playing_human' && match && match.initialSeconds > 0) {
      const turn = (match.currentFen?.split(' ')[1] ?? 'w') as 'w' | 'b';
      const t = setInterval(() => {
        if (turn === 'w') setWhiteMs((prev) => { const n = Math.max(0, prev - 250); if (n === 0 && prev > 0) socket?.emit('match:claim_timeout', { matchId: match.id }); return n; });
        else setBlackMs((prev) => { const n = Math.max(0, prev - 250); if (n === 0 && prev > 0) socket?.emit('match:claim_timeout', { matchId: match.id }); return n; });
      }, 250);
      return () => clearInterval(t);
    }
    if (status === 'playing_ai' && aiGame && aiGame.preset.initialSeconds > 0) {
      const turn = aiGame.chess.turn();
      const t = setInterval(() => {
        if (turn === 'w') setWhiteMs((prev) => {
          const n = Math.max(0, prev - 250);
          if (n === 0 && prev > 0) {
            setAiGame((p) => (p ? { ...p, outcome: 'black_win', terminationReason: 'timeout' } : p));
            setStatus('ended'); setResultOpen(true);
            void persistAiMatch(aiGame.opponent, aiGame.color, aiGame.preset, aiGame.uciMoves, aiGame.color === 'white' ? 'loss' : 'win', 'timeout');
          }
          return n;
        });
        else setBlackMs((prev) => {
          const n = Math.max(0, prev - 250);
          if (n === 0 && prev > 0) {
            setAiGame((p) => (p ? { ...p, outcome: 'white_win', terminationReason: 'timeout' } : p));
            setStatus('ended'); setResultOpen(true);
            void persistAiMatch(aiGame.opponent, aiGame.color, aiGame.preset, aiGame.uciMoves, aiGame.color === 'black' ? 'loss' : 'win', 'timeout');
          }
          return n;
        });
      }, 250);
      return () => clearInterval(t);
    }
  }, [status, match, aiGame, socket]);

  const joinQueue = () => {
    if (!user) {
      nav(`/login?next=/play&tc=${encodeURIComponent(selectedPreset.label)}&mode=${mode}${humanOnly ? '&humanOnly=1' : ''}`);
      return;
    }
    setErrorMsg(null);
    setInfoMsg(null);
    setAiGame(null);
    setShowPicker(false);
    socket?.emit('matchmaking:join', {
      mode,
      timeCategory: selectedPreset.category,
      timeControlLabel: selectedPreset.label,
      initialSeconds: selectedPreset.initialSeconds,
      incrementSeconds: selectedPreset.incrementSeconds,
      humanOnly,
    });
  };

  const leaveQueue = () => { socket?.emit('matchmaking:leave'); setStatus('idle'); };

  const handleMove = (from: string, to: string, promotion?: string) => {
    if (status === 'playing_human' && match) {
      socket?.emit('match:move', { matchId: match.id, uci: `${from}${to}${promotion ?? ''}` });
      return;
    }
    if (status === 'playing_ai' && aiGame && !aiGame.thinking) {
      const next = new Chess(aiGame.chess.fen());
      const mv = next.move({ from, to, promotion: promotion ?? 'q' });
      if (!mv) return;
      if (mv.san.includes('+')) soundService.playCheck();
      else if (mv.san.includes('O-O')) soundService.playCastle();
      else if (mv.captured) soundService.playCapture();
      else soundService.playMove();
      const nu = [...aiGame.uciMoves, `${mv.from}${mv.to}${mv.promotion ?? ''}`];
      const ns = [...aiGame.sanMoves, mv.san];
      if (!finishOrUpdateAi(next, nu, ns, aiGame.opponent, aiGame.color, aiGame.preset)) {
        void runAiTurn(aiGame.opponent, next, nu, ns, aiGame.color, aiGame.preset);
      }
    }
  };

  const fen = aiGame ? aiGame.chess.fen() : (match?.currentFen || START_FEN);
  const turn = fen.split(' ')[1] === 'b' ? 'black' : 'white';
  const myTurn = (status === 'playing_human' && turn === myColor) || (status === 'playing_ai' && Boolean(aiGame && !aiGame.thinking && turn === myColor));
  const mat = useMemo(() => computeCapturedMaterial(fen), [fen]);
  const lastMove = useMemo(() => {
    if (aiGame && aiGame.uciMoves.length) {
      const u = aiGame.uciMoves[aiGame.uciMoves.length - 1];
      return { from: u.slice(0, 2), to: u.slice(2, 4) };
    }
    const moves = match?.moves ?? [];
    if (!moves.length) return null;
    const u = String(moves[moves.length - 1].uci ?? '');
    return u.length >= 4 ? { from: u.slice(0, 2), to: u.slice(2, 4) } : null;
  }, [aiGame, match]);

  const meMeta = {
    id: user?.id,
    avatarVersion: (user?.profile as any)?.avatarVersion ?? 0,
    displayName: user?.profile.displayName ?? 'Your profile',
    countryCode: user?.profile.countryCode ?? 'UN',
    rating: user?.ratings?.[selectedPreset.category]?.rating ?? 1200,
    isAi: false,
  };
  const pWhite = aiGame
    ? (aiGame.color === 'white' ? meMeta : { id: aiGame.opponent.id, displayName: aiGame.opponent.displayName, countryCode: aiGame.opponent.countryCode, rating: aiGame.opponent.rating, isAi: true })
    : (match?.participants?.white ?? meMeta);
  const pBlack = aiGame
    ? (aiGame.color === 'black' ? meMeta : { id: aiGame.opponent.id, displayName: aiGame.opponent.displayName, countryCode: aiGame.opponent.countryCode, rating: aiGame.opponent.rating, isAi: true })
    : (match?.participants?.black ?? { displayName: 'Opponent', countryCode: 'UN', rating: status === 'idle' ? 1600 : 0, isAi: false });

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

  const isPlaying = status === 'playing_human' || status === 'playing_ai';
  const outcomeVal = aiGame?.outcome ?? match?.outcome;
  const outcomeTitle = useMemo(() => {
    if (status !== 'ended') return '';
    if (outcomeVal === 'draw') return 'Draw';
    const won = (outcomeVal === 'white_win' && myColor === 'white') || (outcomeVal === 'black_win' && myColor === 'black');
    return won ? 'Victory!' : 'Defeat';
  }, [status, outcomeVal, myColor]);
  const scoreLabel = outcomeVal === 'white_win' ? '1 – 0' : outcomeVal === 'black_win' ? '0 – 1' : '½ – ½';
  const displayMoves = aiGame ? aiGame.sanMoves : (match?.moves ?? []).map((m: any) => m.san);

  return (
    <div>
      {errorMsg && <div className="notice notice-error" style={{ marginBottom: 12 }}>{errorMsg}</div>}
      {infoMsg && <div className="notice" style={{ marginBottom: 10 }}>{infoMsg}</div>}
      {opponentDiscSeconds != null && status === 'playing_human' && (
        <div className="notice notice-warn" style={{ marginBottom: 10 }}>
          Opponent disconnected — {opponentDiscSeconds > 0 ? `${opponentDiscSeconds}s grace remaining.` : 'adjudicating…'}
        </div>
      )}
      {aiGame && status === 'playing_ai' && (
        <div className="notice tiny" style={{ marginBottom: 10 }}>
          No human opponent matched within the search window — automatically matched with{' '}
          <strong>{aiGame.opponent.displayName}</strong> <span className="badge badge-ai">AI</span>. Practice game; official human ratings unaffected.
        </div>
      )}

      <div className="play-layout">
        <div className="board-col">
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
            <h1 style={{ margin: 0, fontSize: '1.3rem', fontWeight: 800 }}>Play Chess</h1>
            <span className={`badge ${connected ? 'badge-ok' : ''}`}>
              {user ? (connected ? 'Online' : 'Reconnecting…') : 'Sign in to play'}
            </span>
          </div>

          <div className="player-bar">
            <div className="player-meta">
              <PlayerAvatar userId={topPlayer.id} avatarVersion={topPlayer.avatarVersion} displayName={topPlayer.displayName} isAi={Boolean(topPlayer.isAi)} size={34} />
              <div style={{ minWidth: 0 }}>
                <div className="player-name" style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                  <CountryFlag code={topPlayer.countryCode} width={18} height={13} />
                  <span>{topPlayer.displayName}</span>
                  {topPlayer.isAi && <span className="badge badge-ai">AI</span>}
                  {topPlayer.rating ? <span className="muted" style={{ fontWeight: 600 }}>· {Math.round(topPlayer.rating)}</span> : null}
                </div>
                <div className="captured-row">
                  {topCaps.map((p, i) => <img key={i} src={pieceUrl(topSide === 'white' ? 'b' : 'w', p)} alt={p} />)}
                  {topAdv > 0 && <span style={{ marginLeft: 3, fontWeight: 700 }}>+{topAdv}</span>}
                </div>
              </div>
            </div>
            <div className={`player-clock ${isPlaying && turn === topSide ? 'active' : ''} ${isPlaying && topMs < 20000 ? 'low' : ''}`}>
              {fmtClock(topMs)}
            </div>
          </div>

          <ChessBoard
            fen={fen}
            flipped={flipped}
            interactive={myTurn}
            allowPremove={status === 'playing_human' && !myTurn}
            premove={premove}
            lastMove={lastMove}
            onMove={handleMove}
            onPremove={(f, t) => setPremove({ from: f, to: t })}
          />

          <div className="player-bar">
            <div className="player-meta">
              <PlayerAvatar userId={botPlayer.id} avatarVersion={botPlayer.avatarVersion} displayName={botPlayer.displayName} isAi={Boolean(botPlayer.isAi)} isMe={!botPlayer.isAi} size={34} />
              <div style={{ minWidth: 0 }}>
                <div className="player-name" style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                  <CountryFlag code={botPlayer.countryCode} width={18} height={13} />
                  <span>{botPlayer.displayName}</span>
                  {botPlayer.isAi && <span className="badge badge-ai">AI</span>}
                  {botPlayer.rating ? <span className="muted" style={{ fontWeight: 600 }}>· {Math.round(botPlayer.rating)}</span> : null}
                </div>
                <div className="captured-row">
                  {botCaps.map((p, i) => <img key={i} src={pieceUrl(botSide === 'white' ? 'b' : 'w', p)} alt={p} />)}
                  {botAdv > 0 && <span style={{ marginLeft: 3, fontWeight: 700 }}>+{botAdv}</span>}
                </div>
              </div>
            </div>
            <div className={`player-clock ${status === 'idle' || (isPlaying && turn === botSide) ? 'active' : ''} ${isPlaying && botMs < 20000 ? 'low' : ''}`}>
              {fmtClock(botMs)}
            </div>
          </div>
        </div>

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
                        <button key={p.label} className={`chip ${selectedPreset.label === p.label ? 'active' : ''}`} onClick={() => { setSelectedPreset(p); setShowPicker(false); }}>{p.label}</button>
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
                <Swords size={18} /> {user ? 'Play' : 'Sign In & Play'}
              </button>
            ) : (
              <div className="card-elevated" style={{ textAlign: 'center' }}>
                <div style={{ fontWeight: 700, marginBottom: 4 }}>Searching {selectedPreset.label} ({mode})…</div>
                <div className="tiny muted" style={{ marginBottom: 8 }}>
                  {humanOnly ? 'Waiting strictly for a human opponent.' : 'Human-first queue; auto-matches an AI opponent if none joins in time.'}
                </div>
                <button className="btn btn-danger btn-sm btn-block" onClick={leaveQueue}>Cancel Search</button>
              </div>
            )}

            <label className="tiny secondary" style={{ display: 'flex', gap: 7, alignItems: 'center', cursor: 'pointer', padding: '2px 2px' }}>
              <input type="checkbox" checked={humanOnly} disabled={status === 'queued'} onChange={(e) => setHumanOnly(e.target.checked)} />
              Human Only (disable automatic AI fallback)
            </label>

            <Link to="/rooms" className="btn btn-block"><Users size={16} /> Play a Friend</Link>
            <button className="btn btn-block" onClick={() => setShowCustom(!showCustom)}>
              <SlidersHorizontal size={16} /> Custom Game
            </button>

            {showCustom && (
              <div className="card-elevated grid" style={{ gap: 8 }}>
                <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
                  <div><label className="label">Minutes</label><input className="input" type="number" min={1} max={120} value={customMin} onChange={(e) => setCustomMin(Math.max(1, Number(e.target.value)))} /></div>
                  <div><label className="label">Increment (s)</label><input className="input" type="number" min={0} max={120} value={customInc} onChange={(e) => setCustomInc(Math.max(0, Number(e.target.value)))} /></div>
                </div>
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
              <strong>
                {aiGame ? `${aiGame.preset.label} · vs AI` : `${match?.timeControlLabel} · ${match?.mode?.replace('_', ' ')}`}
              </strong>
              <button className="btn btn-sm btn-ghost" onClick={() => setFlipped(!flipped)} title="Flip board"><RotateCw size={15} /></button>
            </div>
            {aiGame?.thinking && <div className="tiny muted">Opponent thinking…</div>}
            {status === 'ended' && (
              <button className="btn btn-primary btn-block" onClick={() => setResultOpen(true)}>View Result ({scoreLabel})</button>
            )}
            {premove && (
              <div className="notice tiny" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <span>Premove queued: {premove.from}→{premove.to}</span>
                <button className="btn btn-sm btn-ghost" onClick={() => setPremove(null)}>Clear</button>
              </div>
            )}
            {drawIncoming && status === 'playing_human' && (
              <div className="notice">
                Opponent offered a draw.
                <div style={{ display: 'flex', gap: 6, marginTop: 6 }}>
                  <button className="btn btn-primary btn-sm" onClick={() => socket?.emit('match:accept_draw', { matchId: match.id })}>Accept</button>
                  <button className="btn btn-sm" onClick={() => { socket?.emit('match:decline_draw', { matchId: match.id }); setDrawIncoming(false); }}>Decline</button>
                </div>
              </div>
            )}
            <div className="move-strip" style={{ minHeight: 160 }}>
              {Array.from({ length: Math.ceil(displayMoves.length / 2) }).map((_, i) => (
                <React.Fragment key={i}>
                  <div className="muted">{i + 1}.</div>
                  <div className="move-cell">{displayMoves[i * 2] ?? ''}</div>
                  <div className="move-cell">{displayMoves[i * 2 + 1] ?? ''}</div>
                </React.Fragment>
              ))}
            </div>
            {isPlaying && (
              <div style={{ display: 'grid', gridTemplateColumns: status === 'playing_human' ? '1fr 1fr' : '1fr', gap: 8 }}>
                {status === 'playing_human' && (
                  <button className="btn btn-sm" disabled={drawSent} onClick={() => { socket?.emit('match:offer_draw', { matchId: match.id }); setDrawSent(true); }}>
                    <Handshake size={15} /> {drawSent ? 'Draw Sent' : 'Draw'}
                  </button>
                )}
                <button className="btn btn-danger btn-sm" onClick={() => setResignPrompt(true)}><Flag size={15} /> {(match?.moves?.length ?? 0) < 2 && status === 'playing_human' ? 'Abort' : 'Resign'}</button>
              </div>
            )}
            {status === 'ended' && (
              <button className="btn btn-sm btn-block" onClick={() => { setStatus('idle'); setMatch(null); setAiGame(null); setResultOpen(false); }}>New Game</button>
            )}
          </div>
        )}
      </div>

      {resignPrompt && (
        <div className="modal-backdrop" onClick={() => setResignPrompt(false)}>
          <div className="modal-card" onClick={(e) => e.stopPropagation()}>
            <h3 style={{ marginTop: 0 }}>
              {(match?.moves?.length ?? 0) < 2 && status === 'playing_human' ? 'Abort Game?' : 'Confirm Resignation'}
            </h3>
            <p className="secondary small">
              {(match?.moves?.length ?? 0) < 2 && status === 'playing_human'
                ? 'Neither player has completed a move yet. Aborting records no win, loss, rating change, or history.'
                : 'Are you sure you want to resign this match?'}
            </p>
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8 }}>
              <button className="btn" onClick={() => setResignPrompt(false)}>Cancel</button>
              <button className="btn btn-danger" onClick={() => {
                if (status === 'playing_human' && match) socket?.emit('match:resign', { matchId: match.id });
                else if (aiGame) {
                  setAiGame((p) => (p ? { ...p, outcome: p.color === 'white' ? 'black_win' : 'white_win', terminationReason: 'resignation' } : p));
                  setStatus('ended'); setResultOpen(true);
                  void persistAiMatch(aiGame.opponent, aiGame.color, aiGame.preset, aiGame.uciMoves, 'loss', 'resignation');
                }
                setResignPrompt(false);
              }}>{(match?.moves?.length ?? 0) < 2 && status === 'playing_human' ? 'Abort Game' : 'Resign Match'}</button>
            </div>
          </div>
        </div>
      )}

      <PostGameResultModal
        open={resultOpen && status === 'ended' && Boolean(match || aiGame)}
        onClose={() => setResultOpen(false)}
        title={outcomeTitle}
        subtitle={`Ended by ${(aiGame?.terminationReason ?? match?.terminationReason ?? 'completion').replace('_', ' ')}`}
        scoreLabel={scoreLabel}
        whiteName={pWhite.displayName}
        blackName={pBlack.displayName}
        whiteRating={pWhite.rating ? String(Math.round(pWhite.rating)) : undefined}
        blackRating={pBlack.rating ? String(Math.round(pBlack.rating)) : undefined}
        ratingDelta={aiGame ? undefined : (myColor === 'white' ? match?.ratingDeltaWhite : match?.ratingDeltaBlack)}
        xpAwarded={aiGame ? undefined : (myColor === 'white' ? match?.xpAwardedWhite : match?.xpAwardedBlack)}
        apAwarded={aiGame ? undefined : (myColor === 'white' ? match?.apAwardedWhite : match?.apAwardedBlack)}
        opening={match?.openingName}
        moveCount={displayMoves.length}
        pgn={aiGame ? aiGame.chess.pgn() : (match?.pgn ?? '')}
        reviewHref={match?.id ? `/review?matchId=${match.id}` : '/review'}
        analysisHref="/analysis"
        opponentProfileHref={aiGame ? `/ai/${aiGame.opponent.id}` : (myColor === 'white' ? (match?.blackUserId ? `/profile/${match.blackUserId}` : undefined) : (match?.whiteUserId ? `/profile/${match.whiteUserId}` : undefined))}
        onNewGame={() => { setStatus('idle'); setMatch(null); setAiGame(null); setResultOpen(false); }}
      />
    </div>
  );
};
