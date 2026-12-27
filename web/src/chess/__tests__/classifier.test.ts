import { describe, expect, it } from 'vitest';
import { classifyReviewedMove, detectOpeningFromSan } from '../classifier';
import { allocateWdlPercentages, estimateWdlFromCp, normalizeWdlFromPerMille } from '../wdlUtils';
import { aggregateMetricsByMode } from '../accuracyCore.mjs';
import { computeCapturedMaterial } from '../../components/ChessBoard';
import { isTrueMaterialSacrifice } from '../../services/reviewSync';

describe('Web Chess Review & Phase 5 Regression Suite', () => {
  it('classifies forced move, best move, blunder, and genuine brilliant sacrifice accurately', () => {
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
      evalBefore: { type: 'cp', value: 120 }, evalAfter: { type: 'cp', value: 120 },
      secondBest:{type:'cp',value:-300},comparableDepth:12,
      legalMoveCount: 24, isBook: false, isSacrifice: true, mode: 'standard',
    });
    expect(brilliant.label).toBe('brilliant');
  });

  it('rejects ordinary free-pawn queen capture as a material sacrifice (REV-2 fix)', () => {
    // Black king on e8, undefended pawn on e5; White queen d4 captures e5 cleanly -> NOT a sacrifice!
    const before = '4k3/8/8/4p3/3Q4/8/8/4K3 w - - 0 1';
    const after = '4k3/8/8/4Q3/8/8/8/4K3 b - - 0 1';
    expect(isTrueMaterialSacrifice(before, after, { from: 'd4', to: 'e5', piece: 'q', captured: 'p' })).toBe(false);

    // Classic Greek Gift: Bishop captures pawn on h7 defended by Black King (net offer 2, defended by king? Wait: king val 0 < bishop val 3 -> true!).
    const ggBefore = '4rk2/5pp1/8/8/8/3B4/5PPP/4K3 w - - 0 1';
    const ggAfter = '4rk2/5ppB/8/8/8/8/5PPP/4K3 b - - 0 1';
    expect(isTrueMaterialSacrifice(ggBefore, ggAfter, { from: 'd3', to: 'h7', piece: 'b' })).toBe(false); // h7 undefended
    const ggRealBefore = '5rk1/6pp/8/8/8/3B4/5PPP/4K3 w - - 0 1';
    const ggRealAfter = '5rk1/6pB/8/8/8/8/5PPP/4K3 b - - 0 1';
    expect(isTrueMaterialSacrifice(ggRealBefore, ggRealAfter, { from: 'd3', to: 'h7', piece: 'b' })).toBe(true);
  });

  it('computes captured pieces and material advantage correctly', () => {
    const start = computeCapturedMaterial('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1');
    expect(start.whiteAdv).toBe(0);
    expect(start.blackAdv).toBe(0);
    expect(start.whiteCaptured).toEqual([]);

    const upQueen = computeCapturedMaterial('rnb1kbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1');
    expect(upQueen.whiteAdv).toBe(9);
    expect(upQueen.whiteCaptured).toEqual(['q']);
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

  it('detects longest matching opening name and ECO code from SAN sequence', () => {
    const sample = [
      { eco: 'C60', name: 'Ruy Lopez', norm: 'e4 e5 Nf3 Nc6 Bb5' },
      { eco: 'C65', name: 'Ruy Lopez: Berlin Defense', norm: 'e4 e5 Nf3 Nc6 Bb5 Nf6' },
    ];
    const hit = detectOpeningFromSan(['e4', 'e5', 'Nf3', 'Nc6', 'Bb5', 'Nf6', 'O-O'], sample);
    expect(hit?.eco).toBe('C65');
    expect(hit?.bookPlies).toBe(6);
  });
});
