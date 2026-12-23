import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/ai/chess_ai_engine.dart';
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/main.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:dartchess/dartchess.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

int _ptr = 100;

Future<void> safeTap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder, pointer: _ptr++);
  await tester.pumpAndSettle(const Duration(milliseconds: 600));
}

Future<void> safeTapAt(WidgetTester tester, Offset offset) async {
  await tester.tapAt(offset, pointer: _ptr++);
  await tester.pump(const Duration(milliseconds: 250));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Full real-device E2E verification on POCO X6 5G (isolated memory DB)',
      (tester) async {
    final config = await AppRegistryConfig.loadFromAssets();
    final resolver = await PieceAssetResolver.fromFlutterAssetManifest(
      developmentPlaceholderMode: config.developmentPlaceholderMode,
    );

    // Use isolated in-memory Drift DB so the owner's real device data is NEVER touched
    final boot = AppBootstrapData(
      config: config,
      resolver: resolver,
      database: LocalDriftDatabase(NativeDatabase.memory()),
      prefs: LocalPreferences(),
      darkMode: true,
      onboarded: false, // test Splash/Onboarding flow first!
      autoRotate: true,
      soundEnabled: true,
      aiDepthCap: 2,
      backendUrl: 'http://127.0.0.1:3000',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(boot)],
        child: const ChessAscendraApp(),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 2));

    // 1. Onboarding screens (3 steps -> Start as Guest)
    expect(find.text('CHESS ASCENDRA'), findsOneWidget);
    expect(find.text('Defeat. Unlock. Ascend.'), findsOneWidget);
    await safeTap(tester, find.text('Continue'));
    expect(find.text('27 Collectible Armies'), findsOneWidget);
    await safeTap(tester, find.text('Continue'));
    expect(find.text('Relics & Fair Competitive Play'), findsOneWidget);
    await safeTap(tester, find.text('Start as Guest (Offline Ready)'));

    // 2. Home dashboard
    expect(find.text('Chess Ascendra'), findsOneWidget);
    expect(find.textContaining('Mochi'), findsWidgets);

    // 3. Open All 27 Campaign Map -> verify Mochi & Bot Detail
    await safeTap(tester, find.text('Map (27)'));
    expect(find.text('Rise of Kings'), findsOneWidget);
    expect(find.textContaining('Mochi'), findsWidgets);
    expect(find.textContaining('Gobbo'), findsWidgets);
    expect(find.textContaining('Piko'), findsWidgets);

    // Open Mochi detail -> Start Conquest game
    await safeTap(tester, find.textContaining('1. Mochi'));
    expect(find.textContaining('Mochi — 100 ELO'), findsOneWidget);
    await safeTap(tester, find.text('Start Reward-Eligible Conquest'));
    // Wait for optional 900ms VS battle intro to auto-dismiss cleanly (or tap to skip!)
    if (find.text('Tap anywhere to skip').evaluate().isNotEmpty) {
      await safeTap(tester, find.text('Tap anywhere to skip'));
    }
    await tester.pumpAndSettle(const Duration(milliseconds: 1200));

    // 4. Verify live chessboard rendered & play a real tap-to-move opening move (e2 -> e4)
    expect(find.byType(ChessBoardWidget), findsOneWidget);
    expect(find.text('CONQUEST'), findsOneWidget);

    final boardBox = tester.getRect(find.byType(ChessBoardWidget));
    final sq = boardBox.width / 8.0;
    // White e2 = file 4, rank 1 (display row 6 from top)
    await safeTapAt(tester, Offset(boardBox.left + sq * 4.5, boardBox.top + sq * 6.5));
    // White e4 = file 4, rank 3 (display row 4 from top)
    await safeTapAt(tester, Offset(boardBox.left + sq * 4.5, boardBox.top + sq * 4.5));
    // Wait for Mochi's Isolate AI reply
    await tester.pumpAndSettle(const Duration(seconds: 4));
    expect(find.textContaining('1. e4'), findsOneWidget);

    // Resign flow with confirmation dialog
    await safeTap(tester, find.text('Resign'));
    expect(find.text('Resign Game?'), findsOneWidget);
    await safeTap(tester, find.widgetWithText(ElevatedButton, 'Resign'));
    expect(find.text('Defeat'), findsOneWidget);

    // Review Game screen opens cleanly
    await safeTap(tester, find.text('Review Game'));
    expect(find.text('Game Review'), findsOneWidget);
    await tester.pageBack(); // -> Gameplay
    await tester.pumpAndSettle();
    await tester.pageBack(); // -> BotDetail
    await tester.pumpAndSettle();
    await tester.pageBack(); // -> Campaign
    await tester.pumpAndSettle();
    await tester.pageBack(); // -> Home
    await tester.pumpAndSettle();

    // 5. Pass & Play live test (board flip & navigation)
    await safeTap(tester, find.text('Pass & Play'));
    expect(find.byType(ChessBoardWidget), findsOneWidget);
    await safeTap(tester, find.text('Flip'));
    await tester.pageBack();
    await tester.pumpAndSettle();

    // 6. Navigate all remaining bottom tabs cleanly
    final navBar = find.byType(NavigationBar);

    await safeTap(tester, find.descendant(of: navBar, matching: find.text('Play')));
    expect(find.textContaining('Rise of Kings'), findsOneWidget);
    expect(find.textContaining('Ranked Online'), findsOneWidget);

    await safeTap(tester, find.descendant(of: navBar, matching: find.text('Armies')));
    expect(find.textContaining('Collection: 0 / 27'), findsOneWidget);
    await safeTap(tester, find.text('Sprout Slimes'));
    expect(find.text('Overview'), findsOneWidget);
    await safeTap(tester, find.text('Pieces'));
    expect(find.text('White Set (6 pieces)'), findsOneWidget);
    await safeTap(tester, find.text('Avatar'));
    expect(find.textContaining('12 avatar variants'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await safeTap(tester, find.descendant(of: navBar, matching: find.text('Social')));
    expect(find.text('Play with Friends (Private Room)'), findsOneWidget);
    await safeTap(tester, find.text('Leaderboards'));
    await safeTap(tester, find.text('Challenges'));
    await safeTap(tester, find.text('Alerts'));

    await safeTap(tester, find.descendant(of: navBar, matching: find.text('Profile')));
    expect(find.text('Progression Counters'), findsOneWidget);
    await safeTap(tester, find.byTooltip('Settings'));
    expect(find.text('USB Phone (127.0.0.1:3000)'), findsOneWidget);
    expect(find.text('Emulator (10.0.2.2:3000)'), findsOneWidget);
    // Toggle light mode and back to verify zero crashes/contrast errors
    await safeTap(tester, find.text('Dark Theme (Charcoal & Gold)'));
    await safeTap(tester, find.text('Dark Theme (Charcoal & Gold)'));
    await tester.pageBack();
    await tester.pumpAndSettle();

    // 7. Verify all 27 bots & exact registry invariant + AI legality directly on ARM64 hardware
    expect(config.bots.length, 27);
    const harness = EngineBenchmarkHarness(HybridLocalChessEngine());
    final bench = await harness.benchmarkBot(config.bots.first, [Chess.initial.fen]);
    expect(bench.legalMovesReturned, 1);

    // Confirm no Flutter rendering exception occurred anywhere
    expect(tester.takeException(), isNull);

    // Verify chess rules controller checkmate cleanly on device CPU
    final g = ChessGameController();
    expect(g.playUci('e2e4'), true);
    expect(g.playUci('e7e5'), true);
    expect(g.playUci('f1c4'), true);
    expect(g.playUci('b8c6'), true);
    expect(g.playUci('d1h5'), true);
    expect(g.playUci('g8f6'), true);
    expect(g.playUci('h5f7'), true);
    expect(g.termination, GameTermination.checkmate);
    expect(g.winner, Side.white);
  });
}
