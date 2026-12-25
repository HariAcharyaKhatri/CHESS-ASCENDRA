import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:socket_io_client/socket_io_client.dart' as io;

class ApiException implements Exception {
  final int statusCode;
  final String message;
  const ApiException(this.statusCode, this.message);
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
  String? _socketToken;
  int cachedAvatarVersion = 0;
  io.Socket? _socket;
  void Function(String? token)? onTokenChanged;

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

  static String _normalizeUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return defaultProductionUrl;
    return trimmed.replaceAll(RegExp(r'/+$'), '');
  }

  String get realtimeUrl {
    if (_baseUrl.startsWith('https://')) {
      return 'wss://${_baseUrl.substring('https://'.length)}';
    }
    if (_baseUrl.startsWith('http://')) {
      return 'ws://${_baseUrl.substring('http://'.length)}';
    }
    return _baseUrl;
  }

  Future<String?> loadToken() async {
    try {
      _cachedToken ??= await _secureStorage.read(key: _tokenKey);
    } catch (_) {
      return _cachedToken;
    }
    return _cachedToken;
  }

  Future<void> saveToken(String? token) async {
    final prev = _cachedToken;
    _cachedToken = token;
    if (token == null) {
      await _secureStorage.delete(key: _tokenKey);
      disconnectRealtime(emitLogout: true);
    } else {
      await _secureStorage.write(key: _tokenKey, value: token);
      if (prev != token) {
        disconnectRealtime(emitLogout: false);
      }
    }
    onTokenChanged?.call(token);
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
    final decoded = res.body.isNotEmpty
        ? jsonDecode(res.body) as Map<String, dynamic>
        : <String, dynamic>{};
    if (res.statusCode >= 400) {
      throw ApiException(res.statusCode, decoded['error']?.toString() ?? 'Request failed');
    }
    return decoded;
  }

  /// Fast probe first (6s). If the Render Free instance is sleeping, emits a
  /// wake-up notice and waits up to 50s for the cold start to complete.
  Future<bool> checkHealth({void Function(String status)? onStatus}) async {
    try {
      final res = await getJson('/health', timeout: const Duration(seconds: 6));
      return res['status'] == 'ok';
    } on TimeoutException {
      onStatus?.call('Waking up server (free tier may take 30–50s)...');
      try {
        final retry = await getJson('/health', timeout: const Duration(seconds: 50));
        return retry['status'] == 'ok';
      } catch (_) {
        return false;
      }
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> register({
    required String username,
    required String email,
    required String password,
  }) async {
    final res = await postJson(
      '/auth/register',
      {
        'username': username,
        'email': email,
        'password': password,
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
  /// Automatically rebuilds if the auth token changed (login, register, account switch).
  Future<io.Socket?> ensureRealtimeSocket() async {
    final token = await loadToken();
    if (token == null || token.isEmpty) {
      disconnectRealtime(emitLogout: false);
      return null;
    }
    if (_socket != null && _socketToken == token) {
      if (!_socket!.connected) _socket!.connect();
      return _socket;
    }
    if (_socket != null) {
      disconnectRealtime(emitLogout: false);
    }
    _socketToken = token;
    _socket = io.io(
      realtimeUrl,
      io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .disableAutoConnect()
          .enableReconnection()
          .setReconnectionAttempts(999999)
          .setReconnectionDelay(1500)
          .setReconnectionDelayMax(10000)
          .setTimeout(45000)
          .setAuth({'token': token})
          .build(),
    );
    _socket!.connect();
    return _socket;
  }

  Future<io.Socket?> connectRealtime() => ensureRealtimeSocket();

  io.Socket? get socket => _socket;

  void disconnectRealtime({bool emitLogout = false}) {
    final s = _socket;
    _socket = null;
    _socketToken = null;
    if (s != null) {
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
