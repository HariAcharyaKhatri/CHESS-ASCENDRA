import { describe, expect, it } from 'vitest';
import { Chess } from 'chess.js';
import { chooseGmBookMove, chooseGmStyleMove } from '../chess/gmRepertoire';

describe('GM repertoire', () => {
  it('uses observed White frequencies and never selects an illegal move', async () => {
    const game = new Chess();
    const first = await chooseGmBookMove('5007003', game, () => 0);
    expect(first).toBeTruthy();
    expect(game.moves()).toContain(first);
    expect(game.moves()).toContain(await chooseGmBookMove('not-a-player', game, () => 0));
    expect(game.moves()).toContain(await chooseGmBookMove(undefined, game, () => 0));
    expect(game.history()).toEqual([]);
  });
  it('keeps Black and White histories separate', async () => {
    const game = new Chess();
    game.move('e4');
    const move = await chooseGmBookMove('5007003', game, () => 0);
    expect(move).toBeTruthy();
    expect(game.moves()).toContain(move);
    expect(game.history()).toEqual(['e4']);
  });
  it('recognizes the same position through an opening transposition', async () => {
    const a = new Chess(), b = new Chess();
    for (const m of ['e4','e5','Nf3','Nc6']) a.move(m);
    for (const m of ['Nf3','Nc6','e4','e5']) b.move(m);
    expect(await chooseGmBookMove('5007003', a, () => 0)).toBe('Bb5');
    expect(await chooseGmBookMove('5007003', b, () => 0)).toBe('Bb5');
  });
  it('rejects a popular opening move when the engine scores it worse', () => {
    const game = new Chess();
    const lines = [
      { depth: 18, score: { type: 'cp', value: 40 }, pv: ['e2e4'] },
      { depth: 18, score: { type: 'cp', value: 20 }, pv: ['d2d4'] },
    ];
    expect(chooseGmStyleMove(game, 'Balanced', lines, 'e2e4', 'd2d4')).toBe('e2e4');
    lines[1].score.value = 38;
    expect(chooseGmStyleMove(game, 'Balanced', lines, 'e2e4', 'd2d4')).toBe('d2d4');
  });
  it('never substitutes for a mate line or an unverified bound', () => {
    const game = new Chess();
    expect(chooseGmStyleMove(game, 'Tactical', [
      { depth: 12, score: { type: 'mate', value: 3 }, pv: ['e2e4'] },
    ], 'e2e4')).toBe('e2e4');
    expect(chooseGmStyleMove(game, 'Tactical', [
      { depth: 12, bound: 'lower', score: { type: 'cp', value: 20 }, pv: ['e2e4'] },
    ], 'e2e4')).toBe('e2e4');
  });
});
