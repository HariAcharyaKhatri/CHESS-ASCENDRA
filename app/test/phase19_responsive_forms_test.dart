import 'dart:async';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:chess_ascendra/domain/models/game_history_entry.dart';
import 'package:chess_ascendra/domain/updates/app_update_service.dart';
import 'package:chess_ascendra/features/history/game_history_body.dart';
import 'package:chess_ascendra/features/profile/human_profile_screen.dart';
import 'package:chess_ascendra/features/profile/ai_profile_screen.dart';
import 'package:chess_ascendra/shared/widgets/post_game_actions.dart';
import 'package:chess_ascendra/shared/widgets/post_game_result_modal.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
import 'package:dartchess/dartchess.dart';
import 'package:chess_ascendra/features/profile/edit_profile_screen.dart';
import 'package:chess_ascendra/features/social/social_screens.dart';
import 'package:chess_ascendra/features/profile/profile_and_settings_screens.dart';
import 'package:chess_ascendra/shared/widgets/form_field_caption.dart';
import 'package:chess_ascendra/shared/widgets/ascendra_logo.dart';
import 'package:chess_ascendra/shared/widgets/country_flag_widget.dart';
import 'package:chess_ascendra/shared/widgets/piece_asset_widget.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'dart:io' as io;
import 'dart:ui' as ui;

import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/data/network/realtime_coordinator.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/features/home/home_and_play_screens.dart';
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
  String get localOwnerKey => fixture.fixtureUserId == null ? 'guest' : 'user:${fixture.fixtureUserId}';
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
      username: 'synthetic_player_123456',
      displayName: 'Synthetic Long Display Name',
      firstName: 'Alexandria', lastName: 'Montgomery',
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
      matchHistory: fixture.localHistory,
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
  final dir = io.Platform.environment['ASC_PHASE19_CAPTURE_DIR'];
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
  @override
  bool isCurrentAuth(String? token, int revision) => token == 'fixture' && revision == authRevision;
  List<StoredMatchSummary> localHistory = [];
  List<Map<String, dynamic>> remoteHistory = [];
  int recentCalls = 0;
  final Completer<Map<String, dynamic>> firstFriends = Completer();
  final Completer<Map<String, dynamic>> firstSearch = Completer();
  int friendCalls = 0;
  bool profileFails = true;
  bool richSocial = false;

  @override
  Future<Map<String, dynamic>> getJson(String path, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    if (path == '/profiles/self/matches?page=1&limit=4&historyOnly=true') {
      recentCalls++;
      return {'matches': remoteHistory};
    }
    if (path == '/profiles/self/matches?page=1&limit=50&historyOnly=true') {
      return {'matches': remoteHistory, 'total': remoteHistory.length};
    }
    if (path == '/friends') {
      friendCalls++;
      if (friendCalls == 1) return firstFriends.future;
      return {'friends': <Map<String, dynamic>>[]};
    }
    if (path == '/friends/requests') {
      return {'incoming': richSocial ? [
      {'id':'request-1','username':'FriendRequestLongUsername','playerCode':'ASC-SYNTHETIC'},
    ] : []};
    }
    if (path == '/friends/challenges') {
      return {'incoming': richSocial ? [
      {'id':'challenge-1','challengerId':'friend-a','username':'long_friend_username_001',
       'displayName':'Synthetic Long Challenging Player','countryCode':'IN','mode':'ranked',
       'timeControlLabel':'10+5','status':'pending',
       'expiresAt':DateTime.now().add(const Duration(seconds:120)).toIso8601String()},
    ] : [], 'outgoing': []};
    }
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

class _ConnectedFixture extends RealtimeCoordinator {
  _ConnectedFixture(AscendraApiClient api)
      : super(apiClient: api, timeControlsProvider: () => const []);
  bool _fixtureConnected = false;
  @override
  bool get connected => _fixtureConnected;
  void setConnected(bool next) {
    _fixtureConnected = next;
    notifyListeners();
  }
}

Future<void> _show(WidgetTester tester, Widget child, _FixtureApi api,
    GlobalKey boundary, {double width=390, double height=844, double scale=1}) async {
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
    overrides:[bootstrapProvider.overrideWithValue(boot),appStateProvider.overrideWith(()=>_PreviewNotifier(api))],
    child: RepaintBoundary(key: boundary, child:MaterialApp(
      debugShowCheckedModeBanner:false, theme: AscendraTheme.fromPaletteId(AscendraThemeId.midnightBlue),
      home:child))));
  await tester.pump();
}


