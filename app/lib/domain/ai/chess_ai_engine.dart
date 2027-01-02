import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart';
import 'package:multistockfish/multistockfish.dart';
import '../chess/chess_game_controller.dart';
import '../models/bot_model.dart';
import '../models/local_bot_roster.dart';
import 'gm_repertoire.dart';
import 'bot_think_policy.dart';
import 'starter_opening.dart';

class EngineMoveSuggestion {
  final String uci;
  final String san;
  final int evalCentipawns;
  final int simulatedThinkMs;
  final String source; // 'opening_book' | 'hybrid_local' | 'stockfish_light' | 'maia_onnx'

  const EngineMoveSuggestion({
    required this.uci,
    required this.san,
    required this.evalCentipawns,
    required this.simulatedThinkMs,
    required this.source,
  });
}

/// Abstract modular AI interface allowing seamless hot-swap between
/// the pure-Dart Isolate engine, Stockfish Light, and Maia ONNX weights.
abstract class ChessAiEngine {
  String get engineName;
  bool get isAvailable;
  Future<EngineMoveSuggestion?> chooseMove({
    required String fen,
    required List<String> uciHistory,
    required BotEntry bot,
    String? initialFen,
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
    String? initialFen,
    int? depthCapOverride,
  }) async {
    return null;
  }
}

/// One parsed UCI `info` MultiPV line returned by Stockfish with real reported stats.
class StockfishPvLine {
  final int multipv;
  final int scoreCp; // side-to-move perspective
  final bool isMate;
  final bool isBound;
  final int? mateIn;
  final int? depth;
  final int? selDepth;
  final int? nodes;
  final int? timeMs;
  final ({int white, int draw, int black})? wdlPermille;
  final List<String> pvUci;

  const StockfishPvLine({
    required this.multipv,
    required this.scoreCp,
    this.isMate = false,
    this.isBound = false,
    this.mateIn,
    this.depth,
    this.selDepth,
    this.nodes,
    this.timeMs,
    this.wdlPermille,
    this.pvUci = const [],
  });
}

class StockfishSearchResult {
  final String bestMoveUci;
  final List<StockfishPvLine> lines;
  /// Exact completed lines by depth retained for comparable searchmoves review.
  final List<StockfishPvLine> exactLines;

  const StockfishSearchResult({
    required this.bestMoveUci,
    required this.lines,
    this.exactLines = const [],
  });
}

/// Minimal session interface wrapping a live Stockfish UCI engine for testability.
abstract interface class StockfishSessionRunner {
  Stream<String> get stdout;
  bool get isReady;
  void send(String command);
  Future<void> dispose();
}

class _MultistockfishLightRunner implements StockfishSessionRunner {
  final Stockfish _stockfish;
  _MultistockfishLightRunner(this._stockfish);

  @override
  Stream<String> get stdout => _stockfish.stdout;

  @override
  bool get isReady => _stockfish.state.value == StockfishState.ready;

  @override
  void send(String command) {
    _stockfish.stdin = command;
  }

  @override
  Future<void> dispose() => _stockfish.dispose();
}

/// Process-wide singleton managing ONE `StockfishFlavor.light` instance and
/// serializing all bot and game-review requests through a FIFO queue.
class SharedStockfishService {
  static final SharedStockfishService instance = SharedStockfishService();

  static const int mateScoreSentinelCp = 100000;

  final Future<StockfishSessionRunner> Function()? _runnerFactory;
  StockfishSessionRunner? _engine;
  bool _initFailed = false;
  Future<void> _queueTail = Future<void>.value();
  int _createCount = 0;

  SharedStockfishService({
    this._runnerFactory,
  });

  @visibleForTesting
  int get createCount => _createCount;

  @visibleForTesting
  bool get hasLiveEngine => _engine != null;

  @visibleForTesting
  void resetFailureFlag() {
    _initFailed = false;
  }

  Future<StockfishSessionRunner?> _ensureStarted() async {
    final live = _engine;
    if (live != null && live.isReady) return live;
    if (live != null) {
      await _disposeEngine();
    }
    if (_initFailed) return null;
    try {
      _createCount++;
      final runner = _runnerFactory != null
          ? await _runnerFactory()
          : _MultistockfishLightRunner(
              await Stockfish.create(flavor: StockfishFlavor.light),
            );
      _engine = runner;
      return runner;
    } catch (e) {
      _initFailed = true;
      debugPrint('[Stockfish] Failed to initialize StockfishFlavor.light: $e');
      return null;
    }
  }

  Future<void> _disposeEngine() async {
    final current = _engine;
    _engine = null;
    if (current != null) {
      try {
        await current.dispose();
      } catch (e) {
        debugPrint('[Stockfish] Error disposing engine: $e');
      }
    }
  }

  Future<void> dispose() {
    final next = _queueTail.then((_) async {
      await _disposeEngine();
      _initFailed = false;
    });
    _queueTail = next;
    return next;
  }

