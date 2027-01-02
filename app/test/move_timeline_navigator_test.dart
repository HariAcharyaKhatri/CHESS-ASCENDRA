import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/shared/widgets/move_timeline_navigator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('drag and arrows inspect without changing the live game', (tester) async {
    final game = ChessGameController();
    for (final uci in ['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1b5', 'a7a6']) {
      expect(game.playUci(uci), isTrue);
    }
    var ply = game.moves.length;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StatefulBuilder(
      builder: (context, setState) => MoveTimelineNavigator(
        moves: game.moves, labelAt: game.moveLabelAt, activePly: ply,
        reducedMotion: true, onSelectPly: (next) => setState(() => ply = next),
      ),
    ))));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(180, 0));
    await tester.pumpAndSettle();
    expect(ply, lessThan(6));
    expect(game.moves.length, 6);
    await tester.tap(find.byTooltip('Next move'));
    await tester.pumpAndSettle();
    expect(ply, greaterThan(0));
    expect(game.moves.length, 6);
    expect(tester.takeException(), isNull);
  });
}
