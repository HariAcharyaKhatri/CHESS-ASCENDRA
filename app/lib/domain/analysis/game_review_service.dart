import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/painting.dart' show Color;
import '../ai/chess_ai_engine.dart';
import '../chess/chess_game_controller.dart';
import 'review_opening_graph.dart';

enum MoveQuality {
  brilliant,
  great,
  best,
  excellent,
  good,
  book,
  inaccuracy,
  mistake,
  blunder,
  missedOpportunity,
  forced,
  checkmate,
}

extension MoveQualityMeta on MoveQuality {
  String get displayLabel => switch (this) {
        MoveQuality.brilliant => 'Brilliant',
        MoveQuality.great => 'Great',
        MoveQuality.best => 'Best',
        MoveQuality.excellent => 'Excellent',
        MoveQuality.good => 'Good',
        MoveQuality.book => 'Book',
        MoveQuality.inaccuracy => 'Inaccuracy',
        MoveQuality.mistake => 'Mistake',
        MoveQuality.blunder => 'Blunder',
        MoveQuality.missedOpportunity => 'Missed Opportunity',
        MoveQuality.forced => 'Forced Move',
        MoveQuality.checkmate => 'Checkmate',
      };

  String get badgeSymbol => switch (this) {
        MoveQuality.brilliant => '!!',
        MoveQuality.great => '!',
        MoveQuality.best => '★',
        MoveQuality.excellent => '✓',
        MoveQuality.good => '✓',
        MoveQuality.book => 'B',
        MoveQuality.inaccuracy => '?!',
        MoveQuality.mistake => '?',
        MoveQuality.blunder => '??',
        MoveQuality.missedOpportunity => '×',
        MoveQuality.forced => '→',
        MoveQuality.checkmate => '#',
      };

  /// Original Chess Ascendra turquoise for Brilliant (`!!`), distinct accessible hues for all tiers.
  Color get badgeColor => switch (this) {
        MoveQuality.brilliant => const Color(0xFF1ECAD3),
        MoveQuality.great => const Color(0xFF43B0F1),
        MoveQuality.best => const Color(0xFF56C271),
        MoveQuality.excellent => const Color(0xFF7FD18E),
        MoveQuality.good => const Color(0xFFA0D5A6),
        MoveQuality.book => const Color(0xFFC29B6B),
        MoveQuality.inaccuracy => const Color(0xFFF3C94A),
        MoveQuality.mistake => const Color(0xFFF2994A),
        MoveQuality.blunder => const Color(0xFFEF5350),
        MoveQuality.missedOpportunity => const Color(0xFFFF7043),
        MoveQuality.forced => const Color(0xFF8FA3B5),
        MoveQuality.checkmate => const Color(0xFFF7C971),
      };
}

/// Configurable thresholds for original Chess Ascendra Brilliant Move (`!!`) classification.
class BrilliantMoveConfig {
  final int minMaterialSacrificeCp;
  final double maxWinLossPct;
  final int minAfterEvalForMoverCp;
  final double minGapOverAlternativeWinPct;
  final int minLegalMoves;
  final double missedOppGapWinPct;
  final double missedOppLossWinPct;

  const BrilliantMoveConfig({
    this.minMaterialSacrificeCp = 100,
    this.maxWinLossPct = 2.0,
    this.minAfterEvalForMoverCp = -30,
    this.minGapOverAlternativeWinPct = 6.0,
    this.minLegalMoves = 3,
    this.missedOppGapWinPct = 18.0,
    this.missedOppLossWinPct = 12.0,
  });

  static const defaults = BrilliantMoveConfig();
}

class MoveAlternative {
  final String uci;
  final String san;
  final int evalWhiteCp;
  /// Legal prefix of the engine's reported principal variation. Empty for older reviews.
  final List<String> pvUci;
  final int? depth;
  /// Signed mate count from White's perspective, if reported by the engine.
  final int? mateInWhite;

  const MoveAlternative({
    required this.uci,
    required this.san,
    required this.evalWhiteCp,
    this.pvUci = const [],
    this.depth,
    this.mateInWhite,
  });
}

/// Exact same-root accuracy evidence, in the mover's perspective. Display
/// evaluation is a separate White-POV quantity and must not be used to
/// reconstruct accuracy from capped graph points.
class ReviewAccuracyInput {
  final ({String type, int value}) best, played;
  final int depth;
  const ReviewAccuracyInput({required this.best, required this.played, required this.depth});

  Map<String, dynamic> toJson() => {
    'best': {'type': best.type, 'value': best.value},
    'played': {'type': played.type, 'value': played.value},
    'depth': depth,
  };

  static ReviewAccuracyInput? fromJson(dynamic raw) {
    if (raw is! Map || raw['depth'] is! int || (raw['depth'] as int) <= 0) return null;
    ({String type, int value})? parse(dynamic value) {
      if (value is! Map || value['value'] is! int) return null;
      final score = value['value'] as int;
      final type = value['type'];
      if (type == 'cp' && score.abs() <= 30000) return (type: 'cp', value: score);
      if (type == 'mate' && score != 0 && score.abs() <= 1000) return (type: 'mate', value: score);
      return null;
    }
    final best = parse(raw['best']), played = parse(raw['played']);
    return best == null || played == null ? null : ReviewAccuracyInput(
      best: best, played: played, depth: raw['depth'] as int,
    );
  }

  double get bestWin => GameReviewService.accuracyWinProbability(best);
  double get playedWin => GameReviewService.accuracyWinProbability(played);
  double get accuracy => GameReviewService.moveAccuracyFromScores(best, played);
}

class AnalyzedMove {
  final int ply;
  final String san;
  final String uci;
  final String fenBefore;
  final String fenAfter;
  final Side playedBy;
  final int evalBeforeCp;
  final int evalAfterCp;
  final double winPercentAfter;
  final double? moveAccuracy;
  final ReviewAccuracyInput? accuracyInput;
  final bool isBookMove;
  final int cpLoss;
  final int materialSacrificeCp;
  final bool isDeepVerified;
  final List<String> principalVariationSan;
  final List<MoveAlternative> alternatives;
  final String? bestAlternativeUci;
  final String? bestAlternativeSan;
  final String analysisSource;
  final int? actualDepth;
  final MoveQuality quality;
  final String explanation;

  const AnalyzedMove({
    required this.ply,
    required this.san,
    required this.uci,
    required this.fenBefore,
    required this.fenAfter,
    required this.playedBy,
    this.evalBeforeCp = 0,
    required this.evalAfterCp,
    required this.winPercentAfter,
    this.moveAccuracy,
    this.accuracyInput,
    this.isBookMove = false,
    required this.cpLoss,
    this.materialSacrificeCp = 0,
    this.isDeepVerified = false,
    this.principalVariationSan = const [],
    this.alternatives = const [],
    this.bestAlternativeUci,
    this.bestAlternativeSan,
    this.analysisSource = 'hybrid_local_depth3',
    this.actualDepth,
    required this.quality,
    required this.explanation,
  });
}

class GameReviewReport {
  final String openingName;
  final List<int> evalGraphCp;
  final List<double> evalGraphWinPercent;
  final List<AnalyzedMove> moves;
  final double? whiteAccuracy;
  final double? blackAccuracy;
  final String analysisSource;
  final String accuracyVersion;

  const GameReviewReport({
    required this.openingName,
    required this.evalGraphCp,
    required this.evalGraphWinPercent,
    required this.moves,
    required this.whiteAccuracy,
    required this.blackAccuracy,
    this.analysisSource = 'hybrid_local_depth3',
    this.accuracyVersion = GameReviewService.accuracyFormulaVersion,
  });

