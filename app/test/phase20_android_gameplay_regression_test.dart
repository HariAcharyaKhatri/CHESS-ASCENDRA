import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/models/game_history_entry.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('authoritative draw completes local board and PGN', () {
    final game = ChessGameController();
    game.playUci('e2e4');
    game.playUci('e7e5');
    game.applyServerDraw('agreement');
    expect(game.isGameOver, isTrue);
    expect(game.resultString(), '1/2-1/2');
    expect(game.termination, GameTermination.drawAgreement);
    expect(game.playUci('g1f3'), isFalse);
    final claimed = ChessGameController();
    claimed.applyServerDraw('threefold_repetition');
    expect(claimed.termination, GameTermination.threefoldRepetitionClaim);
    expect(claimed.resultString(), '1/2-1/2');
  });

  test('history preserves authoritative country flags including hidden country', () {
    final entry = GameHistoryEntry.fromServer({
      'id': 'fixture',
      'status': 'completed',
      'whiteUserId': 'a',
      'blackUserId': 'b',
      'createdAt': '2026-12-28T00:00:00Z',
      'participants': {
        'white': {'id': 'a', 'countryCode': 'IN'},
        'black': {'id': 'b', 'countryCode': 'UN'},
      },
      'outcome': 'draw',
    }, 'a')!;
    expect(entry.value('whiteCountryCode'), 'IN');
    expect(entry.value('blackCountryCode'), 'UN');
  });

  testWidgets('promotion premove asks for piece and allows a knight', (tester) async {
    tester.view.physicalSize = const Size(500, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final game = ChessGameController.fromFen('4k3/P7/8/8/8/8/8/4K3 b - - 0 1');
    Role? chosen;
    final resolver = PieceAssetResolver(availableAssets: const {});
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: SizedBox(
      width: 360, height: 360, child: ChessBoardWidget(
        board: game.board, sideToMove: Side.black, resolver: resolver,
        whiteArmyId: 'standard', blackArmyId: 'standard', showCoordinates: false,
        interactive: false, allowPremove: true,
        legalDestinationsFor: (_) => {}, isPromotionMove: (_, _) => false,
        onPremove: (_, _, piece) => chosen = piece,
      ),
    )))));
    final rect = tester.getRect(find.byType(ChessBoardWidget));
    final unit = (rect.width - 4) / 8;
    Offset at(Square s) => Offset(rect.left + 2 + (s.file.value + .5) * unit,
        rect.top + 2 + (7 - s.rank.value + .5) * unit);
    await tester.tapAt(at(Square.a7));
    await tester.pump();
    await tester.tapAt(at(Square.a8));
    await tester.pumpAndSettle();
    expect(find.text('Promote Pawn'), findsOneWidget);
    await tester.tap(find.text('Knight'));
    await tester.pumpAndSettle();
    expect(chosen, Role.knight);
  });
}
