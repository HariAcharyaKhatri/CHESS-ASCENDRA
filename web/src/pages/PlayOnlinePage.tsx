import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Link, useLocation, useNavigate, useSearchParams } from 'react-router-dom';
import { Chess } from 'chess.js';
import { ChevronDown, Flag, Handshake, RotateCw, SlidersHorizontal, Swords, Users } from 'lucide-react';
import { ACTIVE_MATCH_KEY, apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { useRealtime } from '../services/realtimeContext';
import { soundService } from '../services/soundService';
import { ChessBoard, computeCapturedMaterial, pieceUrl } from '../components/ChessBoard';
import { CountryFlag } from '../components/CountryFlag';
import { MoveList } from '../components/MoveList';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { PostGameResultModal } from '../components/PostGameResultModal';
import { StockfishWorkerClient } from '../engine/stockfishWorker';
import { scoreToCentipawns } from '../chess/accuracyCore.mjs';
import { loadGameplayPrefs } from '../utils/gameplayPrefs';
import { boardTermination, canApplyAiReply, clockAfterMove, readClock, replayOnlineAiMoves, type RunningClock, type AiOutcome } from '../chess/onlineAiGame';

type TimeCat = 'bullet' | 'blitz' | 'rapid' | 'classical';
type PageState =
  | 'idle'
  | 'queued'
  | 'fetching_match'
  | 'waiting_opponent'
  | 'active'
  | 'playing_ai'
  | 'ended'
  | 'error';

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
function presetFromMatch(m: any): TimePreset {
  const initSec = Number(m?.initialSeconds ?? 0);
  const incSec = Number(m?.incrementSeconds ?? 0);
  const label = String(m?.timeControlLabel || `${Math.floor(initSec / 60)}+${incSec}`);
  const hit = PRESETS.find((p) => p.label === label && p.initialSeconds === initSec && p.incrementSeconds === incSec);
  if (hit) return hit;
  return {
    label,
    category: (m?.timeCategory && ['bullet', 'blitz', 'rapid', 'classical'].includes(m.timeCategory)
      ? m.timeCategory
      : catForSeconds(initSec)) as TimeCat,
    initialSeconds: initSec,
    incrementSeconds: incSec,
  };
}
function deriveColor(m: any, userId?: string | null): 'white' | 'black' | null {
  if (!m || !userId) return null;
  const wId = m.whitePlayerId ?? m.whiteUserId ?? m.participants?.white?.id;
  const bId = m.blackPlayerId ?? m.blackUserId ?? m.participants?.black?.id;
  if (wId && wId === userId) return 'white';
  if (bId && bId === userId) return 'black';
  return null;
}

interface AiOffer {
  offerId: string;
  aiOpponent: { id: string; displayName: string; rating: number; personality?: string };
}
const HUMAN_ONLY_KEY = 'ascendra.matchmaking.humanOnly';
function rememberedHumanOnly() {
  try { return localStorage.getItem(HUMAN_ONLY_KEY) === '1'; } catch { return false; }
}
interface QueueRequest {
  mode: 'ranked' | 'casual';
  timeCategory: TimeCat;
  timeControlLabel: string;
  initialSeconds: number;
  incrementSeconds: number;
  humanOnly: boolean;
}

interface AiGame {
    sessionKey: string;
    savedMatchId?: string;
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
    humanRatingDelta?: number;
    humanRatingBefore?: number | null;
    humanRatingAfter?: number | null;
}

export const PlayOnlinePage: React.FC = () => {
  const { user, loading: authLoading, refreshUser } = useAuth();
  const {
    socket,
    connected,
    setIsInActiveGame,
    lastAbortedMatchId,
    clearLastAbortedMatchId,
  } = useRealtime();
  const [params] = useSearchParams();
  const location = useLocation();
  const nav = useNavigate();
  const sfRef = useRef<StockfishWorkerClient | null>(null);
  const prevPlyRef = useRef<number>(0);
  const lastRevisionRef = useRef<number>(0);
  const readySentKeyRef = useRef<string | null>(null);
  const endedHandledRef = useRef<string | null>(null);
  const refreshUserRef = useRef(refreshUser);
  refreshUserRef.current = refreshUser;

  const requestedMatchId = params.get('matchId');
  const routeHint = (location.state as any)?.matchHint;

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
    if (routeHint && requestedMatchId && (routeHint.id === requestedMatchId || routeHint.matchId === requestedMatchId)) {
      return presetFromMatch(routeHint);
    }
    return PRESETS[8]; // 15+10 Rapid default strictly for NEW matchmaking queue only
  }, [params, routeHint, requestedMatchId]);

  const [status, setStatus] = useState<PageState>(() => (requestedMatchId ? 'fetching_match' : 'idle'));
  const [selectedPreset, setSelectedPreset] = useState<TimePreset>(initialPreset);
  const [showPicker, setShowPicker] = useState(false);
  const [showCustom, setShowCustom] = useState(false);
  const [customMin, setCustomMin] = useState(10);
  const [customInc, setCustomInc] = useState(5);
  const [mode, setMode] = useState<'ranked' | 'casual'>(params.get('mode') === 'casual' ? 'casual' : 'ranked');
  const [humanOnly, setHumanOnly] = useState(() => params.has('humanOnly') ? params.get('humanOnly') === '1' : rememberedHumanOnly());
  const [aiOffer, setAiOffer] = useState<AiOffer | null>(null);
  const [acceptingAi, setAcceptingAi] = useState(false);
  const [serverWaking, setServerWaking] = useState(false);
  const queueRef = useRef<QueueRequest | null>(null);
  const offerRef = useRef<AiOffer | null>(null);
  const acceptedOfferRef = useRef<string | null>(null);
  const clearOffer = () => {
    offerRef.current = null; acceptedOfferRef.current = null;
    setAiOffer(null); setAcceptingAi(false);
  };
  const clearQueue = () => { queueRef.current = null; clearOffer(); setServerWaking(false); };
  useEffect(() => { try { localStorage.setItem(HUMAN_ONLY_KEY, humanOnly ? '1' : '0'); } catch {} }, [humanOnly]);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [infoMsg, setInfoMsg] = useState<string | null>(null);
  const [opponentDiscSeconds, setOpponentDiscSeconds] = useState<number | null>(null);
  const [match, setMatch] = useState<any | null>(() => {
    if (routeHint && requestedMatchId && (routeHint.id === requestedMatchId || routeHint.matchId === requestedMatchId)) {
      return routeHint;
    }
    return null;
  });
  const [aiGame, setAiGame] = useState<AiGame | null>(null);
  const aiGameRef = useRef<AiGame | null>(null);
  const aiClockRef = useRef<RunningClock | null>(null);
  const humanClockRef = useRef<RunningClock | null>(null);
  const commitAiState = (next: AiGame | null) => {
    aiGameRef.current = next;
    if (!next) aiClockRef.current = null;
    setAiGame(next);
  };
  const [flipped, setFlipped] = useState(false);
  const [manualFlipOverride, setManualFlipOverride] = useState<boolean | null>(null);
  const [drawIncoming, setDrawIncoming] = useState(false);
  const [drawSent, setDrawSent] = useState(false);
  const [whiteMs, setWhiteMs] = useState(initialPreset.initialSeconds * 1000);
  const [blackMs, setBlackMs] = useState(initialPreset.initialSeconds * 1000);
  const [resignPrompt, setResignPrompt] = useState(false);
  const [resultOpen, setResultOpen] = useState(false);
  const [premove, setPremove] = useState<{ from: string; to: string; promotion?: string } | null>(null);
  const gPrefs = useMemo(() => loadGameplayPrefs(), []);

  useEffect(() => {
    if (!requestedMatchId) setSelectedPreset(initialPreset);
  }, [initialPreset, requestedMatchId]);
  useEffect(() => () => { aiGameRef.current = null; aiClockRef.current = null; sfRef.current?.dispose(); }, []);

  // Derive local player color STRICTLY from server whitePlayerId/blackPlayerId vs authenticated user.id.
  // NEVER default to 'white' when participant data is missing!
  const myColor: 'white' | 'black' | null = useMemo(() => {
    if (aiGame && (status === 'playing_ai' || status === 'ended')) return aiGame.color;
    return deriveColor(match, user?.id);
  }, [status, aiGame, match, user?.id]);

  // Synchronize board orientation with confirmed assigned color unless user clicked Flip
  useEffect(() => {
    if (myColor && manualFlipOverride === null) {
      setFlipped(myColor === 'black');
    }
  }, [myColor, manualFlipOverride]);

  const applyAuthoritativeMatch = useCallback((payload: any, endedFlag = false) => {
    const m = payload?.match ?? payload;
    const mid = m?.id ?? m?.matchId;
    if (!mid || !user?.id) return;
    if (requestedMatchId && mid !== requestedMatchId && status !== 'queued' && status !== 'idle') {
      return; // Ignore stale events from a previous match
    }

    const incomingRev = Number(m.revision ?? 0);
    const incomingPly = Array.isArray(m.moves) ? m.moves.length : Number(m.plyCount ?? 0);
    // Reject stale revisions unless the match is terminating
    if (!endedFlag && incomingRev > 0 && incomingRev < lastRevisionRef.current) {
      return;
    }
    if (incomingRev > lastRevisionRef.current) lastRevisionRef.current = incomingRev;

    const assigned = deriveColor(m, user.id);
    if (!assigned) {
      setErrorMsg('You are not a verified participant in this match.');
      setStatus('error');
      return;
    }

    const merged = {
      ...m,
      id: mid,
      participants: payload.participants ?? m.participants,
    };

    if (incomingPly > prevPlyRef.current) {
      const lastSan = String(m.moves?.[incomingPly - 1]?.san ?? '');
      if (lastSan.includes('#') || endedFlag) soundService.playGameEnd();
      else if (lastSan.includes('+')) soundService.playCheck();
      else if (lastSan.includes('O-O')) soundService.playCastle();
      else if (lastSan.includes('x')) soundService.playCapture();
      else soundService.playMove();
      prevPlyRef.current = incomingPly;
    }
    const offeredBy = merged.drawOfferedBy;
    setDrawSent(merged.status === 'active' && offeredBy === user.id);
    setDrawIncoming(merged.status === 'active' && Boolean(offeredBy && offeredBy !== user.id));

    // Authoritative time control ALWAYS overrides any client default (e.g., 5+0 never shows 15:00!)
    const serverPreset = presetFromMatch(merged);
    setSelectedPreset(serverPreset);
    commitAiState(null);
    clearQueue();
    setMatch(merged);
    setErrorMsg(null);
    const rawClock = {
      white: Number(merged.whiteTimeMs ?? serverPreset.initialSeconds * 1000),
      black: Number(merged.blackTimeMs ?? serverPreset.initialSeconds * 1000),
    };
    // The server stores remaining time at its last move timestamp. Anchor displayed
    // time to this snapshot; thereafter use monotonic elapsed time.
    if (merged.status === 'active' && merged.lastMoveAtMs && serverPreset.initialSeconds > 0) {
      const activeSide = merged.currentFen?.split(' ')[1] === 'b' ? 'black' : 'white';
      const elapsed = Math.max(0, Date.now() - Number(merged.lastMoveAtMs));
      rawClock[activeSide] = Math.max(0, rawClock[activeSide] - elapsed);
      humanClockRef.current = { ...rawClock, turn: activeSide, startedAt: performance.now() };
    } else humanClockRef.current = null;
    setWhiteMs(rawClock.white);
    setBlackMs(rawClock.black);

    if (merged.status === 'aborted') {
      setStatus('idle');
      setMatch(null);
      setOpponentDiscSeconds(null);
      setDrawIncoming(false);
      setDrawSent(false);
      setPremove(null);
      setResultOpen(false);
      setInfoMsg('Game aborted before both sides completed a move. No ratings or history saved.');
      try { localStorage.removeItem(ACTIVE_MATCH_KEY); } catch {}
      return;
    }

    if (endedFlag || merged.status === 'completed' || merged.status === 'invalidated') {
      const alreadyHandled = endedHandledRef.current === mid;
      setStatus('ended');
      setOpponentDiscSeconds(null);
      setDrawIncoming(false);
      setDrawSent(false);
      setPremove(null);
      if (!alreadyHandled) {
        endedHandledRef.current = mid;
        setResultOpen(true);
        soundService.playGameEnd();
        try { localStorage.removeItem(ACTIVE_MATCH_KEY); } catch {}
        void refreshUserRef.current();
      }
      return;
    }

    if (merged.status === 'waiting_for_players') {
      setStatus('waiting_opponent');
      setInfoMsg('Waiting for opponent to finish loading… Clocks start once both players are ready.');
      if (Number(merged.initialSeconds ?? 0) >= 600) {
        try { localStorage.setItem(ACTIVE_MATCH_KEY, mid); } catch {}
      }
      // ONLY emit match:ready AFTER identity, color, time control, board & clocks are ALL initialized!
      const readyKey = `${mid}:v1`;
      if (socket?.connected && readySentKeyRef.current !== readyKey) {
        readySentKeyRef.current = readyKey;
        socket.emit('match:join', { matchId: mid });
        socket.emit('match:ready', { matchId: mid, revision: incomingRev });
      }
      return;
    }

    setStatus('active');
    setInfoMsg(null);
    if (Number(merged.initialSeconds ?? 0) >= 600) {
      try { localStorage.setItem(ACTIVE_MATCH_KEY, mid); } catch {}
    }
  }, [user?.id, requestedMatchId, status, socket]);

  const showClocks = (clock: { white: number; black: number }) => {
    setWhiteMs(clock.white);
    setBlackMs(clock.black);
  };

  const persistAiMatch = async (g: AiGame) => {
    const reason = g.terminationReason;
    const decl = g.outcome === 'draw' ? 'draw' :
      g.outcome === (g.color === 'white' ? 'white_win' : 'black_win') ? 'win' : 'loss';
    if (!user || !reason) return;
    // Backend rejects client-claimed AI timeout wins. Do not forge a rated result;
    // report the local result as unverified until server-authoritative play exists.
    if (g.uciMoves.length < 4 || (reason === 'timeout' && decl === 'win')) {
      if (aiGameRef.current?.sessionKey === g.sessionKey) commitAiState({
        ...aiGameRef.current, savedNote: 'Local result only; this match is not eligible for a verified rating or review.'
      });
      return;
    }
    try {
      const res = await apiRequest<any>('/api/v1/ai/matches/complete', {
        method: 'POST',
        body: {
          aiIdentityId: g.opponent.id,
          matchClassification: 'HUMAN_VS_AI_FALLBACK',
          timeCategory: g.preset.category,
          timeControlLabel: g.preset.label,
          initialSeconds: g.preset.initialSeconds,
          incrementSeconds: g.preset.incrementSeconds,
          playerColor: g.color,
          uciMoves: g.uciMoves,
          terminationReason: reason,
          declaredResult: decl,
          idempotencyKey: g.sessionKey,
        },
      });
      if (aiGameRef.current?.sessionKey !== g.sessionKey) return;
      const saved = res?.match;
      const d = Number(res?.humanRatingDelta ?? (g.color === 'white' ? saved?.ratingDeltaWhite : saved?.ratingDeltaBlack) ?? 0);
      const after = res?.humanAiPracticeRating?.rating ?? (g.color === 'white' ? saved?.whiteRatingAfter : saved?.blackRatingAfter);
      commitAiState({
        ...aiGameRef.current,
        savedMatchId: saved?.id,
        savedNote: `AI Competitive ${d >= 0 ? '+' : ''}${Math.round(d)} (AI rating fixed).`,
        humanRatingDelta: d,
        humanRatingBefore: typeof after === 'number' ? Math.round(after - d) : null,
        humanRatingAfter: typeof after === 'number' ? Math.round(after) : null,
      });
      void refreshUserRef.current();
    } catch (e: any) {
      if (aiGameRef.current?.sessionKey === g.sessionKey) commitAiState({
        ...aiGameRef.current, savedNote: `Result not saved: ${e?.message ?? 'Please check your connection.'}`
      });
    }
  };

  const endAi = (g: AiGame, outcome: AiOutcome, reason: string) => {
    if (!canApplyAiReply(aiGameRef.current, g.sessionKey, g.uciMoves.length)) return;
    const finished = { ...g, thinking: false, outcome, terminationReason: reason };
    const clock = aiClockRef.current;
    if (clock) showClocks(readClock(clock, performance.now()));
    aiClockRef.current = null;
    commitAiState(finished); // synchronously guards late engine replies and duplicate finalization
    soundService.playGameEnd();
    setStatus('ended'); setResultOpen(true);
    void persistAiMatch(finished);
  };

  const checkAiFlag = () => {
    const g = aiGameRef.current;
    const clock = aiClockRef.current;
    if (!g || g.outcome || !clock) return false;
    const remaining = readClock(clock, performance.now());
    showClocks(remaining);
    if (remaining[clock.turn] > 0) return false;
    endAi(g, clock.turn === 'white' ? 'black_win' : 'white_win', 'timeout');
    return true;
  };

  const acceptAiMove = (g: AiGame, from: string, to: string, promotion?: string) => {
    if (!canApplyAiReply(aiGameRef.current, g.sessionKey, g.uciMoves.length) || checkAiFlag()) return false;
    let next: Chess;
    try {
      next = replayOnlineAiMoves(g.uciMoves);
      const mv = next.move({ from, to, promotion });
      const clock = aiClockRef.current;
      if (clock) {
        const advanced = clockAfterMove(clock, performance.now(), g.preset.incrementSeconds * 1000);
        if (!advanced) { checkAiFlag(); return false; }
        aiClockRef.current = advanced;
        showClocks({ white: advanced.white, black: advanced.black });
      }
      if (mv.san.includes('+')) soundService.playCheck();
      else if (mv.san.includes('O-O')) soundService.playCastle();
      else if (mv.captured) soundService.playCapture();
      else soundService.playMove();
      const updated = { ...g, chess: next, uciMoves: [...g.uciMoves, `${mv.from}${mv.to}${mv.promotion ?? ''}`], sanMoves: [...g.sanMoves, mv.san], thinking: false };
      commitAiState(updated);
      const terminal = boardTermination(next);
      if (terminal) { endAi(updated, terminal.outcome, terminal.reason); return false; }
      return true;
    } catch { return false; }
  };

  // Stockfish replies must belong to the exact unfinished game and ply that requested them.
  const runAiTurn = async (g: AiGame) => {
    if (!canApplyAiReply(aiGameRef.current, g.sessionKey, g.uciMoves.length) || aiGameRef.current?.thinking || checkAiFlag()) return;
    commitAiState({ ...g, thinking: true });
    const opp = g.opponent;
    try {
      if (!sfRef.current) sfRef.current = new StockfishWorkerClient('lite');
      const elo = opp.calibratedStrengthElo ?? 1200;
      const multipv = elo < 1900 ? 3 : 1;
      const skill = Math.max(0, Math.min(20, Math.round((elo - 400) / 110)));
      const res = await sfRef.current.analyze({
        fen: g.chess.fen(),
        skillLevel: skill,
        multipv,
        movetimeMs: Math.min(550, opp.engineConfig?.movetimeMs ?? 300),
      });
      let chosen = res.bestMove;
      if (res.lines.length > 1 && elo < 1900) {
        const temp = opp.engineConfig?.topMoveTemperature ?? 0.6;
        const sign = g.chess.turn() === 'w' ? 1 : -1;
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
      if (!canApplyAiReply(aiGameRef.current, g.sessionKey, g.uciMoves.length)) return;
      if (!acceptAiMove(g, chosen.slice(0, 2), chosen.slice(2, 4), chosen[4] || undefined)) {
        const current = aiGameRef.current;
        if (canApplyAiReply(current, g.sessionKey, g.uciMoves.length)) throw new Error('Engine returned an illegal move');
      }
    } catch {
      if (canApplyAiReply(aiGameRef.current, g.sessionKey, g.uciMoves.length)) {
        const legal = g.chess.moves({ verbose: true });
        if (legal.length > 0) {
          const pick = legal[Math.floor(Math.random() * legal.length)];
          acceptAiMove(g, pick.from, pick.to, pick.promotion);
        }
      }
    } finally {
      const current = aiGameRef.current;
      if (canApplyAiReply(current, g.sessionKey, g.uciMoves.length) && current) commitAiState({ ...current, thinking: false });
    }
  };

  useEffect(() => {
    setIsInActiveGame(status === 'active' || status === 'playing_ai' || status === 'waiting_opponent');
    return () => setIsInActiveGame(false);
  }, [status, setIsInActiveGame]);

  // Warn player when leaving an active short (<10m) game that cannot be recovered from Home
  useEffect(() => {
    if (status !== 'active' || !match || Number(match.initialSeconds ?? 0) >= 600) return;
    const onUnload = (e: BeforeUnloadEvent) => {
      e.preventDefault();
      e.returnValue = 'Short games (<10 min) cannot be resumed from Home after leaving.';
    };
    window.addEventListener('beforeunload', onUnload);
    return () => window.removeEventListener('beforeunload', onUnload);
  }, [status, match]);

  // Reset match-scoped guards when switching requestedMatchId
  useEffect(() => {
    if (!requestedMatchId) return;
    lastRevisionRef.current = 0;
    prevPlyRef.current = 0;
    readySentKeyRef.current = null;
    endedHandledRef.current = null;
    setManualFlipOverride(null);
    setErrorMsg(null);
    if (!match || match.id !== requestedMatchId) {
      setStatus('fetching_match');
    }
  }, [requestedMatchId]);

  const applyMatchRef = useRef(applyAuthoritativeMatch);
  applyMatchRef.current = applyAuthoritativeMatch;

  // Hydrate match via authoritative REST whenever requestedMatchId & user.id are ready (runs ONCE per match)
  useEffect(() => {
    if (!requestedMatchId) return;
    if (authLoading) return;
    if (!user?.id) {
      nav(`/login?next=${encodeURIComponent(`/play?matchId=${requestedMatchId}`)}`);
      return;
    }
    let cancelled = false;
    apiRequest<any>(`/api/v1/matches/${encodeURIComponent(requestedMatchId)}`)
      .then((res) => {
        if (!cancelled && res?.id) applyMatchRef.current(res, res.status === 'completed');
      })
      .catch((e: any) => {
        if (!cancelled) {
          if (e?.status === 404) {
            setStatus('idle');
            setMatch(null);
            setInfoMsg('This match is no longer active (it may have been aborted).');
          } else {
            setStatus('error');
            setErrorMsg(e?.message ?? 'Could not load match state.');
          }
        }
      });
    return () => { cancelled = true; };
  }, [requestedMatchId, authLoading, user?.id, nav]);

  // React to global abort events
  useEffect(() => {
    if (!lastAbortedMatchId) return;
    if (match?.id === lastAbortedMatchId || requestedMatchId === lastAbortedMatchId) {
      setMatch(null);
      setStatus('idle');
      setOpponentDiscSeconds(null);
      setResultOpen(false);
      setDrawIncoming(false);
      setDrawSent(false);
      setInfoMsg('Game aborted before both sides completed a move. No ratings or history saved.');
      clearLastAbortedMatchId();
    }
  }, [lastAbortedMatchId, match?.id, requestedMatchId, clearLastAbortedMatchId]);

  // Subscribe to Socket.IO events on the shared connection
  useEffect(() => {
    if (!user || !socket) return;
    const s = socket;

    const joinIfNeeded = () => {
      if (requestedMatchId) {
        s.emit('match:join', { matchId: requestedMatchId });
      }
    };
    if (s.connected) {
      joinIfNeeded();
      if (queueRef.current && !requestedMatchId) s.emit('matchmaking:join', queueRef.current);
    }

    const onConnect = () => {
      setErrorMsg(null);
      readySentKeyRef.current = null;
      joinIfNeeded();
      if (queueRef.current && !requestedMatchId) s.emit('matchmaking:join', queueRef.current);
    };
    const onDisconnect = () => {
      if (queueRef.current) { clearOffer(); setServerWaking(true); }
    };
    const onConnectErr = (err: Error) => {
      if (queueRef.current) setServerWaking(true);
      else setErrorMsg(`Connection error: ${err.message}`);
    };
    const onErr = (err: any) => {
      if (acceptedOfferRef.current) clearOffer();
      setErrorMsg(err?.message ?? 'Action rejected by server.');
    };
    const onQueued = () => {
      if (!queueRef.current) return;
      clearOffer(); setServerWaking(false); setStatus('queued'); setErrorMsg(null); setInfoMsg(null);
    };
    const onFallbackReady = (data: AiOffer) => {
      if (!queueRef.current || queueRef.current.humanOnly || !data?.offerId || !data.aiOpponent?.id) return;
      offerRef.current = data; setAiOffer(data); setAcceptingAi(false);
    };
    const onMatched = (data: any) => {
      clearQueue();
      lastRevisionRef.current = 0;
      prevPlyRef.current = 0;
      readySentKeyRef.current = null;
      setManualFlipOverride(null);
      applyMatchRef.current(data);
    };
    const onStarted = (data: any) => {
      setInfoMsg(null);
      setOpponentDiscSeconds(null);
      applyMatchRef.current(data);
    };
    const onAiMatched = (data: any) => {
      if (!queueRef.current || !offerRef.current || !acceptedOfferRef.current ||
          data.offerId !== acceptedOfferRef.current || data.aiOpponent?.id !== offerRef.current.aiOpponent.id) return;
      clearQueue();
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
      setSelectedPreset(preset);
      setWhiteMs(preset.initialSeconds * 1000);
      setBlackMs(preset.initialSeconds * 1000);
      setFlipped(color === 'black');
      setResultOpen(false);
      const game: AiGame = { sessionKey: `web-auto-ai-${crypto.randomUUID()}`, opponent: data.aiOpponent, color, preset, chess: fresh, uciMoves: [], sanMoves: [], thinking: false, outcome: null, terminationReason: null, savedNote: null };
      aiClockRef.current = preset.initialSeconds > 0 ? { white: preset.initialSeconds * 1000, black: preset.initialSeconds * 1000, turn: 'white', startedAt: performance.now() } : null;
      setDrawSent(false); setDrawIncoming(false);
      commitAiState(game);
      setStatus('playing_ai');
      if (color === 'black') void runAiTurn(game);
    };
    const onState = (data: any) => applyMatchRef.current(data);
    const onMoved = (data: any) => applyMatchRef.current(data);
    const onEnded = (data: any) => applyMatchRef.current(data, true);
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
    s.on('disconnect', onDisconnect);
    s.on('error', onErr);
    s.on('matchmaking:queued', onQueued);
    s.on('matchmaking:matched', onMatched);
    s.on('matchmaking:fallback_ready', onFallbackReady);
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
      s.off('disconnect', onDisconnect);
      s.off('error', onErr);
      s.off('matchmaking:queued', onQueued);
      s.off('matchmaking:matched', onMatched);
      s.off('matchmaking:fallback_ready', onFallbackReady);
      s.off('match:started', onStarted);
      s.off('matchmaking:ai_matched', onAiMatched);
      s.off('match:state', onState);
      s.off('match:moved', onMoved);
      s.off('match:ended', onEnded);
      s.off('match:draw_offered', onDrawOffered);
      s.off('match:draw_declined', onDrawDeclined);
      s.off('match:opponent_disconnected', onOppDisc);
      s.off('match:opponent_reconnected', onOppReconn);
    };
  }, [user?.id, socket, requestedMatchId]);

  // Execute premove (active human online game only; auto-cancels if illegal or terminated)
  useEffect(() => {
    if (status !== 'active' || !match || !premove || !myColor) return;
    const fen = match.currentFen || START_FEN;
    const turn = fen.split(' ')[1] === 'b' ? 'black' : 'white';
    if (turn !== myColor) return;
    try {
      const g = new Chess(fen);
      const mv = g.move({ from: premove.from, to: premove.to, promotion: premove.promotion ?? (gPrefs.autoQueen ? 'q' : 'q') });
      if (mv) socket?.emit('match:move', { matchId: match.id, uci: `${mv.from}${mv.to}${mv.promotion ?? ''}` });
    } catch {}
    setPremove(null);
  }, [status, match, premove, myColor, socket, gPrefs.autoQueen]);

  // Clear queued premove on disconnect, termination, or switching matches
  useEffect(() => {
    if (status !== 'active' || !connected) setPremove(null);
  }, [status, connected, requestedMatchId]);

  // Countdown opponent disconnect grace period
  useEffect(() => {
    if (opponentDiscSeconds == null || opponentDiscSeconds <= 0) return;
    const t = setInterval(() => {
      setOpponentDiscSeconds((p) => (p != null && p > 0 ? p - 1 : 0));
    }, 1000);
    return () => clearInterval(t);
  }, [opponentDiscSeconds]);

  // Throttled browser timers may skip callbacks. Always use elapsed time.
  useEffect(() => {
    if (status === 'active' && match?.status === 'active' && humanClockRef.current) {
      let claimed = false;
      const tick = () => {
        const clock = humanClockRef.current;
        if (!clock) return;
        const remaining = readClock(clock, performance.now());
        showClocks(remaining);
        if (remaining[clock.turn] === 0 && !claimed) {
          claimed = true;
          socket?.emit('match:claim_timeout', { matchId: match.id });
        }
      };
      tick();
      const t = setInterval(tick, 250);
      return () => clearInterval(t);
    }
    if (status === 'playing_ai') {
      const t = setInterval(checkAiFlag, 250);
      return () => clearInterval(t);
    }
  }, [status, match, socket]);

  const joinQueue = () => {
    if (!user) {
      nav(`/login?next=/play&tc=${encodeURIComponent(selectedPreset.label)}&mode=${mode}${humanOnly ? '&humanOnly=1' : ''}`);
      return;
    }
    setErrorMsg(null);
    setInfoMsg(null);
    commitAiState(null);
    setDrawSent(false); setDrawIncoming(false);
    setShowPicker(false);
    clearOffer();
    queueRef.current = {
      mode,
      timeCategory: selectedPreset.category,
      timeControlLabel: selectedPreset.label,
      initialSeconds: selectedPreset.initialSeconds,
      incrementSeconds: selectedPreset.incrementSeconds,
      humanOnly,
    };
    setStatus('queued');
    setServerWaking(!socket?.connected);
    if (socket?.connected) socket.emit('matchmaking:join', queueRef.current);
  };

  const leaveQueue = () => { clearQueue(); if (socket?.connected) socket.emit('matchmaking:leave'); setStatus('idle'); };
  const acceptOffer = () => {
    const offer = offerRef.current;
    if (!queueRef.current || !offer || !socket?.connected || acceptedOfferRef.current) return;
    acceptedOfferRef.current = offer.offerId;
    setAcceptingAi(true);
    socket.emit('matchmaking:accept_ai', { offerId: offer.offerId, aiIdentityId: offer.aiOpponent.id }, (ack: any) => {
      if (!ack?.ok && acceptedOfferRef.current === offer.offerId) {
        clearOffer(); setErrorMsg(ack?.message ?? 'AI offer expired. Still searching for a human.');
      }
    });
  };
  const declineOffer = () => {
    const offer = offerRef.current;
    if (offer && socket?.connected) socket.emit('matchmaking:decline_ai', { offerId: offer.offerId, aiIdentityId: offer.aiOpponent.id });
    clearOffer();
  };
  useEffect(() => {
    if (status !== 'queued') return;
    const timer = window.setTimeout(() => { if (!socket?.connected) setServerWaking(true); }, 8000);
    return () => window.clearTimeout(timer);
  }, [status, connected, socket]);


  const handleMove = (from: string, to: string, promotion?: string) => {
    if (status === 'active' && match && myColor) {
      socket?.emit('match:move', { matchId: match.id, uci: `${from}${to}${promotion ?? ''}` });
      return;
    }
    const current = aiGameRef.current;
    if (status === 'playing_ai' && current && !current.thinking && !current.outcome && current.chess.turn() === (current.color === 'white' ? 'w' : 'b')) {
      if (acceptAiMove(current, from, to, promotion ?? 'q') && aiGameRef.current) {
        void runAiTurn(aiGameRef.current);
      }
    }
  };

  const fen = aiGame ? aiGame.chess.fen() : (match?.currentFen || START_FEN);
  const turn: 'white' | 'black' = fen.split(' ')[1] === 'b' ? 'black' : 'white';
  const myTurn =
    (status === 'active' && myColor !== null && turn === myColor) ||
    (status === 'playing_ai' && Boolean(aiGame && !aiGame.thinking && turn === myColor));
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
  const outcomeVal = aiGame?.outcome ?? match?.outcome;
  const outcomeTitle = useMemo(() => {
    if (status !== 'ended') return '';
    if (outcomeVal === 'draw') return 'Draw';
    const won = (outcomeVal === 'white_win' && myColor === 'white') || (outcomeVal === 'black_win' && myColor === 'black');
    return won ? 'Victory!' : 'Defeat';
  }, [status, outcomeVal, myColor]);
  const moveItems = useMemo(() => {
    if (aiGame) return aiGame.sanMoves.map((san, idx) => ({ ply: idx + 1, san }));
    return (match?.moves ?? []).map((m: any, idx: number) => ({ ply: m.ply ?? idx + 1, san: m.san }));
  }, [aiGame, match]);

  // Explicit loading / error state when opening a specific match URL (NEVER flashes 15:00 idle screen!)
  if (status === 'fetching_match' || (requestedMatchId && authLoading)) {
    return (
      <div className="card" style={{ maxWidth: 480, margin: '48px auto', textAlign: 'center', padding: 28 }}>
        <div style={{ fontSize: '1.1rem', fontWeight: 800, marginBottom: 6 }}>Loading Match…</div>
        <div className="small secondary">Syncing player colors, time control, and authoritative board state.</div>
      </div>
    );
  }
  if (status === 'error') {
    return (
      <div className="card" style={{ maxWidth: 480, margin: '48px auto', textAlign: 'center', padding: 28 }}>
        <div className="notice notice-error" style={{ marginBottom: 14 }}>{errorMsg ?? 'Could not load match.'}</div>
        <Link to="/" className="btn btn-primary">Return Home</Link>
      </div>
    );
  }

  const meMeta = {
    id: user?.id,
    avatarVersion: (user?.profile as any)?.avatarVersion ?? 0,
    displayName: user?.profile.displayName ?? 'Your profile',
    countryCode: user?.profile.countryCode ?? 'UN',
    rating: aiGame ? (aiGame.humanRatingAfter ?? user?.profile.aiPracticeRatings?.[aiGame.preset.category]?.rating ?? 1200) : (user?.ratings?.[selectedPreset.category]?.rating ?? 1200),
    isAi: false,
  };
  const pWhite = aiGame
    ? (aiGame.color === 'white' ? meMeta : { id: aiGame.opponent.id, avatarVersion: 0, displayName: aiGame.opponent.displayName, countryCode: aiGame.opponent.countryCode, rating: aiGame.opponent.rating, isAi: true })
    : (match?.participants?.white ?? (status === 'idle' || status === 'queued' ? meMeta : { displayName: 'Loading…', countryCode: 'UN', rating: 0, avatarVersion: 0, isAi: false }));
  const pBlack = aiGame
    ? (aiGame.color === 'black' ? meMeta : { id: aiGame.opponent.id, avatarVersion: 0, displayName: aiGame.opponent.displayName, countryCode: aiGame.opponent.countryCode, rating: aiGame.opponent.rating, isAi: true })
    : (match?.participants?.black ?? { displayName: status === 'idle' || status === 'queued' ? 'Opponent' : 'Loading…', countryCode: 'UN', rating: 0, avatarVersion: 0, isAi: false });

  const topSide: 'white' | 'black' = flipped ? 'white' : 'black';
  const botSide: 'white' | 'black' = flipped ? 'black' : 'white';
  const topPlayer = topSide === 'white' ? pWhite : pBlack;
  const botPlayer = botSide === 'white' ? pWhite : pBlack;
  const topMs = status === 'idle' || status === 'queued' ? selectedPreset.initialSeconds * 1000 : (topSide === 'white' ? whiteMs : blackMs);
  const botMs = status === 'idle' || status === 'queued' ? selectedPreset.initialSeconds * 1000 : (botSide === 'white' ? whiteMs : blackMs);
  const topCaps = topSide === 'white' ? mat.whiteCaptured : mat.blackCaptured;
  const botCaps = botSide === 'white' ? mat.whiteCaptured : mat.blackCaptured;
  const topAdv = topSide === 'white' ? mat.whiteAdv : mat.blackAdv;
  const botAdv = botSide === 'white' ? mat.whiteAdv : mat.blackAdv;

  const isPlaying = status === 'active' || status === 'playing_ai';
  const scoreLabel = outcomeVal === 'white_win' ? '1 – 0' : outcomeVal === 'black_win' ? '0 – 1' : '½ – ½';

  return (
    <div>
      {errorMsg && <div className="notice notice-error" style={{ marginBottom: 12 }}>{errorMsg}</div>}
      {infoMsg && <div className="notice" style={{ marginBottom: 10 }}>{infoMsg}</div>}
      {opponentDiscSeconds != null && status === 'active' && (
        <div className="notice notice-warn" style={{ marginBottom: 10 }}>
          Opponent disconnected — {opponentDiscSeconds > 0 ? `${opponentDiscSeconds}s grace remaining.` : 'adjudicating…'}
        </div>
      )}
      {aiGame && status === 'playing_ai' && (
        <div className="notice tiny" style={{ marginBottom: 10 }}>
          No human opponent matched within the search window — automatically matched with{' '}
          <strong>{aiGame.opponent.displayName}</strong> <span className="badge badge-ai">AI</span>. Affects your separate <strong>AI Competitive</strong> rating; AI opponent rating is <strong>Fixed</strong>. Official Human rating is unaffected.
        </div>
      )}

      <div className="play-layout">
        <div className="board-col">
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
            <h1 style={{ margin: 0, fontSize: '1.3rem', fontWeight: 800 }}>
              {match ? `${selectedPreset.label} · You play ${myColor ? (myColor[0].toUpperCase() + myColor.slice(1)) : '…'}` : 'Play Chess'}
            </h1>
            <span className={`badge ${connected ? 'badge-ok' : ''}`}>
              {user ? (connected ? 'Online' : 'Reconnecting…') : 'Sign in to play'}
            </span>
          </div>

          <div className="player-bar">
            <div className="player-meta">
              <PlayerAvatar userId={topPlayer.id} avatarVersion={topPlayer.avatarVersion} displayName={topPlayer.displayName} isAi={Boolean(topPlayer.isAi)} size={36} />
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
            allowPremove={gPrefs.enablePremoves && status === 'active' && !myTurn && Boolean(myColor)}
            premove={premove}
            lastMove={lastMove}
            interactionMode={gPrefs.interactionMode}
            autoQueen={gPrefs.autoQueen}
            animateMoves={gPrefs.animateMoves}
            onMove={handleMove}
            onPremove={(f, t, promo) => setPremove({ from: f, to: t, promotion: promo })}
            onCancelPremove={() => setPremove(null)}
          />

          <div className="player-bar">
            <div className="player-meta">
              <PlayerAvatar userId={botPlayer.id} avatarVersion={botPlayer.avatarVersion} displayName={botPlayer.displayName} isAi={Boolean(botPlayer.isAi)} isMe={botPlayer.id === user?.id} size={36} />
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
            <div className={`player-clock ${isPlaying && turn === botSide ? 'active' : ''} ${isPlaying && botMs < 20000 ? 'low' : ''}`}>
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
                  {humanOnly ? 'Waiting strictly for a human opponent.' : 'Human-first queue. You may choose an AI opponent if offered.'}
                </div>
                {serverWaking && <div className="notice small" role="status">Server may be waking up. Retrying connection; your search starts when connected. <button className="btn btn-sm" onClick={() => socket?.connect()}>Retry connection</button></div>}
                {aiOffer && !humanOnly && (
                  <div className="card card-tight" role="status">
                    <strong>AI opponent available: {aiOffer.aiOpponent.displayName} ({Math.round(aiOffer.aiOpponent.rating)})</strong>
                    <p className="tiny muted">Affects only your AI Competitive rating. Human rating stays unchanged.</p>
                    <button className="btn btn-primary btn-sm btn-block" disabled={acceptingAi || !connected} onClick={acceptOffer}>{acceptingAi ? 'Accepting…' : 'Play AI Opponent'}</button>
                    <button className="btn btn-sm btn-block" disabled={acceptingAi} onClick={declineOffer}>Continue Searching</button>
                  </div>
                )}
                <button className="btn btn-danger btn-sm btn-block" onClick={leaveQueue}>Cancel Search</button>
              </div>
            )}
            <label className="tiny secondary" style={{ display: 'flex', gap: 7, alignItems: 'center', cursor: 'pointer' }}>
              <input type="checkbox" checked={humanOnly} disabled={status === 'queued'} onChange={(e) => setHumanOnly(e.target.checked)} />
              Human Only (never offer AI)
            </label>
            <Link to="/rooms" className="btn btn-block"><Users size={16} /> Play a Friend</Link>
            <button className="btn btn-block" disabled={status === 'queued'} onClick={() => setShowCustom(!showCustom)}>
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
          </div>
        ) : (
          <div className="side-panel">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <strong>
                {aiGame ? `${aiGame.preset.label} · vs AI` : `${selectedPreset.label} · ${match?.mode?.replace('_', ' ') ?? ''}`}
              </strong>
              <button className="btn btn-sm btn-ghost" onClick={() => { const next = !flipped; setFlipped(next); setManualFlipOverride(next); }} title="Flip board">
                <RotateCw size={15} />
              </button>
            </div>
            {status === 'waiting_opponent' && (
              <div className="notice tiny">Waiting for opponent… Clocks are paused until both players finish initializing.</div>
            )}
            {aiGame?.thinking && <div className="tiny muted">Opponent thinking…</div>}
            {status === 'ended' && aiGame?.savedNote && <div className="notice tiny">{aiGame.savedNote}</div>}
            {status === 'ended' && (
              <button className="btn btn-primary btn-block" onClick={() => setResultOpen(true)}>View Result ({scoreLabel})</button>
            )}
            {premove && (
              <div className="notice tiny" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
                <span>Premove queued: {premove.from}→{premove.to}</span>
                <button className="btn btn-sm btn-ghost" onClick={() => setPremove(null)}>Clear</button>
              </div>
            )}
            {drawIncoming && status === 'active' && (
              <div className="notice">
                Opponent offered a draw.
                <div style={{ display: 'flex', gap: 6, marginTop: 6 }}>
                  <button className="btn btn-primary btn-sm" onClick={() => socket?.emit('match:accept_draw', { matchId: match.id })}>Accept</button>
                  <button className="btn btn-sm" onClick={() => { socket?.emit('match:decline_draw', { matchId: match.id }); setDrawIncoming(false); }}>Decline</button>
                </div>
              </div>
            )}

            <MoveList moves={moveItems} height={240} emptyText={status === 'waiting_opponent' ? 'Game starts momentarily…' : 'Make a move to begin'} />

            {(isPlaying || status === 'waiting_opponent') && (
              <div style={{ display: 'grid', gridTemplateColumns: status === 'active' ? '1fr 1fr' : '1fr', gap: 8 }}>
                {status === 'active' && (
                  <button className="btn btn-sm" disabled={drawSent} onClick={() => { socket?.emit('match:offer_draw', { matchId: match.id }); setDrawSent(true); }}>
                    <Handshake size={15} /> {drawSent ? 'Draw Sent' : 'Draw'}
                  </button>
                )}
                <button className="btn btn-danger btn-sm" onClick={() => setResignPrompt(true)}>
                  <Flag size={15} /> {(match?.moves?.length ?? 0) < 2 && (status === 'active' || status === 'waiting_opponent') ? 'Abort' : 'Resign'}
                </button>
              </div>
            )}
            {status === 'ended' && (
              <button className="btn btn-sm btn-block" onClick={() => { clearQueue(); setStatus('idle'); setMatch(null); commitAiState(null); setDrawSent(false); setDrawIncoming(false); setResultOpen(false); nav('/play', { replace: true }); }}>
                New Game
              </button>
            )}
          </div>
        )}
      </div>

      {resignPrompt && (
        <div className="modal-backdrop" onClick={() => setResignPrompt(false)}>
          <div className="modal-card" onClick={(e) => e.stopPropagation()}>
            <h3 style={{ marginTop: 0 }}>
              {(match?.moves?.length ?? 0) < 2 && (status === 'active' || status === 'waiting_opponent') ? 'Abort Game?' : 'Confirm Resignation'}
            </h3>
            <p className="secondary small">
              {(match?.moves?.length ?? 0) < 2 && (status === 'active' || status === 'waiting_opponent')
                ? 'Neither player has completed a move yet. Aborting records no win, loss, rating change, or history.'
                : 'Are you sure you want to resign this match?'}
            </p>
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8 }}>
              <button className="btn" onClick={() => setResignPrompt(false)}>Cancel</button>
              <button className="btn btn-danger" onClick={() => {
                if ((status === 'active' || status === 'waiting_opponent') && match) socket?.emit('match:resign', { matchId: match.id });
                else if (aiGame) {
                  const current = aiGameRef.current;
                  if (current && !checkAiFlag()) endAi(current, current.color === 'white' ? 'black_win' : 'white_win', 'resignation');
                }
                setResignPrompt(false);
              }}>
                {(match?.moves?.length ?? 0) < 2 && (status === 'active' || status === 'waiting_opponent') ? 'Abort Game' : 'Resign Match'}
              </button>
            </div>
          </div>
        </div>
      )}

      <PostGameResultModal
        open={resultOpen && status === 'ended' && Boolean(match || aiGame)}
        onClose={() => setResultOpen(false)}
        title={outcomeTitle}
        outcomeKind={outcomeVal === 'draw' ? 'draw' : (outcomeVal === 'aborted' ? 'abort' : ((outcomeVal === 'white_win' && myColor === 'white') || (outcomeVal === 'black_win' && myColor === 'black') ? 'victory' : 'defeat'))}
        outcome={outcomeVal}
        myColor={myColor}
        terminationReason={aiGame?.terminationReason ?? match?.terminationReason ?? null}
        scoreLabel={scoreLabel}
        whiteName={pWhite.displayName}
        blackName={pBlack.displayName}
        whiteMeta={{
          id: pWhite.id,
          displayName: pWhite.displayName,
          countryCode: pWhite.countryCode,
          avatarVersion: pWhite.avatarVersion,
          rating: pWhite.rating ? Math.round(pWhite.rating) : null,
          isAi: Boolean(pWhite.isAi),
          fixedRating: Boolean(pWhite.isAi),
        }}
        blackMeta={{
          id: pBlack.id,
          displayName: pBlack.displayName,
          countryCode: pBlack.countryCode,
          avatarVersion: pBlack.avatarVersion,
          rating: pBlack.rating ? Math.round(pBlack.rating) : null,
          isAi: Boolean(pBlack.isAi),
          fixedRating: Boolean(pBlack.isAi),
        }}
        timeControlLabel={aiGame ? aiGame.preset.label : selectedPreset.label}
        ratingScopeLabel={
          aiGame
            ? (aiGame.savedMatchId ? 'AI Competitive (AI Fixed)' : aiGame.savedNote ?? 'AI Competitive · Saving…')
            : ['pending_verification', 'flagged'].includes(match?.fairPlayStatus)
              ? 'Human rating held — fair-play verification pending'
              : match?.fairPlayStatus === 'invalidated' || match?.status === 'invalidated'
                ? 'Unrated — fair-play invalidation'
                : match?.ratingScope === 'human_competitive'
                  ? 'Rated · Human'
                  : match?.mode === 'ranked_online'
                    ? 'Unrated — result not eligible for Human rating'
                    : 'Casual / Friend (Unrated)'
        }
        ratingDelta={aiGame ? aiGame.humanRatingDelta : (myColor === 'white' ? match?.ratingDeltaWhite : match?.ratingDeltaBlack)}
        ratingBefore={aiGame ? aiGame.humanRatingBefore : (myColor === 'white' ? match?.whiteRatingBefore : match?.blackRatingBefore)}
        ratingAfter={aiGame ? aiGame.humanRatingAfter : (myColor === 'white' ? match?.whiteRatingAfter : match?.blackRatingAfter)}
        xpAwarded={aiGame ? undefined : (myColor === 'white' ? match?.xpAwardedWhite : match?.xpAwardedBlack)}
        apAwarded={aiGame ? undefined : (myColor === 'white' ? match?.apAwardedWhite : match?.apAwardedBlack)}
        opening={match?.openingName}
        moveCount={moveItems.length}
        pgn={aiGame ? aiGame.chess.pgn() : (match?.pgn ?? '')}
        reviewHref={aiGame ? (aiGame.savedMatchId ? `/review?matchId=${encodeURIComponent(aiGame.savedMatchId)}` : undefined) : (match?.id ? `/review?matchId=${encodeURIComponent(match.id)}` : undefined)}
        analysisHref="/analysis"
        opponentProfileHref={aiGame ? `/ai/${aiGame.opponent.id}` : (myColor === 'white' ? (match?.blackUserId ? `/profile/${match.blackUserId}` : undefined) : (match?.whiteUserId ? `/profile/${match.whiteUserId}` : undefined))}
        onNewGame={() => { clearQueue(); setStatus('idle'); setMatch(null); commitAiState(null); setDrawSent(false); setDrawIncoming(false); setResultOpen(false); nav('/play', { replace: true }); }}
      />
    </div>
  );
};
