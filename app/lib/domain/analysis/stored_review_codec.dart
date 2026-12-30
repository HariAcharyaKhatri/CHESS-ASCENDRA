import 'package:dartchess/dartchess.dart';
import '../chess/chess_game_controller.dart';
import 'game_review_service.dart';
import 'review_variation.dart';

/// Decode the exact same validated report for both the result and review UI.
GameReviewReport? decodeStoredGameReview(Map raw, {
  required String initialFen, required ChessGameController game,
  required int expectedPlyCount, required String openingPreview,
}) {
    if (raw['accuracyFormulaVersion'] != GameReviewService.accuracyFormulaVersion) return null;
    if (raw['executionEnv'] == 'android_on_device' &&
        raw['classificationFormulaVersion'] != GameReviewService.classificationFormulaVersion) {
      return null;
    }
    final positions = raw['positions'];
    final timeline = game.moves;
    final source = raw['source']?.toString() ??
        (raw['verificationStatus'] == 'verified' && raw['executionEnv'] == 'server_stockfish_v1'
          ? 'Verified server Stockfish ${raw['analysisLevel'] == 'full' ? 'deeper' : 'normal'}'
          : 'Saved own ${raw['engineName'] ?? 'device'} review');
    if (positions is! List || positions.isEmpty ||
        positions.length != timeline.length ||
        timeline.length != expectedPlyCount) {
      return null;
    }
    final whiteAccuracy = raw['whiteAccuracy'];
    final blackAccuracy = raw['blackAccuracy'];
    bool validAccuracy(dynamic value) => value == null ||
        (value is num && value.isFinite && value >= 0 && value <= 100);
    if (!validAccuracy(whiteAccuracy) || !validAccuracy(blackAccuracy)) return null;
    final moves = <AnalyzedMove>[];
    final graph = <int>[];
    final graphWin = <double>[];
    for (int i = 0; i < positions.length; i++) {
      final row = positions[i];
      final move = timeline[i];
      if (row is! Map || row['ply'] != i + 1 ||
          row['playedUci'] != move.uci ||
          row['side'] != (move.movedBy == Side.white ? 'w' : 'b')) {
        return null;
      }
      final before = row['evalBeforeCp'];
      final after = row['evalAfterCp'];
      if (before is! num || after is! num || !before.isFinite || !after.isFinite ||
          row['accuracy'] == null || !validAccuracy(row['accuracy'])) {
        return null;
      }
      final input = ReviewAccuracyInput.fromJson(row['accuracyInput']);
      if (input == null || (input.accuracy - (row['accuracy'] as num)).abs() > 0.11 ||
          row['depth'] != input.depth) { return null; }
      final classification = row['classification'].toString().toLowerCase()
          .replaceAll(RegExp(r'[^a-z]'), '');
      final quality = MoveQuality.values.where((q) =>
          q.name.toLowerCase() == classification ||
          q.displayLabel.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '') == classification ||
          (q == MoveQuality.missedOpportunity && classification == 'missedwin')).firstOrNull;
      if (quality == null) return null;
      final beforeCp = before.toInt();
      final afterCp = after.toInt();
      final moverDelta = move.movedBy == Side.white ? beforeCp - afterCp : afterCp - beforeCp;
      final win = move.movedBy == Side.white ? input.playedWin : 100.0 - input.playedWin;
      if (i == 0) {
        graph.add(beforeCp);
        graphWin.add(move.movedBy == Side.white ? input.bestWin : 100.0 - input.bestWin);
      }
      graph.add(afterCp);
      graphWin.add(win);
      moves.add(AnalyzedMove(
        ply: i + 1,
        san: move.san,
        uci: move.uci,
        fenBefore: i == 0 ? initialFen : timeline[i - 1].fenAfter,
        fenAfter: move.fenAfter,
        playedBy: move.movedBy,
        evalBeforeCp: beforeCp,
        evalAfterCp: afterCp,
        winPercentAfter: win,
        moveAccuracy: input.accuracy,
        accuracyInput: input,
        cpLoss: moverDelta < 0 ? 0 : moverDelta,
        isBookMove: quality == MoveQuality.book,
        principalVariationSan: (row['pvSan'] is List)
            ? (row['pvSan'] as List).map((e) => e.toString()).toList()
            : const [],
        bestAlternativeUci: row['bestUci']?.toString(),
        bestAlternativeSan: row['bestSan']?.toString(),
        actualDepth: (row['depth'] as num?)?.toInt(),
        quality: quality,
        alternatives: ReviewVariation.vettedAlternatives(
          i == 0 ? initialFen : timeline[i - 1].fenAfter,
          row['alternatives'] is List
            ? (row['alternatives'] as List).whereType<Map>().where((a) => a['uci'] is String &&
                a['san'] is String && a['evalWhiteCp'] is num && (a['evalWhiteCp'] as num).isFinite).map((a) => MoveAlternative(
                uci: a['uci'] as String, san: a['san'] as String, evalWhiteCp: (a['evalWhiteCp'] as num).toInt(),
                pvUci: a['pvUci'] is List ? (a['pvUci'] as List).whereType<String>().toList() : const [],
                depth: a['depth'] is num && (a['depth'] as num).isFinite ? (a['depth'] as num).toInt() : null,
                mateInWhite: a['mateInWhite'] is num && (a['mateInWhite'] as num).isFinite ? (a['mateInWhite'] as num).toInt() : null,
              )) : const <MoveAlternative>[],
        ),
        explanation: row['explanation']?.toString() ?? 'Saved review · ${quality.displayLabel}',
        analysisSource: source,
      ));
    }
    final derivedWhite = GameReviewService.aggregateStandardAccuracy(
        moves.where((m) => m.playedBy == Side.white).map((m) => m.moveAccuracy));
    final derivedBlack = GameReviewService.aggregateStandardAccuracy(
        moves.where((m) => m.playedBy == Side.black).map((m) => m.moveAccuracy));
    bool agrees(num? saved, double? derived) =>
        saved == null ? derived == null : derived != null && (saved - derived).abs() <= 0.11;
    if (!agrees(whiteAccuracy as num?, derivedWhite) || !agrees(blackAccuracy as num?, derivedBlack)) return null;
    return GameReviewReport(
      openingName: raw['openingName']?.toString() ?? openingPreview,
      evalGraphCp: graph,
      evalGraphWinPercent: graphWin,
      moves: moves,
      whiteAccuracy: derivedWhite,
      blackAccuracy: derivedBlack,
      accuracyVersion: raw['accuracyFormulaVersion']?.toString() ?? 'unversioned',
      analysisSource: source,
    );
  }
