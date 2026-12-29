import 'package:flutter/foundation.dart';
import 'api_client.dart';

class CampaignMoveResult {
  final bool duplicate;
  final String matchId;
  final String status;
  final String currentFen;
  final String pgn;
  final int ply;
  final int receiptPly;
  final String verificationLevel;
  final String? playerMoveUci;
  final String? botMoveUci;
  final String? botMoveSan;
  final Map<String, dynamic>? completion;
  final Map<String, dynamic> matchJson;

  const CampaignMoveResult({
    required this.duplicate,
    required this.matchId,
    required this.status,
    required this.currentFen,
    required this.pgn,
    required this.ply,
    required this.receiptPly,
    required this.verificationLevel,
    this.playerMoveUci,
    this.botMoveUci,
    this.botMoveSan,
    this.completion,
    required this.matchJson,
  });

  factory CampaignMoveResult.fromJson(Map<String, dynamic> json) {
    final match = Map<String, dynamic>.from((json['match'] as Map?) ?? const {});
    final pMove = json['playerMove'] as Map?;
    final bMove = json['botMove'] as Map?;
    final comp = json['completion'] as Map?;
    return CampaignMoveResult(
      duplicate: json['duplicate'] == true,
      matchId: match['id']?.toString() ?? '',
      status: match['status']?.toString() ?? 'active',
      currentFen: match['currentFen']?.toString() ?? '',
      pgn: match['pgn']?.toString() ?? '',
      // Older servers returned stale top-level ply on duplicate responses.
      ply: (match['moves'] as List?)?.length ?? (json['ply'] as num?)?.toInt() ?? 0,
      receiptPly: (json['receiptPly'] as num?)?.toInt() ??
          (json['ply'] as num?)?.toInt() ?? ((match['moves'] as List?)?.length ?? 0),
      verificationLevel: json['verificationLevel']?.toString() ??
          match['verificationLevel']?.toString() ??
          'server_authoritative',
      playerMoveUci: pMove?['uci']?.toString(),
      botMoveUci: bMove?['uci']?.toString(),
      botMoveSan: bMove?['san']?.toString(),
      completion: comp != null ? Map<String, dynamic>.from(comp) : null,
      matchJson: match,
    );
  }
}

class CampaignStartResult {
  final String matchId;
  final String mode;
  final String playerColor;
  final String initialFen;
  final String currentFen;
  final String verificationLevel;
  final bool isCustomPosition;
  final bool forcedPracticeOnly;
  final bool isRewardEligible;
  final String? openingBotMoveUci;
  final int ply;
  final Map<String, dynamic> matchJson;

  const CampaignStartResult({
    required this.matchId,
    required this.mode,
    required this.playerColor,
    required this.initialFen,
    required this.currentFen,
    required this.verificationLevel,
    required this.isCustomPosition,
    required this.forcedPracticeOnly,
    required this.isRewardEligible,
    this.openingBotMoveUci,
    required this.ply,
    required this.matchJson,
  });

  factory CampaignStartResult.fromJson(Map<String, dynamic> json) {
    final match = Map<String, dynamic>.from((json['match'] as Map?) ?? const {});
    final opening = json['openingBotMove'] as Map?;
    return CampaignStartResult(
      matchId: match['id']?.toString() ?? '',
      mode: match['mode']?.toString() ?? 'bot_practice',
      playerColor: match['playerColor']?.toString() ?? 'white',
      initialFen: match['initialFen']?.toString() ?? '',
      currentFen: match['currentFen']?.toString() ?? '',
      verificationLevel: json['verificationLevel']?.toString() ??
          match['verificationLevel']?.toString() ??
          'server_authoritative',
      isCustomPosition: json['isCustomPosition'] == true || match['isCustomPosition'] == true,
      forcedPracticeOnly: json['forcedPracticeOnly'] == true,
      isRewardEligible: match['isRewardEligible'] == true,
      openingBotMoveUci: opening?['uci']?.toString(),
      ply: (json['ply'] as num?)?.toInt() ?? ((match['moves'] as List?)?.length ?? 0),
      matchJson: match,
    );
  }
}

