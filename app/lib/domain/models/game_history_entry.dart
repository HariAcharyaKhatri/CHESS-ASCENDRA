import 'package:dartchess/dartchess.dart';

import '../analysis/game_review_service.dart';
import '../chess/chess_game_controller.dart';
import 'bot_model.dart';

/// A stable public-profile identity, independent of the display name/colour.
class HistoryProfileTarget {
  final String id;
  final bool isAi;
  const HistoryProfileTarget(this.id, {this.isAi = false});
}

/// A completed game, including only metadata that is actually recorded.
class GameHistoryEntry {
  final StoredMatchSummary match;
  final Map<String, dynamic> metadata;
  final Side? playerSide;
  const GameHistoryEntry(
    this.match, {
    this.metadata = const {},
    this.playerSide,
  });

  String? value(String key) {
    final raw = metadata[key];
    return raw == null || raw.toString().trim().isEmpty ? null : raw.toString();
  }

  num? number(String key) => metadata[key] is num ? metadata[key] as num : null;
  String? get timeControl => value('timeControlLabel');
  String? get timeCategory => value('timeCategory');
  bool get _standardStart =>
      match.initialFen == null || match.initialFen == Chess.initial.fen;
  bool get _scandinavian =>
      _standardStart &&
      match.uciMoves.length >= 2 &&
      match.uciMoves[0] == 'e2e4' &&
      match.uciMoves[1] == 'd7d5';
  String? get opening => _scandinavian
      ? 'Scandinavian Defense'
      : value('openingName') ??
            (match.uciMoves.isNotEmpty && _standardStart
                ? GameReviewService.identifyOpening(match.uciMoves)
                : null);
  String? get eco => _scandinavian ? 'B01' : value('ecoCode');
  int get plies => number('totalPlies')?.toInt() ?? match.uciMoves.length;
  int get fullMoves => (plies + 1) ~/ 2;
  int? get durationSeconds => number('durationSeconds')?.toInt();
  String? get status => value('status');
  String? get reviewStatus => value('reviewStatus');
  String get score {
    final raw = value('outcome') ?? match.result;
    switch (raw) {
      case 'white_win':
      case '1-0':
        return '1-0';
      case 'black_win':
      case '0-1':
        return '0-1';
      case 'draw':
      case '1/2-1/2':
        return '1/2-1/2';
    }
    final pgnScore = RegExp(r'\[Result "(1-0|0-1|1/2-1/2|\*)"\]')
        .firstMatch(match.pgn)
        ?.group(1);
    if (pgnScore != null) return pgnScore;
    if (playerSide != null && (raw == 'win' || raw == 'loss')) {
      return (raw == 'win') == (playerSide == Side.white) ? '1-0' : '0-1';
    }
    return '—';
  }

  String? get relativeResult {
    if (score == '1/2-1/2') return 'draw';
    if (playerSide == null) {
      return ['win', 'loss'].contains(match.result) ? match.result : null;
    }
    if (score != '1-0' && score != '0-1') return null;
    return (score == '1-0') == (playerSide == Side.white) ? 'win' : 'loss';
  }

  num? get ratingDelta => playerSide == Side.white
      ? number('ratingDeltaWhite') ?? match.aiRatingDelta
      : playerSide == Side.black
      ? number('ratingDeltaBlack') ?? match.aiRatingDelta
      : match.aiRatingDelta;
  HistoryProfileTarget? profileTarget(Side side) {
    final color = side == Side.white ? 'white' : 'black';
    // No name-based lookup: local/offline rows without recorded IDs are text only.
    final ai = metadata['${color}AiIdentityId'];
    if (ai is String && ai.trim().isNotEmpty) {
      return HistoryProfileTarget(ai, isAi: true);
    }
    final user = metadata['${color}UserId'];
    if (user is String && user.trim().isNotEmpty) {
      return HistoryProfileTarget(user);
    }
    return null;
  }

