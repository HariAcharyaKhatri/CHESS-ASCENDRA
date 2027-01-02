import { describe, expect, it, vi } from 'vitest';
import { Chess } from 'chess.js';
import { loadReviewOpeningGraph, matchReviewOpenings, type ReviewOpeningGraph } from './openingGraph';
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

describe('opening catalogue availability', () => {
  it('times out a stalled body and permits a later retry', async () => {
    vi.useFakeTimers();
    const fetchMock = vi.fn()
      .mockResolvedValueOnce({ ok: true, arrayBuffer: () => new Promise(() => {}) })
      .mockResolvedValueOnce({ ok: true, arrayBuffer: async () => new TextEncoder().encode('{}').buffer });
    vi.stubGlobal('fetch', fetchMock);
    try {
      const first = loadReviewOpeningGraph();
      expect(loadReviewOpeningGraph()).toBe(first);
      await vi.advanceTimersByTimeAsync(4000);
      expect(await first).toBeNull();
      expect(fetchMock).toHaveBeenCalledWith(expect.any(String), expect.objectContaining({ signal: expect.any(AbortSignal) }));
      expect(await loadReviewOpeningGraph()).toEqual({});
      expect(fetchMock).toHaveBeenCalledTimes(2);
    } finally {
      vi.unstubAllGlobals();
      vi.useRealTimers();
    }
  });
});
