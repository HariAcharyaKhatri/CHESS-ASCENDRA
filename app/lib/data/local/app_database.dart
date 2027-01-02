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
  int get schemaVersion => 5;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await customStatement('''
            CREATE TABLE IF NOT EXISTS local_matches (
              owner_key TEXT NOT NULL,
              id TEXT NOT NULL,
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
              played_at TEXT NOT NULL,
              initial_fen TEXT,
              white_army_id TEXT,
              black_army_id TEXT,
              ai_sync_status TEXT,
              client_match_id TEXT,
              ai_rating_delta REAL,
              history_json TEXT,
              PRIMARY KEY (owner_key, id)
            )
          ''');
          await _createAiOutbox();
          await customStatement('''
            CREATE TABLE IF NOT EXISTS kv_store (
              key TEXT PRIMARY KEY,
              value_json TEXT NOT NULL,
              updated_at TEXT NOT NULL
            )
          ''');
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            // Older rows have no account identity; quarantine rather than expose
            // another account's history. Keep legacy data intact for recovery.
            await customStatement('ALTER TABLE local_matches RENAME TO legacy_local_matches_v1');
            await customStatement("""
              CREATE TABLE local_matches (
                owner_key TEXT NOT NULL, id TEXT NOT NULL, mode TEXT NOT NULL,
                white_name TEXT NOT NULL, black_name TEXT NOT NULL, result TEXT NOT NULL,
                termination_reason TEXT NOT NULL, pgn TEXT NOT NULL, final_fen TEXT NOT NULL,
                uci_moves_json TEXT NOT NULL, bot_id TEXT, xp_delta INTEGER NOT NULL DEFAULT 0,
                ap_delta INTEGER NOT NULL DEFAULT 0, is_verified_server INTEGER NOT NULL DEFAULT 0,
                is_practice_only INTEGER NOT NULL DEFAULT 0, played_at TEXT NOT NULL,
                initial_fen TEXT, white_army_id TEXT, black_army_id TEXT,
                PRIMARY KEY (owner_key, id)
              )
            """);
          }
          if (from < 3) {
            await customStatement('ALTER TABLE local_matches ADD COLUMN ai_sync_status TEXT');
            await customStatement('ALTER TABLE local_matches ADD COLUMN client_match_id TEXT');
            await _createAiOutbox();
          }
          if (from < 4) {
            await customStatement('ALTER TABLE local_matches ADD COLUMN ai_rating_delta REAL');
          }
          if (from < 5) {
            await customStatement('ALTER TABLE local_matches ADD COLUMN history_json TEXT');
          }
        },
      );

  Future<void> _createAiOutbox() => customStatement("""
    CREATE TABLE IF NOT EXISTS ai_result_outbox (
      owner_key TEXT NOT NULL, client_id TEXT NOT NULL,
      payload_json TEXT NOT NULL, summary_json TEXT NOT NULL,
      status TEXT NOT NULL, PRIMARY KEY(owner_key, client_id)
    )
  """);

  /// Persist the replay and its visible local row in a single transaction BEFORE networking.
  Future<StoredMatchSummary> enqueueAiResult(String owner, StoredMatchSummary summary,
      Map<String, dynamic>? payload) => transaction(() async {
    final rows = await customSelect(
      'SELECT summary_json FROM ai_result_outbox WHERE owner_key = ? AND client_id = ?',
      variables: [Variable.withString(owner), Variable.withString(summary.id)],
    ).get();
    if (rows.isNotEmpty) {
      return StoredMatchSummary.fromJson(
        jsonDecode(rows.single.read<String>('summary_json')) as Map<String, dynamic>);
    }
    final next = summary.withAiSync(payload == null ? 'unrated' : 'pending');
    if (payload != null && (!owner.startsWith('user:') || payload['idempotencyKey'] != summary.id)) {
      throw ArgumentError('Invalid owner or idempotency key for AI result');
    }
    await customStatement('INSERT INTO ai_result_outbox VALUES (?, ?, ?, ?, ?)',
      [owner, summary.id, jsonEncode(payload ?? {}), jsonEncode(next.toJson()), next.aiSyncStatus]);
    await saveMatch(next, ownerKey: owner);
    return next;
  });

  Future<List<({StoredMatchSummary summary, Map<String, dynamic> payload})>> pendingAiResults(String owner) async {
    final rows = await customSelect(
      "SELECT summary_json, payload_json FROM ai_result_outbox WHERE owner_key = ? AND status = 'pending' ORDER BY rowid",
      variables: [Variable.withString(owner)],
    ).get();
    return rows.map((row) => (
      summary: StoredMatchSummary.fromJson(jsonDecode(row.read<String>('summary_json')) as Map<String, dynamic>),
      payload: jsonDecode(row.read<String>('payload_json')) as Map<String, dynamic>,
    )).toList();
  }

  /// Terminal status and ID replacement are atomic, including process death/restart.
  Future<StoredMatchSummary> finishAiResult(String owner, StoredMatchSummary local,
      {required String status, String? serverId, double? ratingDelta}) => transaction(() async {
    final rows = await customSelect(
      'SELECT status, summary_json FROM ai_result_outbox WHERE owner_key = ? AND client_id = ?',
      variables: [Variable.withString(owner), Variable.withString(local.id)],
    ).get();
    if (rows.isEmpty) throw StateError('AI outbox entry missing');
    if (rows.single.read<String>('status') != 'pending') {
      return StoredMatchSummary.fromJson(
        jsonDecode(rows.single.read<String>('summary_json')) as Map<String, dynamic>);
    }
    if (status == 'confirmed' && (serverId == null || serverId.isEmpty)) {
      throw ArgumentError('Confirmed AI result requires canonical server ID');
    }
    final updated = local.withAiSync(status, serverId: serverId, ratingDelta: ratingDelta);
    await customStatement('UPDATE ai_result_outbox SET status = ?, summary_json = ?, payload_json = ? WHERE owner_key = ? AND client_id = ?',
      [status, jsonEncode(updated.toJson()), '{}', owner, local.id]);
    await customStatement('DELETE FROM local_matches WHERE owner_key = ? AND id = ?', [owner, local.id]);
    await saveMatch(updated, ownerKey: owner);
    return updated;
  });

  Future<void> saveMatch(StoredMatchSummary match, {String ownerKey = 'guest'}) async {
    await customStatement(
      '''INSERT OR REPLACE INTO local_matches (
        owner_key, id, mode, white_name, black_name, result, termination_reason, pgn,
        final_fen, uci_moves_json, bot_id, xp_delta, ap_delta,
        is_verified_server, is_practice_only, played_at, initial_fen, white_army_id, black_army_id, ai_sync_status, client_match_id, ai_rating_delta, history_json
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        ownerKey,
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
        match.initialFen,
        match.whiteArmyId,
        match.blackArmyId,
        match.aiSyncStatus,
        match.clientMatchId,
        match.aiRatingDelta,
        jsonEncode(match.historyMetadata),
      ],
    );
  }

  Map<String, dynamic> _decodeHistoryMetadata(String? raw) {
    try {
      final decoded = jsonDecode(raw ?? '{}');
      return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
    } catch (_) {
      return const {};
    }
  }

  Future<List<StoredMatchSummary>> loadMatches({int limit = 100, int offset = 0, String ownerKey = 'guest'}) async {
    final rows = await customSelect(
      'SELECT * FROM local_matches WHERE owner_key = ? ORDER BY played_at DESC, id DESC LIMIT ? OFFSET ?',
      variables: [Variable.withString(ownerKey), Variable.withInt(limit), Variable.withInt(offset)],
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
        initialFen: r.readNullable<String>('initial_fen'),
        whiteArmyId: r.readNullable<String>('white_army_id'),
        blackArmyId: r.readNullable<String>('black_army_id'),
        uciMoves: movesRaw.map((e) => e.toString()).toList(),
        botId: r.readNullable<String>('bot_id'),
        xpDelta: r.read<int>('xp_delta'),
        apDelta: r.read<int>('ap_delta'),
        isVerifiedServer: r.read<int>('is_verified_server') == 1,
        isPracticeOnly: r.read<int>('is_practice_only') == 1,
        aiSyncStatus: r.readNullable<String>('ai_sync_status'),
        clientMatchId: r.readNullable<String>('client_match_id'),
        aiRatingDelta: r.readNullable<double>('ai_rating_delta'),
        historyMetadata: _decodeHistoryMetadata(r.readNullable<String>('history_json')),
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
  static const _premoveLimitKey = 'ascendra_premove_limit';
  static const _lastPlayTcKey = 'ascendra_last_play_tc';
  static const _lastPlayModeKey = 'ascendra_last_play_mode';
  Future<int> getPremoveLimit() async =>
      (await SharedPreferences.getInstance()).getInt(_premoveLimitKey) == 5 ? 5 : 1;
  Future<void> setPremoveLimit(int limit) async {
    await (await SharedPreferences.getInstance()).setInt(_premoveLimitKey,limit == 5 ? 5 : 1);
  }
  Future<String?> getLastPlayTc() async =>
      (await SharedPreferences.getInstance()).getString(_lastPlayTcKey);
  Future<void> setLastPlayTc(String label) async {
    await (await SharedPreferences.getInstance()).setString(_lastPlayTcKey, label);
  }
  Future<String> getLastPlayMode() async =>
      (await SharedPreferences.getInstance()).getString(_lastPlayModeKey) == 'casual' ? 'casual' : 'ranked';
  Future<void> setLastPlayMode(String mode) async {
    await (await SharedPreferences.getInstance()).setString(_lastPlayModeKey, mode == 'casual' ? 'casual' : 'ranked');
  }

  static const _humanOnlyKey = 'ascendra_matchmaking_human_only';

  Future<bool> getHumanOnly() async =>
      (await SharedPreferences.getInstance()).getBool(_humanOnlyKey) ?? false;

  Future<void> setHumanOnly(bool value) async {
    await (await SharedPreferences.getInstance()).setBool(_humanOnlyKey, value);
  }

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
