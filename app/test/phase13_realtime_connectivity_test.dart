import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/data/network/realtime_coordinator.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 13 Android realtime connectivity regressions', () {
    test('socketServerUrl uses HTTPS/HTTP base URL while realtimeUrl preserves WSS/WS', () {
      final api = AscendraApiClient(baseUrl: 'https://chess-ascendra.onrender.com///');
      expect(api.socketServerUrl, 'https://chess-ascendra.onrender.com');
      expect(api.realtimeUrl, 'wss://chess-ascendra.onrender.com');

      api.baseUrl = 'http://127.0.0.1:3000';
      expect(api.socketServerUrl, 'http://127.0.0.1:3000');
      expect(api.realtimeUrl, 'ws://127.0.0.1:3000');
    });

    test('buildSocketOptions sets forceNew, websocket transport, /socket.io path, auth, and manual connect', () {
      final opts = AscendraApiClient.buildSocketOptions('sample-token-value');
      expect(opts['forceNew'], isTrue);
      expect(opts['autoConnect'], isFalse);
      expect(opts['path'], '/socket.io');
      expect(opts['transports'], ['websocket']);
      expect(opts['auth'], {'token': 'sample-token-value'});
      expect(opts['reconnectionAttempts'], greaterThan(100));
    });

    test('redactForLog strips JWTs and bearer headers without losing diagnostic reason', () {
      const fakeJwt = 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ1MSJ9.signaturepart123';
      expect(
        AscendraApiClient.redactForLog('Handshake failed Bearer $fakeJwt'),
        'Handshake failed Bearer [REDACTED]',
      );
      expect(
        AscendraApiClient.redactForLog('raw=$fakeJwt invalid'),
        'raw=[JWT_REDACTED] invalid',
      );
      expect(
        AscendraApiClient.redactForLog('Session expired — please sign in again'),
        'Session expired — please sign in again',
      );
    });

    test('isAuthRejectionMessage classifies server auth errors truthfully', () {
      expect(AscendraApiClient.isAuthRejectionMessage('Invalid authentication token'), isTrue);
      expect(AscendraApiClient.isAuthRejectionMessage('Session expired — please sign in again'), isTrue);
      expect(AscendraApiClient.isAuthRejectionMessage('Account unavailable or restricted'), isTrue);
      expect(AscendraApiClient.isAuthRejectionMessage('timeout'), isFalse);
      expect(AscendraApiClient.isAuthRejectionMessage('SocketException: Failed host lookup'), isFalse);
    });

    test('lifecycle predicates ignore transient inactive state and pause only on real backgrounding', () {
      expect(RealtimeCoordinator.shouldSetBackground(AppLifecycleState.inactive), isFalse);
      expect(RealtimeCoordinator.shouldSetBackground(AppLifecycleState.resumed), isFalse);
      expect(RealtimeCoordinator.shouldSetBackground(AppLifecycleState.paused), isTrue);
      expect(RealtimeCoordinator.shouldSetBackground(AppLifecycleState.hidden), isTrue);
      expect(RealtimeCoordinator.shouldSetBackground(AppLifecycleState.detached), isTrue);

      expect(RealtimeCoordinator.shouldSetForeground(AppLifecycleState.resumed), isTrue);
      expect(RealtimeCoordinator.shouldSetForeground(AppLifecycleState.inactive), isFalse);
      expect(RealtimeCoordinator.shouldSetForeground(AppLifecycleState.paused), isFalse);
    });

    test('RealtimeCoordinator stays offline truthfully when no token exists and handles concurrent start()', () async {
      final api = AscendraApiClient(baseUrl: 'https://chess-ascendra.onrender.com');
      final rt = RealtimeCoordinator(
        apiClient: api,
        timeControlsProvider: () => const [],
      );
      await Future.wait([rt.start(), rt.start()]);
      expect(rt.connected, isFalse);
      expect(rt.myPresenceStatus, 'offline');
      rt.dispose();
    });
  });
}
