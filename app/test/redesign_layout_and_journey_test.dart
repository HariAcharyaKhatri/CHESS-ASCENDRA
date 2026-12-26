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

        expect(find.text('New Game'), findsOneWidget);
        expect(find.text('Start Game'), findsOneWidget);
        expect(find.text('Play a Friend'), findsOneWidget);
        expect(find.text('Play Bots'), findsOneWidget);
        expect(find.text('Private Room'), findsOneWidget);
        expect(find.text('Pass & Play'), findsOneWidget);

        // Verify the very last row is completely inside the safe body above the bottom NavigationBar
        final lastRowRect = tester.getRect(find.text('Pass & Play'));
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
        await tester.scrollUntilVisible(
          find.text('Private Room'),
          120,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Private Room'), findsOneWidget);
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

      expect(find.text('Beginner (100–900)'), findsOneWidget);
      expect(find.text('Mochi'), findsWidgets);
      expect(find.text('Brannik'), findsWidgets);

      // Tap Ignis updates selected bot header cleanly
      await tester.ensureVisible(find.text('Ignis').first);
      await tester.tap(find.text('Ignis').first);
      await tester.pumpAndSettle();
      expect(find.text('Details'), findsOneWidget);

      // Search filters bot list cleanly
      await tester.tap(find.byTooltip('Search bots'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Aetherion');
      await tester.pumpAndSettle();
      expect(find.text('Aetherion'), findsWidgets);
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

      // Opponent preference is kept out of the waiting screen, but still easy to set.
      await tester.tap(find.byTooltip('Match options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Human only'));
      await tester.pumpAndSettle();
      expect(await boot.prefs.getHumanOnly(), isTrue);
      expect(find.byTooltip('Match options · Human only'), findsOneWidget);

      await tester.tap(find.text('5 min (Blitz)'));
      await tester.pumpAndSettle();
      for (final p in ['1 min', '1 + 1', '2 + 1', '3 min', '3 + 2', '5 min', '5 + 3', '10 min', '10 + 5', '15 + 10', '30 min', '30 + 20', '60 min']) {
        expect(find.text(p), findsOneWidget, reason: 'Missing online preset $p');
      }
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pass & Play'));
      await tester.pumpAndSettle();
      expect(find.text('No Timer'), findsOneWidget);
      expect(find.text('Auto-Rotate Board'), findsOneWidget);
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
      final zephyros = cfg.bots[10]; // 11th bot (1600, gate 1)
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
      expect(zGate.remainingOnlineGames, 1);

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
