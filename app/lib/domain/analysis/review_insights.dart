import 'dart:convert';
import 'package:dartchess/dartchess.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'game_review_service.dart';

class ReviewBookmark {
  final String ownerKey;
  final String matchId;
  final int cursor; // 0-based index into report.moves
  final String moveLabel; // e.g. "18…Nf6" or "18.Nf3"
  final bool flipped;
  final int totalPlies;
  final String accuracyVersion;
  final int updatedAtMs;

  const ReviewBookmark({
    required this.ownerKey,
    required this.matchId,
    required this.cursor,
    required this.moveLabel,
    required this.flipped,
    required this.totalPlies,
    required this.accuracyVersion,
    required this.updatedAtMs,
  });

  static String formatMoveLabel(int moveNumber, Side side, String san) =>
      side == Side.white ? '$moveNumber.$san' : '$moveNumber…$san';

  Map<String, dynamic> toJson() => {
        'ownerKey': ownerKey,
        'matchId': matchId,
        'cursor': cursor,
        'moveLabel': moveLabel,
        'flipped': flipped,
        'totalPlies': totalPlies,
        'accuracyVersion': accuracyVersion,
        'updatedAtMs': updatedAtMs,
      };

  static ReviewBookmark? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final ownerKey = raw['ownerKey'];
    final matchId = raw['matchId'];
    final cursor = raw['cursor'];
    final moveLabel = raw['moveLabel'];
    final flipped = raw['flipped'];
    final totalPlies = raw['totalPlies'];
    final accuracyVersion = raw['accuracyVersion'];
    final updatedAtMs = raw['updatedAtMs'];
    if (ownerKey is! String || ownerKey.isEmpty) return null;
    if (matchId is! String || matchId.isEmpty) return null;
    if (cursor is! int || cursor < 0) return null;
    if (totalPlies is! int || totalPlies <= cursor) return null;
    if (moveLabel is! String || moveLabel.trim().isEmpty) return null;
    if (flipped is! bool) return null;
    if (accuracyVersion is! String || accuracyVersion.isEmpty) return null;
    if (updatedAtMs is! int) return null;
    return ReviewBookmark(
      ownerKey: ownerKey,
      matchId: matchId,
      cursor: cursor,
      moveLabel: moveLabel,
      flipped: flipped,
      totalPlies: totalPlies,
      accuracyVersion: accuracyVersion,
      updatedAtMs: updatedAtMs,
    );
  }
}

/// Scoped local bookmark for resuming a completed game review at the last
/// viewed main-line move and board orientation. Never stores chat or PGN.
class ReviewBookmarkStore {
  static String _key(String ownerKey, String matchId) =>
      'ascendra_review_bookmark_v1:$ownerKey:$matchId';

  static Future<ReviewBookmark?> load({
    required String ownerKey,
    required String matchId,
    required GameReviewReport report,
    int initialFullmoveNumber = 1,
    bool startsBlack = false,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(ownerKey, matchId));
      if (raw == null || raw.isEmpty) return null;
      final bm = ReviewBookmark.fromJson(jsonDecode(raw));
      if (bm == null ||
          bm.ownerKey != ownerKey ||
          bm.matchId != matchId ||
          bm.totalPlies != report.moves.length ||
          bm.accuracyVersion != report.accuracyVersion) {
        await prefs.remove(_key(ownerKey, matchId));
        return null;
      }
      final move = report.moves[bm.cursor];
      final moveNum = initialFullmoveNumber + ((bm.cursor + (startsBlack ? 1 : 0)) ~/ 2);
      final expectedLabel = ReviewBookmark.formatMoveLabel(moveNum, move.playedBy, move.san);
      if (bm.moveLabel != expectedLabel) {
        await prefs.remove(_key(ownerKey, matchId));
        return null;
      }
      return bm;
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(ReviewBookmark bookmark) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key(bookmark.ownerKey, bookmark.matchId), jsonEncode(bookmark.toJson()));
    } catch (_) {}
  }

  static Future<void> clear(String ownerKey, String matchId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key(ownerKey, matchId));
    } catch (_) {}
  }
}

class TurningPoint {
  final int index; // 0-based index into report.moves
  final String moveLabel;
  final double winLossPct;
  final String? bestAlternativeSan;

  const TurningPoint({
    required this.index,
    required this.moveLabel,
    required this.winLossPct,
    this.bestAlternativeSan,
  });
}

/// Finds the largest verified loss of winning chances (>= 10 pp) using the
/// existing report evaluations without running another engine pass.
TurningPoint? findTurningPoint(
  GameReviewReport report, {
  Side? playerSide,
  int initialFullmoveNumber = 1,
  bool startsBlack = false,
  double minLossPct = 10.0,
}) {
  TurningPoint? best;
  final graph = report.evalGraphWinPercent;
  for (var i = 0; i < report.moves.length; i++) {
    final move = report.moves[i];
    if (playerSide != null && move.playedBy != playerSide) continue;
    if (move.quality == MoveQuality.forced || move.quality == MoveQuality.book) continue;
    if (move.isBookMove) continue;

    double? loss;
    final acc = move.accuracyInput;
    if (acc != null && acc.depth > 0) {
      loss = acc.bestWin - acc.playedWin;
    } else if (graph.length == report.moves.length + 1 && (move.actualDepth ?? 0) > 0) {
      final beforeWhite = graph[i];
      final afterWhite = graph[i + 1];
      if (beforeWhite.isFinite && afterWhite.isFinite) {
        final beforeMover = move.playedBy == Side.white ? beforeWhite : 100.0 - beforeWhite;
        final afterMover = move.playedBy == Side.white ? afterWhite : 100.0 - afterWhite;
        loss = beforeMover - afterMover;
      }
    }
    if (loss == null || !loss.isFinite || loss < minLossPct) continue;
    if (best == null || loss > best.winLossPct) {
      final moveNum = initialFullmoveNumber + ((i + (startsBlack ? 1 : 0)) ~/ 2);
      best = TurningPoint(
        index: i,
        moveLabel: ReviewBookmark.formatMoveLabel(moveNum, move.playedBy, move.san),
        winLossPct: (loss * 10).round() / 10,
        bestAlternativeSan: move.bestAlternativeSan,
      );
    }
  }
  return best;
}
