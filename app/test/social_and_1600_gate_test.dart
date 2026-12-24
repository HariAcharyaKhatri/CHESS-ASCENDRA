import 'dart:io' as io;
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/features/social/social_screens.dart';
import 'package:chess_ascendra/shared/widgets/king_picker_widgets.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppRegistryConfig _loadConfig() => AppRegistryConfig.parseFromJsonStrings(
      registryJson: io.File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
      economyJson: io.File('assets/config/reward_economy.v1.json').readAsStringSync(),
      gatesJson: io.File('assets/config/progression_gates.v1.json').readAsStringSync(),
      manifestJson: io.File('assets/manifests/armies_manifest.json').readAsStringSync(),
    );

Future<AppBootstrapData> _buildBoot(AppRegistryConfig cfg) async {
  SharedPreferences.setMockInitialValues({});
  return AppBootstrapData(
    config: cfg,
    resolver: PieceAssetResolver(availableAssets: const {}),
    database: LocalDriftDatabase(),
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
  testWidgets('SocialScreen exposes time control picker for private 1v1 rooms and friend challenge section', (tester) async {
    final cfg = _loadConfig();
    final boot = await _buildBoot(cfg);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(boot)],
        child: const MaterialApp(home: SocialScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    expect(tabBar.isScrollable, false);
    expect(find.text('Friends'), findsOneWidget);
    expect(find.text('Ranks'), findsOneWidget);
    expect(find.text('Challenges'), findsOneWidget);
    expect(find.text('Alerts'), findsOneWidget);

    expect(find.text('Your Friends (1v1 Challenge)'), findsOneWidget);
    expect(find.text('Play with a Friend (Private 1v1 Room)'), findsOneWidget);
    expect(find.text('Create Private Room (5+0)'), findsOneWidget);
    expect(find.text('Time Control'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('3+2 (Blitz)').last);
    await tester.pumpAndSettle();

    expect(find.text('Create Private Room (3+2)'), findsOneWidget);
  });

  testWidgets('Zephyros (1600) lets player start with no rewards at 0 ranked games while granting 0 XP/AP', (tester) async {
    final cfg = _loadConfig();
    final boot = await _buildBoot(cfg);
    final zephyros = cfg.bots[10]; // 1600 ELO

    final container = ProviderContainer(
      overrides: [bootstrapProvider.overrideWithValue(boot)],
    );
    addTearDown(container.dispose);

    // Unlock campaign sequentially up to Zephyros with 0 online games
    final notifier = container.read(appStateProvider.notifier);
    for (int i = 0; i < 10; i++) {
      notifier.recordBotMatchResult(
        matchId: 'pre_$i',
        bot: cfg.bots[i],
        result: 'win',
        requestedPractice: false,
        terminationReason: 'Checkmate',
        pgn: '',
        finalFen: '',
        uciMoves: const [],
        whiteName: 'P',
        blackName: cfg.bots[i].kingName,
      );
    }

    final xpBefore = container.read(appStateProvider).totalXp;
    final apBefore = container.read(appStateProvider).apBalance;
    final res = notifier.recordBotMatchResult(
      matchId: 'z_no_reward',
      bot: zephyros,
      result: 'win',
      requestedPractice: false,
      terminationReason: 'Checkmate',
      pgn: '',
      finalFen: '',
      uciMoves: const [],
      whiteName: 'P',
      blackName: zephyros.kingName,
    );
    expect(res.isPracticeOnly, true);
    expect(res.xp, 0);
    expect(res.ap, 0);
    expect(res.unlockedBotName, isNull);
    expect(res.unlockedArmyName, isNull);
    expect(container.read(appStateProvider).totalXp, xpBefore);
    expect(container.read(appStateProvider).apBalance, apBefore);
    expect(container.read(appStateProvider).botProgress[zephyros.id]?.defeatedOnce, false);

    // UI sheet shows Play (No Rewards) + Play online
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => ElevatedButton(
                onPressed: () => showKingDetailSheet(context, ref, bot: zephyros),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Play (No Rewards)'), findsOneWidget);
    expect(find.text('Play online'), findsOneWidget);
    expect(find.textContaining('1 verified Ranked Online game'), findsOneWidget);
  });
}
