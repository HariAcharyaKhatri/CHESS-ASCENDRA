import 'dart:async';
import 'package:chess_ascendra/features/profile/edit_profile_screen.dart';
import 'package:chess_ascendra/features/social/social_screens.dart';
import 'package:chess_ascendra/features/profile/profile_and_settings_screens.dart';
import 'package:chess_ascendra/shared/widgets/form_field_caption.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'dart:io' as io;
import 'dart:ui' as ui;

import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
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
  final Completer<Map<String, dynamic>> firstFriends = Completer();
  final Completer<Map<String, dynamic>> firstSearch = Completer();
  int friendCalls = 0;
  bool profileFails = true;
  bool richSocial = false;

  @override
  Future<Map<String, dynamic>> getJson(String path, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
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
      for(final label in ['PRACTICE','KINGDOMS · 0/27','GAME REVIEW']) {
        final f=find.text(label);
        expect(f,findsOneWidget);
        final r=tester.getRect(f);
        expect(r.left,greaterThanOrEqualTo(0));
        expect(r.right,lessThanOrEqualTo(width));
      }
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

}
