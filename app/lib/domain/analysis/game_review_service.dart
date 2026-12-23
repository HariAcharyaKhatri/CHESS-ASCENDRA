import 'dart:math' as math;
import 'package:dartchess/dartchess.dart';
import '../ai/chess_ai_engine.dart';

enum MoveQuality {
  forced,
  excellent,
  good,
  inaccuracy,
  mistake,
  blunder,
  checkmate,
}

class AnalyzedMove {
  final int ply;
  final String san;
  final String uci;
  final String fenBefore;
  final String fenAfter;
  final Side playedBy;
  final int evalAfterCp;
  final int cpLoss;
  final String? bestAlternativeUci;
  final String? bestAlternativeSan;
  final MoveQuality quality;
  final String explanation;

  const AnalyzedMove({
    required this.ply,
    required this.san,
    required this.uci,
    required this.fenBefore,
    required this.fenAfter,
    required this.playedBy,
    required this.evalAfterCp,
    required this.cpLoss,
    this.bestAlternativeUci,
    this.bestAlternativeSan,
    required this.quality,
    required this.explanation,
  });
}

class GameReviewReport {
  final String openingName;
  final List<int> evalGraphCp;
  final List<AnalyzedMove> moves;
  final double whiteAccuracy;
  final double blackAccuracy;

  const GameReviewReport({
    required this.openingName,
    required this.evalGraphCp,
    required this.moves,
    required this.whiteAccuracy,
    required this.blackAccuracy,
  });
}

/// Post-game analysis service.
/// STRICT FAIR PLAY RULE: NEVER invoke during active ranked online gameplay.
class GameReviewService {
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

  static GameReviewReport analyzeGame({
    required String initialFen,
    required List<String> uciMoves,
    required bool isActiveRankedGame,
  }) {
    if (isActiveRankedGame) {
      throw StateError('Game review and evaluation are disabled during active Ranked Online games.');
    }

    Position pos = Chess.fromSetup(Setup.parseFen(initialFen));
    final analyzed = <AnalyzedMove>[];
    final evalGraph = <int>[evaluatePositionCentipawns(pos)];
    final whiteLosses = <int>[];
    final blackLosses = <int>[];

    for (int i = 0; i < uciMoves.length; i++) {
      final fenBefore = pos.fen;
      final side = pos.turn;
      final totalLegal = pos.legalMoves.values.fold<int>(0, (s, set) => s + set.size);

      final mv = NormalMove.fromUci(uciMoves[i]);
      if (!pos.isLegal(mv)) break;

      // One-ply best candidate comparison for clear post-game explanations
      NormalMove? bestMv;
      String? bestSan;
      int bestEvalForSide = -999999;
      for (final entry in pos.legalMoves.entries) {
        for (final to in entry.value.squares) {
          final p = pos.board.pieceAt(entry.key);
          final isPromo = p?.role == Role.pawn &&
              ((p?.color == Side.white && to.rank == Rank.eighth) ||
                  (p?.color == Side.black && to.rank == Rank.first));
          final cand = NormalMove(from: entry.key, to: to, promotion: isPromo ? Role.queen : null);
          final (cNext, cSan) = pos.makeSan(cand);
          final cWhiteEval = evaluatePositionCentipawns(cNext);
          final cForSide = side == Side.white ? cWhiteEval : -cWhiteEval;
          if (cForSide > bestEvalForSide) {
            bestEvalForSide = cForSide;
            bestMv = cand;
            bestSan = cSan;
          }
        }
      }

      final (nextPos, san) = pos.makeSan(mv);
      final whiteEvalAfter = evaluatePositionCentipawns(nextPos);
      final playedForSide = side == Side.white ? whiteEvalAfter : -whiteEvalAfter;
      final cpLoss = math.max(0, bestEvalForSide - playedForSide);

      final MoveQuality quality;
      final String explanation;
      if (nextPos.isCheckmate) {
        quality = MoveQuality.checkmate;
        explanation = 'Delivers checkmate and ends the game immediately.';
      } else if (totalLegal == 1) {
        quality = MoveQuality.forced;
        explanation = 'Only legal move available in this position.';
      } else if (cpLoss <= 20) {
        quality = MoveQuality.excellent;
        explanation = 'Maintains or improves position value relative to the best candidate.';
      } else if (cpLoss <= 60) {
        quality = MoveQuality.good;
        explanation = 'Solid continuation with minor material/positional difference.';
      } else if (cpLoss <= 130) {
        quality = MoveQuality.inaccuracy;
        explanation = 'Slightly weakens the position (${cpLoss}cp heuristic swing vs $bestSan).';
      } else if (cpLoss <= 280) {
        quality = MoveQuality.mistake;
        explanation = 'Significant loss of advantage (${cpLoss}cp). Consider $bestSan instead.';
      } else {
        quality = MoveQuality.blunder;
        explanation = 'Major material or tactical drop (${cpLoss}cp). $bestSan was far stronger.';
      }

      if (side == Side.white) {
        whiteLosses.add(cpLoss);
      } else {
        blackLosses.add(cpLoss);
      }

      evalGraph.add(whiteEvalAfter);
      analyzed.add(AnalyzedMove(
        ply: i + 1,
        san: san,
        uci: mv.uci,
        fenBefore: fenBefore,
        fenAfter: nextPos.fen,
        playedBy: side,
        evalAfterCp: whiteEvalAfter,
        cpLoss: cpLoss,
        bestAlternativeUci: bestMv?.uci,
        bestAlternativeSan: bestSan,
        quality: quality,
        explanation: explanation,
      ));
      pos = nextPos;
    }

    return GameReviewReport(
      openingName: identifyOpening(uciMoves),
      evalGraphCp: evalGraph,
      moves: analyzed,
      whiteAccuracy: _lossesToAccuracy(whiteLosses),
      blackAccuracy: _lossesToAccuracy(blackLosses),
    );
  }

  static double _lossesToAccuracy(List<int> losses) {
    if (losses.isEmpty) return 100.0;
    final avgLoss = losses.reduce((a, b) => a + b) / losses.length;
    final acc = 100.0 * math.exp(-avgLoss / 220.0);
    return (acc.clamp(0.0, 100.0) * 10).round() / 10.0;
  }
}
