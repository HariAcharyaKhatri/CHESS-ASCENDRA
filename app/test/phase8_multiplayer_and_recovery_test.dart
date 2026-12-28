import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/data/network/realtime_coordinator.dart';

void main() {
  test('IncomingChallenge filters expired challenges and parses valid payloads', () {
    final expired = IncomingChallenge.tryParse({
      'id': 'ch-expired',
      'challengerId': 'u1',
      'username': 'Alice',
      'timeControlLabel': '5+0',
      'initialSeconds': 300,
      'incrementSeconds': 0,
      'expiresAt': DateTime.now().subtract(const Duration(seconds: 5)).toIso8601String(),
    });
    expect(expired, isNull);

    final valid = IncomingChallenge.tryParse({
      'id': 'ch-valid',
      'challengerId': 'u1',
      'challengerUsername': 'Alice',
      'challengerCountryCode': 'IN',
      'challengerRating': 1425,
      'timeControlLabel': '10+0',
      'initialSeconds': 600,
      'incrementSeconds': 0,
      'expiresAt': DateTime.now().add(const Duration(seconds: 25)).toIso8601String(),
    });
    expect(valid, isNotNull);
    expect(valid!.challengerDisplayName, 'Alice');
    expect(valid.countryCode, 'IN');
    expect(valid.rating, 1425);
    expect(valid.initialSeconds, 600);
  });

  test('Server challenge timestamp avoids rejecting valid challenge on skewed device', () {
    final serverNow = DateTime.now().subtract(const Duration(minutes: 1));
    final challenge = IncomingChallenge.tryParse({
      'id': 'skewed',
      'challengerId': 'u1',
      'serverTimestampMs': serverNow.millisecondsSinceEpoch,
      'expiresAt': serverNow.add(const Duration(seconds: 30)).toIso8601String(),
    });
    expect(challenge, isNotNull);
    expect(challenge!.expiresAt.difference(DateTime.now()).inSeconds, greaterThanOrEqualTo(28));
  });

  test('RealtimeCoordinator initializes cleanly with empty queue and no recoverable match', () {
    final rt = RealtimeCoordinator(
      apiClient: AscendraApiClient(),
      timeControlsProvider: () => const [],
    );
    expect(rt.pendingCount, 0);
    expect(rt.activePopup, isNull);
    expect(rt.recoverableMatch, isNull);
    rt.dispose();
  });
}
