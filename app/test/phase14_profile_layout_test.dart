import 'dart:io' as io;
import 'dart:ui' as ui;

import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/features/profile/profile_and_settings_screens.dart';
import 'package:chess_ascendra/shared/widgets/overall_rating_card.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppBootstrapData _boot() {
  final config = AppRegistryConfig.parseFromJsonStrings(
    registryJson: io.File('assets/config/bot_army_registry.v1.json')
        .readAsStringSync(),
    economyJson: io.File('assets/config/reward_economy.v1.json')
        .readAsStringSync(),
    gatesJson: io.File('assets/config/progression_gates.v1.json')
        .readAsStringSync(),
    manifestJson: io.File('assets/manifests/armies_manifest.json')
        .readAsStringSync(),
  );
  return AppBootstrapData(
    config: config,
    resolver: PieceAssetResolver(availableAssets: const {}),
    database: LocalDriftDatabase(NativeDatabase.memory()),
    prefs: LocalPreferences(),
    darkMode: true,
    appThemeId: AscendraThemeId.midnightBlue,
    onboarded: true,
    autoRotate: true,
    soundEnabled: false,
    aiDepthCap: 2,
    backendUrl: 'http://127.0.0.1:3000',
  );
}

class _PreviewNotifier extends AppStateNotifier {
  @override
  AppState build() {
    apiClient = AscendraApiClient(baseUrl: 'http://127.0.0.1:3000');
    // Synthetic fixture: screenshot is a layout example, never live user data.
    return AppState(
      darkMode: true,
      appThemeId: AscendraThemeId.midnightBlue,
      onboarded: true,
      sessionActive: true,
      isGuest: true,
      username: 'ascendraplayer',
      displayName: 'Ascendra Player',
      playerCode: 'ASC-PREVIEW',
      countryCode: 'IN',
      backendUrl: 'http://127.0.0.1:3000',
      backendOnline: true,
      backendStatusLabel: 'Preview',
      autoRotatePassAndPlay: true,
      soundEnabled: false,
      aiDepthCap: 2,
      totalXp: 249,
      apBalance: 98,
      puzzleRating: 1200,
      puzzleStreak: 0,
      puzzleBestStreak: 0,
      equippedArmyId: 'standard',
      onlineVisualMode: 'classic',
      favoriteArmyIds: const {},
      ownedArmies: const {},
      botProgress: const {
        'bot_500': BotProgressState(
          botId: 'bot_500',
          unlocked: true,
          defeatedOnce: true,
        ),
      },
      claimedMatchIds: const {},
      counters: const SavedPlayerCounters(),
      ratings: const {
        'bullet': 1200,
        'blitz': 1493,
        'rapid': 1200,
        'classical': 1200,
      },
      highestRatings: const {
        'bullet': 1200,
        'blitz': 1493,
        'rapid': 1200,
        'classical': 1200,
      },
      competitiveStats: const {'games': 2, 'wins': 2, 'draws': 0, 'losses': 0},
      onlineStats: const {'games': 13, 'wins': 11, 'draws': 0, 'losses': 2},
      legacyUnverifiedGames: 7,
      onlineStatsByCategory: const {
        'bullet': {'games': 0, 'wins': 0, 'draws': 0, 'losses': 0},
        'blitz': {'games': 12, 'wins': 10, 'draws': 0, 'losses': 2},
        'rapid': {'games': 1, 'wins': 1, 'draws': 0, 'losses': 0},
        'classical': {'games': 0, 'wins': 0, 'draws': 0, 'losses': 0},
      },
      onlineStatsBySide: const {
        'white': {'games': 6, 'wins': 5, 'draws': 0, 'losses': 1},
        'black': {'games': 7, 'wins': 6, 'draws': 0, 'losses': 1},
      },
      matchHistory: const [],
      titles: const [],
      notifications: const [],
      solvedPuzzleIds: const {},
      accountCreatedAt: DateTime(2026, 12, 24),
      brilliantMovesCount: 1,
      greatMovesCount: 5,
    );
  }