  int countFor(Side side, MoveQuality quality) {
    int count = 0;
    for (final m in moves) {
      if (m.playedBy == side && m.quality == quality) count++;
    }
    return count;
  }

  int get totalBrilliant =>
      countFor(Side.white, MoveQuality.brilliant) + countFor(Side.black, MoveQuality.brilliant);

  int get totalGreat =>
      countFor(Side.white, MoveQuality.great) + countFor(Side.black, MoveQuality.great);
}

class GameReviewProgress {
  final int done;
  final int total;
  final GameReviewReport? report;

  const GameReviewProgress({
    required this.done,
    required this.total,
    this.report,
  });

  bool get isComplete => report != null;
}

class _IsolateReviewRequest {
  final SendPort sendPort;
  final String initialFen;
  final List<String> uciMoves;
  final BrilliantMoveConfig config;
  final ReviewOpeningMatch? openingMatch;

  const _IsolateReviewRequest({
    required this.sendPort,
    required this.initialFen,
    required this.uciMoves,
    required this.config,
    required this.openingMatch,
  });
}

void _reviewIsolateEntry(_IsolateReviewRequest req) {
  final report = GameReviewService._analyzeCore(
    initialFen: req.initialFen,
    uciMoves: req.uciMoves,
    config: req.config,
    openingMatch: req.openingMatch,
    onProgress: (done, total) {
      req.sendPort.send({'done': done, 'total': total});
    },
  );
  req.sendPort.send({'done': req.uciMoves.length, 'total': req.uciMoves.length, 'report': report});
}

/// Post-game analysis service using Stockfish Light (`MultiPV 2`, `go nodes 200000`)
/// via the shared singleton queue when available, falling back cleanly to pure-Dart
/// `hybrid_local_depth3` search and reporting the real engine in `analysisSource`.
///
/// Ascendra v4 accuracy uses same-root, comparable-depth exact engine scores,
/// win-probability loss and a mean/harmonic-mean aggregate.
/// Classification and graph retain the independently validated tactical thresholds
/// and ±1000 cp scale; historical Lichess helpers remain available for comparison.
///
/// STRICT FAIR PLAY RULE: NEVER invoke during active ranked online gameplay.
class GameReviewService {
  static const int maxEvalCp = 1000;
  static const String stockfishSource = 'stockfish_light';
  static const String dartFallbackSource = 'hybrid_local_depth3';
  static const int reviewNodes = 200000; // Full / deeper positions.
  /// Normal analysis uses a deterministic per-position budget, scaled to game
  /// length. Real reported depth is retained; never label this as full review.
  static int normalReviewNodes(int plies) => plies <= 40 ? 32000 : plies <= 100 ? 24000 : 18000;

  /// Documented version tags for analysis provenance and permanent review caching.
  static const String accuracyFormulaVersion = 'ascendra_accuracy_v4';
  static const String classificationFormulaVersion = 'ascendra_tactical_v5';
  static const String wdlModelVersion = 'stockfish_wdl_or_logistic_v1';
  static const int minMovesForPerfEstimate = 10;

  /// Converts a White-perspective centipawn score into calibrated WDL percentages summing to 100.0.
  static ({double white, double draw, double black}) computeWdlPercentages(int whiteCp) {
    final winW = winPercentFromCp(whiteCp);
    final winB = 100.0 - winW;
    // Calibrated draw share peaks around equal positions (~36%) and decays smoothly at decisive evals.
    final drawRaw = 38.0 * math.exp(-0.0000045 * whiteCp * whiteCp);
    final draw = drawRaw.clamp(0.0, math.min(winW, winB) * 1.4).clamp(0.0, 60.0);
    final white = (winW - draw / 2.0).clamp(0.0, 100.0);
    double r1(double v) => (v * 10).round() / 10.0;
    final rw = r1(white);
    final rd = r1(draw);
    final rb = r1((100.0 - rw - rd).clamp(0.0, 100.0));
    return (white: rw, draw: rd, black: rb);
  }

  /// Experimental single-game empirical performance estimate (reusing Chess-Review v4 formula).
  /// Returns `null` when fewer than 10 non-forced evaluated moves exist. NEVER an official Elo!
  static ({int? rating, int? band, bool sufficientData}) estimatePerformance({
    required double accuracy,
    required double acpl,
    required int nonForcedMovesCount,
    int? opponentRating,
  }) {
    if (nonForcedMovesCount < minMovesForPerfEstimate) {
      return (rating: null, band: null, sufficientData: false);
    }
    final intrinsic = 2036.08 + 13.95 * accuracy - 329.38 * math.log(1.0 + math.max(0.0, acpl));
    final blended = opponentRating != null
        ? (0.65 * intrinsic + 0.35 * (opponentRating + (accuracy - 70.0) * 12.0))
        : intrinsic;
    final clamped = blended.round().clamp(400, 3200);
    final spread = (1150.0 / math.sqrt(nonForcedMovesCount)).round().clamp(180, 360);
    return (rating: clamped, band: spread, sufficientData: true);
  }

  static String identifyEcoCode(List<String> uciMoves) {
    final prefix = uciMoves.take(6).join(' ');
    if (prefix.startsWith('e2e4 e7e5 g1f3 b8c6 f1b5')) return 'C60';
    if (prefix.startsWith('e2e4 e7e5 g1f3 b8c6 f1c4')) return 'C50';
    if (prefix.startsWith('e2e4 c7c5')) return 'B20';
    if (prefix.startsWith('e2e4 e7e6')) return 'C00';
    if (prefix.startsWith('e2e4 c7c6')) return 'B10';
    if (prefix.startsWith('d2d4 d7d5 c2c4')) return 'D06';
    if (prefix.startsWith('d2d4 g8f6 c2c4')) return 'A50';
    if (prefix.startsWith('c2c4')) return 'A10';
    if (prefix.startsWith('g1f3')) return 'A04';
    if (prefix.startsWith('e2e4 e7e5')) return 'C20';
    if (prefix.startsWith('d2d4')) return 'D00';
    if (prefix.startsWith('e2e4')) return 'B00';
    return 'A00';
  }

  static int capScoreCp(int rawCp, {bool isMate = false, int? mateIn}) {
    if (isMate || rawCp.abs() >= 29000) {
      if (mateIn != null) return mateIn >= 0 ? maxEvalCp : -maxEvalCp;
      return rawCp >= 0 ? maxEvalCp : -maxEvalCp;
    }
    return rawCp.clamp(-maxEvalCp, maxEvalCp);
  }

  static double winPercentFromCp(int cp) {
    final clampedCp = capScoreCp(cp);
    return 50.0 + 50.0 * (2.0 / (1.0 + math.exp(-0.00368208 * clampedCp)) - 1.0);
  }

  /// Shared v4 metric: score type and mover POV must be retained. CP is
  /// normalized to +/-2000; forced mate represents certainty, not a CP proxy.
  static int standardScoreToCp(int rawCp, {bool isMate = false, int? mateIn}) {
    if (!isMate) return rawCp.clamp(-2000, 2000);
    return ((mateIn ?? rawCp) < 0) ? -30000 : 30000;
  }

  static double standardWinProbability(int cp) {
    if (cp.abs() >= 29000) return cp > 0 ? 100.0 : 0.0;
    final clamped = cp.clamp(-2000, 2000);
    return (50 + 50 * (2 / (1 + math.exp(-0.00368208 * clamped)) - 1)).clamp(0.0, 100.0);
  }

  static double? calculateStandardMoveAccuracy(double before, double after, int cpLoss, {bool isBest = false}) {
    if (!before.isFinite || !after.isFinite) return null;
    final loss = math.max(0.0, before - after);
    return ((moveAccuracyFromWinLoss(before, before - loss) * 10).round() / 10).clamp(0.0, 100.0);
  }

