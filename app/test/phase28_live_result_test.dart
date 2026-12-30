import 'package:chess_ascendra/shared/widgets/post_game_result_modal.dart';
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/features/online/online_gameplay_screen.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart' as foundation;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

PostGameResultData _result({required bool pending, required bool ai}) =>
    PostGameResultData(
      title: 'Victory',
      score: ai ? '0-1' : '1-0',
      terminationReason: 'You won by checkmate',
      matchClassification: 'Ranked · 5+0',
      whiteName: ai ? 'Bot' : 'Player',
      blackName: ai ? 'Player' : 'Friend',
      whiteIsAi: ai,
      ratingBefore: 1200,
      ratingAfter: pending ? null : 1224,
      ratingCategory: 'blitz',
      settlementPending: pending,
      xpAwarded: pending ? 0 : 75,
      totalMoves: 11,
      pgn: pending ? '' : '1. e4 e5 1-0',
    );

void main() {
  test('server result timeline and PGN worker preserve final legal history', () {
    final game = ChessGameController();
    for (final uci in ['f2f3', 'e7e5', 'g2g4', 'd8h4']) {
      expect(game.playUci(uci), isTrue);
    }
    final rebuilt = rebuildOnlineResultTimeline((
      initialFen: game.initialFen, finalFen: game.fen, moves: game.uciMoves,
    ));
    expect(rebuilt?.fen, game.fen);
    expect(rebuilt?.uciMoves, game.uciMoves);
    expect(rebuildOnlineResultTimeline((initialFen: game.initialFen,
      finalFen: game.fen, moves: ['e2e4'])), isNull);
    final summary = StoredMatchSummary(
      id: 'fixture', mode: 'Online', whiteName: 'White', blackName: 'Black',
      result: '0-1', terminationReason: 'checkmate', pgn: '',
      initialFen: game.initialFen, finalFen: game.fen,
      uciMoves: game.uciMoves, playedAt: DateTime.utc(2026, 12, 29),
    );
    final pgn = normalizeOnlineResultPgn((match: summary,
      metadata: <String, dynamic>{'outcome': '0-1', 'initialSeconds': 300, 'incrementSeconds': 0},
      side: Side.black));
    expect(pgn, contains('Qh4#'));
    expect(pgn, contains('[Result "0-1"]'));
  });


  testWidgets('phone victory keeps header and review footer fixed while settlement arrives', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final live = foundation.ValueNotifier<PostGameResultData?>(_result(pending: true, ai: false));
    addTearDown(live.dispose);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) =>
      Scaffold(body: TextButton(onPressed: () => showPostGameResultModal(
        context, data: live.value!, liveData: live, onGameReview: () {},
        onNewGame: () {}, onReturnHome: () {}, onRematch: () {},
      ), child: const Text('Show result'))),
    )));
    await tester.tap(find.text('Show result'));
    await tester.pumpAndSettle();
    final title = tester.getRect(find.text('Victory'));
    final slot = tester.getRect(find.byKey(const ValueKey('victory-review-slot')));
    expect(find.text('Current rating: 1200'), findsOneWidget);
    expect(find.text('Game Review'), findsNothing);
    live.value = _result(pending: false, ai: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('1200 → 1224'), findsNothing);
    expect(tester.getRect(find.text('Victory')), title);
    expect(tester.getRect(find.byKey(const ValueKey('victory-review-slot'))), slot);
    await tester.pumpAndSettle();
    expect(find.text('1200 → 1224'), findsOneWidget);
    expect(find.text('+75 XP'), findsOneWidget);
    expect(tester.getRect(find.byKey(const ValueKey('victory-review-slot'))), slot);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final ai in [false, true]) {
    testWidgets('Immediate ${ai ? 'AI' : 'human'} victory updates the same dialog when settled', (tester) async {
      final live = foundation.ValueNotifier<PostGameResultData?>(_result(pending: true, ai: ai));
      addTearDown(live.dispose);
      var reviewed = false;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) =>
        Scaffold(body: TextButton(onPressed: () => showPostGameResultModal(
          context, data: live.value!, liveData: live,
          onGameReview: () => reviewed = true,
          onNewGame: () {}, onReturnHome: () {}, onRematch: () {},
        ), child: const Text('Show result'))),
      )));
      await tester.tap(find.text('Show result'));
      await tester.pumpAndSettle();
      expect(find.text('Victory'), findsOneWidget);
      expect(find.text('Current rating: 1200'), findsOneWidget);
      expect(find.textContaining('Saving result'), findsOneWidget);
      expect(find.textContaining(' XP'), findsNothing);
      expect(find.text('Game Review'), findsNothing);
      live.value = _result(pending: false, ai: ai);
      await tester.pump();
      expect(find.byKey(const ValueKey('victory-result-dialog')), findsOneWidget);
      expect(find.textContaining('Saving result'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('1200 → 1224'), findsOneWidget);
      expect(find.text('+75 XP'), findsOneWidget);
      expect(find.text('+24'), findsOneWidget);
      await tester.ensureVisible(find.text('Game Review'));
      await tester.tap(find.text('Game Review'));
      await tester.pumpAndSettle();
      expect(reviewed, isTrue);
      expect(find.byKey(const ValueKey('victory-result-dialog')), findsNothing);
    });
  }
}
