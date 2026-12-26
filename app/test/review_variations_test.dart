import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:chess_ascendra/domain/analysis/review_variation.dart';
import 'package:chess_ascendra/domain/ai/chess_ai_engine.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('standard accuracy numerical parity with web accuracyCore.mjs', () {
    final fixtures = [(50.0,49.5,10),(70.0,55.0,100),(15.0,5.0,150),(97.0,96.5,100),(92.0,92.0,0)];
    final values = fixtures.map((f) => GameReviewService.calculateStandardMoveAccuracy(f.$1, f.$2, f.$3)).toList();
    expect(values, [100.0,51.8,50.9,100.0,100.0]);
    expect(GameReviewService.aggregateStandardAccuracy(values), 80.5);
    expect(GameReviewService.aggregateStandardAccuracy([]), isNull);
    expect(GameReviewService.standardScoreToCp(4000), 2000);
    expect(GameReviewService.standardScoreToCp(-4000), -2000);
    expect(GameReviewService.standardScoreToCp(0,isMate:true,mateIn:3), 2350);
    expect(GameReviewService.standardScoreToCp(0,isMate:true,mateIn:-3), -2350);
    // Same White-POV scores and turn as web core; mover-normalize before probability/CPL.
    final scores = [(120,-35,1,false),(-250,30,-1,false),(-2350,-400,-1,false),(600,40,1,true)];
    final perMove = scores.map((f) {
      final before = f.$1 * f.$3, after = f.$2 * f.$3;
      return GameReviewService.calculateStandardMoveAccuracy(
        GameReviewService.standardWinProbability(before), GameReviewService.standardWinProbability(after),
        (before - after).clamp(0, 5000), isBest: f.$4);
    }).toList();
    expect(perMove, [54.1,33.6,43.8,100.0]);
  });
  test('MultiPV preserves legal moves, actual depth and White-root eval', () {
    final pos = Chess.initial;
    final alternatives = GameReviewService.parseEngineAlternatives(pos, const StockfishSearchResult(
      bestMoveUci: 'e2e4', lines: [
        StockfishPvLine(multipv: 1, scoreCp: 1423, depth: 18, pvUci: ['e2e4','e7e5','g1f3','e8e1']),
        StockfishPvLine(multipv: 2, scoreCp: 22, depth: 17, pvUci: ['d2d4','d7d5']),
        StockfishPvLine(multipv: 3, scoreCp: 5, depth: 17, pvUci: ['e2e5']),
      ],
    ));
    expect(alternatives.length, 2);
    expect(alternatives.first.evalWhiteCp, 1423);
    expect(alternatives.first.depth, 18);
    expect(alternatives.first.pvUci, ['e2e4','e7e5','g1f3']);
    final line = ReviewVariation.fromLine(rootFen: pos.fen, label: 'Line 1', source: 'test',
      uci: alternatives.first.pvUci, evalWhiteCp: alternatives.first.evalWhiteCp, depth: alternatives.first.depth)!;
    expect(line.positions.length, 4);
    expect(line.sans, ['e4','e5','Nf3']);
    expect(line.evaluation, '+14.23');
    expect(pos.fen, Chess.initial.fen);
  });

  test('Black score converts to White perspective and mate distance is preserved', () {
    final pos = Chess.initial.playUnchecked(NormalMove.fromUci('e2e4'));
    final alt = GameReviewService.parseEngineAlternatives(pos, const StockfishSearchResult(
      bestMoveUci: 'e7e5', lines: [
        StockfishPvLine(multipv: 1, scoreCp: 0, isMate: true, mateIn: 3, depth: 20, pvUci: ['e7e5']),
      ],
    )).single;
    expect(alt.mateInWhite, -3);
    expect(alt.depth, 20);
    final line = ReviewVariation.fromLine(rootFen: pos.fen, label: 'Mate', source: 'test',
      uci: alt.pvUci, mateInWhite: alt.mateInWhite)!;
    expect(line.evaluation, '−M3');
  });

  test('cached review uses saved best move and validates continuation without inventing score', () {
    final p0 = Chess.initial;
    final p1 = p0.playUnchecked(NormalMove.fromUci('e2e4'));
    final m = AnalyzedMove(ply: 1, san: 'e4', uci: 'e2e4', fenBefore: p0.fen, fenAfter: p1.fen,
      playedBy: Side.white, evalBeforeCp: 34, evalAfterCp: 25, winPercentAfter: 52, cpLoss: 9,
      bestAlternativeUci: 'd2d4', bestAlternativeSan: 'd4', actualDepth: 19,
      principalVariationSan: ['e4','e5','Nf3','Qh8'], quality: MoveQuality.good, explanation: 'fixture');
    final lines = ReviewVariation.fromMove(m);
    expect(lines.length, 2);
    expect(lines.first.ucis, ['d2d4']);
    expect(lines.first.depth, 19);
    expect(lines.last.sans, ['e4','e5','Nf3']);
    expect(lines.last.evalWhiteCp, isNull);
    expect(m.fenAfter, p1.fen);
  });

  test('compact alternatives contain only genuine legal distinct roots and PV prefixes', () {
    final p0 = Chess.initial;
    final p1 = p0.playUnchecked(NormalMove.fromUci('e2e4'));
    final move = AnalyzedMove(
      ply: 1, san: 'e4', uci: 'e2e4', fenBefore: p0.fen, fenAfter: p1.fen,
      playedBy: Side.white, evalBeforeCp: 30, evalAfterCp: 20,
      winPercentAfter: 51, cpLoss: 10, quality: MoveQuality.good, explanation: 'fixture',
      alternatives: const [
        MoveAlternative(uci: 'e2e5', san: 'invalid', evalWhiteCp: 900),
        MoveAlternative(uci: 'e2e4', san: 'badSAN', evalWhiteCp: 30,
            pvUci: ['e2e4', 'e7e5', 'e1e8'], depth: 17),
        MoveAlternative(uci: 'e2e4', san: 'duplicate', evalWhiteCp: 99),
        MoveAlternative(uci: 'd2d4', san: 'd4', evalWhiteCp: 20, pvUci: ['e2e4']),
        MoveAlternative(uci: 'g1f3', san: 'Nf3', evalWhiteCp: 12),
        MoveAlternative(uci: 'c2c4', san: 'c4', evalWhiteCp: 10),
      ],
    );
    final payload = ReviewVariation.alternativesPayload(move);
    expect(payload.map((r) => r['uci']), ['e2e4','d2d4','g1f3']);
    expect(payload.first['san'], 'e4');
    expect(payload.first['pvUci'], ['e2e4','e7e5']);
    expect(payload.first['evalWhiteCp'], 30);
    expect(payload.first['depth'], 17);
    expect(payload[1]['pvUci'], ['d2d4']);
    expect(ReviewVariation.fromMove(move).length, 3);
  });

  test('richer identical local normal report never overrides full, verified or stronger remote', () {
    final p0 = Chess.initial;
    final p1 = p0.playUnchecked(NormalMove.fromUci('e2e4'));
    GameReviewReport report(List<MoveAlternative> lines, {int depth = 18, int after = 20}) => GameReviewReport(
      openingName: 'fixture', evalGraphCp: [30, after], evalGraphWinPercent: const [51, 51],
      whiteAccuracy: 90, blackAccuracy: null, analysisSource: 'Stockfish Light',
      moves: [AnalyzedMove(
        ply: 1, san: 'e4', uci: 'e2e4', fenBefore: p0.fen, fenAfter: p1.fen,
        playedBy: Side.white, evalBeforeCp: 30, evalAfterCp: after, winPercentAfter: 51,
        moveAccuracy: 90, cpLoss: 10, quality: MoveQuality.good, explanation: 'fixture',
        actualDepth: depth, bestAlternativeUci: 'e2e4', alternatives: lines,
      )],
    );
    const first = MoveAlternative(uci: 'e2e4', san: 'e4', evalWhiteCp: 30, pvUci: ['e2e4', 'e7e5']);
    const second = MoveAlternative(uci: 'd2d4', san: 'd4', evalWhiteCp: 24);
    final richer = report([first, second]);
    final remote = report([first]);
    const meta = {'analysisLevel': 'normal', 'verificationStatus': 'unverified', 'executionEnv': 'android_on_device'};
    expect(ReviewVariation.sameQualityRicherLocal(richer, remote, meta), isTrue);
    expect(ReviewVariation.sameQualityRicherLocal(richer, remote, {...meta, 'analysisLevel': 'full'}), isFalse);
    expect(ReviewVariation.sameQualityRicherLocal(richer, remote, {...meta, 'verificationStatus': 'verified'}), isFalse);
    expect(ReviewVariation.sameQualityRicherLocal(richer, report([first], depth: 20), meta), isFalse);
    expect(ReviewVariation.sameQualityRicherLocal(richer, report([first], after: 24), meta), isFalse);
    expect(ReviewVariation.sameQualityRicherLocal(richer, report([
      const MoveAlternative(uci: 'g1f3', san: 'Nf3', evalWhiteCp: 18),
    ]), meta), isFalse);
  });

  test('extra engine search prohibited while a game is active', () async {
    await expectLater(GameReviewService.analyzePositionLines(fen: Chess.initial.fen, isActiveRankedGame: true), throwsStateError);
  });
}
