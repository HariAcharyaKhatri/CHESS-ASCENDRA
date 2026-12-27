import 'dart:io' as io;
import 'dart:ui' as ui;

import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/network/realtime_coordinator.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/domain/services/kingdoms_pack_manifest.dart';
import 'package:chess_ascendra/shared/widgets/ascendra_logo.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
import 'package:chess_ascendra/shared/widgets/piece_asset_widget.dart';
import 'package:chess_ascendra/shared/widgets/overall_rating_card.dart';
import 'package:chess_ascendra/shared/widgets/post_game_result_modal.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

PieceAssetResolver _canonicalKingdomResolver() => PieceAssetResolver(
  availableAssets: {
    for (final file in io.Directory(
      'assets/chess/armies/kingdoms_v1',
    ).listSync(recursive: true))
      if (file is io.File) file.path.replaceAll(r'\', '/'),
  },
  kingdomsPack: KingdomsPackManifest.parse(
    io.File('assets/chess/armies/kingdoms_v1/manifest.json').readAsStringSync(),
  ),
);

PostGameResultData _campaignFixture({
  bool unlocked = true,
  String name = 'Fang',
  String armyId = 'wolf_pack',
  int elo = 800,
  String? earnedArmyName,
}) => PostGameResultData(
  title: 'Victory',
  score: '1-0',
  terminationReason: 'You won by checkmate',
  matchClassification: 'Campaign Conquest',
  whiteName: 'AscendraPlayer',
  blackName: 'Piko',
  whiteCountryCode: 'IN',
  whiteAvatar: const Center(
    child: Icon(Icons.person_rounded, color: Color(0xFFDCF5E8), size: 34),
  ),
  blackAvatar: const Image(
    image: AssetImage(
      'assets/chess/armies/kingdoms_v1/avatars/mushroom_folk.png',
    ),
    fit: BoxFit.cover,
  ),
  blackIsAi: true,
  blackRatingText: '500 Elo',
  isCampaign: true,
  isVictory: true,
  reducedMotion: true,
  xpAwarded: 89,
  apAwarded: 38,
  totalMoves: 22,
  openingName: "King's Pawn Game",
  pgn: '1. e4 e5 1-0',
  unlockedArmyName: earnedArmyName,
  unlockedOpponentName: unlocked ? name : null,
  unlockedOpponentRating: unlocked ? elo : null,
  unlockArtwork: unlocked
      ? PieceAssetWidget(
          resolver: _canonicalKingdomResolver(),
          armyId: armyId,
          color: Side.black,
          role: Role.king,
          size: 88,
        )
      : null,
);

Future<void> _open(
  WidgetTester tester,
  PostGameResultData data, {
  Size physicalSize = const Size(720, 1280),
  GlobalKey? boundary,
  VoidCallback? onContinue,
  VoidCallback? onReview,
  VoidCallback? onRematch,
  VoidCallback? onHome,
}) async {
  final artwork = data.unlockArtwork;
  if (artwork is PieceAssetWidget) {
    final resolved = artwork.resolver.resolve(
      armyId: artwork.armyId,
      color: PieceAssetWidget.mapSide(artwork.color),
      type: PieceAssetWidget.mapRole(artwork.role),
    );
    if (resolved.isAtlasSheet) {
      final decoded = await tester.runAsync(
        () => artwork.resolver.atlasCache.load(resolved.assetPath),
      );
      expect(decoded, isNotNull);
    }
  }
  tester.view.physicalSize = physicalSize;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final resolver = PieceAssetResolver(
    availableAssets: {
      for (final file in io.Directory(
        'assets/chess/standard',
      ).listSync(recursive: true))
        if (file is io.File) file.path.replaceAll(r'\', '/'),
    },
  );
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AscendraTheme.fromPaletteId(AscendraThemeId.obsidianEmerald),
        home: Scaffold(
          appBar: AppBar(title: const Text('Piko · 500')),
          body: Builder(
            builder: (context) => Column(
              children: [
                const SizedBox(height: 10),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      CircleAvatar(child: Icon(Icons.smart_toy_outlined)),
                      SizedBox(width: 8),
                      Text('Piko'),
                      Spacer(),
                      Text('CONQUEST'),
                    ],
                  ),
                ),
                const Spacer(),
                AspectRatio(
                  aspectRatio: 1,
                  child: ChessBoardWidget(
                    board: Chess.initial.board,
                    sideToMove: Side.white,
                    resolver: resolver,
                    whiteArmyId: 'standard',
                    blackArmyId: 'standard',
                    legalDestinationsFor: (_) => const {},
                    isPromotionMove: (_, _) => false,
                    interactive: false,
                    reducedMotion: true,
                  ),
                ),
                const Spacer(),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      CircleAvatar(child: Icon(Icons.person)),
                      SizedBox(width: 8),
                      Text('AscendraPlayer'),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => showPostGameResultModal(
                    context,
                    data: data,
                    onGameReview: onReview ?? () {},
                    onNewGame: () {},
                    onReturnHome: onHome ?? () {},
                    onRematch: onRematch ?? () {},
                    onContinue: data.isCampaign ? onContinue ?? () {} : null,
                    continueLabel: data.unlockedOpponentName != null
                        ? 'Next Opponent'
                        : 'Kingdom Map',
                    skipAnimation: true,
                  ),
                  child: const Text('Result'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Result'));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void _expectOfficialKing(WidgetTester tester, String armyId) {
  final banner = find.byKey(const ValueKey('kingdom-unlock-portrait'));
  expect(banner, findsOneWidget);
  expect(tester.getSize(banner), const Size(76, 76));
  final king = find.descendant(
    of: banner,
    matching: find.byType(PieceAssetWidget),
  );
  expect(king, findsOneWidget);
  expect(
    find.descendant(of: banner, matching: find.byType(KingAvatarWidget)),
    findsNothing,
  );
  final widget = tester.widget<PieceAssetWidget>(king);
  expect(widget.armyId, armyId);
  expect(widget.role, Role.king);
  expect(widget.color, Side.black);
  final piece = widget.resolver.resolve(
    armyId: armyId,
    color: ChessPieceColor.black,
    type: ChessPieceType.king,
  );
  expect(piece.isFallback, isFalse);
  expect(piece.isAtlasSheet, isTrue);
  expect(piece.sourceRect, widget.resolver.kingdomsPack!.frames['bK']);
  expect(
    piece.assetPath,
    widget.resolver.kingdomsPack!.entryForArmy(armyId)!.sheetAsset,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Widget tests otherwise use the artificial Ahem font, which has much wider
  // glyphs than our shipped UI fonts. Load the same fonts whether or not a
  // screenshot is being captured so compact-layout assertions match CI.
  setUpAll(() async {
    for (final entry in {
      'Fraunces': 'assets/fonts/Fraunces-Variable.ttf',
      'DMSans': 'assets/fonts/DMSans-Variable.ttf',
      'MaterialIcons': 'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
    }.entries) {
      final file = io.File(entry.value);
      if (entry.key == 'MaterialIcons' && !file.existsSync()) continue;
      final loader = FontLoader(entry.key)
        ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      await loader.load();
    }
  });

  test(
    'category clock labels use the server estimate and authoritative override',
    () {
      expect(classifyCompetitiveTimeControl(120, 1), TimeCategory.bullet);
      expect(classifyCompetitiveTimeControl(120, 2), TimeCategory.blitz);
      expect(classifyCompetitiveTimeControl(300, 10), TimeCategory.rapid);
      expect(classifyCompetitiveTimeControl(1800, 20), TimeCategory.rapid);
      expect(classifyCompetitiveTimeControl(1800, 45), TimeCategory.classical);
      expect(classifyCompetitiveTimeControl(0, 0), TimeCategory.untimed);
      expect(
        classifyCompetitiveTimeControl(1800, 0, serverCategory: 'classical'),
        TimeCategory.classical,
      );
    },
  );

  test(
    'ranked incoming challenge is explicitly distinguished from legacy casual',
    () {
      final raw = {
        'id': 'fixture-1',
        'challengerId': 'fixture-user',
        'expiresAt': DateTime.now()
            .add(const Duration(minutes: 1))
            .toIso8601String(),
      };
      expect(
        IncomingChallenge.tryParse({...raw, 'mode': 'ranked'})!.ranked,
        isTrue,
      );
      expect(
        IncomingChallenge.tryParse({...raw, 'mode': 'casual'})!.ranked,
        isFalse,
      );
      expect(
        IncomingChallenge.tryParse({...raw, 'mode': 'friend_online'})!.ranked,
        isFalse,
      );
    },
  );

  testWidgets(
    'Victory renders real rewards and the existing official Fang king piece',
    (tester) async {
      final captureDir = io.Platform.environment['ASC_VICTORY_CAPTURE_DIR'];
      final boundary = GlobalKey();
      var next = false;
      await _open(
        tester,
        _campaignFixture(),
        physicalSize: const Size(691, 1536),
        boundary: boundary,
        onContinue: () => next = true,
      );
      _expectOfficialKing(tester, 'wolf_pack');
      final emblem = find.byKey(const ValueKey('victory-emblem'));
      expect(emblem, findsOneWidget);
      expect(tester.getSize(emblem), const Size(76, 48));
      final dialog = find.byKey(const ValueKey('victory-result-dialog'));
      final illustration = find.descendant(
        of: dialog,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Image &&
              widget.image is AssetImage &&
              (widget.image as AssetImage).assetName.startsWith(
                'assets/results/',
              ),
        ),
      );
      expect(illustration, findsNothing);
      expect(find.text('NEXT OPPONENT UNLOCKED'), findsOneWidget);
      expect(find.text('ARMY UNLOCKED'), findsNothing);
      expect(find.text('KINGDOM UNLOCKED'), findsNothing);
      expect(find.text('Fang'), findsOneWidget);
      expect(find.text('800 Elo'), findsOneWidget);
      expect(find.text('+89 XP'), findsOneWidget);
      expect(find.text('+38 AP'), findsOneWidget);
      expect(find.text('OVERALL ELO'), findsNothing);
      expect(find.text('Next Opponent'), findsOneWidget);
      for (final text in ['Game Review', 'Rematch', 'Home', 'Copy PGN']) {
        expect(find.text(text), findsOneWidget);
      }
      if (captureDir != null) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 550));
        });
        await tester.pumpAndSettle();
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          io.Directory(captureDir).createSync(recursive: true);
          io.File('$captureDir/Phase13-Victory-Mobile-691x1536.png')
              .writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.ensureVisible(find.text('Next Opponent'));
      await tester.tap(find.text('Next Opponent'));
      await tester.pumpAndSettle();
      expect(next, isTrue);
      expect(find.byKey(const ValueKey('victory-result-dialog')), findsNothing);
    },
  );

  for (final (name, army, elo) in [
    ('Gobbo', 'goblin_band', 400),
    ('Aetherion', 'celestial_court', 3200),
  ]) {
    testWidgets('Victory uses existing canonical $name king piece', (
      tester,
    ) async {
      await _open(tester, _campaignFixture(name: name, armyId: army, elo: elo));
      _expectOfficialKing(tester, army);
      expect(find.text(name), findsOneWidget);
      expect(find.text('$elo Elo'), findsOneWidget);
    });
  }

  testWidgets('Army-only unlock is named separately from a new opponent', (
    tester,
  ) async {
    await _open(
      tester,
      _campaignFixture(unlocked: false, earnedArmyName: 'Mushroom Folk'),
    );
    expect(find.text('ARMY UNLOCKED'), findsOneWidget);
    expect(find.text('Mushroom Folk'), findsOneWidget);
    expect(find.text('NEXT OPPONENT UNLOCKED'), findsNothing);
  });

  testWidgets('New opponent and earned army are both explicitly labelled', (
    tester,
  ) async {
    await _open(tester, _campaignFixture(earnedArmyName: 'Mushroom Folk'));
    expect(find.text('NEXT OPPONENT UNLOCKED'), findsOneWidget);
    expect(find.text('Fang'), findsOneWidget);
    expect(
      find.text('ARMY UNLOCKED · Mushroom Folk', findRichText: true),
      findsOneWidget,
    );
    _expectOfficialKing(tester, 'wolf_pack');
  });

  testWidgets(
    'Victory with no new unlock omits the banner; compact handset remains usable',
    (tester) async {
      var home = false;
      await _open(
        tester,
        _campaignFixture(unlocked: false),
        physicalSize: const Size(640, 1136),
        onHome: () => home = true,
      );
      expect(
        find.byKey(const ValueKey('kingdom-unlock-portrait')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('kingdom-unlock-banner')), findsNothing);
      expect(find.text('NEXT OPPONENT UNLOCKED'), findsNothing);
      expect(find.text('ARMY UNLOCKED'), findsNothing);
      expect(find.text('Kingdom Map'), findsOneWidget);
      await tester.ensureVisible(find.text('Home'));
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(home, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Small phone shows the complete campaign result without scrolling',
    (tester) async {
      await _open(
        tester,
        _campaignFixture(),
        physicalSize: const Size(640, 1136),
      );
      final dialog = tester.getRect(
        find.byKey(const ValueKey('victory-result-dialog')),
      );
      final footer = tester.getRect(find.text('Copy PGN'));
      expect(footer.bottom, lessThanOrEqualTo(dialog.bottom));
      expect(
        tester.getRect(find.text('Next Opponent')).bottom,
        lessThan(footer.top),
      );
      _expectOfficialKing(tester, 'wolf_pack');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Large accessibility text allows safe scrolling to the result actions',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      var home = false;
      await _open(
        tester,
        _campaignFixture(),
        physicalSize: const Size(640, 1136),
        onHome: () => home = true,
      );
      await tester.ensureVisible(find.text('Home'));
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(home, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Black win in rated Blitz keeps category and actual Elo; no fake campaign awards',
    (tester) async {
      var review = false;
      await _open(
        tester,
        const PostGameResultData(
          title: 'Victory',
          score: '0-1',
          terminationReason: 'You won by checkmate',
          matchClassification: 'Ranked · 3+2',
          whiteName: 'Opponent',
          blackName: 'Player',
          whiteIsAi: true,
          ratingBefore: 1450,
          ratingAfter: 1464,
          ratingCategory: 'blitz',
          totalMoves: 38,
          pgn: '1. e4 e5 0-1',
          isVictory: true,
          reducedMotion: true,
        ),
        onReview: () => review = true,
      );
      expect(find.text('BLITZ ELO'), findsOneWidget);
      expect(find.text('1450 → 1464'), findsOneWidget);
      expect(find.text('+14'), findsOneWidget);
      expect(find.text('OVERALL ELO'), findsNothing);
      expect(find.textContaining(' XP'), findsNothing);
      expect(find.byKey(const ValueKey('kingdom-unlock-banner')), findsNothing);
      await tester.ensureVisible(find.text('Game Review'));
      await tester.tap(find.text('Game Review'));
      await tester.pumpAndSettle();
      expect(review, isTrue);
    },
  );

  testWidgets(
    'Compact mobile rating card labels only the displayed Rapid category',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: OverallRatingCard(rating: 1350, category: 'Rapid'),
          ),
        ),
      );
      expect(find.text('Rapid Elo · Ranked Human & AI'), findsOneWidget);
      expect(find.textContaining('Overall Elo'), findsNothing);
      expect(find.text('1350'), findsOneWidget);
    },
  );
}
