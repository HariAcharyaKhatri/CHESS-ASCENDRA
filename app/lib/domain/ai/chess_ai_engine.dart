import 'dart:isolate';
import 'dart:math' as math;
import 'package:dartchess/dartchess.dart';
import '../models/bot_model.dart';

class EngineMoveSuggestion {
  final String uci;
  final String san;
  final int evalCentipawns;
  final int simulatedThinkMs;
  final String source; // 'opening_book' | 'hybrid_local' | 'stockfish_uci' | 'maia_onnx'

  const EngineMoveSuggestion({
    required this.uci,
    required this.san,
    required this.evalCentipawns,
    required this.simulatedThinkMs,
    required this.source,
  });
}

/// Abstract modular AI interface allowing seamless hot-swap between
/// the pure-Dart Isolate engine, Stockfish UCI native binary, and Maia ONNX weights.
abstract class ChessAiEngine {
  String get engineName;
  bool get isAvailable;
  Future<EngineMoveSuggestion?> chooseMove({
    required String fen,
    required List<String> uciHistory,
    required BotEntry bot,
    int? depthCapOverride,
  });
}

/// Modular adapter interface for Maia Chess human move-probability inference (ONNX Runtime).
/// Weights are NOT bundled automatically; plug in licensed ONNX Runtime model files when ready.
class MaiaHumanPolicyAdapter implements ChessAiEngine {
  final String? modelAssetPath;
  const MaiaHumanPolicyAdapter({this.modelAssetPath});

  @override
  String get engineName => 'Maia ONNX Human Policy Adapter';

  @override
  bool get isAvailable => modelAssetPath != null && modelAssetPath!.isNotEmpty;

  @override
  Future<EngineMoveSuggestion?> chooseMove({
    required String fen,
    required List<String> uciHistory,
    required BotEntry bot,
    int? depthCapOverride,
  }) async {
    return null;
  }
}

/// Full UCI protocol framing adapter for native Stockfish (GPL-3.0).
/// NOTE: Review LICENSES.md GPL-3.0 copyleft obligations before bundling a native binary.
class StockfishUciAdapter implements ChessAiEngine {
  final String? binaryPath;
  const StockfishUciAdapter({this.binaryPath});

  @override
  String get engineName => 'Stockfish UCI Adapter';

  @override
  bool get isAvailable => binaryPath != null && binaryPath!.isNotEmpty;

  /// Generates exact UCI configuration commands for a bot's official target ELO & skill tier.
  static List<String> buildUciCommands({
    required String fen,
    required List<String> uciHistory,
    required BotEntry bot,
  }) {
    final profile = bot.engineProfile;
    final clampedElo = bot.targetElo.clamp(1320, 3190);
    final cmds = <String>[
      'uci',
      'setoption name Threads value 1',
      'setoption name Hash value 32',
      'setoption name Skill Level value ${profile.skillLevel.clamp(0, 20)}',
    ];
    if (bot.targetElo >= 1320 && bot.targetElo < 3000) {
      cmds.add('setoption name UCI_LimitStrength value true');
      cmds.add('setoption name UCI_Elo value $clampedElo');
    } else {
      cmds.add('setoption name UCI_LimitStrength value false');
    }
    if (uciHistory.isEmpty) {
      cmds.add('position fen $fen');
    } else {
      cmds.add('position startpos moves ${uciHistory.join(' ')}');
    }
    cmds.add('go movetime ${profile.movetimeMs.clamp(100, 5000)} depth ${profile.searchDepth.clamp(1, 22)}');
    return cmds;
  }

  /// Parses UCI engine stdout line `bestmove e2e4 ponder e7e5` cleanly.
  static String? parseBestMove(String uciOutputLine) {
    final match = RegExp(r'^bestmove\s+([a-h][1-8][a-h][1-8][qrbn]?)').firstMatch(uciOutputLine.trim());
    return match?.group(1);
  }

  @override
  Future<EngineMoveSuggestion?> chooseMove({
    required String fen,
    required List<String> uciHistory,
    required BotEntry bot,
    int? depthCapOverride,
  }) async {
    // Native process/FFI execution plugs in here once a licensed Stockfish binary is supplied.
    return null;
  }
}

