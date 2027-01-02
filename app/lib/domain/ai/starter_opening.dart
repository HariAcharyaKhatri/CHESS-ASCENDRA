import 'dart:convert';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/services.dart';
import '../analysis/review_opening_graph.dart';

/// Five full moves of curated opening play for weaker offline opponents.
/// The book is position keyed, so transpositions work; it is not a claim of
/// engine-perfect play. The caller uses a bounded tactical search off book.
class StarterOpening {
  static const plies = 10;
  static bool applies(int elo, bool gm, int ply) => !gm && elo <= 1200 && ply >= 0 && ply < plies;
  static Future<Map<String, dynamic>?>? _loading;
  static Future<Map<String, dynamic>?> _load() => _loading ??= _read();
  static Future<Map<String, dynamic>?> _read() async {
    try {
      return jsonDecode(await rootBundle.loadString('assets/config/starterOpeningBook.json')) as Map<String, dynamic>;
    } catch (_) {
      _loading = null;
      return null;
    }
  }

  static Future<String?> choose(String fen, String salt) async {
    final book = await _load();
    if (book == null) return null;
    try {
      final position = Chess.fromSetup(Setup.parseFen(fen));
      final choices = book[ReviewOpeningGraph.positionKey(position)];
      if (choices is! List || choices.isEmpty) return null;
      final legal = <String>[];
      for (final value in choices.whereType<String>()) {
        try {
          final move = position.normalizeMove(NormalMove.fromUci(value));
          if (move is NormalMove && position.isLegal(move)) legal.add(value);
        } catch (_) {}
      }
      if (legal.isEmpty) return null;
      var hash = 0;
      for (final c in salt.codeUnits) { hash = (hash * 31 + c) & 0xffffffff; }
      return legal[hash % (legal.length < 2 ? legal.length : 2)];
    } catch (_) {
      return null;
    }
  }
}
