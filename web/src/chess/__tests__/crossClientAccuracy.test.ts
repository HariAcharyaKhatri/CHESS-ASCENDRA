import { describe, it, expect } from 'vitest';
import { calculateMoveAccuracy, calculateAggregateMetrics, scoreToCentipawns, getPlayerWinProbability, calculateCentipawnLoss, computeSingleMoveAccuracy } from '../accuracyCore.mjs';

// Identical numeric fixture to the Dart standard-accuracy tests. This measures
// formula parity, not agreement between different engines or Chess.com CAPS2.
describe('Ascendra standard accuracy cross-client contract', () => {
  it('uses the same move curve and arithmetic aggregate', () => {
    const rows: [number, number, number][] = [[50,49.5,10],[70,55,100],[15,5,150],[97,96.5,100],[92,92,0]];
    const accuracies = rows.map(([before, after, cpl]) => calculateMoveAccuracy(before, after, cpl));
    expect(accuracies).toEqual([100,51.8,50.9,100,100]);
    expect(calculateAggregateMetrics(accuracies, rows.map(row => row[2])).accuracy).toBe(80.5);
    expect(calculateAggregateMetrics([], []).accuracy).toBeNull();
  });
  it('matches side-aware Dart before/after score fixture', () => {
    const cases = [
      { before: {type:'cp' as const,value:120}, after:{type:'cp' as const,value:-35}, turn:'w' as const, expected:54.1 },
      { before: {type:'cp' as const,value:-250}, after:{type:'cp' as const,value:30}, turn:'b' as const, expected:33.6 },
      { before: {type:'mate' as const,value:-3}, after:{type:'cp' as const,value:-400}, turn:'b' as const, expected:43.8 },
      { before: {type:'cp' as const,value:600}, after:{type:'cp' as const,value:40}, turn:'w' as const, isBest:true, expected:100 },
    ];
    for (const {before,after,turn,isBest,expected} of cases) expect(computeSingleMoveAccuracy('standard', {
      winProbBefore:getPlayerWinProbability(before,turn), winProbAfter:getPlayerWinProbability(after,turn),
      centipawnLoss:calculateCentipawnLoss(before,after,turn), evalBefore:before, evalAfter:after, turn, isBest,
    })).toBe(expected);
  });
  it('normalizes high CP and signed mate values consistently', () => {
    expect(scoreToCentipawns({type:'cp',value:-4000})).toBe(-2000);
    expect(scoreToCentipawns({type:'cp',value:4000})).toBe(2000);
    expect(scoreToCentipawns({type:'mate',value:3})).toBe(2350);
    expect(scoreToCentipawns({type:'mate',value:-3})).toBe(-2350);
  });
});