final _friendFixtures = <Map<String, dynamic>>[
  {'id':'a','username':'long_friend_username_001','countryCode':'IN','online':true},
  {'id':'b','username':'no_spaces_chess_name_002','countryCode':'NP','online':false},
  {'id':'c','username':'previewsamplefriend003','countryCode':'US','online':true},
  {'id':'d','username':'friendly_chess_player_04','countryCode':'GB','online':false},
];

Finder _caption(String label) => find.byKey(ValueKey('field-caption-$label'));
Finder _control(String label) => find.descendant(
  of:find.ancestor(of:_caption(label),matching:find.byType(FormFieldCaption)),
  matching:find.byType(TextField));
void _assertSeparated(WidgetTester tester,String label,double width) {
  final caption=tester.getRect(_caption(label));
  final control=tester.getRect(_control(label));
  expect(caption.bottom,lessThan(control.top),reason:'$label caption must stay above the control');
  expect(caption.left,greaterThanOrEqualTo(0));
  expect(caption.right,lessThanOrEqualTo(width));
  expect(control.right,lessThanOrEqualTo(width));
  expect(control.left,greaterThanOrEqualTo(0));
  final decoration=tester.widget<TextField>(_control(label)).decoration;
  expect(decoration?.labelText,isNull,reason:'$label must not be drawn on the border');
}
Finder _verticalScroll() => find.byWidgetPredicate((w)=>w is Scrollable &&
  w.axisDirection==AxisDirection.down).first;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    driftRuntimeOptions.dontWarnAboutMultipleDatabases=true;
  });
  setUpAll(() async {
    for(final entry in {
      'DMSans':'assets/fonts/DMSans-Variable.ttf',
      'Fraunces':'assets/fonts/Fraunces-Variable.ttf',
      'MaterialIcons':'build/unit_test_assets/fonts/MaterialIcons-Regular.otf',
    }.entries){
      final file=io.File(entry.value);
      if(!file.existsSync())continue;
      final loader=FontLoader(entry.key)..addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      await loader.load();
    }
  });

  for(final (width,height,scale) in [(320.0,568.0,1.0),(360.0,760.0,1.3),(390.0,844.0,1.0),(320.0,568.0,1.6)]) {
    testWidgets('Edit Profile $width px scale $scale: captions, values and optional names never overlap',(tester) async {
      final api=_FixtureApi();final boundary=GlobalKey();
      await _show(tester,const EditProfileScreen(),api,boundary,width:width,height:height,scale:scale);
      await tester.pumpAndSettle();
      for(final label in ['Username','Display Name','First Name (optional)','Last Name (optional)',
        'Short Bio','Favorite Opening (optional)','Location (optional, manual only)']){
        await tester.ensureVisible(_caption(label));
        await tester.pumpAndSettle();
        _assertSeparated(tester,label,width);
      }
      final first=tester.getRect(_control('First Name (optional)'));
      final lastCaption=tester.getRect(_caption('Last Name (optional)'));
      expect(lastCaption.top,greaterThan(first.bottom),reason:'Optional names stack at phone widths');
      await tester.ensureVisible(_caption('Username'));
      await tester.pumpAndSettle();
      await tester.enterText(_control('Username'),'bad name');
      await tester.pumpAndSettle();
      expect(find.text('Spaces are not allowed in usernames.'),findsOneWidget);
      _assertSeparated(tester,'Username',width);
      final error=tester.getRect(find.text('Spaces are not allowed in usernames.'));
      expect(error.bottom,lessThan(tester.getRect(_caption('Display Name')).top));
      await tester.enterText(_control('Username'),'synthetic_player_123456');
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(tester.takeException(),isNull);
      if (width==390 || (width==320 && scale==1)) {
        await tester.ensureVisible(_caption('Username'));
        await tester.pumpAndSettle();
        await _capture(tester,boundary,'Phase19-Android-EditProfile-${width.toInt()}');
        await tester.ensureVisible(_caption('Last Name (optional)'));
        await tester.pumpAndSettle();
        await _capture(tester,boundary,'Phase19-Android-EditProfile-Optional-${width.toInt()}');
      }
    });
  }

  for(final (width,height,scale) in [(320.0,568.0,1.0),(360.0,760.0,1.3),(390.0,844.0,1.0),(320.0,568.0,1.6)]) {
    testWidgets('Home $width px scale $scale: all cards and full friend labels fit',(tester) async {
      final api=_FixtureApi();
      final boundary=GlobalKey();
      await _show(tester,HomeScreen(onOpenPlay:(){},onOpenKingdoms:(){},onOpenSocial:(){},onOpenProfile:(){}),
        api,boundary,width:width,height:height,scale:scale);
      api.firstFriends.complete({'friends':_friendFixtures});
      await tester.pumpAndSettle();
      for(final label in ['PRACTICE','KINGDOMS · 0/27']) {
        final f=find.text(label);
        expect(f,findsOneWidget);
        final r=tester.getRect(f);
        expect(r.left,greaterThanOrEqualTo(0));
        expect(r.right,lessThanOrEqualTo(width));
      }
      expect(find.text('GAME REVIEW'), findsNothing);
      if(width==390 || (width==320 && scale==1)){
        await _capture(tester,boundary,'Phase19-Android-Home-${width.toInt()}');
      }
      await tester.scrollUntilVisible(find.byKey(const ValueKey('home-friend-a')),120,scrollable:_verticalScroll());
      await tester.pumpAndSettle();
      for(final f in _friendFixtures) {
        final finder=find.byKey(ValueKey('home-friend-${f['id']}'));
        expect(finder,findsOneWidget);
        final text=tester.widget<Text>(finder);
        expect(text.data,f['username']);
        expect(text.maxLines,isNull,reason:'No clipped usernames');
        expect(tester.getRect(finder).left,greaterThanOrEqualTo(0));
        expect(tester.getRect(finder).right,lessThanOrEqualTo(width));
      }
      expect(tester.takeException(),isNull);
      if(width==390 || (width==320 && scale==1)){
        await _capture(tester,boundary,'Phase19-Android-Home-Friends-${width.toInt()}');
      }
    });
  }

  testWidgets('Home retries failed REST friends and recent history on reconnect', (tester) async {
    final api = _FixtureApi()..fixtureUserId = 'self';
    final rt = _ConnectedFixture(api);
    addTearDown(rt.dispose);
    await _show(tester, HomeScreen(onOpenPlay: () {}, onOpenKingdoms: () {},
      onOpenSocial: () {}, onOpenProfile: () {}, realtime: rt),
      api, GlobalKey());
    api.firstFriends.completeError(StateError('Offline'));
    await tester.pumpAndSettle();
    expect(api.friendCalls, 1);
    final originalRecentCalls = api.recentCalls;
    // Home hides unavailable friends; reconnect must still retry the request.
    expect(find.text('Could not load friends.'), findsNothing);
    expect(find.text('Friends'), findsNothing);
    rt.setConnected(true);
    await tester.pumpAndSettle();
    expect(api.friendCalls, 2);
    expect(api.recentCalls, greaterThan(originalRecentCalls));
    expect(find.text('Could not load friends.'), findsNothing);
    await tester.scrollUntilVisible(find.text('Add friends to play live 1v1'), 120, scrollable: _verticalScroll());
    expect(find.text('Add friends to play live 1v1'), findsOneWidget);
    rt.setConnected(true);
    await tester.pumpAndSettle();
    expect(api.friendCalls, 2, reason: 'duplicate realtime events are not another reload');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home uses compact opponent-only history rows, no duplicate result card', (tester) async {
    final api = _FixtureApi()..fixtureUserId = 'self'..cachedAvatarVersion = 9;
    api.localHistory = [StoredMatchSummary(
      id: 'recent-game', mode: 'Ranked Online',
      whiteName: 'synthetic_player_123456', blackName: 'Longopponentname_abcdefghijk',
      result: '1-0', terminationReason: 'checkmate', pgn: '', finalFen: '',
      uciMoves: const ['e2e4', 'd7d5'], playedAt: DateTime.utc(2026,12,28),
      historyMetadata: const {'playerColor':'white'},
    )];
    // Older local record has no participant photos/flags. Server provides
    // trustworthy identifiers without manipulating the local replay.
    api.remoteHistory = [{
      'id':'recent-game','status':'completed','mode':'ranked_online',
      'whiteUserId':'self','blackUserId':'opponent','outcome':'white_win',
      'completedAt':'2026-12-28T00:00:00Z','createdAt':'2026-12-28T00:00:00Z',
      'initialSeconds':60,'incrementSeconds':1,'timeControlLabel':'1+1',
      'historyAccuracyVersion':GameReviewService.accuracyFormulaVersion,
      'whiteAccuracy':81.8,'blackAccuracy':92.4,'timeCategory':'bullet',
      'participants':{
        'white':{'id':'self','username':'synthetic_player_123456','displayName':'synthetic_player_123456','countryCode':'IN','avatarVersion':4},
        'black':{'id':'opponent','username':'Longopponentname_abcdefghijk','displayName':'Long opponent display name','countryCode':'NP','avatarVersion':3},
      }
    }];
    final boundary = GlobalKey();
    await _show(tester, HomeScreen(onOpenPlay:(){},onOpenKingdoms:(){},onOpenSocial:(){},onOpenProfile:(){}),
      api, boundary, width:320, height:568, scale:1.6);
    api.firstFriends.complete({'friends': []});
    await tester.pumpAndSettle();
    expect(find.text('GAME REVIEW'), findsNothing);
    expect(find.text('Victory'), findsNothing);
    final headerAvatar = tester.widget<PlayerAvatarWidget>(find.byKey(const ValueKey('home-profile-avatar')));
    expect(headerAvatar.avatarUrl, endsWith('/self/avatar?size=thumb&v=9'));
    expect(find.byKey(const ValueKey('home-profile-country')), findsNothing);
    final row = find.byKey(const ValueKey('home-recent-game-recent-game'));
    await tester.scrollUntilVisible(row, 140, scrollable:_verticalScroll());
    await tester.pumpAndSettle();
    expect(api.recentCalls, greaterThanOrEqualTo(1));
    expect(row, findsOneWidget);
    final rowFlags = tester.widgetList<CountryFlagWidget>(find.descendant(of:row,matching:find.byType(CountryFlagWidget)));
    expect(rowFlags.map((flag)=>flag.countryCode), ['NP']);
    final rowPhotos = tester.widgetList<Image>(find.descendant(of:row,matching:find.byType(Image)));
    expect(rowPhotos.where((im)=>im.image is NetworkImage).map((im)=>(im.image as NetworkImage).url),
      ['http://127.0.0.1:3000/api/v1/profiles/opponent/avatar?size=thumb&v=3']);
    expect(find.descendant(of:row,matching:find.text('81.8')), findsOneWidget);
    expect(find.descendant(of:row,matching:find.text('92.4')), findsNothing);
    expect(find.descendant(of:row,matching:find.byKey(const ValueKey('history-profile-white'))), findsNothing);
    expect(find.descendant(of:row,matching:find.byKey(const ValueKey('history-profile-black'))), findsNothing);
    final opponentText = find.descendant(of:row,matching:find.byKey(const ValueKey('history-opponent-name')));
    expect(tester.widget<Text>(opponentText).textSpan?.toPlainText(), contains('Longopponentname_abcdefghijk'));
    expect(tester.widget<Text>(opponentText).textSpan?.toPlainText(), isNot(contains('synthetic_player_123456')));
    expect(tester.takeException(), isNull);
    await _capture(tester,boundary,'Phase22-Android-RecentGames-320-large');
    // Even the opponent's username opens the replay, never a profile.
    await tester.tap(opponentText);
    await tester.pumpAndSettle();
    expect(find.byType(GameReplayScreen), findsOneWidget);
    expect(find.byType(ChessBoardWidget), findsOneWidget);
    // History opens at the recorded final position, with all five controls.
    final replayBoard = tester.widget<ChessBoardWidget>(find.byType(ChessBoardWidget));
    expect(replayBoard.board.pieceAt(Square.e2), isNull);
    expect(replayBoard.board.pieceAt(Square.d7), isNull);
    expect(replayBoard.board.pieceAt(Square.e4)?.role, Role.pawn);
    expect(replayBoard.board.pieceAt(Square.d5)?.role, Role.pawn);
    expect(find.byType(GameActionButton), findsNWidgets(5));
    expect(find.byTooltip('Game options'), findsNothing);
    expect(find.byKey(const ValueKey('terminal-winner-badge')), findsOneWidget);
    expect(find.byKey(const ValueKey('terminal-loser-badge')), findsOneWidget);
    await tester.tap(find.byTooltip('Previous move'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('terminal-winner-badge')), findsNothing);
    await tester.tap(find.byTooltip('Next move'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('terminal-winner-badge')), findsOneWidget);
    expect(find.text('Starting position'), findsNothing);
    expect(find.text('Game Details'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('See more'));
    await tester.tap(find.text('See more'));
    await tester.pump();
    await tester.runAsync(() async { await Future<void>.delayed(const Duration(milliseconds: 150)); });
    await tester.pumpAndSettle();
    expect(find.text('Game History'), findsOneWidget);
    expect(find.byType(CompactGameHistoryRow), findsOneWidget);
    expect(find.text('81.8'), findsOneWidget);
    expect(find.text('92.4'), findsNothing);

  });

  testWidgets('Profile photo keeps a visible fallback before the first network frame and on error', (tester) async {
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:PlayerAvatarWidget(
      resolver:PieceAssetResolver(availableAssets:const {}),
      avatarUrl:'http://127.0.0.1:3000/profile-photo',
    ))));
    expect(find.byType(PieceAssetWidget), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byType(PieceAssetWidget), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Actual sign-in screen uses external captions at large text',(tester) async {
    final api=_FixtureApi();final boundary=GlobalKey();
    await _show(tester,const AuthScreen(),api,boundary,width:320,height:568,scale:1.6);
    await tester.pumpAndSettle();
    for(final label in ['Email','Password (min 8 chars)']){
      await tester.scrollUntilVisible(_caption(label),100,scrollable:_verticalScroll());
      await tester.pumpAndSettle();
      _assertSeparated(tester,label,320);
    }
    expect(tester.takeException(),isNull);
  });
  testWidgets('Social friend names, request buttons and ranked challenge actions reflow on small large-text screen',(tester) async {
    final api=_FixtureApi()..richSocial=true;final boundary=GlobalKey();
    await _show(tester,const SocialScreen(),api,boundary,width:320,height:568,scale:1.6);
    api.firstFriends.complete({'friends':_friendFixtures});
    await tester.pumpAndSettle();
    expect(find.text('FriendRequestLongUsername'),findsOneWidget);
    await tester.ensureVisible(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(find.text('Accept').hitTestable(),findsOneWidget);
    expect(find.text('Decline').hitTestable(),findsOneWidget);
    await tester.scrollUntilVisible(find.text('long_friend_username_001'),140,scrollable:_verticalScroll());
    await tester.pumpAndSettle();
    expect(find.text('long_friend_username_001'),findsOneWidget);
    expect(tester.widget<Text>(find.text('long_friend_username_001')).maxLines,isNull);
    expect(tester.takeException(),isNull);
    await tester.tap(find.text('Challenges'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Accept rated'));
    await tester.pumpAndSettle();
    expect(find.text('Accept rated').hitTestable(),findsOneWidget);
    expect(find.text('Decline').hitTestable(),findsOneWidget);
    expect(tester.takeException(),isNull);
    await _capture(tester,boundary,'Phase19-Android-Social-Challenge-320-large');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('Actual profile banner wraps full long account names at 320px and large scale',(tester) async {
    final api=_FixtureApi();final boundary=GlobalKey();
    await _show(tester,const ProfileScreen(),api,boundary,width:320,height:568,scale:1.6);
    api.firstFriends.complete({'friends':_friendFixtures});
    await tester.pumpAndSettle();
    expect(find.text('Synthetic Long Display Name'),findsOneWidget);
    expect(find.text('@synthetic_player_123456'),findsOneWidget);
    expect(tester.widget<Text>(find.text('Synthetic Long Display Name')).maxLines,isNull);
    expect(tester.widget<Text>(find.text('@synthetic_player_123456')).maxLines,isNull);
    expect(tester.takeException(),isNull);
    await _capture(tester,boundary,'Phase19-Android-Profile-320-large');
  });


  testWidgets('completed-game actions share exactly five separate targets', (tester) async {
    var options = 0, review = 0, analysis = 0, back = 0, forward = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PostGameActions(
      onOptions: () => options++, onReview: () => review++, onAnalysis: () => analysis++,
      onBack: () => back++, onForward: () => forward++,
    ))));
    await tester.tap(find.text('Options'));
    await tester.tap(find.text('Game Review'));
    await tester.tap(find.text('Analysis'));
    await tester.tap(find.text('Back'));
    await tester.tap(find.text('Forward'));
    expect([options, review, analysis, back, forward], [1, 1, 1, 1, 1]);
    expect(find.byType(GameActionButton), findsNWidgets(5));
    expect(find.text('Draw'), findsNothing);
    expect(find.text('Resign'), findsNothing);
    expect(find.text('View Result'), findsNothing);
  });

  for (final (title, score, win, draw, expected) in [
    ('Victory', '1-0', true, false, 'You Won!'),
    ('Defeat', '0-1', false, false, 'You Lost'),
    ('Draw', '1/2-1/2', false, true, 'Draw'),
  ]) {
    testWidgets('mobile completed $title uses the same reference panel and controls', (tester) async {
      await _show(tester, Builder(builder: (context) => Scaffold(body: TextButton(
        onPressed: () => showPostGameResultModal(context,
          data: PostGameResultData(title: title, score: score,
            terminationReason: 'Completed', matchClassification: 'Ranked · 1+1',
            whiteName: 'Player', blackName: 'Opponent', isVictory: win, isDraw: draw,
            ratingBefore: 1200, ratingAfter: win ? 1208 : 1192,
            totalMoves: 1, pgn: '1. e4 e5', reducedMotion: true),
          matchOwner: 'guest', playerSide: Side.white, reviewAvailable: false,
          onGameReview: () {}, onRematch: () {}, onNewGame: () {}, onReturnHome: () {},
          newGameLabel: 'New 1+1',
        ), child: const Text('Open result')))), _FixtureApi(), GlobalKey(),
        width: 390, height: 844);
      await tester.tap(find.text('Open result'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('match-result-fullscreen')), findsOneWidget);
      expect(find.text(expected), findsOneWidget);
      expect(find.byTooltip('Share game'), findsOneWidget);
      expect(find.text('Rematch'), findsOneWidget);
      expect(find.text('New 1+1'), findsOneWidget);
      expect(find.byKey(const ValueKey('result-pinned-review')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Close result'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('match-result-fullscreen')), findsNothing);
    });
  }

  testWidgets('reference result preserves pinned review and animates verified Elo after settlement', (tester) async {
    PostGameResultData result(bool pending) => PostGameResultData(
      title: 'Victory', score: '1-0', terminationReason: 'You won by timeout',
      matchClassification: 'Ranked · 1+1', whiteName: 'Player', blackName: 'Opponent',
      isVictory: true, totalMoves: 2, pgn: pending ? '' : '1. e4 e5',
      ratingBefore: 1200, ratingAfter: pending ? null : 1208,
      xpAwarded: pending ? 0 : 25, settlementPending: pending,
    );
    final live = ValueNotifier<PostGameResultData?>(result(true));
    addTearDown(live.dispose);
    await _show(tester, Builder(builder: (context) => Scaffold(body: TextButton(
      onPressed: () => showPostGameResultModal(context, data: live.value!, liveData: live,
        matchOwner: 'guest', playerSide: Side.white, reviewAvailable: false,
        onGameReview: () {}, onRematch: () {}, onNewGame: () {}, onReturnHome: () {}),
      child: const Text('Open live result')))), _FixtureApi(), GlobalKey(), width: 390, height: 844);
    await tester.tap(find.text('Open live result'));
    await tester.pumpAndSettle();
    expect(find.text('You Won!'), findsOneWidget);
    expect(find.text('1200'), findsOneWidget);
    expect(find.text('+25 XP'), findsNothing);
    final footer = tester.getRect(find.byKey(const ValueKey('result-pinned-review')));
    live.value = result(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('1208'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('1208'), findsOneWidget);
    expect(find.text('+25 XP'), findsOneWidget);
    expect(tester.getRect(find.byKey(const ValueKey('result-pinned-review'))), footer);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final isAi in [false, true]) {
    testWidgets('history result opens recorded ${isAi ? 'AI' : 'human'} opponent profile', (tester) async {
      AppUpdateService.setActiveGame(false);
      final match = StoredMatchSummary(id: 'profile-result', mode: 'Ranked Online',
        whiteName: 'Opponent', blackName: 'Player', result: '0-1',
        terminationReason: 'resignation', pgn: '[Result "0-1"]',
        finalFen: Chess.initial.fen, uciMoves: const [], playedAt: DateTime.utc(2026));
      final entry = GameHistoryEntry(match, playerSide: Side.black, metadata: {
        if (isAi) 'whiteAiIdentityId': 'recorded-ai' else 'whiteUserId': 'recorded-human',
      });
      await _show(tester, GameReplayScreen(entry: entry, owner: 'guest', startAtEnd: true),
        _FixtureApi(), GlobalKey(), width: 390, height: 844);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Result'));
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('match-result-fullscreen'));
      expect(panel, findsOneWidget);
      await tester.tap(find.descendant(of: panel, matching: find.text('Opponent')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      if (isAi) {
        final screen = tester.widget<AiProfileScreen>(find.byType(AiProfileScreen));
        expect(screen.aiIdentityId, 'recorded-ai');
      } else {
        final screen = tester.widget<HumanProfileScreen>(find.byType(HumanProfileScreen));
        expect(screen.userId, 'recorded-human');
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('history replay uses recorded side and steps without analyzing until requested', (tester) async {
    AppUpdateService.setActiveGame(false);
    addTearDown(() => AppUpdateService.setActiveGame(false));
    final entry = GameHistoryEntry(StoredMatchSummary(
      id: 'replay', mode: 'Ranked Online', whiteName: 'White player',
      blackName: 'Black player', result: '0-1', terminationReason: 'resignation',
      pgn: '', initialFen: Chess.initial.fen, finalFen: '',
      playedAt: DateTime.utc(2026), uciMoves: const ['e2e4','e7e5'],
    ), playerSide: Side.black, metadata: const {'initialSeconds': 60, 'timeControlLabel': '1+1'});
    var calls = 0;
    await _show(tester, GameReplayScreen(entry: entry, owner: 'guest',
      positionLineLoader: (_) async {
        calls++;
        return const [MoveAlternative(uci: 'e7e5', san: 'e5', evalWhiteCp: 21, pvUci: ['e7e5'])];
      }), _FixtureApi(), GlobalKey(), width: 320, height: 568, scale: 1.15);
    await tester.pumpAndSettle();
    ChessBoardWidget board() => tester.widget(find.byType(ChessBoardWidget));
    expect(board().flipped, isTrue);
    expect(board().board.pieceAt(Square.e2)?.role, Role.pawn);
    expect(calls, 0);
    await tester.tap(find.byTooltip('Next move'));
    await tester.pumpAndSettle();
    expect(board().board.pieceAt(Square.e4)?.role, Role.pawn);
    expect(board().board.pieceAt(Square.e2), isNull);
    final rect = tester.getRect(find.byKey(const ValueKey('history-replay-board')));
    await tester.tap(find.byTooltip('Previous move'));
    await tester.pumpAndSettle();
    expect(board().board.pieceAt(Square.e2)?.role, Role.pawn);
    expect(tester.getRect(find.byKey(const ValueKey('history-replay-board'))), rect);
    expect(calls, 0);
    await tester.tap(find.byTooltip('Next move'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Analysis'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('+0.21'), findsWidgets);
    expect(find.textContaining('e5'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('analysis accepts board taps for both sides, branches, and restores original moves', (tester) async {
    AppUpdateService.setActiveGame(false);
    addTearDown(() => AppUpdateService.setActiveGame(false));
    final entry = GameHistoryEntry(StoredMatchSummary(
      id: 'variation', mode: 'Ranked Online', whiteName: 'A', blackName: 'B',
      result: '1-0', terminationReason: 'resignation', pgn: '', finalFen: '',
      uciMoves: const ['e2e4', 'e7e5'], playedAt: DateTime.utc(2026),
    ), playerSide: Side.white);
    final fens = <String>[];
    await _show(tester, GameReplayScreen(entry: entry, owner: 'guest', startAnalysis: true,
      onReview: (_) {}, positionLineLoader: (fen) async { fens.add(fen); return const []; }),
      _FixtureApi(), GlobalKey(), width: 390, height: 844);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    ChessBoardWidget board() => tester.widget(find.byType(ChessBoardWidget));
    Future<void> play(Square from, Square to) async {
      final rect = tester.getRect(find.byKey(const ValueKey('chess-board-grid')));
      final unit = (rect.width - 4) / 8;
      Offset at(Square square) => Offset(rect.left + 2 + (square.file.value + .5) * unit,
        rect.top + 2 + (7 - square.rank.value + .5) * unit);
      await tester.tapAt(at(from)); await tester.pump();
      await tester.tapAt(at(to)); await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }
    expect(board().interactive, isTrue);
    await play(Square.d2, Square.d4);
    expect(board().board.pieceAt(Square.d4)?.role, Role.pawn);
    expect(board().board.pieceAt(Square.e2)?.role, Role.pawn);
    await play(Square.d7, Square.d5);
    expect(board().board.pieceAt(Square.d5)?.role, Role.pawn);
    await tester.tap(find.byTooltip('Previous move'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(board().board.pieceAt(Square.d7)?.role, Role.pawn);
    await play(Square.g8, Square.f6);
    expect(board().board.pieceAt(Square.f6)?.role, Role.knight);
    expect(board().board.pieceAt(Square.d7)?.role, Role.pawn);
    expect(find.byTooltip('Next move'), findsOneWidget);
    expect(fens.length, greaterThanOrEqualTo(3));
    await tester.tap(find.text('Return to recorded game'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(board().board.pieceAt(Square.d2)?.role, Role.pawn);
    await tester.tap(find.byTooltip('Next move'));
    await tester.pumpAndSettle();
    expect(board().board.pieceAt(Square.e4)?.role, Role.pawn);
    expect(entry.match.uciMoves, ['e2e4', 'e7e5']);
    await tester.tap(find.byTooltip('Options'));
    await tester.pumpAndSettle();
    expect(find.text('New Game'), findsOneWidget);
    expect(find.text('Share Game'), findsOneWidget);
    expect(find.text('Export PGN'), findsOneWidget);
    expect(find.text('Finish vs Computer'), findsOneWidget);
    await tester.tap(find.text('Flip Board'));
    await tester.pumpAndSettle();
    expect(board().flipped, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('analysis cannot start during a real active game', (tester) async {
    AppUpdateService.setActiveGame(true);
    addTearDown(() => AppUpdateService.setActiveGame(false));
    var calls = 0;
    final entry = GameHistoryEntry(StoredMatchSummary(
      id: 'blocked', mode: 'Ranked Online', whiteName: 'A', blackName: 'B',
      result: '1-0', terminationReason: 'resignation', pgn: '', finalFen: '',
      uciMoves: const ['e2e4'], playedAt: DateTime.utc(2026),
    ));
    await _show(tester, GameReplayScreen(entry: entry, owner: 'guest', startAnalysis: true,
      positionLineLoader: (_) async { calls++; return const []; }), _FixtureApi(), GlobalKey());
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(tester.widget<ChessBoardWidget>(find.byType(ChessBoardWidget)).interactive, isFalse);
    expect(find.text('Analysis is disabled during an active game.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });


  testWidgets('compact black-side row shows own accuracy and every part opens the game', (tester) async {
    final entry=GameHistoryEntry(StoredMatchSummary(
      id: 'black-history', mode: 'Ranked Online', whiteName: 'Opponent display',
      blackName: 'Self name', result: '0-1', terminationReason: 'resignation',
      pgn: '', finalFen: '', uciMoves: const ['e2e4','e7e5'], playedAt: DateTime.utc(2026),
    ), playerSide: Side.black, metadata: const {
      'historyAccuracyVersion': GameReviewService.accuracyFormulaVersion,
      'whiteAccuracy': 95.1, 'blackAccuracy': 72.6, 'whiteUsername':'opponent_username',
      'whiteRatingBefore': 1400, 'timeCategory':'bullet',
    });
    var opened=0;
    await _show(tester, CompactGameHistoryRow(entry: entry, owner:'guest',
      onTap:()=>opened++), _FixtureApi(), GlobalKey(), width:320, height:568);
    await tester.pumpAndSettle();
    expect(find.text('72.6'), findsOneWidget);
    expect(find.text('95.1'), findsNothing);
    for(final key in ['history-opponent-name','history-result-badge','history-own-accuracy']) {
      await tester.tap(find.byKey(ValueKey(key)));
    }
    expect(opened,3);
    expect(tester.takeException(),isNull);
  });

}
