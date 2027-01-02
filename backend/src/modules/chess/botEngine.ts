import { starterOpeningMove, useStarterOpening } from './starterOpening.js';
import { Chess, type Move, type PieceSymbol } from 'chess.js';

export interface BotMoveOptions {
  /** Override max search time in ms (strictly clamped for free-hosting safety). */
  maxTimeMs?: number;
  /** Override max visited search nodes. */
  maxNodes?: number;
  /** Override max depth (1..4). */
  maxDepth?: number;
  /** Deterministic seed helper for tests/benchmarks (0..1); omits randomness when omitted only if elo >= 2000. */
  disableRandomness?: boolean;
}

export interface BotMoveTelemetry {
  uci: string;
  san: string;
  depth: number;
  nodes: number;
  elapsedMs: number;
  source: 'opening_book' | 'search' | 'fallback';
  scoreCp: number;
  ttEntries: number;
}

const MAX_TT_ENTRIES = 16_384;
const INF = 1_000_000;
const MATE_SCORE = 100_000;

const PIECE_VALUES: Record<PieceSymbol, number> = {
  p: 100,
  n: 320,
  b: 330,
  r: 500,
  q: 900,
  k: 0,
};

// Classic compact piece-square tables from White's perspective (rank 8 -> rank 1).
const PST_PAWN = [
  0, 0, 0, 0, 0, 0, 0, 0,
  50, 50, 50, 50, 50, 50, 50, 50,
  10, 10, 20, 30, 30, 20, 10, 10,
  5, 5, 10, 25, 25, 10, 5, 5,
  0, 0, 0, 20, 20, 0, 0, 0,
  5, -5, -10, 0, 0, -10, -5, 5,
  5, 10, 10, -20, -20, 10, 10, 5,
  0, 0, 0, 0, 0, 0, 0, 0,
];
const PST_KNIGHT = [
  -50, -40, -30, -30, -30, -30, -40, -50,
  -40, -20, 0, 0, 0, 0, -20, -40,
  -30, 0, 10, 15, 15, 10, 0, -30,
  -30, 5, 15, 20, 20, 15, 5, -30,
  -30, 0, 15, 20, 20, 15, 0, -30,
  -30, 5, 10, 15, 15, 10, 5, -30,
  -40, -20, 0, 5, 5, 0, -20, -40,
  -50, -40, -30, -30, -30, -30, -40, -50,
];
const PST_BISHOP = [
  -20, -10, -10, -10, -10, -10, -10, -20,
  -10, 0, 0, 0, 0, 0, 0, -10,
  -10, 0, 5, 10, 10, 5, 0, -10,
  -10, 5, 5, 10, 10, 5, 5, -10,
  -10, 0, 10, 10, 10, 10, 0, -10,
  -10, 10, 10, 10, 10, 10, 10, -10,
  -10, 5, 0, 0, 0, 0, 5, -10,
  -20, -10, -10, -10, -10, -10, -10, -20,
];
const PST_ROOK = [
  0, 0, 0, 0, 0, 0, 0, 0,
  5, 10, 10, 10, 10, 10, 10, 5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  -5, 0, 0, 0, 0, 0, 0, -5,
  0, 0, 0, 5, 5, 0, 0, 0,
];
const PST_QUEEN = [
  -20, -10, -10, -5, -5, -10, -10, -20,
  -10, 0, 0, 0, 0, 0, 0, -10,
  -10, 0, 5, 5, 5, 5, 0, -10,
  -5, 0, 5, 5, 5, 5, 0, -5,
  0, 0, 5, 5, 5, 5, 0, -5,
  -10, 5, 5, 5, 5, 5, 0, -10,
  -10, 0, 5, 0, 0, 0, 0, -10,
  -20, -10, -10, -5, -5, -10, -10, -20,
];
const PST_KING_MID = [
  -30, -40, -40, -50, -50, -40, -40, -30,
  -30, -40, -40, -50, -50, -40, -40, -30,
  -30, -40, -40, -50, -50, -40, -40, -30,
  -30, -40, -40, -50, -50, -40, -40, -30,
  -20, -30, -30, -40, -40, -30, -30, -20,
  -10, -20, -20, -20, -20, -20, -20, -10,
  20, 20, 0, 0, 0, 0, 20, 20,
  20, 30, 10, 0, 0, 10, 30, 20,
];
const PST_KING_END = [
  -50, -40, -30, -20, -20, -30, -40, -50,
  -30, -20, -10, 0, 0, -10, -20, -30,
  -30, -10, 20, 30, 30, 20, -10, -30,
  -30, -10, 30, 40, 40, 30, -10, -30,
  -30, -10, 30, 40, 40, 30, -10, -30,
  -30, -10, 20, 30, 30, 20, -10, -30,
  -30, -30, 0, 0, 0, 0, -30, -30,
  -50, -30, -30, -30, -30, -30, -30, -50,
];