  /// Runs one exclusive UCI operation on the shared singleton engine.
  /// Returns `null` if Stockfish is unavailable or fails (logging the error).
  Future<T?> runExclusive<T>(
    Future<T?> Function(StockfishSessionRunner engine) action,
  ) {
    final completer = Completer<T?>();
    _queueTail = _queueTail.then((_) async {
      try {
        final engine = await _ensureStarted();
        if (engine == null) {
          completer.complete(null);
          return;
        }
        final value = await action(engine);
        completer.complete(value);
      } catch (e) {
        debugPrint('[Stockfish] Search error; resetting engine and falling back: $e');
        await _disposeEngine();
        completer.complete(null);
      }
    });
    return completer.future;
  }

  /// Sends UCI options, waits for `readyok`, sends `positionCmd` + `goCmd`,
  /// collects MultiPV `info` lines, and finishes on `bestmove`.
  Future<StockfishSearchResult?> searchUci({
    required List<String> setOptions,
    required String positionCommand,
    required String goCommand,
    Duration timeout = const Duration(seconds: 15),
    bool Function()? isCancelled,
    bool preserveHashOnCancel = false,
  }) {
    if (isCancelled?.call() == true) return Future.value(null);
    return runExclusive<StockfishSearchResult>((engine) async {
      if (isCancelled?.call() == true) return null;
      for (final opt in setOptions) {
        if (opt == 'uci') continue;
        engine.send(opt);
      }

      await _sendAndWaitLine(
        engine,
        command: 'isready',
        match: (line) => line.trim() == 'readyok',
        timeout: const Duration(seconds: 5),
      );

      if (isCancelled?.call() == true) return null;
      final bestCompleter = Completer<String?>();
      final linesByPv = <int, StockfishPvLine>{};
      final exactByDepth = <(int, int), StockfishPvLine>{};
      final sub = engine.stdout.listen((raw) {
        final line = raw.trim();
        if (line.startsWith('info ')) {
          final parsed = parseInfoLine(line);
          if (parsed != null && !parsed.isBound) {
            linesByPv[parsed.multipv] = parsed;
            if ((parsed.depth ?? 0) > 0 && parsed.pvUci.isNotEmpty) {
              exactByDepth[(parsed.depth!, parsed.multipv)] = parsed;
            }
          }
        } else if (line.startsWith('bestmove')) {
          final mv = StockfishUciAdapter.parseBestMove(line);
          if (!bestCompleter.isCompleted) bestCompleter.complete(mv);
        }
      });

      Timer? cancellationPoll;
      try {
        if (isCancelled?.call() == true) return null;
        if (isCancelled != null) {
          cancellationPoll = Timer.periodic(const Duration(milliseconds: 50), (timer) {
            if (!isCancelled()) return;
            timer.cancel();
            try { engine.send('stop'); } catch (_) {}
            if (preserveHashOnCancel) {
              // Wait for the UCI bestmove after stop before releasing the queue.
              // If the engine does not acknowledge stop, the search timeout
              // invalidates it rather than letting stale output leak.
              return;
            }
            if (!bestCompleter.isCompleted) bestCompleter.complete(null);
          });
        }
        engine.send(positionCommand);
        engine.send(goCommand);
        final best = await bestCompleter.future.timeout(timeout);
        if (isCancelled?.call() == true) {
          // Acknowledged stop has drained bestmove. Other cancelled searches
          // are disposed so late output cannot complete a new request.
          if (!preserveHashOnCancel) await _disposeEngine();
          return null;
        }
        if (best == null || best.isEmpty) return null;
        final sorted = linesByPv.values.toList()
          ..sort((a, b) => a.multipv.compareTo(b.multipv));
        return StockfishSearchResult(bestMoveUci: best, lines: sorted,
            exactLines: List.unmodifiable(exactByDepth.values));
      } on TimeoutException {
        try {
          engine.send('stop');
        } catch (_) {}
        // Invalidate the runner before releasing the FIFO lock. A late
        // bestmove/info from this timed-out search must not complete the next.
        debugPrint('[Stockfish] Timed out waiting for bestmove ($goCommand)');
        await _disposeEngine();
        return null;
      } finally {
        cancellationPoll?.cancel();
        await sub.cancel();
      }
    });
  }

  static Future<void> _sendAndWaitLine(
    StockfishSessionRunner engine, {
    required String command,
    required bool Function(String line) match,
    required Duration timeout,
  }) async {
    final completer = Completer<void>();
    final sub = engine.stdout.listen((line) {
      if (!completer.isCompleted && match(line)) completer.complete();
    });
    try {
      engine.send(command);
      await completer.future.timeout(timeout);
    } finally {
      await sub.cancel();
    }
  }

