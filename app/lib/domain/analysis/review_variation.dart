import 'package:dartchess/dartchess.dart';
import '../chess/chess_game_controller.dart';
import 'game_review_service.dart';

/// Immutable, independent replay of a legal variation from its analyzed root.
class ReviewVariation {
  final String label;
  final String source;
  final List<Position> positions;
  final List<String> ucis;
  final List<String> sans;
  final int? evalWhiteCp;
  final int? mateInWhite;
  final int? depth;

  const ReviewVariation._({
    required this.label, required this.source, required this.positions,
    required this.ucis, required this.sans, this.evalWhiteCp, this.mateInWhite, this.depth,
  });

  static ReviewVariation? fromLine({
    required String rootFen, required String label, required String source,
    List<String> uci = const [], List<String> san = const [],
    int? evalWhiteCp, int? mateInWhite, int? depth,
  }) {
    try {
      Position pos = Chess.fromSetup(Setup.parseFen(rootFen));
      final positions = <Position>[pos];
      final ucis = <String>[], sans = <String>[];
      final useUci = uci.isNotEmpty;
      for (final raw in (useUci ? uci : san).take(16)) {
        if (pos.isCheckmate || pos.isStalemate || pos.isInsufficientMaterial) break;
        try {
          final mv = useUci ? pos.normalizeMove(NormalMove.fromUci(raw)) : pos.parseSan(raw);
          if (mv is! NormalMove || !pos.isLegal(mv)) break;
          ucis.add(ChessGameController.toStandardUci(pos, mv));
          final (next, notation) = pos.makeSan(mv);
          sans.add(notation);
          positions.add(next);
          pos = next;
        } catch (_) { break; }
      }
      if (ucis.isEmpty) return null;
      return ReviewVariation._(
        label: label, source: source, positions: List.unmodifiable(positions),
        ucis: List.unmodifiable(ucis), sans: List.unmodifiable(sans),
        evalWhiteCp: evalWhiteCp, mateInWhite: mateInWhite, depth: depth,
      );
    } catch (_) { return null; }
  }

  /// Keep genuine evaluated engine alternatives only. Normalize root UCI/SAN
  /// from the actual position, truncate illegal PV tails, and deduplicate by
  /// canonical root move. No best/played fallback is manufactured as an engine line.
  static List<MoveAlternative> vettedAlternatives(String rootFen, Iterable<MoveAlternative> candidates) {
    final result = <MoveAlternative>[];
    final seen = <String>{};
    for (final alt in candidates) {
      if (result.length == 3) break;
      if (alt.evalWhiteCp.abs() > 30000) continue;
      final root = fromLine(rootFen: rootFen, label: '', source: '', uci: [alt.uci]);
      if (root == null || !seen.add(root.ucis.first)) continue;
      final pv = alt.pvUci.isEmpty ? null : fromLine(rootFen: rootFen,
          label: '', source: '', uci: alt.pvUci);
      final legalPv = pv != null && pv.ucis.first == root.ucis.first
          ? pv.ucis : root.ucis;
      result.add(MoveAlternative(
        uci: root.ucis.first, san: root.sans.first, evalWhiteCp: alt.evalWhiteCp,
        pvUci: legalPv.take(12).toList(growable: false),
        depth: alt.depth != null && alt.depth! >= 0 && alt.depth! <= 80 ? alt.depth : null,
        mateInWhite: alt.mateInWhite != null && alt.mateInWhite!.abs() <= 200 ? alt.mateInWhite : null,
      ));
    }
    return List.unmodifiable(result);
  }

  static List<Map<String, dynamic>> alternativesPayload(AnalyzedMove move) =>
      vettedAlternatives(move.fenBefore, move.alternatives).map((alt) => <String, dynamic>{
        'uci': alt.uci, 'san': alt.san, 'evalWhiteCp': alt.evalWhiteCp,
        'pvUci': alt.pvUci,
        if (alt.depth != null) 'depth': alt.depth,
        if (alt.mateInWhite != null) 'mateInWhite': alt.mateInWhite,
      }).toList(growable: false);