  @override
  Future<bool> refreshServerProfile({bool syncAiOutbox = true}) async => true;
}

Future<void> _open(
  WidgetTester tester, {
  required Size size,
  required double dpr,
  GlobalKey? boundary,
  double scale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = dpr;
  tester.view.padding = FakeViewPadding(top: 24 * dpr, bottom: 16 * dpr);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetPadding();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  final boot = _boot();
  addTearDown(boot.database.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        bootstrapProvider.overrideWithValue(boot),
        appStateProvider.overrideWith(_PreviewNotifier.new),
      ],
      child: RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AscendraTheme.fromPaletteId(AscendraThemeId.midnightBlue),
          home: const ProfileScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _capture(
  WidgetTester tester,
  GlobalKey boundary,
  String name,
) async {
  final dir = io.Platform.environment['ASC_PROFILE_CAPTURE_DIR'];
  if (dir == null) return;
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  });
  await tester.pumpAndSettle();
  final render =
      boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: 2.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    io.Directory(dir).createSync(recursive: true);
    io.File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(() async {
    for (final entry in {
      'DMSans': 'assets/fonts/DMSans-Variable.ttf',
      'Fraunces': 'assets/fonts/Fraunces-Variable.ttf',
      'MaterialIcons': 'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
    }.entries) {
      final file = io.File(entry.value);
      if (!file.existsSync()) continue;
      final loader = FontLoader(entry.key)
        ..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      await loader.load();
    }
  });

  testWidgets(
    'Profile native tabs, compact ratings and truthful record fit the reference viewport',
    (tester) async {
      final boundary = GlobalKey();
      await _open(
        tester,
        size: const Size(921, 2048),
        dpr: 2.5,
        boundary: boundary,
      );
      for (final label in [
        'Ratings',
        'Games',
        'Statistics',
        'Friends',
        'Awards',
        'Kingdoms',
      ]) {
        expect(find.text(label), findsOneWidget);
        expect(
          tester.getRect(find.text(label)).right,
          lessThanOrEqualTo(921 / 2.5),
        );
      }
      expect(find.byKey(const ValueKey('rating-blitz')), findsOneWidget);
      expect(find.text('1493'), findsOneWidget);
      expect(find.text('Highest 1493'), findsOneWidget);
      expect(find.text('Ranked record'), findsOneWidget);
      expect(
        tester.getRect(find.text('Rating history')).bottom,
        lessThan(2048 / 2.5),
      );
      await _capture(tester, boundary, 'Phase14-Mobile-Profile-Ratings');
      await tester.tap(find.text('Statistics'));
      await tester.pumpAndSettle();
      expect(find.text('11'), findsOneWidget);
      expect(find.text('13'), findsOneWidget);
      expect(find.text('84.6%'), findsOneWidget);
      expect(
        find.text('7 legacy unverified games · not rated'),
        findsOneWidget,
      );
      expect(
        tester.getRect(find.text('Total XP')).bottom,
        lessThan(2048 / 2.5),
      );
      expect(tester.takeException(), isNull);
      await _capture(tester, boundary, 'Phase14-Mobile-Profile-Statistics');
      await tester.tap(find.text('Friends'));
      await tester.pumpAndSettle();
      expect(find.text('No friends yet.'), findsOneWidget);
    },
  );

  testWidgets(
    'Small screen and large text can scroll without cropped tab labels or overflows',
    (tester) async {
      await _open(tester, size: const Size(640, 1136), dpr: 2, scale: 1.6);
      await tester.tap(find.text('Statistics'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Total XP'),
        100,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .last,
      );
      await tester.pumpAndSettle();
      expect(find.text('Total XP'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Missing or empty statistics show unknown percentages, not fabricated wins',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: OnlineRecordCard(stats: {})),
        ),
      );
      expect(
        find.text('Statistics unavailable — refresh when connected.'),
        findsOneWidget,
      );
      expect(find.text('0'), findsNothing);
      expect(find.text('0.0%'), findsNothing);
    },
  );
}
