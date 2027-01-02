import { MatchChat } from '../components/MatchChat';
import './matchmaking.css';
import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { Link, useLocation, useNavigate, useSearchParams } from 'react-router-dom';
import { Chess } from 'chess.js';
import { ChevronDown, Flag, Handshake, RotateCw, SlidersHorizontal, Swords, Users } from 'lucide-react';
import { ACTIVE_MATCH_KEY, apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { useRealtime } from '../services/realtimeContext';
import { soundService } from '../services/soundService';
import { ChessBoard, computeCapturedMaterial, pieceUrl } from '../components/ChessBoard';
import { ChessWaitingSkeleton } from '../components/ChessWaitingSkeleton';
import { CountryFlag } from '../components/CountryFlag';
import { MoveList } from '../components/MoveList';
import { useMoveInspection } from '../chess/useMoveInspection';
import { moveStartFromFen } from '../chess/moveStart';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { PostGameResultModal, formatTerminationReason } from '../components/PostGameResultModal';
import { CATEGORY_LABEL, classifyTimeControl, validCategory, type RatedCategory } from '../chess/timeCategory';
import { resolvePremove } from '../chess/premove';
import { advanceOnlineFen, classifyOnlinePremoveSnapshot, onlinePositionKey, type PendingPosition } from '../chess/onlinePremoveSnapshot';
import { usePremoveQueue } from '../utils/usePremoveQueue';
import { useGameControls, vibrateMove } from '../utils/useGameControls';
import { GameSettingsMenu, VoiceChessStatus } from '../components/GameSettingsMenu';
import { disconnectDeadline, disconnectSeconds, snapshotDisconnectDeadline } from '../chess/disconnectCountdown';
import { readClock, serverClockSnapshot, type RunningClock } from '../chess/onlineAiGame';
import { rematchMode, validateRematchResponse } from '../chess/onlineRematch';
import { loadPlayPref, savePlayPref, rememberRecentTimeControl } from '../utils/playPrefs';

type TimeCat = RatedCategory;
type PageState =
  | 'idle'
  | 'queued'
  | 'fetching_match'
  | 'waiting_opponent'
  | 'active'
  | 'settling'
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
  { label: '30+0', category: 'rapid', initialSeconds: 1800, incrementSeconds: 0 },
  { label: '60+0', category: 'classical', initialSeconds: 3600, incrementSeconds: 0 },
];

const START_FEN = new Chess().fen();

