import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('inspection copies a legal prefix without changing the live game', () {
    final live = ChessGameController();
    expect(live.playUci('e2e4'), isTrue);
    expect(live.playUci('e7e5'), isTrue);
    final finalFen = live.fen;
    final first = live.copyAtPly(1);
    expect(first, isNotNull);
    expect(first!.moves.length, 1);
    expect(first.fen, live.fenHistory[1]);
    expect(live.fen, finalFen);
    expect(live.moves.length, 2);
    expect(live.copyAtPly(3), isNull);
    expect(live.copyAtPly(0)!.fen, live.initialFen);
  });
}
