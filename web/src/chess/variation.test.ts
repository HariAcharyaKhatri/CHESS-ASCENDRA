import { describe, expect, it } from 'vitest';
import { Chess } from 'chess.js';
import { replayVariation } from './variation';
describe('engine variation replay', () => {
  it('returns legal SAN and exact FEN without mutating main game', () => {
    const game = new Chess();
    const start = game.fen();
    const p = replayVariation(start,['e2e4','e7e5','g1f3','g8f6','a1a8']);
    expect(p.map(m=>m.san)).toEqual(['e4','e5','Nf3','Nf6']);
    expect(p.map(m=>m.moveNumber)).toEqual([1,1,2,2]);
    expect(game.fen()).toBe(start);
    ['e4','e5','Nf3','Nf6'].forEach(m=>game.move(m));
    expect(p.at(-1)?.fen).toBe(game.fen());
  });
  it('handles underpromotion from a custom position',()=>{
    const p=replayVariation('4k3/P7/8/8/8/8/8/4K3 w - - 0 12',['a7a8n']);
    expect(p[0].san).toBe('a8=N');
    expect(p[0].moveNumber).toBe(12);
  });
});
