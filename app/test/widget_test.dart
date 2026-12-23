import 'dart:io';
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/main.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('App shell renders 5 primary navigation destinations', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final config = AppRegistryConfig.parseFromJsonStrings(
      registryJson: File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
      economyJson: File('assets/config/reward_economy.v1.json').readAsStringSync(),
      gatesJson: File('assets/config/progression_gates.v1.json').readAsStringSync(),
      manifestJson: File('assets/manifests/armies_manifest.json').readAsStringSync(),
    );
    final boot = AppBootstrapData(
      config: config,
      resolver: PieceAssetResolver(availableAssets: const {}),
      database: LocalDriftDatabase(NativeDatabase.memory()),
      prefs: LocalPreferences(),
      darkMode: true,
      onboarded: true,
      autoRotate: true,
      soundEnabled: true,
      aiDepthCap: 2,
      backendUrl: 'http://127.0.0.1:3000',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(boot)],
        child: const ChessAscendraApp(),
      ),
    );
    await tester.pump();

    final navBar = find.byType(NavigationBar);
    expect(find.descendant(of: navBar, matching: find.text('Home')), findsOneWidget);
    expect(find.descendant(of: navBar, matching: find.text('Play')), findsOneWidget);
    expect(find.descendant(of: navBar, matching: find.text('Armies')), findsOneWidget);
    expect(find.descendant(of: navBar, matching: find.text('Social')), findsOneWidget);
    expect(find.descendant(of: navBar, matching: find.text('Profile')), findsOneWidget);
    expect(find.text('Chess Ascendra'), findsOneWidget);

    // Regression test for POCO X6 5G theme-lerp bug: Dark <-> Light toggle must throw zero exceptions
    final container = ProviderScope.containerOf(tester.element(find.byType(ChessAscendraApp)));
    await container.read(appStateProvider.notifier).setDarkMode(false);
    await tester.pumpAndSettle();
    await container.read(appStateProvider.notifier).setDarkMode(true);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
