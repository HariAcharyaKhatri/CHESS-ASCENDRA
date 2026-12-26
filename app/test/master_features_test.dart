import 'package:chess_ascendra/domain/ai/chess_ai_engine.dart';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:chess_ascendra/domain/analysis/review_access_policy.dart';
import 'package:chess_ascendra/domain/models/country_catalog.dart';
import 'package:chess_ascendra/domain/updates/app_update_service.dart';
import 'package:chess_ascendra/shared/widgets/post_game_result_modal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('Updater strictly allows only HTTPS downloads from expected GitHub repository hosts', () {
    expect(
      AppUpdateService.isTrustedDownloadUrl(
        'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest/download/CHESS-ASCENDRA.apk',
      ),
      true,
    );
    expect(
      AppUpdateService.isTrustedDownloadUrl(
        'http://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest/download/CHESS-ASCENDRA.apk',
      ),
      false,
    );
    expect(
      AppUpdateService.isTrustedDownloadUrl('https://evil.example/CHESS-ASCENDRA.apk'),
      false,
    );
    expect(
      AppUpdateService.isTrustedDownloadUrl('https://github.com/OtherUser/OtherRepo/releases/download/a.apk'),
      false,
    );
  });

  test('GameReviewService WDL sums to 100%, ECO matches, and performance guards <10 moves', () {
    for (final cp in [-1500, -400, -80, 0, 80, 400, 1500]) {
      final wdl = GameReviewService.computeWdlPercentages(cp);
      expect((wdl.white + wdl.draw + wdl.black).round(), 100);
      expect(wdl.white, inInclusiveRange(0, 100));
      expect(wdl.draw, inInclusiveRange(0, 100));
      expect(wdl.black, inInclusiveRange(0, 100));
    }
    expect(GameReviewService.identifyEcoCode(['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1b5']), 'C60');
    expect(GameReviewService.identifyEcoCode(['e2e4', 'c7c5']), 'B20');

    final tooShort = GameReviewService.estimatePerformance(
      accuracy: 92.0,
      acpl: 15.0,
      nonForcedMovesCount: 6,
    );
    expect(tooShort.sufficientData, false);
    expect(tooShort.rating, isNull);

    final enough = GameReviewService.estimatePerformance(
      accuracy: 88.0,
      acpl: 25.0,
      nonForcedMovesCount: 24,
      opponentRating: 1600,
    );
    expect(enough.sufficientData, true);
    expect(enough.rating, isNotNull);
    expect(enough.band, isNotNull);
  });

  test('SharedStockfishService parses real depth, seldepth, nodes, time & WDL from UCI info line', () {
    final parsed = SharedStockfishService.parseInfoLine(
      'info depth 18 seldepth 26 multipv 2 score cp 42 wdl 380 510 110 nodes 123456 time 842 pv e2e4 e7e5 g1f3',
    );
    expect(parsed, isNotNull);
    expect(parsed!.depth, 18);
    expect(parsed.selDepth, 26);
    expect(parsed.multipv, 2);
    expect(parsed.scoreCp, 42);
    expect(parsed.nodes, 123456);
    expect(parsed.timeMs, 842);
    expect(parsed.wdlPermille, (white: 380, draw: 510, black: 110));
  });

  test('ReviewAccessPolicy keeps ads disabled and Full Review free, with future ad-unavailable fallback', () {
    expect(ReviewAccessPolicy.defaults.advertisementsEnabled, false);
    expect(ReviewAccessPolicy.defaults.reviewAccessMode, ReviewAccessMode.free);
    final now = ReviewAccessPolicy.defaults.evaluate(analysisLevel: 'full');
    expect(now.allowed, true);
    expect(now.source, 'free_policy');

    const futureAdPolicy = ReviewAccessPolicy(
      advertisementsEnabled: true,
      reviewAccessMode: ReviewAccessMode.rewardedAd,
      allowFreeReviewWhenAdUnavailable: true,
    );
    final fallback = futureAdPolicy.evaluate(analysisLevel: 'full', adAvailable: false);
    expect(fallback.allowed, true);
    expect(fallback.source, 'free_fallback');
    final unlocked = futureAdPolicy.evaluate(analysisLevel: 'full', alreadyEntitled: true, adAvailable: true);
    expect(unlocked.allowed, true);
  });

  test('CountryInfo catalog includes India, Nepal & international codes with safe fallback', () {
    expect(CountryInfo.byCode('IN').flag, '🇮🇳');
    expect(CountryInfo.byCode('NP').flag, '🇳🇵');
    expect(CountryInfo.byCode('XX').code, 'UN');
  });

  testWidgets('PostGameResultModal displays AI badge, flags, PGN copy & review actions', (tester) async {
    bool reviewed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConsumerBuilder(
            onOpen: (ctx) => showPostGameResultModal(
              ctx,
              data: const PostGameResultData(
                title: 'Victory!',
                score: '1-0',
                terminationReason: 'Checkmate',
                matchClassification: 'AI Fallback',
                whiteName: 'Hari',
                blackName: 'Aarav Mehta',
                whiteFlag: '🇮🇳',
                blackFlag: '🇮🇳',
                opponentIsAi: true,
                ratingBefore: 1200,
                ratingAfter: 1218,
                openingName: 'Italian Game',
                totalMoves: 24,
                durationText: '2m 10s',
                pgn: '1. e4 e5 1-0',
              ),
              onGameReview: () => reviewed = true,
              onRematch: () {},
              onNewGame: () {},
              onReturnHome: () {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Result'));
    await tester.pumpAndSettle();

    expect(find.text('Victory!'), findsOneWidget);
    expect(find.text('AI'), findsOneWidget);
    expect(find.text('Italian Game'), findsOneWidget);
    expect(find.text('Game Review'), findsOneWidget);
    expect(find.text('Copy PGN'), findsOneWidget);

    expect(find.text('1200 → 1218'), findsOneWidget);
    await tester.ensureVisible(find.text('Game Review'));
    await tester.tap(find.text('Game Review'));
    await tester.pumpAndSettle();
    expect(reviewed, true);
  });
}

class ConsumerBuilder extends StatelessWidget {
  final void Function(BuildContext ctx) onOpen;
  const ConsumerBuilder({super.key, required this.onOpen});
  @override
  Widget build(BuildContext context) {
    return ElevatedButton(onPressed: () => onOpen(context), child: const Text('Open Result'));
  }
}
