import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/data/network/realtime_coordinator.dart';
import 'package:chess_ascendra/domain/updates/app_update_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _FixtureApi extends AscendraApiClient {
  _FixtureApi() : super(baseUrl: 'http://127.0.0.1:1');
  Map<String, dynamic> payload = {};
  int accepts = 0;
  Map<String, dynamic>? lastBody;
  @override
  String? get authenticatedUserId => 'alice';
  @override
  Future<String?> loadToken() async => 'fixture-token';
  @override
  bool isCurrentAuth(String? token, int revision) => token == 'fixture-token';
  @override
  Future<Map<String, dynamic>> getJson(String path, {Duration timeout = const Duration(seconds: 25)}) async {
    if (path == '/friends/challenges') return payload;
    throw const ApiException(503, 'Match history unavailable');
  }
  @override
  Future<Map<String, dynamic>> postJson(String path, Map<String, dynamic> body, {Duration timeout = const Duration(seconds: 30)}) async {
    accepts++;
    lastBody = body;
    final match = _accepted()['match'];
    payload = {'incoming': [], 'recentlyAccepted': [_accepted()]};
    return {'match': match};
  }
}

Map<String, dynamic> _accepted() => {
  'challengeId': 'challenge1',
  'match': {
    'id': 'match1', 'status': 'waiting_for_players',
    'mode': 'ranked_online', 'timeControlLabel': '5+0',
    'initialSeconds': 300, 'incrementSeconds': 0,
    'whiteUserId': 'bob', 'blackUserId': 'alice',
  },
};

Map<String, dynamic> _incoming() => {
  'id': 'challenge1', 'challengerId': 'bob',
  'challengerDisplayName': 'Bob', 'mode': 'ranked',
  'expiresAt': DateTime.now().add(const Duration(seconds: 30)).toIso8601String(),
};

void main() {
  testWidgets('App-level popup above Settings/Profile, ranked accept opens one match even with REST replay', (tester) async {
    AppUpdateService.setActiveGame(false);
    final api = _FixtureApi();
    int navigations = 0;
    final rt = RealtimeCoordinator(
      apiClient: api, timeControlsProvider: () => const [],
      matchPageBuilder: (id, _) {
        navigations++;
        return Scaffold(body: Text('Match $id'));
      },
    );
    await tester.pumpWidget(MaterialApp(
      navigatorKey: RealtimeCoordinator.rootNavigatorKey,
      builder: (_, child) => GlobalChallengeHost(coordinator: rt, onOpenSocial: () {}, child: child!),
      home: const Scaffold(body: Text('Home')),
    ));
    final nav = RealtimeCoordinator.rootNavigatorKey.currentState!;
    nav.push(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Settings'))));
    await tester.pumpAndSettle();
    api.payload = {'incoming': [_incoming(), _incoming()]};
    await rt.reconcileState();
    await tester.pump();
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Bob challenged you'), findsOneWidget);
    expect(rt.pendingCount, 1);
    nav.push(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Player profile'))));
    await tester.pumpAndSettle();
    expect(find.text('Player profile'), findsOneWidget);
    expect(find.text('Bob challenged you'), findsOneWidget);
    await tester.tap(find.text('Accept ranked'));
    await tester.pumpAndSettle();
    expect(api.lastBody, {'accept': true, 'mode': 'ranked'});
    expect(api.accepts, 1);
    expect(find.text('Match match1'), findsOneWidget);
    await rt.reconcileState();
    await tester.pumpAndSettle();
    expect(navigations, 1);
    rt.dispose();
  });

  testWidgets('Sender recovers waiting match from authenticated polling without duplicate routes', (tester) async {
    AppUpdateService.setActiveGame(false);
    final api = _FixtureApi();
    int navigations = 0;
    final rt = RealtimeCoordinator(apiClient: api, timeControlsProvider: () => const [],
      matchPageBuilder: (id, _) {
        navigations++;
        return Scaffold(body: Text('Match $id'));
      });
    await tester.pumpWidget(MaterialApp(navigatorKey: RealtimeCoordinator.rootNavigatorKey,
      home: const Scaffold(body: Text('Home'))));
    RealtimeCoordinator.rootNavigatorKey.currentState!.push(
      MaterialPageRoute(builder: (_) => const Scaffold(body: Text('Settings'))));
    await tester.pumpAndSettle();
    final senderAccepted = _accepted();
    (senderAccepted['match'] as Map)['whiteUserId'] = 'alice';
    (senderAccepted['match'] as Map)['blackUserId'] = 'bob';
    api.payload = {'incoming': [], 'recentlyAccepted': [senderAccepted]};
    await rt.reconcileState();
    await tester.pumpAndSettle();
    expect(find.text('Match match1'), findsOneWidget);
    await rt.reconcileState();
    await tester.pumpAndSettle();
    expect(navigations, 1);
    rt.dispose();
  });

  testWidgets('Polling does not extend the existing eight-second popup timer', (tester) async {
    AppUpdateService.setActiveGame(false);
    final api = _FixtureApi();
    final rt = RealtimeCoordinator(apiClient: api, timeControlsProvider: () => const []);
    await tester.pumpWidget(MaterialApp(navigatorKey: RealtimeCoordinator.rootNavigatorKey,
      builder: (_, child) => GlobalChallengeHost(coordinator: rt, onOpenSocial: () {}, child: child!),
      home: const Scaffold(body: Text('Home'))));
    api.payload = {'incoming': [_incoming()]};
    await rt.reconcileState();
    await tester.pump();
    expect(rt.activePopup, isNotNull);
    await tester.pump(const Duration(seconds: 4));
    await rt.reconcileState();
    await tester.pump(const Duration(seconds: 4));
    expect(rt.activePopup, isNull);
    expect(rt.pendingCount, 1);
    await rt.reconcileState();
    await tester.pump();
    expect(rt.activePopup, isNull);
    rt.dispose();
  });

  testWidgets('Notification OFF dismisses popup without removing challenge or accepted navigation', (tester) async {
    AppUpdateService.setActiveGame(false);
    final api = _FixtureApi();
    bool notify = true;
    final rt = RealtimeCoordinator(apiClient: api, timeControlsProvider: () => const [],
      challengeNotificationsEnabled: () => notify,
      matchPageBuilder: (id, _) => Scaffold(body: Text('Match $id')));
    await tester.pumpWidget(MaterialApp(navigatorKey: RealtimeCoordinator.rootNavigatorKey,
      builder: (_, child) => GlobalChallengeHost(coordinator: rt, onOpenSocial: () {}, child: child!),
      home: const Scaffold(body: Text('Home'))));
    api.payload = {'incoming': [_incoming()]};
    await rt.reconcileState();
    await tester.pump();
    expect(rt.activePopup, isNotNull);
    notify = false;
    rt.reconcileChallengeNotifications();
    await tester.pump();
    expect(rt.activePopup, isNull);
    expect(rt.pendingCount, 1);
    api.payload = {'incoming': [{..._incoming(), 'id': 'challenge2'}]};
    await rt.reconcileState();
    expect(rt.activePopup, isNull);
    expect(rt.pendingCount, 1);
    notify = true;
    rt.reconcileChallengeNotifications();
    await rt.reconcileState();
    expect(rt.activePopup, isNull); // muted alerts are not replayed
    api.payload = {'incoming': [], 'recentlyAccepted': [_accepted()]};
    await rt.reconcileState();
    await tester.pumpAndSettle();
    expect(find.text('Match match1'), findsOneWidget);
    rt.dispose();
  });
}