  static double accuracyWinProbability(({String type, int value}) score) =>
      score.type == 'mate' ? (score.value > 0 ? 100.0 : 0.0)
          : standardWinProbability(score.value.clamp(-2000, 2000));

  static double moveAccuracyFromScores(
    ({String type, int value}) best, ({String type, int value}) played,
  ) => calculateStandardMoveAccuracy(accuracyWinProbability(best), accuracyWinProbability(played), 0)!;

  static double? aggregateStandardAccuracy(Iterable<double?> values) {
    final valid = values.whereType<double>().where((v) => v.isFinite && v >= 0 && v <= 100).toList();
    if (valid.isEmpty) return null;
    final mean = valid.fold<double>(0, (sum, value) => sum + value) / valid.length;
    final reciprocalSum = valid.fold<double>(0, (sum, value) => sum + 1 / math.max(1.0, value));
    final harmonic = valid.length / reciprocalSum;
    return (((mean + harmonic) / 2) * 10).round() / 10;
  }

  static ({String type, int value}) _lineScore(StockfishPvLine line) => line.isMate
      ? (type: 'mate', value: line.mateIn!)
      : (type: 'cp', value: line.scoreCp.clamp(-30000, 30000));

  static ({String type, int value}) _fallbackScore(int value) => value.abs() >= 29000
      ? (type: 'mate', value: value > 0 ? 1 : -1)
      : (type: 'cp', value: value.clamp(-30000, 30000));

  static int _graphCp(({String type, int value}) score) =>
      capScoreCp(score.value, isMate: score.type == 'mate', mateIn: score.type == 'mate' ? score.value : null);

  static bool _exactScore(StockfishPvLine line) =>
      !line.isBound && (line.depth ?? 0) > 0 && line.pvUci.isNotEmpty &&
      (!line.isMate || line.mateIn != null && line.mateIn != 0);

  static String? _legalRootUci(Position position, String raw) {
    try {
      final move = position.normalizeMove(NormalMove.fromUci(raw));
      return move is NormalMove && position.isLegal(move)
        ? ChessGameController.toStandardUci(position, move) : null;
    } catch (_) { return null; }
  }

  static double moveAccuracyFromWinLoss(double winBefore, double winAfter) {
    final diff = math.max(0.0, winBefore - winAfter);
    final raw = 103.1668 * math.exp(-0.04354 * diff) - 3.1669;
    return raw.clamp(0.0, 100.0);
  }

  /// Lichess game accuracy: average of volatility-weighted mean and harmonic mean,
  /// flooring per-move values at 1.0. Window = `plies / 10` clamped `2..8`;
  /// weight = std dev of White win% in the window clamped `0.5..12.0`.
  static double computeLichessAccuracy(
    List<({double accuracy, double weight})> items,
  ) {
    if (items.isEmpty) return 100.0;
    double weightedSum = 0.0;
    double weightTotal = 0.0;
    double reciprocalSum = 0.0;
    for (final item in items) {
      final floored = item.accuracy.clamp(1.0, 100.0);
      weightedSum += floored * item.weight;
      weightTotal += item.weight;
      reciprocalSum += 1.0 / floored;
    }
    final volWeightedMean = weightTotal > 0 ? weightedSum / weightTotal : 100.0;
    final harmonicMean = items.length / reciprocalSum;
    final combined = (volWeightedMean + harmonicMean) / 2.0;
    return (combined.clamp(0.0, 100.0) * 10).round() / 10.0;
  }

  static ({double white, double black}) computeLichessSideAccuracies({
    required List<double> evalGraphWinPct,
    required List<({Side playedBy, double accuracy})> moveAccuracies,
  }) {
    if (moveAccuracies.isEmpty) return (white: 100.0, black: 100.0);
    final windowSize = (moveAccuracies.length / 10).round().clamp(2, 8);
    final whiteItems = <({double accuracy, double weight})>[];
    final blackItems = <({double accuracy, double weight})>[];

    for (int i = 0; i < moveAccuracies.length; i++) {
      final start = math.max(0, i + 1 - windowSize);
      final end = math.min(evalGraphWinPct.length, start + windowSize);
      final slice = evalGraphWinPct.sublist(start, end);
      final mean = slice.reduce((a, b) => a + b) / slice.length;
      final variance = slice.fold<double>(
            0.0,
            (sum, v) => sum + (v - mean) * (v - mean),
          ) /
          slice.length;
      final weight = math.sqrt(variance).clamp(0.5, 12.0);
      final entry = (accuracy: moveAccuracies[i].accuracy, weight: weight);
      if (moveAccuracies[i].playedBy == Side.white) {
        whiteItems.add(entry);
      } else {
        blackItems.add(entry);
      }
    }

    return (
      white: computeLichessAccuracy(whiteItems),
      black: computeLichessAccuracy(blackItems),
    );
  }

  static int _materialCpFor(Board board, Side side) {
    int total = 0;
    for (final sq in Square.values) {
      final p = board.pieceAt(sq);
      if (p == null || p.color != side) continue;
      total += switch (p.role) {
        Role.pawn => 100,
        Role.knight => 320,
        Role.bishop => 335,
        Role.rook => 500,
        Role.queen => 900,
        Role.king => 0,
      };
    }
    return total;
  }

  /// Computes how much net material (in centipawns) `side` leaves genuinely offered/hanging
  /// to the opponent's best immediate legal capture after `nextPos`.
  static int computeMaterialSacrificeCp({
    required Position posBefore,
    required Position posAfter,
    required Side movingSide,
  }) {
    final netBefore = _materialCpFor(posBefore.board, movingSide) -
        _materialCpFor(posBefore.board, movingSide.opposite);
    final netImmediate = _materialCpFor(posAfter.board, movingSide) -
        _materialCpFor(posAfter.board, movingSide.opposite);
    if (posAfter.isCheckmate) {
      return math.max(0, netBefore - netImmediate);
    }

    int worstNetAfterReply = netImmediate;
    for (final entry in posAfter.legalMoves.entries) {
      final from = entry.key;
      final mover = posAfter.board.pieceAt(from);
      if (mover == null) continue;
      for (final to in entry.value.squares) {
        final target = posAfter.board.pieceAt(to);
        final isEp = mover.role == Role.pawn && from.file != to.file && target == null;
        if ((target == null || target.color == mover.color) && !isEp) continue;
        final mv = NormalMove(
          from: from,
          to: to,
          promotion: mover.role == Role.pawn &&
                  ((mover.color == Side.white && to.rank == Rank.eighth) ||
                      (mover.color == Side.black && to.rank == Rank.first))
              ? Role.queen
              : null,
        );
        final afterReply = posAfter.playUnchecked(mv);
        final netReply = _materialCpFor(afterReply.board, movingSide) -
            _materialCpFor(afterReply.board, movingSide.opposite);
        if (netReply < worstNetAfterReply) {
          worstNetAfterReply = netReply;
        }
      }
    }
    return math.max(0, netBefore - worstNetAfterReply);
  }