// Compact curated opening book keyed by normalized FEN (board turn castling ep).
// Provides varied classical openings for bots >= 700 Elo without extra RAM.
const OPENING_BOOK: Record<string, string[]> = {
  'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq -': ['e2e4', 'd2d4', 'c2c4', 'g1f3'],
  'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq -': ['e7e5', 'c7c5', 'e7e6', 'c7c6'],
  'rnbqkbnr/pppppppp/8/8/3P4/8/PPP1PPPP/RNBQKBNR b KQkq -': ['d7d5', 'g8f6', 'e7e6'],
  'rnbqkbnr/pppppppp/8/8/2P5/8/PP1PPPPP/RNBQKBNR b KQkq -': ['e7e5', 'c7c5', 'g8f6'],
  'rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b KQkq -': ['d7d5', 'g8f6', 'c7c5'],
  'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq -': ['g1f3', 'f1c4', 'b1c3'],
  'rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq -': ['b8c6', 'g8f6'],
  'r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq -': ['f1b5', 'f1c4', 'd2d4'],
  'r1bqkbnr/pppp1ppp/2n5/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R b KQkq -': ['f8c5', 'g8f6'],
  'r1bqkbnr/pppp1ppp/2n5/1B2p3/4P3/5N2/PPPP1PPP/RNBQK2R b KQkq -': ['a7a6', 'g8f6'],
  'rnbqkbnr/pp1ppppp/8/2p5/4P3/8/PPPP1PPP/RNBQKBNR w KQkq -': ['g1f3', 'b1c3', 'c2c3'],
  'rnbqkbnr/pp1ppppp/8/2p5/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq -': ['d7d6', 'b8c6', 'e7e6'],
  'rnbqkbnr/ppp1pppp/8/3p4/3P4/8/PPP1PPPP/RNBQKBNR w KQkq -': ['c2c4', 'g1f3', 'c1f4'],
  'rnbqkbnr/ppp1pppp/8/3p4/2PP4/8/PP2PPPP/RNBQKBNR b KQkq -': ['e7e6', 'c7c6', 'd5c4'],
  'rnbqkb1r/pppppppp/5n2/8/3P4/8/PPP1PPPP/RNBQKBNR w KQkq -': ['c2c4', 'g1f3', 'c1f4'],
  'rnbqkb1r/pppppppp/5n2/8/2PP4/8/PP2PPPP/RNBQKBNR b KQkq -': ['e7e6', 'g7g6'],
  'rnbqkbnr/pppp1ppp/4p3/8/4P3/8/PPPP1PPP/RNBQKBNR w KQkq -': ['d2d4', 'g1f3'],
  'rnbqkbnr/pp1ppppp/2p5/8/4P3/8/PPPP1PPP/RNBQKBNR w KQkq -': ['d2d4', 'g1f3'],
};

interface TTEntry {
  depth: number;
  score: number;
  flag: 'exact' | 'lower' | 'upper';
  bestUci?: string;
}

