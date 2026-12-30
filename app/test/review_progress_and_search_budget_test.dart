import 'dart:async';
import 'dart:io' as io;
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/ai/chess_ai_engine.dart';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:chess_ascendra/domain/analysis/prepared_game_review.dart';
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/features/gameplay/gameplay_screen.dart';
import 'package:chess_ascendra/features/review/review_screen.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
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
  group('1. GameReviewScreen progressive loading & cancellation', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    });

    testWidgets('a completed Victory preview opens summary without restarting analysis', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final boot = _makeBoot();
      final container = ProviderContainer(overrides: [bootstrapProvider.overrideWithValue(boot)]);
      addTearDown(container.dispose);
      final after = Chess.initial.playUnchecked(NormalMove.fromUci('e2e4'));
      final match = StoredMatchSummary(id: 'victory-summary-first', mode: 'Pass & Play',
        whiteName: 'White', blackName: 'Black', result: '1-0',
        terminationReason: 'resign', pgn: '1. e4 1-0', initialFen: Chess.initial.fen,
        finalFen: after.fen, uciMoves: const ['e2e4'], playedAt: DateTime.utc(2026));
      final report = GameReviewReport(openingName: 'Test',
        evalGraphCp: const [0, 20], evalGraphWinPercent: const [50, 51],
        whiteAccuracy: 95, blackAccuracy: null,
        moves: [AnalyzedMove(ply: 1, san: 'e4', uci: 'e2e4',
          fenBefore: Chess.initial.fen, fenAfter: after.fen, playedBy: Side.white,
          evalAfterCp: 20, winPercentAfter: 51, cpLoss: 0,
          quality: MoveQuality.book, explanation: 'Book move')]);
      var starts = 0;
      await tester.runAsync(() async {
        final notifier = container.read(appStateProvider.notifier);
        await notifier.initialLocalHydration;
        final owner = notifier.localOwnerKey;
        final preview = PreparedGameReview.acquire(
          match: match, owner: owner, api: notifier.apiClient, database: boot.database,
          ownerCurrent: () => notifier.localOwnerKey == owner, preview: true,
          engine: ({required String initialFen, required List<String> uciMoves,
                    required bool isActiveRankedGame}) {
            starts++;
            return Stream.value(GameReviewProgress(done: 1, total: 1, report: report));
          });
        final done = Completer<void>();
        void observe() {
          if (preview.report != null && !done.isCompleted) done.complete();
        }
        preview.addListener(observe);
        observe();
        await done.future.timeout(const Duration(seconds: 5));
        preview.removeListener(observe);
        preview.release();
      });
      await tester.pumpWidget(UncontrolledProviderScope(container: container,
        child: MaterialApp(theme: AscendraTheme.dark(),
          home: GameReviewScreen(match: match, playerSide: Side.white))));
      await tester.pumpAndSettle();
      expect(find.text('REVIEW COMPLETE'), findsOneWidget);
      expect(find.text('95.0%'), findsOneWidget);
      expect(find.text('Start Review'), findsOneWidget);
      expect(find.byKey(const ValueKey('anchored-review-board')), findsNothing);
      expect(starts, 1);
      await tester.tap(find.text('Start Review'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('anchored-review-board')), findsOneWidget);
      expect(find.text('Summary'), findsOneWidget);
      await tester.tap(find.text('Summary'));
      await tester.pumpAndSettle();
      expect(find.text('REVIEW COMPLETE'), findsOneWidget);
      expect(starts, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('shows a single loading state, summary, then paired review and cancels cleanly on exit',
        (tester) async {
      tester.view.physicalSize = const Size(407, 904);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final boot = _makeBoot();
      final ctrl = StreamController<GameReviewProgress>();
      bool cancelled = false;
      int analysisStarts = 0;
      ctrl.onCancel = () => cancelled = true;

      final match = StoredMatchSummary(
        id: 'prog-1',
        mode: 'Pass & Play',
        whiteName: 'White',
        blackName: 'Black',
        result: '*',
        terminationReason: 'Test',
        pgn: '1. e4 e5 *',
        finalFen: 'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2',
        uciMoves: const ['e2e4', 'e7e5'],
        playedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [bootstrapProvider.overrideWithValue(boot)],
          child: MaterialApp(
            theme: AscendraTheme.dark(),
            home: GameReviewScreen(
              key: const ValueKey('progress-screen'),
              match: match,
              reviewStreamFactory: ({
                required String initialFen,
                required List<String> uciMoves,
                required bool isActiveRankedGame,
              }) {
                analysisStarts++;
                return ctrl.stream;
              },
            ),
          ),
        ),
      );
      await tester.pump();

      // Summary is the first screen, even while the actual report is pending.
      expect(find.byType(ChessBoardWidget), findsOneWidget);
      expect(find.text('GAME SUMMARY'), findsOneWidget);
      expect(find.text('Reviewing moves…'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Start Review'), findsOneWidget);
      expect(find.textContaining('White Accuracy:'), findsNothing);
      expect(find.textContaining('0%'), findsNothing);

      ctrl.add(const GameReviewProgress(done: 1, total: 2));
      await tester.pump();
      await tester.pump();
      expect(find.text('Reviewing moves…'), findsOneWidget);
      expect(find.textContaining('50%'), findsNothing);
      expect(find.textContaining('White Accuracy:'), findsNothing);
      await tester.tap(find.text('Start Review'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('anchored-review-board')), findsOneWidget);
      expect(find.text('Summary'), findsOneWidget);
      final anchor = tester.getRect(find.byKey(const ValueKey('anchored-review-board')));
      expect(find.textContaining('1. e4  ·  Move 1 of 1'), findsOneWidget);

      final p0 = Chess.initial;
      final p1 = p0.playUnchecked(NormalMove.fromUci('e2e4'));
      final p2 = p1.playUnchecked(NormalMove.fromUci('e7e5'));
      ctrl.add(
        GameReviewProgress(
          done: 2,
          total: 2,
          report: GameReviewReport(
            openingName: 'Open Game (1.e4 e5)',
            evalGraphCp: const [15, 25, 18],
            evalGraphWinPercent: const [51.4, 52.3, 51.7],
            whiteAccuracy: 95.0,
            blackAccuracy: 92.5,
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
                moveAccuracy: 95.0,
                cpLoss: 5,
                bestAlternativeUci: 'e2e4',
                bestAlternativeSan: 'e4',
                quality: MoveQuality.excellent,
                explanation: 'Top choice.',
              ),
              AnalyzedMove(
                ply: 2,
                san: 'e5',
                uci: 'e7e5',
                fenBefore: p1.fen,
                fenAfter: p2.fen,
                playedBy: Side.black,
                evalAfterCp: 18,
                winPercentAfter: 51.7,
                moveAccuracy: 92.5,
                cpLoss: 8,
                bestAlternativeUci: 'e7e5',
                bestAlternativeSan: 'e5',
                quality: MoveQuality.excellent,
                explanation: 'Solid reply.',
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      await tester.pump();
      expect(find.text('Reviewing moves…'), findsNothing);
      expect(find.byType(ChessBoardWidget), findsOneWidget);
      expect(tester.getRect(find.byKey(const ValueKey('anchored-review-board'))), anchor);
      expect(find.textContaining('1. e4  ·  Move 1 of 1'), findsOneWidget);
      await tester.tap(find.text('Summary'));
      await tester.pumpAndSettle();
      expect(find.text('95.0%'), findsOneWidget);
      expect(find.text('92.5%'), findsOneWidget);
      expect(find.text('Start Review'), findsOneWidget);
      await tester.tap(find.text('Start Review'));
      await tester.pumpAndSettle();
      expect(find.textContaining('1. e4  ·  Move 1 of 1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('review-ply-1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('1... e5  ·  Move 1 of 1'), findsOneWidget);
      await tester.tap(find.byTooltip('Start'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Starting position  ·  Move 0 of 1'), findsOneWidget);
      await tester.tap(find.text('Summary'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Review'));
      await tester.pumpAndSettle();
      expect(analysisStarts, 1, reason: 'Review navigation must not restart analysis');
      await ctrl.close();

      // Leaving screen cancels active stream cleanly.
      final cancelCtrl = StreamController<GameReviewProgress>();
      bool leaveCancelled = false;
      cancelCtrl.onCancel = () => leaveCancelled = true;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [bootstrapProvider.overrideWithValue(boot)],
          child: MaterialApp(
            theme: AscendraTheme.dark(),
            home: GameReviewScreen(
              key: const ValueKey('cancel-screen'),
              match: match,
              reviewStreamFactory: ({
                required String initialFen,
                required List<String> uciMoves,
                required bool isActiveRankedGame,
              }) =>
                  cancelCtrl.stream,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(leaveCancelled, true);
      expect(cancelled, true);
      unawaited(cancelCtrl.close());
    });
  });

  group('2. Depth-3 ordering & time budget', () {
    const castleMidFen = 'r3k2r/pppq1ppp/2npbn2/2b1p3/2B1P3/2NPBN2/PPPQ1PPP/R3K2R w KQkq - 0 8';

    test('preserves all legal moves (>34) incl. castling at depth 2 and in depth-3 ordering', () {
      final game = ChessGameController.fromFen(castleMidFen);
      final legalCount = game.allLegalUciMoves().length;
      expect(legalCount, greaterThan(34));

      final d2 = runBudgetedRootSearch(
        fen: castleMidFen,
        searchDepth: 2,
        useQuiescence: true,
      )!;
      expect(d2.searchedCount, legalCount);
      expect(d2.orderedUcis.contains('e1g1'), true);
      expect(d2.orderedUcis.contains('e1c1'), true);
      expect(d2.orderedUcis.contains('e1h1'), false);
      expect(d2.orderedUcis.contains('e1a1'), false);

      // Castling must NOT be scored as a +500 rook capture!
      final ks = d2.candidates.firstWhere((c) => c.uci == 'e1g1');
      expect(ks.score.abs(), lessThan(400));

      // Verify exact move ordering preserves captures, checks, castling, and quiet moves
      final pos = Chess.fromSetup(Setup.parseFen(castleMidFen));
      final raw = pos.legalMoves.entries
          .expand((e) => e.value.squares.map((to) => NormalMove(from: e.key, to: to)))
          .toList();
      final ordered = orderMovesForSearch(pos, raw);
      final orderedUcis = ordered.map((m) => ChessGameController.toStandardUci(pos, m)).toList();
      expect(ordered.length, legalCount);
      expect(orderedUcis.contains('e1g1'), true);
      expect(orderedUcis.contains('e1c1'), true);

      // Confirm exact ordering: non-capture check before castling, castling before quiet move!
      final checkPos = Chess.fromSetup(Setup.parseFen('4k3/8/8/8/8/8/8/R3K2R w KQ - 0 1'));
      final checkRaw = checkPos.legalMoves.entries
          .expand((e) => e.value.squares.map((to) => NormalMove(from: e.key, to: to)))
          .toList();
      final checkOrdered = orderMovesForSearch(checkPos, checkRaw)
          .map((m) => ChessGameController.toStandardUci(checkPos, m))
          .toList();
      final checkIdx = checkOrdered.indexOf('a1a8'); // quiet rook check (tier 1)
      final castleIdx = checkOrdered.indexOf('e1g1'); // castling (tier 2)
      final quietIdx = checkOrdered.indexOf('a1b1'); // quiet move (tier 3)
      expect(checkIdx, greaterThanOrEqualTo(0));
      expect(castleIdx, greaterThan(checkIdx));
      expect(quietIdx, greaterThan(castleIdx));
    });

    test('stops cleanly when depth-3 budget is exceeded and never returns an unsearched move', () {
      final game = ChessGameController.fromFen(castleMidFen);
      final legalSet = game.allLegalUciMoves().toSet();
      expect(legalSet.length, greaterThan(34));

      final res = runBudgetedRootSearch(
        fen: castleMidFen,
        searchDepth: 3,
        useQuiescence: true,
        timeBudgetMs: 1, // Force early budget hit on >34-move middlegame
      )!;
      expect(res.budgetHit, true);
      expect(res.searchedCount, greaterThanOrEqualTo(1));
      expect(res.searchedCount, lessThan(res.totalMoves));
      expect(res.searchedUcis.contains(res.uci), true);
      expect(legalSet.contains(res.uci), true);
      expect(res.orderedUcis.contains('e1g1'), true);
      expect(res.orderedUcis.contains('e1c1'), true);
    });
  });

  group('3. Bot draw-offer real-decision text', () {
    test('reports exact move number when too early and exact White/Black eval cp otherwise', () {
      expect(formatBotDrawDeclineReason(fullmoves: 6, whiteEvalCp: 0), 'Too early to draw (move 6)');
      expect(
        formatBotDrawDeclineReason(fullmoves: 15, whiteEvalCp: 120),
        'Bot evaluated the position at +120 for White',
      );
      expect(
        formatBotDrawDeclineReason(fullmoves: 15, whiteEvalCp: -120),
        'Bot evaluated the position at +120 for Black',
      );
      expect(
        formatBotDrawDeclineReason(fullmoves: 10, whiteEvalCp: 90),
        isNot(contains('unequal/opening position')),
      );
    });
  });
}