  static String identifyOpening(List<String> uciMoves) {
    final name = ReviewOpeningGraph.cached?.match(Chess.initial.fen, uciMoves).name;
    if (name != null) return name;
    final prefix = uciMoves.take(6).join(' ');
    if (prefix.startsWith('e2e4 e7e5 g1f3 b8c6 f1b5')) return 'Ruy Lopez (Spanish Opening)';
    if (prefix.startsWith('e2e4 e7e5 g1f3 b8c6 f1c4')) return 'Italian Game';
    if (prefix.startsWith('e2e4 e7e5 f1c4 d7d6') || prefix.startsWith('e2e4 e7e5 d1h5')) {
      return 'King\'s Pawn Attack';
    }
    if (prefix.startsWith('e2e4 c7c5')) return 'Sicilian Defense';
    if (prefix.startsWith('e2e4 e7e6')) return 'French Defense';
    if (prefix.startsWith('e2e4 c7c6')) return 'Caro-Kann Defense';
    if (prefix.startsWith('d2d4 d7d5 c2c4')) return 'Queen\'s Gambit';
    if (prefix.startsWith('d2d4 g8f6 c2c4')) return 'Indian Defense';
    if (prefix.startsWith('c2c4')) return 'English Opening';
    if (prefix.startsWith('g1f3')) return 'Reti Opening';
    if (prefix.startsWith('e2e4 e7e5')) return 'Open Game (1.e4 e5)';
    if (prefix.startsWith('d2d4')) return 'Queen\'s Pawn Game';
    if (prefix.startsWith('e2e4')) return 'King\'s Pawn Game';
    return 'Standard Chess Opening';
  }

  /// Streams per-move progress, using Stockfish Light (`MultiPV 2`, `go nodes 200000`)
  /// through the shared singleton queue when available and falling back cleanly to the
  /// Dart depth-3 isolate when Stockfish is unavailable. Cancelling stops further queries.
  static Stream<GameReviewProgress> analyzeGameStream({
    required String initialFen,
    required List<String> uciMoves,
    required bool isActiveRankedGame,
    BrilliantMoveConfig config = BrilliantMoveConfig.defaults,
    SharedStockfishService? stockfishService,
    bool deeper = false,
  }) {
    if (isActiveRankedGame) {
      throw StateError('Game review and evaluation are disabled during active Ranked Online games.');
    }
    final movesCopy = List<String>.from(uciMoves);
    validateReviewReplay(initialFen, movesCopy);
    final total = movesCopy.length;
    final sf = stockfishService ?? SharedStockfishService.instance;

    Isolate? worker;
    ReceivePort? port;
    bool cancelled = false;
    late final StreamController<GameReviewProgress> controller;
    controller = StreamController<GameReviewProgress>(
      onListen: () async {
        if (total == 0) {
          final report = _analyzeCore(initialFen: initialFen, uciMoves: movesCopy, config: config);
          if (!controller.isClosed) {
            controller.add(GameReviewProgress(done: 0, total: 0, report: report));
            await controller.close();
          }
          return;
        }
        controller.add(GameReviewProgress(done: 0, total: total));

        final catalogue = await ReviewOpeningGraph.load();
        if (cancelled || controller.isClosed) return;
        final openingMatch = catalogue?.match(initialFen, movesCopy);
        final sfReport = await _tryAnalyzeWithStockfish(
          openingMatch: openingMatch,
          initialFen: initialFen,
          uciMoves: movesCopy,
          config: config,
          service: sf,
          deeper: deeper,
          isCancelled: () => cancelled || controller.isClosed,
          onProgress: (done, t) {
            if (!cancelled && !controller.isClosed) {
              controller.add(GameReviewProgress(done: done, total: t));
            }
          },
        );
        if (cancelled || controller.isClosed) return;
        if (sfReport != null) {
          controller.add(GameReviewProgress(done: total, total: total, report: sfReport));
          await controller.close();
          return;
        }

        debugPrint('[Review] Stockfish unavailable; falling back to $dartFallbackSource.');
        port = ReceivePort();
        port!.listen((msg) {
          if (cancelled || controller.isClosed) return;
          if (msg is Map) {
            final done = (msg['done'] as int?) ?? 0;
            final t = (msg['total'] as int?) ?? total;
            final report = msg['report'] as GameReviewReport?;
            controller.add(GameReviewProgress(done: done, total: t, report: report));
            if (report != null) {
              port?.close();
              port = null;
              worker = null;
              controller.close();
            }
          }
        });
        try {
          final spawned = await Isolate.spawn(
            _reviewIsolateEntry,
            _IsolateReviewRequest(
              sendPort: port!.sendPort,
              initialFen: initialFen,
              uciMoves: movesCopy,
              config: config,
              openingMatch: openingMatch,
            ),
          );
          if (cancelled || controller.isClosed) {
            spawned.kill(priority: Isolate.immediate);
          } else {
            worker = spawned;
          }
        } catch (e, st) {
          port?.close();
          port = null;
          if (!controller.isClosed) {
            controller.addError(e, st);
            await controller.close();
          }
        }
      },
      onCancel: () {
        cancelled = true;
        worker?.kill(priority: Isolate.immediate);
        worker = null;
        port?.close();
        port = null;
      },
    );
    return controller.stream;
  }

  static Future<GameReviewReport> analyzeGameAsync({
    required String initialFen,
    required List<String> uciMoves,
    required bool isActiveRankedGame,
    BrilliantMoveConfig config = BrilliantMoveConfig.defaults,
    SharedStockfishService? stockfishService,
    bool deeper = false,
  }) async {
    if (isActiveRankedGame) {
      throw StateError('Game review and evaluation are disabled during active Ranked Online games.');
    }
    final movesCopy = List<String>.from(uciMoves);
    validateReviewReplay(initialFen, movesCopy);
    final catalogue = await ReviewOpeningGraph.load();
    final openingMatch = catalogue?.match(initialFen, movesCopy);
    final sfReport = await _tryAnalyzeWithStockfish(
      openingMatch: openingMatch,
      initialFen: initialFen,
      uciMoves: movesCopy,
      config: config,
      service: stockfishService ?? SharedStockfishService.instance,
      deeper: deeper,
    );
    if (sfReport != null) return sfReport;
    debugPrint('[Review] Stockfish unavailable; falling back to $dartFallbackSource.');
    return Isolate.run(
      () => _analyzeCore(initialFen: initialFen, uciMoves: movesCopy, config: config, openingMatch: openingMatch),
    );
  }

  /// Parse the actual engine response, truncating at the first illegal PV move.
  /// Never synthesize a continuation or mate distance.
  static List<MoveAlternative> parseEngineAlternatives(Position pos, StockfishSearchResult result, {int maxLines = 3}) {
    final out = <MoveAlternative>[];
    final seen = <String>{};
    for (final line in result.lines.take(maxLines)) {
      final raw = line.pvUci.isNotEmpty ? line.pvUci :
          (line.multipv == 1 ? [result.bestMoveUci] : const <String>[]);
      Position cur = pos;
      final pv = <String>[];
      String? firstSan;
      for (final rawUci in raw.take(16)) {
        try {
          final norm = cur.normalizeMove(NormalMove.fromUci(rawUci));
          if (norm is! NormalMove || !cur.isLegal(norm)) break;
          final std = ChessGameController.toStandardUci(cur, norm);
          final (next, san) = cur.makeSan(norm);
          firstSan ??= san;
          pv.add(std);
          cur = next;
        } catch (_) { break; }
      }
      if (pv.isEmpty || firstSan == null || !seen.add(pv.first)) continue;
      final sign = pos.turn == Side.white ? 1 : -1;
      out.add(MoveAlternative(
        uci: pv.first, san: firstSan,
        evalWhiteCp: sign * (line.isMate ? capScoreCp(line.scoreCp, isMate: true, mateIn: line.mateIn) : line.scoreCp),
        mateInWhite: line.isMate && line.mateIn != null ? sign * line.mateIn! : null,
        depth: line.depth, pvUci: List.unmodifiable(pv),
      ));
    }
    return List.unmodifiable(out);
  }

