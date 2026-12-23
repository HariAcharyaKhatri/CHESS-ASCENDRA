import 'dart:convert';
import 'dart:io';
import 'package:chess_ascendra/core/audio/sound_haptics_service.dart';
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/features/armies/army_screens.dart';
import 'package:chess_ascendra/features/gameplay/gameplay_screen.dart';
import 'package:chess_ascendra/main.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:dartchess/dartchess.dart';
import 'package:drift/native.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

int _ptr = 900;

void _logMetric(String tag, Map<String, Object?> data) {
  debugPrint('PERF_METRIC:$tag:${jsonEncode(data)}');
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Extended memory, cache eviction, board, game, sound & lifecycle stress test',
      (tester) async {
    final config = await AppRegistryConfig.loadFromAssets();
    final pack = config.kingdomsPack!;
    final resolver = await PieceAssetResolver.fromFlutterAssetManifest(
      kingdomsPack: pack,
      developmentPlaceholderMode: false,
    );
    final cache = resolver.atlasCache;
    final imgCache = PaintingBinding.instance.imageCache;

    // Frame timing collector
    final buildTimesMs = <double>[];
    final rasterTimesMs = <double>[];
    void onFrameTimings(List<FrameTiming> timings) {
      for (final t in timings) {
        buildTimesMs.add(t.buildDuration.inMicroseconds / 1000.0);
        rasterTimesMs.add(t.rasterDuration.inMicroseconds / 1000.0);
      }
    }

    SchedulerBinding.instance.addTimingsCallback(onFrameTimings);
    addTearDown(() => SchedulerBinding.instance.removeTimingsCallback(onFrameTimings));

    final boot = AppBootstrapData(
      config: config,
      resolver: resolver,
      database: LocalDriftDatabase(NativeDatabase.memory()),
      prefs: LocalPreferences(),
      darkMode: true,
      onboarded: true,
      autoRotate: true,
      soundEnabled: true,
      aiDepthCap: 2,
      backendUrl: 'http://127.0.0.1:3000',
    );
    final navKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(boot)],
        child: MaterialApp(
          navigatorKey: navKey,
          debugShowCheckedModeBanner: false,
          themeMode: ThemeMode.dark,
          darkTheme: AscendraTheme.dark(),
          home: const MainShell(),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 600));

    final rssStart = ProcessInfo.currentRss;
    _logMetric('baseline', {
      'rssBytes': rssStart,
      'imageCacheBytes': imgCache.currentSizeBytes,
      'imageCacheCount': imgCache.currentSize,
      'atlasCachedSheets': cache.cachedSheetCount,
      'atlasMaxSheets': cache.maxCachedSheets,
      'atlasTotalRefs': cache.totalRefCount,
      'brokenAssets': cache.brokenAssetCount,
    });

    // 1. Open ALL 27 Army previews sequentially (Pieces tab decodes each WebP sheet!)
    int peakCachedSheets = cache.cachedSheetCount;
    int peakRssBytes = rssStart;
    final seenArmies = <String>[];

    for (final bot in config.bots) {
      seenArmies.add(bot.armyId);
      navKey.currentState!.push(MaterialPageRoute(builder: (_) => ArmyDetailScreen(bot: bot)));
      await tester.pumpAndSettle(const Duration(milliseconds: 220));
      await tester.tap(find.text('Pieces'), pointer: _ptr++);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));

      if (cache.cachedSheetCount > peakCachedSheets) {
        peakCachedSheets = cache.cachedSheetCount;
      }
      final rssNow = ProcessInfo.currentRss;
      if (rssNow > peakRssBytes) peakRssBytes = rssNow;

      expect(
        cache.cachedSheetCount <= cache.maxCachedSheets,
        true,
        reason: 'LRU bound exceeded at ${bot.armyId}: ${cache.cachedSheetCount} > ${cache.maxCachedSheets}',
      );
      expect(tester.takeException(), isNull, reason: 'Exception at army ${bot.armyId}');

      navKey.currentState!.pop();
      await tester.pumpAndSettle(const Duration(milliseconds: 120));
    }

    // Wait briefly for any in-flight decodes to finish releasing cleanly
    await tester.pump(const Duration(milliseconds: 400));
    _logMetric('after_27_armies', {
      'armiesVisited': seenArmies.length,
      'rssBytes': ProcessInfo.currentRss,
      'peakRssBytes': peakRssBytes,
      'imageCacheBytes': imgCache.currentSizeBytes,
      'imageCacheCount': imgCache.currentSize,
      'atlasCachedSheets': cache.cachedSheetCount,
      'peakCachedSheets': peakCachedSheets,
      'atlasTotalRefs': cache.totalRefCount,
      'cachedSheetKeys': cache.cachedSheetKeys,
      'brokenAssets': cache.brokenAssetCount,
    });

    // Zero leaked sheet references after all 27 ArmyDetailScreens popped!
    expect(cache.totalRefCount, 0, reason: 'Leaked atlas sheet references after closing all 27 previews');
    expect(cache.brokenAssetCount, 0, reason: 'Unexpected broken assets');
    expect(peakCachedSheets <= cache.maxCachedSheets, true);

    // 2. Switch between multiple themed boards + Starlight + Classic
    final boardBots = [
      config.bots.first, // Mochi 100
      config.botByArmyId('desert_jackals')!, // Sahir 1300
      config.botByArmyId('thunder_lions')!, // Vajrak 2500
      config.bots.last, // Aetherion 3200
    ];
    for (final bot in boardBots) {
      navKey.currentState!.push(
        MaterialPageRoute(
          builder: (_) => GameplayScreen(
            config: GameplayConfig(
              mode: GameModeType.botCampaign,
              bot: bot,
              playerSide: Side.white,
              forcePracticeOnly: true,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle(const Duration(milliseconds: 250));
      expect(find.byType(ChessBoardWidget), findsOneWidget);
      await tester.tap(find.text('Flip'), pointer: _ptr++);
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull, reason: 'Board switch exception at ${bot.armyId}');
      navKey.currentState!.pop();
      await tester.pumpAndSettle(const Duration(milliseconds: 150));
    }
    _logMetric('after_board_switches', {
      'rssBytes': ProcessInfo.currentRss,
      'atlasCachedSheets': cache.cachedSheetCount,
      'atlasTotalRefs': cache.totalRefCount,
      'imageCacheBytes': imgCache.currentSizeBytes,
    });
    expect(cache.totalRefCount, 0);

    // 3. Play 3 computer games (real moves + Isolate AI replies)
    final gameBots = [
      config.bots.first, // Mochi 100
      config.botByArmyId('desert_jackals')!, // Sahir 1300
      config.botByArmyId('fire_salamanders')!, // Ignis 1500
    ];
    for (int g = 0; g < gameBots.length; g++) {
      final bot = gameBots[g];
      navKey.currentState!.push(
        MaterialPageRoute(
          builder: (_) => GameplayScreen(
            config: GameplayConfig(
              mode: GameModeType.botPractice,
              bot: bot,
              playerSide: Side.white,
              forcePracticeOnly: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      final box = tester.getRect(find.byType(ChessBoardWidget));
      final sq = box.width / 8.0;

      // Play 1. e2->e4
      await tester.tapAt(Offset(box.left + sq * 4.5, box.top + sq * 6.5), pointer: _ptr++);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tapAt(Offset(box.left + sq * 4.5, box.top + sq * 4.5), pointer: _ptr++);
      await tester.pump(const Duration(milliseconds: 1600));

      // Play 2. d2->d4
      await tester.tapAt(Offset(box.left + sq * 3.5, box.top + sq * 6.5), pointer: _ptr++);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tapAt(Offset(box.left + sq * 3.5, box.top + sq * 4.5), pointer: _ptr++);
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle(const Duration(milliseconds: 400));

      expect(find.textContaining('1. e4'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Game ${g + 1} vs ${bot.kingName}');
      navKey.currentState!.pop();
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
    }

    _logMetric('after_3_games', {
      'rssBytes': ProcessInfo.currentRss,
      'atlasCachedSheets': cache.cachedSheetCount,
      'atlasTotalRefs': cache.totalRefCount,
      'imageCacheBytes': imgCache.currentSizeBytes,
    });

    // 4. Repeated sound playback stress test (30 cues + mute checks)
    const audioOn = AudioSettings(masterVolume: 0.3, sfxVolume: 0.5, gameplaySoundsEnabled: true, hapticsEnabled: false);
    const audioMuted = AudioSettings(masterVolume: 0.0, sfxVolume: 0.5, gameplaySoundsEnabled: false, hapticsEnabled: false);
    final soundPairs = const [
      ('desert_jackals', 'select'),
      ('desert_jackals', 'N'),
      ('thunder_lions', 'N'),
      ('starlight', 'K'),
      ('starlight', 'P'),
      ('celestial_court', 'select'),
    ];
    int playsOk = 0;
    for (int i = 0; i < 5; i++) {
      for (final (armyId, cue) in soundPairs) {
        final ok = await SoundHapticsService.playArmyClip(
          resolver: resolver,
          settings: audioOn,
          armyId: armyId,
          cue: cue,
        );
        if (ok) playsOk++;
        await Future.delayed(const Duration(milliseconds: 90));
      }
    }
    final mutedPlayed = await SoundHapticsService.playArmyClip(
      resolver: resolver,
      settings: audioMuted,
      armyId: 'desert_jackals',
      cue: 'N',
    );
    expect(mutedPlayed, false);
    expect(playsOk, 30);
    await SoundHapticsService.stopAll();
    _logMetric('after_30_sounds', {
      'playsOk': playsOk,
      'rssBytes': ProcessInfo.currentRss,
      'atlasCachedSheets': cache.cachedSheetCount,
      'atlasTotalRefs': cache.totalRefCount,
    });

    // 5. Simulate backgrounding and restoring lifecycle (paused -> inactive -> resumed)
    navKey.currentState!.push(
      MaterialPageRoute(
        builder: (_) => GameplayScreen(
          config: GameplayConfig(
            mode: GameModeType.botPractice,
            bot: config.bots.first,
            playerSide: Side.white,
            forcePracticeOnly: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(milliseconds: 800));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.byType(ChessBoardWidget), findsOneWidget);
    navKey.currentState!.pop();
    await tester.pumpAndSettle(const Duration(milliseconds: 300));

    // Summarize frame timings & final memory
    final totalFrames = buildTimesMs.length;
    final slowBuild16 = buildTimesMs.where((ms) => ms > 16.67).length;
    final slowRaster16 = rasterTimesMs.where((ms) => ms > 16.67).length;
    final slowRaster33 = rasterTimesMs.where((ms) => ms > 33.33).length;
    final maxBuild = buildTimesMs.isEmpty ? 0.0 : buildTimesMs.reduce((a, b) => a > b ? a : b);
    final maxRaster = rasterTimesMs.isEmpty ? 0.0 : rasterTimesMs.reduce((a, b) => a > b ? a : b);
    final avgBuild = totalFrames == 0 ? 0.0 : buildTimesMs.reduce((a, b) => a + b) / totalFrames;
    final avgRaster = totalFrames == 0 ? 0.0 : rasterTimesMs.reduce((a, b) => a + b) / totalFrames;

    _logMetric('final_summary', {
      'rssStartBytes': rssStart,
      'rssEndBytes': ProcessInfo.currentRss,
      'peakRssBytes': peakRssBytes,
      'rssDeltaMB': double.parse(((ProcessInfo.currentRss - rssStart) / 1048576.0).toStringAsFixed(2)),
      'imageCacheBytes': imgCache.currentSizeBytes,
      'imageCacheCount': imgCache.currentSize,
      'atlasCachedSheets': cache.cachedSheetCount,
      'peakCachedSheets': peakCachedSheets,
      'atlasTotalRefs': cache.totalRefCount,
      'brokenAssets': cache.brokenAssetCount,
      'totalFrames': totalFrames,
      'avgBuildMs': double.parse(avgBuild.toStringAsFixed(2)),
      'avgRasterMs': double.parse(avgRaster.toStringAsFixed(2)),
      'maxBuildMs': double.parse(maxBuild.toStringAsFixed(2)),
      'maxRasterMs': double.parse(maxRaster.toStringAsFixed(2)),
      'slowBuildOver16ms': slowBuild16,
      'slowRasterOver16ms': slowRaster16,
      'slowRasterOver33ms': slowRaster33,
    });

    expect(cache.totalRefCount, 0);
    expect(cache.cachedSheetCount <= cache.maxCachedSheets, true);
    expect(tester.takeException(), isNull);
  });
}
