import 'dart:async';
import 'dart:io' as native;

import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/features/online/online_gameplay_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:socket_io_client/socket_io_client.dart' as io;

class _RealHttpOverrides extends native.HttpOverrides {}

class _HealthFixtureApi extends AscendraApiClient {
  final int firstStatus;
  int calls = 0;
  _HealthFixtureApi(this.firstStatus) : super(baseUrl: 'https://fixture.invalid');
  @override
  Future<Map<String, dynamic>> getJson(String path, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    calls++;
    if (calls == 1) throw ApiException(firstStatus, 'Fixture response');
    return {'status': 'ok'};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('cold-start HTTP 503 health retry is shared with concurrent callers', (tester) async {
    final api = _HealthFixtureApi(503);
    final notices = <String>[];
    final first = api.checkHealth(onStatus: notices.add);
    final second = api.checkHealth();
    await tester.pump();
    expect(api.calls, 1);
    expect(notices.single, contains('Waking up'));
    await tester.pump(const Duration(seconds: 2));
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(api.calls, 2);
  });

  testWidgets('rate-limit retry is bounded and authentication failures do not retry', (tester) async {
    final busy = _HealthFixtureApi(429);
    final probe = busy.checkHealth();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(busy.calls, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(await probe, isTrue);
    expect(busy.calls, 2);
    final unauthorized = _HealthFixtureApi(401);
    expect(await unauthorized.checkHealth(), isFalse);
    expect(unauthorized.calls, 1);
  });

  test('native handshake explicitly supplies the default TLS and cleartext ports, preserving custom port and query', () {
    final secure = AscendraApiClient.normalizeWebSocketHandshakeUri(
      Uri.parse('wss://example.invalid/socket.io/?EIO=4&transport=websocket'),
    );
    expect(secure.port, 443);
    expect(secure.hasPort, isTrue);
    expect(secure.scheme, 'wss');
    expect(secure.queryParameters['transport'], 'websocket');
    expect(AscendraApiClient.normalizeWebSocketHandshakeUri(
      Uri.parse('ws://example.invalid/socket.io/'),
    ).port, 80);
    final custom = Uri.parse('ws://127.0.0.1:8081/socket.io/');
    expect(AscendraApiClient.normalizeWebSocketHandshakeUri(custom), custom);
  });

  test('REST proxy HTML and WebSocket HTTP errors preserve failure meaning', () {
    expect(
      () => AscendraApiClient.decodeResponse(http.Response('<html>rate limit</html>', 429)),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 429)),
    );
    expect(
      () => AscendraApiClient.decodeResponse(http.Response('Unavailable', 503)),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 503)),
    );
    expect(
      AscendraApiClient.connectionErrorMessage(const native.WebSocketException('HTTP 429', 429)),
      contains('temporarily busy'),
    );
    expect(
      AscendraApiClient.connectionErrorMessage(const native.WebSocketException('HTTP 503', 503)),
      contains('waking up'),
    );
    final friendly = AscendraApiClient.connectionErrorMessage(
      'WebSocketException: Connection to https://example.invalid:0/socket.io was not upgraded',
    );
    expect(friendly, contains('Reconnecting'));
    expect(friendly, isNot(contains('https:')));
  });

  test('known upgrade status takes precedence over unrelated digits in URL', () {
    expect(
      AscendraApiClient.connectionErrorMessage(const native.WebSocketException(
        'Connection to http://127.0.0.1:42901/socket.io was not upgraded', 503,
      )),
      contains('waking up'),
    );
    expect(
      AscendraApiClient.connectionErrorMessage(const native.WebSocketException(
        'Connection to http://127.0.0.1:50301/socket.io was not upgraded', 429,
      )),
      contains('temporarily busy'),
    );
    expect(
      AscendraApiClient.connectionErrorMessage(
        'WebSocketException: Connection to http://127.0.0.1:429/socket.io was not upgraded',
      ),
      contains('Reconnecting'),
    );
    expect(
      AscendraApiClient.connectionErrorMessage('WebSocket upgrade failed: HTTP 503'),
      contains('waking up'),
    );
  });

  test('auth rejection uses native status, not auth-related URL text', () {
    const expired = native.WebSocketException('HTTP upgrade rejected', 401);
    expect(AscendraApiClient.isAuthRejectionMessage(expired), isTrue);
    expect(AscendraApiClient.connectionErrorMessage(expired), contains('Session expired'));
    const unavailable = native.WebSocketException(
      'Connection to https://restricted.example.invalid/socket.io was not upgraded', 503,
    );
    expect(AscendraApiClient.isAuthRejectionMessage(unavailable), isFalse);
    expect(AscendraApiClient.connectionErrorMessage(unavailable), contains('waking up'));
    expect(AscendraApiClient.isAuthRejectionMessage(
      'Connection to https://restricted.example.invalid/socket.io was not upgraded',
    ), isFalse);
    expect(AscendraApiClient.isAuthRejectionMessage('Account unavailable or restricted'), isTrue);
    expect(AscendraApiClient.isAuthRejectionMessage('Invalid authentication token'), isTrue);
    expect(AscendraApiClient.isAuthRejectionMessage(const ApiException(401, 'Unauthorized')), isTrue);
  });

  test('actual native upgrade rejection exposes HTTP 503 to reconnect UI', () async {
    await native.HttpOverrides.runWithHttpOverrides(() async {
      final server = await native.HttpServer.bind(native.InternetAddress.loopbackIPv4, 0);
      try {
        server.listen((request) async {
          request.response.statusCode = 503;
          request.response.write('Backend waking up');
          await request.response.close();
        });
        final uri = Uri.parse('ws://127.0.0.1:${server.port}/socket.io/?EIO=4&transport=websocket');
        try {
          await AscendraApiClient.connectWebSocket(uri);
          fail('Expected an HTTP upgrade rejection');
        } on native.WebSocketException catch (error) {
          expect(error.httpStatusCode, 503);
          expect(AscendraApiClient.connectionErrorMessage(error), contains('waking up'));
        }
      } finally {
        await server.close(force: true);
      }
    }, _RealHttpOverrides());
  });

  test('actual native Socket.IO connector completes local authenticated handshake', () async {
    await native.HttpOverrides.runWithHttpOverrides(() async {
      final server = await native.HttpServer.bind(native.InternetAddress.loopbackIPv4, 0);
      native.WebSocket? peer;
      io.Socket? client;
      final authPacket = Completer<String>();
      final connected = Completer<void>();
      try {
        server.listen((request) async {
          expect(request.uri.path, '/socket.io/');
          expect(request.uri.queryParameters['EIO'], '4');
          expect(request.uri.queryParameters['transport'], 'websocket');
          peer = await native.WebSocketTransformer.upgrade(request);
          peer!.add('0{"sid":"engine-test","upgrades":[],"pingInterval":25000,"pingTimeout":20000,"maxPayload":65536}');
          peer!.listen((data) {
            if (data is String && data.startsWith('40') && !authPacket.isCompleted) {
              authPacket.complete(data);
              peer!.add('40{"sid":"socket-test"}');
            }
          });
        });
        client = io.io('http://127.0.0.1:${server.port}', AscendraApiClient.buildSocketOptions('synthetic-test-token'));
        client.onConnect((_) {
          if (!connected.isCompleted) connected.complete();
        });
        client.onConnectError((error) {
          if (!connected.isCompleted) connected.completeError(StateError(error.toString()));
        });
        client.connect();
        await connected.future.timeout(const Duration(seconds: 8));
        expect(await authPacket.future, contains('"token":"synthetic-test-token"'));
        expect(client.connected, isTrue);
      } finally {
        client?.dispose();
        await peer?.close();
        await server.close(force: true);
      }
    }, _RealHttpOverrides());
  });

  test('missing started event: authoritative AI move clears readiness pause', () {
    final waiting = {'status': 'waiting_for_players', 'revision': 1, 'plyCount': 0};
    final firstMove = {'status': 'active', 'revision': 4, 'plyCount': 1};
    expect(onlineReadinessFromSnapshot(waiting, activeSeen: false, lastRevision: 1, lastPly: 0), isTrue);
    expect(onlineReadinessFromSnapshot(firstMove, activeSeen: false, lastRevision: 1, lastPly: 0), isFalse);
    // Delayed match:started predates the AI move; it must not rewind the board.
    expect(onlineReadinessFromSnapshot({'status': 'active', 'revision': 3, 'plyCount': 0},
      activeSeen: true, lastRevision: 4, lastPly: 1), isNull);
    // Even an incomplete waiting snapshot cannot re-lock an observed active match.
    expect(onlineReadinessFromSnapshot({'status': 'waiting_for_players'},
      activeSeen: true, lastRevision: 4, lastPly: 1), isNull);
  });

  test('active REST full snapshot also clears waiting; terminal/unknown are never readiness', () {
    expect(onlineReadinessFromSnapshot({'status': 'active', 'revision': 3, 'plyCount': 0},
      activeSeen: false, lastRevision: 1, lastPly: 0), isFalse);
    for (final status in ['aborted', 'completed', 'settling', 'unknown']) {
      expect(onlineReadinessFromSnapshot({'status': status, 'revision': 5, 'plyCount': 1},
        activeSeen: false, lastRevision: 1, lastPly: 0), isNull);
    }
  });

  test('stale REST and socket snapshots cannot rewind a confirmed move or clocks', () {
    final old = {'status':'active', 'revision': 2, 'plyCount': 0};
    final latest = {'status':'active', 'revision': 3, 'plyCount': 1};
    expect(onlineSnapshotIsStale(old, 3, 1), isTrue);
    expect(onlineSnapshotIsStale(latest, 3, 1), isFalse);
    expect(onlineSnapshotIsStale({'status':'active', 'moves': []}, 3, 1), isTrue);
    expect(onlineSnapshotIsStale({'status':'completed','revision':3,'plyCount':1}, 3, 1), isFalse);
  });
}