interface SearchContext {
  chess: Chess;
  nodes: number;
  maxNodes: number;
  deadlineMs: number;
  aborted: boolean;
  tt: Map<string, TTEntry>;
  qDepthLimit: number;
}

function posKey(fen: string): string {
  const parts = fen.split(' ');
  return `${parts[0]} ${parts[1]} ${parts[2]} ${parts[3]}`;
}

function getTierConfig(targetElo: number): {
  maxDepth: number;
  qDepthLimit: number;
  maxNodes: number;
  maxTimeMs: number;
  mistakeChance: number;
  poolSize: number;
  useBook: boolean;
  beginnerRandomChance: number;
} {
  const elo = Math.max(100, Math.min(3200, targetElo));
  if (elo <= 350) {
    return {
      maxDepth: 1,
      qDepthLimit: 0,
      maxNodes: 2_500,
      maxTimeMs: 25,
      mistakeChance: 0.45,
      poolSize: 8,
      useBook: false,
      beginnerRandomChance: 0.5,
    };
  }
  if (elo <= 900) {
    return {
      maxDepth: elo >= 700 ? 2 : 1,
      qDepthLimit: 0,
      maxNodes: 6_000,
      maxTimeMs: 45,
      mistakeChance: 0.28,
      poolSize: 5,
      useBook: elo >= 700,
      beginnerRandomChance: 0.12,
    };
  }
  if (elo <= 1500) {
    return {
      maxDepth: 2,
      qDepthLimit: 1,
      maxNodes: 15_000,
      maxTimeMs: 80,
      mistakeChance: 0.14,
      poolSize: 3,
      useBook: true,
      beginnerRandomChance: 0,
    };
  }
  if (elo <= 2300) {
    return {
      maxDepth: 3,
      qDepthLimit: 2,
      maxNodes: 35_000,
      maxTimeMs: 160,
      mistakeChance: elo < 2000 ? 0.05 : 0,
      poolSize: 2,
      useBook: true,
      beginnerRandomChance: 0,
    };
  }
  return {
    maxDepth: 4,
    qDepthLimit: 2,
    maxNodes: 65_000,
    maxTimeMs: 280,
    mistakeChance: 0,
    poolSize: 1,
    useBook: true,
    beginnerRandomChance: 0,
  };
}

function evaluateSideToMove(chess: Chess): number {
  const board = chess.board();
  let whiteMat = 0;
  let blackMat = 0;
  let whiteScore = 0;
  let blackScore = 0;
  let whiteBishops = 0;
  let blackBishops = 0;

  for (let r = 0; r < 8; r++) {
    for (let f = 0; f < 8; f++) {
      const piece = board[r][f];
      if (!piece) continue;
      const isWhite = piece.color === 'w';
      const idx = isWhite ? r * 8 + f : (7 - r) * 8 + f;
      const val = PIECE_VALUES[piece.type];
      let pst = 0;
      switch (piece.type) {
        case 'p': pst = PST_PAWN[idx]; break;
        case 'n': pst = PST_KNIGHT[idx]; break;
        case 'b':
          pst = PST_BISHOP[idx];
          if (isWhite) whiteBishops++;
          else blackBishops++;
          break;
        case 'r': pst = PST_ROOK[idx]; break;
        case 'q': pst = PST_QUEEN[idx]; break;
        case 'k': pst = 0; break;
      }
      if (isWhite) {
        whiteMat += piece.type === 'p' ? 0 : val;
        whiteScore += val + pst;
      } else {
        blackMat += piece.type === 'p' ? 0 : val;
        blackScore += val + pst;
      }
    }
  }

  const isEndgame = whiteMat + blackMat <= 2600;
  // Add King PST separately now that we know endgame phase.
  for (let r = 0; r < 8; r++) {
    for (let f = 0; f < 8; f++) {
      const piece = board[r][f];
      if (!piece || piece.type !== 'k') continue;
      const isWhite = piece.color === 'w';
      const idx = isWhite ? r * 8 + f : (7 - r) * 8 + f;
      const bonus = isEndgame ? PST_KING_END[idx] : PST_KING_MID[idx];
      if (isWhite) whiteScore += bonus;
      else blackScore += bonus;
    }
  }

  if (whiteBishops >= 2) whiteScore += 30;
  if (blackBishops >= 2) blackScore += 30;

  const whiteEval = whiteScore - blackScore;
  return chess.turn() === 'w' ? whiteEval : -whiteEval;
}

