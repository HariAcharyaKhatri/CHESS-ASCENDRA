import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/shared/widgets/victory_review_preview.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final match = StoredMatchSummary(id: 'm', mode: 'Ranked Online',
    whiteName: 'White', blackName: 'Black', result: '1-0',
    terminationReason: 'resignation', pgn: '1. e4 e5 1-0',
    initialFen: Chess.initial.fen, finalFen: Chess.initial.fen,
    uciMoves: const ['e2e4', 'e7e5'], playedAt: DateTime.utc(2026));
  final rows = [
    {'playedUci': 'e2e4', 'side': 'w', 'classification': 'brilliant'},
    {'playedUci': 'e7e5', 'side': 'b', 'classification': 'missed_win'},
  ];
  final shared = <String, dynamic>{
    'accuracyFormulaVersion': GameReviewService.accuracyFormulaVersion,
    'classificationFormulaVersion': 'ascendra-shared-v2',
    'verificationStatus': 'verified', 'executionEnv': 'server_stockfish_v1',
    'positions': rows,
  };
  test('completed shared report yields separate real counts including missed win', () {
    final counts = victoryReviewCounts(match, shared)!;
    expect(counts[MoveQuality.brilliant], (1, 0));
    expect(counts[MoveQuality.missedOpportunity], (0, 1));
    expect(counts[MoveQuality.blunder], (0, 0));
  });
  test('partial, stale, wrong-side, wrong-move and unverified reports are rejected', () {
    expect(victoryReviewCounts(match, {...shared, 'positions': rows.take(1).toList()}), isNull);
    expect(victoryReviewCounts(match, {...shared, 'accuracyFormulaVersion': 'old'}), isNull);
    expect(victoryReviewCounts(match, {...shared, 'positions': [
      {...rows[0], 'side': 'b'}, rows[1],
    ]}), isNull);
    expect(victoryReviewCounts(match, {...shared, 'positions': [
      {...rows[0], 'playedUci': 'd2d4'}, rows[1],
    ]}), isNull);
    expect(victoryReviewCounts(match, {...shared, 'verificationStatus': 'unverified'}), isNull);
  });
  test('local review uses current classification version and exact recorded game', () {
    final local = {
      'initialFen': Chess.initial.fen,
      'accuracyFormulaVersion': GameReviewService.accuracyFormulaVersion,
      'classificationFormulaVersion': GameReviewService.classificationFormulaVersion,
      'positions': [rows[0], {...rows[1], 'classification': 'book'}],
    };
    expect(victoryReviewCounts(match, local)?[MoveQuality.book], (0, 1));
    expect(victoryReviewCounts(match, {...local, 'initialFen': 'different'}), isNull);
  });
}