  static StockfishPvLine? parseInfoLine(String line) {
    final cpMatch = RegExp(r'\bscore\s+cp\s+(-?\d+)').firstMatch(line);
    final mateMatch = RegExp(r'\bscore\s+mate\s+(-?\d+)').firstMatch(line);
    if (cpMatch == null && mateMatch == null) return null;

    final pvIdxMatch = RegExp(r'\bmultipv\s+(\d+)').firstMatch(line);
    final multipv = pvIdxMatch != null ? (int.tryParse(pvIdxMatch.group(1)!) ?? 1) : 1;

    final bool isMate = mateMatch != null;
    final int? mateIn = isMate ? int.tryParse(mateMatch.group(1)!) : null;
    final int scoreCp;
    if (isMate && mateIn != null) {
      scoreCp = mateIn >= 0 ? mateScoreSentinelCp : -mateScoreSentinelCp;
    } else {
      scoreCp = int.tryParse(cpMatch!.group(1)!) ?? 0;
    }

    final pvMatch = RegExp(r'\bpv\s+(.+)$').firstMatch(line);
    final pvUci = pvMatch == null
        ? const <String>[]
        : pvMatch
            .group(1)!
            .trim()
            .split(RegExp(r'\s+'))
            .where((t) => RegExp(r'^[a-h][1-8][a-h][1-8][qrbn]?$').hasMatch(t))
            .toList(growable: false);

    final depthMatch = RegExp(r'\bdepth\s+(\d+)').firstMatch(line);
    final selDepthMatch = RegExp(r'\bseldepth\s+(\d+)').firstMatch(line);
    final nodesMatch = RegExp(r'\bnodes\s+(\d+)').firstMatch(line);
    final timeMatch = RegExp(r'\btime\s+(\d+)').firstMatch(line);
    final wdlMatch = RegExp(r'\bwdl\s+(\d+)\s+(\d+)\s+(\d+)').firstMatch(line);
    final wdlPermille = wdlMatch != null
        ? (
            white: int.tryParse(wdlMatch.group(1)!) ?? 0,
            draw: int.tryParse(wdlMatch.group(2)!) ?? 0,
            black: int.tryParse(wdlMatch.group(3)!) ?? 0,
          )
        : null;

    return StockfishPvLine(
      multipv: multipv,
      scoreCp: scoreCp,
      isMate: isMate,
      isBound: RegExp(r'\b(?:lowerbound|upperbound)\b').hasMatch(line),
      mateIn: mateIn,
      depth: depthMatch != null ? int.tryParse(depthMatch.group(1)!) : null,
      selDepth: selDepthMatch != null ? int.tryParse(selDepthMatch.group(1)!) : null,
      nodes: nodesMatch != null ? int.tryParse(nodesMatch.group(1)!) : null,
      timeMs: timeMatch != null ? int.tryParse(timeMatch.group(1)!) : null,
      wdlPermille: wdlPermille,
      pvUci: pvUci,
    );
  }
}

/// Real Stockfish Light UCI adapter powered by `SharedStockfishService` (GPL-3.0).
/// Local GM bots use a modest 50-point boost over their displayed band.
/// Other bots retain their handicap; only the final boss is unrestricted.
/// Style is a tie-breaker among near-best legal engine lines, never a substitute
/// for tactical evaluation. Mate and uncertain/bounded lines retain engine best.
String selectGmStyleMove(Position pos, StockfishSearchResult result, String style, {String? preferredUci}) {
  final lines = result.lines.where((l) => !l.isBound && !l.isMate && l.pvUci.isNotEmpty).toList();
  if (lines.isEmpty || result.lines.any((l) => l.isMate)) return result.bestMoveUci;
  final best = lines.where((l) => l.multipv == 1 && l.pvUci.first == result.bestMoveUci).firstOrNull;
  if (best == null) return result.bestMoveUci;
  var choice = result.bestMoveUci;
  double bestScore = best.scoreCp.toDouble();
  final material = Square.values.where((sq) {
    final p = pos.board.pieceAt(sq);
    return p != null && p.role != Role.pawn && p.role != Role.king;
  }).length;
  for (final line in lines) {
    // Never trade a meaningful evaluation loss for personality or a book move.
    if (line.depth != best.depth || best.scoreCp - line.scoreCp > 5) continue;
    try {
      final raw = NormalMove.fromUci(line.pvUci.first);
      final move = pos.normalizeMove(raw);
      if (move is! NormalMove || !pos.isLegal(move)) continue;
      final (next, san) = pos.makeSan(move);
      final piece = pos.board.pieceAt(move.from);
      double bonus = line.pvUci.first == preferredUci ? 6 : 0;
      if (style == 'Tactical' || style == 'Aggressive' || style == 'Gambit-oriented') {
        if (san.contains('+') || san.contains('#')) bonus += 5;
        if (san.contains('x')) bonus += 4;
      }
      if (style == 'Defensive' && san.startsWith('O-O')) bonus += 5;
      if (style == 'Positional' && (piece?.role == Role.knight || piece?.role == Role.bishop) &&
          const {'c3','d4','e4','f3','c6','d5','e5','f6'}.contains(move.to.name)) {
        bonus += 3;
      }
      if (style == 'Endgame specialist' && material <= 4 && piece?.role == Role.pawn) {
        final advance = (move.to.rank.value - move.from.rank.value) * (pos.turn == Side.white ? 1 : -1);
        if (advance > 0) bonus += 4;
      }
      if (material <= 4 && piece?.role == Role.king) {
        final king = next.board.kingOf(pos.turn);
        if (king != null) {
          final file = king.file.value, rank = king.rank.value;
          bonus += (7 - ((file - 3.5).abs() + (rank - 3.5).abs())).toDouble() * 2;
        }
      }
      final score = line.scoreCp + bonus;
      if (score > bestScore) { bestScore = score; choice = line.pvUci.first; }
    } catch (_) { /* Never return an invalid engine line. */ }
  }
  return choice;
}

