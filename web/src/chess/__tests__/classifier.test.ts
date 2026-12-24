import { describe, expect, it } from 'vitest';
import { classifyReviewedMove, detectOpeningFromSan } from '../classifier';
import { allocateWdlPercentages, estimateWdlFromCp, normalizeWdlFromPerMille } from '../wdlUtils';
import { aggregateMetricsByMode } from '../accuracyCore.mjs';

describe('Web Chess Review Core (reused MIT modules)', () => {
  it('classifies forced move, best move, blunder, and brilliant sacrifice accurately', () => {
    const forced = classifyReviewedMove({
      san: 'Kf1', uci: 'e1f1', bestMoveUci: 'e1f1', turn: 'w',
      evalBefore: { type: 'cp', value: -100 }, evalAfter: { type: 'cp', value: -100 },
      legalMoveCount: 1, isBook: false, isSacrifice: false, mode: 'standard',
    });
    expect(forced.label).toBe('forced');

    const best = classifyReviewedMove({
      san: 'e4', uci: 'e2e4', bestMoveUci: 'e2e4', turn: 'w',
      evalBefore: { type: 'cp', value: 25 }, evalAfter: { type: 'cp', value: 25 },
      legalMoveCount: 20, isBook: false, isSacrifice: false, mode: 'standard',
    });
    expect(best.label).toBe('best');
    expect(best.accuracy).toBe(100);

    const blunder = classifyReviewedMove({
      san: 'Qh5', uci: 'd1h5', bestMoveUci: 'g1f3', turn: 'w',
      evalBefore: { type: 'cp', value: 50 }, evalAfter: { type: 'cp', value: -550 },
      legalMoveCount: 20, isBook: false, isSacrifice: false, mode: 'standard',
    });
    expect(blunder.label).toBe('blunder');

    const brilliant = classifyReviewedMove({
      san: 'Qxh7+', uci: 'd3h7', bestMoveUci: 'd3h7', turn: 'w',
      evalBefore: { type: 'cp', value: 120 }, evalAfter: { type: 'mate', value: 3 },
      legalMoveCount: 24, isBook: false, isSacrifice: true, mode: 'standard',
    });
    expect(brilliant.label).toBe('brilliant');
  });

  it('normalizes WDL triplets cleanly to exactly 100.0%', () => {
    const wdl = normalizeWdlFromPerMille([333, 333, 334], 'b');
    expect(Number((wdl.white + wdl.draw + wdl.black).toFixed(1))).toBe(100);
    expect(allocateWdlPercentages([6.8, 92.6, 0.6], 0)).toEqual([7, 93, 0]);
    const est = estimateWdlFromCp(180);
    expect(Number((est.white + est.draw + est.black).toFixed(1))).toBe(100);
  });

  it('computes overall accuracy across standard, balanced, and lichess modes', () => {
    for (const mode of ['standard', 'balanced', 'lichess'] as const) {
      const { accuracy } = aggregateMetricsByMode(mode, [100, 95, 88, 72, 100], [0, 8, 25, 95, 0], [50, 52, 55, 48, 60]);
      expect(accuracy).toBeGreaterThan(0);
      expect(accuracy).toBeLessThanOrEqual(100);
    }
  });

  it('detects opening name and ECO code from SAN sequence', () => {
    const sample = [
      { eco: 'C60', name: 'Ruy Lopez', norm: 'e4 e5 Nf3 Nc6 Bb5' },
      { eco: 'C65', name: 'Ruy Lopez: Berlin Defense', norm: 'e4 e5 Nf3 Nc6 Bb5 Nf6' },
    ];
    const hit = detectOpeningFromSan(['e4', 'e5', 'Nf3', 'Nc6', 'Bb5', 'Nf6', 'O-O'], sample);
    expect(hit?.eco).toBe('C65');
    expect(hit?.bookPlies).toBe(6);
  });
});
