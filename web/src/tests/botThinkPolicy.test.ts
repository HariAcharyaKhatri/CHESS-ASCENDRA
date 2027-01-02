import { describe, expect, it } from 'vitest';
import { offlineBotThinkPlan, canPonderGm } from '../chess/botThinkPolicy';
describe('offline bot clock and strength bands', () => {
  const plan = (rating: number, initialSeconds: number, remainingMs?: number, grandmaster = false) =>
    offlineBotThinkPlan({ rating, initialSeconds, incrementSeconds: 0, remainingMs, grandmaster, roll: .5 });
  it('only ponders long offline GM games with adequate clock time', () => {
    const input = { grandmaster: true, initialSeconds: 900, incrementSeconds: 0, remainingMs: 20000 };
    expect(canPonderGm(input)).toBe(true);
    expect(canPonderGm({ ...input, grandmaster: false })).toBe(false);
    expect(canPonderGm({ ...input, initialSeconds: 60 })).toBe(false);
    expect(canPonderGm({ ...input, remainingMs: 1000 })).toBe(false);
  });
  it('compares three GM lines only when the player thought long and time permits', () => {
    const pv = (initialSeconds: number, humanThinkMs: number, remainingMs: number) =>
      offlineBotThinkPlan({ rating: 2500, initialSeconds, incrementSeconds: 0, humanThinkMs, remainingMs, grandmaster: true }).multiPv;
    expect(pv(900, 6000, 300000)).toBe(3);
    expect(pv(900, 1000, 300000)).toBe(2);
    expect(pv(60, 6000, 30000)).toBe(1);
    expect(pv(900, 6000, 3000)).toBe(1);
  });
  it('scales by clock and strength without giving a beginner GM settings', () => {
    expect(plan(500, 60).thinkMs).toBeLessThan(plan(500, 900).thinkMs);
    expect(plan(500, 900).thinkMs).toBeLessThan(plan(2500, 900, undefined, true).thinkMs);
    expect(plan(500, 900).mistakeChance).toBeGreaterThan(plan(550, 900).mistakeChance);
    expect(plan(2500, 900, 1000, true).thinkMs).toBeLessThanOrEqual(80);
    expect(plan(2500, 900, 100, true).thinkMs).toBe(0);
    expect(plan(549, 900).ratingBand).toBe(500);
    expect(plan(550, 900).ratingBand).toBe(550);
  });
});
