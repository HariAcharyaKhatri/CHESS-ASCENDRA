import 'dart:async';
import 'dart:convert';
import 'dart:io' as native;
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:web_socket/io_web_socket.dart' show IOWebSocket;

class ApiException implements Exception {
  final int statusCode;
  final String message;
  final String? code;
  const ApiException(this.statusCode, this.message, {this.code});
  @override
  String toString() => 'ApiException($statusCode): $message';
}

/// Real REST + secure Socket.IO client for the Chess Ascendra authoritative backend.
/// - Defaults to production HTTPS (`https://chess-ascendra.onrender.com`)
/// - Uses secure WebSocket (`wss://`) automatically for HTTPS endpoints
/// - Handles Render Free cold starts (~30–50s wake-up) gracefully with retry callbacks
/// - Stores JWT tokens in Android Keystore-backed `flutter_secure_storage`
class AscendraApiClient {
  static const String defaultProductionUrl = String.fromEnvironment(
    'ASCENDRA_BACKEND_URL',
    defaultValue: 'https://chess-ascendra.onrender.com',
  );
  static const _tokenKey = 'ascendra_jwt_token';

  final FlutterSecureStorage _secureStorage;
  String _baseUrl;
  String? _cachedToken;
  bool _tokenLoaded = false;
  int _authRevision = 0;
  Future<void> _secureWriteTail = Future<void>.value();
  int get authRevision => _authRevision;
  bool isCurrentAuth(String? token, int revision) =>
      _authRevision == revision && _cachedToken == token;

  String? _socketToken;
  String? _socketUrl;
  Future<io.Socket?>? _socketInFlight;
  int? _cachedAvatarVersion;
  int get cachedAvatarVersion => _cachedAvatarVersion ?? 0;
  set cachedAvatarVersion(int value) => _cachedAvatarVersion = value < 0 ? 0 : value;
  io.Socket? _socket;
  void Function(String? token)? onTokenChanged;
  void Function()? onRealtimeConnected;

  AscendraApiClient({
    String baseUrl = defaultProductionUrl,
    FlutterSecureStorage? secureStorage,
  })  : _baseUrl = _normalizeUrl(baseUrl),
        _secureStorage = secureStorage ?? const FlutterSecureStorage();

  String get baseUrl => _baseUrl;
  set baseUrl(String value) => _baseUrl = _normalizeUrl(value);

  /// Extracts the authenticated `sub` (user ID) straight from the stored JWT payload
  /// so color derivation NEVER depends on route args or stale SharedPreferences.
  String? get authenticatedUserId {
    final tok = _cachedToken;
    if (tok == null || tok.isEmpty) return null;
    final parts = tok.split('.');
    if (parts.length < 2) return null;
    try {
      final norm = base64Url.normalize(parts[1]);
      final payload = jsonDecode(utf8.decode(base64Url.decode(norm)));
      if (payload is Map && payload['sub'] != null) {
        final s = payload['sub'].toString().trim();
        return s.isEmpty ? null : s;
      }
    } catch (_) {}
    return null;
  }

  /// Resolves a relative backend path (e.g. `/api/v1/profiles/<id>/avatar?size=thumb&v=2`)
  /// into an absolute HTTPS URL safe for `Image.network` with zero tokens in the URL.
  String? resolveAbsoluteUrl(String? maybeRelative) {
    if (maybeRelative == null) return null;
    final s = maybeRelative.trim();
    if (s.isEmpty) return null;
    if (s.startsWith('http://') || s.startsWith('https://')) return s;
    if (s.startsWith('/')) return '$_baseUrl$s';
    return '$_baseUrl/$s';
  }

  String? avatarUrlForUser(String? userId, int? avatarVersion, {bool thumb = true}) {
    if (userId == null || userId.trim().isEmpty) return null;
    final v = avatarVersion ?? 0;
    if (v <= 0) return null;
    final size = thumb ? 'thumb' : 'master';
    return '$_baseUrl/api/v1/profiles/${userId.trim()}/avatar?size=$size&v=$v';
  }

