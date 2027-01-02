import { Chess } from 'chess.js';
import { describe, expect, it } from 'vitest';
import { selectBotMoveDetailed } from '../modules/chess/botEngine.js';
import { starterOpeningMove, useStarterOpening } from '../modules/chess/starterOpening.js';

describe('beginner opening protection', () => {
  it('uses legal opening moves for ten plies, then returns to normal strength', () => {
    const g = new Chess();
    for (let ply = 0; ply < 10; ply++) {
      const result = selectBotMoveDetailed(g.fen(), 400)!;
      expect(result.source).toBe('opening_book');
      g.move({ from: result.uci.slice(0,2), to: result.uci.slice(2,4), promotion: result.uci[4] });
    }
    expect(useStarterOpening(400, false, 10)).toBe(false);
    expect(useStarterOpening(1600, false, 0)).toBe(false);
    expect(useStarterOpening(2600, true, 0)).toBe(false);
  });
  it('handles off-book positions legally', () => {
    const g = new Chess(); g.move('a3'); g.move('h6');
    const u = starterOpeningMove(g.fen())!;
    expect(() => g.move({from:u.slice(0,2),to:u.slice(2,4),promotion:u[4]})).not.toThrow();
  });
});
