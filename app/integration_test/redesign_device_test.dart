import 'dart:convert';
import 'dart:io';
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/features/campaign/bot_picker_screen.dart';
import 'package:chess_ascendra/features/home/home_and_play_screens.dart';
import 'package:chess_ascendra/main.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:drift/native.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

int _ptr = 1200;

Future<void> _settle(WidgetTester tester, {int ms = 500}) async {
  await tester.pump();
  await tester.pump(Duration(milliseconds: ms));
  await tester.pumpAndSettle(const Duration(milliseconds: 250));
}

Future<void> _snap(
  IntegrationTestWidgetsFlutterBinding binding,
  WidgetTester tester,
  String name, {
  int ms = 450,
}) async {
  await _settle(tester, ms: ms);
  await binding.takeScreenshot(name);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Verify Ascendra redesign visually, interactively & measure perf on POCO X6 5G',
      (tester) async {
    final config = await AppRegistryConfig.loadFromAssets();
    final pack = config.kingdomsPack!;
    final resolver = await PieceAssetResolver.fromFlutterAssetManifest(
      kingdomsPack: pack,
      developmentPlaceholderMode: false,
    );
    final cache = resolver.atlasCache;
    final buildTimesMs = <double>[];
    final rasterTimesMs = <double>[];
    void onTimings(List<FrameTiming> timings) {
      for (final t in timings) {
        buildTimesMs.add(t.buildDuration.inMicroseconds / 1000.0);
        rasterTimesMs.add(t.rasterDuration.inMicroseconds / 1000.0);
      }
    }

    SchedulerBinding.instance.addTimingsCallback(onTimings);
    addTearDown(() => SchedulerBinding.instance.removeTimingsCallback(onTimings));

    final boot = AppBootstrapData(
      config: config,
      resolver: resolver,
      database: LocalDriftDatabase(NativeDatabase.memory()),
      prefs: LocalPreferences(),
      darkMode: true,
      onboarded: true,
      autoRotate: true,
      soundEnabled: false,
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
          theme: AscendraTheme.light(),
          darkTheme: AscendraTheme.dark(),
          themeMode: ThemeMode.dark,
          home: const MainShell(),
        ),
      ),
    );
    await binding.convertFlutterSurfaceToImage();
    await _settle(tester, ms: 700);
    final rssStart = ProcessInfo.currentRss;

    // 1. Home lobby
    await _snap(binding, tester, 'rd_01_home');

    // 2. Play hub (assert ZERO scroll & last row visible above bottom nav!)
    final navBar = find.byType(NavigationBar);
    await tester.tap(find.descendant(of: navBar, matching: find.text('Play')), pointer: _ptr++);
    await _snap(binding, tester, 'rd_02_play_hub');
    expect(find.descendant(of: find.byType(PlayModeScreen), matching: find.byType(SingleChildScrollView)), findsNothing);
    final lastRect = tester.getRect(find.text('Puzzles & Training'));
    final navRect = tester.getRect(navBar);
    expect(lastRect.bottom <= navRect.top, true);

    // 3. Online Setup Sheet (all 13 presets, zero network call)
    await tester.tap(find.text('Play online'), pointer: _ptr++);
    await _snap(binding, tester, 'rd_03_online_sheet');
    await tester.tapAt(const Offset(10, 10), pointer: _ptr++);
    await _settle(tester, ms: 300);

    // 4. Play bots -> Choose a King 3x3 Chapter 1 & 2 & Sahir sheet
    navKey.currentState!.push(MaterialPageRoute(builder: (_) => const BotPickerScreen()));
    await _snap(binding, tester, 'rd_04_play_bots_ch1');
    await tester.tap(find.text('Sahir'), pointer: _ptr++);
    await _snap(binding, tester, 'rd_06_king_sheet_sahir');
    await tester.tapAt(const Offset(10, 10), pointer: _ptr++);
    await _settle(tester, ms: 300);
    await tester.tap(find.text('1500 – 2300'), pointer: _ptr++);
    await _snap(binding, tester, 'rd_05_play_bots_ch2');
    navKey.currentState!.pop();
    await _settle(tester, ms: 300);

    // 5. Kingdoms -> Collection tab (0/27 + Starlight starter bar)
    await tester.tap(find.descendant(of: navBar, matching: find.text('Kingdoms')), pointer: _ptr++);
    await _snap(binding, tester, 'rd_07_kingdoms_collection');

    // 6. Kingdoms -> Journey tab: all 3 original vector chapters
    await tester.tap(find.text('Journey'), pointer: _ptr++);
    await _snap(binding, tester, 'rd_08_journey_ch1');
    await tester.tap(find.text('1500 – 2300'), pointer: _ptr++);
    await _snap(binding, tester, 'rd_09_journey_ch2');
    await tester.tap(find.text('2400 – 3200'), pointer: _ptr++);
    await _snap(binding, tester, 'rd_10_journey_ch3');

    // 7. Genuine first-time Mochi defeat -> trigger & capture real Journey jump animation!
    await tester.tap(find.text('100 – 1400'), pointer: _ptr++);
    await _settle(tester, ms: 300);
    final container = ProviderScope.containerOf(tester.element(find.byType(MainShell)));
    container.read(appStateProvider.notifier).recordBotMatchResult(
          matchId: 'rd-isolated-mochi-win',
          bot: config.bots.first,
          result: 'win',
          requestedPractice: false,
          terminationReason: 'Checkmate',
          pgn: '1. e4 e5',
          finalFen: 'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2',
          uciMoves: const ['e2e4', 'e7e5'],
          whiteName: 'Test',
          blackName: 'Mochi',
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 300));
    await binding.takeScreenshot('rd_11_journey_mid_jump');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    // Verify jump cleared & single-shot
    expect(container.read(appStateProvider).hasPendingCampaignJump, false);
    expect(container.read(appStateProvider).ownedArmies.containsKey('sprout_slimes'), true);

    // 8. Repeat Collection/Journey tab flow 3x + proper lifecycle pause/resume (including hidden!)
    for (int i = 0; i < 3; i++) {
      await tester.tap(find.text('Collection'), pointer: _ptr++);
      await _settle(tester, ms: 200);
      await tester.tap(find.text('Journey'), pointer: _ptr++);
      await _settle(tester, ms: 200);
    }
    final rssBeforeBg = ProcessInfo.currentRss;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(milliseconds: 400));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester, ms: 300);

    // 9. Light theme Play hub snapshot (using ChessAscendraApp theme mode switch)
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(boot)],
        child: const ChessAscendraApp(),
      ),
    );
    await _settle(tester, ms: 400);
    final c2 = ProviderScope.containerOf(tester.element(find.byType(ChessAscendraApp)));
    await c2.read(appStateProvider.notifier).setDarkMode(false);
    await _settle(tester, ms: 350);
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Play')), pointer: _ptr++);
    await _snap(binding, tester, 'rd_12_light_play_hub');

    double pct(List<double> arr, double q) {
      if (arr.isEmpty) return 0;
      final s = List<double>.from(arr)..sort();
      return s[((s.length - 1) * q).round()];
    }

    debugPrint('REDESIGN_PERF:${jsonEncode({
      'rssStartMB': double.parse((rssStart / 1048576).toStringAsFixed(2)),
      'rssBeforeBgMB': double.parse((rssBeforeBg / 1048576).toStringAsFixed(2)),
      'rssEndMB': double.parse((ProcessInfo.currentRss / 1048576).toStringAsFixed(2)),
      'atlasCachedAfterBg': cache.cachedSheetCount,
      'atlasTotalRefs': cache.totalRefCount,
      'brokenAssets': cache.brokenAssetCount,
      'frames': buildTimesMs.length,
      'buildP50': double.parse(pct(buildTimesMs, 0.50).toStringAsFixed(2)),
      'buildP95': double.parse(pct(buildTimesMs, 0.95).toStringAsFixed(2)),
      'buildP99': double.parse(pct(buildTimesMs, 0.99).toStringAsFixed(2)),
      'rasterP50': double.parse(pct(rasterTimesMs, 0.50).toStringAsFixed(2)),
      'rasterP95': double.parse(pct(rasterTimesMs, 0.95).toStringAsFixed(2)),
      'rasterP99': double.parse(pct(rasterTimesMs, 0.99).toStringAsFixed(2)),
      'buildOver16ms': buildTimesMs.where((v) => v > 16.67).length,
      'rasterOver16ms': rasterTimesMs.where((v) => v > 16.67).length,
      'rasterOver33ms': rasterTimesMs.where((v) => v > 33.33).length,
    })}');

    expect(cache.totalRefCount, 0);
    expect(cache.brokenAssetCount, 0);
    expect(tester.takeException(), isNull);
  });
}
