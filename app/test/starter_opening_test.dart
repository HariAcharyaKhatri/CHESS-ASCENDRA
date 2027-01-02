import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/domain/ai/starter_opening.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('protects only the first five full moves for weaker non-GMs', () {
    expect(StarterOpening.applies(400, false, 0), isTrue);
    expect(StarterOpening.applies(1200, false, 9), isTrue);
    expect(StarterOpening.applies(400, false, 10), isFalse);
    expect(StarterOpening.applies(1600, false, 0), isFalse);
    expect(StarterOpening.applies(2800, true, 0), isFalse);
  });
  test('bundled starter book returns a legal starting move', () async {
    final uci = await StarterOpening.choose(Chess.initial.fen, 'local-kajal-khatri');
    expect(uci, isNotNull);
    final pos = Chess.fromSetup(Setup.parseFen(Chess.initial.fen));
    expect(pos.isLegal(pos.normalizeMove(NormalMove.fromUci(uci!))), isTrue);
  });
}
