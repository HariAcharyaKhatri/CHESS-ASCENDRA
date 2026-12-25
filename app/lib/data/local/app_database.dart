import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/models/bot_model.dart';

/// Drift/SQLite local persistence layer for Chess Ascendra.
/// Stores provisional offline match history and key-value player snapshots
/// cleanly without requiring build_runner codegen during rapid iteration.
class LocalDriftDatabase extends GeneratedDatabase {
  LocalDriftDatabase([QueryExecutor? executor])
      : super(executor ?? driftDatabase(name: 'chess_ascendra_local'));

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await customStatement('''
            CREATE TABLE IF NOT EXISTS local_matches (
              id TEXT PRIMARY KEY,
              mode TEXT NOT NULL,
              white_name TEXT NOT NULL,
              black_name TEXT NOT NULL,
              result TEXT NOT NULL,
              termination_reason TEXT NOT NULL,
              pgn TEXT NOT NULL,
              final_fen TEXT NOT NULL,
              uci_moves_json TEXT NOT NULL,
              bot_id TEXT,
              xp_delta INTEGER NOT NULL DEFAULT 0,
              ap_delta INTEGER NOT NULL DEFAULT 0,
              is_verified_server INTEGER NOT NULL DEFAULT 0,
              is_practice_only INTEGER NOT NULL DEFAULT 0,
              played_at TEXT NOT NULL
            )
          ''');
          await customStatement('''
            CREATE TABLE IF NOT EXISTS kv_store (
              key TEXT PRIMARY KEY,
              value_json TEXT NOT NULL,
              updated_at TEXT NOT NULL
            )
          ''');
        },
      );

  Future<void> saveMatch(StoredMatchSummary match) async {
    await customStatement(
      '''INSERT OR REPLACE INTO local_matches (
        id, mode, white_name, black_name, result, termination_reason, pgn,
        final_fen, uci_moves_json, bot_id, xp_delta, ap_delta,
        is_verified_server, is_practice_only, played_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        match.id,
        match.mode,
        match.whiteName,
        match.blackName,
        match.result,
        match.terminationReason,
        match.pgn,
        match.finalFen,
        jsonEncode(match.uciMoves),
        match.botId,
        match.xpDelta,
        match.apDelta,
        match.isVerifiedServer ? 1 : 0,
        match.isPracticeOnly ? 1 : 0,
        match.playedAt.toIso8601String(),
      ],
    );
  }

  Future<List<StoredMatchSummary>> loadMatches({int limit = 100}) async {
    final rows = await customSelect(
      'SELECT * FROM local_matches ORDER BY played_at DESC LIMIT ?',
      variables: [Variable.withInt(limit)],
    ).get();
    return rows.map((r) {
      final movesRaw = jsonDecode(r.read<String>('uci_moves_json')) as List<dynamic>;
      return StoredMatchSummary(
        id: r.read<String>('id'),
        mode: r.read<String>('mode'),
        whiteName: r.read<String>('white_name'),
        blackName: r.read<String>('black_name'),
        result: r.read<String>('result'),
        terminationReason: r.read<String>('termination_reason'),
        pgn: r.read<String>('pgn'),
        finalFen: r.read<String>('final_fen'),
        uciMoves: movesRaw.map((e) => e.toString()).toList(),
        botId: r.readNullable<String>('bot_id'),
        xpDelta: r.read<int>('xp_delta'),
        apDelta: r.read<int>('ap_delta'),
        isVerifiedServer: r.read<int>('is_verified_server') == 1,
        isPracticeOnly: r.read<int>('is_practice_only') == 1,
        playedAt: DateTime.tryParse(r.read<String>('played_at')) ?? DateTime.now(),
      );
    }).toList();
  }

  Future<void> putJson(String key, Map<String, dynamic> data) async {
    await customStatement(
      'INSERT OR REPLACE INTO kv_store (key, value_json, updated_at) VALUES (?, ?, ?)',
      [key, jsonEncode(data), DateTime.now().toIso8601String()],
    );
  }

  Future<Map<String, dynamic>?> getJson(String key) async {
    final rows = await customSelect(
      'SELECT value_json FROM kv_store WHERE key = ? LIMIT 1',
      variables: [Variable.withString(key)],
    ).get();
    if (rows.isEmpty) return null;
    return jsonDecode(rows.first.read<String>('value_json')) as Map<String, dynamic>;
  }
}

/// Safe lightweight preference persistence wrapper for non-sensitive UI settings.
class LocalPreferences {
  static const _themeKey = 'ascendra_dark_mode';
  static const _appThemeIdKey = 'ascendra_app_theme_id';
  static const _backendUrlKey = 'ascendra_backend_url';
  static const _onboardedKey = 'ascendra_onboarded';
  static const _autoRotateKey = 'ascendra_auto_rotate_pnp';
  static const _soundEnabledKey = 'ascendra_sound_enabled';
  static const _depthCapKey = 'ascendra_ai_depth_cap';

  Future<bool> getDarkMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_themeKey) ?? true;
  }

  Future<void> setDarkMode(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_themeKey, value);
  }

  Future<String> getAppThemeId() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_appThemeIdKey);
    if (saved != null && saved.isNotEmpty) return saved;
    final legacyDark = prefs.getBool(_themeKey) ?? true;
    return legacyDark ? 'obsidian_emerald' : 'ivory_light';
  }

  Future<void> setAppThemeId(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_appThemeIdKey, value);
    await prefs.setBool(_themeKey, value != 'ivory_light');
  }

  /// Canonical production backend URL (HTTPS + WSS Socket.IO).
  static const String productionBackendUrl = String.fromEnvironment(
    'ASCENDRA_BACKEND_URL',
    defaultValue: 'https://chess-ascendra.onrender.com',
  );

  static bool isLocalDevUrl(String url) {
    final lower = url.trim().toLowerCase();
    return lower.startsWith('http://127.0.0.1') ||
        lower.startsWith('http://localhost') ||
        lower.startsWith('http://10.0.2.2');
  }

  Future<String> getBackendUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_backendUrlKey)?.trim();
    if (saved == null || saved.isEmpty) {
      return productionBackendUrl;
    }
    // Migrate stale local dev URLs automatically to production HTTPS in release builds.
    if (kReleaseMode && (isLocalDevUrl(saved) || !saved.toLowerCase().startsWith('https://'))) {
      await prefs.setString(_backendUrlKey, productionBackendUrl);
      return productionBackendUrl;
    }
    return saved;
  }

  Future<void> setBackendUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_backendUrlKey, url.trim());
  }

  Future<bool> getOnboarded() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_onboardedKey) ?? false;
  }

  Future<void> setOnboarded(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_onboardedKey, value);
  }

  Future<bool> getAutoRotatePassAndPlay() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_autoRotateKey) ?? true;
  }

  Future<void> setAutoRotatePassAndPlay(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoRotateKey, value);
  }

  Future<bool> getSoundEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_soundEnabledKey) ?? true;
  }

  Future<void> setSoundEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_soundEnabledKey, value);
  }

  Future<int> getAiDepthCap() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_depthCapKey) ?? 2;
  }

  Future<void> setAiDepthCap(int value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_depthCapKey, value.clamp(1, 3));
  }
}