function movePriority(m: Move, ttBestUci?: string): number {
  const uci = `${m.from}${m.to}${m.promotion ?? ''}`;
  if (ttBestUci && uci === ttBestUci) return 100_000;
  let score = 0;
  if (m.captured) {
    score += 10_000 + PIECE_VALUES[m.captured] * 10 - PIECE_VALUES[m.piece];
  }
  if (m.promotion) {
    score += 8_000 + PIECE_VALUES[m.promotion];
  }
  if (m.san.includes('#')) score += 50_000;
  else if (m.san.includes('+')) score += 500;
  if (m.san === 'O-O' || m.san === 'O-O-O') score += 300;
  return score;
}

function checkBudget(ctx: SearchContext): boolean {
  ctx.nodes += 1;
  if (ctx.nodes >= ctx.maxNodes || (ctx.nodes & 15) === 0 && Date.now() >= ctx.deadlineMs) {
    ctx.aborted = true;
    return true;
  }
  return ctx.aborted;
}

function quiescence(ctx: SearchContext, alpha: number, beta: number, qDepth: number): number {
  if (checkBudget(ctx)) return 0;

  const standPat = evaluateSideToMove(ctx.chess);
  if (qDepth <= 0) return standPat;
  if (standPat >= beta) return beta;
  if (standPat > alpha) alpha = standPat;

  const captures = ctx.chess
    .moves({ verbose: true })
    .filter((m) => m.captured !== undefined || m.promotion !== undefined);
  captures.sort((a, b) => movePriority(b) - movePriority(a));

  for (const m of captures) {
    ctx.chess.move(m);
    const score = -quiescence(ctx, -beta, -alpha, qDepth - 1);
    ctx.chess.undo();
    if (ctx.aborted) return 0;
    if (score >= beta) return beta;
    if (score > alpha) alpha = score;
  }
  return alpha;
}

function negamax(
  ctx: SearchContext,
  depth: number,
  alpha: number,
  beta: number,
  ply: number,
): number {
  if (checkBudget(ctx)) return 0;

  if (ctx.chess.isCheckmate()) return -MATE_SCORE + ply;
  if (ctx.chess.isDraw()) return 0;
  if (depth <= 0) {
    return ctx.qDepthLimit > 0
      ? quiescence(ctx, alpha, beta, ctx.qDepthLimit)
      : evaluateSideToMove(ctx.chess);
  }

  const key = posKey(ctx.chess.fen());
  const ttHit = ctx.tt.get(key);
  if (ttHit && ttHit.depth >= depth) {
    if (ttHit.flag === 'exact') return ttHit.score;
    if (ttHit.flag === 'lower' && ttHit.score >= beta) return ttHit.score;
    if (ttHit.flag === 'upper' && ttHit.score <= alpha) return ttHit.score;
  }

  const moves = ctx.chess.moves({ verbose: true });
  if (moves.length === 0) return 0;
  moves.sort((a, b) => movePriority(b, ttHit?.bestUci) - movePriority(a, ttHit?.bestUci));

  const origAlpha = alpha;
  let bestScore = -INF;
  let bestUci: string | undefined;

  for (const m of moves) {
    ctx.chess.move(m);
    const score = -negamax(ctx, depth - 1, -beta, -alpha, ply + 1);
    ctx.chess.undo();
    if (ctx.aborted) return 0;
    if (score > bestScore) {
      bestScore = score;
      bestUci = `${m.from}${m.to}${m.promotion ?? ''}`;
    }
    if (score > alpha) alpha = score;
    if (alpha >= beta) break;
  }

  // Strictly bounded TT cache: evict oldest insertion when full so memory stays capped.
  if (ctx.tt.size >= MAX_TT_ENTRIES && !ctx.tt.has(key)) {
    const oldest = ctx.tt.keys().next().value;
    if (oldest !== undefined) ctx.tt.delete(oldest);
  }
  ctx.tt.set(key, {
    depth,
    score: bestScore,
    flag: bestScore <= origAlpha ? 'upper' : bestScore >= beta ? 'lower' : 'exact',
    bestUci,
  });
  return bestScore;
}

