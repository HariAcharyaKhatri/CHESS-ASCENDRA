import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Production HTTPS/WSS Backend Client Configuration', () {
    test('defaults to Render HTTPS production URL and derives WSS realtime endpoint', () {
      final client = AscendraApiClient();
      expect(client.baseUrl, 'https://chess-ascendra.onrender.com');
      expect(client.realtimeUrl, 'wss://chess-ascendra.onrender.com');

      client.baseUrl = 'https://chess-ascendra.onrender.com///';
      expect(client.baseUrl, 'https://chess-ascendra.onrender.com');
      expect(client.realtimeUrl, 'wss://chess-ascendra.onrender.com');

      client.baseUrl = 'http://127.0.0.1:3000';
      expect(client.realtimeUrl, 'ws://127.0.0.1:3000');
    });

    test('LocalPreferences defaults to production HTTPS with no hardcoded localhost/emulator URL', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = LocalPreferences();
      final url = await prefs.getBackendUrl();
      expect(url, 'https://chess-ascendra.onrender.com');
      expect(LocalPreferences.isLocalDevUrl(url), false);
      expect(LocalPreferences.isLocalDevUrl('http://127.0.0.1:3000'), true);
      expect(LocalPreferences.isLocalDevUrl('http://10.0.2.2:3000'), true);
      expect(LocalPreferences.isLocalDevUrl('http://localhost:3000'), true);
    });
  });
}
