import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/painting.dart' show Color;
import '../ai/chess_ai_engine.dart';
import '../chess/chess_game_controller.dart';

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
        MoveQuality.excellent => '◎',
        MoveQuality.good => '✓',
        MoveQuality.book => 'B',
        MoveQuality.inaccuracy => '?!',
        MoveQuality.mistake => '?',
        MoveQuality.blunder => '??',
        MoveQuality.missedOpportunity => '⊗',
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

  const MoveAlternative({
    required this.uci,
    required this.san,
    required this.evalWhiteCp,
  });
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
  final bool isBookMove;
  final int cpLoss;
  final int materialSacrificeCp;
  final bool isDeepVerified;
  final List<String> principalVariationSan;
  final List<MoveAlternative> alternatives;
  final String? bestAlternativeUci;
  final String? bestAlternativeSan;
  final String analysisSource;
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
    this.isBookMove = false,
    required this.cpLoss,
    this.materialSacrificeCp = 0,
    this.isDeepVerified = false,
    this.principalVariationSan = const [],
    this.alternatives = const [],
    this.bestAlternativeUci,
    this.bestAlternativeSan,
    this.analysisSource = 'hybrid_local_depth3',
    required this.quality,
    required this.explanation,
  });
}

class GameReviewReport {
  final String openingName;
  final List<int> evalGraphCp;
  final List<double> evalGraphWinPercent;
  final List<AnalyzedMove> moves;
  final double whiteAccuracy;
  final double blackAccuracy;
  final String analysisSource;

