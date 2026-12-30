import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:chess_ascendra/features/gameplay/gameplay_screen.dart';
import 'package:chess_ascendra/features/online/private_room_screen.dart';
import 'package:chess_ascendra/shared/widgets/ascendra_logo.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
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
  final bool autoRotate;
  _PreviewNotifier(this.fixture, {this.autoRotate = true});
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
      autoRotatePassAndPlay: autoRotate,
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
  void playMoveCue({required String matchId, required int ply,
    required String armyId, required Role movingRoleBeforeMove,
    required bool isCapture, required bool isCastle, required bool isPromotion,
    required bool isCheck, required bool isCheckmate}) {}

  @override
  Future<bool> refreshServerProfile({bool syncAiOutbox = true}) async => true;

  // UI fixture does not initialize the real notifier's persistence internals.
  // Return the same recorded summary shape without writing to a real account.
  @override
  StoredMatchSummary recordPassAndPlayMatch({
    required String result,
    required String terminationReason,
    required String pgn,
    String? initialFen,
    required String finalFen,
    required List<String> uciMoves,
    String? whiteArmyId,
    String? blackArmyId,
    Map<String, dynamic> historyMetadata = const {},
  }) {
    final summary = StoredMatchSummary(id: 'fixture-pass-and-play', mode: 'Pass & Play',
      whiteName: 'White Player', blackName: 'Black Player', result: result,
      terminationReason: terminationReason, pgn: pgn, initialFen: initialFen,
      finalFen: finalFen, uciMoves: uciMoves, whiteArmyId: whiteArmyId,
      blackArmyId: blackArmyId, historyMetadata: historyMetadata, playedAt: DateTime.utc(2026));
    state = state.copyWith(matchHistory: [summary, ...state.matchHistory]);
    return summary;
  }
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
  String? fixtureUserId;
  @override
  String? get authenticatedUserId => fixtureUserId;
  _FixtureApi() : super(baseUrl: 'http://127.0.0.1:3000');
  @override
  Future<String?> loadToken() async => 'fixture';
  final Completer<Map<String, dynamic>> firstFriends = Completer();
  final Completer<Map<String, dynamic>> firstSearch = Completer();
  int friendCalls = 0;
  Future<Map<String, dynamic>> Function()? notificationResponse;
  int notificationCalls = 0;
  bool profileFails = true;
  int roomPollCalls = 0;
  final Completer<Map<String, dynamic>> firstRoomPoll = Completer();

  @override
  Future<Map<String, dynamic>> deleteJson(String path, {
    Duration timeout = const Duration(seconds: 30),
  }) async => {'cancelled': true};

  @override
  Future<Map<String, dynamic>> getJson(String path, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    if (path == '/rooms/ABC123') {
      roomPollCalls++;
      if (roomPollCalls == 1) return firstRoomPoll.future;
      return {};
    }
    if (path == '/friends') {
      friendCalls++;
      if (friendCalls == 1) return firstFriends.future;
      return {'friends': <Map<String, dynamic>>[]};
    }
    if (path == '/notifications') {
      notificationCalls++;
      return notificationResponse == null ? {'notifications': []} : await notificationResponse!();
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
    GlobalKey boundary, {double width=390, double height=844, double scale=1, bool autoRotate=true}) async {
  tester.view.physicalSize = Size(width,height);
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
    overrides:[bootstrapProvider.overrideWithValue(boot),appStateProvider.overrideWith(()=>_PreviewNotifier(api, autoRotate:autoRotate))],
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

  testWidgets('Private room polls are single-flight and stop after disposal', (tester) async {
    final api = _FixtureApi();
    await _show(tester, const PrivateRoomScreen(
      initialRoomCode: 'ABC123',
      initialTimeControl: TimeControlPreset(label: '5+0', category: TimeCategory.blitz,
        initialSeconds: 300, incrementSeconds: 0),
    ), api, GlobalKey());
    await tester.pump(const Duration(seconds: 3));
    expect(api.roomPollCalls, 1);
    await tester.pump(const Duration(seconds: 9));
    expect(api.roomPollCalls, 1);
    api.firstRoomPoll.complete({});
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(api.roomPollCalls, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 9));
    expect(api.roomPollCalls, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Alerts load independently, offer retry on error and distinguish true empty', (tester) async {
    final api = _FixtureApi();
    final first = Completer<Map<String, dynamic>>();
    api.notificationResponse = () => first.future;
    await _show(tester, const SocialScreen(), api, GlobalKey());
    await tester.tap(find.text('Alerts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Loading alerts…'), findsOneWidget);
    expect(find.text('No alerts yet.'), findsNothing);
    first.completeError(Exception('offline'));
    await tester.pump();
    expect(find.text('Could not load alerts.'), findsOneWidget);
    expect(find.text('No alerts yet.'), findsNothing);
    api.notificationResponse = () async => {'notifications': [
      {'title': 'Challenge', 'body': 'A friend is ready'}
    ]};
    await tester.tap(find.text('Retry alerts'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Challenge: A friend is ready'), findsOneWidget);
    expect(api.firstFriends.isCompleted, isFalse);
    expect(api.notificationCalls, 2);
    api.firstFriends.completeError(Exception('friends unavailable'));
    await tester.pumpAndSettle();
    expect(find.text('Challenge: A friend is ready'), findsOneWidget);
  });

  testWidgets('Successful empty alerts response is not a loading or error state', (tester) async {
    final api = _FixtureApi();
    api.firstFriends.complete({'friends': []});
    await _show(tester, const SocialScreen(), api, GlobalKey());
    await tester.tap(find.text('Alerts'));
    await tester.pumpAndSettle();
    expect(find.text('No alerts yet.'), findsOneWidget);
    expect(find.text('Could not load alerts.'), findsNothing);
    expect(find.text('Loading alerts…'), findsNothing);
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
  testWidgets('Signed-in practice game renders uploaded photo for own black side only', (tester) async {
    final api=_FixtureApi()..fixtureUserId='me'..cachedAvatarVersion=7;
    final boundary=GlobalKey();
    // A generated dummy image proves actual Image.network painting without
    // network access, production session, or the user's private photo.
    const url='http://127.0.0.1:3000/api/v1/profiles/me/avatar?size=thumb&v=7';
    final image=await tester.runAsync(() async {
      final recorder=ui.PictureRecorder();
      final canvas=Canvas(recorder);
      canvas.drawRect(const Rect.fromLTWH(0,0,64,64),Paint()..color=const Color(0xFF247C70));
      canvas.drawCircle(const Offset(32,23),12,Paint()..color=const Color(0xFFF7D3AB));
      canvas.drawOval(const Rect.fromLTWH(12,38,40,35),Paint()..color=const Color(0xFFFAE4CE));
      return recorder.endRecording().toImage(64,64);
    });
    final provider=const NetworkImage(url);
    PaintingBinding.instance.imageCache.putIfAbsent(provider,
      ()=>OneFrameImageStreamCompleter(Future.value(ImageInfo(image:image!))));
    addTearDown(()=>PaintingBinding.instance.imageCache.evict(provider));
    await _show(tester, Consumer(builder:(context,ref,_) {
      final bot=ref.read(bootstrapProvider).config.bots.first;
      return GameplayScreen(config: GameplayConfig(
        mode: GameModeType.botPractice, bot:bot, forcePracticeOnly:true,
        playerSide:Side.black,
        initialFen:'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
      ));
    }),api,boundary);
    await tester.pumpAndSettle();
    final avatars=tester.widgetList<PlayerAvatarWidget>(find.byType(PlayerAvatarWidget)).toList();
    expect(avatars.where((avatar)=>avatar.avatarUrl==url),hasLength(1));
    expect(find.text('Ascendra Player'),findsOneWidget);
    expect(find.byWidgetPredicate((widget) => widget is RawImage && widget.image != null && image!.isCloneOf(widget.image!)),findsOneWidget);
    final board = tester.getRect(find.byType(ChessBoardWidget));
    final top = tester.getRect(find.byType(KingAvatarWidget));
    final bottom = tester.getRect(find.byWidgetPredicate((widget) => widget is PlayerAvatarWidget && widget.avatarUrl == url));
    expect(board.top-top.bottom,lessThan(16));
    expect(bottom.top-board.bottom,lessThan(16));
    expect(tester.takeException(),isNull);
    await _capture(tester,boundary,'Phase17-Android-Own-Avatar-390');
  });

  for (final autoRotate in [true, false]) {
    testWidgets('Pass & Play Undo honors auto-rotate=$autoRotate', (tester) async {
      await _show(tester, const GameplayScreen(config: GameplayConfig(
        mode: GameModeType.passAndPlay)), _FixtureApi(), GlobalKey(),
        autoRotate: autoRotate);
      await tester.pumpAndSettle();
      ChessBoardWidget board() => tester.widget(find.byType(ChessBoardWidget));
      expect(board().flipped, isFalse);
      board().onMove!(Square.e2, Square.e4, null);
      await tester.pumpAndSettle();
      expect(board().sideToMove, Side.black);
      expect(board().flipped, autoRotate);
      board().onMove!(Square.e7, Square.e5, null);
      await tester.pumpAndSettle();
      expect(board().sideToMove, Side.white);
      expect(board().flipped, isFalse);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(board().sideToMove, Side.black);
      expect(board().flipped, autoRotate);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(board().sideToMove, Side.white);
      expect(board().flipped, isFalse);
    });
  }

  testWidgets('completed local game replaces live draw/resign with postgame actions', (tester) async {
    await _show(tester, const GameplayScreen(config: GameplayConfig(mode: GameModeType.passAndPlay)),
      _FixtureApi(), GlobalKey());
    await tester.pumpAndSettle();
    for (final move in [(Square.f2, Square.f3), (Square.e7, Square.e5),
      (Square.g2, Square.g4), (Square.d8, Square.h4)]) {
      final board = tester.widget<ChessBoardWidget>(find.byType(ChessBoardWidget));
      board.onMove!(move.$1, move.$2, null);
      // The checked king keeps its pulse animation after checkmate.
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
    }
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.byTooltip('Close result'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Options'), findsOneWidget);
    expect(find.text('Back'), findsOneWidget);
    expect(find.text('Forward'), findsOneWidget);
    expect(find.text('Game Review'), findsOneWidget);
    expect(find.text('Analysis'), findsOneWidget);
    expect(find.text('Draw'), findsNothing);
    expect(find.text('Resign'), findsNothing);
    expect(find.text('View Result'), findsNothing);
    expect(find.byTooltip('Game options'), findsNothing);
    await tester.tap(find.text('Options'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Export PGN'), findsOneWidget);
    expect(find.text('Result'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Compact 320x568 local gameplay keeps players beside stable board and controls reachable', (tester) async {
    final boundary=GlobalKey(); final api=_FixtureApi();
    await _show(tester,const GameplayScreen(config: GameplayConfig(mode:GameModeType.passAndPlay)),
      api,boundary,width:320,height:568,scale:1.15);
    await tester.pumpAndSettle();
    final boardFinder=find.byType(ChessBoardWidget);
    final board=tester.getRect(boardFinder);
    final players=find.byType(PlayerAvatarWidget);
    expect(players,findsNWidgets(2));
    expect(board.top-tester.getRect(players.first).bottom,lessThan(16));
    expect(tester.getRect(players.last).top-board.bottom,lessThan(16));
    expect(find.text('Resign').hitTestable(),findsOneWidget);
    expect(find.text('Pass & Play'),findsOneWidget);
    expect(find.text('PRACTICE ONLY'),findsNothing);
    await tester.tap(find.text('Flip'));
    await tester.pumpAndSettle();
    expect(tester.getRect(boardFinder),board);
    expect(tester.takeException(),isNull);
    await _capture(tester,boundary,'Phase17-Android-Compact-Gameplay-320');
  });

}