/**
 * Bounded classical alpha-beta + quiescence + compact opening book chess engine
 * designed for worker-isolated server-authoritative campaign play on free hosting.
 *
 * NOTE: This is NOT Stockfish NNUE. Configured campaign Elo values (100–3200) represent
 * calibrated progression tiers, NOT FIDE/CCRL-measured playing strength.
 */
export function selectBotMoveDetailed(
  fen: string,
  targetElo: number,
  options: BotMoveOptions = {},
): BotMoveTelemetry | null {
  const started = Date.now();
  const chess = new Chess(fen);
  const moves = chess.moves({ verbose: true });
  if (moves.length === 0) return null;

  // Protect the first five full moves from deliberate beginner mistakes.
  // Beyond this boundary the normal rating-specific policy resumes unchanged.
  const ply = Math.max(0, (Number(fen.split(' ')[5]) - 1) * 2 + (chess.turn() === 'b' ? 1 : 0));
  if (useStarterOpening(targetElo, false, ply)) {
    const chosen = starterOpeningMove(chess.fen(), String(targetElo));
    const move = moves.find(m => m.from + m.to + (m.promotion ?? '') === chosen);
    if (move) return { uci: chosen!, san: move.san, depth: 0, nodes: 1,
      elapsedMs: Date.now() - started, source: 'opening_book', scoreCp: 0, ttEntries: 0 };
  }

  const tier = getTierConfig(targetElo);
  const maxDepth = Math.max(1, Math.min(4, options.maxDepth ?? tier.maxDepth));
  const maxTimeMs = Math.max(10, Math.min(500, options.maxTimeMs ?? tier.maxTimeMs));
  const maxNodes = Math.max(500, Math.min(120_000, options.maxNodes ?? tier.maxNodes));

  // Very low-rated bots make frequent organic beginner choices.
  if (!options.disableRandomness && tier.beginnerRandomChance > 0 && Math.random() < tier.beginnerRandomChance) {
    const pick = moves[Math.floor(Math.random() * moves.length)];
    return {
      uci: `${pick.from}${pick.to}${pick.promotion ?? ''}`,
      san: pick.san,
      depth: 0,
      nodes: 1,
      elapsedMs: Date.now() - started,
      source: 'fallback',
      scoreCp: 0,
      ttEntries: 0,
    };
  }

  // Opening book lookup (bounded, zero allocations).
  if (tier.useBook) {
    const bookLine = OPENING_BOOK[posKey(chess.fen())];
    if (bookLine && bookLine.length > 0) {
      const legalUcis = new Set(moves.map((m) => `${m.from}${m.to}${m.promotion ?? ''}`));
      const validBook = bookLine.filter((u) => legalUcis.has(u));
      if (validBook.length > 0) {
        const chosenUci = options.disableRandomness
          ? validBook[0]
          : validBook[Math.floor(Math.random() * validBook.length)];
        const mv = moves.find((m) => `${m.from}${m.to}${m.promotion ?? ''}` === chosenUci)!;
        return {
          uci: chosenUci,
          san: mv.san,
          depth: 0,
          nodes: 1,
          elapsedMs: Date.now() - started,
          source: 'opening_book',
          scoreCp: 0,
          ttEntries: 0,
        };
      }
    }
  }

  const ctx: SearchContext = {
    chess,
    nodes: 0,
    maxNodes,
    deadlineMs: started + maxTimeMs,
    aborted: false,
    tt: new Map<string, TTEntry>(),
    qDepthLimit: tier.qDepthLimit,
  };

  let completedDepth = 0;
  let rootResults: Array<{ move: Move; score: number }> = [];
  let prevBestUci: string | undefined;

  for (let depth = 1; depth <= maxDepth; depth++) {
    const ordered = [...moves].sort(
      (a, b) => movePriority(b, prevBestUci) - movePriority(a, prevBestUci),
    );
    const iterResults: Array<{ move: Move; score: number }> = [];
    for (const m of ordered) {
      chess.move(m);
      const score = -negamax(ctx, depth - 1, -INF, INF, 1);
      chess.undo();
      if (ctx.aborted) break;
      iterResults.push({ move: m, score });
      // Instant stop on forced mate in 1!
      if (score >= MATE_SCORE - 2) break;
    }
    if (ctx.aborted) {
      if (completedDepth === 0 && iterResults.length > 0) {
        iterResults.sort((a, b) => b.score - a.score);
        rootResults = iterResults;
        completedDepth = depth;
      }
      break;
    }
    iterResults.sort((a, b) => b.score - a.score);
    rootResults = iterResults;
    completedDepth = depth;
    prevBestUci = `${iterResults[0].move.from}${iterResults[0].move.to}${iterResults[0].move.promotion ?? ''}`;
    if (iterResults[0].score >= MATE_SCORE - 2 || Date.now() >= ctx.deadlineMs) break;
  }

  if (rootResults.length === 0) {
    const pick = moves[0];
    return {
      uci: `${pick.from}${pick.to}${pick.promotion ?? ''}`,
      san: pick.san,
      depth: 0,
      nodes: ctx.nodes,
      elapsedMs: Date.now() - started,
      source: 'fallback',
      scoreCp: 0,
      ttEntries: ctx.tt.size,
    };
  }

  let chosen = rootResults[0];
  if (
    !options.disableRandomness &&
    rootResults.length > 1 &&
    tier.mistakeChance > 0 &&
    chosen.score < MATE_SCORE - 10 &&
    Math.random() < tier.mistakeChance
  ) {
    const pool = Math.min(rootResults.length, tier.poolSize);
    chosen = rootResults[Math.floor(Math.random() * pool)];
  }

  return {
    uci: `${chosen.move.from}${chosen.move.to}${chosen.move.promotion ?? ''}`,
    san: chosen.move.san,
    depth: completedDepth,
    nodes: ctx.nodes,
    elapsedMs: Date.now() - started,
    source: 'search',
    scoreCp: chosen.score,
    ttEntries: ctx.tt.size,
  };
}

/** Backwards-compatible convenience wrapper returning `{ uci, san } | null`. */
export function selectBotMove(fen: string, targetElo: number, options?: BotMoveOptions): { uci: string; san: string } | null {
  const res = selectBotMoveDetailed(fen, targetElo, options);
  return res ? { uci: res.uci, san: res.san } : null;
}

/** Evaluates a position strictly from White's perspective in centipawns (bounded!). */
export function evaluateWhiteCp(fen: string, maxTimeMs = 100): number {
  const chess = new Chess(fen);
  if (chess.isCheckmate()) return chess.turn() === 'w' ? -MATE_SCORE : MATE_SCORE;
  if (chess.isDraw()) return 0;
  const ctx: SearchContext = {
    chess,
    nodes: 0,
    maxNodes: 16_000,
    deadlineMs: Date.now() + Math.max(15, Math.min(250, maxTimeMs)),
    aborted: false,
    tt: new Map<string, TTEntry>(),
    qDepthLimit: 1,
  };
  const s = negamax(ctx, 2, -INF, INF, 0);
  const sideEval = ctx.aborted ? evaluateSideToMove(chess) : s;
  return chess.turn() === 'w' ? sideEval : -sideEval;
}
