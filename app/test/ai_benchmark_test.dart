import 'dart:async';
import 'dart:io' as io;
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/domain/ai/chess_ai_engine.dart';
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStockfishRunner implements StockfishSessionRunner {
  final _out = StreamController<String>.broadcast();
  final List<String> sent = [];
  int activeGo = 0;
  int maxConcurrentGo = 0;
  bool disposed = false;

  @override
  Stream<String> get stdout => _out.stream;

  @override
  bool get isReady => !disposed;

  @override
  void send(String command) {
    sent.add(command);
    if (command == 'isready') {
      Future.microtask(() {
        if (!_out.isClosed) _out.add('readyok');
      });
    } else if (command.startsWith('go ')) {
      activeGo++;
      if (activeGo > maxConcurrentGo) maxConcurrentGo = activeGo;
      Future<void>.delayed(const Duration(milliseconds: 20), () {
        activeGo--;
        if (!_out.isClosed) {
          _out.add('info depth 10 multipv 1 score cp 42 pv g1f3 b8c6');
          _out.add('bestmove g1f3 ponder b8c6');
        }
      });
    }
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _out.close();
  }
}

void main() {
  AppRegistryConfig loadCfg() => AppRegistryConfig.parseFromJsonStrings(
        registryJson: io.File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
        economyJson: io.File('assets/config/reward_economy.v1.json').readAsStringSync(),
        gatesJson: io.File('assets/config/progression_gates.v1.json').readAsStringSync(),
        manifestJson: io.File('assets/manifests/armies_manifest.json').readAsStringSync(),
      );

  test('StockfishUciAdapter uses UCI_Elo without Skill Level, position fen, and unlimited movetime 1000 for top bot', () {
    final cfg = loadCfg();
    final brannik = cfg.bots.firstWhere((b) => b.targetElo == 1400);
    final aetherion = cfg.bots.last; // 3200
    const customStart = 'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2';

    final midCmds = StockfishUciAdapter.buildUciCommands(
      fen: 'rnbqkbnr/pppp1ppp/8/4p3/4PP2/8/PPPP2PP/RNBQKBNR b KQkq - 0 2',
      uciHistory: const ['f2f4'],
      bot: brannik,
      initialFen: customStart,
    );
    expect(midCmds.any((c) => c.contains('Skill Level')), isFalse);
    expect(midCmds, contains('setoption name UCI_LimitStrength value true'));
    expect(midCmds, contains('setoption name UCI_Elo value 1400'));
    expect(midCmds, contains('position fen $customStart moves f2f4'));
    expect(midCmds.any((c) => c.startsWith('position startpos')), isFalse);

    final topCmds = StockfishUciAdapter.buildUciCommands(
      fen: Chess.initial.fen,
      uciHistory: const ['e2e4', 'e7e5'],
      bot: aetherion,
    );
    expect(topCmds.any((c) => c.contains('Skill Level')), isFalse);
    expect(topCmds, contains('setoption name UCI_LimitStrength value false'));
    expect(topCmds, contains('position fen ${Chess.initial.fen} moves e2e4 e7e5'));
    expect(topCmds, contains('go movetime 1000'));
    expect(StockfishUciAdapter.parseBestMove('bestmove g1f3 ponder b8c6'), 'g1f3');
    expect(StockfishUciAdapter.parseBestMove('bestmove e7e8q'), 'e7e8q');
  });

  test('SharedStockfishService keeps one engine, queues requests, and falls back when unavailable', () async {
    final cfg = loadCfg();
    final brannik = cfg.bots.firstWhere((b) => b.targetElo == 1400);
    final sahir = cfg.bots.firstWhere((b) => b.targetElo == 1300);

    final fake = _FakeStockfishRunner();
    final shared = SharedStockfishService(runnerFactory: () async => fake);
    final adapter = StockfishUciAdapter(service: shared);
    final orchestrator = HybridChessAiOrchestrator(stockfishAdapter: adapter);

    final results = await Future.wait([
      orchestrator.pickMove(
        fen: 'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2',
        uciHistory: const ['e2e4', 'e7e5'],
        bot: brannik,
        simulateHumanDelay: false,
      ),
      shared.searchUci(
        setOptions: const ['setoption name MultiPV value 2'],
        positionCommand: 'position fen ${Chess.initial.fen}',
        goCommand: 'go nodes 200000',
      ),
    ]);
    expect(shared.createCount, 1);
    expect(fake.maxConcurrentGo, 1);
    final botMove = results[0] as EngineMoveSuggestion?;
    expect(botMove?.source, 'stockfish_light');
    expect(botMove?.uci, 'g1f3');
    final reviewRes = results[1] as StockfishSearchResult?;
    expect(reviewRes?.bestMoveUci, 'g1f3');
    await shared.dispose();

    // Bots < 1320 (e.g. Sahir 1300) stay on Dart engine without calling Stockfish.
    final unusedService = SharedStockfishService(runnerFactory: () async => throw StateError('must not start'));
    final lowOrch = HybridChessAiOrchestrator(stockfishAdapter: StockfishUciAdapter(service: unusedService));
    final lowMove = await lowOrch.pickMove(
      fen: Chess.initial.fen,
      uciHistory: const [],
      bot: sahir,
      simulateHumanDelay: false,
    );
    expect(lowMove, isNotNull);
    expect(unusedService.createCount, 0);

    // Bots >= 1320 fall back cleanly to Dart engine when Stockfish initialization fails.
    final failService = SharedStockfishService(runnerFactory: () async => throw Exception('no native lib'));
    final failOrch = HybridChessAiOrchestrator(stockfishAdapter: StockfishUciAdapter(service: failService));
    final fallbackMove = await failOrch.pickMove(
      fen: Chess.initial.fen,
      uciHistory: const [],
      bot: brannik,
      simulateHumanDelay: false,
    );
    expect(fallbackMove, isNotNull);
    expect(fallbackMove!.source, isNot('stockfish_light'));
    expect(failService.createCount, 1);
  });

  test('Higher-tier bot (Aetherion) consistently outperforms novice bot (Mochi) head-to-head', () async {
    final cfg = loadCfg();
    final mochi = cfg.bots.first; // 100 ELO
    final aetherion = cfg.bots.last; // 3200 ELO
    const engine = HybridLocalChessEngine();

    int aetherionEvalAdvantage = 0;
    const games = 2;
    for (int g = 0; g < games; g++) {
      final ctrl = ChessGameController();
      for (int ply = 0; ply < 24 && !ctrl.isGameOver; ply++) {
        final isWhite = ctrl.turn == Side.white;
        final aethIsWhite = g == 0;
        final activeBot = (isWhite == aethIsWhite) ? aetherion : mochi;
        final mv = await engine.chooseMove(
          fen: ctrl.fen,
          uciHistory: ctrl.uciMoves,
          bot: activeBot,
        );
        expect(mv, isNotNull);
        expect(ctrl.playUci(mv!.uci), true);
      }
      final whiteEval = evaluatePositionCentipawns(ctrl.position);
      aetherionEvalAdvantage += (g == 0) ? whiteEval : -whiteEval;
    }

    // Assert strong tier achieved a clear positive cumulative evaluation vs 100 ELO
    expect(aetherionEvalAdvantage, greaterThan(0));
  });
}
