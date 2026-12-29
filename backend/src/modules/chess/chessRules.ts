import { Chess, Color, Move, PieceSymbol, Square } from 'chess.js';

export type MatchOutcome = 'white_win' | 'black_win' | 'draw' | 'aborted';

export interface ValidatedMoveResult {
  uci: string;
  san: string;
  fenAfter: string;
  pgn: string;
  ply: number;
  isCheck: boolean;
  isCheckmate: boolean;
  isStalemate: boolean;
  isThreefoldRepetition: boolean;
  isFivefoldRepetition: boolean;
  isFiftyMoveRule: boolean;
  isSeventyFiveMoveRule: boolean;
  isInsufficientMaterial: boolean;
  isGameOver: boolean;
  outcome: MatchOutcome | null;
  terminationReason: string | null;
}

export const STANDARD_START_FEN = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';

export function validateFenString(fen: string): { valid: boolean; normalized: string; error?: string } {
  try {
    const chess = new Chess(fen.trim());
    return { valid: true, normalized: chess.fen() };
  } catch (err) {
    return {
      valid: false,
      normalized: '',
      error: err instanceof Error ? err.message : 'Invalid FEN',
    };
  }
}

export function isStandardStartFen(fen: string): boolean {
  // Starting-position eligibility includes both move counters, unlike repetition keys.
  return fen.trim().split(/\s+/).join(' ') === STANDARD_START_FEN;
}

export function parseUci(uci: string): { from: Square; to: Square; promotion?: PieceSymbol } | null {
  const cleaned = uci.trim().toLowerCase();
  if (!/^[a-h][1-8][a-h][1-8][qrbn]?$/.test(cleaned)) {
    return null;
  }
  const from = cleaned.slice(0, 2) as Square;
  const to = cleaned.slice(2, 4) as Square;
  const promotion = cleaned.length === 5 ? (cleaned[4] as PieceSymbol) : undefined;
  return { from, to, promotion };
}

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

export function getHalfmoveClock(fen: string): number {
  const parts = fen.trim().split(/\s+/);
  return parts.length >= 5 ? Number.parseInt(parts[4], 10) || 0 : 0;
}

export function countPositionRepetitions(fenHistory: string[], currentFen: string): number {
  const normalize = (f: string) => f.split(/\s+/).slice(0, 4).join(' ');
  const target = normalize(currentFen);
  let count = 0;
  for (const f of fenHistory) {
    if (normalize(f) === target) count++;
  }
  return count;
}

export function validateAndApplyMove(
  currentFen: string,
  uci: string,
  previousFens: string[],
  existingPgn?: string,
): ValidatedMoveResult | null {
  const parsed = parseUci(uci);
  if (!parsed) return null;

  const chess = new Chess();
  if (existingPgn && existingPgn.trim().length > 0) {
    try {
      chess.loadPgn(existingPgn);
      if (chess.fen() !== currentFen) {
        chess.load(currentFen);
      }
    } catch {
      chess.load(currentFen);
    }
  } else {
    chess.load(currentFen);
  }

  let applied: Move | null = null;
  try {
    applied = chess.move({
      from: parsed.from,
      to: parsed.to,
      promotion: parsed.promotion,
    });
  } catch {
    return null;
  }
  if (!applied) return null;

  const fenAfter = chess.fen();
  const halfmove = getHalfmoveClock(fenAfter);
  const repetitions = countPositionRepetitions([...previousFens, fenAfter], fenAfter);
  const isCheckmate = chess.isCheckmate();
  const isStalemate = chess.isStalemate();
  const isFivefold = repetitions >= 5;
  const isThreefold = repetitions >= 3 || chess.isThreefoldRepetition();
  const isSeventyFiveMove = halfmove >= 150;
  const isFiftyMove = halfmove >= 100;
  const isInsufficient = chess.isInsufficientMaterial();

  let outcome: MatchOutcome | null = null;
  let terminationReason: string | null = null;

  if (isCheckmate) {
    outcome = applied.color === 'w' ? 'white_win' : 'black_win';
    terminationReason = 'checkmate';
  } else if (isStalemate) {
    outcome = 'draw';
    terminationReason = 'stalemate';
  } else if (isFivefold) {
    outcome = 'draw';
    terminationReason = 'fivefold_repetition';
  } else if (isSeventyFiveMove) {
    outcome = 'draw';
    terminationReason = 'seventy_five_move_rule';
  } else if (isInsufficient) {
    outcome = 'draw';
    terminationReason = 'insufficient_material';
  }

  return {
    uci: `${applied.from}${applied.to}${applied.promotion ?? ''}`,
    san: applied.san,
    fenAfter,
    pgn: chess.pgn(),
    ply: previousFens.length,
    isCheck: chess.isCheck(),
    isCheckmate,
    isStalemate,
    isThreefoldRepetition: isThreefold,
    isFivefoldRepetition: isFivefold,
    isFiftyMoveRule: isFiftyMove,
    isSeventyFiveMoveRule: isSeventyFiveMove,
    isInsufficientMaterial: isInsufficient,
    isGameOver: outcome !== null,
    outcome,
    terminationReason,
  };
}

