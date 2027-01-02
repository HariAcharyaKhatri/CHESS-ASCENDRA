import { starterOpeningMove, useStarterOpening } from '../chess/starterOpening';
import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Chess, type Square } from 'chess.js';
import { Cpu, Flag, RotateCcw, Undo2, Users } from 'lucide-react';
import { ChessBoard, computeCapturedMaterial, pieceUrl } from '../components/ChessBoard';
import { MoveList } from '../components/MoveList';
import { PostGameResultModal } from '../components/PostGameResultModal';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { CountryFlag } from '../components/CountryFlag';
import localBotRoster from '../data/localBotRoster.json';
import { LocalBotPortrait } from '../components/LocalBotPortrait';
import { BotCategoryPicker } from '../components/BotCategoryPicker';
import { useMoveInspection } from '../chess/useMoveInspection';
import { chooseGmBookMove, chooseGmStyleMove } from '../chess/gmRepertoire';
import { offlineBotThinkPlan, canPonderGm } from '../chess/botThinkPolicy';
import { readBotDraft, saveBotDraft, replayBotDraft, saveLocalBotHistory, type BotDraft } from '../utils/localBotGames';
import { useAuth } from '../services/authContext';
import { soundService } from '../services/soundService';
import { StockfishWorkerClient } from '../engine/stockfishWorker';
import { useGameControls, vibrateMove } from '../utils/useGameControls';
import { GameSettingsMenu, VoiceChessStatus } from '../components/GameSettingsMenu';
import { ConfirmResign } from '../components/ConfirmResign';
import { usePremoveQueue } from '../utils/usePremoveQueue';
import { resolvePremove } from '../chess/premove';
import { earnedBotStars, readBotStars, saveBotStars } from '../utils/botStars';
import { clockAfterMove, readClock, boardTermination, localTimeoutResult, type RunningClock } from '../chess/onlineAiGame';

const botRatingLabel = (b: { id: string; targetElo: number; displayElo?: string }) =>
  b.displayElo || (b.id === 'local-narendra-modi' ? '∞' : String(b.targetElo));

const botGreeting = (b: { id: string; personality: string; title?: string; peakElo?: number; peakLabel?: string }) => {
  if (b.id === 'local-narendra-modi') return 'The final challenge. Ready to play?';
  if (b.title === 'GM' && b.peakLabel) {
    return `Peak classical ${b.peakElo ?? ''} (${b.peakLabel}). Ready to play?`;
  }
  const greetings: Record<string, string> = {
    Tactical: 'Watch out for tactics. Your move!', Aggressive: 'Ready for a sharp game?',
    Defensive: 'Let’s see if you can break through.', Positional: 'A little strategy goes a long way.',
    'Gambit-oriented': 'How about a bold opening?',
  };
  return greetings[b.personality] ?? 'Hi! Ready for a game?';
};

interface BotEntry {
  id: string;
  kingName: string;
  displayName?: string;
  armyName: string;
  targetElo: number;
  displayElo?: string;
  category?: string;
  personality: string;
  countryCode?: string;
  avatarSeed?: number;
  avatar?: string;
  hasCrown?: boolean;
  title?: string;
  peakElo?: number;
  peakLabel?: string;
  fideUrl?: string;
}

// Keep the original indices stable for clock restoration during undo.
const TIME_OPTIONS = [
  { label: 'No Timer', seconds: 0, inc: 0, group: 'Untimed' },
  { label: '3 + 2', seconds: 180, inc: 2, group: 'Blitz' },
  { label: '5 min', seconds: 300, inc: 0, group: 'Blitz' },
  { label: '10 min', seconds: 600, inc: 0, group: 'Rapid' },
  { label: '15 + 10', seconds: 900, inc: 10, group: 'Rapid' },
  { label: '1 min', seconds: 60, inc: 0, group: 'Bullet' },
  { label: '1 + 1', seconds: 60, inc: 1, group: 'Bullet' },
  { label: '2 + 1', seconds: 120, inc: 1, group: 'Bullet' },
  { label: '5 + 5', seconds: 300, inc: 5, group: 'Blitz' },
  { label: '30 min', seconds: 1800, inc: 0, group: 'Rapid' },
  { label: '10 + 5', seconds: 600, inc: 5, group: 'Rapid' },
  { label: '20 min', seconds: 1200, inc: 0, group: 'Rapid' },
  { label: '60 min', seconds: 3600, inc: 0, group: 'Classical' },
  { label: '3 min', seconds: 180, inc: 0, group: 'Blitz' },
];

