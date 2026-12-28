import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/shared/widgets/overall_rating_card.dart';
import 'package:chess_ascendra/shared/widgets/post_game_result_modal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> openResult(WidgetTester tester, PostGameResultData data, {
  VoidCallback? onRematch,
  VoidCallback? onViewOpponentProfile,
  bool opponentIsWhite = false,
}) async {
  tester.view.physicalSize = const Size(360, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(
    theme: AscendraTheme.fromPaletteId(AscendraThemeId.obsidianEmerald),
    home: Scaffold(body: Builder(builder: (context) => TextButton(
      onPressed: () => showPostGameResultModal(context,
        data: data, onGameReview: () {}, onNewGame: () {}, onReturnHome: () {},
        onContinue: data.isCampaign ? () {} : null,
        onRematch: onRematch,
        onViewOpponentProfile: onViewOpponentProfile,
        opponentIsWhite: opponentIsWhite),
      child: const Text('Result'),
    ))),
  ));
  await tester.tap(find.text('Result'));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('Mochi victory shows confirmed rewards and no Elo section or fixed labels', (tester) async {
    await openResult(tester, const PostGameResultData(
      title: 'Victory', score: '1-0', terminationReason: 'Checkmate', matchClassification: 'Kingdom',
      whiteName: 'Hari', blackName: 'Mochi', blackIsAi: true, isCampaign: true, isVictory: true,
      xpAwarded: 80, apAwarded: 30, unlockedArmyName: 'Sprout Slimes',
      totalMoves: 22, pgn: '1. e4 e5', reducedMotion: true,
    ));
    expect(find.text('+80 XP'), findsOneWidget);
    expect(find.text('+30 AP'), findsOneWidget);
    expect(find.text('Sprout Slimes'), findsOneWidget);
    expect(find.text('OVERALL ELO'), findsNothing);
    expect(find.textContaining('Fixed'), findsNothing);
    expect(find.text('Continue'), findsOneWidget);
  });

  testWidgets('Defeat in casual shows no zero rewards and uses compact layout', (tester) async {
    await openResult(tester, const PostGameResultData(
      title: 'Defeat', score: '0-1', terminationReason: 'Resignation', matchClassification: 'Casual',
      whiteName: 'Hari', blackName: 'Player', isVictory: false,
      totalMoves: 15, pgn: '1. e4 e5', reducedMotion: true,
    ));
    expect(find.text('Defeat'), findsOneWidget);
    expect(find.text('OVERALL ELO'), findsNothing);
    expect(find.text('+0 AP'), findsNothing);
    expect(find.text('+0 XP'), findsNothing);
  });

  testWidgets('Rated AI loss shows authoritative one overall transition; opponent badge stays', (tester) async {
    await openResult(tester, const PostGameResultData(
      title: 'Defeat', score: '0-1', terminationReason: 'Checkmate', matchClassification: 'Ranked',
      whiteName: 'Hari', blackName: 'Aarav', blackIsAi: true, isVictory: false,
      ratingBefore: 1256, ratingAfter: 1240, totalMoves: 24, pgn: '1. e4 e5',
      reducedMotion: true,
    ));
    expect(find.text('1256 → 1240'), findsOneWidget);
    expect(find.text('−16'), findsOneWidget);
    expect(find.text('AI'), findsOneWidget);
    expect(find.textContaining('AI Competitive'), findsNothing);
  });

  testWidgets('Draw with neutral Elo shows unchanged, never +0 rating', (tester) async {
    await openResult(tester, const PostGameResultData(
      title: 'Draw', score: '1/2-1/2', terminationReason: 'Draw by repetition', matchClassification: 'Ranked',
      whiteName: 'A', blackName: 'B', isDraw: true,
      ratingBefore: 1200, ratingAfter: 1200, totalMoves: 20, pgn: '1. e4 e5', reducedMotion: true,
    ));
    expect(find.text('½ – ½'), findsOneWidget);
    expect(find.text('Unchanged'), findsOneWidget);
    expect(find.text('+0'), findsNothing);
  });

  testWidgets('Aborted result ignores awards and ratings', (tester) async {
    await openResult(tester, const PostGameResultData(
      title: 'Aborted', score: '*', terminationReason: 'Game aborted before play began', matchClassification: 'Ranked',
      whiteName: 'A', blackName: 'B', isAbort: true,
      ratingBefore: 1200, ratingAfter: 1210, xpAwarded: 20, totalMoves: 0, pgn: '', reducedMotion: true,
    ));
    expect(find.text('Aborted'), findsOneWidget);
    expect(find.text('OVERALL ELO'), findsNothing);
    expect(find.text('+20 XP'), findsNothing);
    expect(find.text('Game Review'), findsNothing);
  });

  for (final isWhite in [true, false]) {
    testWidgets('Only opponent identity opens profile and rematch remains available (white: $isWhite)', (tester) async {
      var opened = 0;
      var rematched = 0;
      final data = PostGameResultData(
        title: isWhite ? 'Victory' : 'Defeat', score: '0-1',
        terminationReason: 'Checkmate', matchClassification: 'Ranked',
        whiteName: 'White Player', blackName: 'Black Player',
        isVictory: isWhite, totalMoves: 10, pgn: '1. e4 e5', reducedMotion: true,
      );
      await openResult(tester, data, opponentIsWhite: isWhite,
        onViewOpponentProfile: () => opened++,
        onRematch: () => rematched++);
      expect(find.text('Opponent profile'), findsNothing);
      expect(find.text('Opponent'), findsNothing);
      expect(find.text('Rematch'), findsOneWidget);
      final own = find.text(isWhite ? 'Black Player' : 'White Player');
      await tester.tap(own);
      await tester.pumpAndSettle();
      expect(opened, 0);
      final opponent = find.text(isWhite ? 'White Player' : 'Black Player');
      await tester.tap(opponent);
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(rematched, 0);
      await tester.tap(find.text('Result'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Rematch'));
      await tester.tap(find.text('Rematch'));
      await tester.pumpAndSettle();
      expect(rematched, 1);
    });
  }

  testWidgets('Overall profile card never invents an unknown rating', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: OverallRatingCard(rating: null))));
    expect(find.text('—'), findsOneWidget);
    expect(find.text('1200'), findsNothing);
    expect(find.text('Overall Elo · All ranked time controls'), findsOneWidget);
  });
}