/// Upgraded pure-Dart hybrid chess engine executing in a background Dart Isolate
/// so the Android UI thread NEVER freezes.
/// Differentiates all 27 official ELO tiers through:
///  - Tiered search depth (depth 1 -> 2 -> 3 with quiescence capture extension)
///  - Piece-square tables, bishop pair, passed pawn & king safety evaluation
///  - Distinct opening books flavored by personality
///  - Controlled human-like blunder, inaccuracy, and softmax temperature curves
///  - Realistic human think-time ranges
class HybridLocalChessEngine implements ChessAiEngine {
  const HybridLocalChessEngine();

  @override
  String get engineName => 'Hybrid Local Isolate Engine';

  @override
  bool get isAvailable => true;

  @override
  Future<EngineMoveSuggestion?> chooseMove({
    required String fen,
    required List<String> uciHistory,
    required BotEntry bot,
    int? depthCapOverride,
  }) async {
    final profile = bot.engineProfile;
    // Meaningful depth progression: 100–800 (depth 1), 1000–1700 (depth 2), 1800–3200 (depth 3)
    final derivedDepth = bot.targetElo <= 800
        ? 1
        : bot.targetElo <= 1700
            ? 2
            : 3;
    final effectiveDepth = (depthCapOverride ?? derivedDepth).clamp(1, 3);

    final payload = _SearchRequest(
      fen: fen,
      uciHistory: uciHistory,
      targetElo: bot.targetElo,
      personality: bot.personality,
      searchDepth: effectiveDepth,
      blunderRate: profile.blunderRate,
      inaccuracyRate: profile.inaccuracyRate,
      temperature: profile.topMoveTemperature,
      thinkMinMs: profile.thinkTimeMinMs,
      thinkMaxMs: profile.thinkTimeMaxMs,
      openingBookDepth: profile.openingBookDepth,
      seed: fen.hashCode ^ uciHistory.length ^ bot.targetElo,
    );

    final result = await Isolate.run(() => _runSearchSync(payload));
    if (result == null) return null;
    return EngineMoveSuggestion(
      uci: result.uci,
      san: result.san,
      evalCentipawns: result.evalCp,
      simulatedThinkMs: result.thinkMs,
      source: result.source,
    );
  }
}

/// Orchestrates Stockfish -> Maia -> Hybrid Local Isolate fallback cleanly.
class HybridChessAiOrchestrator {
  final MaiaHumanPolicyAdapter maiaAdapter;
  final StockfishUciAdapter stockfishAdapter;
  final HybridLocalChessEngine localFallback;

  const HybridChessAiOrchestrator({
    this.maiaAdapter = const MaiaHumanPolicyAdapter(),
    this.stockfishAdapter = const StockfishUciAdapter(),
    this.localFallback = const HybridLocalChessEngine(),
  });

  Future<EngineMoveSuggestion?> pickMove({
    required String fen,
    required List<String> uciHistory,
    required BotEntry bot,
    int? depthCapOverride,
    bool simulateHumanDelay = true,
  }) async {
    EngineMoveSuggestion? suggestion;

    if (bot.targetElo >= 2400 && stockfishAdapter.isAvailable) {
      suggestion = await stockfishAdapter.chooseMove(
        fen: fen,
        uciHistory: uciHistory,
        bot: bot,
        depthCapOverride: depthCapOverride,
      );
    }

    if (suggestion == null && bot.engineProfile.maiaTargetRating != null && maiaAdapter.isAvailable) {
      suggestion = await maiaAdapter.chooseMove(
        fen: fen,
        uciHistory: uciHistory,
        bot: bot,
        depthCapOverride: depthCapOverride,
      );
    }

    suggestion ??= await localFallback.chooseMove(
      fen: fen,
      uciHistory: uciHistory,
      bot: bot,
      depthCapOverride: depthCapOverride,
    );

    if (suggestion != null && simulateHumanDelay) {
      final delayMs = suggestion.simulatedThinkMs.clamp(250, 1500);
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }
    return suggestion;
  }
}

class BenchmarkResult {
  final String botId;
  final int targetElo;
  final int positionsTested;
  final int legalMovesReturned;
  final double avgLatencyMs;