class StockfishUciAdapter implements ChessAiEngine {
  static const int minStockfishElo = 1320;
  static const int topBotElo = 3200;

  final SharedStockfishService service;

  StockfishUciAdapter({SharedStockfishService? service})
      : service = service ?? SharedStockfishService.instance;

  @override
  String get engineName => 'Stockfish Light (multistockfish)';

  @override
  bool get isAvailable => true;

  /// Generates exact UCI configuration commands for a bot's official target ELO.
  /// GM bots explicitly reset the shared engine's skill and strength limits.
  static List<String> buildUciCommands({
    required String fen,
    required List<String> uciHistory,
    required BotEntry bot,
    String? initialFen,
    int? gmMoveTimeMs,
    int? moveTimeMs,
    int gmMultiPv = 2,
  }) {
    final profile = bot.engineProfile;
    final isGm = localBotForId(bot.id)?.isGrandmaster == true;
    final isTopBot = bot.targetElo >= topBotElo;
    final cmds = <String>[
      'uci',
      'setoption name Threads value ${isGm ? 2 : 1}',
      'setoption name Hash value ${isGm ? 64 : 32}',
      'setoption name MultiPV value ${isGm ? gmMultiPv.clamp(1, 3) : 1}',
    ];
    if (isGm) {
      cmds.add('setoption name Skill Level value 20');
      cmds.add('setoption name UCI_LimitStrength value true');
      final target = (((bot.targetElo ~/ 50) * 50) + 50).clamp(1320, 3190);
      cmds.add('setoption name UCI_Elo value $target');
    } else if (isTopBot) {
      cmds.add('setoption name UCI_LimitStrength value false');
    } else {
      final local = localBotForId(bot.id);
      final target = local == null ? bot.targetElo : (bot.targetElo ~/ 50) * 50;
      final clampedElo = target.clamp(1320, 3190);
      cmds.add('setoption name UCI_LimitStrength value true');
      cmds.add('setoption name UCI_Elo value $clampedElo');
    }

    final startFen = (initialFen != null && initialFen.trim().isNotEmpty)
        ? initialFen.trim()
        : Chess.initial.fen;
    if (uciHistory.isEmpty) {
      cmds.add('position fen $fen');
    } else {
      cmds.add('position fen $startFen moves ${uciHistory.join(' ')}');
    }

    if (isGm) {
      cmds.add('go movetime ${(moveTimeMs ?? gmMoveTimeMs ?? 3000).clamp(1, 5000)}');
    } else if (isTopBot) {
      cmds.add('go movetime ${moveTimeMs ?? 1000}');
    } else {
      cmds.add('go movetime ${(moveTimeMs ?? profile.movetimeMs).clamp(1, 5000)}');
    }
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
    String? initialFen,
    int? depthCapOverride,
    int? gmMoveTimeMs,
    int? moveTimeMs,
    int gmMultiPv = 2,
    String? preferredUci,
  }) async {
    final cmds = buildUciCommands(
      fen: fen,
      uciHistory: uciHistory,
      bot: bot,
      initialFen: initialFen,
      gmMoveTimeMs: gmMoveTimeMs,
      moveTimeMs: moveTimeMs,
      gmMultiPv: gmMultiPv,
    );
    final positionCmd = cmds.firstWhere((c) => c.startsWith('position '));
    final goCmd = cmds.firstWhere((c) => c.startsWith('go '));
    final setOpts = cmds.where((c) => c.startsWith('setoption ')).toList(growable: false);

    final res = await service.searchUci(
      setOptions: setOpts,
      positionCommand: positionCmd,
      goCommand: goCmd,
    );
    if (res == null) return null;

    final pos = Chess.fromSetup(Setup.parseFen(fen));
    final local = localBotForId(bot.id);
    final chosen = local?.isGrandmaster == true
        ? selectGmStyleMove(pos, res, local!.style, preferredUci: preferredUci)
        : res.bestMoveUci;
    final raw = NormalMove.fromUci(chosen);
    final normalized = pos.normalizeMove(raw);
    if (normalized is! NormalMove || !pos.isLegal(normalized)) {
      debugPrint('[Stockfish] Returned illegal move "${res.bestMoveUci}" for $fen; falling back.');
      return null;
    }
    final (_, san) = pos.makeSan(normalized);
    final stdUci = ChessGameController.toStandardUci(pos, normalized);
    final sideScore = res.lines.isNotEmpty ? res.lines.first.scoreCp : 0;
    final whiteEval = pos.turn == Side.white ? sideScore : -sideScore;

    final profile = bot.engineProfile;
    final rng = math.Random(fen.hashCode ^ uciHistory.length ^ bot.targetElo);
    final thinkMs = profile.thinkTimeMinMs +
        rng.nextInt(math.max(1, profile.thinkTimeMaxMs - profile.thinkTimeMinMs));

    return EngineMoveSuggestion(
      uci: stdUci,
      san: san,
      evalCentipawns: whiteEval,
      simulatedThinkMs: thinkMs,
      source: 'stockfish_light',
    );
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
    String? initialFen,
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

    final local = localBotForId(bot.id);
    final policy = local == null ? null : offlineBotThinkPlan(
      rating: bot.targetElo, initialSeconds: 0, incrementSeconds: 0,
      grandmaster: local.isGrandmaster);
    final payload = _SearchRequest(
      fen: fen,
      uciHistory: uciHistory,
      targetElo: policy?.ratingBand ?? bot.targetElo,
      personality: bot.personality,
      searchDepth: effectiveDepth,
      blunderRate: policy == null ? profile.blunderRate : policy.mistakeChance * .6,
      inaccuracyRate: policy == null ? profile.inaccuracyRate : policy.mistakeChance * .4,
      temperature: profile.topMoveTemperature,
      thinkMinMs: profile.thinkTimeMinMs,
      thinkMaxMs: profile.thinkTimeMaxMs,
      openingBookDepth: profile.openingBookDepth,
      timeBudgetMs: effectiveDepth >= 3 ? (bot.targetElo < 1600 ? 150 : 400) : null,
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

Future<String?> _starterSafetyMove(String fen) => Isolate.run(() {
  final result = runBudgetedRootSearch(fen: fen, searchDepth: 2, useQuiescence: false);
  return result == null || result.candidates.isEmpty ? null : result.candidates.first.uci;
});

/// Orchestrates Stockfish Light (>= 1320 Elo) -> Maia -> Hybrid Local Isolate fallback cleanly.
class HybridChessAiOrchestrator {
  final MaiaHumanPolicyAdapter maiaAdapter;
  final StockfishUciAdapter? _stockfishAdapter;
  final HybridLocalChessEngine localFallback;

  const HybridChessAiOrchestrator({
    this.maiaAdapter = const MaiaHumanPolicyAdapter(),
    this._stockfishAdapter,
    this.localFallback = const HybridLocalChessEngine(),
  });

  StockfishUciAdapter get stockfishAdapter => _stockfishAdapter ?? StockfishUciAdapter();

  Future<EngineMoveSuggestion?> pickMove({
    required String fen,
    required List<String> uciHistory,
    required BotEntry bot,
    String? initialFen,
    int? depthCapOverride,
    List<String>? sanHistory,
    bool simulateHumanDelay = true,
    TimeControlPreset? timeControl,
    int humanThinkMs = 0,
    int? remainingClockMs,
  }) async {
    final thinking = Stopwatch()..start();
    EngineMoveSuggestion? suggestion;
    final local = localBotForId(bot.id);
    final isGm = local?.isGrandmaster == true;
    final plan = local != null && timeControl != null
        ? offlineBotThinkPlan(rating: bot.targetElo,
            initialSeconds: timeControl.initialSeconds, incrementSeconds: timeControl.incrementSeconds,
            remainingMs: remainingClockMs, humanThinkMs: humanThinkMs, grandmaster: isGm,
            roll: math.Random(fen.hashCode ^ uciHistory.length ^ bot.targetElo).nextDouble())
        : null;
    // Do not apply the weak-bot mistake sampler until five full moves.
    // If a player leaves the curated lines, use a deterministic two-ply
    // tactical search rather than forcing an unrelated book continuation.
    if (StarterOpening.applies(bot.targetElo, isGm, uciHistory.length) &&
        (initialFen == null || initialFen == Chess.initial.fen)) {
      final bookUci = await StarterOpening.choose(fen, bot.id);
      final position = Chess.fromSetup(Setup.parseFen(fen));
      String? uci = bookUci;
      if (uci == null) {
        uci = await _starterSafetyMove(fen);
      }
      if (uci != null) {
        try {
          final move = position.normalizeMove(NormalMove.fromUci(uci));
          if (move is NormalMove && position.isLegal(move)) {
            final (_, san) = position.makeSan(move);
            suggestion = EngineMoveSuggestion(uci: uci, san: san, evalCentipawns: 0,
              simulatedThinkMs: 650, source: bookUci == null ? 'starter_safety_search' : 'opening_book');
          }
        } catch (_) {}
      }
    }
    if (isGm && sanHistory != null && initialFen != null) {
      final book = await GmRepertoire.choose(profile: local!, fen: fen,
          initialFen: initialFen, sanHistory: sanHistory);
      if (book != null) {
        suggestion = EngineMoveSuggestion(uci: book.uci, san: book.san,
            evalCentipawns: 0, simulatedThinkMs: 600, source: 'gm_opening_book');
      }
    }

    if (suggestion == null && (isGm || bot.targetElo >= StockfishUciAdapter.minStockfishElo)) {
      suggestion = await stockfishAdapter.chooseMove(
        fen: fen,
        uciHistory: uciHistory,
        bot: bot,
        initialFen: initialFen,
        depthCapOverride: depthCapOverride,
        gmMoveTimeMs: remainingClockMs == null ? 3000 : (remainingClockMs - 150).clamp(50, 3000).toInt(),
        moveTimeMs: plan?.searchMs,
        gmMultiPv: plan?.multiPv ?? 2,
      );
      // Never silently substitute a shallow, deliberately weak fallback for a GM.
      if (isGm && suggestion == null) return null;
      if (suggestion == null) {
        debugPrint(
          '[AI] Stockfish unavailable for ${bot.kingName} (${bot.targetElo}); falling back to HybridLocalChessEngine.',
        );
      }
    }

    if (suggestion == null && bot.engineProfile.maiaTargetRating != null && maiaAdapter.isAvailable) {
      suggestion = await maiaAdapter.chooseMove(
        fen: fen,
        uciHistory: uciHistory,
        bot: bot,
        initialFen: initialFen,
        depthCapOverride: depthCapOverride,
      );
    }

    suggestion ??= await localFallback.chooseMove(
      fen: fen,
      uciHistory: uciHistory,
      bot: bot,
      initialFen: initialFen,
      depthCapOverride: depthCapOverride,
    );

    if (suggestion != null && simulateHumanDelay) {
      final desiredTotal = plan?.thinkMs ?? suggestion.simulatedThinkMs.clamp(650, 3500);
      final elapsed = thinking.elapsedMilliseconds;
      final clockBudget = remainingClockMs == null ? desiredTotal :
          math.max(0, math.min(desiredTotal, remainingClockMs - 150));
      final delayMs = math.max(0, clockBudget - elapsed);
      if (delayMs > 0) await Future<void>.delayed(Duration(milliseconds: delayMs));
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
  final int? timeBudgetMs;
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
    this.timeBudgetMs,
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

/// Returns true if `uci` from `uciHistory` is part of the built-in opening book.
bool isOpeningBookMove(List<String> uciHistory, String uci) {
  final bookLines = _openingBook[uciHistory.join(' ')];
  if (bookLines == null) return false;
  return bookLines.contains(uci.trim().toLowerCase());
}

bool _isCaptureMove(Position pos, NormalMove mv) {
  final mover = pos.board.pieceAt(mv.from);
  if (mover == null) return false;
  final target = pos.board.pieceAt(mv.to);
  if (target != null && target.color != mover.color) return true;
  if (mover.role == Role.pawn && mv.from.file != mv.to.file && target == null) return true; // en passant
  return false; // friendly rook on castling square is NEVER a capture
}

int _capturedPieceValue(Position pos, NormalMove mv) {
  final mover = pos.board.pieceAt(mv.from);
  if (mover == null) return 0;
  final target = pos.board.pieceAt(mv.to);
  if (target != null && target.color != mover.color) {
    return _pieceValues[target.role] ?? 0;
  }
  if (mover.role == Role.pawn && mv.from.file != mv.to.file && target == null) {
    return _pieceValues[Role.pawn] ?? 100;
  }
  return 0;
}

List<NormalMove> _expandLegalMoves(Position pos) {
  final moves = <NormalMove>[];
  for (final entry in pos.legalMoves.entries) {
    final from = entry.key;
    final piece = pos.board.pieceAt(from);
    for (final to in entry.value.squares) {
      final isPromo = piece?.role == Role.pawn &&
          ((piece?.color == Side.white && to.rank == Rank.eighth) ||
              (piece?.color == Side.black && to.rank == Rank.first));
      if (isPromo) {
        for (final promo in const [Role.queen, Role.rook, Role.bishop, Role.knight]) {
          moves.add(NormalMove(from: from, to: to, promotion: promo));
        }
      } else {
        moves.add(NormalMove(from: from, to: to));
      }
    }
  }
  return moves;
}

/// Evaluates EVERY legal move at fixed depth 3 + quiescence with zero blunder temperature.
/// Scores are from the side-to-move's perspective (checkmate = +30000).
/// Returned UCIs use standard castling (`e1g1`/`e1c1`/`e8g8`/`e8c8`), never king-onto-rook.
List<({String uci, String san, int scoreCp})> analyzePositionRootDepth3(
  String fen, {
  String personality = 'Balanced',
}) {
  final pos = Chess.fromSetup(Setup.parseFen(fen));
  if (pos.isGameOver) return const [];
  final moves = _expandLegalMoves(pos);
  final out = <({String uci, String san, int scoreCp})>[];
  for (final mv in moves) {
    final stdUci = ChessGameController.toStandardUci(pos, mv);
    final (next, san) = pos.makeSan(mv);
    final score = next.isCheckmate
        ? 30000
        : -_negamax(next, 2, -999999, 999999, personality, true);
    out.add((uci: stdUci, san: san, scoreCp: score));
  }
  out.sort((a, b) => b.scoreCp.compareTo(a.scoreCp));
  return out;
}

/// Evaluates a position at fixed depth 3 + quiescence off the UI isolate.
/// Returns centipawns from the side-to-move's perspective.
Future<int> evaluatePositionDepth3Async(
  String fen, {
  String personality = 'Balanced',
}) {
  return Isolate.run(() {
    final best = analyzePositionRootDepth3(fen, personality: personality);
    if (best.isEmpty) {
      final pos = Chess.fromSetup(Setup.parseFen(fen));
      final whiteEval = evaluatePositionCentipawns(pos, personality: personality);
      return pos.turn == Side.white ? whiteEval : -whiteEval;
    }
    return best.first.scoreCp;
  });
}

int _quiesceCaptures(Position pos, int alpha, int beta, String personality, int plyLeft) {
  final standPat = (pos.turn == Side.white ? 1 : -1) *
      evaluatePositionCentipawns(pos, personality: personality);
  if (plyLeft == 0 || pos.isGameOver) return standPat;
  if (standPat >= beta) return beta;
  if (standPat > alpha) alpha = standPat;

  final tactical = <NormalMove>[];
  for (final mv in _expandLegalMoves(pos)) {
    if (_isCaptureMove(pos, mv) || mv.promotion != null) {
      tactical.add(mv);
    }
  }
  tactical.sort((a, b) {
    final scoreA = _capturedPieceValue(pos, a) + (a.promotion != null ? (_pieceValues[a.promotion] ?? 0) : 0);
    final scoreB = _capturedPieceValue(pos, b) + (b.promotion != null ? (_pieceValues[b.promotion] ?? 0) : 0);
    return scoreB - scoreA;
  });

  for (final mv in tactical) {
    final val = -_quiesceCaptures(pos.playUnchecked(mv), -beta, -alpha, personality, plyLeft - 1);
    if (val >= beta) return beta;
    if (val > alpha) alpha = val;
  }
  return alpha;
}

bool _isCastleMove(Position pos, NormalMove mv) {
  final mover = pos.board.pieceAt(mv.from);
  if (mover == null || mover.role != Role.king) return false;
  final target = pos.board.pieceAt(mv.to);
  return (target != null && target.color == mover.color && target.role == Role.rook) ||
      (mv.from.file.value - mv.to.file.value).abs() > 1;
}

class _SearchBudget {
  final Stopwatch stopwatch = Stopwatch()..start();
  final int limitMs;
  bool expired = false;
  _SearchBudget(this.limitMs);

  bool checkExpired() {
    if (!expired && stopwatch.elapsedMilliseconds >= limitMs) {
      expired = true;
    }
    return expired;
  }
}

/// Orders legal moves without dropping ANY move:
///  0 = real captures / promotions (never castling!)
///  1 = checking moves
///  2 = castling moves
///  3 = remaining quiet moves
List<NormalMove> orderMovesForSearch(Position pos, List<NormalMove> moves) {
  final decorated = moves.map((mv) {
    final isCap = _isCaptureMove(pos, mv);
    final isPromo = mv.promotion != null;
    final isCastle = _isCastleMove(pos, mv);
    int tier;
    int sub = 0;
    if (isCap || isPromo) {
      tier = 0;
      sub = _capturedPieceValue(pos, mv) + (isPromo ? (_pieceValues[mv.promotion] ?? 0) : 0);
    } else if (isCastle) {
      tier = 2;
    } else {
      final givesCheck = pos.playUnchecked(mv).isCheck;
      tier = givesCheck ? 1 : 3;
    }
    return (mv: mv, tier: tier, sub: sub);
  }).toList();

  decorated.sort((a, b) {
    if (a.tier != b.tier) return a.tier - b.tier;
    return b.sub - a.sub;
  });
  return decorated.map((e) => e.mv).toList(growable: false);
}

class BudgetedSearchResult {
  final String uci;
  final String san;
  final int scoreCp;
  final int searchedCount;
  final int totalMoves;
  final bool budgetHit;
  final List<String> searchedUcis;
  final List<String> orderedUcis;
  final List<({String uci, String san, int score})> candidates;

  const BudgetedSearchResult({
    required this.uci,
    required this.san,
    required this.scoreCp,
    required this.searchedCount,
    required this.totalMoves,
    required this.budgetHit,
    required this.searchedUcis,
    required this.orderedUcis,
    required this.candidates,
  });
}

/// Runs root search preserving all legal moves at depth 1/2 and all 4 promotions.
/// At depth 3 with `timeBudgetMs`, orders moves `(captures, checks, castling, rest)`
/// and stops cleanly once the budget is exceeded, returning only genuinely searched moves.
BudgetedSearchResult? runBudgetedRootSearch({
  required String fen,
  required int searchDepth,
  String personality = 'Balanced',
  bool useQuiescence = true,
  int? timeBudgetMs,
}) {
  final pos = Chess.fromSetup(Setup.parseFen(fen));
  if (pos.isGameOver) return null;

  final expanded = _expandLegalMoves(pos);
  if (expanded.isEmpty) return null;

  final ordered = searchDepth >= 3 ? orderMovesForSearch(pos, expanded) : expanded;
  final orderedUcis = ordered.map((m) => ChessGameController.toStandardUci(pos, m)).toList(growable: false);
  final budget = (searchDepth >= 3 && timeBudgetMs != null) ? _SearchBudget(timeBudgetMs) : null;

  final candidates = <({String uci, String san, int score})>[];
  final searchedUcis = <String>[];
  bool budgetHit = false;

  for (int i = 0; i < ordered.length; i++) {
    if (budget != null && i > 0 && budget.checkExpired()) {
      budgetHit = true;
      break;
    }

    final mv = ordered[i];
    final piece = pos.board.pieceAt(mv.from);
    final stdUci = ChessGameController.toStandardUci(pos, mv);
    final (next, san) = pos.makeSan(mv);

    int score;
    if (next.isCheckmate) {
      score = 100000;
    } else {
      score = -_negamax(next, searchDepth - 1, -999999, 999999, personality, useQuiescence, budget: budget);
      if (budget != null && budget.expired) {
        budgetHit = true;
        if (i == 0) {
          // Ensure at least the first ordered move gets a completed shallow eval.
          final whiteEval = evaluatePositionCentipawns(next, personality: personality);
          score = pos.turn == Side.white ? whiteEval : -whiteEval;
        } else {
          break;
        }
      }
    }

    if (personality == 'Aggressive' && _isCaptureMove(pos, mv)) score += 22;
    if (personality == 'Gambit-oriented' && piece?.role == Role.pawn) score += 12;
    if (personality == 'Defensive' && next.isCheck) score -= 8;

    candidates.add((uci: stdUci, san: san, score: score));
    searchedUcis.add(stdUci);
    if (budgetHit) break;
  }

  candidates.sort((a, b) => b.score.compareTo(a.score));
  final best = candidates.first;
  return BudgetedSearchResult(
    uci: best.uci,
    san: best.san,
    scoreCp: best.score,
    searchedCount: candidates.length,
    totalMoves: ordered.length,
    budgetHit: budgetHit,
    searchedUcis: searchedUcis,
    orderedUcis: orderedUcis,
    candidates: candidates,
  );
}

int _negamax(
  Position pos,
  int depth,
  int alpha,
  int beta,
  String personality,
  bool useQuiescence, {
  _SearchBudget? budget,
}) {
  if (budget != null && budget.checkExpired()) {
    return (pos.turn == Side.white ? 1 : -1) *
        evaluatePositionCentipawns(pos, personality: personality);
  }
  if (pos.isGameOver) {
    final raw = evaluatePositionCentipawns(pos, personality: personality);
    return pos.turn == Side.white ? raw : -raw;
  }
  if (depth == 0) {
    return useQuiescence
        ? _quiesceCaptures(pos, alpha, beta, personality, 2)
        : (pos.turn == Side.white ? 1 : -1) * evaluatePositionCentipawns(pos, personality: personality);
  }

  int best = -999999;
  final rawMoves = _expandLegalMoves(pos);
  final moves = depth >= 2
      ? orderMovesForSearch(pos, rawMoves)
      : (rawMoves
        ..sort((a, b) {
          final valA = _capturedPieceValue(pos, a) + (a.promotion != null ? (_pieceValues[a.promotion] ?? 0) : 0);
          final valB = _capturedPieceValue(pos, b) + (b.promotion != null ? (_pieceValues[b.promotion] ?? 0) : 0);
          return valB - valA;
        }));

  for (final mv in moves) {
    if (budget != null && budget.checkExpired()) break;
    final next = pos.playUnchecked(mv);
    final val = -_negamax(next, depth - 1, -beta, -alpha, personality, useQuiescence, budget: budget);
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
          return pos.isLegal(pos.normalizeMove(NormalMove.fromUci(u)));
        } catch (_) {
          return false;
        }
      }).toList();
      if (validBook.isNotEmpty && rng.nextDouble() > req.blunderRate * 0.65) {
        final chosenUci = validBook[rng.nextInt(validBook.length)];
        final mv = pos.normalizeMove(NormalMove.fromUci(chosenUci)) as NormalMove;
        final (_, san) = pos.makeSan(mv);
        return _SearchResponse(
          uci: ChessGameController.toStandardUci(pos, mv),
          san: san,
          evalCp: evaluatePositionCentipawns(pos),
          thinkMs: thinkMs,
          source: 'opening_book',
        );
      }
    }
  }

  final useQuiescence = req.targetElo >= 1200;
  final searchResult = runBudgetedRootSearch(
    fen: req.fen,
    searchDepth: req.searchDepth,
    personality: req.personality,
    useQuiescence: useQuiescence,
    timeBudgetMs: req.timeBudgetMs,
  );
  if (searchResult == null || searchResult.candidates.isEmpty) return null;

  final candidates = searchResult.candidates;

  // Human-like mistake / blunder / temperature sampling over searched candidates only.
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
    uci: picked.uci,
    san: picked.san,
    evalCp: pos.turn == Side.white ? picked.score : -picked.score,
    thinkMs: thinkMs,
    source: 'hybrid_local',
  );
}
