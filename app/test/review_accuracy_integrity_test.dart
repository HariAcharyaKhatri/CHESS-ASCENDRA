import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chess_ascendra/domain/ai/chess_ai_engine.dart';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart' show debugPrint;

class _ReviewRunner implements StockfishSessionRunner {
  final _output = StreamController<String>.broadcast();
  final List<List<String>> responses;
  int calls = 0;
  _ReviewRunner(this.responses);
  @override
  bool get isReady => !_output.isClosed;
  @override
  Stream<String> get stdout => _output.stream;
  @override
  void send(String command) {
    if (command == 'isready') {
      _output.add('readyok');
    } else if (command.startsWith('go ')) {
      for (final line in responses[calls++]) {
        _output.add(line);
      }
    }
  }
  @override
  Future<void> dispose() => _output.close();
}

class _ProcessStockfishRunner implements StockfishSessionRunner {
  final Process process;
  final Stream<String> _lines;
  _ProcessStockfishRunner(this.process)
      : _lines = process.stdout.transform(utf8.decoder).transform(const LineSplitter()).asBroadcastStream();
  @override
  bool get isReady => true;
  @override
  Stream<String> get stdout => _lines;
  @override
  void send(String command) => process.stdin.writeln(command);
  @override
  Future<void> dispose() async {
    process.stdin.writeln('quit');
    await process.exitCode.timeout(const Duration(seconds: 3), onTimeout: () {
      process.kill();
      return -1;
    });
  }
}

void main() {
  final wasm = Platform.environment['ASC_TEST_STOCKFISH_JS'];
  test('real Stockfish Lite catches Fool’s Mate rather than granting White 99%', () async {
    final process = await Process.start('node', [wasm!]);
    final runner = _ProcessStockfishRunner(process);
    final ready = runner.stdout.firstWhere((line) => line == 'uciok');
    runner.send('uci');
    await ready.timeout(const Duration(seconds: 10));
    final engine = SharedStockfishService(runnerFactory: () async => runner);
    addTearDown(engine.dispose);
    final report = await GameReviewService.analyzeGameAsync(
      initialFen: Chess.initial.fen,
      uciMoves: ['f2f3', 'e7e5', 'g2g4', 'd8h4'],
      isActiveRankedGame: false,
      stockfishService: engine,
    );
    expect(report.analysisSource, GameReviewService.stockfishSource);
    expect(report.moves, hasLength(4));
    expect(report.moves[2].moveAccuracy, lessThan(25));
    expect(report.whiteAccuracy, lessThan(70));
    expect(report.blackAccuracy, greaterThan(70));
    // Diagnostics show actual real-engine values, not a claimed user game.
    debugPrint('Stockfish fixture: W=${report.whiteAccuracy}, B=${report.blackAccuracy}, '
        'g4=${report.moves[2].moveAccuracy}, depths=${report.moves.map((m) => m.actualDepth).toList()}');
  }, skip: wasm == null ? 'Set ASC_TEST_STOCKFISH_JS to Stockfish Lite WASM CLI' : false);

  test('missing root evaluation cannot generate a fake Stockfish 100%', () async {
    final runner = _ReviewRunner([
      ['bestmove e2e4'],
      ['info depth 12 multipv 1 score cp 20 pv e7e5', 'bestmove e7e5'],
    ]);
    final service = SharedStockfishService(runnerFactory: () async => runner);
    addTearDown(service.dispose);
    final report = await GameReviewService.analyzeGameAsync(
      initialFen: Chess.initial.fen,
      uciMoves: ['e2e4'],
      isActiveRankedGame: false,
      stockfishService: service,
    );
    expect(report.analysisSource, GameReviewService.dartFallbackSource);
    expect(report.moves, hasLength(1));
  });

  test('PV2 alone is not a completed PV1 evaluation', () async {
    final runner = _ReviewRunner([
      ['info depth 12 multipv 2 score cp 18 pv d2d4', 'bestmove e2e4'],
      ['info depth 12 multipv 1 score cp 20 pv e7e5', 'bestmove e7e5'],
    ]);
    final service = SharedStockfishService(runnerFactory: () async => runner);
    addTearDown(service.dispose);
    final report = await GameReviewService.analyzeGameAsync(
      initialFen: Chess.initial.fen, uciMoves: ['e2e4'],
      isActiveRankedGame: false, stockfishService: service,
    );
    expect(report.analysisSource, GameReviewService.dartFallbackSource);
  });

  test('PV from a different root choice cannot certify the played bestmove', () async {
    final runner = _ReviewRunner([
      ['info depth 12 multipv 1 score cp 500 pv d2d4', 'bestmove e2e4'],
      ['info depth 12 multipv 1 score cp 20 pv e7e5', 'bestmove e7e5'],
    ]);
    final service = SharedStockfishService(runnerFactory: () async => runner);
    addTearDown(service.dispose);
    final report = await GameReviewService.analyzeGameAsync(
      initialFen: Chess.initial.fen, uciMoves: ['e2e4'],
      isActiveRankedGame: false, stockfishService: service,
    );
    expect(report.analysisSource, GameReviewService.dartFallbackSource);
  });

  test('only promotion square still offers four independent legal choices', () {
    final pos = Chess.fromSetup(Setup.parseFen('8/7P/8/8/8/1b6/2k5/K7 w - - 0 1'));
    expect(pos.legalMoves.values.fold<int>(0, (n, squares) => n + squares.size), 1);
    expect(GameReviewService.countReviewLegalMoves(pos), 4);
  });

  test('invalid trailing ply fails; no accuracy based on an incomplete prefix', () {
    expect(() => GameReviewService.analyzeGame(
      initialFen: Chess.initial.fen,
      uciMoves: ['e2e4', 'e7e5', 'e4e8'],
      isActiveRankedGame: false,
    ), throwsFormatException);
  });

  test('standard formula sees large losses beyond the graph cap', () async {
    final runner = _ReviewRunner([
      ['info depth 12 multipv 1 score cp -1000 pv d2d4', 'bestmove d2d4'],
      ['info depth 12 multipv 1 score cp 2000 pv e7e5', 'bestmove e7e5'],
    ]);
    final service = SharedStockfishService(runnerFactory: () async => runner);
    addTearDown(service.dispose);
    final report = await GameReviewService.analyzeGameAsync(
      initialFen: Chess.initial.fen, uciMoves: ['e2e4'],
      isActiveRankedGame: false, stockfishService: service,
    );
    expect(report.analysisSource, GameReviewService.stockfishSource);
    expect(report.moves.single.cpLoss, 1000);
    expect(report.whiteAccuracy, lessThan(10));
    expect(report.blackAccuracy, isNull);
  });

  test('completed search timeout cannot leak its late score to the next request', () async {
    final first = _ReviewRunner([[]]);
    final second = _ReviewRunner([
      ['info depth 10 multipv 1 score cp 21 pv e2e4', 'bestmove e2e4'],
    ]);
    var created = 0;
    final service = SharedStockfishService(runnerFactory: () async => created++ == 0 ? first : second);
    addTearDown(service.dispose);
    Future<StockfishSearchResult?> search() => service.searchUci(
      setOptions: [], positionCommand: 'position startpos', goCommand: 'go nodes 200',
      timeout: const Duration(milliseconds: 30),
    );
    expect(await search(), isNull);
    expect(await search(), isNotNull);
    expect(created, 2);
    expect(first.isReady, isFalse);
  });
}
