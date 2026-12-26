import { Chess } from 'chess.js';

export interface VariationPly { san: string; uci: string; fen: string; moveNumber: number; side: 'w' | 'b' }
export function replayVariation(initialFen: string, uciMoves: string[]): VariationPly[] {
  const game = new Chess(initialFen);
  const out: VariationPly[] = [];
  for (const uci of uciMoves) {
    try {
      const moveNumber = Number(game.fen().split(' ')[5]);
      const move = game.move({from: uci.slice(0,2), to: uci.slice(2,4), promotion: uci[4] || undefined});
      out.push({san: move.san, uci, fen: game.fen(), moveNumber, side: move.color});
    } catch { break; } // Never display a fabricated continuation.
  }
  return out;
}
