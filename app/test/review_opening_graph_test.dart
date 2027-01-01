import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/domain/analysis/review_opening_graph.dart';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('catalogue recognizes variations without giving book moves free accuracy', () async {
    final graph = await ReviewOpeningGraph.load();
    expect(graph, isNotNull);
    final moves = ['e2e4','c7c5','g1f3','d7d6','d2d4','c5d4','f3d4','g8f6','b1c3','a7a6','a2a3'];
    final match = graph!.match(Chess.initial.fen, moves);
    expect(match.book.take(10).every((v) => v), isTrue);
    expect(match.book.last, isFalse);
    expect(match.name, contains('Sicilian'));
    final best = (type: 'cp', value: 30);
    final bad = (type: 'cp', value: -250);
    final score = GameReviewService.moveAccuracyFromScores(best, bad);
    expect(score, lessThan(90));
    expect(GameReviewService.aggregateStandardAccuracy([100, score]), lessThan(100));
  });
  test('catalogue follows transpositions and excludes custom starts', () async {
    final graph = (await ReviewOpeningGraph.load())!;
    final a = graph.match(Chess.initial.fen, ['g1f3','d7d5','d2d4','g8f6','c2c4','e7e6']);
    final b = graph.match(Chess.initial.fen, ['d2d4','d7d5','c2c4','g8f6','g1f3','e7e6']);
    expect(a.book.last, isTrue);
    expect(b.book.last, isTrue);
    expect(graph.match('4k3/8/8/8/8/8/4P3/4K3 w - - 0 1', ['e2e4']).book, [false]);
  });
}
