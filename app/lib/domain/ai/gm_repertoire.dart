import 'dart:convert';
import 'dart:math';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/services.dart';
import '../chess/chess_game_controller.dart';
import '../models/local_bot_roster.dart';

/// Observed opening frequencies, not a promise of exact player strength.
class GmRepertoire {
  // Generic fallback only where no observed player continuation is available.
  // These are common openings, not claims about a player's actual repertoire.
  static const _fallbackLines = <List<String>>[
    ['e4','e5','Nf3','Nc6','Bb5','a6','Ba4','Nf6','O-O','Be7'],
    ['e4','c5','Nf3','d6','d4','cxd4','Nxd4','Nf6','Nc3','a6'],
    ['d4','d5','c4','e6','Nc3','Nf6','Bg5','Be7','e3','O-O'],
    ['e4','e6','d4','d5','Nc3','Nf6','e5','Nfd7'],
    ['d4','Nf6','c4','g6','Nc3','Bg7','e4','d6'],
    ['Nf3','d5','c4','e6','g3','Nf6','Bg2','Be7'],
  ];
  static Map<String, List<String>>? _fallback;
  static Map<String, List<String>> get fallback {
    if (_fallback != null) return _fallback!;
    final positions = <String, List<String>>{};
    for (final line in _fallbackLines) {
      final game = ChessGameController();
      for (final san in line) {
        final key = game.fen.split(' ').take(3).join(' ');
        if (!game.playSan(san)) break;
        final choices = positions.putIfAbsent(key, () => <String>[]);
        if (!choices.contains(san)) choices.add(san);
      }
    }
    return _fallback = positions;
  }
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
    final pos = Chess.fromSetup(Setup.parseFen(fen));
    final side = pos.turn == Side.white ? 'w' : 'b';
    final data = id == null ? null : (await load())[id + side];
    final positionKey = pos.fen.split(' ').take(3).join(' ');
    final candidates = data is Map && data['lines'] is Map
        ? (data['lines'] as Map)[positionKey] : null;
    if (candidates is! List || candidates.isEmpty) {
      final common = fallback[positionKey] ?? const <String>[];
      if (common.isEmpty) return null;
      final san = common[Random(fen.hashCode ^ profile.avatarSeed).nextInt(common.length)];
      try {
        final move = pos.parseSan(san);
        if (move is NormalMove && pos.isLegal(move)) {
          return EngineBookMove(ChessGameController.toStandardUci(pos, move), san);
        }
      } catch (_) {}
      return null;
    }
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
