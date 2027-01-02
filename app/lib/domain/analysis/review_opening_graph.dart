import 'dart:convert';
import 'dart:io' show gzip;
import 'package:dartchess/dartchess.dart';
import 'package:flutter/services.dart';

class ReviewOpeningMatch {
  final List<bool> book;
  final String? name;
  const ReviewOpeningMatch(this.book, this.name);
}

/// Review-only catalogue. A catalogue edge is not an engine evaluation.
class ReviewOpeningGraph {
  final Map<String, dynamic> _nodes;
  const ReviewOpeningGraph._(this._nodes);
  static ReviewOpeningGraph? cached;
  static Future<ReviewOpeningGraph?>? _loading;
  static Future<ReviewOpeningGraph?> load() => _loading ??= _load();
  static Future<ReviewOpeningGraph?> _load() async {
    try {
      final bytes = await rootBundle.load('assets/config/openingGraph.v1.json.gz');
      final raw = utf8.decode(gzip.decode(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes)));
      return cached = ReviewOpeningGraph._(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      _loading = null; // Retry on a later review, never invent a book match.
      return null;
    }
  }

  static String positionKey(Position position) {
    final fields = position.fen.split(' ');
    if (fields.length < 4) return '';
    if (fields[3] != '-') {
      final target = fields[3];
      var legalEp = false;
      for (final square in Square.values) {
        final piece = position.board.pieceAt(square);
        if (piece?.color != position.turn || piece?.role != Role.pawn) continue;
        try {
          final move = NormalMove.fromUci('${square.name}$target');
          if (position.isLegal(move)) { legalEp = true; break; }
        } catch (_) {}
      }
      if (!legalEp) fields[3] = '-';
    }
    return fields.take(4).join(' ');
  }

  String? nameAt(Position position) {
    final node = _nodes[positionKey(position)] as List<dynamic>?;
    return node != null && node[1] is String ? node[1] as String : null;
  }

  /// Legal catalogue continuations, not engine evaluations or game statistics.
  List<({String uci, String san})> continuations(Position position) {
    final node = _nodes[positionKey(position)] as List<dynamic>?;
    if (node == null || node.length < 3 || node[2] is! List) {
      return const [];
    }
    final result = <({String uci, String san})>[];
    for (final raw in node[2] as List) {
      if (raw is! String) {
        continue;
      }
      try {
        final move = position.normalizeMove(NormalMove.fromUci(raw));
        if (move is! NormalMove || !position.isLegal(move)) {
          continue;
        }
        final (_, san) = position.makeSan(move);
        result.add((uci: raw, san: san));
      } catch (_) { /* Ignore invalid catalogue entries. */ }
    }
    return result;
  }

  ReviewOpeningMatch match(String initialFen, List<String> moves) {
    final book = List<bool>.filled(moves.length, false);
    if (initialFen != Chess.initial.fen) return ReviewOpeningMatch(book, null);
    Position pos = Chess.initial;
    String? name;
    for (var i = 0; i < moves.length; i++) {
      try {
        final norm = pos.normalizeMove(NormalMove.fromUci(moves[i]));
        if (norm is! NormalMove || !pos.isLegal(norm)) break;
        final node = _nodes[positionKey(pos)] as List<dynamic>?;
        final uci = moves[i].toLowerCase();
        book[i] = node != null && (node[2] as List<dynamic>).contains(uci);
        final (next, _) = pos.makeSan(norm);
        final reached = _nodes[positionKey(next)] as List<dynamic>?;
        if (reached != null && reached[1] is String) name = reached[1] as String;
        pos = next;
      } catch (_) { break; }
    }
    return ReviewOpeningMatch(book, name);
  }
}