function fmtClock(ms: number): string {
  const s = Math.max(0, Math.floor(ms / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}
function presetFromMatch(m: any): TimePreset {
  const initSec = Number(m?.initialSeconds ?? 0);
  const incSec = Number(m?.incrementSeconds ?? 0);
  const label = String(m?.timeControlLabel || `${Math.floor(initSec / 60)}+${incSec}`);
  const hit = PRESETS.find((p) => p.label === label && p.initialSeconds === initSec && p.incrementSeconds === incSec);
  if (hit && !validCategory(m?.timeCategory)) return hit;
  return {
    label,
    category: (m?.timeCategory && ['bullet', 'blitz', 'rapid', 'classical'].includes(m.timeCategory)
      ? m.timeCategory
      : classifyTimeControl(initSec, incSec)) as TimeCat,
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
interface QueueRequest {
  mode: 'ranked' | 'casual';
  timeCategory: TimeCat;
  timeControlLabel: string;
  initialSeconds: number;
  incrementSeconds: number;
  humanOnly: false;
  serverAi: true;
}

export const PlayOnlinePage: React.FC = () => {
  const { user, token } = useAuth();
  // A verified account refresh keeps its session; an identity or credential
  // change must never reuse that account's board, clock or pending moves.
  return <PlayOnlineSession key={JSON.stringify([user?.id ?? null, token ?? null])} />;
};

const PlayOnlineSession: React.FC = () => {
  const { user, token, loading: authLoading, refreshUser } = useAuth();
  const waitingForAuth = !user?.id && authLoading;
  const {
    socket,
    connected,
    setIsInActiveGame,
    lastAbortedMatchId,
    lastAbortedMatchReason,
    clearLastAbortedMatchId,
  } = useRealtime();
  const [params] = useSearchParams();
  const location = useLocation();
  const nav = useNavigate();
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
        return { label: `${min}+${inc}`, category: classifyTimeControl(min * 60, inc), initialSeconds: min * 60, incrementSeconds: inc };
      }
    }
    if (routeHint && requestedMatchId && (routeHint.id === requestedMatchId || routeHint.matchId === requestedMatchId)) {
      return presetFromMatch(routeHint);
    }
    const saved = loadPlayPref();
    return PRESETS.find((p) => p.label === saved.label) ?? saved;
  }, [params, routeHint, requestedMatchId]);

  const [status, setStatus] = useState<PageState>(() => (requestedMatchId ? 'fetching_match' : 'idle'));
  const [selectedPreset, setSelectedPreset] = useState<TimePreset>(initialPreset);
  const [showPicker, setShowPicker] = useState(false);
  const [showCustom, setShowCustom] = useState(false);
  const [customMin, setCustomMin] = useState(10);
  const [customInc, setCustomInc] = useState(5);
  const mode = 'ranked' as const;
  const [acceptingAi, setAcceptingAi] = useState(false);
  const [serverWaking, setServerWaking] = useState(false);
  const queueRef = useRef<QueueRequest | null>(null);
  const offerRef = useRef<AiOffer | null>(null);
  const acceptedOfferRef = useRef<string | null>(null);
  const acceptanceTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const clearOffer = () => {
    offerRef.current = null; acceptedOfferRef.current = null;
    if (acceptanceTimerRef.current !== null) clearTimeout(acceptanceTimerRef.current);
    acceptanceTimerRef.current = null;
    setAcceptingAi(false);
  };
  const clearQueue = () => { queueRef.current = null; clearOffer(); setServerWaking(false); };
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [infoMsg, setInfoMsg] = useState<string | null>(null);
  const [opponentDiscSeconds, setOpponentDiscSeconds] = useState<number | null>(null);
  const opponentDiscDeadlineRef = useRef<number | null>(null);
  const setOpponentDisconnectDeadline = useCallback((deadline: number | null) => {
    opponentDiscDeadlineRef.current = deadline;
    setOpponentDiscSeconds(disconnectSeconds(deadline, performance.now()));
  }, []);
  const [match, setMatch] = useState<any | null>(() => {
    if (routeHint && requestedMatchId && (routeHint.id === requestedMatchId || routeHint.matchId === requestedMatchId)) {
      return routeHint;
    }
    return null;
  });
  const humanClockRef = useRef<RunningClock | null>(null);
  const currentMatchIdRef = useRef<string | null>(requestedMatchId);
  const [flipped, setFlipped] = useState(false);
  const [manualFlipOverride, setManualFlipOverride] = useState<boolean | null>(null);
  const [drawIncoming, setDrawIncoming] = useState(false);
  const [drawSent, setDrawSent] = useState(false);
  const [whiteMs, setWhiteMs] = useState(initialPreset.initialSeconds * 1000);
  const [blackMs, setBlackMs] = useState(initialPreset.initialSeconds * 1000);
  const lowTimeWarningRef=useRef<string|null>(null);
  const [resignPrompt, setResignPrompt] = useState(false);
  const [resultOpen, setResultOpen] = useState(false);
  const [rematchPending, setRematchPending] = useState(false);
  const [rematchNotice, setRematchNotice] = useState<string | null>(null);
  const rematchRef = useRef<{ busy: boolean; timer?: ReturnType<typeof setTimeout> }>({ busy: false });
  useLayoutEffect(() => {
    rematchRef.current = { busy: false };
    setRematchPending(false);
    setRematchNotice(null);
    return () => {
      if (rematchRef.current.timer) clearTimeout(rematchRef.current.timer);
      rematchRef.current = { busy: false };
    };
  }, [user?.id, token, requestedMatchId, match?.id]);
  const requestRematch = async () => {
    const source = match;
    const owner = user?.id;
    const mode = rematchMode(source, owner);
    const current = rematchRef.current;
    if (!mode || !owner || current.busy || status !== 'ended') return;
    current.busy = true;
    setRematchPending(true);
    setRematchNotice('Requesting rematch…');
    const stillCurrent = () => rematchRef.current === current && currentMatchIdRef.current === source.id;
    try {
      const response = await apiRequest(`/api/v1/matches/${encodeURIComponent(source.id)}/rematch`, {
        method: 'POST', body: { mode },
      });
      if (!stillCurrent()) return;
      const verified = validateRematchResponse(response, source, owner, mode);
      if (verified.kind === 'matched') {
        setResultOpen(false);
        nav(`/play?matchId=${encodeURIComponent(verified.match.id)}`, { state: { matchHint: verified.match } });
        return;
      }
      setRematchNotice('Rematch requested. Waiting for opponent consent…');
      current.timer = setTimeout(() => {
        if (!stillCurrent()) return;
        current.busy = false;
        setRematchPending(false);
        setRematchNotice('Rematch expired or not accepted. You can try again.');
      }, verified.waitMs);
    } catch (err: any) {
      if (!stillCurrent()) return;
      current.busy = false;
      setRematchPending(false);
      setRematchNotice(err?.message ?? 'Could not request a rematch. Please retry.');
    }
  };
  const premoves = usePremoveQueue();
  const [pendingMove, setPendingMove] = useState(false);
  const pendingRef = useRef<(PendingPosition & { timer: ReturnType<typeof setTimeout> | null }) | null>(null);
  const confirmedRef = useRef<{ id: string; fen: string; ply: number; active: boolean } | null>(null);
  const readyPremoveRef = useRef<string | null>(null);
  const confirmKey = (state: {id:string;fen:string;ply:number}) => `${state.id}:${state.ply}:${state.fen}`;
  const clearPending = useCallback(() => {
    if (pendingRef.current?.timer) clearTimeout(pendingRef.current.timer);
    pendingRef.current = null; setPendingMove(false);
  }, []);
  const resetQueuedMoves = useCallback(() => { readyPremoveRef.current = null; premoves.clear(); }, [premoves.clear]);
  useEffect(() => () => { if (pendingRef.current?.timer) clearTimeout(pendingRef.current.timer); }, []);
  const moveHandlerRef = useRef<(f:string,t:string,p?:string)=>boolean>(()=>false);

  useEffect(() => {
    if (!requestedMatchId) setSelectedPreset(initialPreset);
  }, [initialPreset, requestedMatchId]);

  // Derive local player color STRICTLY from server whitePlayerId/blackPlayerId vs authenticated user.id.
  // NEVER default to 'white' when participant data is missing!
  const myColor = useMemo(() => deriveColor(match, user?.id), [match, user?.id]);
  const controlFen = match?.currentFen || START_FEN;
  const controls = useGameControls({
    sessionKey: match?.id ?? requestedMatchId, active: status === 'active' && connected,
    voiceEligible: selectedPreset.initialSeconds >= 600, canMove: Boolean(myColor) && status === 'active' && connected && !pendingMove &&
      ((controlFen.split(' ')[1] === 'w') === (myColor === 'white')), fen: controlFen,
    move: (f,t,p) => moveHandlerRef.current(f,t,p),
  });
  const gPrefs = controls.prefs;

  useEffect(()=>{
    if(status!=='active'||!match?.id||!myColor)return;
    const myMs=myColor==='white'?whiteMs:blackMs;
    if(myMs>0&&myMs<=20000&&lowTimeWarningRef.current!==match.id){
      lowTimeWarningRef.current=match.id;
      soundService.playLowTime?.();
      vibrateMove(gPrefs.vibration);
    }
  },[status,match?.id,myColor,whiteMs,blackMs,gPrefs.vibration]);

  // Synchronize board orientation with confirmed assigned color unless user clicked Flip
  useEffect(() => {
    if (myColor && manualFlipOverride === null) {
      setFlipped(myColor === 'black');
    }
  }, [myColor, manualFlipOverride]);

  const applyAuthoritativeMatch = useCallback((payload: any, endedFlag = false, source: 'state' | 'move' | 'other' = 'other') => {
    const m = payload?.match ?? payload;
    const mid = m?.id ?? m?.matchId;
    if (!mid || !user?.id) return;
    if (requestedMatchId && mid !== requestedMatchId && status !== 'queued' && status !== 'idle') {
      return; // Ignore stale events from a previous match
    }

    if (currentMatchIdRef.current && currentMatchIdRef.current !== mid && !queueRef.current) return;
    const incomingRev = Number(m.revision ?? 0);
    const incomingPly = Array.isArray(m.moves) ? m.moves.length : Number(m.plyCount ?? 0);
    // Reject stale revisions unless the match is terminating
    if (incomingRev > 0 && incomingRev < lastRevisionRef.current) {
      return;
    }
    if (incomingRev > lastRevisionRef.current) lastRevisionRef.current = incomingRev;

    if (endedHandledRef.current === mid && ['active', 'waiting_for_players', 'settling'].includes(m.status)) return;
    if (status === 'settling' && currentMatchIdRef.current === mid && ['active','waiting_for_players'].includes(m.status)) return;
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
    const nextFen = merged.currentFen || START_FEN;
    const previous = confirmedRef.current;
    if (previous && previous.id === mid && incomingPly < previous.ply) return;
    const nextConfirmed = { id: mid, fen: nextFen, ply: incomingPly, active: merged.status === 'active' };
    confirmedRef.current = nextConfirmed;
    const discDeadline = snapshotDisconnectDeadline(merged, assigned, performance.now());
    if (discDeadline !== undefined) setOpponentDisconnectDeadline(discDeadline);
    else if (!previous || previous.id !== mid) setOpponentDisconnectDeadline(null);
    const lastMove = Array.isArray(m.moves) ? m.moves[incomingPly - 1] : null;
    const lastUci = typeof lastMove === 'string' ? lastMove : lastMove?.uci;
    const decision = classifyOnlinePremoveSnapshot({
      previous, next: nextConfirmed, source, pending: pendingRef.current,
      lastUci, myColor: assigned, ended: endedFlag,
    });
    if (decision === 'clear') {
      resetQueuedMoves(); clearPending();
    } else if (decision === 'confirm') {
      clearPending(); // Keep any remaining premoves for later opponent turns.
    } else if (decision === 'ready') {
      clearPending();
      readyPremoveRef.current = confirmKey(nextConfirmed);
    }
    // An unchanged state (e.g. a draw offer) is not a move or a resync.
    // Keep both queued intents and any unconfirmed submission intact.

    if (incomingPly > prevPlyRef.current) {
      const lastSan = String(m.moves?.[incomingPly - 1]?.san ?? '');
      if (lastSan.includes('#') || endedFlag) soundService.playGameEnd();
      else if (lastSan.includes('+')) soundService.playCheck();
      else if (lastSan.includes('O-O')) soundService.playCastle();
      else if (lastSan.includes('x')) soundService.playCapture();
      else soundService.playMove();
      if (source === 'move') vibrateMove(gPrefs.vibration);
      prevPlyRef.current = incomingPly;
    }
    const offeredBy = merged.drawOfferedBy;
    setDrawSent(merged.status === 'active' && offeredBy === user.id);
    setDrawIncoming(merged.status === 'active' && Boolean(offeredBy && offeredBy !== user.id));

    // Authoritative time control ALWAYS overrides any client default (e.g., 5+0 never shows 15:00!)
    const serverPreset = presetFromMatch(merged);
    setSelectedPreset(serverPreset);
    currentMatchIdRef.current = mid;
    clearQueue();
    setMatch(merged.status === 'settling' ? (previous: any) => ({...previous, ...merged, participants: merged.participants ?? previous?.participants}) : merged);
    setErrorMsg(null);
    const rawClock = {
      white: Number(merged.whiteTimeMs ?? serverPreset.initialSeconds * 1000),
      black: Number(merged.blackTimeMs ?? serverPreset.initialSeconds * 1000),
    };
    // The server stores remaining time at its last move timestamp. Anchor displayed
    // time to this snapshot; thereafter use monotonic elapsed time.
    if (merged.status === 'active' && merged.lastMoveAtMs && serverPreset.initialSeconds > 0) {
      const activeSide = merged.currentFen?.split(' ')[1] === 'b' ? 'black' : 'white';
      Object.assign(rawClock, serverClockSnapshot(rawClock.white,rawClock.black,activeSide,merged.serverTimestampMs,merged.lastMoveAtMs));
      humanClockRef.current = { ...rawClock, turn: activeSide, startedAt: performance.now() };
    } else humanClockRef.current = null;
    setWhiteMs(rawClock.white);
    setBlackMs(rawClock.black);

    if (merged.status === 'aborted') {
      setStatus('idle');
      setMatch(null);
      setOpponentDisconnectDeadline(null);
      setDrawIncoming(false);
      setDrawSent(false);
      resetQueuedMoves();
      setResultOpen(false);
      setInfoMsg(formatTerminationReason(merged.terminationReason, 'aborted'));
      try { localStorage.removeItem(ACTIVE_MATCH_KEY); } catch {}
      return;
    }

    if (merged.status === 'settling') {
      setStatus('settling');
      setResignPrompt(false);
      setOpponentDisconnectDeadline(null);
      setInfoMsg(merged.terminationReason === 'checkmate' ? 'Checkmate — saving result…' : 'Game over — saving result…');
      return;
    }
    if (endedFlag || merged.status === 'completed' || merged.status === 'invalidated') {
      const alreadyHandled = endedHandledRef.current === mid;
      setStatus('ended');
      setInfoMsg(null);
      setOpponentDisconnectDeadline(null);
      setDrawIncoming(false);
      setDrawSent(false);
      resetQueuedMoves();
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
  }, [user?.id, requestedMatchId, status, socket, resetQueuedMoves, clearPending, setOpponentDisconnectDeadline, gPrefs.vibration]);

  useEffect(() => {
    if (status !== 'settling' || !socket?.connected || !match?.id) return;
    const timer = window.setInterval(() => socket.emit('match:join', {matchId:match.id}), 4000);
    return () => window.clearInterval(timer);
  }, [status,socket,match?.id,connected]);

  const showClocks = (clock: { white: number; black: number }) => {
    setWhiteMs(clock.white);
    setBlackMs(clock.black);
  };

  useEffect(() => {
    setIsInActiveGame(status === 'active' || status === 'waiting_opponent' || status === 'settling');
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
  useLayoutEffect(() => {
    if (!requestedMatchId) return;
    currentMatchIdRef.current = requestedMatchId;
    setOpponentDisconnectDeadline(null);
    lastRevisionRef.current = 0;
    prevPlyRef.current = 0;
    readySentKeyRef.current = null;
    endedHandledRef.current = null;
    confirmedRef.current = null; resetQueuedMoves(); clearPending();
    setManualFlipOverride(null);
    setErrorMsg(null);
    if (!match || match.id !== requestedMatchId) {
      setStatus('fetching_match');
    }
  }, [requestedMatchId]);

  const applyMatchRef = useRef(applyAuthoritativeMatch);
  applyMatchRef.current = applyAuthoritativeMatch;

  // Hydrate once per route and verified account; same-account background
  // profile refreshes neither hide the board nor restart this request.
  useEffect(() => {
    if (!requestedMatchId) return;
    if (waitingForAuth) return;
    if (!user?.id) {
      nav(`/login?next=${encodeURIComponent(`/play?matchId=${requestedMatchId}`)}`);
      return;
    }
    let cancelled = false;
    apiRequest<any>(`/api/v1/matches/${encodeURIComponent(requestedMatchId)}`)
      .then((res) => {
        if (!cancelled && res?.id === requestedMatchId && currentMatchIdRef.current === requestedMatchId) {
          applyMatchRef.current(res, res.status === 'completed', 'state');
        }
      })
      .catch((e: any) => {
        if (!cancelled && currentMatchIdRef.current === requestedMatchId) {
          // While the initial GET was pending, the authenticated socket may
          // already have delivered this match. A transient transport failure
          // cannot invalidate that authoritative state.
          const statusCode = Number(e?.status ?? 0);
          const transient = !statusCode || statusCode === 408 || statusCode === 429 || statusCode >= 500;
          if (transient && confirmedRef.current?.id === requestedMatchId) return;
          confirmedRef.current = null;
          humanClockRef.current = null;
          resetQueuedMoves(); clearPending();
          setResultOpen(false); setResignPrompt(false);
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
  }, [requestedMatchId, waitingForAuth, user?.id, nav, resetQueuedMoves, clearPending]);

  // React to global abort events
  useEffect(() => {
    if (!lastAbortedMatchId) return;
    if (match?.id === lastAbortedMatchId || requestedMatchId === lastAbortedMatchId) {
      resetQueuedMoves(); clearPending(); confirmedRef.current = null;
      setMatch(null);
      setStatus('idle');
      setOpponentDisconnectDeadline(null);
      setResultOpen(false);
      setDrawIncoming(false);
      setDrawSent(false);
      setInfoMsg(formatTerminationReason(lastAbortedMatchReason, 'aborted'));
      clearLastAbortedMatchId();
    }
  }, [lastAbortedMatchId, lastAbortedMatchReason, match?.id, requestedMatchId, clearLastAbortedMatchId]);

  // Lightweight draw events can arrive before the corresponding REST state.
  // Advance the same revision fence, not a separate client-side optimistic flag.
  const applyDrawEvent = (data:any, declined = false) => {
    const m = data?.match ?? data;
    const mid = m?.id ?? m?.matchId;
    const confirmed = confirmedRef.current;
    if (!mid || !confirmed || confirmed.id !== mid || !confirmed.active || endedHandledRef.current === mid) return;
    const rev = Number(m.revision ?? 0);
    if (!Number.isFinite(rev) || rev < lastRevisionRef.current) return;
    lastRevisionRef.current = Math.max(lastRevisionRef.current, rev);
    const offered = Object.prototype.hasOwnProperty.call(m, 'drawOfferedBy') ? m.drawOfferedBy : declined ? null : m.by;
    setDrawSent(offered === user?.id);
    setDrawIncoming(Boolean(offered && offered !== user?.id));
    const ply = Number(m.plyCount ?? confirmed.ply);
    if (Number.isFinite(ply) && ply > confirmed.ply) socket?.emit('match:join', {matchId: mid});
  };
  const sendDrawAction = (action:'offer_draw'|'decline_draw') => {
    if (!socket || !match?.id) return;
    socket.emit(`match:${action}`, {matchId:match.id}, (ack:any) => {
      if (ack?.ok === true) applyDrawEvent(ack.match ?? {...ack,matchId:match.id}, action === 'decline_draw');
    });
  };

  // Subscribe to Socket.IO events on the shared connection
  useEffect(() => {
    if (!user || !socket) return;
    const s = socket;

    const joinIfNeeded = () => {
      const mid = requestedMatchId ?? currentMatchIdRef.current;
      if (mid) s.emit('match:join', { matchId: mid });
    };
    if (s.connected) {
      joinIfNeeded();
      if (queueRef.current && !requestedMatchId) s.emit('matchmaking:join', queueRef.current);
    }

    const onConnect = () => {
      setErrorMsg(null);
      resetQueuedMoves(); clearPending();
      readySentKeyRef.current = null;
      joinIfNeeded();
      if (queueRef.current && !requestedMatchId) s.emit('matchmaking:join', queueRef.current);
    };
    const onDisconnect = () => {
      resetQueuedMoves(); clearPending();
      if (queueRef.current) { clearOffer(); setServerWaking(true); }
    };
    const onConnectErr = (err: Error) => {
      if (queueRef.current) setServerWaking(true);
      else setErrorMsg(`Connection error: ${err.message}`);
    };
    const onErr = (err: any) => {
      if (acceptedOfferRef.current && queueRef.current) {
        clearOffer();
        if (s.connected) s.emit('matchmaking:join', queueRef.current);
        return;
      }
      if (pendingRef.current) { clearPending(); resetQueuedMoves(); joinIfNeeded(); }
      setErrorMsg(err?.message ?? 'Action rejected by server.');
    };
    const onQueued = () => {
      if (!queueRef.current) return;
      clearOffer(); setServerWaking(false); setStatus('queued'); setErrorMsg(null); setInfoMsg(null);
    };
    const onFallbackReady = (data: AiOffer) => {
      if (!queueRef.current || !s.connected ||
          acceptedOfferRef.current || !data?.offerId || !data.aiOpponent?.id) return;
      offerRef.current = data;
      acceptedOfferRef.current = data.offerId;
      setAcceptingAi(true);
      // Same server-owned offer/accept protocol as before. A human match that
      // consumed the ticket first still wins. Never start from an unconfirmed offer.
      acceptanceTimerRef.current = setTimeout(() => {
        if (acceptedOfferRef.current !== data.offerId || !queueRef.current) return;
        clearOffer();
        if (s.connected) s.emit('matchmaking:join', queueRef.current);
      }, 12000);
      s.emit('matchmaking:accept_ai', { offerId: data.offerId, aiIdentityId: data.aiOpponent.id }, (ack: any) => {
        if (acceptedOfferRef.current !== data.offerId || !queueRef.current) return;
        if (ack?.ok === true && ack?.match?.id && ack.isAi) {
          onMatched(ack);
        } else if (ack?.ok === false) {
          clearOffer();
          if (s.connected) s.emit('matchmaking:join', queueRef.current);
        }
      });
    };
    const onMatched = (data: any) => {
      const m = data?.match ?? data;
      const mid = m?.id ?? m?.matchId;
      if (!mid || !deriveColor(m, user.id)) return;
      if (currentMatchIdRef.current === mid) return; // event + ack may both arrive
      if (!queueRef.current && !requestedMatchId) return; // cancelled or stale ticket
      lastRevisionRef.current = 0;
      prevPlyRef.current = 0;
      readySentKeyRef.current = null;
      endedHandledRef.current = null;
      setManualFlipOverride(null);
      applyMatchRef.current(data);
    };
    const onStarted = (data: any) => {
      setInfoMsg(null);
      applyMatchRef.current(data);
    };
    const onAiMatched = () => {
      // A legacy server cannot authoritatively settle ranked AI games.
      // Never construct a local match, engine or ranked replay in this route.
      if (!queueRef.current || !acceptedOfferRef.current) return;
      clearQueue();
      setStatus('idle');
      setErrorMsg('Could not start this match. Please try again.');
    };
    const onState = (data: any) => applyMatchRef.current(data, false, 'state');
    const onMoved = (data: any) => applyMatchRef.current(data, false, 'move');
    const onEnded = (data: any) => applyMatchRef.current(data, true);
    const onTerminalPreview = (data: any) => applyMatchRef.current(data, false, 'state');
    const onDrawOffered = (data: any) => applyDrawEvent(data, false);
    const onDrawDeclined = (data: any) => applyDrawEvent(data, true);
    const applyDisconnectEvent = (data: any, reconnected: boolean) => {
      const confirmed = confirmedRef.current;
      if (!confirmed?.active || data?.matchId !== confirmed.id || !data.userId ||
          data.userId === user.id || endedHandledRef.current === confirmed.id) return;
      const rev = Number(data.revision ?? 0);
      // Older servers do not attach revisions. Reconcile via a fresh snapshot
      // rather than changing the countdown from an unversioned event.
      if (!Number.isFinite(rev) || rev <= 0) { joinIfNeeded(); return; }
      if (rev <= lastRevisionRef.current) return;
      lastRevisionRef.current = rev;
      resetQueuedMoves();
      setOpponentDisconnectDeadline(reconnected ? null : disconnectDeadline(
        data.deadlineMs, data.serverTimestampMs, data.graceSeconds, performance.now()));
      if (Number(data.plyCount ?? confirmed.ply) > confirmed.ply) joinIfNeeded();
    };
    const onOppDisc = (data: any) => applyDisconnectEvent(data, false);
    const onOppReconn = (data: any) => applyDisconnectEvent(data, true);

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
    s.on('match:terminal_preview', onTerminalPreview);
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
      s.off('match:terminal_preview', onTerminalPreview);
      s.off('match:draw_offered', onDrawOffered);
      s.off('match:draw_declined', onDrawDeclined);
      s.off('match:opponent_disconnected', onOppDisc);
      s.off('match:opponent_reconnected', onOppReconn);
    };
  }, [user?.id, socket, requestedMatchId]);

  const submitConfirmedMove = (from: string, to: string, promotion?:string) => {
    const state = confirmedRef.current;
    if (status !== 'active' || !state?.active || !socket?.connected || !connected || !myColor ||
        !match || state.id !== match.id || pendingRef.current) return false;
    const mv = resolvePremove(state.fen, {from,to,promotion}, myColor === 'white' ? 'w' : 'b');
    if (!mv) return false;
    const key = onlinePositionKey(state);
    const expectedFen = advanceOnlineFen(state.fen, `${mv.from}${mv.to}${mv.promotion ?? ''}`);
    if (!expectedFen) return false;
    const pending: PendingPosition & { timer: ReturnType<typeof setTimeout> | null } = {
      key, expectedFen, timer: null,
    };
    pendingRef.current = pending;
    setPendingMove(true);
    pending.timer = setTimeout(() => {
      if (pendingRef.current !== pending) return;
      // Never resend an unacknowledged intent (it may already have executed).
      pending.timedOut = true;
      resetQueuedMoves();
      setInfoMsg('Syncing the server position…');
      socket?.emit('match:join', {matchId: state.id});
      // A lost socket result can still be recovered through the authoritative REST
      // snapshot. Never blindly replay the locally sent intent.
      void apiRequest<any>(`/api/v1/matches/${encodeURIComponent(state.id)}`).then(snapshot=>{
        if(pendingRef.current===pending&&snapshot?.id===state.id)applyMatchRef.current(snapshot,snapshot.status==='completed','state');
      }).catch(()=>{if(pendingRef.current===pending)setErrorMsg('Could not confirm the move yet. Reconnect to sync the board.');});
    }, 5000);
    socket.emit('match:move', { matchId: state.id, expectedPly: state.ply, uci: `${mv.from}${mv.to}${mv.promotion ?? ''}` }, (ack: any) => {
      if (pendingRef.current !== pending) return;
      if (ack?.ok === false) {
        clearPending(); resetQueuedMoves();
        setErrorMsg(ack?.message ?? 'Move rejected. Syncing position.');
        socket?.emit('match:join', {matchId: state.id});
      }
    });
    return true;
  };
  const submitMoveRef = useRef(submitConfirmedMove);
  submitMoveRef.current = submitConfirmedMove;

  // Consume exactly one queued intent after an actual opponent move confirms
  // our turn; the next intent waits for the next opponent confirmation.
  useEffect(() => {
    const state = confirmedRef.current;
    if (!state || status !== 'active' || !connected || !gPrefs.enablePremoves || !myColor ||
        readyPremoveRef.current !== confirmKey(state)) return;
    if (pendingRef.current) return;
    readyPremoveRef.current = null;
    const intent = premoves.queueRef.current[0];
    if (!intent) return;
    const mv = resolvePremove(state.fen,intent,myColor === 'white' ? 'w' : 'b');
    if (!mv) { resetQueuedMoves(); return; }
    premoves.consume();
    if (!submitMoveRef.current(mv.from,mv.to,mv.promotion)) resetQueuedMoves();
  }, [status,match,myColor,connected,gPrefs.enablePremoves,premoves.queueRef,premoves.consume,resetQueuedMoves]);

  // Explicitly clear intents on disconnect, terminal transitions, resync and
  // preference disable; match change never carries any old intents.
  useEffect(() => {
    if (status !== 'active' || !connected || !gPrefs.enablePremoves) resetQueuedMoves();
  }, [status, connected, requestedMatchId, gPrefs.enablePremoves, resetQueuedMoves]);
  useEffect(() => { resetQueuedMoves(); }, [gPrefs.premoveLimit, resetQueuedMoves]);

  // Countdown opponent disconnect grace period
  useEffect(() => {
    if (opponentDiscSeconds == null || opponentDiscSeconds <= 0) return;
    const tick = () => setOpponentDiscSeconds(disconnectSeconds(opponentDiscDeadlineRef.current, performance.now()));
    const t = setInterval(tick, 250);
    document.addEventListener('visibilitychange', tick);
    return () => { clearInterval(t); document.removeEventListener('visibilitychange', tick); };
  }, [opponentDiscSeconds != null && opponentDiscSeconds > 0]);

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
  }, [status, match, socket]);

  const joinQueue = () => {
    if (!user) {
      const next = `/play?tc=${encodeURIComponent(selectedPreset.label)}&start=1`;
      nav(`/login?next=${encodeURIComponent(next)}`);
      return;
    }
    rememberRecentTimeControl(user.id, selectedPreset);
    setErrorMsg(null);
    setInfoMsg(null);
    setOpponentDisconnectDeadline(null);
    currentMatchIdRef.current = null; confirmedRef.current = null; resetQueuedMoves(); clearPending();
    lastRevisionRef.current = 0; prevPlyRef.current = 0; readySentKeyRef.current = null; endedHandledRef.current = null;
    setDrawSent(false); setDrawIncoming(false);
    setShowPicker(false);
    clearOffer();
    queueRef.current = {
      mode,
      timeCategory: selectedPreset.category,
      timeControlLabel: selectedPreset.label,
      initialSeconds: selectedPreset.initialSeconds,
      incrementSeconds: selectedPreset.incrementSeconds,
      humanOnly: false,
      serverAi: true,
    };
    setStatus('queued');
    setServerWaking(!socket?.connected);
    if (socket?.connected) socket.emit('matchmaking:join', queueRef.current);
  };

  const quickStartHandled = useRef(false);
  useEffect(() => {
    if (params.get('start') !== '1' || requestedMatchId || quickStartHandled.current ||
        authLoading || status !== 'idle') return;
    quickStartHandled.current = true;
    // Consume the explicit one-time start intent before joining; refresh/back must not queue again.
    nav(`/play?tc=${encodeURIComponent(selectedPreset.label)}`, { replace: true });
    joinQueue();
  }, [params, requestedMatchId, authLoading, status, selectedPreset, user?.id]);

  const leaveQueue = () => { clearQueue(); if (socket?.connected) socket.emit('matchmaking:leave'); setStatus('idle'); };
  useEffect(() => () => {
    if (acceptanceTimerRef.current !== null) clearTimeout(acceptanceTimerRef.current);
    if (queueRef.current && socket?.connected) socket.emit('matchmaking:leave');
    queueRef.current = null;
    offerRef.current = null;
    acceptedOfferRef.current = null;
  }, [socket]);
  useEffect(() => {
    if (status !== 'queued') return;
    const timer = window.setTimeout(() => { if (!socket?.connected) setServerWaking(true); }, 8000);
    return () => window.clearTimeout(timer);
  }, [status, connected, socket]);


  const handleMove = (from: string, to: string, promotion?: string) => {
    if (inspection.position) return false;
    const accepted = submitMoveRef.current(from,to,promotion);
    if (accepted) resetQueuedMoves(); // manually moving replaces dependent premoves
    return accepted;
  };
  moveHandlerRef.current = handleMove;

  const fen = match?.currentFen || START_FEN;
  const turn: 'white' | 'black' = fen.split(' ')[1] === 'b' ? 'black' : 'white';
  const myTurn = status === 'active' && myColor !== null && turn === myColor;
  const canMove = myTurn && connected && !pendingMove;
  const mat = useMemo(() => computeCapturedMaterial(fen), [fen]);
  const lastMove = useMemo(() => {
    const moves = match?.moves ?? [];
    if (!moves.length) return null;
    const u = String(moves[moves.length - 1].uci ?? '');
    return u.length >= 4 ? { from: u.slice(0, 2), to: u.slice(2, 4) } : null;
  }, [match]);
  const outcomeVal = match?.outcome;
  const outcomeTitle = useMemo(() => {
    if (status !== 'ended') return '';
    if (outcomeVal === 'draw') return 'Draw';
    const won = (outcomeVal === 'white_win' && myColor === 'white') || (outcomeVal === 'black_win' && myColor === 'black');
    return won ? 'Victory!' : 'Defeat';
  }, [status, outcomeVal, myColor]);
  const moveItems: Array<{ ply: number; san: string }> = useMemo(() => {
    return (match?.moves ?? []).map((m: any, idx: number) => ({ ply: m.ply ?? idx + 1, san: m.san }));
  }, [match]);

  const inspectionSans = useMemo(() => moveItems.map(m => m.san), [moveItems]);
  const inspection = useMoveInspection(match?.initialFen || START_FEN, inspectionSans, match?.id ?? 'none');
  // Explicit loading / error state when opening a specific match URL (NEVER flashes 15:00 idle screen!)
  if (status === 'fetching_match' || (requestedMatchId && waitingForAuth)) {
    return (
      <div className="card match-search-status" role="status" aria-live="polite" style={{ maxWidth: 480, margin: '48px auto', textAlign: 'center', padding: 28 }}>
        <ChessWaitingSkeleton />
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
    rating: user?.ratings?.[selectedPreset.category]?.rating ?? null,
    isAi: false,
  };
  const pWhite = match?.participants?.white ?? (status === 'idle' || status === 'queued' ? meMeta : { displayName: 'Loading…', countryCode: 'UN', rating: 0, avatarVersion: 0, isAi: false });
  const pBlack = match?.participants?.black ?? { displayName: status === 'idle' || status === 'queued' ? 'Opponent' : 'Loading…', countryCode: 'UN', rating: 0, avatarVersion: 0, isAi: false };
  const aiOpponent = match && (myColor === 'white' ? pBlack : pWhite);
  const isAiMatch = Boolean(aiOpponent?.isAi || match?.aiIdentityId || match?.isAi);
  const rewardHeld = ['pending_verification', 'flagged'].includes(match?.fairPlayStatus);
  const rewardInvalid = match?.fairPlayStatus === 'invalidated' || match?.status === 'invalidated';
  const xpAwarded = rewardHeld || rewardInvalid ? undefined : myColor === 'white' ? match?.xpAwardedWhite : match?.xpAwardedBlack;
  const apAwarded = rewardHeld || rewardInvalid ? undefined : myColor === 'white' ? match?.apAwardedWhite : match?.apAwardedBlack;
  const rewardNote = rewardHeld ? 'Progression rewards pending fair-play verification.' : rewardInvalid ? 'No progression rewards: game invalidated.' : (typeof xpAwarded === 'number' && xpAwarded === 0 && !(apAwarded > 0) ? 'No progression rewards awarded for this game.' : undefined);
  const isCategoryRated = match?.ratingSystem === 'category_v2' && match?.ratingScope === 'human_competitive';

  const topSide: 'white' | 'black' = flipped ? 'white' : 'black';
  const botSide: 'white' | 'black' = flipped ? 'black' : 'white';
  // An opponent's identity and AI badge are shown only when play starts.
  const pendingOpponent = { id: undefined, displayName: 'Opponent', countryCode: 'UN', rating: null, avatarVersion: 0, isAi: false };
  const visiblePlayer = (side: 'white' | 'black') =>
    ['active','ended'].includes(status) ? (side === 'white' ? pWhite : pBlack)
      : side === (myColor ?? 'white') ? meMeta : pendingOpponent;
  const topPlayer = visiblePlayer(topSide);
  const botPlayer = visiblePlayer(botSide);
  const topMs = status === 'idle' || status === 'queued' ? selectedPreset.initialSeconds * 1000 : (topSide === 'white' ? whiteMs : blackMs);
  const botMs = status === 'idle' || status === 'queued' ? selectedPreset.initialSeconds * 1000 : (botSide === 'white' ? whiteMs : blackMs);
  const topCaps = topSide === 'white' ? mat.whiteCaptured : mat.blackCaptured;
  const botCaps = botSide === 'white' ? mat.whiteCaptured : mat.blackCaptured;
  const topAdv = topSide === 'white' ? mat.whiteAdv : mat.blackAdv;
  const botAdv = botSide === 'white' ? mat.whiteAdv : mat.blackAdv;

  const isPlaying = status === 'active';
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
      <div className={`play-layout ${status === 'idle' || status === 'queued' ? 'match-lobby-layout' : ''}`}>
        <div className="board-col">
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
            <h1 style={{ margin: 0, fontSize: '1.3rem', fontWeight: 800 }}>
              {match ? `${selectedPreset.label} · You play ${myColor ? (myColor[0].toUpperCase() + myColor.slice(1)) : '…'}` : 'Play Chess'}
            </h1>
            <div style={{display:'flex', alignItems:'center',gap:8}}><span className={`badge ${connected ? 'badge-ok' : ''}`}>
              {user ? (connected ? 'Online' : 'Reconnecting…') : 'Sign in to play'}
            </span>{status === 'active' && <GameSettingsMenu controls={controls}/>}</div>
          </div>

          <div className="player-bar">
            <div className="player-meta">
              <PlayerAvatar userId={topPlayer.id} avatarVersion={topPlayer.avatarVersion} displayName={topPlayer.displayName} isAi={Boolean(topPlayer.isAi)} size={36} />
              <div style={{ minWidth: 0 }}>
                <div className="player-name" style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                  <CountryFlag code={topPlayer.countryCode} width={18} height={13} />
                  <span>{topPlayer.displayName}</span>
                  {topPlayer.isAi && <span className="badge badge-ai" title="AI opponent" aria-label="AI opponent">AI</span>}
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
            fen={inspection.position?.fen ?? fen}
            flipped={flipped}
            interactive={!inspection.position && canMove}
            allowPremove={!inspection.position && gPrefs.enablePremoves && status === 'active' && connected && !myTurn && Boolean(myColor) && !resignPrompt && opponentDiscSeconds == null}
            premoves={inspection.position ? [] : premoves.queue}
            projectQueuedMoves={gPrefs.premoveLimit > 1}
            lastMove={inspection.position ? inspection.position.last : lastMove}
            interactionMode={gPrefs.interactionMode}
            autoQueen={gPrefs.autoQueen}
            animateMoves={true}
            onMove={handleMove}
            onPremove={(f,t,promotion) => {
              if (myColor && !myTurn && connected && gPrefs.enablePremoves && confirmedRef.current?.active && !resignPrompt && opponentDiscSeconds == null) {
                premoves.enqueue(confirmedRef.current.fen,{from:f,to:t,promotion},myColor === 'white' ? 'w' : 'b',gPrefs.premoveLimit);
              }
            }}
            onCancelPremove={resetQueuedMoves}
          />

          <div className="player-bar">
            <div className="player-meta">
              <PlayerAvatar userId={botPlayer.id} avatarVersion={botPlayer.avatarVersion} displayName={botPlayer.displayName} isAi={Boolean(botPlayer.isAi)} isMe={botPlayer.id === user?.id} size={36} />
              <div style={{ minWidth: 0 }}>
                <div className="player-name" style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                  <CountryFlag code={botPlayer.countryCode} width={18} height={13} />
                  <span>{botPlayer.displayName}</span>
                  {botPlayer.isAi && <span className="badge badge-ai" title="AI opponent" aria-label="AI opponent">AI</span>}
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

        {status === 'queued' ? (
          <div className="side-panel">
            <div className="match-search-status" role="status" aria-live="polite">
              <ChessWaitingSkeleton />
              <h2>{serverWaking ? 'Connecting to game server' : acceptingAi ? 'Opponent found' : 'Finding an opponent'}</h2>
              <p className="tiny muted">{selectedPreset.label} · {selectedPreset.category} · {mode}</p>
              <p className="secondary small">{serverWaking ? 'Reconnecting automatically…' : acceptingAi ? 'Getting your game ready…' : 'Searching for a suitable match…'}</p>
              {serverWaking && <button className="btn btn-sm" onClick={() => socket?.connect()}>Retry connection</button>}
            </div>
            <button className="btn btn-block" onClick={leaveQueue}>Cancel Search</button>
          </div>
        ) : status === 'idle' ? (
          <div className="side-panel">
            <div style={{ fontSize: '1.25rem', fontWeight: 800, textAlign: 'center', marginBottom: 4 }}>New Game</div>
            <button
              className="btn btn-block"
              style={{ justifyContent: 'space-between', minHeight: 44, background: 'var(--elevated)' }}
              onClick={() => setShowPicker(!showPicker)}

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
                        <button key={p.label} className={`chip ${selectedPreset.label === p.label ? 'active' : ''}`} onClick={() => { setSelectedPreset(p); savePlayPref({ ...p, mode }); setShowPicker(false); }}>{p.label}</button>
                      ))}
                    </div>
                  </div>
                ))}
              </div>
            )}
            <button className="btn btn-primary btn-lg btn-block" onClick={joinQueue}>
              <Swords size={18} /> {user ? 'Play' : 'Sign In & Play'}
            </button>
            <p className="tiny muted">Choose a time control above before starting.</p>
            <Link to="/rooms" className="btn btn-block"><Users size={16} /> Play a Friend</Link>
            <Link to="/bots" className="btn btn-block">Play Bots</Link>
            <Link to="/local" className="btn btn-block">Pass &amp; Play</Link>
            <button className="btn btn-block"  onClick={() => setShowCustom(!showCustom)}>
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
                    const min=Math.max(1,Math.min(120,Math.round(customMin)||1)), inc=Math.max(0,Math.min(120,Math.round(customInc)||0));
                    const sec = min * 60;
                    const customPreset = { label: `${min}+${inc}`, category: classifyTimeControl(sec, inc), initialSeconds: sec, incrementSeconds: inc };
                    setSelectedPreset(customPreset);
                    savePlayPref({ ...customPreset, mode });
                    setShowCustom(false);
                  }}
                >
                  Apply Custom Control
                </button>
              </div>
            )}
          </div>
        ) : (
          <div className="side-panel online-game-panel">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <strong>
                {selectedPreset.label} · {match?.mode === 'ranked_online' ? 'Ranked' : 'Casual'}
              </strong>
              <button className="btn btn-sm btn-ghost" onClick={() => { const next = !flipped; setFlipped(next); setManualFlipOverride(next); }} title="Flip board">
                <RotateCw size={15} />
              </button>
            </div>
            {status === 'waiting_opponent' && (
              <div className="match-search-status compact" role="status"><ChessWaitingSkeleton compact /><strong>Getting your game ready…</strong><span className="tiny muted">Clocks start when both players are ready.</span></div>
            )}
            {isPlaying && <div className={`online-turn-status ${myTurn ? 'is-my-turn' : ''}`} role="status">
              <span aria-hidden="true" /> {pendingMove ? 'Move sent · syncing' : myTurn ? 'Your turn' : isAiMatch ? 'Opponent thinking…' : 'Opponent turn'}
            </div>}
            {status === 'ended' && (
              <button className="btn btn-primary btn-block" onClick={() => setResultOpen(true)}>View Result ({scoreLabel})</button>
            )}
            <VoiceChessStatus controls={controls}/>
            {status === 'active' && match?.id && <MatchChat key={match.id} socket={socket} matchId={match.id} />}
            {premoves.queue.length > 0 && (
              <div className="notice tiny" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap:6 }}>
                <span>Premove</span>
                <button className="btn btn-sm btn-ghost" onClick={resetQueuedMoves}>Cancel All</button>
              </div>
            )}
            {!isAiMatch && drawIncoming && status === 'active' && (
              <div className="notice">
                Opponent offered a draw.
                <div style={{ display: 'flex', gap: 6, marginTop: 6 }}>
                  <button className="btn btn-primary btn-sm" onClick={() => socket?.emit('match:accept_draw', { matchId: match.id })}>Accept</button>
                  <button className="btn btn-sm" onClick={() => sendDrawAction('decline_draw')}>Decline</button>
                </div>
              </div>
            )}

            {myTurn && match?.drawClaimReason && (
              <button className="btn btn-block btn-sm" disabled={!connected || pendingMove}
                onClick={() => socket?.emit('match:claim_draw', { matchId: match.id })}>
                <Handshake size={15} /> Claim draw ({match.drawClaimReason === 'threefold_repetition' ? 'repetition' : '50 moves'})
              </button>
            )}
            <MoveList moves={moveItems} {...moveStartFromFen(match?.initialFen || START_FEN)} height={240} selectedPly={inspection.ply ?? moveItems.length}
              onSelectPly={inspection.select} emptyText={status === 'waiting_opponent' ? 'Game starts momentarily…' : 'Make a move to begin'} />
            {inspection.position && <button className="btn btn-sm" onClick={inspection.live}>Return to live game</button>}

            {(isPlaying || status === 'waiting_opponent') && (
              <div className="online-game-controls" style={{ display: 'grid', gridTemplateColumns: status === 'active' && !isAiMatch ? '1fr 1fr' : '1fr', gap: 8 }}>
                {status === 'active' && !isAiMatch && (
                  <button className="btn btn-sm" disabled={drawSent} onClick={() => sendDrawAction('offer_draw')}>
                    <Handshake size={15} /> {drawSent ? 'Draw Sent' : 'Draw'}
                  </button>
                )}
                <button className="btn btn-danger btn-sm" onClick={() => { resetQueuedMoves(); setResignPrompt(true); }}>
                  <Flag size={15} /> {(match?.moves?.length ?? 0) < 2 && (status === 'active' || status === 'waiting_opponent') ? 'Abort' : 'Resign'}
                </button>
              </div>
            )}
            {status === 'ended' && (
              <button className="btn btn-sm btn-block" onClick={() => { clearQueue(); setStatus('idle'); setMatch(null); currentMatchIdRef.current = null; setDrawSent(false); setDrawIncoming(false); setResultOpen(false); nav('/play', { replace: true }); }}>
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
                if ((status === 'active' || status === 'waiting_opponent') && match) { resetQueuedMoves(); socket?.emit('match:resign', { matchId: match.id }); }
                setResignPrompt(false);
              }}>
                {(match?.moves?.length ?? 0) < 2 && (status === 'active' || status === 'waiting_opponent') ? 'Abort Game' : 'Resign Match'}
              </button>
            </div>
          </div>
        </div>
      )}

      <PostGameResultModal
        open={resultOpen && status === 'ended' && Boolean(match)}
        onClose={() => setResultOpen(false)}
        title={outcomeTitle}
        outcomeKind={outcomeVal === 'draw' ? 'draw' : (outcomeVal === 'aborted' ? 'abort' : ((outcomeVal === 'white_win' && myColor === 'white') || (outcomeVal === 'black_win' && myColor === 'black') ? 'victory' : 'defeat'))}
        outcome={outcomeVal}
        myColor={myColor}
        terminationReason={match?.terminationReason ?? null}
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
        }}
        blackMeta={{
          id: pBlack.id,
          displayName: pBlack.displayName,
          countryCode: pBlack.countryCode,
          avatarVersion: pBlack.avatarVersion,
          rating: pBlack.rating ? Math.round(pBlack.rating) : null,
          isAi: Boolean(pBlack.isAi),
        }}
        timeControlLabel={selectedPreset.label}
        ratingScopeLabel={
          ['pending_verification', 'flagged'].includes(match?.fairPlayStatus)
            ? 'Rating pending fair-play verification'
            : match?.fairPlayStatus === 'invalidated' || match?.status === 'invalidated'
              ? 'Unrated — fair-play invalidation'
              : isCategoryRated
                ? `Ranked · ${CATEGORY_LABEL[selectedPreset.category]}`
                : match?.ratingScope === 'human_competitive' ? 'Historical rated game' : 'Unrated'
        }
        ratingCategory={isCategoryRated ? selectedPreset.category : undefined}
        ratingDelta={isCategoryRated ? (myColor === 'white' ? match?.ratingDeltaWhite : match?.ratingDeltaBlack) : null}
        ratingBefore={myColor === 'white' ? match?.whiteRatingBefore : match?.blackRatingBefore}
        ratingAfter={myColor === 'white' ? match?.whiteRatingAfter : match?.blackRatingAfter}
        xpAwarded={xpAwarded}
        rewardNote={rewardNote}
        apAwarded={apAwarded}
        opening={match?.openingName}
        moveCount={moveItems.length}
        pgn={match?.pgn ?? ''}
        reviewHref={match?.id ? `/review?matchId=${encodeURIComponent(match.id)}` : undefined}
        analysisHref="/analysis"
        opponentProfileHref={isAiMatch && aiOpponent?.id ? `/ai/${aiOpponent.id}` :
          (myColor === 'white' ? (match?.blackUserId ? `/profile/${match.blackUserId}` : undefined) : (match?.whiteUserId ? `/profile/${match.whiteUserId}` : undefined))}
        onRematch={status === 'ended' && rematchMode(match, user?.id) ? () => void requestRematch() : undefined}
        rematchPending={rematchPending}
        rematchNotice={rematchNotice}
        keepOpenOnRematch
        onNewGame={() => { clearQueue(); setStatus('idle'); setMatch(null); currentMatchIdRef.current = null; setDrawSent(false); setDrawIncoming(false); setResultOpen(false); nav('/play', { replace: true }); }}
      />
    </div>
  );
};
