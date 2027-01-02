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

const botTiers = ['Beginner', 'Intermediate', 'Advanced', 'Master', 'Indian GMs', 'Final Boss'];
const botTier = (b: { id: string; targetElo: number; category?: string }) => {
  if (b.category) {
    const idx = botTiers.indexOf(b.category);
    if (idx >= 0) return idx;
  }
  return b.id === 'local-narendra-modi' ? 5 :
    b.targetElo < 1000 ? 0 : b.targetElo < 1600 ? 1 : b.targetElo < 2200 ? 2 : 3;
};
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
  useEffect(() => { setStars(readBotStars(owner)); }, [owner]);
  const [tcIdx, setTcIdx] = useState(0);
  const [playerColor, setPlayerColor] = useState<'w' | 'b'>('w');
  const [game, setGame] = useState(() => new Chess());
  const [fen, setFen] = useState(() => new Chess().fen());
  const [lastMove, setLastMove] = useState<{ from: string; to: string } | null>(null);
  const [flipped, setFlipped] = useState(false);
  const [thinking, setThinking] = useState(false);
  const [started, setStarted] = useState(!isBotMode);
  const [resultOpen, setResultOpen] = useState(false);
  const [resignedBy, setResignedBy] = useState<'w' | 'b' | null>(null);
  const [whiteMs, setWhiteMs] = useState(0);
  const [blackMs, setBlackMs] = useState(0);
  const lowTimeWarningRef=useRef<Set<string>>(new Set());
  const [timeoutLoser, setTimeoutLoser] = useState<'w' | 'b' | null>(null);
  const engineRef = useRef<StockfishWorkerClient | null>(null);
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
  const [hintText, setHintText] = useState('');
  const [hintBusy, setHintBusy] = useState(false);
  const premoves=usePremoveQueue();
  const botReplyRef=useRef<string|null>(null);
  const moveHandlerRef=useRef<(f:string,t:string,p?:string,queued?:boolean)=>boolean>(()=>false);

  useEffect(() => {
    return () => {
      engineRef.current?.dispose();
      engineRef.current = null;
    };
  }, []);

  const selectedBot = bots.find((b) => b.id === selectedBotId) ?? bots[0] ?? null;
  const tc = TIME_OPTIONS[tcIdx];

  const isGameOver = game.isGameOver() || resignedBy !== null || timeoutLoser !== null;
  const controls=useGameControls({
    sessionKey:`${gameSerial}:${isBotMode}:${playerColor}`,active:started&&!isGameOver,
    voiceEligible:tc.seconds>=600,
    canMove:started&&!isGameOver&&(!isBotMode||(!thinking&&!hintBusy&&game.turn()===playerColor)),
    fen,move:(f,t,p)=>moveHandlerRef.current(f,t,p),
  });
  const gPrefs=controls.prefs;
  useEffect(()=>{premoves.clear();},[gPrefs.premoveLimit,premoves.clear]);
  useEffect(()=>{
    if(!started||isGameOver||tc.seconds<=0)return;
    for(const [color,ms] of [['w',whiteMs],['b',blackMs]] as const) {
      if(isBotMode&&color!==playerColor)continue;
      const key=`${gameSerial}:${color}`;
      if(ms>0&&ms<=20000&&!lowTimeWarningRef.current.has(key)){
        lowTimeWarningRef.current.add(key);soundService.playLowTime?.();vibrateMove(gPrefs.vibration);
      }
    }
  },[started,isGameOver,tc.seconds,whiteMs,blackMs,gameSerial,gPrefs.vibration,isBotMode,playerColor]);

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
    if (!started || isGameOver || tc.seconds === 0) return;
    const id = window.setInterval(checkLocalTimeout, 250);
    return () => window.clearInterval(id);
  }, [started, isGameOver, tc.seconds, game]);

  // A local match begins timing on its first legal move, as before. Preserve the
  // clock before each move so practice undo restores timing as well as the board.
  const playLocalMove = (target: Chess, move: { from: Square; to: Square; promotion?: string }) => {
    if (target !== gameRef.current || finishedRef.current || target.isGameOver()) return false;
    const now = performance.now();
    if (checkLocalTimeout(now)) return false;
    const before = clockRef.current;
    let advanced: RunningClock | null = null;
    if (tc.seconds > 0) {
      const base = before ?? { white: tc.seconds * 1000, black: tc.seconds * 1000, turn: target.turn() === 'w' ? 'white' as const : 'black' as const, startedAt: now };
      advanced = clockAfterMove(base, now, tc.inc * 1000);
      if (!advanced) return false;
    }
    let mv;
    try { mv = target.move(move); } catch { return false; }
    // Undo returns to the saved clock at the start of the undone ply,
    // including any pre-existing increment, not the time after thinking.
    if (target.history().length === 1) gameTimeControlRef.current = tcIdx;
    clockHistoryRef.current.push(before ? { ...before } : null);
    clockRef.current = advanced;
    if (advanced) setVisibleClocks(advanced);
    setHintText('');
    setFen(target.fen()); vibrateMove(gPrefs.vibration); setLastMove({ from: mv.from, to: mv.to });
    if (target.isCheck()) soundService.playCheck();
    else if (mv.captured) soundService.playCapture();
    else if (mv.flags.includes('k') || mv.flags.includes('q')) soundService.playCastle();
    else soundService.playMove();
    if (target.isGameOver()) {
      if (isBotMode) {
        const won = (target.isCheckmate() && target.turn() !== playerColor);
        const n = earnedBotStars(won, assistance.current.hints, assistance.current.takebacks);
        if (n) { saveBotStars(owner, gameBotRef.current, n); setStars(readBotStars(owner)); }
      }
      finishedRef.current = true; botReplyRef.current=null;premoves.clear(); clockRef.current = null;
      setThinking(false); setResultOpen(true); soundService.playGameEnd();
    }
    return true;
  };

  const startFreshGame = () => {
    if(isBotMode&&!selectedBot)return;
    assistance.current = { hints: 0, takebacks: 0 };
    setHintText(''); setHintBusy(false);
    setGameSerial(s=>s+1);botReplyRef.current=null;premoves.clear();lowTimeWarningRef.current.clear();
    const next = new Chess();
    gameRef.current = next;
    finishedRef.current = false;
    clockRef.current = null;
    clockHistoryRef.current = [];
    gameTimeControlRef.current = tcIdx;
    gameBotRef.current=selectedBot?.id??'';gameColorRef.current=playerColor;
    gameStartedAtRef.current = new Date().toISOString();
    setGame(next);
    setFen(next.fen());
    setLastMove(null);
    setResignedBy(null);
    setTimeoutLoser(null);
    setResultOpen(false);
    setThinking(false);
    setWhiteMs(tc.seconds * 1000);
    setBlackMs(tc.seconds * 1000);
    setFlipped(isBotMode && playerColor === 'b');
    setStarted(true);
  };

  // Trigger local Stockfish 18 Lite bot reply when playing bots
  useEffect(() => {
    if (!isBotMode || !started || isGameOver) return;
    if (game.turn() === playerColor) return;
    let cancelled = false;
    setThinking(true);
    const elo = selectedBot?.targetElo ?? 400;

    const runBot = async () => {
      try {
        const legal = game.moves({ verbose: true });
        if (legal.length === 0) return;
        let chosenUci: string | null = null;

        // Scale blunder rate & search depth smoothly across Beginner -> GMs -> Final Boss.
        const isBoss = selectedBot?.id === 'local-narendra-modi';
        const blunderChance = isBoss ? 0
          : elo <= 400 ? 0.65
          : elo <= 800 ? 0.40
          : elo <= 1200 ? 0.18
          : elo <= 1600 ? 0.08
          : elo <= 2000 ? 0.03
          : elo <= 2400 ? 0.01
          : 0;
        if (elo <= 400 || (blunderChance > 0 && Math.random() < blunderChance)) {
          // The beginner roster is entirely local: no engine download or API
          // is needed. Favor captures/checks occasionally, with deliberate errors.
          const style = selectedBot?.personality;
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
          const res = await engineRef.current.analyze({ fen: game.fen(), depth, multipv: 2 });
          if (res.lines.length >= 2 && elo < 1800 && Math.random() < 0.32) {
            chosenUci = res.lines[1].pv[0] ?? res.bestMove;
          } else {
            chosenUci = res.bestMove;
          }
        }
        if (cancelled || gameRef.current !== game || finishedRef.current) return;
        // Stockfish may return an empty, (none), or invalid bestmove without
        // throwing. Pick from this exact position's legal moves, including
        // the promotion suffix, so a recoverable engine failure never stalls.
        const pick = legal.find(m => `${m.from}${m.to}${m.promotion ?? ''}` === chosenUci)
          ?? legal[Math.floor(Math.random() * legal.length)];
        if(playLocalMove(game,pick)&&!finishedRef.current)botReplyRef.current=game.fen();
      } catch {
        const legal = game.moves({ verbose: true });
        if (!cancelled && legal.length > 0) {
          const pick = legal[Math.floor(Math.random() * legal.length)];
          if(playLocalMove(game,pick)&&!finishedRef.current)botReplyRef.current=game.fen();
        }
      } finally {
        if (!cancelled && gameRef.current === game && !finishedRef.current) setThinking(false);
      }
    };

    const t = window.setTimeout(() => { void runBot(); }, 320);
    return () => { cancelled = true; window.clearTimeout(t); };
  }, [isBotMode, started, fen, game, playerColor, isGameOver, selectedBot?.targetElo, selectedBot?.personality]);

  const handleMove = (from: string, to: string, promotion?: string, queued=false) => {
    if (isGameOver || (isBotMode && (thinking || hintBusy || game.turn() !== playerColor))) return false;
    const accepted=playLocalMove(game, { from: from as Square, to: to as Square, promotion });
    if(accepted&&!queued)premoves.clear();
    return accepted;
  };
  moveHandlerRef.current=handleMove;
  useEffect(()=>{
    if(!isBotMode||!started||thinking||isGameOver||!gPrefs.enablePremoves||
      botReplyRef.current!==fen||game.turn()!==playerColor)return;
    botReplyRef.current=null;
    const intent=premoves.queueRef.current[0];if(!intent)return;
    const mv=resolvePremove(fen,intent,playerColor);
    if(!mv){premoves.clear();return}
    premoves.consume();
    if(!moveHandlerRef.current(mv.from,mv.to,mv.promotion,true))premoves.clear();
  },[isBotMode,started,thinking,isGameOver,gPrefs.enablePremoves,fen,game,playerColor,premoves.clear,premoves.consume,premoves.queueRef]);
  useEffect(()=>{if(!gPrefs.enablePremoves||isGameOver||!isBotMode||!started){premoves.clear();botReplyRef.current=null}},[gPrefs.enablePremoves,isGameOver,isBotMode,started,premoves.clear]);
  useEffect(()=>{premoves.clear();botReplyRef.current=null},[playerColor,isBotMode,gameSerial,premoves.clear]);

  const requestHint = async () => {
    if (!isBotMode || thinking || isGameOver || hintBusy || game.turn() !== playerColor) return;
    const target = game, position = game.fen();
    setHintBusy(true);
    try {
      if (!engineRef.current) engineRef.current = new StockfishWorkerClient('lite', { hashMb: 16 });
      const result = await engineRef.current.analyze({ fen: position, depth: 4, multipv: 1 });
      if (gameRef.current !== target || target.fen() !== position || finishedRef.current) return;
      const legal = target.moves({ verbose: true }).find(m => `${m.from}${m.to}${m.promotion ?? ''}` === result.bestMove);
      if (legal) { assistance.current.hints++; setHintText(legal.san); }
    } catch { /* Engine unavailable; no assistance was shown. */ }
    finally { setHintBusy(false); }
  };

  const handleUndo = () => {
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
  const captured = computeCapturedMaterial(fen);

  const outcome = useMemo<'white_win' | 'black_win' | 'draw' | null>(() => {
    if (resignedBy) return resignedBy === 'w' ? 'black_win' : 'white_win';
    if (timeoutLoser) return localTimeoutResult(game, timeoutLoser).outcome;
    if (game.isCheckmate()) return game.turn() === 'w' ? 'black_win' : 'white_win';
    if (game.isDraw() || game.isStalemate() || game.isInsufficientMaterial() || game.isThreefoldRepetition()) return 'draw';
    return null;
  }, [resignedBy, timeoutLoser, fen, game]);

  const termReason = resignedBy ? 'resignation' : timeoutLoser ? localTimeoutResult(game, timeoutLoser).reason : (boardTermination(game)?.reason ?? 'draw');

  const topIsWhite = flipped;
  const topIsBot = isBotMode && (topIsWhite ? playerColor !== 'w' : playerColor !== 'b');
  const bottomIsBot = isBotMode && !topIsBot;
  const topIsMe = isBotMode && !topIsBot;
  const bottomIsMe = isBotMode && !bottomIsBot;
  const myName = user?.profile.displayName ?? 'You';
  const botLabel = selectedBot ? `${selectedBot.kingName} (${botRatingLabel(selectedBot)})` : 'Bot';
  const whiteName = isBotMode ? (playerColor === 'w' ? myName : botLabel) : 'White';
  const blackName = isBotMode ? (playerColor === 'b' ? myName : botLabel) : 'Black';

  return (
    <div className="play-layout play-layout-wide">
      <div className="board-col">
        <div style={{display:'flex',alignItems:'center',justifyContent:'space-between'}}>
          <h1 style={{fontSize:'1.2rem',margin:0}}>{isBotMode?'Play Bots':'Pass & Play'}</h1>
          {started&&!isGameOver&&<GameSettingsMenu controls={controls} premovesSupported={isBotMode}/>}
        </div>
        <div className="player-bar">
          <div className="player-meta">
            {topIsBot && selectedBot ? (
              <LocalBotPortrait seed={selectedBot.avatarSeed ?? 0} src={selectedBot.avatar} size={32} />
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
          {tc.seconds > 0 && (
            <div className={`player-clock ${game.turn() === (topIsWhite ? 'w' : 'b') && !isGameOver ? 'active' : ''} ${started&&!isGameOver&&(topIsWhite?whiteMs:blackMs)>0&&(topIsWhite?whiteMs:blackMs)<=20000?'low':''}`}>
              {fmtClock(topIsWhite ? whiteMs : blackMs)}
            </div>
          )}
        </div>

        <ChessBoard
          fen={fen}
          flipped={flipped}
          interactive={started && !isGameOver && (!isBotMode || (!thinking && !hintBusy && game.turn() === playerColor))}
          lastMove={lastMove}
          interactionMode={gPrefs.interactionMode}
          autoQueen={gPrefs.autoQueen}
          animateMoves={true}
          onMove={handleMove}
          allowPremove={isBotMode&&started&&!isGameOver&&gPrefs.enablePremoves&&game.turn()!==playerColor}
          premoves={premoves.queue} projectQueuedMoves={gPrefs.premoveLimit>1}
          onPremove={(f,t,p)=>{if(isBotMode&&started&&!isGameOver&&game.turn()!==playerColor&&gPrefs.enablePremoves)premoves.enqueue(fen,{from:f,to:t,promotion:p},playerColor,gPrefs.premoveLimit)}}
          onCancelPremove={premoves.clear}
        />

        <div className="player-bar">
          <div className="player-meta">
            {bottomIsBot && selectedBot ? (
              <LocalBotPortrait seed={selectedBot.avatarSeed ?? 0} src={selectedBot.avatar} size={32} />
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
          {tc.seconds > 0 && (
            <div className={`player-clock ${game.turn() === (topIsWhite ? 'b' : 'w') && !isGameOver ? 'active' : ''} ${started&&!isGameOver&&(topIsWhite?blackMs:whiteMs)>0&&(topIsWhite?blackMs:whiteMs)<=20000?'low':''}`}>
              {fmtClock(topIsWhite ? blackMs : whiteMs)}
            </div>
          )}
        </div>
      </div>

      <div className="side-panel">
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
          <div style={{ fontWeight: 800, fontSize: '1.05rem', display: 'flex', alignItems: 'center', gap: 7 }}>
            {isBotMode ? <><Cpu size={18} /> Play Bots</> : <><Users size={18} /> Pass &amp; Play</>}
          </div>
          <span className="badge">{isBotMode ? 'Practice · Fixed' : 'Local'}</span>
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
              <p className="tiny muted">Win without hints or takebacks for 3 stars. Your best result is saved.</p>
              <div className="bot-tier-scroll" aria-label="Choose an opponent">
                {botTiers.map((tier, index) => {
                  const members = bots.filter(b => botTier(b) === index);
                  if (!members.length) return null;
                  return <section className="bot-tier" key={tier}>
                    <h3>{tier} <small>{members.length}</small></h3>
                    <div className="local-bot-grid">
                      {members.map(b => <button key={b.id} type="button"
                        className={`local-bot-card ${selectedBotId === b.id ? 'selected' : ''}`}
                        aria-label={`${b.kingName}, ${botRatingLabel(b)} Elo, ${stars[b.id] || 0} stars`}
                        title={`${b.kingName} (${botRatingLabel(b)} Elo)`}
                        aria-pressed={selectedBotId === b.id} disabled={started && !isGameOver}
                        onClick={() => setSelectedBotId(b.id)}>
                        <span className="bot-card-portrait">
                          <LocalBotPortrait seed={b.avatarSeed ?? 0} src={b.avatar} size={72}/>
                          {(stars[b.id] || 0) > 0 && <span className="bot-stars-overlay" aria-hidden="true">
                            {'★'.repeat(stars[b.id])}
                          </span>}
                        </span>
                      </button>)}
                    </div>
                  </section>;
                })}
                <p className="bot-disclaimer">
                  All 250 portraits are AI illustrations. GM peak ratings reflect historical FIDE classical snapshots; no endorsement is implied.
                </p>
              </div>
            </div>
            <div className="chip-row">
              {(['w', 'b'] as const).map((c) => (
                <button key={c} type="button" className={`chip ${playerColor === c ? 'active' : ''}`} onClick={() => setPlayerColor(c)} disabled={thinking || (started && !isGameOver)}>
                  {c === 'w' ? 'Play White' : 'Play Black'}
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
                  onClick={() => { setTcIdx(idx); if (!game.history().length) { setWhiteMs(opt.seconds * 1000); setBlackMs(opt.seconds * 1000); } }}
                  disabled={thinking || (started && !isGameOver && (isBotMode || game.history().length > 0))}>
                  {opt.label}
                </button>
              ))}
            </div>
          </section>)}
        </details>

        <button className="btn btn-primary btn-block" onClick={startFreshGame} disabled={isBotMode&&!selectedBot}>
          {started && game.history().length > 0 ? 'Restart Game' : 'Start Game'}
        </button>

        <VoiceChessStatus controls={controls}/>
        {premoves.queue.length>0&&<div className="notice tiny">Premoves queued <button className="btn btn-sm" onClick={premoves.clear}>Cancel All</button></div>}
        {isBotMode && started && !isGameOver && <div className="chip-row">
          <button className="btn btn-sm" disabled={thinking || hintBusy || game.turn() !== playerColor} onClick={() => void requestHint()}>
            {hintBusy ? 'Finding hint…' : 'Hint'}
          </button>
          {hintText && <span role="status">Hint: {hintText}</span>}
        </div>}
        <MoveList moves={moveItems} height={240} emptyText="Make a move on the board" />

        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 6 }}>
          <button className="btn btn-sm" onClick={() => setFlipped((f) => !f)}><RotateCcw size={14} /> Flip</button>
          <button className="btn btn-sm" disabled={game.history().length === 0 || thinking} onClick={handleUndo}><Undo2 size={14} /> Undo</button>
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
        setThinking(false);setResignedBy(isBotMode?playerColor:game.turn());setResultOpen(true);soundService.playGameEnd();
      }}/>
      <PostGameResultModal
        open={resultOpen && outcome !== null}
        title={outcome === 'draw' ? 'Draw' : (isBotMode ? ((outcome === 'white_win' && playerColor === 'w') || (outcome === 'black_win' && playerColor === 'b') ? 'Victory!' : 'Defeat') : (outcome === 'white_win' ? 'White Wins!' : 'Black Wins!'))}
        outcomeKind={outcome === 'draw' ? 'draw' : (isBotMode ? ((outcome === 'white_win' && playerColor === 'w') || (outcome === 'black_win' && playerColor === 'b') ? 'victory' : 'defeat') : 'victory')}
        outcome={outcome}
        terminationReason={termReason}
        myColor={isBotMode ? (playerColor === 'w' ? 'white' : 'black') : null}
        scoreLabel={outcome === 'draw' ? '½ – ½' : outcome === 'white_win' ? '1 – 0' : '0 – 1'}
        whiteName={whiteName}
        blackName={blackName}
        whiteRating={isBotMode && playerColor === 'b' ? selectedBot ? botRatingLabel(selectedBot) : '400' : undefined}
        blackRating={isBotMode && playerColor === 'w' ? selectedBot ? botRatingLabel(selectedBot) : '400' : undefined}
        whiteMeta={{
          displayName: whiteName,
          id: isBotMode && playerColor === 'w' ? user?.id : undefined,
          avatarVersion: isBotMode && playerColor === 'w' ? user?.profile.avatarVersion : undefined,
          countryCode: isBotMode && playerColor === 'w' ? (user?.profile.countryCode ?? 'UN') : 'UN',
          isAi: isBotMode && playerColor === 'b',
          rating: isBotMode && playerColor === 'b' ? selectedBot?.targetElo ?? null : null,
        }}
        blackMeta={{
          displayName: blackName,
          id: isBotMode && playerColor === 'b' ? user?.id : undefined,
          avatarVersion: isBotMode && playerColor === 'b' ? user?.profile.avatarVersion : undefined,
          countryCode: isBotMode && playerColor === 'b' ? (user?.profile.countryCode ?? 'UN') : 'UN',
          isAi: isBotMode && playerColor === 'w',
          rating: isBotMode && playerColor === 'w' ? selectedBot?.targetElo ?? null : null,
        }}
        ratingScopeLabel={isBotMode ? 'Practice · Unrated' : 'Pass & Play'}
        moveCount={moveItems.length}
        pgn={game.pgn()}
        pgnEvent={isBotMode ? 'Bot Practice' : 'Pass & Play'}
        pgnStartedAt={gameStartedAtRef.current}
        pgnTimeControl={TIME_OPTIONS[gameTimeControlRef.current].seconds > 0 ? `${TIME_OPTIONS[gameTimeControlRef.current].seconds}+${TIME_OPTIONS[gameTimeControlRef.current].inc}` : '-'}
        analysisHref="/analysis"
        onClose={() => setResultOpen(false)}
        onNewGame={startFreshGame}
      />
    </div>
  );
};
