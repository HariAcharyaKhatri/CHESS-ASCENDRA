import 'dart:convert';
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

/// Real REST + Socket.IO client for the Chess Ascendra authoritative backend.
/// Stores JWT tokens in Android Keystore-backed `flutter_secure_storage`.
class AscendraApiClient {
  static const _tokenKey = 'ascendra_jwt_token';
  final FlutterSecureStorage _secureStorage;
  String baseUrl;
  String? _cachedToken;
  io.Socket? _socket;

  AscendraApiClient({
    this.baseUrl = 'http://10.0.2.2:3000',
    FlutterSecureStorage? secureStorage,
  }) : _secureStorage = secureStorage ?? const FlutterSecureStorage();

  Future<String?> loadToken() async {
    _cachedToken ??= await _secureStorage.read(key: _tokenKey);
    return _cachedToken;
  }

  Future<void> saveToken(String? token) async {
    _cachedToken = token;
    if (token == null) {
      await _secureStorage.delete(key: _tokenKey);
    } else {
      await _secureStorage.write(key: _tokenKey, value: token);
    }
  }

  Map<String, String> _headers() {
    final map = <String, String>{'Content-Type': 'application/json'};
    if (_cachedToken != null && _cachedToken!.isNotEmpty) {
      map['Authorization'] = 'Bearer $_cachedToken';
    }
    return map;
  }

  Future<Map<String, dynamic>> getJson(String path) async {
    final res = await http
        .get(Uri.parse('$baseUrl/api/v1$path'), headers: _headers())
        .timeout(const Duration(seconds: 6));
    return _decode(res);
  }

  Future<Map<String, dynamic>> postJson(String path, Map<String, dynamic> body) async {
    final res = await http
        .post(Uri.parse('$baseUrl/api/v1$path'), headers: _headers(), body: jsonEncode(body))
        .timeout(const Duration(seconds: 8));
    return _decode(res);
  }

  Future<Map<String, dynamic>> putJson(String path, Map<String, dynamic> body) async {
    final res = await http
        .put(Uri.parse('$baseUrl/api/v1$path'), headers: _headers(), body: jsonEncode(body))
        .timeout(const Duration(seconds: 8));
    return _decode(res);
  }

  Future<Map<String, dynamic>> deleteJson(String path) async {
    final res = await http
        .delete(Uri.parse('$baseUrl/api/v1$path'), headers: _headers())
        .timeout(const Duration(seconds: 8));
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

  Future<bool> checkHealth() async {
    try {
      final res = await getJson('/health');
      return res['status'] == 'ok';
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> register({
    required String username,
    required String email,
    required String password,
  }) async {
    final res = await postJson('/auth/register', {
      'username': username,
      'email': email,
      'password': password,
    });
    await saveToken(res['token'] as String?);
    return res;
  }

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) async {
    final res = await postJson('/auth/login', {
      'email': email,
      'password': password,
    });
    await saveToken(res['token'] as String?);
    return res;
  }

  Future<Map<String, dynamic>> loginGuest() async {
    final res = await postJson('/auth/guest', {});
    await saveToken(res['token'] as String?);
    return res;
  }

  Future<io.Socket?> connectRealtime() async {
    final token = await loadToken();
    if (token == null || token.isEmpty) return null;
    _socket?.dispose();
    _socket = io.io(
      baseUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .disableAutoConnect()
          .setAuth({'token': token})
          .build(),
    );
    _socket!.connect();
    return _socket;
  }

  io.Socket? get socket => _socket;

  void disconnectRealtime() {
    _socket?.disconnect();
    _socket?.dispose();
    _socket = null;
  }
}
