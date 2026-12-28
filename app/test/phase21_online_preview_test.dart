import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/features/online/online_gameplay_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pending visual move is immediate, legal and does not mutate authority', () {
    final game = ChessGameController();
    final originalFen = game.fen;
    final preview = onlineMovePreview(game, 'e2e4');
    expect(preview, isNotNull);
    expect(preview!.fen, isNot(originalFen));
    expect(preview.moves.length, 1);
    expect(game.fen, originalFen);
    expect(game.moves, isEmpty);
    expect(onlineMovePreview(game, 'e2e5'), isNull);
    // On confirmation the authoritative board exactly matches the preview.
    expect(game.playUci('e2e4'), isTrue);
    expect(game.fen, preview.fen);
    expect(game.moves.length, 1);
  });
}
