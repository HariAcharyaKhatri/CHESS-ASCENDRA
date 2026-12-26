import 'dart:io';
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/data/network/realtime_coordinator.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/features/more/more_screen.dart';
import 'package:chess_ascendra/features/profile/edit_profile_screen.dart';
import 'package:chess_ascendra/features/profile/ratings_stats_screen.dart';
import 'package:chess_ascendra/features/settings/settings_screens.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppBootstrapData _boot() {
  final cfg = AppRegistryConfig.parseFromJsonStrings(
    registryJson: File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
    economyJson: File('assets/config/reward_economy.v1.json').readAsStringSync(),
    gatesJson: File('assets/config/progression_gates.v1.json').readAsStringSync(),
    manifestJson: File('assets/manifests/armies_manifest.json').readAsStringSync(),
  );
  return AppBootstrapData(
    config: cfg,
    resolver: PieceAssetResolver(availableAssets: const {}),
    database: LocalDriftDatabase(NativeDatabase.memory()),
    prefs: LocalPreferences(),
    darkMode: true,
    appThemeId: AscendraThemeId.midnightBlue,
    onboarded: true,
    autoRotate: true,
    soundEnabled: false,
    aiDepthCap: 2,
    backendUrl: 'https://chess-ascendra.onrender.com',
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  test('RealtimeCoordinator tracks live seeded presence statuses accurately', () {
    final rt = RealtimeCoordinator(
      apiClient: AscendraApiClient(baseUrl: 'https://chess-ascendra.onrender.com'),
      timeControlsProvider: () => const [],
    );
    rt.seedPresenceFromList([
      {'id': 'u1', 'online': true, 'presenceStatus': 'in_game'},
      {'id': 'u2', 'online': false, 'presenceStatus': 'offline'},
    ]);
    expect(rt.presenceFor('u1').online, isTrue);
    expect(rt.presenceFor('u1').status, 'in_game');
    expect(rt.presenceFor('u2').online, isFalse);
    expect(rt.presenceFor('u2').status, 'offline');
    rt.dispose();
  });

  testWidgets('MoreScreen shows strict supported sections without excluded Chess.com items', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(_boot())],
        child: MaterialApp(
          theme: AscendraTheme.fromPaletteId(AscendraThemeId.midnightBlue),
          home: MoreScreen(onOpenProfile: () {}, onOpenSocial: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final expected in ['ACCOUNT', 'CHESS', 'COMMUNITY', 'Profile', 'Statistics', 'Theme', 'Settings', 'Game History', 'Leaderboard']) {
      expect(find.text(expected), findsWidgets, reason: 'Missing $expected');
    }
    for (final forbidden in ['ChessTV', 'Clubs', 'Puzzles', 'Lessons', 'Play Coach', 'Year in Chess', 'Daily Chess', 'Premium']) {
      expect(find.textContaining(forbidden), findsNothing, reason: 'Forbidden item $forbidden appeared');
    }
  });

  testWidgets('SettingsHomeScreen, EditProfileScreen, and RatingsStatsScreen render cleanly', (tester) async {
    tester.view.physicalSize = const Size(412, 915) * 2;
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(_boot())],
        child: MaterialApp(
          theme: AscendraTheme.fromPaletteId(AscendraThemeId.midnightBlue),
          home: const SettingsHomeScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Edit Profile'), findsOneWidget);
    expect(find.text('Social'), findsOneWidget);
    expect(find.text('Analysis'), findsOneWidget);
    expect(find.text('Notifications'), findsOneWidget);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(_boot())],
        child: MaterialApp(
          theme: AscendraTheme.fromPaletteId(AscendraThemeId.midnightBlue),
          home: const EditProfileScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('Location (optional, manual only)'), findsOneWidget);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(_boot())],
        child: MaterialApp(
          theme: AscendraTheme.fromPaletteId(AscendraThemeId.midnightBlue),
          home: const RatingsStatsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Overall Elo · All ranked time controls'), findsOneWidget);
    expect(find.text('Overall Elo History'), findsOneWidget);
    for (final tc in ['Bullet', 'Blitz', 'Rapid', 'Classical']) {
      expect(find.text('AI $tc'), findsNothing);
    }
    expect(find.text('1200'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