  String playerLabel(Side side) {
    final white = side == Side.white;
    final rating =
        number(white ? 'whiteRatingAfter' : 'blackRatingAfter') ??
        number(white ? 'whiteRatingBefore' : 'blackRatingBefore');
    return '${white ? match.whiteName : match.blackName}${rating == null ? "" : " (${rating.round()})"}';
  }

  static GameHistoryEntry local(
    StoredMatchSummary match, {
    required String username,
    required String displayName,
  }) {
    final meta = match.historyMetadata;
    final explicit = meta['playerColor'];
    Side? side = explicit == 'white'
        ? Side.white
        : explicit == 'black'
        ? Side.black
        : null;
    if (side == null && !match.mode.toLowerCase().contains('pass')) {
      final names = [
        username,
        displayName,
      ].where((n) => n.trim().isNotEmpty).map((n) => n.toLowerCase());
      final w = names.contains(match.whiteName.toLowerCase());
      final b = names.contains(match.blackName.toLowerCase());
      if (w != b) side = w ? Side.white : Side.black;
    }
    return GameHistoryEntry(match, metadata: meta, playerSide: side);
  }

  static GameHistoryEntry? fromServer(
    Map row,
    String viewerId, {
    Map<String, String> botNames = const {},
  }) {
    final id = row['id']?.toString();
    final status = row['status']?.toString();
    if (id == null || id.isEmpty || !['completed', 'aborted', 'invalidated'].contains(status)) {
      return null;
    }
    final side = row['whiteUserId'] == viewerId
        ? Side.white
        : row['blackUserId'] == viewerId
        ? Side.black
        : null;
    if (side == null) return null;
    final rawDate = row['completedAt'] ?? row['createdAt'];
    final date = DateTime.tryParse(rawDate?.toString() ?? '');
    if (date == null) return null;
    final participants = row['participants'] is Map
        ? row['participants'] as Map
        : const {};
    String name(String color) {
      final p = participants[color];
      final name = p is Map
          ? (p['displayName'] ?? p['username'] ?? color).toString()
          : color;
      return name == 'Opponent' && row['botId'] != null
          ? botNames[row['botId'].toString()] ?? 'Unknown campaign opponent'
          : name;
    }

    final moves = row['moves'] is List
        ? (row['moves'] as List)
              .whereType<Map>()
              .map((m) => m['uci']?.toString() ?? '')
              .where((u) => u.isNotEmpty)
              .toList()
        : <String>[];
    final mode = switch (row['mode']) {
      'ranked_online' => 'Ranked Online',
      'casual_online' => 'Casual Online',
      'friend_online' => 'Friend Online',
      'bot_campaign' => 'Campaign Conquest',
      'bot_practice' =>
        row['aiIdentityId'] != null ? 'Online AI Practice' : 'Bot Practice',
      _ => row['mode']?.toString().replaceAll('_', ' ') ?? 'Match',
    };
    String? identity(Object? raw) =>
        raw is String && raw.trim().isNotEmpty ? raw : null;
    Map<String, dynamic> recordedProfile(String color) {
      final p = participants[color];
      final ai = p is Map && p['isAi'] == true;
      final participantId = identity(p is Map ? p['id'] : null);
      // Store null explicitly for the absent side so an authoritative row cannot
      // inherit an erroneous local ID during merge. Campaign botIds aren't AI profiles.
      return {
        '${color}UserId': ai ? null : identity(row['${color}UserId']) ?? participantId,
        '${color}AiIdentityId': ai ? participantId : null,
      };
    }
    final metadata = <String, dynamic>{
      ...recordedProfile('white'),
      ...recordedProfile('black'),
      for (final key in [
        'status',
        'timeControlLabel',
        'timeCategory',
        'openingName',
        'ecoCode',
        'outcome',
        'totalPlies',
        'reviewStatus',
        'durationSeconds',
        'ratingScope',
        'ratingSystem',
        'whiteRatingBefore',
        'whiteRatingAfter',
        'blackRatingBefore',
        'blackRatingAfter',
        'ratingDeltaWhite',
        'ratingDeltaBlack',
        'whiteAccuracy',
        'blackAccuracy',
      ])
        if (row[key] != null) key: row[key],
      'playerColor': side == Side.white ? 'white' : 'black',
    };
    final summary = StoredMatchSummary(
      id: id,
      mode: mode,
      whiteName: name('white'),
      blackName: name('black'),
      result: row['outcome']?.toString() ?? '—',
      terminationReason:
          row['terminationReason']?.toString().replaceAll('_', ' ') ??
          'Unknown',
      pgn: row['pgn']?.toString() ?? '',
      initialFen: row['initialFen']?.toString(),
      finalFen: row['currentFen']?.toString() ?? '',
      uciMoves: moves,
      playedAt: date,
      isPracticeOnly: mode.contains('Practice'),
      isVerifiedServer: ['server_authoritative', 'human_online_authoritative'].contains(row['verificationLevel']),
      botId: row['botId']?.toString(),
      historyMetadata: metadata,
    );
    return GameHistoryEntry(summary, metadata: metadata, playerSide: side);
  }