function fmtClock(ms: number): string {
  const s = Math.max(0, Math.floor(ms / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;
}

export const LocalPlayPage: React.FC<{ initialMode?: 'local' | 'bots' }> = ({ initialMode = 'local' }) => {
  const [params] = useSearchParams();
  const modeParam = params.get('mode');
  const isBotMode = initialMode === 'bots' || modeParam === 'bots';
  const { user } = useAuth();

  const bots: BotEntry[] = localBotRoster;
  const [selectedBotId, setSelectedBotId] = useState<string>(localBotRoster[0].id);
  const owner = user?.id ?? 'guest';
  const [stars, setStars] = useState<Record<string, number>>(() => readBotStars(owner));
  const assistance = useRef({ hints: 0, takebacks: 0 });
  useEffect(() => {
    setStars(readBotStars(owner));
    if (draftOwner.current !== owner) {
      draftOwner.current = owner;
      hintRequestRef.current++; engineRef.current?.stop?.(); setHintBusy(false); setHintText('');
      setDraft(readBotDraft(owner));
      // Never carry a previous account's local board into the next account.
      setStarted(!isBotMode); setGame(new Chess()); setGameIdentity(null);
      gameRef.current = new Chess(); setFen(gameRef.current.fen());
      finishedRef.current = false; localId.current = '';
    }
  }, [owner, isBotMode]);
  const [tcIdx, setTcIdx] = useState(0);
  const [playerColor, setPlayerColor] = useState<'w' | 'b' | 'random'>('w');
  const [draft, setDraft] = useState<BotDraft | null>(() => readBotDraft(owner));
  const draftOwner = useRef(owner);
  const localId = useRef('');
  const [gameIdentity, setGameIdentity] = useState<{ botId: string; color: 'w' | 'b' } | null>(null);
  const [game, setGame] = useState(() => new Chess());
  const [fen, setFen] = useState(() => new Chess().fen());
  const [lastMove, setLastMove] = useState<{ from: string; to: string } | null>(null);
  const [flipped, setFlipped] = useState(false);
  const [thinking, setThinking] = useState(false);
  const [engineError, setEngineError] = useState(false);
  const [engineRetry, setEngineRetry] = useState(0);
  const humanTurnStarted = useRef(performance.now());
  const lastHumanThinkMs = useRef(0);
  const [started, setStarted] = useState(!isBotMode);
  const [resultOpen, setResultOpen] = useState(false);
  const [resignedBy, setResignedBy] = useState<'w' | 'b' | null>(null);
  const [whiteMs, setWhiteMs] = useState(0);
  const [blackMs, setBlackMs] = useState(0);
  const lowTimeWarningRef=useRef<Set<string>>(new Set());
  const [timeoutLoser, setTimeoutLoser] = useState<'w' | 'b' | null>(null);
  const engineRef = useRef<StockfishWorkerClient | null>(null);
  const ponderRef = useRef<object | null>(null);
  const hintRequestRef = useRef(0);
  const gameRef = useRef(game);
  const finishedRef = useRef(false);
  const clockRef = useRef<RunningClock | null>(null);
  const clockHistoryRef = useRef<Array<RunningClock | null>>([]);
  const gameTimeControlRef = useRef(0);
  const gameBotRef=useRef<string>('');
  const gameColorRef=useRef<'w'|'b'>('w');
  const gameStartedAtRef = useRef(new Date().toISOString());
  const [gameSerial,setGameSerial]=useState(0);
  const [resignPrompt,setResignPrompt]=useState(false);
  const [allowHints, setAllowHints] = useState(true);
  const [allowTakebacks, setAllowTakebacks] = useState(true);
  const [hintText, setHintText] = useState('');
  const [hintBusy, setHintBusy] = useState(false);
  const premoves=usePremoveQueue();
  const botReplyRef=useRef<string|null>(null);
  const moveHandlerRef=useRef<(f:string,t:string,p?:string,queued?:boolean)=>boolean>(()=>false);

  useEffect(() => {
    return () => {
      hintRequestRef.current++;
      engineRef.current?.dispose();
      engineRef.current = null;
    };
  }, []);

  const selectedBot = bots.find((b) => b.id === selectedBotId) ?? bots[0] ?? null;
  const tc = TIME_OPTIONS[tcIdx];
  // The picker configures the next game; the board and result belong to the
  // immutable identity captured when this game started.
  const boardColor: 'w' | 'b' = isBotMode && started && gameIdentity ? gameIdentity.color : playerColor === 'b' ? 'b' : 'w';
  const boardBot = isBotMode && started && gameIdentity
    ? bots.find(b => b.id === gameIdentity.botId) ?? null : selectedBot;
  const boardTime = isBotMode && started && gameIdentity ? TIME_OPTIONS[gameTimeControlRef.current] : tc;

  const isGameOver = game.isGameOver() || resignedBy !== null || timeoutLoser !== null;
  const controls=useGameControls({
    sessionKey:`${gameSerial}:${isBotMode}:${boardColor}`,active:started&&!isGameOver,
    voiceEligible:boardTime.seconds>=600,
    canMove:started&&!isGameOver&&(!isBotMode||(!thinking&&!hintBusy&&game.turn()===boardColor)),
    fen,move:(f,t,p)=>moveHandlerRef.current(f,t,p),
  });
  const gPrefs=controls.prefs;
  useEffect(()=>{premoves.clear();},[gPrefs.premoveLimit,premoves.clear]);
  useEffect(()=>{
    if(!started||isGameOver||boardTime.seconds<=0)return;
    for(const [color,ms] of [['w',whiteMs],['b',blackMs]] as const) {
      if(isBotMode&&color!==boardColor)continue;
      const key=`${gameSerial}:${color}`;
      if(ms>0&&ms<=20000&&!lowTimeWarningRef.current.has(key)){
        lowTimeWarningRef.current.add(key);soundService.playLowTime?.();vibrateMove(gPrefs.vibration);
      }
    }
  },[started,isGameOver,boardTime.seconds,whiteMs,blackMs,gameSerial,gPrefs.vibration,isBotMode,boardColor]);

  const setVisibleClocks = (remaining: { white: number; black: number }) => {
    setWhiteMs(remaining.white); setBlackMs(remaining.black);
  };
  const checkLocalTimeout = (now = performance.now()) => {
    const clock = clockRef.current;
    if (!clock || finishedRef.current) return false;
    const remaining = readClock(clock, now);
    setVisibleClocks(remaining);
    if (remaining[clock.turn] > 0) return false;
    finishedRef.current = true; botReplyRef.current=null;premoves.clear();
    clockRef.current = null;
    setTimeoutLoser(clock.turn === 'white' ? 'w' : 'b');
    setThinking(false); setResultOpen(true); soundService.playGameEnd();
    return true;
  };

  useEffect(() => {
    if (!started || isGameOver || boardTime.seconds === 0) return;
    const id = window.setInterval(checkLocalTimeout, 250);
    return () => window.clearInterval(id);
  }, [started, isGameOver, boardTime.seconds, game]);

  // A local match begins timing on its first legal move, as before. Preserve the
  // clock before each move so practice undo restores timing as well as the board.
  const playLocalMove = (target: Chess, move: { from: Square; to: Square; promotion?: string }) => {
    if (target !== gameRef.current || finishedRef.current || target.isGameOver()) return false;
    const now = performance.now();
    if (checkLocalTimeout(now)) return false;
    const before = clockRef.current;
    let advanced: RunningClock | null = null;
    if (boardTime.seconds > 0) {
      const base = before ?? { white: boardTime.seconds * 1000, black: boardTime.seconds * 1000, turn: target.turn() === 'w' ? 'white' as const : 'black' as const, startedAt: now };
      advanced = clockAfterMove(base, now, boardTime.inc * 1000);
      if (!advanced) return false;
    }
    let mv;
    try { mv = target.move(move); } catch { return false; }
    if (ponderRef.current) { ponderRef.current = null; engineRef.current?.stop(); }
    // Undo returns to the saved clock at the start of the undone ply,
    // including any pre-existing increment, not the time after thinking.
    if (target.history().length === 1) gameTimeControlRef.current = tcIdx;
    clockHistoryRef.current.push(before ? { ...before } : null);
    clockRef.current = advanced;
    if (advanced) setVisibleClocks(advanced);
    if (isBotMode && target.turn() === boardColor) humanTurnStarted.current = now;
    setHintText('');
    setFen(target.fen()); vibrateMove(gPrefs.vibration); setLastMove({ from: mv.from, to: mv.to });
    if (target.isCheck()) soundService.playCheck();
    else if (mv.captured) soundService.playCapture();
    else if (mv.flags.includes('k') || mv.flags.includes('q')) soundService.playCastle();
    else soundService.playMove();
    if (target.isGameOver()) {
      if (isBotMode) {
        const won = (target.isCheckmate() && target.turn() !== boardColor);
        const n = earnedBotStars(won, assistance.current.hints, assistance.current.takebacks);
        if (n) { saveBotStars(owner, gameBotRef.current, n); setStars(readBotStars(owner)); }
      }
      finishedRef.current = true; botReplyRef.current=null;premoves.clear(); clockRef.current = null;
      setThinking(false); setResultOpen(true); soundService.playGameEnd();
    }
    return true;
  };

  const startFreshGame = (forceNew = false) => {
    if(isBotMode&&!selectedBot)return;
    const candidate = !forceNew && isBotMode && draft?.botId === selectedBotId ? draft : null;
    const restored = candidate ? replayBotDraft(candidate) : null;
    // Starting another opponent replaces the single offline draft.
    if (isBotMode && draft && !restored) { saveBotDraft(owner, null); setDraft(null); }
    localId.current = restored && candidate ? candidate.id : 'local-game-' + crypto.randomUUID();
    assistance.current = restored && candidate
      ? { hints: candidate.hintsUsed, takebacks: candidate.takebacksUsed } : { hints: 0, takebacks: 0 };
    hintRequestRef.current++;
    engineRef.current?.stop?.();
    setHintText(''); setHintBusy(false);
    inspection.live();
    setGameSerial(s=>s+1);botReplyRef.current=null;premoves.clear();lowTimeWarningRef.current.clear();
    const next = restored ?? new Chess();
    const actualColor = restored && candidate ? candidate.color
      : playerColor === 'random' ? (Math.random() < .5 ? 'w' : 'b') : playerColor;
    const actualTime = restored && candidate ? candidate.timeIndex : tcIdx;
    const actualTc = TIME_OPTIONS[actualTime] ?? tc;
    setTcIdx(TIME_OPTIONS[actualTime] ? actualTime : 0);
    if (restored && candidate) { setAllowHints(candidate.hints); setAllowTakebacks(candidate.takebacks); }
    gameRef.current = next;
    humanTurnStarted.current = performance.now();
    lastHumanThinkMs.current = 0;
    finishedRef.current = false;
    clockRef.current = null;
    clockHistoryRef.current = [];
    gameTimeControlRef.current = actualTime;
    gameBotRef.current=selectedBot?.id??'';gameColorRef.current=actualColor;
    if (isBotMode && selectedBot) setGameIdentity({ botId: selectedBot.id, color: actualColor });
    gameStartedAtRef.current = restored && candidate ? candidate.startedAt : new Date().toISOString();
    setGame(next);
    setFen(next.fen());
    setLastMove(null);
    setResignedBy(null);
    setTimeoutLoser(null);
    setResultOpen(false);
    setThinking(false);
    setEngineError(false);
    setWhiteMs(restored && candidate ? candidate.whiteMs : actualTc.seconds * 1000);
    setBlackMs(restored && candidate ? candidate.blackMs : actualTc.seconds * 1000);
    setFlipped(isBotMode && actualColor === 'b');
    if (restored && candidate && actualTc.seconds > 0) {
      clockRef.current = { white: candidate.whiteMs, black: candidate.blackMs,
        turn: next.turn() === 'w' ? 'white' : 'black', startedAt: performance.now() };
    }
    setStarted(true);
  };

  // Trigger local Stockfish 18 Lite bot reply when playing bots
  // Search only while the human thinks in a long offline GM game. A new
  // position, hidden tab, hint or exit cancels the search; no PV is played.
  useEffect(() => {
    if (!isBotMode || !started || isGameOver || game.turn() !== boardColor) return;
    const clock = clockRef.current ? readClock(clockRef.current, performance.now()) : null;
    const remaining = clock ? (boardColor === 'w' ? clock.white : clock.black) : null;
    if (!canPonderGm({ grandmaster: boardBot?.title === 'GM', initialSeconds: boardTime.seconds,
      incrementSeconds: boardTime.inc, remainingMs: remaining })) return;
    const token = {};
    const stop = () => {
      if (ponderRef.current === token) {
        ponderRef.current = null;
        engineRef.current?.stop();
      }
    };
    const timer = window.setTimeout(() => {
      if (document.visibilityState !== 'visible' || gameRef.current !== game || finishedRef.current) return;
      const liveClock = clockRef.current ? readClock(clockRef.current, performance.now()) : null;
      if (liveClock && (boardColor === 'w' ? liveClock.white : liveClock.black) < 15000) return;
      const client = engineRef.current ??= new StockfishWorkerClient('lite', { hashMb: 16 });
      ponderRef.current = token;
      void client.analyze({ fen: game.fen(), movetimeMs: 1800, multipv: 3, skillLevel: 20,
        limitElo: Math.max(1320, Math.min(3190, Math.floor((boardBot?.targetElo ?? 2500) / 50) * 50 + 50))
      }).catch(() => {}).finally(() => { if (ponderRef.current === token) ponderRef.current = null; });
    }, 1200);
    const visibility = () => { if (document.visibilityState !== 'visible') stop(); };
    document.addEventListener('visibilitychange', visibility);
    return () => { window.clearTimeout(timer); document.removeEventListener('visibilitychange', visibility); stop(); };
  }, [isBotMode, started, isGameOver, game, fen, boardColor, boardBot?.id, boardBot?.title,
      boardBot?.targetElo, boardTime.seconds, boardTime.inc]);

  useEffect(() => {
    if (!isBotMode || !started || isGameOver) return;
    if (game.turn() === boardColor) return;
    let cancelled = false;
    setThinking(true);
    const elo = boardBot?.targetElo ?? 400;

    const clock = clockRef.current ? readClock(clockRef.current, performance.now()) : null;
    const remaining = clock ? (game.turn() === 'w' ? clock.white : clock.black)
      : boardTime.seconds > 0 ? boardTime.seconds * 1000 : null;
    const isGm = boardBot?.title === 'GM';
    const plan = offlineBotThinkPlan({ rating: elo, initialSeconds: boardTime.seconds,
      incrementSeconds: boardTime.inc, remainingMs: remaining, grandmaster: isGm,
      humanThinkMs: lastHumanThinkMs.current, roll: Math.random() });
    const startedAt = performance.now();
    const runBot = async () => {
      try {
        const legal = game.moves({ verbose: true });
        if (legal.length === 0) return;
        let chosenUci: string | null = null;
        const isBoss = boardBot?.id === 'local-narendra-modi';
        const blunderChance = isBoss ? 0 : plan.mistakeChance;
        const bookSan = isGm ? await chooseGmBookMove(boardBot.fideUrl?.split('/').pop(), game) : null;
        const bookMove = bookSan ? legal.find(m => m.san === bookSan) : undefined;
        const preferredUci = bookMove ? bookMove.from + bookMove.to + (bookMove.promotion ?? '') : undefined;
        if (cancelled || gameRef.current !== game || finishedRef.current) return;
        if (useStarterOpening(elo, isGm, game.history().length)) {
          chosenUci = starterOpeningMove(game.fen(), boardBot?.id);
        } else if (preferredUci) {
          // Preserve the observed repertoire exactly while in book. Search
          // strength and multi-PV pacing apply once the book has no move.
          chosenUci = preferredUci;
        } else if (!isGm && (elo <= 400 || (blunderChance > 0 && Math.random() < blunderChance))) {
          // The beginner roster is entirely local: no engine download or API
          // is needed. Favor captures/checks occasionally, with deliberate errors.
          const style = boardBot?.personality;
          const forcing = legal.filter(m => m.captured || m.san.includes('+') || m.san.includes('#'));
          const developing = legal.filter(m => /^[NBRQ]/.test(m.san) && !m.captured);
          const preferred = style === 'Aggressive' || style === 'Tactical' || style === 'Gambit-oriented'
            ? forcing : style === 'Positional' ? developing : legal;
          const pool = preferred.length && Math.random() > blunderChance ? preferred : legal;
          const pick = pool[Math.floor(Math.random() * pool.length)];
          chosenUci = `${pick.from}${pick.to}${pick.promotion ?? ''}`;
        } else {
          if (!engineRef.current) {
            engineRef.current = new StockfishWorkerClient('lite', { hashMb: 16 });
          }
          const depth = isBoss ? 18
            : elo <= 800 ? 3
            : elo <= 1200 ? 5
            : elo <= 1600 ? 8
            : elo <= 2000 ? 11
            : elo <= 2400 ? 14
            : 16;
          const res = await engineRef.current.analyze(isGm
            ? { fen: game.fen(), movetimeMs: plan.searchMs, multipv: plan.multiPv, skillLevel: 20,
                limitElo: Math.max(1320, Math.min(3190, plan.ratingBand + 50)) }
            : { fen: game.fen(), depth, movetimeMs: plan.searchMs, multipv: 2,
                ...(elo >= 1320 && !isBoss ? { limitElo: Math.max(1320, plan.ratingBand) }
                  : !isBoss ? { skillLevel: Math.max(0, Math.min(19, Math.floor((plan.ratingBand - 400) / 75))) } : {}) });
          if (isGm) {
            chosenUci = chooseGmStyleMove(game, boardBot.personality, res.lines, res.bestMove, preferredUci);
          } else if (res.lines.length >= 2 && elo < 1800 && Math.random() < 0.32) {
            chosenUci = res.lines[1].pv[0] ?? res.bestMove;
          } else {
            chosenUci = res.bestMove;
          }
        }
        if (cancelled || gameRef.current !== game || finishedRef.current) return;
        // Stockfish may return an empty, (none), or invalid bestmove without
        // throwing. Pick from this exact position's legal moves, including
        // the promotion suffix, so a recoverable engine failure never stalls.
        const enginePick = legal.find(m => `${m.from}${m.to}${m.promotion ?? ''}` === chosenUci);
        if (!enginePick && isGm) { setEngineError(true); return; }
        const pick = enginePick ?? legal[Math.floor(Math.random() * legal.length)];
        const wait = Math.max(0, plan.thinkMs - (performance.now() - startedAt));
        if (wait > 0) await new Promise<void>(resolve => window.setTimeout(resolve, wait));
        if (cancelled || gameRef.current !== game || finishedRef.current) return;
        if(playLocalMove(game,pick)&&!finishedRef.current)botReplyRef.current=game.fen();
      } catch {
        const legal = game.moves({ verbose: true });
        if (!cancelled && gameRef.current === game && boardBot?.title === 'GM') {
          engineRef.current?.dispose(); engineRef.current = null;
          setEngineError(true);
        } else if (!cancelled && legal.length > 0) {
          const pick = legal[Math.floor(Math.random() * legal.length)];
          if(playLocalMove(game,pick)&&!finishedRef.current)botReplyRef.current=game.fen();
        }
      } finally {
        if (!cancelled && gameRef.current === game && !finishedRef.current) setThinking(false);
      }
    };

    const t = window.setTimeout(() => { void runBot(); }, 0);
    return () => { cancelled = true; window.clearTimeout(t); };
  }, [isBotMode, started, fen, game, boardColor, isGameOver, boardBot?.targetElo, boardBot?.personality, boardTime.seconds, boardTime.inc, engineRetry]);

  const handleMove = (from: string, to: string, promotion?: string, queued=false) => {
    if (inspection.position) return false;
    if (isGameOver || (isBotMode && (thinking || hintBusy || game.turn() !== boardColor))) return false;
    const humanElapsed = queued ? 0 : Math.max(0, performance.now() - humanTurnStarted.current);
    const accepted=playLocalMove(game, { from: from as Square, to: to as Square, promotion });
    if (accepted && isBotMode) lastHumanThinkMs.current = humanElapsed;
    if(accepted&&!queued)premoves.clear();
    return accepted;
  };
  moveHandlerRef.current=handleMove;
  useEffect(()=>{
    if(!isBotMode||!started||thinking||isGameOver||!gPrefs.enablePremoves||
      botReplyRef.current!==fen||game.turn()!==boardColor)return;
    botReplyRef.current=null;
    const intent=premoves.queueRef.current[0];if(!intent)return;
    const mv=resolvePremove(fen,intent,boardColor);
    if(!mv){premoves.clear();return}
    premoves.consume();
    if(!moveHandlerRef.current(mv.from,mv.to,mv.promotion,true))premoves.clear();
  },[isBotMode,started,thinking,isGameOver,gPrefs.enablePremoves,fen,game,boardColor,premoves.clear,premoves.consume,premoves.queueRef]);
  useEffect(()=>{if(!gPrefs.enablePremoves||isGameOver||!isBotMode||!started){premoves.clear();botReplyRef.current=null}},[gPrefs.enablePremoves,isGameOver,isBotMode,started,premoves.clear]);
  useEffect(()=>{premoves.clear();botReplyRef.current=null},[boardColor,isBotMode,gameSerial,premoves.clear]);

  const requestHint = async () => {
    if (!isBotMode || thinking || isGameOver || hintBusy || game.turn() !== boardColor) return;
    if (ponderRef.current) { ponderRef.current = null; engineRef.current?.stop(); }
    const target = game, position = game.fen(), request = ++hintRequestRef.current;
    setHintBusy(true);
    try {
      if (!engineRef.current) engineRef.current = new StockfishWorkerClient('lite', { hashMb: 16 });
      const result = await engineRef.current.analyze({ fen: position, depth: 4, multipv: 1 });
      if (request !== hintRequestRef.current || gameRef.current !== target || target.fen() !== position || finishedRef.current) return;
      const legal = target.moves({ verbose: true }).find(m => `${m.from}${m.to}${m.promotion ?? ''}` === result.bestMove);
      if (legal) { assistance.current.hints++; setHintText(legal.san); }
    } catch { /* Engine unavailable; no assistance was shown. */ }
    finally { if (request === hintRequestRef.current) setHintBusy(false); }
  };

  const handleUndo = () => {
    inspection.live();
    if (thinking || game.history().length === 0) return;
    if (isBotMode) assistance.current.takebacks++;
    setHintText('');
    if(isBotMode){setSelectedBotId(gameBotRef.current);setPlayerColor(gameColorRef.current);setFlipped(gameColorRef.current==='b');}
    premoves.clear();botReplyRef.current=null;
    game.undo();
    let previousClock = clockHistoryRef.current.pop() ?? null;
    if (isBotMode && game.turn() !== gameColorRef.current && game.history().length > 0) {
      game.undo();
      previousClock = clockHistoryRef.current.pop() ?? null;
    }
    finishedRef.current = false;
    clockRef.current = previousClock ? { ...previousClock, startedAt: performance.now() } : null;
    const previousTimeControl = TIME_OPTIONS[gameTimeControlRef.current];
    setTcIdx(gameTimeControlRef.current);
    setVisibleClocks(previousClock ?? { white: previousTimeControl.seconds * 1000, black: previousTimeControl.seconds * 1000 });
    setFen(game.fen());
    const hist = game.history({ verbose: true });
    const prev = hist[hist.length - 1];
    setLastMove(prev ? { from: prev.from, to: prev.to } : null);
    setResignedBy(null);
    setTimeoutLoser(null);
    setResultOpen(false);
  };

  const historyVerbose = game.history({ verbose: true });
  const moveItems = historyVerbose.map((m, idx) => ({ ply: idx + 1, san: m.san }));
  const inspectionSans = useMemo(() => historyVerbose.map(m => m.san), [fen, game]);
  const inspection = useMoveInspection(new Chess().fen(), inspectionSans, gameSerial);
  const displayFen = inspection.position?.fen ?? fen;
  const captured = computeCapturedMaterial(displayFen);

  const outcome = useMemo<'white_win' | 'black_win' | 'draw' | null>(() => {
    if (resignedBy) return resignedBy === 'w' ? 'black_win' : 'white_win';
    if (timeoutLoser) return localTimeoutResult(game, timeoutLoser).outcome;
    if (game.isCheckmate()) return game.turn() === 'w' ? 'black_win' : 'white_win';
    if (game.isDraw() || game.isStalemate() || game.isInsufficientMaterial() || game.isThreefoldRepetition()) return 'draw';
    return null;
  }, [resignedBy, timeoutLoser, fen, game]);

  useEffect(() => {
    if (!isBotMode || !started || !localId.current || draftOwner.current !== owner) return;
    const id = localId.current;
    const ucis = game.history({ verbose: true }).map(m => m.from + m.to + (m.promotion ?? ''));
    if (outcome !== null) {
      if (ucis.length) {
        const row = {
          id, status: 'completed', mode: 'bot_practice', ratingScope: 'none',
          outcome, createdAt: gameStartedAtRef.current, completedAt: new Date().toISOString(),
          whiteUserId: boardColor === 'w' && owner !== 'guest' ? owner : null,
          blackUserId: boardColor === 'b' && owner !== 'guest' ? owner : null,
          timeCategory: boardTime.group.toLowerCase(), totalPlies: ucis.length, initialFen: new Chess().fen(), moves: ucis.map(uci => ({ uci })),
          pgn: game.pgn(), timeControlLabel: boardTime.label,
          participants: {
            white: { displayName: whiteName, isAi: boardColor === 'b' },
            black: { displayName: blackName, isAi: boardColor === 'w' },
          },
        };
        saveLocalBotHistory(owner, row);
      }
      const saved = readBotDraft(owner);
      if (saved?.id === id) { saveBotDraft(owner, null); setDraft(null); }
      return;
    }
    const next: BotDraft = { id, botId: gameBotRef.current, color: boardColor, moves: ucis,
      timeIndex: gameTimeControlRef.current, hints: allowHints, takebacks: allowTakebacks,
      hintsUsed: assistance.current.hints, takebacksUsed: assistance.current.takebacks,
      whiteMs, blackMs, startedAt: gameStartedAtRef.current };
    if (saveBotDraft(owner, next)) setDraft(next);
  }, [isBotMode, started, owner, game, fen, outcome, boardColor, whiteMs, blackMs, allowHints, allowTakebacks, hintText, gameSerial]);
  const termReason = resignedBy ? 'resignation' : timeoutLoser ? localTimeoutResult(game, timeoutLoser).reason : (boardTermination(game)?.reason ?? 'draw');

  const topIsWhite = flipped;
  const topIsBot = isBotMode && (topIsWhite ? boardColor !== 'w' : boardColor !== 'b');
  const bottomIsBot = isBotMode && !topIsBot;
  const topIsMe = isBotMode && !topIsBot;
  const bottomIsMe = isBotMode && !bottomIsBot;
  const myName = user?.profile.displayName ?? 'You';
  const botLabel = boardBot ? `${boardBot.kingName} (${botRatingLabel(boardBot)})` : 'Bot';
  const whiteName = isBotMode ? (boardColor === 'w' ? myName : botLabel) : 'White';
  const blackName = isBotMode ? (boardColor === 'b' ? myName : botLabel) : 'Black';

  return (
    <div className="play-layout play-layout-wide">
      <div className="board-col">
        <div style={{display:'flex',alignItems:'center',justifyContent:'space-between'}}>
          <h1 style={{fontSize:'1.2rem',margin:0}}>{isBotMode?'Play Bots':'Pass & Play'}</h1>
          {started&&!isGameOver&&<GameSettingsMenu controls={controls} premovesSupported={isBotMode}/>}
        </div>
        <div className="player-bar">
          <div className="player-meta">
            {topIsBot && boardBot ? (
              <LocalBotPortrait seed={boardBot.avatarSeed ?? 0} src={boardBot.avatar} size={32} />
            ) : (
              <PlayerAvatar userId={topIsMe ? user?.id : undefined} avatarVersion={topIsMe ? user?.profile.avatarVersion : undefined} displayName={topIsWhite ? whiteName : blackName} isAi={topIsBot} isMe={topIsMe} size={32} />
            )}
            <div style={{ minWidth: 0 }}>
              <div className="player-name">
                {topIsWhite ? whiteName : blackName}
                {topIsBot && thinking && <span className="muted tiny"> · thinking…</span>}
              </div>
              <div className="captured-row">
                {(topIsWhite ? captured.whiteCaptured : captured.blackCaptured).map((t, i) => (
                  <img key={i} src={pieceUrl(topIsWhite ? 'b' : 'w', t)} alt="" />
                ))}
                {(topIsWhite ? captured.whiteAdv : captured.blackAdv) > 0 && (
                  <span>+{topIsWhite ? captured.whiteAdv : captured.blackAdv}</span>
                )}
              </div>
            </div>
          </div>
          {boardTime.seconds > 0 && (
            <div className={`player-clock ${game.turn() === (topIsWhite ? 'w' : 'b') && !isGameOver ? 'active' : ''} ${started&&!isGameOver&&(topIsWhite?whiteMs:blackMs)>0&&(topIsWhite?whiteMs:blackMs)<=20000?'low':''}`}>
              {fmtClock(topIsWhite ? whiteMs : blackMs)}
            </div>
          )}
        </div>

        <ChessBoard
          fen={displayFen}
          flipped={flipped}
          interactive={!inspection.position && started && !isGameOver && (!isBotMode || (!thinking && !hintBusy && game.turn() === boardColor))}
          lastMove={inspection.position ? inspection.position.last : lastMove}
          interactionMode={gPrefs.interactionMode}
          autoQueen={gPrefs.autoQueen}
          animateMoves={true}
          onMove={handleMove}
          allowPremove={!inspection.position&&isBotMode&&started&&!isGameOver&&gPrefs.enablePremoves&&game.turn()!==boardColor}
          premoves={inspection.position ? [] : premoves.queue} projectQueuedMoves={gPrefs.premoveLimit>1}
          onPremove={(f,t,p)=>{if(isBotMode&&started&&!isGameOver&&game.turn()!==boardColor&&gPrefs.enablePremoves)premoves.enqueue(fen,{from:f,to:t,promotion:p},boardColor,gPrefs.premoveLimit)}}
          onCancelPremove={premoves.clear}
        />

        <div className="player-bar">
          <div className="player-meta">
            {bottomIsBot && boardBot ? (
              <LocalBotPortrait seed={boardBot.avatarSeed ?? 0} src={boardBot.avatar} size={32} />
            ) : (
              <PlayerAvatar
                userId={bottomIsMe ? user?.id : undefined}
                avatarVersion={bottomIsMe ? user?.profile.avatarVersion : undefined}
                displayName={topIsWhite ? blackName : whiteName}
                isAi={bottomIsBot}
                size={32}
                isMe={bottomIsMe}
              />
            )}
            <div style={{ minWidth: 0 }}>
              <div className="player-name" style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
                {bottomIsMe && user && <CountryFlag code={user.profile.countryCode} width={15} height={11} />}
                <span>{topIsWhite ? blackName : whiteName}</span>
              </div>
              <div className="captured-row">
                {(topIsWhite ? captured.blackCaptured : captured.whiteCaptured).map((t, i) => (
                  <img key={i} src={pieceUrl(topIsWhite ? 'w' : 'b', t)} alt="" />
                ))}
                {(topIsWhite ? captured.blackAdv : captured.whiteAdv) > 0 && (
                  <span>+{topIsWhite ? captured.blackAdv : captured.whiteAdv}</span>
                )}
              </div>
            </div>
          </div>
          {boardTime.seconds > 0 && (
            <div className={`player-clock ${game.turn() === (topIsWhite ? 'b' : 'w') && !isGameOver ? 'active' : ''} ${started&&!isGameOver&&(topIsWhite?blackMs:whiteMs)>0&&(topIsWhite?blackMs:whiteMs)<=20000?'low':''}`}>
              {fmtClock(topIsWhite ? blackMs : whiteMs)}
            </div>
          )}
        </div>
      </div>

      <div className={`side-panel ${isBotMode ? 'web-bot-panel' : ''}`}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
          <div style={{ fontWeight: 800, fontSize: '1.05rem', display: 'flex', alignItems: 'center', gap: 7 }}>
            {isBotMode ? <><Cpu size={18} /> Play Bots</> : <><Users size={18} /> Pass &amp; Play</>}
          </div>
          {!isBotMode && <span className="badge">Local</span>}
        </div>

        {isBotMode && (
          <>
            <div className="bot-picker">
              {selectedBot && <>
                <div className="bot-picker-intro">
                  <LocalBotPortrait seed={selectedBot.avatarSeed ?? 0} src={selectedBot.avatar} size={76}/>
                  <div className="bot-speech">{botGreeting(selectedBot)}</div>
                </div>
                <div className="bot-picker-heading">
                  {selectedBot.title === 'GM' && <span className="bot-gm-badge">GM</span>}
                  <strong>{selectedBot.kingName}{selectedBot.hasCrown ? ' 👑' : ''}</strong>
                  <span>{botRatingLabel(selectedBot)} Elo</span>
                  <img src={`./flags/${selectedBot.countryCode?.toLowerCase()}.svg`} alt={selectedBot.countryCode} width={22} height={15}/>
                </div>
                {selectedBot.title === 'GM' && selectedBot.peakLabel && (
                  <p className="bot-gm-meta">
                    <span>Historical FIDE classical peak {selectedBot.peakElo ?? selectedBot.targetElo} ({selectedBot.peakLabel}) · engine strength varies</span>
                    {selectedBot.fideUrl && (
                      <a href={selectedBot.fideUrl} target="_blank" rel="noopener noreferrer">FIDE profile ↗</a>
                    )}
                  </p>
                )}
              </>}
              <BotCategoryPicker bots={bots} selectedId={selectedBotId}
                onSelect={setSelectedBotId} stars={stars} disabled={started && !isGameOver} />
            </div>
            <div className="chip-row">
              {(['w', 'b', 'random'] as const).map((c) => (
                <button key={c} type="button" className={`chip ${playerColor === c ? 'active' : ''}`} onClick={() => setPlayerColor(c)} disabled={thinking || (started && !isGameOver)}>
                  {c === 'w' ? 'Play White' : c === 'b' ? 'Play Black' : 'Play Random'}
                </button>
              ))}
            </div>
          </>
        )}

        <details className="bot-clock-options">
          <summary>Options <span>· {tc.label}</span></summary>
          {['Untimed', 'Bullet', 'Blitz', 'Rapid', 'Classical'].map(group => <section key={group}>
            {group !== 'Untimed' && <h4>{group}</h4>}
            <div className="bot-clock-grid">
              {TIME_OPTIONS.map((opt, idx) => opt.group === group && (
                <button key={opt.label} type="button" aria-pressed={tcIdx === idx}
                  aria-label={opt.seconds > 0 ? `${opt.seconds / 60}+${opt.inc}` : 'No Timer'}
                  className={`chip ${tcIdx === idx ? 'active' : ''}`}
                  onClick={() => { setTcIdx(idx); if (!game.history().length && (!isBotMode || !started)) { setWhiteMs(opt.seconds * 1000); setBlackMs(opt.seconds * 1000); } }}
                  disabled={thinking || (started && !isGameOver && (isBotMode || game.history().length > 0))}>
                  {opt.label}
                </button>
              ))}
            </div>
          </section>)}
          {isBotMode && <div className="chip-row" aria-label="Practice assistance">
            <label><input type="checkbox" checked={allowHints} disabled={started && !isGameOver} onChange={e => setAllowHints(e.target.checked)} /> Hints</label>
            <label><input type="checkbox" checked={allowTakebacks} disabled={started && !isGameOver} onChange={e => setAllowTakebacks(e.target.checked)} /> Takebacks</label>
          </div>}
        </details>

        <button className="btn btn-primary btn-block" onClick={() => startFreshGame(started)} disabled={isBotMode&&!selectedBot}>
          {started && !isGameOver && (isBotMode || game.history().length > 0) ? 'Restart Game' : isBotMode ? draft?.botId === selectedBotId ? 'Resume Game' : 'Play' : 'Start Game'}
        </button>

        <VoiceChessStatus controls={controls}/>
        {premoves.queue.length>0&&<div className="notice tiny">Premoves queued <button className="btn btn-sm" onClick={premoves.clear}>Cancel All</button></div>}
        {isBotMode && allowHints && started && !isGameOver && <div className="chip-row">
          <button className="btn btn-sm" disabled={!!inspection.position || thinking || hintBusy || game.turn() !== boardColor} onClick={() => void requestHint()}>
            {hintBusy ? 'Finding hint…' : 'Hint'}
          </button>
          {hintText && <span role="status">Hint: {hintText}</span>}
        </div>}
        <MoveList moves={moveItems} height={240} emptyText="Make a move on the board"
          selectedPly={inspection.ply ?? moveItems.length} onSelectPly={inspection.select} />
        {inspection.position && <button className="btn btn-sm" onClick={inspection.live}>Return to live game</button>}
        {engineError && !isGameOver && <div role="alert">Stockfish could not start. <button className="btn btn-sm" onClick={() => {
          engineRef.current?.dispose(); engineRef.current = null;
          setEngineError(false); setEngineRetry(n => n + 1);
        }}>Retry GM move</button></div>}

        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 6 }}>
          <button className="btn btn-sm" onClick={() => setFlipped((f) => !f)}><RotateCcw size={14} /> Flip</button>
          {(!isBotMode || allowTakebacks) && <button className="btn btn-sm" disabled={!!inspection.position || game.history().length === 0 || thinking} onClick={handleUndo}><Undo2 size={14} /> Undo</button>}
          <button className="btn btn-sm btn-danger" disabled={!started || isGameOver} onClick={()=>setResignPrompt(true)}>
            <Flag size={14} /> Resign
          </button>
        </div>

        <div style={{ display: 'flex', justifyContent: 'space-between', paddingTop: 4 }}>
          <Link to={isBotMode ? '/local' : '/bots'} className="tiny">
            Switch to {isBotMode ? 'Pass & Play' : 'Play Bots'} →
          </Link>
          <Link to="/play" className="tiny">Play Online →</Link>
        </div>
      </div>

      <ConfirmResign open={resignPrompt} onCancel={()=>setResignPrompt(false)} onConfirm={()=>{
        if(checkLocalTimeout())return;
        finishedRef.current=true;botReplyRef.current=null;premoves.clear();clockRef.current=null;
        setThinking(false);setResignedBy(isBotMode?boardColor:game.turn());setResultOpen(true);soundService.playGameEnd();
      }}/>
      <PostGameResultModal
        open={resultOpen && outcome !== null}
        title={outcome === 'draw' ? 'Draw' : (isBotMode ? ((outcome === 'white_win' && boardColor === 'w') || (outcome === 'black_win' && boardColor === 'b') ? 'Victory!' : 'Defeat') : (outcome === 'white_win' ? 'White Wins!' : 'Black Wins!'))}
        outcomeKind={outcome === 'draw' ? 'draw' : (isBotMode ? ((outcome === 'white_win' && boardColor === 'w') || (outcome === 'black_win' && boardColor === 'b') ? 'victory' : 'defeat') : 'victory')}
        outcome={outcome}
        terminationReason={termReason}
        myColor={isBotMode ? (boardColor === 'w' ? 'white' : 'black') : null}
        scoreLabel={outcome === 'draw' ? '½ – ½' : outcome === 'white_win' ? '1 – 0' : '0 – 1'}
        whiteName={whiteName}
        blackName={blackName}
        whiteRating={isBotMode && boardColor === 'b' ? boardBot ? botRatingLabel(boardBot) : '400' : undefined}
        blackRating={isBotMode && boardColor === 'w' ? boardBot ? botRatingLabel(boardBot) : '400' : undefined}
        whiteMeta={{
          displayName: whiteName,
          id: isBotMode && boardColor === 'w' ? user?.id : undefined,
          avatarVersion: isBotMode && boardColor === 'w' ? user?.profile.avatarVersion : undefined,
          countryCode: isBotMode && boardColor === 'w' ? (user?.profile.countryCode ?? 'UN') : 'UN',
          isAi: isBotMode && boardColor === 'b',
          rating: isBotMode && boardColor === 'b' ? boardBot?.targetElo ?? null : null,
        }}
        blackMeta={{
          displayName: blackName,
          id: isBotMode && boardColor === 'b' ? user?.id : undefined,
          avatarVersion: isBotMode && boardColor === 'b' ? user?.profile.avatarVersion : undefined,
          countryCode: isBotMode && boardColor === 'b' ? (user?.profile.countryCode ?? 'UN') : 'UN',
          isAi: isBotMode && boardColor === 'w',
          rating: isBotMode && boardColor === 'w' ? boardBot?.targetElo ?? null : null,
        }}
        ratingScopeLabel={isBotMode ? 'Practice · Unrated' : 'Pass & Play'}
        moveCount={moveItems.length}
        pgn={game.pgn()}
        pgnEvent={isBotMode ? 'Bot Practice' : 'Pass & Play'}
        pgnStartedAt={gameStartedAtRef.current}
        pgnTimeControl={TIME_OPTIONS[gameTimeControlRef.current].seconds > 0 ? `${TIME_OPTIONS[gameTimeControlRef.current].seconds}+${TIME_OPTIONS[gameTimeControlRef.current].inc}` : '-'}
        analysisHref="/analysis"
        onClose={() => setResultOpen(false)}
        onNewGame={() => startFreshGame(true)}
      />
    </div>
  );
};
