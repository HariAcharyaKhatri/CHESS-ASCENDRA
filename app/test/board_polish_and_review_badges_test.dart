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
import 'package:chess_ascendra/shared/widgets/country_flag_widget.dart';
import 'package:chess_ascendra/shared/widgets/move_timeline_navigator.dart';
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

  testWidgets('GameplayScreen places the shared timeline below the chessboard', (tester) async {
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
    final stripY = tester.getRect(find.byType(MoveTimelineNavigator)).top;
    final boardY = tester.getRect(find.byType(ChessBoardWidget)).top;
    expect(stripY > boardY, true);
  });

  testWidgets('Online AI game keeps identity in player row without extra banners', (tester) async {
    tester.view.physicalSize = const Size(407, 904);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final boot = _makeBoot();
    final ai = <String, dynamic>{
      'id': 'qa-ai', 'displayName': 'QA Opponent', 'rating': 1010,
      'calibratedStrengthElo': 1010, 'countryCode': 'IN',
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
    expect(find.byWidgetPredicate((widget) => widget is CountryFlagWidget && widget.countryCode == 'IN'), findsWidgets);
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
    expect(find.text('Show best move'), findsNothing);
    expect(find.byTooltip('Engine lines'), findsNothing);
    expect(find.text('More lines'), findsNothing);
    // Tap an inline saved line; its board is independent of the played game.
    final line2 = find.byKey(const ValueKey('saved-line-1'));
    await tester.ensureVisible(line2);
    await tester.pumpAndSettle();
    await tester.tap(line2);
    await tester.pumpAndSettle();
    expect(boardWidget().board.pieceAt(Square.d4)?.role, Role.pawn);
    expect(boardWidget().board.pieceAt(Square.e4), isNull);
    expect(find.byKey(const ValueKey('saved-line-1')), findsOneWidget);
    await tester.tap(find.byTooltip('Next line move'));
    await tester.pumpAndSettle();
    expect(boardWidget().board.pieceAt(Square.d5)?.color, Side.black);
    await tester.tap(find.byTooltip('Return to game'));
    await tester.pumpAndSettle();
    expect(boardWidget().board.pieceAt(Square.e4)?.role, Role.pawn);
    expect(boardWidget().board.pieceAt(Square.d4), isNull);
  });

  testWidgets('Mobile review anchors board across coach text and category navigation', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boot = _makeBoot();
    final ucis = ['e2e4', 'e7e5', 'g1f3', 'b8c6'];
    final sans = ['e4', 'e5', 'Nf3', 'Nc6'];
    final qualities = [MoveQuality.brilliant, MoveQuality.mistake, MoveQuality.brilliant, MoveQuality.good];
    final analyzed = <AnalyzedMove>[];
    Position pos = Chess.initial;
    for (var i = 0; i < ucis.length; i++) {
      final next = pos.playUnchecked(pos.normalizeMove(NormalMove.fromUci(ucis[i])));
      analyzed.add(AnalyzedMove(
        ply: i + 1, san: sans[i], uci: ucis[i], fenBefore: pos.fen, fenAfter: next.fen,
        playedBy: pos.turn, evalBeforeCp: 10, evalAfterCp: i * 10,
        winPercentAfter: 50, moveAccuracy: 90, cpLoss: 3,
        quality: qualities[i],
        explanation: i.isEven ? 'Short explanation.' : List.filled(30, 'Long strategic explanation.').join(' '),
      ));
      pos = next;
    }
    final report = GameReviewReport(
      openingName: 'Opening', evalGraphCp: const [10, 0, 10, 20, 30],
      evalGraphWinPercent: const [50, 50, 50, 50, 50],
      moves: analyzed, whiteAccuracy: 90, blackAccuracy: 90,
    );
    final match = StoredMatchSummary(
      id: 'anchor-test', mode: 'Pass & Play', whiteName: 'White', blackName: 'Black',
      result: '*', terminationReason: 'Test', pgn: '1. e4 e5 2. Nf3 Nc6 *',
      finalFen: pos.fen, uciMoves: ucis, playedAt: DateTime.now(),
    );
    for (final (size, scale) in [
      (const Size(320, 568), 1.0), (const Size(390, 844), 1.0),
      (const Size(407, 904), 1.0), (const Size(390, 844), 1.35),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(ProviderScope(
        key: ValueKey((size.width, scale)),
        overrides: [bootstrapProvider.overrideWithValue(boot)],
        child: MaterialApp(theme: AscendraTheme.dark(),
          builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale)), child: child!),
          home: GameReviewScreen(match: match, precomputedReport: report),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(ChessBoardWidget)).width, lessThanOrEqualTo(250));
      final lastCount = find.byKey(const ValueKey('quality-black-checkmate'));
      await tester.ensureVisible(lastCount);
      await tester.pumpAndSettle();
      expect(lastCount.hitTestable(), findsOneWidget, reason: 'Every classification is reachable by scrolling');
      expect(tester.getRect(lastCount).bottom, lessThanOrEqualTo(tester.getRect(find.text('Start Review')).top));
      final totals = find.byKey(const ValueKey('review-quality-totals'));
      await tester.ensureVisible(totals);
      await tester.pumpAndSettle();
      expect(totals.hitTestable(), findsOneWidget);
      expect(find.descendant(of: totals, matching: find.text('2')), findsNWidgets(2));
      final headers = ['White', 'Classification', 'Black'];
      final center = tester.getCenter(find.text(headers[1]));
      expect(tester.getCenter(find.byKey(const ValueKey('quality-white-checkmate'))).dx, lessThan(center.dx));
      expect(tester.getCenter(lastCount).dx, greaterThan(center.dx));
      await tester.tap(find.text('Start Review'));
      await tester.pumpAndSettle();
      final anchor = find.byKey(const ValueKey('anchored-review-board'));
      final rect = tester.getRect(anchor);
      await tester.tap(find.byTooltip('Next'));
      await tester.pumpAndSettle();
      expect(tester.getRect(anchor), rect, reason: 'Long coach text may not move board');
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Summary'));
      await tester.pumpAndSettle();
      final whiteBrilliant = find.byKey(const ValueKey('quality-white-brilliant'));
      await tester.ensureVisible(whiteBrilliant);
      await tester.pumpAndSettle();
      await tester.tap(whiteBrilliant);
      await tester.pumpAndSettle();
      ChessBoardWidget board() => tester.widget<ChessBoardWidget>(find.byType(ChessBoardWidget));
      expect(board().board.pieceAt(Square.e4)?.role, Role.pawn);
      expect(board().board.pieceAt(Square.e5), isNull);
      await tester.tap(find.byTooltip('Next'));
      await tester.pumpAndSettle();
      expect(board().board.pieceAt(Square.f3)?.role, Role.knight);
      expect(board().board.pieceAt(Square.c6), isNull);
      expect(tester.getRect(anchor), rect);
      expect(find.textContaining('White Brilliant · 2/2'), findsOneWidget);
      expect(find.text('More lines'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });

  testWidgets('Review uses saved player color, normal counts, terminal result and stable navigation', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boot = _makeBoot();
    for (final (size, color, ucis, result, reason) in [
      (const Size(390, 844), 'black', ['f2f3', 'e7e5', 'g2g4', 'd8h4'], '0-1', 'Checkmate'),
      (const Size(320, 568), 'white', ['e2e4', 'e7e5', 'f1c4', 'b8c6', 'd1h5', 'g8f6', 'h5f7'], '1-0', 'Checkmate'),
      (const Size(390, 844), 'black', ['g1f3', 'g8f6', 'f3g1', 'f6g8', 'g1f3', 'g8f6', 'f3g1', 'f6g8'], '1/2-1/2', 'Threefold repetition'),
      (const Size(390, 844), 'white', ['e2e4', 'e7e5', 'g1f3', 'b8c6'], '1-0', 'Resignation'),
    ]) {
      tester.view.physicalSize = size;
      Position pos = Chess.initial;
      final analyzed = <AnalyzedMove>[];
      for (var i = 0; i < ucis.length; i++) {
        final (next, san) = pos.makeSan(pos.normalizeMove(NormalMove.fromUci(ucis[i])));
        analyzed.add(AnalyzedMove(
          ply: i + 1, san: san, uci: ucis[i], fenBefore: pos.fen, fenAfter: next.fen,
          playedBy: pos.turn, evalBeforeCp: 25, evalAfterCp: i == ucis.length - 1 && reason != 'Resignation' ? -2500 : 30,
          winPercentAfter: 50, moveAccuracy: 90, cpLoss: 0,
          quality: next.isCheckmate ? MoveQuality.checkmate : MoveQuality.good,
          explanation: i.isEven ? 'A short explanation.' : List.filled(40, 'Long strategic explanation.').join(' '),
          alternatives: [MoveAlternative(uci: ucis[i], san: san, evalWhiteCp: 30,
            pvUci: ucis.skip(i).take(i.isEven ? 1 : 6).toList())],
        ));
        pos = next;
      }
      final report = GameReviewReport(openingName: 'Local fixture',
        evalGraphCp: List.filled(ucis.length + 1, -2500),
        evalGraphWinPercent: List.filled(ucis.length + 1, 50.0),
        moves: analyzed, whiteAccuracy: 90, blackAccuracy: 90);
      final match = StoredMatchSummary(
        id: 'perspective-$color-$result-$reason', mode: 'Ranked Online',
        whiteName: 'Player One', blackName: 'Player Two', result: result,
        terminationReason: reason,
        pgn: '[Result "$result"]', finalFen: pos.fen,
        uciMoves: ucis, playedAt: DateTime.now(),
        historyMetadata: {'playerColor': color},
      );
      await tester.pumpWidget(ProviderScope(
        key: ValueKey(match.id), overrides: [bootstrapProvider.overrideWithValue(boot)],
        child: MaterialApp(theme: AscendraTheme.dark(),
          home: GameReviewScreen(match: match, precomputedReport: report)),
      ));
      await tester.pump(const Duration(milliseconds: 400));
      ChessBoardWidget board() => tester.widget<ChessBoardWidget>(find.byType(ChessBoardWidget));
      expect(board().flipped, color == 'black');
      await tester.tap(find.text('Start Review'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(board().lastTo, NormalMove.fromUci(ucis[color == 'black' ? 1 : 0]).to);
      final anchor = find.byKey(const ValueKey('anchored-review-board'));
      final footer = find.byKey(const ValueKey('review-sticky-nav'));
      final rect = tester.getRect(anchor);
      final footerRect = tester.getRect(footer);
      await tester.tap(find.byTooltip('Next'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getRect(anchor), rect);
      expect(tester.getRect(footer), footerRect);
      await tester.tap(find.byTooltip('End'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getRect(anchor), rect);
      expect(tester.getRect(footer), footerRect);
      final fill = tester.widget<FractionallySizedBox>(find.byKey(const ValueKey('review-eval-white-fill'))).widthFactor;
      if (reason == 'Resignation') {
        expect(find.text('+0.3'), findsOneWidget);
        expect(fill, closeTo(.515, .0001));
        expect(find.byKey(const ValueKey('saved-line-0')), findsOneWidget);
        expect(find.byKey(const ValueKey('review-terminal-result')), findsNothing);
      } else {
        expect(find.text(result == '1/2-1/2' ? '½-½' : result), findsOneWidget);
        expect(fill, result == '1-0' ? 1.0 : result == '0-1' ? 0.0 : 0.5);
        expect(find.byKey(const ValueKey('saved-line-0')), findsNothing);
        expect(find.byKey(const ValueKey('review-terminal-result')), findsOneWidget);
      }
      await tester.tap(find.byTooltip('Flip board'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(board().flipped, color != 'black');
      expect(find.byTooltip('Finish Review'), findsOneWidget);
      // The previous arrow must remain usable at the last move.
      await tester.tap(find.byTooltip('Back'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getRect(anchor), rect);
      await tester.tap(find.byTooltip('Next'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byTooltip('Finish Review'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Start Review'), findsOneWidget);
      final count = find.byKey(ValueKey(pos.isCheckmate
          ? 'quality-${pos.turn.opposite.name}-checkmate' : 'quality-black-good'));
      await tester.ensureVisible(count);
      await tester.pump(const Duration(milliseconds: 100));
      expect(count.hitTestable(), findsOneWidget);
      expect(find.descendant(of: count, matching: find.byType(Container)), findsNothing,
        reason: 'Clickable counts are plain numbers, not outlined chips.');
      await tester.tap(count);
      await tester.pump(const Duration(milliseconds: 100));
      expect(board().lastTo, NormalMove.fromUci(pos.isCheckmate ? ucis.last : ucis[1]).to);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });

}
