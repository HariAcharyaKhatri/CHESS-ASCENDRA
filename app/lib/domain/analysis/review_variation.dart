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

  static List<ReviewVariation> fromMove(AnalyzedMove move, {List<MoveAlternative>? extra}) {
    final alternatives = extra ?? move.alternatives;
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
    if (continuation != null && !result.any((line) =>
        line.ucis.join(' ') == continuation.ucis.join(' '))) {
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
