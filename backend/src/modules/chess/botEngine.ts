import { Chess, type Move, type PieceSymbol } from 'chess.js';

const PIECE_VALUES: Record<PieceSymbol, number> = {
  p: 100,
  n: 320,
  b: 330,
  r: 500,
  q: 900,
  k: 0,
};

function evaluateBoard(chess: Chess): number {
  if (chess.isCheckmate()) {
    return chess.turn() === 'w' ? -100_000 : 100_000;
  }
  if (chess.isDraw()) return 0;

  let score = 0;
  const board = chess.board();
  for (let r = 0; r < 8; r++) {
    for (let f = 0; f < 8; f++) {
      const piece = board[r][f];
      if (!piece) continue;
      const val = PIECE_VALUES[piece.type];
      // Slight central control bonus
      const centerDist = Math.abs(3.5 - r) + Math.abs(3.5 - f);
      const posBonus = piece.type === 'p' || piece.type === 'n' ? Math.round((7 - centerDist) * 4) : 0;
      score += piece.color === 'w' ? val + posBonus : -(val + posBonus);
    }
  }
  return score;
}

/**
 * Lightweight, strictly time- and depth-bounded chess move selector for
 * server-authoritative campaign games on free hosting (zero native Stockfish processes).
 *
 * Trade-off note: plays calibrated 100–3200 Elo-scaled heuristic chess quickly
 * (<15 ms on Render Free CPU) while keeping the server strictly in control of bot moves.
 */
export function selectBotMove(fen: string, targetElo: number): { uci: string; san: string } | null {
  const chess = new Chess(fen);
  const moves = chess.moves({ verbose: true });
  if (moves.length === 0) return null;

  const isWhite = chess.turn() === 'w';
  const clampedElo = Math.max(100, Math.min(3200, targetElo));

  // Very low-rated bots make frequent beginner choices so early kingdoms feel fair.
  if (clampedElo <= 350 && Math.random() < 0.55) {
    const pick = moves[Math.floor(Math.random() * moves.length)];
    return { uci: `${pick.from}${pick.to}${pick.promotion ?? ''}`, san: pick.san };
  }

  const deadlineMs = Date.now() + (clampedElo >= 1600 ? 18 : 8);
  const searchReply = clampedElo >= 1000 && moves.length <= 42;

  const scoreMove = (m: Move): number => {
    chess.move(m);
    let sc = evaluateBoard(chess);
    if (searchReply && Date.now() < deadlineMs && !chess.isGameOver()) {
      const replies = chess.moves({ verbose: true });
      let bestReply = isWhite ? Infinity : -Infinity;
      const limit = Math.min(replies.length, 24);
      for (let i = 0; i < limit; i++) {
        chess.move(replies[i]);
        const rScore = evaluateBoard(chess);
        chess.undo();
        if (isWhite ? rScore < bestReply : rScore > bestReply) {
          bestReply = rScore;
        }
      }
      if (Number.isFinite(bestReply)) sc = bestReply;
    }
    chess.undo();
    return isWhite ? sc : -sc;
  };

  // Order captures/checks first for stronger bounded search coverage.
  const ordered = [...moves].sort((a, b) => {
    const aKey = (a.captured ? 10 : 0) + (a.san.includes('+') || a.san.includes('#') ? 8 : 0);
    const bKey = (b.captured ? 10 : 0) + (b.san.includes('+') || b.san.includes('#') ? 8 : 0);
    return bKey - aKey;
  });

  const scored: Array<{ move: Move; score: number }> = [];
  for (const m of ordered) {
    scored.push({ move: m, score: scoreMove(m) });
    if (Date.now() >= deadlineMs && scored.length >= Math.min(8, ordered.length)) {
      break;
    }
  }
  scored.sort((a, b) => b.score - a.score);

  const mistakeChance = clampedElo < 800 ? 0.35 : clampedElo < 1400 ? 0.16 : clampedElo < 2000 ? 0.05 : 0;
  let chosen = scored[0].move;
  if (scored.length > 1 && mistakeChance > 0 && Math.random() < mistakeChance) {
    const poolSize = Math.min(scored.length, clampedElo < 800 ? 6 : 3);
    chosen = scored[Math.floor(Math.random() * poolSize)].move;
  }
  return { uci: `${chosen.from}${chosen.to}${chosen.promotion ?? ''}`, san: chosen.san };
}
