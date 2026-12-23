import 'dart:io' as io;
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/progression/progression_engine.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/domain/services/kingdoms_pack_manifest.dart';
import 'package:chess_ascendra/features/armies/army_screens.dart';
import 'package:chess_ascendra/features/campaign/bot_picker_screen.dart';
import 'package:chess_ascendra/features/home/home_and_play_screens.dart';
import 'package:chess_ascendra/main.dart';
import 'package:chess_ascendra/shared/widgets/king_picker_widgets.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

KingdomsPackManifest _loadPack() => KingdomsPackManifest.parse(
      io.File('assets/chess/armies/kingdoms_v1/manifest.json').readAsStringSync(),
    );

AppRegistryConfig _loadConfig(KingdomsPackManifest pack) =>
    AppRegistryConfig.parseFromJsonStrings(
      registryJson: io.File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
      economyJson: io.File('assets/config/reward_economy.v1.json').readAsStringSync(),
      gatesJson: io.File('assets/config/progression_gates.v1.json').readAsStringSync(),
      manifestJson: io.File('assets/manifests/armies_manifest.json').readAsStringSync(),
      kingdomsPack: pack,
    );

AppBootstrapData _makeBoot(AppRegistryConfig config, KingdomsPackManifest pack) {
  return AppBootstrapData(
    config: config,
    resolver: PieceAssetResolver(
      availableAssets: const {},
      kingdomsPack: pack,
      atlasCache: KingdomAtlasCache(maxCachedSheets: 6),
    ),
    database: LocalDriftDatabase(NativeDatabase.memory()),
    prefs: LocalPreferences(),
    darkMode: true,
    onboarded: true,
    autoRotate: true,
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

  group('Redesign layout & zero-scroll verification', () {
    const sizes = <Size>[
      Size(320, 568),
      Size(360, 640),
      Size(360, 720),
      Size(393, 852),
      Size(407, 904),
      Size(412, 915),
      Size(430, 932),
    ];

    for (final sz in sizes) {
      testWidgets('Play hub has zero vertical scroll and last row visible at ${sz.width.toInt()}x${sz.height.toInt()}',
          (tester) async {
        final pack = _loadPack();
        final cfg = _loadConfig(pack);
        final boot = _makeBoot(cfg, pack);

        tester.view.physicalSize = sz * 2;
        tester.view.devicePixelRatio = 2.0;
        tester.view.padding = const FakeViewPadding(top: 64, bottom: 48);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.view.resetPadding();
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [bootstrapProvider.overrideWithValue(boot)],
            child: MaterialApp(
              theme: AscendraTheme.light(),
              darkTheme: AscendraTheme.dark(),
              themeMode: ThemeMode.dark,
              home: const MainShell(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final navBar = find.byType(NavigationBar);
        await tester.tap(find.descendant(of: navBar, matching: find.text('Play')));
        await tester.pumpAndSettle();

        expect(find.text('Play online'), findsOneWidget);
        expect(find.text('Play bots'), findsOneWidget);
        expect(find.text('Kingdom journey'), findsOneWidget);
        expect(find.text('Play a friend'), findsOneWidget);
        expect(find.text('Pass & Play'), findsOneWidget);
        expect(find.text('Practice'), findsOneWidget);
        expect(find.text('Puzzles & Training'), findsOneWidget);

        // No vertical SingleChildScrollView inside PlayModeScreen at 1.0x text scale!
        final playFinder = find.byType(PlayModeScreen);
        expect(find.descendant(of: playFinder, matching: find.byType(SingleChildScrollView)), findsNothing);

        // Verify the very last row is completely inside the safe body above the bottom NavigationBar
        final lastRowRect = tester.getRect(find.text('Puzzles & Training'));
        final navRect = tester.getRect(navBar);
        expect(lastRowRect.bottom <= navRect.top, true,
            reason: 'Last row bottom ${lastRowRect.bottom} overlapped nav top ${navRect.top} at $sz');
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Play hub adapts cleanly at 1.3x and 2.0x text scale and landscape', (tester) async {
      final pack = _loadPack();
      final cfg = _loadConfig(pack);
      final boot = _makeBoot(cfg, pack);

      for (final (sz, scale) in const [
        (Size(360, 640), 1.3),
        (Size(360, 640), 2.0),
        (Size(852, 393), 1.0),
      ]) {
        tester.view.physicalSize = sz * 2;
        tester.view.devicePixelRatio = 2.0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [bootstrapProvider.overrideWithValue(boot)],
            child: MaterialApp(
              theme: AscendraTheme.dark(),
              builder: (_, child) => MediaQuery(
                data: MediaQueryData(size: sz, textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: const PlayModeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Puzzles & Training'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'Exception at $sz scale $scale');
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets('BotPickerScreen shows exact 9-9-9 Elo chapters, search hides tabs, sheet preserves state',
        (tester) async {
      final pack = _loadPack();
      final cfg = _loadConfig(pack);
      final boot = _makeBoot(cfg, pack);

      final chapters = deriveEloChapters(cfg.bots);
      expect(chapters.length, 3);
      expect(chapters[0].label, '100 – 1400');
      expect(chapters[1].label, '1500 – 2300');
      expect(chapters[2].label, '2400 – 3200');
      expect(chapters[0].end - chapters[0].start, 9);
      expect(chapters[1].end - chapters[1].start, 9);
      expect(chapters[2].end - chapters[2].start, 9);

      tester.view.physicalSize = const Size(412, 915) * 2;
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [bootstrapProvider.overrideWithValue(boot)],
          child: MaterialApp(
            theme: AscendraTheme.dark(),
            home: const BotPickerScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('100 – 1400'), findsOneWidget);
      expect(find.text('Mochi'), findsOneWidget);
      expect(find.text('Brannik'), findsOneWidget);

      // Tap into Chapter 2, open Ignis sheet, dismiss, confirm page preserved!
      await tester.tap(find.text('1500 – 2300'));
      await tester.pumpAndSettle();
      expect(find.text('Ignis'), findsOneWidget);
      await tester.tap(find.text('Ignis'));
      await tester.pumpAndSettle();
      expect(find.text('Full details'), findsOneWidget);
      // Dismiss sheet
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('Ignis'), findsOneWidget);

      // Search hides Elo range tabs cleanly
      await tester.tap(find.byTooltip('Search & filter'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Aetherion');
      await tester.pumpAndSettle();
      expect(find.text('100 – 1400'), findsNothing);
      expect(
        find.descendant(of: find.byType(KingPortraitGrid), matching: find.text('Aetherion')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Online setup sheet keeps all 13 timed presets and Pass & Play includes Untimed',
        (tester) async {
      final pack = _loadPack();
      final cfg = _loadConfig(pack);
      final boot = _makeBoot(cfg, pack);

      tester.view.physicalSize = const Size(412, 915) * 2;
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [bootstrapProvider.overrideWithValue(boot)],
          child: MaterialApp(
            theme: AscendraTheme.dark(),
            home: const PlayModeScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Play online'));
      await tester.pumpAndSettle();
      for (final p in ['1+0', '1+1', '2+1', '3+0', '3+2', '5+0', '5+3', '10+0', '10+5', '15+10', '30+0', '30+20', '60+0']) {
        expect(find.widgetWithText(ChoiceChip, p), findsOneWidget, reason: 'Missing online preset $p');
      }
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pass & Play'));
      await tester.pumpAndSettle();
      expect(find.text('Untimed'), findsOneWidget);
      expect(find.text('Auto-rotate board between turns'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Kingdoms hub separates Collection (0/27 + Starlight) from Journey map', (tester) async {
      final pack = _loadPack();
      final cfg = _loadConfig(pack);
      final boot = _makeBoot(cfg, pack);

      tester.view.physicalSize = const Size(393, 852) * 2;
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [bootstrapProvider.overrideWithValue(boot)],
          child: MaterialApp(
            theme: AscendraTheme.dark(),
            home: const KingdomsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('0 / 27 owned'), findsOneWidget);
      expect(find.text('Starlight'), findsOneWidget);
      expect(find.text('Starter set'), findsOneWidget);

      await tester.tap(find.text('Journey'));
      await tester.pumpAndSettle();
      expect(find.text('0 / 27 cleared'), findsOneWidget);
      expect(find.text('1 · Mochi'), findsOneWidget);
      expect(find.text('9 · Brannik'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Light, Dark, and High-Contrast themes toggle cleanly without exceptions', (tester) async {
      final pack = _loadPack();
      final cfg = _loadConfig(pack);
      final boot = _makeBoot(cfg, pack);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [bootstrapProvider.overrideWithValue(boot)],
          child: const ChessAscendraApp(),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(tester.element(find.byType(ChessAscendraApp)));
      final notifier = container.read(appStateProvider.notifier);

      await notifier.setDarkMode(false);
      await tester.pumpAndSettle();
      notifier.setHighContrast(true);
      await tester.pumpAndSettle();
      await notifier.setDarkMode(true);
      await tester.pumpAndSettle();
      notifier.setHighContrast(false);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('Campaign jump gating, ownership independence & Veteran rule', () {
    test('first-time win sets jump; replay, practice, AP purchase, Veteran NEVER fake a jump', () {
      final pack = _loadPack();
      final cfg = _loadConfig(pack);
      final boot = _makeBoot(cfg, pack);
      final container = ProviderContainer(
        overrides: [bootstrapProvider.overrideWithValue(boot)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(appStateProvider.notifier);
      final mochi = cfg.bots[0];
      final brannik = cfg.bots[8]; // 9th bot (1400)
      final ignis = cfg.bots[9]; // 10th bot (1500)
      final zephyros = cfg.bots[10]; // 11th bot (1600, gate 10)
      final dravion = cfg.bots[18]; // 19th bot (2400)
      final aetherion = cfg.bots[26]; // 27th bot (3200)

      // Practice win -> 0 XP, 0 AP, NO jump!
      final pr = notifier.recordBotMatchResult(
        matchId: 'p1',
        bot: mochi,
        result: 'win',
        requestedPractice: true,
        terminationReason: 'Checkmate',
        pgn: '',
        finalFen: '',
        uciMoves: const [],
        whiteName: 'P',
        blackName: 'Mochi',
      );
      expect(pr.xp, 0);
      expect(pr.ap, 0);
      expect(container.read(appStateProvider).hasPendingCampaignJump, false);

      // Legitimate first-time win vs Mochi -> sets jump 1 -> 2 AND unlocks Sprout Slimes (1 win required)
      final w1 = notifier.recordBotMatchResult(
        matchId: 'w1',
        bot: mochi,
        result: 'win',
        requestedPractice: false,
        terminationReason: 'Checkmate',
        pgn: '',
        finalFen: '',
        uciMoves: const [],
        whiteName: 'P',
        blackName: 'Mochi',
      );
      expect(w1.unlockedBotName, contains('Gobbo'));
      expect(w1.unlockedArmyName, 'Sprout Slimes');
      expect(container.read(appStateProvider).pendingCampaignJumpFromOrder, 1);
      expect(container.read(appStateProvider).pendingCampaignJumpToOrder, 2);
      notifier.consumePendingCampaignJump();
      expect(container.read(appStateProvider).hasPendingCampaignJump, false);

      // Replaying Mochi -> NEVER triggers a false level jump!
      final w2 = notifier.recordBotMatchResult(
        matchId: 'w2',
        bot: mochi,
        result: 'win',
        requestedPractice: false,
        terminationReason: 'Checkmate',
        pgn: '',
        finalFen: '',
        uciMoves: const [],
        whiteName: 'P',
        blackName: 'Mochi',
      );
      expect(w2.unlockedBotName, isNull);
      expect(container.read(appStateProvider).hasPendingCampaignJump, false);

      // Chapter crossing 9 -> 10 (Brannik -> Ignis)
      notifier.recordBotMatchResult(
        matchId: 'w9',
        bot: brannik,
        result: 'win',
        requestedPractice: false,
        terminationReason: 'Checkmate',
        pgn: '',
        finalFen: '',
        uciMoves: const [],
        whiteName: 'P',
        blackName: 'Brannik',
      );
      expect(container.read(appStateProvider).pendingCampaignJumpFromOrder, 9);
      expect(container.read(appStateProvider).pendingCampaignJumpToOrder, ignis.order);
      notifier.consumePendingCampaignJump();

      // Reaching Zephyros (1600) with 0 ranked games -> gate is strictly Practice Only!
      final zGate = ProgressionEngine.evaluateGate(
        bot: zephyros,
        config: cfg,
        verifiedRankedGames: 0,
      );
      expect(zGate.isPracticeOnly, true);
      expect(zGate.remainingOnlineGames, 10);

      // Chapter crossing 18 -> 19 (Surya 2300 requires 300 ranked games; verify gate blocks at 0, advances at 300!)
      final sBlocked = notifier.recordBotMatchResult(
        matchId: 'w18_blocked',
        bot: cfg.bots[17],
        result: 'win',
        requestedPractice: false,
        terminationReason: 'Checkmate',
        pgn: '',
        finalFen: '',
        uciMoves: const [],
        whiteName: 'P',
        blackName: 'Surya',
      );
      expect(sBlocked.isPracticeOnly, true);
      expect(container.read(appStateProvider).hasPendingCampaignJump, false);

      notifier.state = container.read(appStateProvider).copyWith(
            counters: const SavedPlayerCounters(verifiedRankedGames: 300, verifiedRankedWins: 120),
          );
      notifier.recordBotMatchResult(
        matchId: 'w18',
        bot: cfg.bots[17],
        result: 'win',
        requestedPractice: false,
        terminationReason: 'Checkmate',
        pgn: '',
        finalFen: '',
        uciMoves: const [],
        whiteName: 'P',
        blackName: 'Surya',
      );
      expect(container.read(appStateProvider).pendingCampaignJumpFromOrder, 18);
      expect(container.read(appStateProvider).pendingCampaignJumpToOrder, dravion.order);
      notifier.consumePendingCampaignJump();

      // Final boss requires 3,000 ranked games for conquest (check 0 ranked -> practice only, 0 jump)
      final fBlocked = notifier.recordBotMatchResult(
        matchId: 'f_blocked',
        bot: aetherion,
        result: 'win',
        requestedPractice: false,
        terminationReason: 'Checkmate',
        pgn: '',
        finalFen: '',
        uciMoves: const [],
        whiteName: 'P',
        blackName: 'Aetherion',
      );
      expect(fBlocked.isPracticeOnly, true);
      expect(container.read(appStateProvider).hasPendingCampaignJump, false);

      // AP purchase unlocks army ONLY — never skips campaign opponents or triggers jump
      final apErr = notifier.unlockArmyWithAp(cfg.bots[1]);
      expect(apErr, isNotNull); // 0 AP insufficient, or test with sufficient check via engine
      expect(container.read(appStateProvider).hasPendingCampaignJump, false);

      // Final Veteran rule: 10,000 games + 4,000 wins (NO win-rate %)
      final vetOk = ProgressionEngine.evaluateArmyUnlock(
        bot: aetherion,
        config: cfg,
        botProgress: BotProgressState(botId: aetherion.id, unlocked: false),
        counters: const SavedPlayerCounters(verifiedRankedGames: 20000, verifiedRankedWins: 4000),
        apBalance: 0,
        owned: false,
      );
      expect(vetOk.veteranEligible, true);
      final vetFail = ProgressionEngine.evaluateArmyUnlock(
        bot: aetherion,
        config: cfg,
        botProgress: BotProgressState(botId: aetherion.id, unlocked: false),
        counters: const SavedPlayerCounters(verifiedRankedGames: 10000, verifiedRankedWins: 3999),
        apBalance: 0,
        owned: false,
      );
      expect(vetFail.veteranEligible, false);
    });
  });
}