  /// Extra lines only on explicitly selected, completed-game positions.
  static Future<List<MoveAlternative>> analyzePositionLines({
    required String fen,
    required bool isActiveRankedGame,
    int lineCount = 3,
    SharedStockfishService? stockfishService,
  }) async {
    if (isActiveRankedGame) throw StateError('Analysis is disabled during an active game.');
    final pos = Chess.fromSetup(Setup.parseFen(fen));
    if (pos.isGameOver) return const [];
    final limit = lineCount.clamp(1, 5);
    final result = await (stockfishService ?? SharedStockfishService.instance).searchUci(
      setOptions: [
        'setoption name Threads value 1',
        'setoption name Hash value 32',
        'setoption name UCI_LimitStrength value false',
        'setoption name MultiPV value $limit',
      ],
      positionCommand: 'position fen $fen',
      goCommand: 'go nodes $reviewNodes',
    );
    return result == null ? const [] : parseEngineAlternatives(pos, result, maxLines: limit);
  }

  static List<String> _pvUciToSan(Position pos, List<String> pvUci, {int maxPlies = 4}) {
    final out = <String>[];
    Position cur = pos;
    for (final rawUci in pvUci.take(maxPlies)) {
      try {
        final norm = cur.normalizeMove(NormalMove.fromUci(rawUci));
        if (norm is! NormalMove || !cur.isLegal(norm)) break;
        final (next, san) = cur.makeSan(norm);
        out.add(san);
        cur = next;
      } catch (_) {
        break;
      }
    }
    return out;
  }

  /// A review must cover the complete legal replay; an invalid suffix must not
  /// silently inflate accuracy by omitting the player's later mistakes.
  static void validateReviewReplay(String initialFen, List<String> uciMoves) {
    Position pos = Chess.fromSetup(Setup.parseFen(initialFen));
    final repetitions = <String,int>{ChessGameController.repetitionKey(pos.fen): 1};
    for (var i = 0; i < uciMoves.length; i++) {
      try {
        final move = pos.normalizeMove(NormalMove.fromUci(uciMoves[i].trim().toLowerCase()));
        if (pos.isGameOver || pos.halfmoves >= 150 ||
            (repetitions[ChessGameController.repetitionKey(pos.fen)] ?? 0) >= 5 ||
            move is! NormalMove || !pos.isLegal(move)) {
          throw const FormatException('Illegal move');
        }
        pos = pos.playUnchecked(move);
        final key = ChessGameController.repetitionKey(pos.fen);
        repetitions[key] = (repetitions[key] ?? 0) + 1;
      } catch (_) {
        throw FormatException('Invalid review replay at ply ${i + 1}');
      }
    }
  }

  /// Legal choices, not destination squares: four promotions are four moves.
  static int countReviewLegalMoves(Position pos) {
    var count = 0;
    for (final entry in pos.legalMoves.entries) {
      final piece = pos.board.pieceAt(entry.key);
      for (final to in entry.value.squares) {
        final promotion = piece?.role == Role.pawn &&
            ((piece?.color == Side.white && to.rank == Rank.eighth) ||
             (piece?.color == Side.black && to.rank == Rank.first));
        count += promotion ? 4 : 1;
      }
    }
    return count;
  }