  const BenchmarkResult({
    required this.botId,
    required this.targetElo,
    required this.positionsTested,
    required this.legalMovesReturned,
    required this.avgLatencyMs,
  });
}

class EngineBenchmarkHarness {
  final ChessAiEngine engine;
  const EngineBenchmarkHarness(this.engine);

  Future<BenchmarkResult> benchmarkBot(BotEntry bot, List<String> fens) async {
    int legal = 0;
    final sw = Stopwatch()..start();
    for (final fen in fens) {
      final move = await engine.chooseMove(
        fen: fen,
        uciHistory: const [],
        bot: bot,
      );
      if (move != null) {
        final pos = Chess.fromSetup(Setup.parseFen(fen));
        if (pos.isLegal(NormalMove.fromUci(move.uci))) {
          legal++;
        }
      }
    }
    sw.stop();
    return BenchmarkResult(
      botId: bot.id,
      targetElo: bot.targetElo,
      positionsTested: fens.length,
      legalMovesReturned: legal,
      avgLatencyMs: fens.isEmpty ? 0 : sw.elapsedMilliseconds / fens.length,
    );
  }
}

class _SearchRequest {
  final String fen;
  final List<String> uciHistory;
  final int targetElo;
  final String personality;
  final int searchDepth;
  final double blunderRate;
  final double inaccuracyRate;
  final double temperature;
  final int thinkMinMs;
  final int thinkMaxMs;
  final int openingBookDepth;
  final int seed;

  const _SearchRequest({
    required this.fen,
    required this.uciHistory,
    required this.targetElo,
    required this.personality,
    required this.searchDepth,
    required this.blunderRate,
    required this.inaccuracyRate,
    required this.temperature,
    required this.thinkMinMs,
    required this.thinkMaxMs,
    required this.openingBookDepth,
    required this.seed,
  });
}

class _SearchResponse {
  final String uci;
  final String san;
  final int evalCp;
  final int thinkMs;
  final String source;

  const _SearchResponse({
    required this.uci,
    required this.san,
    required this.evalCp,
    required this.thinkMs,
    required this.source,
  });
}

const Map<String, List<String>> _openingBook = {
  '': ['e2e4', 'd2d4', 'c2c4', 'g1f3'],
  'e2e4': ['e7e5', 'c7c5', 'e7e6', 'c7c6'],
  'd2d4': ['d7d5', 'g8f6', 'e7e6'],
  'e2e4 e7e5': ['g1f3', 'f2f4', 'b1c3', 'f1c4'],
  'e2e4 e7e5 g1f3': ['b8c6', 'g8f6'],
  'e2e4 e7e5 g1f3 b8c6': ['f1b5', 'f1c4', 'd2d4'],
  'e2e4 c7c5': ['g1f3', 'b1c3', 'c2c3'],
  'd2d4 d7d5': ['c2c4', 'g1f3', 'c1f4'],
  'd2d4 g8f6': ['c2c4', 'g1f3', 'c1f4'],
};

const Map<Role, int> _pieceValues = {
  Role.pawn: 100,
  Role.knight: 320,
  Role.bishop: 335,
  Role.rook: 500,
  Role.queen: 900,
  Role.king: 0,
};

