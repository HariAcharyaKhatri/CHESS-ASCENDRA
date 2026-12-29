import 'dart:async';

import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/features/profile/ratings_stats_screen.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Api extends AscendraApiClient {
  final requests = <Completer<Map<String, dynamic>>>[];
  @override
  Future<Map<String, dynamic>> getJson(String path,
      {Duration timeout = const Duration(seconds: 25)}) {
    final completer = Completer<Map<String, dynamic>>();
    requests.add(completer);
    return completer.future;
  }
}

class _Notifier extends AppStateNotifier {
  final _Api api;
  _Notifier(this.api);
  String owner = 'user:alice';
  @override
  String get localOwnerKey => owner;
  void switchOwner() {
    owner = 'user:bob';
    state = state.copyWith(username: 'bob');
  }
  @override
  AppState build() {
    apiClient = api;
    return AppState(
      darkMode: true, onboarded: true, sessionActive: true, isGuest: true,
      username: 'fixture', playerCode: 'fixture',
      backendUrl: 'http://localhost', backendOnline: true,
      backendStatusLabel: 'Fixture', autoRotatePassAndPlay: true,
      soundEnabled: false, aiDepthCap: 2, totalXp: 0, apBalance: 0,
      puzzleRating: 1200, puzzleStreak: 0, puzzleBestStreak: 0,
      equippedArmyId: 'standard', onlineVisualMode: 'classic',
      favoriteArmyIds: const {}, ownedArmies: const {}, botProgress: const {},
      claimedMatchIds: const {}, counters: const SavedPlayerCounters(),
      ratings: const {}, matchHistory: const [], titles: const [],
      notifications: const [], solvedPuzzleIds: const {},
      accountCreatedAt: DateTime(2026),
    );
  }
}

void main() {
  testWidgets('rating history error is distinct from successful empty history, and Retry works', (tester) async {
    final api = _Api();
    await tester.pumpWidget(ProviderScope(
      overrides: [appStateProvider.overrideWith(() => _Notifier(api))],
      child: const MaterialApp(home: RatingsStatsScreen(userId: 'target')),
    ));
    await tester.pump();
    api.requests.single.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load rating history.'), findsOneWidget);
    expect(find.text('Play ranked games to build your rating history.'), findsNothing);
    await tester.tap(find.text('Retry rating history'));
    await tester.pump();
    api.requests.last.complete({'userId': 'target', 'ratingSystem': 'category_v2', 'series': {'rapid': []}});
    await tester.pumpAndSettle();
    expect(find.text('Play ranked games to build your rating history.'), findsOneWidget);
    expect(find.text('Retry rating history'), findsNothing);
  });

  testWidgets('late history response from previous owner is ignored', (tester) async {
    final api = _Api();
    final notifier = _Notifier(api);
    await tester.pumpWidget(ProviderScope(
      overrides: [appStateProvider.overrideWith(() => notifier)],
      child: const MaterialApp(home: RatingsStatsScreen(userId: 'target')),
    ));
    await tester.pump();
    notifier.switchOwner();
    await tester.pump();
    expect(api.requests.length, 2);
    api.requests.last.complete({'userId': 'target', 'ratingSystem': 'category_v2', 'series': {'rapid': []}});
    api.requests.first.complete({'userId': 'target', 'ratingSystem': 'category_v2', 'series': {'rapid': [{'rating': 1999}]}});
    await tester.pumpAndSettle();
    expect(find.text('Play ranked games to build your rating history.'), findsOneWidget);
    expect(find.textContaining('1999'), findsNothing);
  });
}
