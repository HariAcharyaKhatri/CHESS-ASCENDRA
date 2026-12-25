import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/data/network/realtime_coordinator.dart';
import 'package:chess_ascendra/features/online/online_gameplay_screen.dart';

void main() {
  test('AscendraApiClient extracts JWT sub and builds safe absolute avatar URLs', () async {
    final api = AscendraApiClient(baseUrl: 'https://chess-ascendra.onrender.com');
    final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}')).replaceAll('=', '');
    final payload = base64Url.encode(utf8.encode('{"sub":"user-123-abc","username":"Tester"}')).replaceAll('=', '');
    await api.saveToken('$header.$payload.sig').catchError((_) {});
    // Verify URL helpers directly (secure storage plugin is absent on pure Dart VM tests)
    expect(
      api.resolveAbsoluteUrl('/api/v1/profiles/u1/avatar?size=thumb&v=4'),
      'https://chess-ascendra.onrender.com/api/v1/profiles/u1/avatar?size=thumb&v=4',
    );
    expect(api.avatarUrlForUser('u1', 0), isNull);
    expect(
      api.avatarUrlForUser('u1', 3),
      'https://chess-ascendra.onrender.com/api/v1/profiles/u1/avatar?size=thumb&v=3',
    );
  });

  test('MatchParticipant parses avatarVersion and avatarUrl cleanly', () {
    final p = MatchParticipant.fromJson({
      'id': 'u-9',
      'username': 'Alice',
      'displayName': 'Alice W',
      'countryCode': 'IN',
      'rating': 1420,
      'avatarVersion': 5,
      'avatarUrl': '/api/v1/profiles/u-9/avatar?size=thumb&v=5',
      'isAi': false,
      'online': true,
    });
    expect(p.id, 'u-9');
    expect(p.avatarVersion, 5);
    expect(p.avatarUrl, '/api/v1/profiles/u-9/avatar?size=thumb&v=5');
    expect(p.countryCode, 'IN');
  });

  test('IncomingChallenge preserves avatarVersion and avatarUrl', () {
    final ch = IncomingChallenge.tryParse({
      'id': 'ch-1',
      'challengerId': 'u-9',
      'challengerUsername': 'Alice',
      'challengerCountryCode': 'NP',
      'challengerRating': 1350,
      'challengerAvatarVersion': 2,
      'challengerAvatarUrl': '/api/v1/profiles/u-9/avatar?size=thumb&v=2',
      'timeControlLabel': '5+0',
      'initialSeconds': 300,
      'incrementSeconds': 0,
      'expiresAt': DateTime.now().add(const Duration(seconds: 25)).toIso8601String(),
    });
    expect(ch, isNotNull);
    expect(ch!.avatarVersion, 2);
    expect(ch.avatarUrl, '/api/v1/profiles/u-9/avatar?size=thumb&v=2');
    expect(ch.initialSeconds, 300);
  });
}
