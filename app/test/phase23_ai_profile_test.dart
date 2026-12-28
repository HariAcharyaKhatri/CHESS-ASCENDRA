import 'dart:async';

import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/features/profile/ai_profile_screen.dart';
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
  testWidgets('failed AI profile has Retry, not fabricated zero; shows online and rated totals on recovery', (tester) async {
    final api = _Api();
    await tester.pumpWidget(ProviderScope(
      overrides: [appStateProvider.overrideWith(() => _Notifier(api))],
      child: const MaterialApp(home: AiProfileScreen(aiIdentityId: 'fixture')),
    ));
    await tester.pump();
    api.requests.single.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.text('Total Games: 0'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    api.requests.last.complete({
      'displayName': 'Fixture opponent', 'countryCode': 'UN',
      'rating': 1200, 'totalGames': 1, 'wins': 0, 'losses': 1, 'draws': 0,
      'onlineStats': {'games': 2, 'wins': 0, 'losses': 2, 'draws': 0},
    });
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Total Games: 2'), findsOneWidget);
    expect(find.text('Games: 1'), findsOneWidget);
  });
}
