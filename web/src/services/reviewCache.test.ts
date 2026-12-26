import { describe, expect, it } from 'vitest';
import { Chess } from 'chess.js';
import { reconstructCachedReview } from './reviewSync';
describe('cached review reconstruction', () => {
  it('replays canonical game and uses compact best move keys', () => {
    const game = new Chess();
    const initialFen = game.fen();
    const first = game.move('e4').after;
    const second = game.move('e5').after;
    const result = reconstructCachedReview({initialFen, moves:[{uci:'e2e4'}, {uci:'e7e5'}]}, {positions:[
      {ply:2, playedUci:'e7e5', bestUci:'c7c5', bestSan:'c5', evalBeforeCp:20,evalAfterCp:25, classification:'inaccuracy'},
      {ply:1, playedUci:'e2e4', bestUci:'d2d4', bestSan:'d4',evalBeforeCp:20,evalAfterCp:35},
    ]});
    expect(result?.map(r => r.fenAfter)).toEqual([first, second]);
    expect(result?.[1].fenBefore).toBe(first);
    expect(result?.[1].bestMoveUci).toBe('c7c5');
  });
  it('preserves custom FEN fullmove/side and rejects incomplete caches', () => {
    const initialFen = '4k3/8/8/8/8/8/4P3/4K3 b - - 0 42';
    const match = {initialFen, moves:[{uci:'e8f7'}]};
    expect(reconstructCachedReview(match,{positions:[{ply:1, playedUci:'e8f7',evalBeforeCp:10,evalAfterCp:20}]})?.[0]).toMatchObject({side:'b',moveNumber:42,fenBefore:initialFen});
    expect(reconstructCachedReview(match,{positions:[]})).toBeNull();
  });
});