  const GameReviewReport({
    required this.openingName,
    required this.evalGraphCp,
    required this.evalGraphWinPercent,
    required this.moves,
    required this.whiteAccuracy,
    required this.blackAccuracy,
    this.analysisSource = 'hybrid_local_depth3',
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

  const _IsolateReviewRequest({
    required this.sendPort,
    required this.initialFen,
    required this.uciMoves,
    required this.config,
  });
}

void _reviewIsolateEntry(_IsolateReviewRequest req) {
  final report = GameReviewService._analyzeCore(
    initialFen: req.initialFen,
    uciMoves: req.uciMoves,
    config: req.config,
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
/// Uses Lichess's win% curve, per-move accuracy formula, and combined
/// volatility-weighted + harmonic mean (values floored at 1), including book
/// and forced moves. Scores are capped at +/-1000 cp (mate = +/-1000 cp).
///
/// STRICT FAIR PLAY RULE: NEVER invoke during active ranked online gameplay.
class GameReviewService {
  static const int maxEvalCp = 1000;
  static const String stockfishSource = 'stockfish_light';
  static const String dartFallbackSource = 'hybrid_local_depth3';
  static const int reviewNodes = 200000;

  /// Documented version tags for analysis provenance and permanent review caching.
  static const String accuracyFormulaVersion = 'ascendra_lichess_v1';
  static const String classificationFormulaVersion = 'ascendra_tactical_v2';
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
    final black = (100.0 - white - draw).clamp(0.0, 100.0);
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
  }) {
    if (isActiveRankedGame) {
      throw StateError('Game review and evaluation are disabled during active Ranked Online games.');
    }
    final movesCopy = List<String>.from(uciMoves);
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

        final sfReport = await _tryAnalyzeWithStockfish(
          initialFen: initialFen,
          uciMoves: movesCopy,
          config: config,
          service: sf,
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
          worker = await Isolate.spawn(
            _reviewIsolateEntry,
            _IsolateReviewRequest(
              sendPort: port!.sendPort,
              initialFen: initialFen,
              uciMoves: movesCopy,
              config: config,
            ),
          );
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
  }) async {
    if (isActiveRankedGame) {
      throw StateError('Game review and evaluation are disabled during active Ranked Online games.');
    }
    final movesCopy = List<String>.from(uciMoves);
    final sfReport = await _tryAnalyzeWithStockfish(
      initialFen: initialFen,
      uciMoves: movesCopy,
      config: config,
      service: stockfishService ?? SharedStockfishService.instance,
    );
    if (sfReport != null) return sfReport;
    debugPrint('[Review] Stockfish unavailable; falling back to $dartFallbackSource.');
    return Isolate.run(
      () => _analyzeCore(initialFen: initialFen, uciMoves: movesCopy, config: config),
    );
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

  static Future<GameReviewReport?> _tryAnalyzeWithStockfish({
    required String initialFen,
    required List<String> uciMoves,
    required BrilliantMoveConfig config,
    required SharedStockfishService service,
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
    final evals = <({
      int bestCp,
      int secondCp,
      String? bestUci,
      String? bestSan,
      List<MoveAlternative> alternatives,
      List<String> pvSan,
    })>[];
    final history = <String>[];

    for (int k = 0; k < positions.length; k++) {
      if (isCancelled?.call() == true) return null;
      final p = positions[k];
      if (p.isCheckmate) {
        evals.add((
          bestCp: -maxEvalCp,
          secondCp: -maxEvalCp,
          bestUci: null,
          bestSan: null,
          alternatives: const [],
          pvSan: const [],
        ));
      } else if (p.isStalemate || p.isInsufficientMaterial) {
        evals.add((
          bestCp: 0,
          secondCp: 0,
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
            'setoption name Hash value 32',
            'setoption name UCI_LimitStrength value false',
            'setoption name MultiPV value 2',
          ],
          positionCommand: posCmd,
          goCommand: 'go nodes $reviewNodes',
        );
        if (res == null || isCancelled?.call() == true) return null;

        final line1 = res.lines.where((l) => l.multipv == 1).firstOrNull ??
            (res.lines.isNotEmpty ? res.lines.first : null);
        final line2 = res.lines.where((l) => l.multipv == 2).firstOrNull ??
            (res.lines.length >= 2 ? res.lines[1] : null);

        final bestCp = line1 != null
            ? capScoreCp(line1.scoreCp, isMate: line1.isMate, mateIn: line1.mateIn)
            : 0;
        final secondCp = line2 != null
            ? capScoreCp(line2.scoreCp, isMate: line2.isMate, mateIn: line2.mateIn)
            : bestCp;

        final alts = <MoveAlternative>[];
        for (final line in res.lines.take(2)) {
          final mvUci = line.pvUci.isNotEmpty ? line.pvUci.first : (line.multipv == 1 ? res.bestMoveUci : null);
          if (mvUci == null) continue;
          try {
            final norm = p.normalizeMove(NormalMove.fromUci(mvUci));
            if (norm is! NormalMove || !p.isLegal(norm)) continue;
            final (_, san) = p.makeSan(norm);
            final sideCp = capScoreCp(line.scoreCp, isMate: line.isMate, mateIn: line.mateIn);
            alts.add(MoveAlternative(
              uci: ChessGameController.toStandardUci(p, norm),
              san: san,
              evalWhiteCp: p.turn == Side.white ? sideCp : -sideCp,
            ));
          } catch (_) {}
        }

        String? bestUci;
        String? bestSan;
        final rawBest = line1 != null && line1.pvUci.isNotEmpty ? line1.pvUci.first : res.bestMoveUci;
        try {
          final norm = p.normalizeMove(NormalMove.fromUci(rawBest));
          if (norm is NormalMove && p.isLegal(norm)) {
            bestUci = ChessGameController.toStandardUci(p, norm);
            final (_, san) = p.makeSan(norm);
            bestSan = san;
          }
        } catch (_) {}

        final pvSan = line1 != null ? _pvUciToSan(p, line1.pvUci) : const <String>[];
        evals.add((
          bestCp: bestCp,
          secondCp: secondCp,
          bestUci: bestUci,
          bestSan: bestSan,
          alternatives: alts,
          pvSan: pvSan,
        ));
      }

      if (k > 0) {
        onProgress?.call(math.min(k, total), total);
      }
      if (k < moves.length) {
        history.add(moves[k].stdUci);
      }
    }

    final initialWhiteCp = positions.first.turn == Side.white
        ? evals.first.bestCp
        : -evals.first.bestCp;
    final evalGraphCp = <int>[initialWhiteCp];
    final evalGraphWinPct = <double>[winPercentFromCp(initialWhiteCp)];
    final moveAccList = <({Side playedBy, double accuracy})>[];
    final analyzed = <AnalyzedMove>[];
    final playedHistory = <String>[];

    for (int i = 0; i < moves.length; i++) {
      final posBefore = positions[i];
      final mv = moves[i];
      final nextPos = mv.after;
      final side = posBefore.turn;
      final totalLegal = posBefore.legalMoves.values.fold<int>(0, (s, sqs) => s + sqs.size);
      final isBook = initialFen == Chess.initial.fen && isOpeningBookMove(playedHistory, mv.stdUci);

      final beforeEval = evals[i];
      final afterEval = evals[i + 1];
      final bestForSideCp = beforeEval.bestCp;
      final secondForSideCp = beforeEval.secondCp;
      // Played move's score is the next position's score, negated (mate = +1000 cp).
      final playedForSideCp = nextPos.isCheckmate ? maxEvalCp : capScoreCp(-afterEval.bestCp);
      final cpLoss = math.max(0, bestForSideCp - playedForSideCp);

      final evalBeforeWhiteCp = side == Side.white ? bestForSideCp : -bestForSideCp;
      final whiteEvalAfterCp = nextPos.isCheckmate
          ? (side == Side.white ? maxEvalCp : -maxEvalCp)
          : (side == Side.white ? playedForSideCp : -playedForSideCp);
      final winBeforeSide = winPercentFromCp(bestForSideCp);
      final winSecondSide = winPercentFromCp(secondForSideCp);
      final winAfterSide = nextPos.isCheckmate ? 100.0 : winPercentFromCp(playedForSideCp);
      final whiteWinAfter = nextPos.isCheckmate
          ? (side == Side.white ? 100.0 : 0.0)
          : winPercentFromCp(whiteEvalAfterCp);

      final winLoss = math.max(0.0, winBeforeSide - winAfterSide);
      final onlyStrongMoveGap = math.max(0.0, winBeforeSide - winSecondSide);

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

      final double moveAcc = nextPos.isCheckmate
          ? 100.0
          : moveAccuracyFromWinLoss(winBeforeSide, winAfterSide);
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
      } else if (isBook) {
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
        moveAccuracy: (moveAcc * 10).round() / 10.0,
        isBookMove: isBook,
        cpLoss: cpLoss,
        materialSacrificeCp: sacrificeCp,
        isDeepVerified: isDeepVerified,
        principalVariationSan: [mv.san, ...afterEval.pvSan],
        alternatives: beforeEval.alternatives,
        bestAlternativeUci: beforeEval.bestUci,
        bestAlternativeSan: bestSan,
        analysisSource: stockfishSource,
        quality: quality,
        explanation: explanation,
      ));
      playedHistory.add(mv.stdUci);
    }

    final accs = computeLichessSideAccuracies(
      evalGraphWinPct: evalGraphWinPct,
      moveAccuracies: moveAccList,
    );
    return GameReviewReport(
      openingName: identifyOpening(uciMoves),
      evalGraphCp: evalGraphCp,
      evalGraphWinPercent: evalGraphWinPct,
      moves: analyzed,
      whiteAccuracy: accs.white,
      blackAccuracy: accs.black,
      analysisSource: stockfishSource,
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
    return _analyzeCore(initialFen: initialFen, uciMoves: uciMoves, config: config);
  }

  static GameReviewReport _analyzeCore({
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
    final evalGraphWinPct = <double>[winPercentFromCp(initialWhiteCp)];
    final moveAccList = <({Side playedBy, double accuracy})>[];
    final playedHistory = <String>[];

    for (int i = 0; i < uciMoves.length; i++) {
      final fenBefore = pos.fen;
      final side = pos.turn;
      final rawMove = NormalMove.fromUci(uciMoves[i].trim().toLowerCase());
      final normalized = pos.normalizeMove(rawMove);
      if (normalized is! NormalMove || !pos.isLegal(normalized)) break;

      final stdUci = ChessGameController.toStandardUci(pos, normalized);
      final rootResults = analyzePositionRootDepth3(fenBefore);
      final totalLegal = rootResults.length;
      final isBook = initialFen == Chess.initial.fen && isOpeningBookMove(playedHistory, stdUci);

      final bestEntry = rootResults.isNotEmpty ? rootResults.first : null;
      final secondEntry = rootResults.length >= 2 ? rootResults[1] : null;
      final playedEntry = rootResults.where((r) => r.uci == stdUci).firstOrNull;
      final bestForSideCp = capScoreCp(bestEntry?.scoreCp ?? 0);
      final secondForSideCp = capScoreCp(secondEntry?.scoreCp ?? bestForSideCp);
      final playedForSideCp = capScoreCp(playedEntry?.scoreCp ?? bestForSideCp);
      final cpLoss = math.max(0, bestForSideCp - playedForSideCp);

      final evalBeforeWhiteCp = side == Side.white ? bestForSideCp : -bestForSideCp;
      final (nextPos, san) = pos.makeSan(normalized);
      final whiteEvalAfterCp = nextPos.isCheckmate
          ? (side == Side.white ? maxEvalCp : -maxEvalCp)
          : (side == Side.white ? playedForSideCp : -playedForSideCp);
      final winBeforeSide = winPercentFromCp(bestForSideCp);
      final winSecondSide = winPercentFromCp(secondForSideCp);
      final winAfterSide = nextPos.isCheckmate ? 100.0 : winPercentFromCp(playedForSideCp);
      final whiteWinAfter = nextPos.isCheckmate
          ? (side == Side.white ? 100.0 : 0.0)
          : winPercentFromCp(whiteEvalAfterCp);

      final winLoss = math.max(0.0, winBeforeSide - winAfterSide);
      final onlyStrongMoveGap = math.max(0.0, winBeforeSide - winSecondSide);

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

      final double moveAcc = nextPos.isCheckmate
          ? 100.0
          : moveAccuracyFromWinLoss(winBeforeSide, winAfterSide);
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
      } else if (isBook) {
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
        } else if (bestEntry != null && stdUci == bestEntry.uci) {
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
              'Missed Opportunity — ${bestEntry?.san} offered a decisive ${winLoss.toStringAsFixed(1)}% stronger winning chance.';
        } else if (winLoss <= 10.0) {
          quality = MoveQuality.inaccuracy;
          explanation =
              'Inaccuracy — slightly weakens win chances (${winLoss.toStringAsFixed(1)}% drop vs ${bestEntry?.san}).';
        } else if (winLoss <= 20.0) {
          quality = MoveQuality.mistake;
          explanation = 'Mistake — significant ${winLoss.toStringAsFixed(1)}% win% drop. Consider ${bestEntry?.san}.';
        } else {
          quality = MoveQuality.blunder;
          explanation = 'Blunder — major ${winLoss.toStringAsFixed(1)}% win% drop. ${bestEntry?.san} was far stronger.';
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
        moveAccuracy: (moveAcc * 10).round() / 10.0,
        isBookMove: isBook,
        cpLoss: cpLoss,
        materialSacrificeCp: sacrificeCp,
        isDeepVerified: isDeepVerified,
        principalVariationSan: pvSan,
        alternatives: alternatives,
        bestAlternativeUci: bestEntry?.uci,
        bestAlternativeSan: bestEntry?.san,
        analysisSource: dartFallbackSource,
        quality: quality,
        explanation: explanation,
      ));
      playedHistory.add(stdUci);
      pos = nextPos;
      onProgress?.call(i + 1, uciMoves.length);
    }

    final accs = computeLichessSideAccuracies(
      evalGraphWinPct: evalGraphWinPct,
      moveAccuracies: moveAccList,
    );
    return GameReviewReport(
      openingName: identifyOpening(uciMoves),
      evalGraphCp: evalGraphCp,
      evalGraphWinPercent: evalGraphWinPct,
      moves: analyzed,
      whiteAccuracy: accs.white,
      blackAccuracy: accs.black,
      analysisSource: dartFallbackSource,
    );
  }
}
