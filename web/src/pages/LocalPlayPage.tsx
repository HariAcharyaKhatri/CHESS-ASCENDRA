import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Chess, type Square } from 'chess.js';
import { Cpu, Flag, RotateCcw, Undo2, Users } from 'lucide-react';
import { ChessBoard, computeCapturedMaterial, pieceUrl } from '../components/ChessBoard';
import { MoveList } from '../components/MoveList';
import { PostGameResultModal } from '../components/PostGameResultModal';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { CountryFlag } from '../components/CountryFlag';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { soundService } from '../services/soundService';
import { StockfishWorkerClient } from '../engine/stockfishWorker';
import { loadGameplayPrefs } from '../utils/gameplayPrefs';

interface BotEntry {
  id: string;
  kingName: string;
  armyName: string;
  targetElo: number;
  personality: string;
}

const TIME_OPTIONS = [
  { label: 'Untimed', seconds: 0, inc: 0 },
  { label: '3+0', seconds: 180, inc: 0 },
  { label: '5+0', seconds: 300, inc: 0 },
  { label: '10+0', seconds: 600, inc: 0 },
  { label: '15+10', seconds: 900, inc: 10 },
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
  const gPrefs = useMemo(() => loadGameplayPrefs(), []);

  const [bots, setBots] = useState<BotEntry[]>([]);
  const [selectedBotId, setSelectedBotId] = useState<string>('');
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
  const [timeoutLoser, setTimeoutLoser] = useState<'w' | 'b' | null>(null);
  const engineRef = useRef<StockfishWorkerClient | null>(null);

  useEffect(() => {
    if (!isBotMode) return;
    apiRequest<{ bots?: BotEntry[] }>('/api/v1/config/registry', { auth: false })
      .then((d) => {
        const list = d.bots ?? [];
        setBots(list);
        if (list.length > 0 && !selectedBotId) {
          setSelectedBotId(list[0].id);
        }
      })
      .catch(() => {});
  }, [isBotMode, selectedBotId]);

  useEffect(() => {
    return () => {
      engineRef.current?.dispose();
      engineRef.current = null;
    };
  }, []);

  const selectedBot = bots.find((b) => b.id === selectedBotId) ?? bots[0] ?? null;
  const tc = TIME_OPTIONS[tcIdx];

  const isGameOver = game.isGameOver() || resignedBy !== null || timeoutLoser !== null;

  useEffect(() => {
    if (!started || isGameOver || tc.seconds === 0 || game.history().length === 0) return;
    const id = window.setInterval(() => {
      const turn = game.turn();
      if (turn === 'w') {
        setWhiteMs((prev) => {
          const next = Math.max(0, prev - 250);
          if (next === 0) { setTimeoutLoser('w'); setResultOpen(true); soundService.playGameEnd(); }
          return next;
        });
      } else {
        setBlackMs((prev) => {
          const next = Math.max(0, prev - 250);
          if (next === 0) { setTimeoutLoser('b'); setResultOpen(true); soundService.playGameEnd(); }
          return next;
        });
      }
    }, 250);
    return () => window.clearInterval(id);
  }, [started, isGameOver, tc.seconds, game, fen]);

  const startFreshGame = () => {
    const next = new Chess();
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

        // Low-rated bots make realistic mistakes; stronger bots query local Stockfish 18 Lite.
        const blunderChance = elo <= 400 ? 0.65 : elo <= 800 ? 0.40 : elo <= 1200 ? 0.18 : 0.04;
        if (Math.random() < blunderChance) {
          const pick = legal[Math.floor(Math.random() * legal.length)];
          chosenUci = `${pick.from}${pick.to}${pick.promotion ?? ''}`;
        } else {
          if (!engineRef.current) {
            engineRef.current = new StockfishWorkerClient('lite', { hashMb: 16 });
          }
          const depth = elo <= 800 ? 3 : elo <= 1200 ? 5 : elo <= 1600 ? 8 : elo <= 2000 ? 11 : 13;
          const res = await engineRef.current.analyze({ fen: game.fen(), depth, multipv: 2 });
          if (res.lines.length >= 2 && elo < 1800 && Math.random() < 0.32) {
            chosenUci = res.lines[1].pv[0] ?? res.bestMove;
          } else {
            chosenUci = res.bestMove;
          }
        }
        if (cancelled || !chosenUci || chosenUci.length < 4) return;
        const from = chosenUci.slice(0, 2) as Square;
        const to = chosenUci.slice(2, 4) as Square;
        const promotion = chosenUci.length >= 5 ? (chosenUci[4] as 'q' | 'r' | 'b' | 'n') : undefined;
        const mv = game.move({ from, to, promotion });
        if (mv) {
          setFen(game.fen());
          setLastMove({ from: mv.from, to: mv.to });
          if (game.isCheck()) soundService.playCheck();
          else if (mv.captured) soundService.playCapture();
          else if (mv.flags.includes('k') || mv.flags.includes('q')) soundService.playCastle();
          else soundService.playMove();
          if (game.isGameOver()) { setResultOpen(true); soundService.playGameEnd(); }
        }
      } catch {
        const legal = game.moves({ verbose: true });
        if (!cancelled && legal.length > 0) {
          const pick = legal[Math.floor(Math.random() * legal.length)];
          const mv = game.move(pick);
          if (mv) { setFen(game.fen()); setLastMove({ from: mv.from, to: mv.to }); }
        }
      } finally {
        if (!cancelled) setThinking(false);
      }
    };

    const t = window.setTimeout(() => { void runBot(); }, 320);
    return () => { cancelled = true; window.clearTimeout(t); };
  }, [isBotMode, started, fen, game, playerColor, isGameOver, selectedBot?.targetElo]);

  const handleMove = (from: string, to: string, promotion?: string) => {
    if (isGameOver || (isBotMode && (thinking || game.turn() !== playerColor))) return false;
    try {
      const mv = game.move({ from: from as Square, to: to as Square, promotion: promotion as 'q' | 'r' | 'b' | 'n' | undefined });
      if (!mv) return false;
      if (tc.inc > 0) {
        if (mv.color === 'w') setWhiteMs((v) => v + tc.inc * 1000);
        else setBlackMs((v) => v + tc.inc * 1000);
      }
      setFen(game.fen());
      setLastMove({ from: mv.from, to: mv.to });
      if (game.isCheck()) soundService.playCheck();
      else if (mv.captured) soundService.playCapture();
      else if (mv.flags.includes('k') || mv.flags.includes('q')) soundService.playCastle();
      else soundService.playMove();
      if (game.isGameOver()) { setResultOpen(true); soundService.playGameEnd(); }
      return true;
    } catch {
      return false;
    }
  };

  const handleUndo = () => {
    if (thinking || game.history().length === 0) return;
    game.undo();
    if (isBotMode && game.turn() !== playerColor && game.history().length > 0) game.undo();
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
    if (timeoutLoser) return timeoutLoser === 'w' ? 'black_win' : 'white_win';
    if (game.isCheckmate()) return game.turn() === 'w' ? 'black_win' : 'white_win';
    if (game.isDraw() || game.isStalemate() || game.isInsufficientMaterial() || game.isThreefoldRepetition()) return 'draw';
    return null;
  }, [resignedBy, timeoutLoser, fen, game]);

  const termReason = resignedBy
    ? 'resignation'
    : timeoutLoser
      ? 'timeout'
      : game.isCheckmate()
        ? 'checkmate'
        : game.isStalemate()
          ? 'stalemate'
          : game.isThreefoldRepetition()
            ? 'threefold_repetition'
            : game.isInsufficientMaterial()
              ? 'insufficient_material'
              : 'draw';

  const topIsWhite = flipped;
  const topIsBot = isBotMode && (topIsWhite ? playerColor !== 'w' : playerColor !== 'b');
  const bottomIsBot = isBotMode && !topIsBot;
  const myName = user?.profile.displayName ?? 'You';
  const botLabel = selectedBot ? `${selectedBot.kingName} (${selectedBot.targetElo})` : 'Bot';
  const whiteName = isBotMode ? (playerColor === 'w' ? myName : botLabel) : 'White';
  const blackName = isBotMode ? (playerColor === 'b' ? myName : botLabel) : 'Black';

  return (
    <div className="play-layout play-layout-wide">
      <div className="board-col">
        <div className="player-bar">
          <div className="player-meta">
            <PlayerAvatar displayName={topIsWhite ? whiteName : blackName} isAi={topIsBot} size={32} />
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
            <div className={`player-clock ${game.turn() === (topIsWhite ? 'w' : 'b') && !isGameOver ? 'active' : ''}`}>
              {fmtClock(topIsWhite ? whiteMs : blackMs)}
            </div>
          )}
        </div>

        <ChessBoard
          fen={fen}
          flipped={flipped}
          interactive={started && !isGameOver && (!isBotMode || (!thinking && game.turn() === playerColor))}
          lastMove={lastMove}
          interactionMode={gPrefs.interactionMode}
          autoQueen={gPrefs.autoQueen}
          animateMoves={gPrefs.animateMoves}
          onMove={handleMove}
        />

        <div className="player-bar">
          <div className="player-meta">
            <PlayerAvatar
              userId={!bottomIsBot ? user?.id : undefined}
              avatarVersion={!bottomIsBot ? (user?.profile.avatarVersion ?? 0) : undefined}
              displayName={topIsWhite ? blackName : whiteName}
              isAi={bottomIsBot}
              size={32}
              isMe={!bottomIsBot}
            />
            <div style={{ minWidth: 0 }}>
              <div className="player-name" style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
                {!bottomIsBot && user && <CountryFlag code={user.profile.countryCode} width={15} height={11} />}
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
            <div className={`player-clock ${game.turn() === (topIsWhite ? 'b' : 'w') && !isGameOver ? 'active' : ''}`}>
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
            <div>
              <label className="label">Opponent King</label>
              <select className="select" value={selectedBotId} onChange={(e) => setSelectedBotId(e.target.value)} disabled={started && !isGameOver && game.history().length > 0}>
                {bots.map((b) => (
                  <option key={b.id} value={b.id}>{b.kingName} ({b.targetElo} Elo) — {b.armyName}</option>
                ))}
              </select>
            </div>
            <div className="chip-row">
              {(['w', 'b'] as const).map((c) => (
                <button key={c} type="button" className={`chip ${playerColor === c ? 'active' : ''}`} onClick={() => setPlayerColor(c)}>
                  {c === 'w' ? 'Play White' : 'Play Black'}
                </button>
              ))}
            </div>
          </>
        )}

        <div>
          <label className="label">Time Control</label>
          <div className="chip-row">
            {TIME_OPTIONS.map((opt, idx) => (
              <button key={opt.label} type="button" className={`chip ${tcIdx === idx ? 'active' : ''}`} onClick={() => setTcIdx(idx)}>
                {opt.label}
              </button>
            ))}
          </div>
        </div>

        <button className="btn btn-primary btn-block" onClick={startFreshGame}>
          {started && !isGameOver && game.history().length > 0 ? 'Restart Game' : 'Start Game'}
        </button>

        <MoveList moves={moveItems} height={240} emptyText="Make a move on the board" />

        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: 6 }}>
          <button className="btn btn-sm" onClick={() => setFlipped((f) => !f)}><RotateCcw size={14} /> Flip</button>
          <button className="btn btn-sm" disabled={game.history().length === 0 || thinking} onClick={handleUndo}><Undo2 size={14} /> Undo</button>
          <button className="btn btn-sm btn-danger" disabled={!started || isGameOver} onClick={() => { setResignedBy(isBotMode ? playerColor : game.turn()); setResultOpen(true); soundService.playGameEnd(); }}>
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

      <PostGameResultModal
        open={resultOpen && outcome !== null}
        title={outcome === 'draw' ? 'Draw' : (isBotMode ? ((outcome === 'white_win' && playerColor === 'w') || (outcome === 'black_win' && playerColor === 'b') ? 'Victory!' : 'Defeat') : (outcome === 'white_win' ? 'White Wins!' : 'Black Wins!'))}
        outcomeKind={outcome === 'draw' ? 'draw' : (isBotMode ? ((outcome === 'white_win' && playerColor === 'w') || (outcome === 'black_win' && playerColor === 'b') ? 'victory' : 'defeat') : 'victory')}
        outcome={outcome}
        terminationReason={termReason}
        myColor={isBotMode ? (playerColor === 'w' ? 'white' : 'black') : 'white'}
        scoreLabel={outcome === 'draw' ? '½ – ½' : outcome === 'white_win' ? '1 – 0' : '0 – 1'}
        whiteName={whiteName}
        blackName={blackName}
        whiteRating={isBotMode && playerColor === 'b' ? `${selectedBot?.targetElo ?? 400}` : undefined}
        blackRating={isBotMode && playerColor === 'w' ? `${selectedBot?.targetElo ?? 400}` : undefined}
        whiteMeta={{
          displayName: whiteName,
          countryCode: playerColor === 'w' ? (user?.profile.countryCode ?? 'UN') : 'UN',
          isAi: isBotMode && playerColor === 'b',
          fixedRating: isBotMode && playerColor === 'b',
        }}
        blackMeta={{
          displayName: blackName,
          countryCode: playerColor === 'b' ? (user?.profile.countryCode ?? 'UN') : 'UN',
          isAi: isBotMode && playerColor === 'w',
          fixedRating: isBotMode && playerColor === 'w',
        }}
        ratingScopeLabel={isBotMode ? `Bot Practice · Fixed ${selectedBot?.targetElo ?? 400}` : 'Pass & Play (Local)'}
        moveCount={moveItems.length}
        pgn={game.pgn()}
        analysisHref="#/analysis"
        onClose={() => setResultOpen(false)}
        onNewGame={startFreshGame}
      />
    </div>
  );
};
