import 'dart:io' as io;
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/features/gameplay/gameplay_screen.dart';
import 'package:chess_ascendra/features/review/review_screen.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
import 'package:chess_ascendra/shared/widgets/move_strip_widget.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:dartchess/dartchess.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppBootstrapData _makeBoot() {
  final config = AppRegistryConfig.parseFromJsonStrings(
    registryJson: io.File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
    economyJson: io.File('assets/config/reward_economy.v1.json').readAsStringSync(),
    gatesJson: io.File('assets/config/progression_gates.v1.json').readAsStringSync(),
    manifestJson: io.File('assets/manifests/armies_manifest.json').readAsStringSync(),
  );
  return AppBootstrapData(
    config: config,
    resolver: PieceAssetResolver(availableAssets: const {}),
    database: LocalDriftDatabase(NativeDatabase.memory()),
    prefs: LocalPreferences(),
    darkMode: true,
    onboarded: true,
    autoRotate: false,
    soundEnabled: false,
    aiDepthCap: 2,
    backendUrl: 'http://127.0.0.1:3000',
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  test('MoveQuality metadata covers Brilliant, Great, Best, Excellent, Good, Book, Inaccuracy, Mistake, Blunder, Missed, Forced, Checkmate', () {
    expect(MoveQuality.brilliant.displayLabel, 'Brilliant');
    expect(MoveQuality.brilliant.badgeSymbol, '!!');
    expect(MoveQuality.great.displayLabel, 'Great');
    expect(MoveQuality.great.badgeSymbol, '!');
    expect(MoveQuality.best.displayLabel, 'Best');
    expect(MoveQuality.excellent.displayLabel, 'Excellent');
    expect(MoveQuality.good.displayLabel, 'Good');
    expect(MoveQuality.inaccuracy.displayLabel, 'Inaccuracy');
    expect(MoveQuality.mistake.displayLabel, 'Mistake');
    expect(MoveQuality.blunder.displayLabel, 'Blunder');
    expect(MoveQuality.missedOpportunity.displayLabel, 'Missed Opportunity');
    expect(MoveQuality.forced.displayLabel, 'Forced Move');
    expect(MoveQuality.book.displayLabel, 'Book');
    expect(MoveQuality.checkmate.displayLabel, 'Checkmate');

    final report = GameReviewReport(
      openingName: 'Test',
      evalGraphCp: const [0, 20, -250],
      evalGraphWinPercent: const [50, 52, 28],
      whiteAccuracy: 92,
      blackAccuracy: 45,
      moves: [
        AnalyzedMove(
          ply: 1,
          san: 'e4',
          uci: 'e2e4',
          fenBefore: Chess.initial.fen,
          fenAfter: Chess.initial.fen,
          playedBy: Side.white,
          evalAfterCp: 20,
          winPercentAfter: 52,
          moveAccuracy: 99,
          cpLoss: 0,
          quality: MoveQuality.great,
          explanation: 'Great move!',
        ),
        AnalyzedMove(
          ply: 2,
          san: 'f6',
          uci: 'f7f6',
          fenBefore: Chess.initial.fen,
          fenAfter: Chess.initial.fen,
          playedBy: Side.black,
          evalAfterCp: 250,
          winPercentAfter: 72,
          moveAccuracy: 20,
          cpLoss: 250,
          quality: MoveQuality.blunder,
          explanation: 'Blunder!',
        ),
      ],
    );
    expect(report.countFor(Side.white, MoveQuality.great), 1);
    expect(report.countFor(Side.black, MoveQuality.blunder), 1);
    expect(report.countFor(Side.white, MoveQuality.blunder), 0);
  });

  testWidgets('ChessBoardWidget externalCoordinates, smooth move animation & red check alarm', (tester) async {
    final g = ChessGameController();
    final resolver = PieceAssetResolver(availableAssets: const {});
    Widget buildBoard({bool flipped = false}) => MaterialApp(
          theme: AscendraTheme.dark(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                height: 360,
                child: ChessBoardWidget(
                  board: g.board,
                  sideToMove: g.turn,
                  resolver: resolver,
                  whiteArmyId: 'standard',
                  blackArmyId: 'standard',
                  flipped: flipped,
                  externalCoordinates: true,
                  showCoordinates: true,
                  lastFrom: g.lastMove?.from,
                  lastTo: g.lastMove?.to,
                  checkedKingSquare: g.checkedKingSquare,
                  legalDestinationsFor: g.legalDestinationsFrom,
                  isPromotionMove: g.isPromotionMove,
                  onMove: (f, t, p) => g.playSquares(f, t, promotion: p),
                ),
              ),
            ),
          ),
        );

    await tester.pumpWidget(buildBoard());
    // Rank 8 at top-left outside board when unflipped; file 'a' bottom-left.
    expect(find.text('8'), findsOneWidget);
    expect(find.text('a'), findsOneWidget);
    expect(tester.getCenter(find.text('8')).dy < tester.getCenter(find.text('1')).dy, true);

    // Flipped reverses ranks & files.
    await tester.pumpWidget(buildBoard(flipped: true));
    expect(tester.getCenter(find.text('1')).dy < tester.getCenter(find.text('8')).dy, true);

    // Move triggers smooth 220ms sliding animation without throwing.
    g.playUci('e2e4');
    await tester.pumpWidget(buildBoard());
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 220));
    expect(tester.takeException(), isNull);

    // Check triggers pulsing red alarm animation cleanly.
    g.playUci('f7f6');
    g.playUci('d1h5');
    expect(g.isCheck, true);
    await tester.pumpWidget(buildBoard());
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('GameplayScreen places TopMoveStrip above the chessboard', (tester) async {
    tester.view.physicalSize = const Size(407, 904);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final boot = _makeBoot();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(boot)],
        child: MaterialApp(
          theme: AscendraTheme.dark(),
          home: const GameplayScreen(config: GameplayConfig(mode: GameModeType.passAndPlay)),
        ),
      ),
    );
    await tester.pump();
    final stripY = tester.getRect(find.byType(TopMoveStrip)).top;
    final boardY = tester.getRect(find.byType(ChessBoardWidget)).top;
    expect(stripY < boardY, true);
  });

  testWidgets('Online AI game keeps identity in player row without extra banners', (tester) async {
    tester.view.physicalSize = const Size(407, 904);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final boot = _makeBoot();
    final ai = <String, dynamic>{
      'id': 'qa-ai', 'displayName': 'QA Opponent', 'rating': 1010,
      'calibratedStrengthElo': 1010,
    };
    await tester.pumpWidget(ProviderScope(
      overrides: [bootstrapProvider.overrideWithValue(boot)],
      child: MaterialApp(
        theme: AscendraTheme.dark(),
        home: GameplayScreen(config: GameplayConfig(
          mode: GameModeType.botPractice,
          bot: BotEntry.forOnlineAi(ai, boot.config.bots.first),
          onlineAiOpponent: ai,
          forcePracticeOnly: true,
        )),
      ),
    ));
    await tester.pump();
    expect(find.text('QA Opponent'), findsOneWidget);
    expect(find.text('AI'), findsOneWidget);
    expect(find.text('Rating 1010'), findsOneWidget);
    expect(find.text('ONLINE AI PRACTICE'), findsNothing);
    expect(find.textContaining('separate rating • no human rank'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('GameReviewScreen shows Move Classifications summary & quality badges', (tester) async {
    tester.view.physicalSize = const Size(407, 904);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final boot = _makeBoot();
    final p0 = Chess.initial;
    final p1 = p0.playUnchecked(NormalMove.fromUci('e2e4'));
    final report = GameReviewReport(
      openingName: 'King\'s Pawn Game',
      evalGraphCp: const [15, 25],
      evalGraphWinPercent: const [51.4, 52.3],
      whiteAccuracy: 98.0,
      blackAccuracy: 100.0,
      moves: [
        AnalyzedMove(
          ply: 1,
          san: 'e4',
          uci: 'e2e4',
          fenBefore: p0.fen,
          fenAfter: p1.fen,
          playedBy: Side.white,
          evalAfterCp: 25,
          winPercentAfter: 52.3,
          moveAccuracy: 98.0,
          cpLoss: 0,
          bestAlternativeUci: 'd2d4',
          bestAlternativeSan: 'd4',
          alternatives: const [
            MoveAlternative(uci: 'e2e4', san: 'e4', evalWhiteCp: 15, depth: 17, pvUci: ['e2e4', 'e7e5']),
            MoveAlternative(uci: 'd2d4', san: 'd4', evalWhiteCp: 20, depth: 16, pvUci: ['d2d4', 'd7d5']),
          ],
          quality: MoveQuality.great,
          explanation: 'Great move!',
        ),
      ],
    );
    final match = StoredMatchSummary(
      id: 'badge-1',
      mode: 'Pass & Play',
      whiteName: 'W',
      blackName: 'B',
      result: '*',
      terminationReason: 'Test',
      pgn: '1. e4 *',
      finalFen: p1.fen,
      uciMoves: const ['e2e4'],
      playedAt: DateTime.now(),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(boot)],
        child: MaterialApp(
          theme: AscendraTheme.dark(),
          home: GameReviewScreen(match: match, precomputedReport: report),
        ),
      ),
    );
    await tester.pump();

    // Summary mode opens first with Move Classifications & Start Review.
    expect(find.text('Move Classifications'), findsOneWidget);
    expect(find.text('Blunder'), findsOneWidget);
    expect(find.text('Mistake'), findsOneWidget);
    expect(find.text('Good'), findsOneWidget);
    expect(find.text('Start Review'), findsOneWidget);

    // Enter move-by-move Review mode to see paired move strip, coach bubble, & badges.
    await tester.tap(find.text('Start Review'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('review-ply-0')), findsOneWidget);
    expect(find.textContaining('! GREAT'), findsOneWidget);

    // Played position must not draw an impossible best-move arrow.
    ChessBoardWidget boardWidget() => tester.widget<ChessBoardWidget>(find.byType(ChessBoardWidget));
    expect(boardWidget().board.pieceAt(Square.e4)?.role, Role.pawn);
    expect(boardWidget().arrows, isEmpty);
    await tester.tap(find.text('Show best move'));
    await tester.pumpAndSettle();
    expect(boardWidget().board.pieceAt(Square.d4)?.role, Role.pawn);
    expect(boardWidget().board.pieceAt(Square.e4), isNull);
    await tester.tap(find.byTooltip('Return to game'));
    await tester.pumpAndSettle();
    expect(boardWidget().board.pieceAt(Square.e4)?.role, Role.pawn);

    // Open secondary saved engine line without altering the main move.
    await tester.tap(find.byTooltip('Engine lines'));
    await tester.pumpAndSettle();
    final line2 = find.textContaining('Line 2  +0.20');
    await tester.scrollUntilVisible(line2, 140, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(line2);
    await tester.pumpAndSettle();
    expect(boardWidget().board.pieceAt(Square.d4)?.role, Role.pawn);
    expect(boardWidget().board.pieceAt(Square.e4), isNull);
    await tester.tap(find.byTooltip('Next line move'));
    await tester.pumpAndSettle();
    expect(boardWidget().board.pieceAt(Square.d5)?.color, Side.black);
    await tester.tap(find.byTooltip('Return to game'));
    await tester.pumpAndSettle();
    expect(boardWidget().board.pieceAt(Square.e4)?.role, Role.pawn);
    expect(boardWidget().board.pieceAt(Square.d4), isNull);
  });
}
