import { Chess, type Color } from 'chess.js';

export type ClockSide = 'white' | 'black';
export type AiOutcome = 'white_win' | 'black_win' | 'draw';

export interface RunningClock {
  white: number;
  black: number;
  turn: ClockSide;
  startedAt: number;
}

/** Calculate elapsed time from a single anchor, not the number of timer callbacks. */
export function readClock(clock: RunningClock, now: number) {
  const elapsed = Math.max(0, now - clock.startedAt);
  return {
    white: Math.max(0, clock.white - (clock.turn === 'white' ? elapsed : 0)),
    black: Math.max(0, clock.black - (clock.turn === 'black' ? elapsed : 0)),
  };
}

/** Both values come from the server's clock, not the device wall clock. */
export function serverClockSnapshot(white:number, black:number, turn:ClockSide, serverTimestampMs:unknown, lastMoveAtMs:unknown) {
  const elapsed = typeof serverTimestampMs === 'number' && Number.isFinite(serverTimestampMs) &&
    typeof lastMoveAtMs === 'number' && Number.isFinite(lastMoveAtMs) ?
    Math.max(0, serverTimestampMs-lastMoveAtMs) : 0;
  return {white:Math.max(0,white-(turn==='white'?elapsed:0)),black:Math.max(0,black-(turn==='black'?elapsed:0))};
}

/** A legal move consumes elapsed time and earns increment, only if the player has not flagged. */
export function clockAfterMove(clock: RunningClock, now: number, incrementMs: number): RunningClock | null {
  const remaining = readClock(clock, now);
  if (remaining[clock.turn] <= 0) return null;
  remaining[clock.turn] += Math.max(0, incrementMs);
  return { ...remaining, turn: clock.turn === 'white' ? 'black' : 'white', startedAt: now };
}

/** Reconstruct history, not just FEN, so repetition and PGN remain valid. */
export function replayOnlineAiMoves(ucis: string[]): Chess {
  const game = new Chess();
  for (const uci of ucis) {
    game.move({ from: uci.slice(0, 2), to: uci.slice(2, 4), promotion: uci[4] || undefined });
  }
  return game;
}

export function boardTermination(game: Chess): { outcome: AiOutcome; reason: string } | null {
  if (game.isCheckmate()) return { outcome: game.turn() === 'w' ? 'black_win' : 'white_win', reason: 'checkmate' };
  if (game.isStalemate()) return { outcome: 'draw', reason: 'stalemate' };
  if (game.isInsufficientMaterial()) return { outcome: 'draw', reason: 'insufficient_material' };
  if (game.isThreefoldRepetition()) return { outcome: 'draw', reason: 'threefold_repetition' };
  if (game.isDrawByFiftyMoves()) return { outcome: 'draw', reason: 'fifty_move_rule' };
  return null;
}

export function canApplyAiReply(current: { sessionKey: string; uciMoves: string[]; outcome: AiOutcome | null } | null, sessionKey: string, expectedPly: number) {
  return current !== null && current.sessionKey === sessionKey && current.outcome === null && current.uciMoves.length === expectedPly;
}

// Keep this material heuristic aligned with backend/src/modules/chess/chessRules.ts.
function getPieceCounts(chess: Chess): Record<Color, { p: number; n: number; bLight: number; bDark: number; r: number; q: number }> {
  const counts: Record<Color, { p: number; n: number; bLight: number; bDark: number; r: number; q: number }> = {
    w: { p: 0, n: 0, bLight: 0, bDark: 0, r: 0, q: 0 },
    b: { p: 0, n: 0, bLight: 0, bDark: 0, r: 0, q: 0 },
  };
  const board = chess.board();
  for (let r = 0; r < 8; r++) {
    for (let f = 0; f < 8; f++) {
      const piece = board[r][f];
      if (!piece || piece.type === 'k') continue;
      if (piece.type === 'b') {
        const isDark = (r + f) % 2 === 1;
        if (isDark) counts[piece.color].bDark++;
        else counts[piece.color].bLight++;
      } else {
        counts[piece.color][piece.type]++;
      }
    }
  }
  return counts;
}

/**
 * Checks whether `winnerColor` has ANY legal mating sequence left (FIDE Art. 6.9)
 * for timeout adjudication.
 */
export function hasPossibleMatingSequence(chess: Chess, winnerColor: Color): boolean {
  const loserColor: Color = winnerColor === 'w' ? 'b' : 'w';
  const c = getPieceCounts(chess);
  const w = c[winnerColor];
  const l = c[loserColor];

  // Pawns, rooks, or queens can always construct a mate with sufficient legal play
  if (w.p > 0 || w.r > 0 || w.q > 0) return true;

  const wBishops = w.bLight + w.bDark;
  const wMinors = w.n + wBishops;
  const lMinors = l.n + l.bLight + l.bDark;
  const lHasBlockers = l.p > 0 || l.r > 0 || l.q > 0;

  // Bare king cannot mate
  if (wMinors === 0) return false;

  // Opposite-colored bishop pair or >= 2 knights/bishops (except only same-color bishops with no blockers)
  if (w.bLight > 0 && w.bDark > 0) return true;
  if (w.n >= 2) return true;
  if (w.n >= 1 && wBishops >= 1) return true;

  // Single minor piece: can mate only if loser has a blocker/non-same-color piece that can trap own king
  if (wMinors === 1) {
    if (lHasBlockers) return true;
    if (w.n === 1 && lMinors >= 1) return true; // K+N vs K+N or K+N vs K+B helpmate exists
    if (w.bLight === 1 && (l.n >= 1 || l.bDark >= 1)) return true;
    if (w.bDark === 1 && (l.n >= 1 || l.bLight >= 1)) return true;
    return false;
  }

  // Multiple same-color bishops only: requires opposite-color piece or knight/blocker from loser
  if (w.bLight > 0 && w.bDark === 0) {
    return lHasBlockers || l.n > 0 || l.bDark > 0;
  }
  if (w.bDark > 0 && w.bLight === 0) {
    return lHasBlockers || l.n > 0 || l.bLight > 0;
  }

  return false;
}

export function localTimeoutResult(game: Chess, flaggedColor: Color): { outcome: AiOutcome; reason: string } {
  const winnerColor = flaggedColor === 'w' ? 'b' : 'w';
  if (!hasPossibleMatingSequence(game, winnerColor)) return { outcome: 'draw', reason: 'timeout_insufficient_material' };
  return { outcome: winnerColor === 'w' ? 'white_win' : 'black_win', reason: 'timeout' };
}