  /// Prefer server names/results and metadata, preserve complete on-device replay
  /// and cosmetics if the remote row omits them.
  GameHistoryEntry mergeLocal(GameHistoryEntry local) {
    final merged = {...local.metadata, ...metadata};
    final summary = StoredMatchSummary.fromJson({
      ...local.match.toJson(),
      ...match.toJson(),
      'uciMoves': match.uciMoves.isEmpty
          ? local.match.uciMoves
          : match.uciMoves,
      'pgn': match.pgn.isEmpty ? local.match.pgn : match.pgn,
      'initialFen': match.initialFen ?? local.match.initialFen,
      'finalFen': match.finalFen.isEmpty
          ? local.match.finalFen
          : match.finalFen,
      'whiteArmyId': local.match.whiteArmyId,
      'blackArmyId': local.match.blackArmyId,
      'whiteName':
          [
            'Opponent',
            'Unknown campaign opponent',
            'White',
            'white',
          ].contains(match.whiteName)
          ? local.match.whiteName
          : match.whiteName,
      'blackName':
          [
            'Opponent',
            'Unknown campaign opponent',
            'Black',
            'black',
          ].contains(match.blackName)
          ? local.match.blackName
          : match.blackName,
      'clientMatchId': local.match.clientMatchId,
      'aiSyncStatus': local.match.aiSyncStatus,
      'aiRatingDelta': local.match.aiRatingDelta,
      'historyMetadata': merged,
    });
    return GameHistoryEntry(
      summary,
      metadata: merged,
      playerSide: playerSide ?? local.playerSide,
    );
  }

  List<String> get moveLabels {
    try {
      final game = ChessGameController(
        initialFen: match.initialFen ?? Chess.initial.fen,
      );
      for (final u in match.uciMoves) {
        if (!game.playUci(u)) break;
      }
      return List.generate(game.moves.length, game.moveLabelAt);
    } catch (_) {
      return match.uciMoves;
    }
  }
}

List<GameHistoryEntry> mergeGameHistory(
  Iterable<GameHistoryEntry> local,
  Iterable<GameHistoryEntry> remote,
) {
  final entries = {for (final item in local) item.match.id: item};
  for (final item in remote) {
    final existing = entries[item.match.id];
    entries[item.match.id] = existing == null
        ? item
        : item.mergeLocal(existing);
  }
  // A completed AI outbox already replaces its temporary ID; clean any stale
  // duplicate remaining in the in-memory snapshot only when alias is explicit.
  for (final item in entries.values.toList()) {
    final alias = item.match.clientMatchId;
    if (alias != null && alias != item.match.id) entries.remove(alias);
  }
  return entries.values.toList()
    ..sort((a, b) => b.match.playedAt.compareTo(a.match.playedAt));
}