  static Future<GameReviewReport?> _tryAnalyzeWithStockfish({
    ReviewOpeningMatch? openingMatch,
    required String initialFen,
    required List<String> uciMoves,
    required BrilliantMoveConfig config,
    required SharedStockfishService service,
    bool deeper = false,
    bool Function()? isCancelled,
    void Function(int done, int total)? onProgress,
  }) async {
    if (uciMoves.isEmpty) return null;

    // Walk game to gather exact legal positions (pos_0 .. pos_N).
    final positions = <Position>[];
    final moves = <({NormalMove normalized, String stdUci, String san, Position after})>[];
    Position cur = Chess.fromSetup(Setup.parseFen(initialFen));
    positions.add(cur);
    for (final uci in uciMoves) {
      final raw = NormalMove.fromUci(uci.trim().toLowerCase());
      final norm = cur.normalizeMove(raw);
      if (norm is! NormalMove || !cur.isLegal(norm)) break;
      final stdUci = ChessGameController.toStandardUci(cur, norm);
      final (next, san) = cur.makeSan(norm);
      moves.add((normalized: norm, stdUci: stdUci, san: san, after: next));
      positions.add(next);
      cur = next;
    }
    if (moves.isEmpty) return null;

    final total = moves.length;
    final budget = deeper ? reviewNodes : normalReviewNodes(total);
    final evals = <({
      int bestCp,
      int standardCp,
      ReviewAccuracyInput? accuracyInput,
      List<String> playedPvSan,
      int secondCp,
      int? depth,
      String? bestUci,
      String? bestSan,
      List<MoveAlternative> alternatives,
      List<String> pvSan,
    })>[];
    final history = <String>[];

    for (int k = 0; k < moves.length; k++) {
      if (isCancelled?.call() == true) return null;
      final p = positions[k];
      if (p.isCheckmate) {
        evals.add((
          bestCp: -maxEvalCp,
          standardCp: -30000,
          accuracyInput: null, playedPvSan: const [],
          secondCp: -maxEvalCp,
          depth: null,
          bestUci: null,
          bestSan: null,
          alternatives: const [],
          pvSan: const [],
        ));
      } else if (p.isStalemate || p.isInsufficientMaterial) {
        evals.add((
          bestCp: 0,
          standardCp: 0,
          accuracyInput: null, playedPvSan: const [],
          secondCp: 0,
          depth: null,
          bestUci: null,
          bestSan: null,
          alternatives: const [],
          pvSan: const [],
        ));
      } else {
        final posCmd = history.isEmpty
            ? 'position fen $initialFen'
            : 'position fen $initialFen moves ${history.join(' ')}';
        final res = await service.searchUci(
          setOptions: const [
            'setoption name Threads value 1',
            'setoption name Hash value 16',
            'setoption name UCI_LimitStrength value false',
            'setoption name MultiPV value 2',
            'ucinewgame',
          ],
          positionCommand: posCmd,
          goCommand: 'go depth ${deeper ? 16 : 10} nodes $budget',
          isCancelled: isCancelled,
        );
        if (res == null || isCancelled?.call() == true) return null;

        final rootLines = res.exactLines.isEmpty ? res.lines : res.exactLines;
        final viable = rootLines.where((l) => l.multipv == 1 &&
            (l.depth ?? 0) >= 5 && _exactScore(l) &&
            _legalRootUci(p, l.pvUci.first) != null).toList()
            ..sort((a,b) => b.depth!.compareTo(a.depth!));
        if (viable.isEmpty) return null;
        final played = moves[k];
        ({String type, int value})? terminal;
        if (played.after.isCheckmate) {
          terminal = (type: 'mate', value: 1);
        } else if (played.after.isStalemate || played.after.isInsufficientMaterial ||
            played.after.halfmoves >= 150 ||
            positions.take(k + 2).where((position) =>
                ChessGameController.repetitionKey(position.fen) ==
                ChessGameController.repetitionKey(played.after.fen)).length >= 5) {
          terminal = (type: 'cp', value: 0);
        }
        StockfishPvLine? secondAt(StockfishPvLine root) => rootLines.where((l) =>
          l.multipv == 2 && l.depth == root.depth && _exactScore(l) &&
          _legalRootUci(p, l.pvUci.first) != null &&
          _legalRootUci(p, l.pvUci.first) != _legalRootUci(p, root.pvUci.first)).firstOrNull;
        ({StockfishPvLine best, StockfishPvLine? second,
          ({String type, int value}) playedScore, List<String> playedPv})? selectPair(
            List<StockfishPvLine> restrictedLines) {
          for (final root in viable) {
            final other = secondAt(root);
            final reused = _legalRootUci(p, root.pvUci.first) == played.stdUci ? root
                : other != null && _legalRootUci(p, other.pvUci.first) == played.stdUci ? other : null;
            final restricted = restrictedLines.where((line) =>
              line.multipv == 1 && line.depth == root.depth && _exactScore(line) &&
              _legalRootUci(p, line.pvUci.first) == played.stdUci).firstOrNull;
            final selected = reused ?? restricted;
            if (terminal != null) {
              return (best: root, second: other, playedScore: terminal, playedPv: [played.san]);
            }
            if (selected != null) {
              return (best: root, second: other,
                playedScore: _lineScore(selected), playedPv: _pvUciToSan(p, selected.pvUci));
            }
          }
          return null;
        }
        var pair = selectPair(const []);
        if (pair == null || pair.best.depth != viable.first.depth) {
          final restricted = await service.searchUci(
            setOptions: const [
              'setoption name Threads value 1',
              'setoption name Hash value 16',
              'setoption name UCI_LimitStrength value false',
              'setoption name MultiPV value 1',
              'ucinewgame',
            ],
            positionCommand: posCmd,
            goCommand: 'go depth ${viable.first.depth} nodes $budget searchmoves ${played.stdUci}',
            isCancelled: isCancelled,
          );
          if (isCancelled?.call() == true) return null;
          if (restricted != null) {
            pair = selectPair(restricted.exactLines.isEmpty ? restricted.lines : restricted.exactLines);
          }
          // If no restricted exact score, an already scored earlier PV remains valid.
        }
        if (pair == null) return null;
        final line1 = pair.best, line2 = pair.second;
        final bestUci = _legalRootUci(p, line1.pvUci.first)!;
        final pvSan = _pvUciToSan(p, line1.pvUci);
        if (pvSan.isEmpty) return null;
        final bestSan = pvSan.first;
        final input = ReviewAccuracyInput(
          best: terminal != null && bestUci == played.stdUci ? terminal : _lineScore(line1),
          played: pair.playedScore, depth: line1.depth!,
        );
        final playedPv = pair.playedPv;
        final bestCp = _graphCp(input.best);
        final secondCp = line2 != null ? _graphCp(_lineScore(line2)) : bestCp;
        final alts = parseEngineAlternatives(p, StockfishSearchResult(
          bestMoveUci: bestUci,
          lines: [line1, ?line2],
        ), maxLines: 2);
        evals.add((
          bestCp: bestCp,
          standardCp: standardScoreToCp(input.best.value, isMate: input.best.type == 'mate'),
          accuracyInput: input, playedPvSan: playedPv,
          secondCp: secondCp,
          depth: line1.depth,
          bestUci: bestUci,
          bestSan: bestSan,
          alternatives: alts,
          pvSan: pvSan,
        ));
      }

      onProgress?.call(k + 1, total);
      if (k < moves.length) {
        history.add(moves[k].stdUci);
      }
    }

    final initialWhiteCp = positions.first.turn == Side.white
        ? evals.first.bestCp
        : -evals.first.bestCp;
    final evalGraphCp = <int>[initialWhiteCp];
    final initialInput = evals.first.accuracyInput!;
    final evalGraphWinPct = <double>[positions.first.turn == Side.white ? initialInput.bestWin : 100.0 - initialInput.bestWin];
    final moveAccList = <({Side playedBy, double accuracy})>[];
    final analyzed = <AnalyzedMove>[];
    final playedHistory = <String>[];

    for (int i = 0; i < moves.length; i++) {
      final posBefore = positions[i];
      final mv = moves[i];
      final nextPos = mv.after;
      final side = posBefore.turn;
      final totalLegal = countReviewLegalMoves(posBefore);
      final bookCandidate = openingMatch?.book[i] ??
          (initialFen == Chess.initial.fen && isOpeningBookMove(playedHistory, mv.stdUci));

      final beforeEval = evals[i];
      final bestForSideCp = beforeEval.bestCp;
      final secondForSideCp = beforeEval.secondCp;
      final input = beforeEval.accuracyInput;
      if (input == null) return null;
      final playedForSideCp = _graphCp(input.played);
      final playedStandardCp = standardScoreToCp(input.played.value,
          isMate: input.played.type == 'mate');
      final cpLoss = math.max(0, beforeEval.standardCp - playedStandardCp);

      final evalBeforeWhiteCp = side == Side.white ? bestForSideCp : -bestForSideCp;
      final whiteEvalAfterCp = nextPos.isCheckmate
          ? (side == Side.white ? maxEvalCp : -maxEvalCp)
          : (side == Side.white ? playedForSideCp : -playedForSideCp);
      final winBeforeSide = standardWinProbability(beforeEval.standardCp);
      final winSecondSide = beforeEval.alternatives.length >= 2
          ? standardWinProbability(standardScoreToCp(side == Side.white
              ? beforeEval.alternatives[1].evalWhiteCp : -beforeEval.alternatives[1].evalWhiteCp,
              isMate: beforeEval.alternatives[1].mateInWhite != null)) : winBeforeSide;
      final winAfterSide = standardWinProbability(playedStandardCp);
      final whiteWinAfter = side == Side.white ? input.playedWin : 100.0 - input.playedWin;

      final winLoss = math.max(0.0, winBeforeSide - winAfterSide);
      final onlyStrongMoveGap = math.max(0.0, winBeforeSide - winSecondSide);
      final isBook = bookCandidate && winLoss <= 2.0;

      final sacrificeCp = (!isBook && totalLegal >= config.minLegalMoves)
          ? computeMaterialSacrificeCp(posBefore: posBefore, posAfter: nextPos, movingSide: side)
          : 0;
      final isDeepVerified = sacrificeCp >= config.minMaterialSacrificeCp &&
          winLoss <= config.maxWinLossPct &&
          totalLegal >= config.minLegalMoves &&
          !isBook &&
          (playedForSideCp >= config.minAfterEvalForMoverCp || nextPos.isCheckmate);
      final qualifiesBrilliant = isDeepVerified &&
          (nextPos.isCheckmate || playedForSideCp >= config.minAfterEvalForMoverCp) &&
          (onlyStrongMoveGap >= config.minGapOverAlternativeWinPct ||
              nextPos.isCheckmate ||
              (secondForSideCp <= 100 && playedForSideCp >= 200));

      final double moveAcc = input.accuracy;
      final MoveQuality quality;
      final String explanation;
      final bestSan = beforeEval.bestSan;
      if (nextPos.isCheckmate && qualifiesBrilliant) {
        quality = MoveQuality.brilliant;
        explanation =
            'Brilliant sacrifice! Offered ${(sacrificeCp / 100).toStringAsFixed(1)} pawns of material to force checkmate.';
      } else if (nextPos.isCheckmate) {
        quality = MoveQuality.checkmate;
        explanation = 'Delivers checkmate and ends the game immediately.';
      } else if (totalLegal == 1) {
        quality = MoveQuality.forced;
        explanation = 'Forced move — the only legal continuation in this position.';
      } else if (isBook && winLoss <= 2.0) {
        quality = MoveQuality.book;
        explanation = 'Standard opening book theory move.';
      } else if (qualifiesBrilliant) {
        quality = MoveQuality.brilliant;
        explanation =
            'Brilliant move! Sound ${(sacrificeCp / 100).toStringAsFixed(1)}-pawn sacrifice staying strong against the opponent\'s best reply.';
      } else if (winLoss <= 2.0 && onlyStrongMoveGap >= 12.0) {
        quality = MoveQuality.great;
        explanation = 'Great move! The only continuation keeping full advantage.';
      } else if (beforeEval.bestUci != null && mv.stdUci == beforeEval.bestUci) {
        quality = MoveQuality.best;
        explanation = 'Best engine move — maintains full position strength.';
      } else if (winLoss <= 2.0) {
        quality = MoveQuality.excellent;
        explanation = 'Excellent move — virtually identical to the engine\'s top choice.';
      } else if (winLoss <= 5.0) {
        quality = MoveQuality.good;
        explanation = 'Good move with minimal win-probability drop.';
      } else if (onlyStrongMoveGap >= config.missedOppGapWinPct && winLoss >= config.missedOppLossWinPct) {
        quality = MoveQuality.missedOpportunity;
        explanation =
            'Missed Opportunity — $bestSan offered a decisive ${winLoss.toStringAsFixed(1)}% stronger winning chance.';
      } else if (winLoss <= 10.0) {
        quality = MoveQuality.inaccuracy;
        explanation =
            'Inaccuracy — slightly weakens win chances (${winLoss.toStringAsFixed(1)}% drop vs $bestSan).';
      } else if (winLoss <= 20.0) {
        quality = MoveQuality.mistake;
        explanation = 'Mistake — significant ${winLoss.toStringAsFixed(1)}% win% drop. Consider $bestSan.';
      } else {
        quality = MoveQuality.blunder;
        explanation = 'Blunder — major ${winLoss.toStringAsFixed(1)}% win% drop. $bestSan was far stronger.';
      }

      moveAccList.add((playedBy: side, accuracy: moveAcc));
      evalGraphCp.add(whiteEvalAfterCp);
      evalGraphWinPct.add(whiteWinAfter);
      analyzed.add(AnalyzedMove(
        ply: i + 1,
        san: mv.san,
        uci: mv.stdUci,
        fenBefore: posBefore.fen,
        fenAfter: nextPos.fen,
        playedBy: side,
        evalBeforeCp: evalBeforeWhiteCp,
        evalAfterCp: whiteEvalAfterCp,
        winPercentAfter: whiteWinAfter,
        moveAccuracy: moveAcc,
        accuracyInput: input,
        isBookMove: isBook,
        cpLoss: cpLoss,
        materialSacrificeCp: sacrificeCp,
        isDeepVerified: isDeepVerified,
        principalVariationSan: beforeEval.playedPvSan.isEmpty ? [mv.san] : beforeEval.playedPvSan,
        alternatives: beforeEval.alternatives,
        bestAlternativeUci: beforeEval.bestUci,
        bestAlternativeSan: bestSan,
        analysisSource: stockfishSource,
        actualDepth: input.depth,
        quality: quality,
        explanation: explanation,
      ));
      playedHistory.add(mv.stdUci);
    }

    final accs = (
      white: aggregateStandardAccuracy(moveAccList.where((m) => m.playedBy == Side.white).map((m) => m.accuracy)),
      black: aggregateStandardAccuracy(moveAccList.where((m) => m.playedBy == Side.black).map((m) => m.accuracy)),
    );
    return GameReviewReport(
      openingName: openingMatch?.name ?? (initialFen == Chess.initial.fen ? identifyOpening(uciMoves) : 'Custom position'),
      evalGraphCp: evalGraphCp,
      evalGraphWinPercent: evalGraphWinPct,
      moves: analyzed,
      whiteAccuracy: accs.white,
      blackAccuracy: accs.black,
      analysisSource: deeper ? 'stockfish_light_deeper' : stockfishSource,
    );
  }