  /// A compact old normal upload can lose its extra lines. Retain the richer
  /// local copy only when its engine family, per-ply scores, labels, depth and
  /// best moves exactly match. Full/verified/authoritative data always wins.
  static bool sameQualityRicherLocal(GameReviewReport local, GameReviewReport remote, Map metadata) {
    if (metadata['analysisLevel'] != 'normal' ||
        metadata['verificationStatus'] != 'unverified' ||
        metadata['executionEnv'] != 'android_on_device') {
      return false;
    }
    String engineFamily(String source) => source.toLowerCase().contains('stockfish')
        ? 'stockfish' : (source.toLowerCase().contains('dart') || source.toLowerCase().contains('hybrid_local')) ? 'dart' : '';
    final family = engineFamily(local.analysisSource);
    if (family.isEmpty || family != engineFamily(remote.analysisSource) ||
        local.accuracyVersion != remote.accuracyVersion || local.moves.length != remote.moves.length ||
        local.whiteAccuracy != remote.whiteAccuracy || local.blackAccuracy != remote.blackAccuracy) {
      return false;
    }
    int localLines = 0, remoteLines = 0;
    for (int i = 0; i < local.moves.length; i++) {
      final a = local.moves[i], b = remote.moves[i];
      if (a.uci != b.uci || a.fenBefore != b.fenBefore || a.evalBeforeCp != b.evalBeforeCp ||
          a.evalAfterCp != b.evalAfterCp || a.quality != b.quality || a.moveAccuracy != b.moveAccuracy ||
          a.actualDepth != b.actualDepth || a.bestAlternativeUci != b.bestAlternativeUci) {
        return false;
      }
      final aLines = vettedAlternatives(a.fenBefore, a.alternatives);
      final bLines = vettedAlternatives(b.fenBefore, b.alternatives);
      if (aLines.length < bLines.length) return false;
      // Never discard an existing server line: each remote line must be a
      // matching, equal-score prefix of its local counterpart.
      for (final remoteLine in bLines) {
        final localLine = aLines.where((line) => line.uci == remoteLine.uci).firstOrNull;
        if (localLine == null || localLine.evalWhiteCp != remoteLine.evalWhiteCp ||
            (remoteLine.mateInWhite != null && localLine.mateInWhite != remoteLine.mateInWhite) ||
            (remoteLine.depth != null && (localLine.depth == null || localLine.depth! < remoteLine.depth!)) ||
            localLine.pvUci.length < remoteLine.pvUci.length ||
            localLine.pvUci.take(remoteLine.pvUci.length).join(' ') != remoteLine.pvUci.join(' ')) {
          return false;
        }
      }
      localLines += aLines.length;
      remoteLines += bLines.length;
    }
    return localLines > remoteLines;
  }

  static List<ReviewVariation> fromMove(AnalyzedMove move, {List<MoveAlternative>? extra}) {
    final alternatives = vettedAlternatives(move.fenBefore, extra ?? move.alternatives);
    final result = <ReviewVariation>[];
    for (int i = 0; i < alternatives.length; i++) {
      final alt = alternatives[i];
      // A reported alternative PV must begin with that alternative's UCI.
      final uci = alt.pvUci.isNotEmpty && alt.pvUci.first == alt.uci ? alt.pvUci : [alt.uci];
      final line = fromLine(
        rootFen: move.fenBefore, label: 'Line ${i + 1}',
        source: extra != null ? 'Stockfish Light · new position search' : move.analysisSource,
        uci: uci, evalWhiteCp: alt.evalWhiteCp, mateInWhite: alt.mateInWhite, depth: alt.depth,
      );
      if (line != null) result.add(line);
    }
    if (result.isEmpty && move.bestAlternativeUci != null) {
      final best = fromLine(
        rootFen: move.fenBefore, label: 'Saved best move',
        source: move.analysisSource, uci: [move.bestAlternativeUci!],
        evalWhiteCp: move.evalBeforeCp, depth: move.actualDepth,
      );
      if (best != null) result.add(best);
    }
    // Existing review PV is the played continuation on Android; server reviews may
    // contain a different PV. Mark it as saved, validate legally, and never attach
    // a played-move evaluation to a different root move.
    final continuation = fromLine(
      rootFen: move.fenBefore, label: 'Saved continuation', source: move.analysisSource,
      san: move.principalVariationSan,
    );
    if (result.length < 3 && continuation != null && !result.any((line) =>
        line.ucis.first == continuation.ucis.first)) {
      result.add(continuation);
    }
    return result;
  }

  String get evaluation {
    if (mateInWhite != null) return mateInWhite! < 0 ? '−M${mateInWhite!.abs()}' : '+M${mateInWhite!.abs()}';
    final cp = evalWhiteCp;
    return cp == null ? 'Eval unavailable' : '${cp >= 0 ? '+' : ''}${(cp / 100).toStringAsFixed(2)}';
  }
}
