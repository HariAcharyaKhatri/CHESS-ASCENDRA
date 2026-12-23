import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:dartchess/dartchess.dart';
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

/// Post-game analysis service using fixed depth-3 + quiescence (zero blunder temperature),
/// Lichess win% accuracy math, and an original Brilliant Move (`!!`) verification algorithm.
///
/// NOTE: Advanced native Stockfish MultiPV analysis is not bundled yet; this analyzer uses
/// pure-Dart `hybrid_local_depth3` search and marks `analysisSource` transparently.
/// STRICT FAIR PLAY RULE: NEVER invoke during active ranked online gameplay.
class GameReviewService {
  static double winPercentFromCp(int cp) {
    final clampedCp = cp.clamp(-30000, 30000);
    return 50.0 + 50.0 * (2.0 / (1.0 + math.exp(-0.00368208 * clampedCp)) - 1.0);
  }

  static double moveAccuracyFromWinLoss(double winBefore, double winAfter) {
    final diff = math.max(0.0, winBefore - winAfter);
    final raw = 103.1668 * math.exp(-0.04354 * diff) - 3.1669;
    return raw.clamp(0.0, 100.0);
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

  /// Streams per-move progress off the UI isolate and kills the worker isolate
  /// immediately if the caller cancels the subscription (e.g., leaves the screen).
  static Stream<GameReviewProgress> analyzeGameStream({
    required String initialFen,
    required List<String> uciMoves,
    required bool isActiveRankedGame,
    BrilliantMoveConfig config = BrilliantMoveConfig.defaults,
  }) {
    if (isActiveRankedGame) {
      throw StateError('Game review and evaluation are disabled during active Ranked Online games.');
    }
    final movesCopy = List<String>.from(uciMoves);
    final total = movesCopy.length;

    Isolate? worker;
    ReceivePort? port;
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
        port = ReceivePort();
        port!.listen((msg) {
          if (controller.isClosed) return;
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
  }) {
    if (isActiveRankedGame) {
      throw StateError('Game review and evaluation are disabled during active Ranked Online games.');
    }
    final movesCopy = List<String>.from(uciMoves);
    return Isolate.run(
      () => _analyzeCore(initialFen: initialFen, uciMoves: movesCopy, config: config),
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
    final initialSideCp = initialRoot.isNotEmpty
        ? initialRoot.first.scoreCp
        : (pos.turn == Side.white ? evaluatePositionCentipawns(pos) : -evaluatePositionCentipawns(pos));
    final initialWhiteCp = pos.turn == Side.white ? initialSideCp : -initialSideCp;

    final analyzed = <AnalyzedMove>[];
    final evalGraphCp = <int>[initialWhiteCp];
    final evalGraphWinPct = <double>[winPercentFromCp(initialWhiteCp)];
    final whiteAccs = <double>[];
    final blackAccs = <double>[];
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
      final bestForSideCp = bestEntry?.scoreCp ?? 0;
      final secondForSideCp = secondEntry?.scoreCp ?? bestForSideCp;
      final playedForSideCp = playedEntry?.scoreCp ?? bestForSideCp;
      final cpLoss = math.max(0, bestForSideCp - playedForSideCp);

      final evalBeforeWhiteCp = side == Side.white ? bestForSideCp : -bestForSideCp;
      final (nextPos, san) = pos.makeSan(normalized);
      final whiteEvalAfterCp = nextPos.isCheckmate
          ? (side == Side.white ? 30000 : -30000)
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
          .map((r) => MoveAlternative(
                uci: r.uci,
                san: r.san,
                evalWhiteCp: side == Side.white ? r.scoreCp : -r.scoreCp,
              ))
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
            verifiedAfterForSideCp = -replySearch.scoreCp;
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

      double? moveAcc;
      final MoveQuality quality;
      final String explanation;

      if (nextPos.isCheckmate && qualifiesBrilliant) {
        moveAcc = 100.0;
        quality = MoveQuality.brilliant;
        explanation =
            'Brilliant sacrifice! Offered ${(sacrificeCp / 100).toStringAsFixed(1)} pawns of material to force checkmate.';
      } else if (nextPos.isCheckmate) {
        moveAcc = 100.0;
        quality = MoveQuality.checkmate;
        explanation = 'Delivers checkmate and ends the game immediately.';
      } else if (totalLegal == 1) {
        moveAcc = null;
        quality = MoveQuality.forced;
        explanation = 'Forced move — the only legal continuation in this position.';
      } else if (isBook) {
        moveAcc = null;
        quality = MoveQuality.book;
        explanation = 'Standard opening book theory move.';
      } else {
        moveAcc = moveAccuracyFromWinLoss(winBeforeSide, winAfterSide);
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

      if (moveAcc != null) {
        if (side == Side.white) {
          whiteAccs.add(moveAcc);
        } else {
          blackAccs.add(moveAcc);
        }
      }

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
        moveAccuracy: moveAcc == null ? null : (moveAcc * 10).round() / 10.0,
        isBookMove: isBook,
        cpLoss: cpLoss,
        materialSacrificeCp: sacrificeCp,
        isDeepVerified: isDeepVerified,
        principalVariationSan: pvSan,
        alternatives: alternatives,
        bestAlternativeUci: bestEntry?.uci,
        bestAlternativeSan: bestEntry?.san,
        analysisSource: 'hybrid_local_depth3',
        quality: quality,
        explanation: explanation,
      ));
      playedHistory.add(stdUci);
      pos = nextPos;
      onProgress?.call(i + 1, uciMoves.length);
    }

    return GameReviewReport(
      openingName: identifyOpening(uciMoves),
      evalGraphCp: evalGraphCp,
      evalGraphWinPercent: evalGraphWinPct,
      moves: analyzed,
      whiteAccuracy: _meanAccuracy(whiteAccs),
      blackAccuracy: _meanAccuracy(blackAccs),
      analysisSource: 'hybrid_local_depth3',
    );
  }

  static double _meanAccuracy(List<double> accs) {
    if (accs.isEmpty) return 100.0;
    final avg = accs.reduce((a, b) => a + b) / accs.length;
    return (avg.clamp(0.0, 100.0) * 10).round() / 10.0;
  }
}
