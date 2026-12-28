import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/cosmetics/cosmetics_models.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _CountingResolver extends PieceAssetResolver {
  _CountingResolver() : super(availableAssets: const {});
  int resolutions = 0;

  @override
  ResolvedPieceAsset resolve({
    required String armyId,
    required ChessPieceColor color,
    required ChessPieceType type,
  }) {
    resolutions++;
    return super.resolve(armyId: armyId, color: color, type: type);
  }
}

void main() {
  test('Default gameplay animation is brisk while keeping reduced motion', () {
    expect(EquippedCosmetics.classic.moveAnimationDuration(
      reducedMotion: false, speedMultiplier: 1), const Duration(milliseconds: 150));
    expect(EquippedCosmetics.classic.moveAnimationDuration(
      reducedMotion: true, speedMultiplier: 1), Duration.zero);
  });

  testWidgets('Sliding frames reuse rendered piece instead of resolving assets', (tester) async {
    final game = ChessGameController();
    final resolver = _CountingResolver();
    Widget buildBoard() => MaterialApp(home: Scaffold(body: Center(child: SizedBox(
      width: 320, height: 320,
      child: ChessBoardWidget(
        board: game.board, sideToMove: game.turn, resolver: resolver,
        whiteArmyId: 'standard', blackArmyId: 'standard',
        lastFrom: game.lastMove?.from, lastTo: game.lastMove?.to,
        legalDestinationsFor: game.legalDestinationsFrom,
        isPromotionMove: game.isPromotionMove,
      ),
    ))));
    await tester.pumpWidget(buildBoard());
    final initialResolutions = resolver.resolutions;
    await tester.pumpWidget(buildBoard()); // unrelated parent/clock update
    expect(resolver.resolutions, initialResolutions);
    game.playUci('e2e4');
    await tester.pumpWidget(buildBoard());
    expect(find.byKey(const ValueKey('move-animation-e4')), findsOneWidget);
    final resolutions = resolver.resolutions;
    await tester.pump(const Duration(milliseconds: 32));
    await tester.pump(const Duration(milliseconds: 32));
    await tester.pump(const Duration(milliseconds: 32));
    expect(resolver.resolutions, resolutions);
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byKey(const ValueKey('move-animation-e4')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Drag drop does not glide the piece backward after accepted move', (tester) async {
    final game = ChessGameController();
    final resolver = _CountingResolver();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: SizedBox(
      width: 320, height: 320,
      child: StatefulBuilder(builder: (context, setState) => ChessBoardWidget(
        board: game.board, sideToMove: game.turn, resolver: resolver,
        whiteArmyId: 'standard', blackArmyId: 'standard',
        lastFrom: game.lastMove?.from, lastTo: game.lastMove?.to,
        legalDestinationsFor: game.legalDestinationsFrom,
        isPromotionMove: game.isPromotionMove,
        onMove: (from, to, promotion) => setState(() {
          game.playSquares(from, to, promotion: promotion);
        }),
      )),
    )))));
    final topLeft = tester.getTopLeft(find.byType(ChessBoardWidget));
    final e2 = topLeft + const Offset(180,260);
    final e4 = topLeft + const Offset(180,180);
    final gesture = await tester.startGesture(e2);
    await gesture.moveTo(e2 + const Offset(0,-30));
    await tester.pump();
    await gesture.moveTo(e4);
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(game.board.pieceAt(Square.e4)?.role, Role.pawn);
    expect(find.byKey(const ValueKey('move-animation-e4')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