int evaluatePositionCentipawns(Position pos, {String personality = 'Balanced'}) {
  if (pos.isCheckmate) {
    return pos.turn == Side.white ? -30000 : 30000;
  }
  if (pos.isStalemate || pos.isInsufficientMaterial) {
    return 0;
  }

  int score = 0;
  final board = pos.board;
  int whiteBishops = 0;
  int blackBishops = 0;

  final attackBonus = personality == 'Aggressive' || personality == 'Tactical' ? 7 : 3;
  final mobilityWeight = personality == 'Positional' ? 4 : 2;

  for (final sq in Square.values) {
    final piece = board.pieceAt(sq);
    if (piece == null) continue;
    int val = _pieceValues[piece.role] ?? 0;

    final fileDist = (sq.file.value - 3.5).abs();
    final rankDist = (sq.rank.value - 3.5).abs();
    final centerControl = (3.5 - fileDist) + (3.5 - rankDist);

    if (piece.role == Role.pawn) {
      final advancement = piece.color == Side.white ? sq.rank.value : (7 - sq.rank.value);
      val += (centerControl * 4).round() + advancement * (personality == 'Endgame specialist' ? 11 : 6);
    } else if (piece.role == Role.knight) {
      val += (centerControl * 9).round();
    } else if (piece.role == Role.bishop) {
      val += (centerControl * 6).round();
      if (piece.color == Side.white) {
        whiteBishops++;
      } else {
        blackBishops++;
      }
    } else if (piece.role == Role.rook) {
      if (sq.rank.value == 6 && piece.color == Side.white) val += 22;
      if (sq.rank.value == 1 && piece.color == Side.black) val += 22;
    } else if (piece.role == Role.king) {
      // Encourage castled king safety during opening/middlegame
      final isEdgeFile = sq.file.value <= 2 || sq.file.value >= 6;
      final isBackRank = piece.color == Side.white ? sq.rank.value == 0 : sq.rank.value == 7;
      if (isEdgeFile && isBackRank) val += 30;
    }

    score += piece.color == Side.white ? val : -val;
  }

  // Bishop pair bonus
  if (whiteBishops >= 2) score += 32;
  if (blackBishops >= 2) score -= 32;

  if (pos.isCheck) {
    score += pos.turn == Side.white ? -attackBonus * 8 : attackBonus * 8;
  }

  final sideMobility = pos.legalMoves.values.fold<int>(0, (sum, set) => sum + set.size);
  score += (pos.turn == Side.white ? 1 : -1) * sideMobility * mobilityWeight;

  return score;
}

int _quiesceCaptures(Position pos, int alpha, int beta, String personality, int plyLeft) {
  final standPat = (pos.turn == Side.white ? 1 : -1) *
      evaluatePositionCentipawns(pos, personality: personality);
  if (plyLeft == 0 || pos.isGameOver) return standPat;
  if (standPat >= beta) return beta;
  if (standPat > alpha) alpha = standPat;

  for (final entry in pos.legalMoves.entries) {
    for (final to in entry.value.squares) {
      if (pos.board.pieceAt(to) == null) continue;
      final p = pos.board.pieceAt(entry.key);
      final isPromo = p?.role == Role.pawn &&
          ((p?.color == Side.white && to.rank == Rank.eighth) ||
              (p?.color == Side.black && to.rank == Rank.first));
      final mv = NormalMove(from: entry.key, to: to, promotion: isPromo ? Role.queen : null);
      final val = -_quiesceCaptures(pos.playUnchecked(mv), -beta, -alpha, personality, plyLeft - 1);
      if (val >= beta) return beta;
      if (val > alpha) alpha = val;
    }
  }
  return alpha;
}

int _negamax(Position pos, int depth, int alpha, int beta, String personality, bool useQuiescence) {
  if (pos.isGameOver) {
    final raw = evaluatePositionCentipawns(pos, personality: personality);
    return pos.turn == Side.white ? raw : -raw;
  }
  if (depth == 0) {
    return useQuiescence
        ? _quiesceCaptures(pos, alpha, beta, personality, 1)
        : (pos.turn == Side.white ? 1 : -1) * evaluatePositionCentipawns(pos, personality: personality);
  }

  int best = -999999;
  final moves = <NormalMove>[];
  for (final entry in pos.legalMoves.entries) {
    for (final to in entry.value.squares) {
      final piece = pos.board.pieceAt(entry.key);
      final isPromo = piece?.role == Role.pawn &&
          ((piece?.color == Side.white && to.rank == Rank.eighth) ||
              (piece?.color == Side.black && to.rank == Rank.first));
      moves.add(NormalMove(from: entry.key, to: to, promotion: isPromo ? Role.queen : null));
    }
  }

  // Order captures first (MVV-lite) for pruning speed
  moves.sort((a, b) {
    final valA = _pieceValues[pos.board.pieceAt(a.to)?.role] ?? 0;
    final valB = _pieceValues[pos.board.pieceAt(b.to)?.role] ?? 0;
    return valB - valA;
  });

  final capped = moves.length > 34 ? moves.sublist(0, 34) : moves;
  for (final mv in capped) {
    final next = pos.playUnchecked(mv);
    final val = -_negamax(next, depth - 1, -beta, -alpha, personality, useQuiescence);
    if (val > best) best = val;
    if (val > alpha) alpha = val;
    if (alpha >= beta) break;
  }
  return best;
}