/// Thin REST adapter for Phase 15 server-authoritative campaign games.
/// Client never chooses or supplies bot moves; every move sends `expectedPly`
/// and a stable `idempotencyKey` so retries never regenerate a different bot reply.
class CampaignMatchClient {
  final Future<Map<String, dynamic>> Function(String path) _get;
  final Future<Map<String, dynamic>> Function(String path, Map<String, dynamic> body) _post;

  CampaignMatchClient(AscendraApiClient api)
      : _get = ((path) => api.getJson(path, timeout: const Duration(seconds: 25))),
        _post = ((path, body) => api.postJson(path, body, timeout: const Duration(seconds: 30)));

  @visibleForTesting
  CampaignMatchClient.withHandlers({
    required Future<Map<String, dynamic>> Function(String path) onGet,
    required Future<Map<String, dynamic>> Function(String path, Map<String, dynamic> body) onPost,
  })  : _get = onGet,
        _post = onPost;

  Future<List<Map<String, dynamic>>> listActiveMatches({String? botId}) async {
    final qs = (botId != null && botId.isNotEmpty) ? '?botId=${Uri.encodeQueryComponent(botId)}' : '';
    final res = await _get('/bots/matches/active$qs');
    final raw = res['matches'];
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<CampaignStartResult> startMatch({
    required String botId,
    required String mode,
    required String playerColor,
    String? initialFen,
  }) async {
    final body = <String, dynamic>{
      'mode': mode,
      'playerColor': playerColor,
      if (initialFen != null && initialFen.trim().isNotEmpty) 'initialFen': initialFen.trim(),
    };
    final res = await _post('/bots/$botId/matches', body);
    return CampaignStartResult.fromJson(res);
  }

  Future<Map<String, dynamic>> getSnapshot({
    required String botId,
    required String matchId,
  }) async {
    return _get('/bots/$botId/matches/$matchId');
  }

  Future<CampaignMoveResult> submitMove({
    required String botId,
    required String matchId,
    required String uci,
    required int expectedPly,
    required String idempotencyKey,
  }) async {
    final res = await _post('/bots/$botId/matches/$matchId/move', {
      'uci': uci.toLowerCase(),
      'expectedPly': expectedPly,
      'idempotencyKey': idempotencyKey,
    });
    return CampaignMoveResult.fromJson(res);
  }

  Future<Map<String, dynamic>> resign({
    required String botId,
    required String matchId,
  }) async {
    return _post('/bots/$botId/matches/$matchId/resign', {});
  }

  Future<Map<String, dynamic>> claimDraw({
    required String botId,
    required String matchId,
  }) async {
    return _post('/bots/$botId/matches/$matchId/claim-draw', {});
  }

  Future<Map<String, dynamic>> offerDraw({
    required String botId,
    required String matchId,
  }) async {
    return _post('/bots/$botId/matches/$matchId/offer-draw', {});
  }

  /// Generates a deterministic-format idempotency key for retrying a single player move.
  static String buildMoveKey({
    required String matchId,
    required int expectedPly,
    required String uci,
  }) =>
      'm_${matchId}_p${expectedPly}_${uci.toLowerCase()}';

  /// Honest display helper distinguishing verified server rewards from offline/practice results.
  static String formatRewardSummary({
    required bool isPracticeOnly,
    required bool isCustomPosition,
    required bool isServerAuthoritative,
    required int xp,
    required int ap,
  }) {
    if (isCustomPosition) {
      return 'No rewards — Custom position (practice only; zero XP, AP, or Kingdom unlocks).';
    }
    if (isPracticeOnly) {
      return 'No rewards — Practice mode (no XP, AP, conquest wins, achievements, or army unlock awarded).';
    }
    if (isServerAuthoritative) {
      return '+$xp XP • +$ap AP (server-verified)';
    }
    return 'Offline provisional (local only — no trusted server XP, AP, or Kingdom unlocks).';
  }
}
