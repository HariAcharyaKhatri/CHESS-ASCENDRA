import 'dart:convert';
import 'dart:math';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/services.dart';
import '../chess/chess_game_controller.dart';
import '../models/local_bot_roster.dart';

/// Observed opening frequencies, not a promise of exact player strength.
class GmRepertoire {
  static Future<Map<String, dynamic>>? _load;
  static Future<Map<String, dynamic>> load() => _load ??= rootBundle
      .loadString('assets/config/gm_openings.json')
      .then((s) => Map<String, dynamic>.from(jsonDecode(s) as Map))
      .catchError((Object _) => <String, dynamic>{});

  static Future<EngineBookMove?> choose({
    required LocalBotProfile profile,
    required String fen,
    required String initialFen,
    required List<String> sanHistory,
  }) async {
    if (!profile.isGrandmaster || initialFen != Chess.initial.fen || sanHistory.length >= 12) return null;
    final id = profile.fideUrl?.split('/').last;
    if (id == null) return null;
    final pos = Chess.fromSetup(Setup.parseFen(fen));
    final side = pos.turn == Side.white ? 'w' : 'b';
    final data = (await load())[id + side];
    if (data is! Map || data['lines'] is! Map) return null;
    final positionKey = pos.fen.split(' ').take(3).join(' ');
    final candidates = (data['lines'] as Map)[positionKey];
    if (candidates is! List) return null;
    final legal = <({String san, String uci, int count})>[];
    for (final item in candidates) {
      if (item is! List || item.length != 2 || item[0] is! String || item[1] is! int) continue;
      try {
        final move = pos.parseSan(item[0] as String);
        if (move is! NormalMove || !pos.isLegal(move) || (item[1] as int) <= 0) continue;
        legal.add((san: item[0] as String, uci: ChessGameController.toStandardUci(pos, move), count: item[1] as int));
      } catch (_) { /* Ignore malformed source entries. */ }
    }
    if (legal.isEmpty) return null;
    var pick = Random(fen.hashCode ^ profile.avatarSeed).nextInt(legal.fold<int>(0, (n, m) => n + m.count));
    for (final move in legal) {
      pick -= move.count;
      if (pick < 0) return EngineBookMove(move.uci, move.san);
    }
    return null;
  }
}

class EngineBookMove {
  final String uci;
  final String san;
  const EngineBookMove(this.uci, this.san);
}
