import 'dart:async';
import 'dart:io' as io;
import 'dart:ui' as ui;

import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/features/profile/human_profile_screen.dart';
import 'package:chess_ascendra/features/home/home_and_play_screens.dart';
import 'package:chess_ascendra/features/social/social_screens.dart';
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
  final _FixtureApi fixture;
  _PreviewNotifier(this.fixture);
  @override
  AppState build() {
    apiClient = fixture;
    // Synthetic fixture: screenshot is a layout example, never live user data.
    return AppState(
      darkMode: true,
      appThemeId: AscendraThemeId.midnightBlue,
      onboarded: true,
      sessionActive: true,
      isGuest: false,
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

Future<void> _capture(
  WidgetTester tester,
  GlobalKey boundary,
  String name,
) async {
  final dir = io.Platform.environment['ASC_UI_CAPTURE_DIR'];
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


class _FixtureApi extends AscendraApiClient {
  _FixtureApi() : super(baseUrl: 'http://127.0.0.1:3000');
  @override
  Future<String?> loadToken() async => 'fixture';
  final Completer<Map<String, dynamic>> firstFriends = Completer();
  final Completer<Map<String, dynamic>> firstSearch = Completer();
  int friendCalls = 0;
  bool profileFails = true;

  @override
  Future<Map<String, dynamic>> getJson(String path, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    if (path == '/friends') {
      friendCalls++;
      if (friendCalls == 1) return firstFriends.future;
      return {'friends': <Map<String, dynamic>>[]};
    }
    if (path == '/friends/requests') return {'incoming': []};
    if (path == '/friends/challenges') return {'incoming': [], 'outgoing': []};
    if (path == '/users/me/blocked') return {'users': []};
    if (path.startsWith('/users/search?q=')) {
      if (path.endsWith('old')) return firstSearch.future;
      return {'users': [{'id':'new-id','username':'new-player','playerCode':'ASC-NEW'}]};
    }
    if (path == '/profiles/preview') {
      if (profileFails) throw Exception('Fixture offline');
      return {
        'username':'preview-player', 'playerCode':'ASC-PREVIEW', 'online':true,
        'profile':{'displayName':'Preview Player','countryCode':'IN'},
        'ratingSystem':'category_v2', 'ratings': {
          for(final key in ['bullet','blitz','rapid','classical']) key:{'rating': 1420}
        },
        'canViewRecentGames':false,
      };
    }
    return {};
  }
}

Future<void> _show(WidgetTester tester, Widget child, _FixtureApi api,
    GlobalKey boundary, {double width=390, double scale=1}) async {
  tester.view.physicalSize = Size(width,844);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue=scale;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  final boot=_boot();
  addTearDown(boot.database.close);
  await tester.pumpWidget(ProviderScope(
    overrides:[bootstrapProvider.overrideWithValue(boot),appStateProvider.overrideWith(()=>_PreviewNotifier(api))],
    child: RepaintBoundary(key: boundary, child:MaterialApp(
      debugShowCheckedModeBanner:false, theme: AscendraTheme.fromPaletteId(AscendraThemeId.midnightBlue),
      home:child))));
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  setUpAll(() async {
    for (final entry in {
      'DMSans':'assets/fonts/DMSans-Variable.ttf',
      'Fraunces':'assets/fonts/Fraunces-Variable.ttf',
      'MaterialIcons':'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
    }.entries) {
      final file=io.File(entry.value);
      if (!file.existsSync()) continue;
      final loader=FontLoader(entry.key)..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      await loader.load();
    }
  });

  testWidgets('Social loading, failed, retry and stale search results are distinct', (tester) async {
    final api=_FixtureApi();
    final boundary=GlobalKey();
    await _show(tester,const SocialScreen(),api,boundary,width:320,scale:1.25);
    expect(find.text('Loading friends…'),findsOneWidget);
    api.firstFriends.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load social data.'),findsOneWidget);
    expect(find.textContaining('No friends added'),findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No friends added'),findsOneWidget);
    await tester.enterText(find.byType(TextField),'old');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.enterText(find.byType(TextField),'new');
    await tester.pump();
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    expect(find.text('new-player'),findsOneWidget);
    api.firstSearch.complete({'users':[{'id':'old-id','username':'old-player','playerCode':'ASC-OLD'}]});
    await tester.pumpAndSettle();
    expect(find.text('old-player'),findsNothing);
    expect(tester.takeException(),isNull);
    await _capture(tester,boundary,'Android-Social-Search-320');
  });

  testWidgets('Home preserves all four competitive rating routes and distinguishes a failed friends load', (tester) async {
    final api=_FixtureApi(); final boundary=GlobalKey();
    await _show(tester, HomeScreen(onOpenPlay:(){},onOpenKingdoms:(){},onOpenSocial:(){},onOpenProfile:(){}),api,boundary);
    api.firstFriends.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.text('Competitive ratings'),findsOneWidget);
    expect(find.byKey(const ValueKey('rating-blitz')),findsOneWidget);
    await _capture(tester,boundary,'Android-Home-390');
    await tester.ensureVisible(find.text('Could not load friends.'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load friends.'),findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Add friends to play live 1v1'),findsOneWidget);
    expect(tester.takeException(),isNull);
  });

  testWidgets('Public profile retry does not confuse failure with private or empty history', (tester) async {
    final api=_FixtureApi();final boundary=GlobalKey();
    await _show(tester,const HumanProfileScreen(userId:'preview'),api,boundary);
    await tester.pumpAndSettle();
    expect(find.text('Could not load player profile.'),findsOneWidget);
    api.profileFails=false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Preview Player'),findsWidgets);
    expect(find.text('Could not load player profile.'),findsNothing);
    expect(tester.takeException(),isNull);
    await _capture(tester,boundary,'Android-Public-Profile-390');
  });
}
