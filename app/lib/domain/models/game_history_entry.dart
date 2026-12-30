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
  /// History always shows the accuracy of the record's player, never the opponent.
  double? get playerAccuracy {
    if (playerSide == null || value('historyAccuracyVersion') != GameReviewService.accuracyFormulaVersion) return null;
    final raw = number(playerSide == Side.white ? 'whiteAccuracy' : 'blackAccuracy');
    return raw == null || !raw.isFinite || raw < 0 || raw > 100 ? null : raw.toDouble();
  }

  String participantUsername(Side side) {
    final color = side == Side.white ? 'white' : 'black';
    final recordedName = side == Side.white ? match.whiteName : match.blackName;
    final username = value('${color}Username');
    // Online AI handles are internal identifiers, not the opponent's name.
    // Keep human usernames and AI identity/profile IDs unchanged.
    if (profileTarget(side)?.isAi == true ||
        (username != null && RegExp(r'^ai_\d+$', caseSensitive: false).hasMatch(username))) {
      final displayName = value('${color}DisplayName') ?? recordedName;
      if (!RegExp(r'^ai_\d+$', caseSensitive: false).hasMatch(displayName) &&
          displayName.trim().isNotEmpty) {
        return displayName;
      }
    }
    return username ?? recordedName;
  }
  num? participantRating(Side side) =>
      number(side == Side.white ? 'whiteRatingAfter' : 'blackRatingAfter') ??
      number(side == Side.white ? 'whiteRatingBefore' : 'blackRatingBefore');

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
      case 'aborted':
        return '*';
    }
    if (playerSide != null && (raw == 'win' || raw == 'loss')) {
      return (raw == 'win') == (playerSide == Side.white) ? '1-0' : '0-1';
    }
    final pgnScore = RegExp(r'\[Result\s+"(1-0|0-1|1/2-1/2|\*)"\]')
        .firstMatch(match.pgn)
        ?.group(1);
    if (pgnScore != null) return pgnScore;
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

  ({String? id, String? url, int? version, bool isAi}) avatarFor(Side side) {
    final color = side == Side.white ? 'white' : 'black';
    final target = profileTarget(side);
    return (id: target?.id, url: value('${color}AvatarUrl'),
      version: number('${color}AvatarVersion')?.toInt(), isAi: target?.isAi == true);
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
        if (p is Map && identity(p['username']) != null) '${color}Username': identity(p['username']),
        if (p is Map && identity(p['displayName']) != null) '${color}DisplayName': identity(p['displayName']),
        '${color}AiIdentityId': ai ? participantId : null,
        '${color}CountryCode': p is Map ? p['countryCode'] : null,
        '${color}AvatarVersion': ai || p is! Map ? null : p['avatarVersion'],
        '${color}AvatarUrl': ai || p is! Map ? null : p['avatarUrl'],
      };
    }
    final metadata = <String, dynamic>{
      ...recordedProfile('white'),
      ...recordedProfile('black'),
      'historyAccuracyVersion': row['historyAccuracyVersion'],
      'whiteAccuracy': row['whiteAccuracy'],
      'blackAccuracy': row['blackAccuracy'],
      for (final key in [
        'status',
        'createdAt',
        'completedAt',
        'initialSeconds',
        'incrementSeconds',
        'whiteTimeMs',
        'blackTimeMs',
        'timeControlLabel',
        'timeCategory',
        'openingName',
        'ecoCode',
        'outcome',
        'totalPlies',
        'reviewStatus',
        'historyAccuracyVersion',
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

  /// Produce a complete legal PGN from recorded game metadata, without
  /// changing the saved analysis/replay or inventing missing game moves.
  /// Preserve comments/variations from a valid original when its mainline
  /// agrees with the authoritative move list.
  String? get exportPgn {
    PgnGame? parsed;
    try {
      if (match.pgn.trim().isNotEmpty) {
        final original = PgnGame.parsePgn(match.pgn);
        Position pos = match.initialFen != null && match.initialFen!.isNotEmpty
            ? Chess.fromSetup(Setup.parseFen(match.initialFen!))
            : PgnGame.startingPosition(original.headers);
        final ucis = <String>[];
        for (final node in original.moves.mainline()) {
          final move = pos.parseSan(node.san);
          if (move is! NormalMove || !pos.isLegal(move)) throw StateError('Illegal PGN move');
          ucis.add(ChessGameController.toStandardUci(pos, move));
          pos = pos.playUnchecked(move);
        }
        final complete = match.uciMoves.isEmpty ||
            (ucis.length == match.uciMoves.length &&
             List.generate(ucis.length, (i) => ucis[i] == match.uciMoves[i]).every((v) => v));
        if (complete && ucis.length >= plies) parsed = original;
      }
    } catch (_) {}
    if (parsed == null) {
      try {
        if (match.uciMoves.length < plies) return null;
        final timeline = ChessGameController(initialFen: match.initialFen ?? Chess.initial.fen);
        for (final uci in match.uciMoves) {
          if (!timeline.playUci(uci)) return null;
        }
        // A truly recorded zero-ply aborted game may be exported; an unknown
        // history record with neither moves nor PGN is not a complete replay.
        if (match.uciMoves.isEmpty && match.pgn.trim().isEmpty && score != '*') return null;
        parsed = PgnGame.parsePgn(timeline.exportPgn(
          whiteName: match.whiteName, blackName: match.blackName,
          playedAt: match.playedAt, resultOverride: score,
        ));
      } catch (_) { return null; }
    }
    final headers = parsed.headers;
    bool unknown(String? value) {
      final s = value?.trim().toLowerCase() ?? '';
      return s.isEmpty || s == '?' || s == 'unknown' || s == 'opponent' ||
          s == 'white' || s == 'black' || s == 'unknown campaign opponent';
    }
    void player(String tag, String name) {
      if (!unknown(name) || unknown(headers[tag])) headers[tag] = name.trim().isEmpty ? '?' : name;
    }
    player('White', match.whiteName);
    player('Black', match.blackName);
    if (unknown(headers['Event'])) headers['Event'] = 'Chess Ascendra ${match.mode}';
    if (unknown(headers['Site'])) headers['Site'] = 'Chess Ascendra';
    final date = DateTime.tryParse(value('createdAt') ?? '')?.toUtc();
    if (date != null || !RegExp(r'^\d{4}\.\d{2}\.\d{2}$').hasMatch(headers['Date'] ?? '')) {
      final d = date ?? match.playedAt.toUtc();
      headers['Date'] = '${d.year.toString().padLeft(4, '0')}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';
    }
    headers['Result'] = const {'1-0','0-1','1/2-1/2','*'}.contains(score) ? score : '*';
    if (match.initialFen != null && match.initialFen!.isNotEmpty && match.initialFen != Chess.initial.fen) {
      headers['SetUp'] = '1'; headers['FEN'] = match.initialFen!;
    } else if (match.initialFen == Chess.initial.fen) {
      headers.remove('SetUp');
      headers.remove('FEN');
    }
    final initial = number('initialSeconds');
    final increment = number('incrementSeconds');
    if (initial != null && initial > 0 && increment != null && increment >= 0) {
      headers['TimeControl'] = '${initial.toInt()}+${increment.toInt()}';
    }
    if (eco != null) headers['ECO'] = eco!;
    return parsed.makePgn();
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