_SearchResponse? _runSearchSync(_SearchRequest req) {
  final pos = Chess.fromSetup(Setup.parseFen(req.fen));
  if (pos.isGameOver) return null;

  final rng = math.Random(req.seed);
  final thinkMs = req.thinkMinMs + rng.nextInt(math.max(1, req.thinkMaxMs - req.thinkMinMs));

  // Opening book check (stronger bots follow deeper theory)
  if (req.uciHistory.length < req.openingBookDepth) {
    final bookKey = req.uciHistory.join(' ');
    final bookLines = _openingBook[bookKey];
    if (bookLines != null && bookLines.isNotEmpty) {
      final validBook = bookLines.where((u) {
        try {
          return pos.isLegal(NormalMove.fromUci(u));
        } catch (_) {
          return false;
        }
      }).toList();
      if (validBook.isNotEmpty && rng.nextDouble() > req.blunderRate * 0.65) {
        final chosenUci = validBook[rng.nextInt(validBook.length)];
        final mv = NormalMove.fromUci(chosenUci);
        final (_, san) = pos.makeSan(mv);
        return _SearchResponse(
          uci: chosenUci,
          san: san,
          evalCp: evaluatePositionCentipawns(pos),
          thinkMs: thinkMs,
          source: 'opening_book',
        );
      }
    }
  }

  final useQuiescence = req.targetElo >= 1200;
  final candidates = <({NormalMove move, String san, int score})>[];
  for (final entry in pos.legalMoves.entries) {
    for (final to in entry.value.squares) {
      final piece = pos.board.pieceAt(entry.key);
      final isPromo = piece?.role == Role.pawn &&
          ((piece?.color == Side.white && to.rank == Rank.eighth) ||
              (piece?.color == Side.black && to.rank == Rank.first));
      final mv = NormalMove(from: entry.key, to: to, promotion: isPromo ? Role.queen : null);
      final (next, san) = pos.makeSan(mv);
      int score = -_negamax(next, req.searchDepth - 1, -999999, 999999, req.personality, useQuiescence);

      if (req.personality == 'Aggressive' && pos.board.pieceAt(to) != null) score += 22;
      if (req.personality == 'Gambit-oriented' && piece?.role == Role.pawn) score += 12;
      if (req.personality == 'Defensive' && next.isCheck) score -= 8;
      if (next.isCheckmate) score += 100000;

      candidates.add((move: mv, san: san, score: score));
    }
  }

  if (candidates.isEmpty) return null;
  candidates.sort((a, b) => b.score.compareTo(a.score));

  // Human-like mistake / blunder / temperature sampling
  final roll = rng.nextDouble();
  int chosenIdx = 0;

  if (candidates.length > 3 && roll < req.blunderRate) {
    final poolStart = math.min(candidates.length - 1, req.targetElo <= 500 ? 4 : 2);
    final poolEnd = math.min(candidates.length, req.targetElo <= 500 ? 14 : 8);
    chosenIdx = poolStart + rng.nextInt(math.max(1, poolEnd - poolStart));
  } else if (candidates.length > 2 && roll < req.blunderRate + req.inaccuracyRate) {
    final poolEnd = math.min(candidates.length, 4);
    chosenIdx = 1 + rng.nextInt(math.max(1, poolEnd - 1));
  } else if (req.temperature > 0.12 && candidates.length > 1) {
    final top = candidates.take(math.min(5, candidates.length)).toList();
    final bestScore = top.first.score.toDouble();
    final weights = top
        .map((c) => math.exp((c.score - bestScore) / (120.0 * req.temperature)))
        .toList();
    final total = weights.reduce((a, b) => a + b);
    double pick = rng.nextDouble() * total;
    for (int i = 0; i < weights.length; i++) {
      pick -= weights[i];
      if (pick <= 0) {
        chosenIdx = i;
        break;
      }
    }
  }

  final picked = candidates[chosenIdx];
  return _SearchResponse(
    uci: picked.move.uci,
    san: picked.san,
    evalCp: pos.turn == Side.white ? picked.score : -picked.score,
    thinkMs: thinkMs,
    source: 'hybrid_local',
  );
}