  static GameReviewReport analyzeGame({
    required String initialFen,
    required List<String> uciMoves,
    required bool isActiveRankedGame,
    BrilliantMoveConfig config = BrilliantMoveConfig.defaults,
  }) {
    if (isActiveRankedGame) {
      throw StateError('Game review and evaluation are disabled during active Ranked Online games.');
    }
    validateReviewReplay(initialFen, uciMoves);
    return _analyzeCore(initialFen: initialFen, uciMoves: uciMoves, config: config,
      openingMatch: ReviewOpeningGraph.cached?.match(initialFen, uciMoves));
  }

  static GameReviewReport _analyzeCore({
    ReviewOpeningMatch? openingMatch,
    required String initialFen,
    required List<String> uciMoves,
    BrilliantMoveConfig config = BrilliantMoveConfig.defaults,
    void Function(int done, int total)? onProgress,
  }) {
    Position pos = Chess.fromSetup(Setup.parseFen(initialFen));
    final initialRoot = analyzePositionRootDepth3(initialFen);
    final initialSideCp = capScoreCp(
      initialRoot.isNotEmpty
          ? initialRoot.first.scoreCp
          : (pos.turn == Side.white ? evaluatePositionCentipawns(pos) : -evaluatePositionCentipawns(pos)),
    );
    final initialWhiteCp = pos.turn == Side.white ? initialSideCp : -initialSideCp;

    final analyzed = <AnalyzedMove>[];
    final evalGraphCp = <int>[initialWhiteCp];
    final initialWin = accuracyWinProbability(_fallbackScore(initialRoot.isNotEmpty
        ? initialRoot.first.scoreCp : initialSideCp));
    final evalGraphWinPct = <double>[pos.turn == Side.white ? initialWin : 100.0 - initialWin];
    final moveAccList = <({Side playedBy, double accuracy})>[];
    final playedHistory = <String>[];
    final repetitions = <String, int>{ChessGameController.repetitionKey(pos.fen): 1};

    for (int i = 0; i < uciMoves.length; i++) {
      final fenBefore = pos.fen;
      final side = pos.turn;
      final rawMove = NormalMove.fromUci(uciMoves[i].trim().toLowerCase());
      final normalized = pos.normalizeMove(rawMove);
      if (normalized is! NormalMove || !pos.isLegal(normalized)) break;

      final stdUci = ChessGameController.toStandardUci(pos, normalized);
      final rootResults = analyzePositionRootDepth3(fenBefore);
      final totalLegal = rootResults.length;
      final bookCandidate = openingMatch?.book[i] ??
          (initialFen == Chess.initial.fen && isOpeningBookMove(playedHistory, stdUci));

      final bestEntry = rootResults.isNotEmpty ? rootResults.first : null;
      final secondEntry = rootResults.length >= 2 ? rootResults[1] : null;
      final playedEntry = rootResults.where((r) => r.uci == stdUci).firstOrNull;
      if (bestEntry == null || playedEntry == null) {
        throw StateError('Local review did not evaluate the played move at ply ${i + 1}');
      }
      final bestForSideCp = capScoreCp(bestEntry.scoreCp);
      final secondForSideCp = capScoreCp(secondEntry?.scoreCp ?? bestForSideCp);
      final playedForSideCp = capScoreCp(playedEntry.scoreCp);
      final cpLoss = math.max(0,
          standardScoreToCp(bestEntry.scoreCp, isMate: bestEntry.scoreCp.abs() >= 29000) -
          standardScoreToCp(playedEntry.scoreCp, isMate: playedEntry.scoreCp.abs() >= 29000));

      final evalBeforeWhiteCp = side == Side.white ? bestForSideCp : -bestForSideCp;
      final (nextPos, san) = pos.makeSan(normalized);
      final key = ChessGameController.repetitionKey(nextPos.fen);
      repetitions[key] = (repetitions[key] ?? 0) + 1;
      final input = ReviewAccuracyInput(
        best: _fallbackScore(bestEntry.scoreCp),
        played: nextPos.isCheckmate ? (type: 'mate', value: 1)
            : nextPos.isStalemate || nextPos.isInsufficientMaterial || nextPos.halfmoves >= 150 ||
                repetitions[key]! >= 5
              ? (type: 'cp', value: 0) : _fallbackScore(playedEntry.scoreCp),
        depth: 3,
      );
      final whiteEvalAfterCp = nextPos.isCheckmate
          ? (side == Side.white ? maxEvalCp : -maxEvalCp)
          : (side == Side.white ? playedForSideCp : -playedForSideCp);
      final winBeforeSide = input.bestWin;
      final winSecondSide = accuracyWinProbability(_fallbackScore(secondEntry?.scoreCp ?? bestEntry.scoreCp));
      final winAfterSide = input.playedWin;
      final whiteWinAfter = side == Side.white ? input.playedWin : 100.0 - input.playedWin;

      final winLoss = math.max(0.0, winBeforeSide - winAfterSide);
      final onlyStrongMoveGap = math.max(0.0, winBeforeSide - winSecondSide);
      final isBook = bookCandidate && winLoss <= 2.0;

      final alternatives = rootResults
          .take(3)
          .map((r) {
            final capped = capScoreCp(r.scoreCp);
            return MoveAlternative(
              uci: r.uci,
              san: r.san,
              evalWhiteCp: side == Side.white ? capped : -capped,
            );
          })
          .toList(growable: false);

      final sacrificeCp = (!isBook && totalLegal >= config.minLegalMoves)
          ? computeMaterialSacrificeCp(posBefore: pos, posAfter: nextPos, movingSide: side)
          : 0;

      // Deep verification of candidate Brilliant Moves (check opponent's strongest reply!)
      bool isDeepVerified = false;
      final pvSan = <String>[san];
      int verifiedAfterForSideCp = playedForSideCp;
      if (sacrificeCp >= config.minMaterialSacrificeCp &&
          winLoss <= config.maxWinLossPct &&
          totalLegal >= config.minLegalMoves &&
          !isBook &&
          (playedForSideCp >= config.minAfterEvalForMoverCp || nextPos.isCheckmate)) {
        isDeepVerified = true;
        if (!nextPos.isGameOver) {
          final replySearch = runBudgetedRootSearch(
            fen: nextPos.fen,
            searchDepth: 3,
            useQuiescence: true,
            timeBudgetMs: 250,
          );
          if (replySearch != null) {
            pvSan.add(replySearch.san);
            verifiedAfterForSideCp = capScoreCp(-replySearch.scoreCp);
            final afterReplyPos = nextPos.playUnchecked(
              nextPos.normalizeMove(NormalMove.fromUci(replySearch.uci)),
            );
            if (!afterReplyPos.isGameOver) {
              final followUp = runBudgetedRootSearch(
                fen: afterReplyPos.fen,
                searchDepth: 2,
                useQuiescence: true,
              );
              if (followUp != null) pvSan.add(followUp.san);
            }
          }
        }
      }

      final bool qualifiesBrilliant = isDeepVerified &&
          (nextPos.isCheckmate || verifiedAfterForSideCp >= config.minAfterEvalForMoverCp) &&
          (onlyStrongMoveGap >= config.minGapOverAlternativeWinPct ||
              nextPos.isCheckmate ||
              (secondForSideCp <= 100 && verifiedAfterForSideCp >= 200));

      final double moveAcc = input.accuracy;
      final MoveQuality quality;
      final String explanation;

      if (nextPos.isCheckmate && qualifiesBrilliant) {
        quality = MoveQuality.brilliant;
        explanation =
            'Brilliant sacrifice! Offered ${(sacrificeCp / 100).toStringAsFixed(1)} pawns of material to force checkmate.';
      } else if (nextPos.isCheckmate) {
        quality = MoveQuality.checkmate;
        explanation = 'Delivers checkmate and ends the game immediately.';
      } else if (totalLegal == 1) {
        quality = MoveQuality.forced;
        explanation = 'Forced move — the only legal continuation in this position.';
      } else if (isBook && winLoss <= 2.0) {
        quality = MoveQuality.book;
        explanation = 'Standard opening book theory move.';
      } else {
        if (qualifiesBrilliant) {
          quality = MoveQuality.brilliant;
          explanation =
              'Brilliant move! Sound ${(sacrificeCp / 100).toStringAsFixed(1)}-pawn sacrifice staying strong against the opponent\'s best reply.';
        } else if (winLoss <= 2.0 && onlyStrongMoveGap >= 12.0) {
          quality = MoveQuality.great;
          explanation = 'Great move! The only continuation keeping full advantage.';
        } else if (stdUci == bestEntry.uci) {
          quality = MoveQuality.best;
          explanation = 'Best engine move — maintains full position strength.';
        } else if (winLoss <= 2.0) {
          quality = MoveQuality.excellent;
          explanation = 'Excellent move — virtually identical to the engine\'s top choice.';
        } else if (winLoss <= 5.0) {
          quality = MoveQuality.good;
          explanation = 'Good move with minimal win-probability drop.';
        } else if (onlyStrongMoveGap >= config.missedOppGapWinPct && winLoss >= config.missedOppLossWinPct) {
          quality = MoveQuality.missedOpportunity;
          explanation =
              'Missed Opportunity — ${bestEntry.san} offered a decisive ${winLoss.toStringAsFixed(1)}% stronger winning chance.';
        } else if (winLoss <= 10.0) {
          quality = MoveQuality.inaccuracy;
          explanation =
              'Inaccuracy — slightly weakens win chances (${winLoss.toStringAsFixed(1)}% drop vs ${bestEntry.san}).';
        } else if (winLoss <= 20.0) {
          quality = MoveQuality.mistake;
          explanation = 'Mistake — significant ${winLoss.toStringAsFixed(1)}% win% drop. Consider ${bestEntry.san}.';
        } else {
          quality = MoveQuality.blunder;
          explanation = 'Blunder — major ${winLoss.toStringAsFixed(1)}% win% drop. ${bestEntry.san} was far stronger.';
        }
      }

      moveAccList.add((playedBy: side, accuracy: moveAcc));
      evalGraphCp.add(whiteEvalAfterCp);
      evalGraphWinPct.add(whiteWinAfter);
      analyzed.add(AnalyzedMove(
        ply: i + 1,
        san: san,
        uci: stdUci,
        fenBefore: fenBefore,
        fenAfter: nextPos.fen,
        playedBy: side,
        evalBeforeCp: evalBeforeWhiteCp,
        evalAfterCp: whiteEvalAfterCp,
        winPercentAfter: whiteWinAfter,
        moveAccuracy: moveAcc,
        accuracyInput: input,
        actualDepth: 3,
        isBookMove: isBook,
        cpLoss: cpLoss,
        materialSacrificeCp: sacrificeCp,
        isDeepVerified: isDeepVerified,
        principalVariationSan: pvSan,
        alternatives: alternatives,
        bestAlternativeUci: bestEntry.uci,
        bestAlternativeSan: bestEntry.san,
        analysisSource: dartFallbackSource,
        quality: quality,
        explanation: explanation,
      ));
      playedHistory.add(stdUci);
      pos = nextPos;
      onProgress?.call(i + 1, uciMoves.length);
    }

    final accs = (
      white: aggregateStandardAccuracy(moveAccList.where((m) => m.playedBy == Side.white).map((m) => m.accuracy)),
      black: aggregateStandardAccuracy(moveAccList.where((m) => m.playedBy == Side.black).map((m) => m.accuracy)),
    );
    return GameReviewReport(
      openingName: openingMatch?.name ?? (initialFen == Chess.initial.fen ? identifyOpening(uciMoves) : 'Custom position'),
      evalGraphCp: evalGraphCp,
      evalGraphWinPercent: evalGraphWinPct,
      moves: analyzed,
      whiteAccuracy: accs.white,
      blackAccuracy: accs.black,
      analysisSource: dartFallbackSource,
    );
  }
}
