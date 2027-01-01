import { describe, expect, it } from 'vitest';
import { Chess } from 'chess.js';
import { matchReviewOpenings, type ReviewOpeningGraph } from './openingGraph';
import { ascendraMoveAccuracy, ascendraAggregate } from './ascendraAccuracy';

describe('review opening graph', () => {
  it('matches individual position edges and does not mark an entire opening as book', () => {
    const game = new Chess();
    const first = game.fen(), a = game.move('e4'), b = game.move('c5'), c = game.move('Nf3');
    const key = (fen: string) => fen.split(' ').slice(0,4).join(' ');
    const graph: ReviewOpeningGraph = {
      [key(first)]: [null,null,['e2e4']],
      [key(a.after)]: [null,null,['c7c5']],
      [key(b.after)]: ['B20','Sicilian Defense',[]],
    };
    const result = matchReviewOpenings(graph,[first,a.after,b.after,c.after],[a.lan,b.lan,c.lan]);
    expect(result.book).toEqual([true,true,false]);
    expect(result.opening?.name).toBe('Sicilian Defense');
  });
  it('keeps engine-derived accuracy for a bad opening move', () => {
    const good=ascendraMoveAccuracy({best:{type:'cp',value:30},played:{type:'cp',value:30},depth:12});
    const bad=ascendraMoveAccuracy({best:{type:'cp',value:30},played:{type:'cp',value:-250},depth:12});
    expect(good).toBe(100); expect(bad).toBeLessThan(90);
    expect(ascendraAggregate([good,bad])).toBeLessThan(100);
  });
});