  /// Prefer the current owner's latest known photo over a stale match snapshot.
  /// Never borrow the owner's avatar for an opponent or a synthetic AI identity.
  String? participantAvatarUrl({
    String? userId, String? avatarUrl, int? avatarVersion,
    bool isCurrentPlayer = false, bool isAi = false, bool thumb = true,
  }) {
    if (isAi) return null;
    final ownId = authenticatedUserId;
    if (isCurrentPlayer && ownId != null) {
      if (_cachedAvatarVersion != null) {
        return avatarUrlForUser(ownId, _cachedAvatarVersion, thumb: thumb);
      }
      if (userId != null && userId != ownId) return null;
      return resolveAbsoluteUrl(avatarUrl) ??
          avatarUrlForUser(ownId, avatarVersion, thumb: thumb);
    }
    return resolveAbsoluteUrl(avatarUrl) ??
        avatarUrlForUser(userId, avatarVersion, thumb: thumb);
  }

  static String _normalizeUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return defaultProductionUrl;
    return trimmed.replaceAll(RegExp(r'/+$'), '');
  }

  /// Official Socket.IO base URL (`https://` / `http://`), matching the working web client.
  /// `socket_io_client` derives `wss://` / `ws://` internally for the WebSocket transport.
  String get socketServerUrl => _baseUrl;

  String get realtimeUrl {
    if (_baseUrl.startsWith('https://')) {
      return 'wss://${_baseUrl.substring('https://'.length)}';
    }
    if (_baseUrl.startsWith('http://')) {
      return 'ws://${_baseUrl.substring('http://'.length)}';
    }
    return _baseUrl;
  }

  /// Redacts any JWT-like substring or bearer header before emitting diagnostic logs.
  static String redactForLog(Object? raw) {
    final text = raw?.toString() ?? 'unknown';
    return text
        .replaceAll(RegExp(r'Bearer\s+[A-Za-z0-9\-_\.]+', caseSensitive: false), 'Bearer [REDACTED]')
        .replaceAll(RegExp(r'eyJ[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+'), '[JWT_REDACTED]');
  }

  /// socket_io_client strips default WebSocket ports from the transport URI.
  /// Dart's native Uri defaults ws/wss to port 0, not 80/443. Make the
  /// transport handshake explicit; preserve custom development ports and TLS.
  static Uri normalizeWebSocketHandshakeUri(Uri uri) {
    if (uri.scheme != 'ws' && uri.scheme != 'wss') {
      throw ArgumentError('Expected a WebSocket URI');
    }
    return uri.port == 0
        ? uri.replace(port: uri.scheme == 'wss' ? 443 : 80)
        : uri;
  }

  static Future<IOWebSocket> connectWebSocket(
    Uri uri, {
    Iterable<String>? protocols,
    Map<String, String>? headers,
  }) async {
    final socket = await native.WebSocket.connect(
      normalizeWebSocketHandshakeUri(uri).toString(),
      protocols: protocols,
      headers: headers,
    );
    return IOWebSocket.fromWebSocket(socket);
  }

  /// The native exception contains the HTTP status of a rejected upgrade.
  /// Keep the useful status for logs, but never show raw URLs or exceptions
  /// as user-facing connection status.
  static String connectionErrorMessage(Object? error) {
    final status = error is native.WebSocketException
        ? error.httpStatusCode
        : error is ApiException
            ? error.statusCode
            : null;
    // Prefer the actual HTTP status: a URL can contain any three digits
    // in a port, hostname, path, or query, unrelated to the failure.
    if (status == 429) {
      return 'Server is temporarily busy. Retrying automatically…';
    }
    if (status == 502 || status == 503 || status == 504) {
      return 'Server is waking up or restarting. Retrying automatically…';
    }
    if (isAuthRejectionMessage(error)) {
      return 'Session expired — please sign in again.';
    }
    if (status == null) {
      final detail = error.toString().toLowerCase().replaceAll(
        RegExp(r'(?:https?|wss?)://[^\s]+'),
        '',
      );
      if (detail.contains('hibernate-rate-limited') ||
          RegExp(r'\b429\b').hasMatch(detail)) {
        return 'Server is temporarily busy. Retrying automatically…';
      }
      if (RegExp(r'\b50[234]\b').hasMatch(detail)) {
        return 'Server is waking up or restarting. Retrying automatically…';
      }
    }
    return 'Live connection interrupted. Reconnecting…';
  }

  /// Pure option builder so unit tests verify `forceNew`, native `websocket` transport,
  /// `path`, `autoConnect: false`, and token auth without opening a network socket.
  /// NOTE: `forceNew` avoids `socket_io_client` 3.1.x reusing a disposed cached `Manager`
  /// when `parsed.path` is empty (`''` vs `'/'` namespace cache mismatch).
  static Map<String, dynamic> buildSocketOptions(String token) {
    return io.OptionBuilder()
        .setPath('/socket.io')
        .setTransports(['websocket'])
        .setWebSocketConnector(connectWebSocket)
        .disableAutoConnect()
        .enableForceNew()
        .enableReconnection()
        .setReconnectionAttempts(999999)
        .setReconnectionDelay(1500)
        .setReconnectionDelayMax(10000)
        .setTimeout(45000)
        .setAuth({'token': token})
        .build();
  }

  static bool isAuthRejectionMessage(Object? err) {
    final status = err is native.WebSocketException
        ? err.httpStatusCode
        : err is ApiException
            ? err.statusCode
            : null;
    if (status == 401) return true;
    // A refused upgrade from a rate limiter or unavailable server is not a
    // rejected account, even if its transport URL contains auth-related words.
    if (status == 429 || (status != null && status >= 500)) return false;
    final msg = (err?.toString() ?? '').toLowerCase().replaceAll(
      RegExp(r'(?:https?|wss?)://[^\s]+'),
      '',
    );
    return msg.contains('authentication token') ||
        msg.contains('session expired') ||
        msg.contains('account unavailable') ||
        msg.contains('restricted') ||
        msg.contains('invalid token');
  }

  Future<String?> loadToken() async {
    if (_tokenLoaded) return _cachedToken;
    final before = _authRevision;
    try {
      final stored = await _secureStorage.read(key: _tokenKey);
      // A concurrent login/logout wins over a delayed initial keystore read.
      if (_authRevision == before && !_tokenLoaded) {
        _cachedToken = stored;
        _tokenLoaded = true;
      }
    } catch (_) {}
    return _cachedToken;
  }

  Future<void> saveToken(String? token) async {
    final prev = _cachedToken;
    final revision = ++_authRevision;
    _tokenLoaded = true;
    _cachedToken = token;
    if (prev != token || token == null) {
      disconnectRealtime(emitLogout: token == null);
      _cachedAvatarVersion = null;
    }
    // Serialize keystore writes so a delayed delete cannot erase a newer login.
    final operation = _secureWriteTail.then((_) async {
      if (token == null) {
        await _secureStorage.delete(key: _tokenKey);
      } else {
        await _secureStorage.write(key: _tokenKey, value: token);
      }
    });
    _secureWriteTail = operation.then<void>((_) {}, onError: (_, _) {});
    try {
      await operation;
    } finally {
      if (isCurrentAuth(token, revision)) onTokenChanged?.call(token);
    }
  }

  /// Compare-and-clear before the first asynchronous step. A stale 401/403 from
  /// an older request cannot invalidate a login that has since replaced it.
  Future<bool> clearTokenIfCurrent(String token, int revision) async {
    if (!isCurrentAuth(token, revision)) return false;
    final clearingRevision = revision + 1;
    // saveToken changes cache+revision synchronously before its first await.
    try {
      await saveToken(null);
    } catch (_) {
      // In-memory auth is still invalidated; don't restore an expired token.
    }
    return isCurrentAuth(null, clearingRevision);
  }

  Map<String, String> _headers() {
    final map = <String, String>{'Content-Type': 'application/json'};
    if (_cachedToken != null && _cachedToken!.isNotEmpty) {
      map['Authorization'] = 'Bearer $_cachedToken';
    }
    return map;
  }

  Future<Map<String, dynamic>> getJson(
    String path, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final res = await http
        .get(Uri.parse('$_baseUrl/api/v1$path'), headers: _headers())
        .timeout(timeout);
    return _decode(res);
  }

  Future<Map<String, dynamic>> postJson(
    String path,
    Map<String, dynamic> body, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final res = await http
        .post(Uri.parse('$_baseUrl/api/v1$path'), headers: _headers(), body: jsonEncode(body))
        .timeout(timeout);
    return _decode(res);
  }

  Future<Map<String, dynamic>> putJson(
    String path,
    Map<String, dynamic> body, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final res = await http
        .put(Uri.parse('$_baseUrl/api/v1$path'), headers: _headers(), body: jsonEncode(body))
        .timeout(timeout);
    return _decode(res);
  }

  Future<Map<String, dynamic>> putBytes(
    String path,
    Uint8List bytes, {
    String contentType = 'image/png',
    Duration timeout = const Duration(seconds: 35),
  }) async {
    final headers = <String, String>{'Content-Type': contentType};
    if (_cachedToken != null && _cachedToken!.isNotEmpty) {
      headers['Authorization'] = 'Bearer $_cachedToken';
    }
    final res = await http
        .put(Uri.parse('$_baseUrl/api/v1$path'), headers: headers, body: bytes)
        .timeout(timeout);
    return _decode(res);
  }

  Future<Map<String, dynamic>> deleteJson(
    String path, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final res = await http
        .delete(Uri.parse('$_baseUrl/api/v1$path'), headers: _headers())
        .timeout(timeout);
    return _decode(res);
  }

  Map<String, dynamic> _decode(http.Response res) {
    return decodeResponse(res);
  }

  @visibleForTesting
  static Map<String, dynamic> decodeResponse(http.Response res) {
    Map<String, dynamic> decoded = {};
    // Render/proxies may return HTML or text (429/502/503) rather than our
    // JSON envelope. Preserve the status so callers can recover correctly.
    try {
      if (res.body.isNotEmpty) {
        final value = jsonDecode(res.body);
        if (value is Map<String, dynamic>) {
          decoded = value;
        } else if (res.statusCode < 400) {
          throw const FormatException('Expected JSON object');
        }
      }
    } on FormatException {
      if (res.statusCode < 400) {
        throw ApiException(res.statusCode, 'Invalid response from server');
      }
    }
    if (res.statusCode >= 400) {
      final fallback = res.statusCode == 429
          ? 'Server is temporarily busy. Please retry.'
          : res.statusCode >= 500
              ? 'Server temporarily unavailable. Please retry.'
              : 'Request failed';
      throw ApiException(res.statusCode, decoded['error']?.toString() ?? fallback,
          code: decoded['code']?.toString());
    }
    return decoded;
  }

  Future<bool>? _healthInFlight;
  String? _healthUrl;

  /// A cold backend may reply with a temporary HTTP error *before* it
  /// times out. Share the bounded wake-up attempt across startup and Retry.
  Future<bool> checkHealth({void Function(String status)? onStatus}) {
    final url = _baseUrl;
    final pending = _healthInFlight;
    if (_healthUrl == url && pending != null) return pending;
    _healthUrl = url;
    final task = _probeHealth(url, onStatus);
    _healthInFlight = task;
    return task.whenComplete(() {
      if (identical(_healthInFlight, task)) {
        _healthInFlight = null;
        _healthUrl = null;
      }
    });
  }

  Future<bool> _probeHealth(String url, void Function(String status)? onStatus) async {
    var delay = Duration.zero;
    try {
      final res = await getJson('/health', timeout: const Duration(seconds: 6));
      return _baseUrl == url && res['status'] == 'ok';
    } on TimeoutException {
      if (_baseUrl != url) return false;
      onStatus?.call('Waking up server (free tier may take 30–50s)...');
    } on ApiException catch (error) {
      if (_baseUrl != url || !{429, 502, 503, 504}.contains(error.statusCode)) return false;
      delay = Duration(seconds: error.statusCode == 429 ? 5 : 2);
      onStatus?.call(error.statusCode == 429
          ? 'Server is temporarily busy. Retrying…'
          : 'Waking up server (free tier may take 30–50s)...');
    } catch (_) {
      return false;
    }
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (_baseUrl != url) return false;
    try {
      final retry = await getJson('/health', timeout: const Duration(seconds: 50));
      return _baseUrl == url && retry['status'] == 'ok';
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> register({
    required String username,
    required String email,
    required String password,
    String? countryCode,
    Map<String, dynamic>? placement,
    List<Map<String, dynamic>>? legalAcceptances,
  }) async {
    final res = await postJson(
      '/auth/register',
      {
        'username': username,
        'email': email,
        'password': password,
        'countryCode': ?countryCode,
        'placement': ?placement,
        'legalAcceptances': ?legalAcceptances,
      },
      timeout: const Duration(seconds: 50),
    );
    await saveToken(res['token'] as String?);
    return res;
  }

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) async {
    final res = await postJson(
      '/auth/login',
      {
        'email': email,
        'password': password,
      },
      timeout: const Duration(seconds: 50),
    );
    await saveToken(res['token'] as String?);
    return res;
  }

  Future<Map<String, dynamic>> loginGuest() async {
    final res = await postJson(
      '/auth/guest',
      {},
      timeout: const Duration(seconds: 50),
    );
    await saveToken(res['token'] as String?);
    return res;
  }

  /// Reuses one persistent Socket.IO connection across the global challenge
  /// coordinator and gameplay screen so opening a match never kills challenge listeners.
  /// Automatically rebuilds if the auth token or backend URL changed, and deduplicates
  /// concurrent callers via `_socketInFlight`.
  /// When [connectIfDisconnected] is `false`, callers can bind listeners before calling `connect()`.
  Future<io.Socket?> ensureRealtimeSocket({bool connectIfDisconnected = true}) async {
    final pending = _socketInFlight;
    if (pending != null) {
      final res = await pending;
      if (connectIfDisconnected && res != null && !res.connected) {
        res.connect();
      }
      return res;
    }
    final completer = Completer<io.Socket?>();
    _socketInFlight = completer.future;
    try {
      final token = await loadToken();
      if (token == null || token.isEmpty) {
        disconnectRealtime(emitLogout: false);
        completer.complete(null);
        return null;
      }
      final targetUrl = socketServerUrl;
      if (_socket != null && _socketToken == token && _socketUrl == targetUrl) {
        if (connectIfDisconnected && !_socket!.connected) {
          debugPrint('[Realtime] reconnecting existing socket url=$targetUrl');
          _socket!.connect();
        }
        completer.complete(_socket);
        return _socket;
      }
      if (_socket != null) {
        debugPrint('[Realtime] rebuilding socket (token/url changed) url=$targetUrl');
        disconnectRealtime(emitLogout: false);
      }
      _socketToken = token;
      _socketUrl = targetUrl;
      final s = io.io(targetUrl, buildSocketOptions(token));
      _socket = s;
      s.onConnect((_) {
        if (_socket == s && _socketToken == token) onRealtimeConnected?.call();
      });
      debugPrint('[Realtime] created socket url=$targetUrl transports=[websocket] forceNew=true');
      if (connectIfDisconnected) {
        s.connect();
      }
      completer.complete(s);
      return s;
    } catch (e) {
      debugPrint('[Realtime] socket init error: ${redactForLog(e)}');
      completer.complete(null);
      return null;
    } finally {
      _socketInFlight = null;
    }
  }

  Future<io.Socket?> connectRealtime({bool connectIfDisconnected = true}) =>
      ensureRealtimeSocket(connectIfDisconnected: connectIfDisconnected);

  io.Socket? get socket => _socket;

  void disconnectRealtime({bool emitLogout = false}) {
    final s = _socket;
    _socket = null;
    _socketToken = null;
    _socketUrl = null;
    if (s != null) {
      debugPrint('[Realtime] disconnecting socket emitLogout=$emitLogout connected=${s.connected}');
      if (emitLogout && s.connected) {
        try {
          s.emit('auth:logout');
        } catch (_) {}
      }
      try {
        s.disconnect();
        s.dispose();
      } catch (_) {}
    }
  }
}
