import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
import 'package:chess_ascendra/shared/widgets/online_match_geometry.dart';
import 'package:dartchess/dartchess.dart';
import 'package:chess_ascendra/shared/widgets/matchmaking_waiting_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('narrow matchmaking shows accurate themed empty board and cancel',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var cancelled = false;
    Widget lobby({bool connected = true, bool unavailable = false}) => MaterialApp(
      home: MatchmakingWaitingScreen(
        lightSquare: const Color(0xFFF5D1A0),
        darkSquare: const Color(0xFF694331),
        accent: const Color(0xFFE7A341),
        boardBorder: const Color(0xFF754E37),
        reducedMotion: true,
        connected: connected,
        preparing: false,
        unavailable: unavailable,
        connectionStatus: 'Reconnecting…',
        playerName: 'test-player',
        playerAvatar: const SizedBox(width: 36, height: 36),
        relic: const Icon(Icons.diamond_outlined, size: 18),
        onCancel: () => cancelled = true,
        onRetry: () {},
      ),
    );
    await tester.pumpWidget(lobby());
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Finding an opponent'), findsOneWidget);
    expect(find.text('test-player'), findsOneWidget);
    expect(find.text('00:00'), findsOneWidget);
    expect(find.text('a'), findsOneWidget);
    expect(find.text('h'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
    for (var row = 0; row < 8; row++) {
      for (var col = 0; col < 8; col++) {
        final square = tester.widget<ColoredBox>(find.byKey(ValueKey('waiting-square-$row-$col')));
        expect(square.color, (row + col).isEven ? const Color(0xFFF5D1A0) : const Color(0xFF694331));
      }
    }
    expect(find.byType(ShaderMask), findsNothing);
    await tester.tap(find.text('Cancel search'));
    expect(cancelled, isTrue);
    await tester.pumpWidget(lobby(connected: false));
    expect(find.text('Connecting to game server'), findsOneWidget);
    expect(find.text('Retry connection'), findsOneWidget);
    await tester.pumpWidget(lobby(unavailable: true));
    expect(find.text('Match unavailable'), findsOneWidget);
    expect(find.text('Retry search'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('waiting board and player slots equal the live board at phone widths', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final game = ChessGameController();
    final resolver = PieceAssetResolver(availableAssets: const {});
    const gridKey = ValueKey('chess-board-grid');
    const liveTop = ValueKey('fixture-live-top');
    const liveBottom = ValueKey('fixture-live-bottom');
    for (final size in [const Size(320, 640), const Size(390, 844)]) {
      tester.view.physicalSize = size;
      for (final coordinates in [true, false]) {
        await tester.pumpWidget(MaterialApp(
          home: MatchmakingWaitingScreen(
            lightSquare: const Color(0xFFF5D1A0),
            darkSquare: const Color(0xFF694331),
            accent: const Color(0xFFE7A341),
            boardBorder: const Color(0xFF754E37),
            reducedMotion: true,
            connected: true,
            preparing: false,
            connectionStatus: '',
            playerName: 'test-player',
            playerAvatar: const SizedBox(width: 36, height: 36),
            relic: const SizedBox(width: 16, height: 16),
            showCoordinates: coordinates,
            onCancel: () {},
            onRetry: () {},
          ),
        ));
        final waitingGrid = tester.getRect(find.byKey(gridKey));
        final waitingTop = tester.getRect(find.byKey(const ValueKey('waiting-opponent-row')));
        final waitingBottom = tester.getRect(find.byKey(const ValueKey('waiting-current-player-row')));
        expect(tester.takeException(), isNull);

        // Render the production board in the same frame slots used by
        // OnlineGameplayScreen, including its actual AppBar and SafeArea.
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            appBar: AppBar(toolbarHeight: OnlineMatchGeometry.headerHeight),
            body: SafeArea(
              child: Builder(builder: (context) => Column(
                children: [
                  const SizedBox(height: OnlineMatchGeometry.stripHeight),
                  SizedBox(key: liveTop, height: OnlineMatchGeometry.playerHeight(context), width: double.infinity),
                  Expanded(child: Center(child: ChessBoardWidget(
                    board: game.board, sideToMove: Side.white,
                    resolver: resolver, whiteArmyId: 'standard', blackArmyId: 'standard',
                    showCoordinates: coordinates, externalCoordinates: true,
                    reducedMotion: true, interactive: false, blindfoldHidePieces: true,
                    legalDestinationsFor: (_) => {}, isPromotionMove: (_, _) => false,
                  ))),
                  SizedBox(key: liveBottom, height: OnlineMatchGeometry.playerHeight(context), width: double.infinity),
                  SizedBox(height: OnlineMatchGeometry.footerHeight(context)),
                ],
              )),
            ),
          ),
        ));
        expect(tester.getRect(find.byKey(gridKey)), waitingGrid);
        expect(tester.getRect(find.byKey(liveTop)), waitingTop);
        expect(tester.getRect(find.byKey(liveBottom)), waitingBottom);
        expect(tester.takeException(), isNull);
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