export function adjudicateTimeout(fen: string, flaggedColor: Color): {
  outcome: MatchOutcome;
  terminationReason: string;
} {
  const chess = new Chess(fen);
  const winnerColor: Color = flaggedColor === 'w' ? 'b' : 'w';
  if (!hasPossibleMatingSequence(chess, winnerColor)) {
    return {
      outcome: 'draw',
      terminationReason: 'timeout_insufficient_material',
    };
  }
  return {
    outcome: winnerColor === 'w' ? 'white_win' : 'black_win',
    terminationReason: 'timeout',
  };
}

export function replayAndValidateMoves(
  initialFen: string,
  uciMoves: string[],
): {
  valid: boolean;
  finalFen: string;
  pgn: string;
  error?: string;
  isCheckmate: boolean;
  isStalemate: boolean;
  isInsufficientMaterial: boolean;
  isThreefoldRepetition: boolean;
  isFivefoldRepetition: boolean;
  isFiftyMoveRule: boolean;
  isSeventyFiveMoveRule: boolean;
} {
  const chess = new Chess();
  try {
    chess.load(initialFen);
  } catch {
    return {
      valid: false,
      finalFen: initialFen,
      pgn: '',
      error: 'Invalid initial FEN',
      isCheckmate: false,
      isStalemate: false,
      isInsufficientMaterial: false,
      isThreefoldRepetition: false,
      isFivefoldRepetition: false,
      isFiftyMoveRule: false,
      isSeventyFiveMoveRule: false,
    };
  }

  const fens = [chess.fen()];
  const repetitions = new Map<string, number>();
  for (let i = 0; i < uciMoves.length; i++) {
    const fen = chess.fen();
    const key = fen.split(/\s+/).slice(0, 4).join(' ');
    const count = (repetitions.get(key) ?? 0) + 1;
    repetitions.set(key, count);
    if (chess.isCheckmate() || chess.isStalemate() || chess.isInsufficientMaterial() ||
        count >= 5 || getHalfmoveClock(fen) >= 150) {
      return {valid: false, finalFen: fen, pgn: chess.pgn(),
        error: `Moves continue after terminal position at ply ${i + 1}`,
        isCheckmate: chess.isCheckmate(), isStalemate: chess.isStalemate(),
        isInsufficientMaterial: chess.isInsufficientMaterial(),
        isThreefoldRepetition: count >= 3, isFivefoldRepetition: count >= 5,
        isFiftyMoveRule: getHalfmoveClock(fen) >= 100,
        isSeventyFiveMoveRule: getHalfmoveClock(fen) >= 150};
    }
    const parsed = parseUci(uciMoves[i]);
    if (!parsed) {
      return {
        valid: false,
        finalFen: chess.fen(),
        pgn: chess.pgn(),
        error: `Invalid UCI format at ply ${i + 1}: ${uciMoves[i]}`,
        isCheckmate: false,
        isStalemate: false,
        isInsufficientMaterial: false,
        isThreefoldRepetition: false,
        isFivefoldRepetition: false,
        isFiftyMoveRule: false,
        isSeventyFiveMoveRule: false,
      };
    }
    try {
      const moved = chess.move(parsed);
      if (!moved) throw new Error('Illegal move');
      fens.push(chess.fen());
    } catch {
      return {
        valid: false,
        finalFen: chess.fen(),
        pgn: chess.pgn(),
        error: `Illegal move at ply ${i + 1}: ${uciMoves[i]}`,
        isCheckmate: false,
        isStalemate: false,
        isInsufficientMaterial: false,
        isThreefoldRepetition: false,
        isFivefoldRepetition: false,
        isFiftyMoveRule: false,
        isSeventyFiveMoveRule: false,
      };
    }
  }

  const finalFen = chess.fen();
  const reps = countPositionRepetitions(fens, finalFen);
  const halfmove = getHalfmoveClock(finalFen);

  return {
    valid: true,
    finalFen,
    pgn: chess.pgn(),
    isCheckmate: chess.isCheckmate(),
    isStalemate: chess.isStalemate(),
    isInsufficientMaterial: chess.isInsufficientMaterial(),
    isThreefoldRepetition: reps >= 3,
    isFivefoldRepetition: reps >= 5,
    isFiftyMoveRule: halfmove >= 100,
    isSeventyFiveMoveRule: halfmove >= 150,
  };
}
