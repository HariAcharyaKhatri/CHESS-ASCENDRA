import 'dart:async';
import 'dart:io' as native;

import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/features/online/online_gameplay_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:socket_io_client/socket_io_client.dart' as io;

class _RealHttpOverrides extends native.HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  test('stale REST and socket snapshots cannot rewind a confirmed move or clocks', () {
    final old = {'status':'active', 'revision': 2, 'plyCount': 0};
    final latest = {'status':'active', 'revision': 3, 'plyCount': 1};
    expect(onlineSnapshotIsStale(old, 3, 1), isTrue);
    expect(onlineSnapshotIsStale(latest, 3, 1), isFalse);
    expect(onlineSnapshotIsStale({'status':'active', 'moves': []}, 3, 1), isTrue);
    expect(onlineSnapshotIsStale({'status':'completed','revision':3,'plyCount':1}, 3, 1), isFalse);
  });
}
