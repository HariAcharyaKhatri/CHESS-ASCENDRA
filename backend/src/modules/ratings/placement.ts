import { Chess } from 'chess.js';

export const PLACEMENT_RATINGS = {
  beginner: 400, novice: 800, intermediate: 1200, advanced: 1600, master: 2000,
} as const;
export type PlacementLevel = keyof typeof PLACEMENT_RATINGS;

// Original/classic mate-in-one exercises. The server checks the resulting
// position, not a client-provided score or rating.
export const PLACEMENT_PUZZLES = [
  '6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1',
  'r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4',
  '5k2/R7/5K2/8/8/8/8/8 w - - 0 1',
] as const;

export function isPlacementMate(fen: string, uci: string): boolean {
  if (!/^[a-h][1-8][a-h][1-8][qrbn]?$/.test(uci)) return false;
  try {
    const board = new Chess(fen);
    board.move({ from: uci.slice(0, 2), to: uci.slice(2, 4), promotion: uci[4] });
    return board.isCheckmate();
  } catch { return false; }
}

export function placementRating(level: PlacementLevel, answers: string[] = []): number | null {
  if (level !== 'advanced' && level !== 'master') return PLACEMENT_RATINGS[level];
  if (answers.length !== PLACEMENT_PUZZLES.length) return null;
  const correct = PLACEMENT_PUZZLES.filter((fen, i) => isPlacementMate(fen, answers[i])).length;
  return correct >= 2 ? PLACEMENT_RATINGS[level] : null;
}
