import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chess_ascendra/domain/ai/chess_ai_engine.dart';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:dartchess/dartchess.dart' hide File;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart' show debugPrint;

class _ReviewRunner implements StockfishSessionRunner {
  final _output = StreamController<String>.broadcast();
  final List<List<String>> responses;
  int calls = 0;
  final List<String> commands = [];
  _ReviewRunner(this.responses);
  @override
  bool get isReady => !_output.isClosed;
  @override
  Stream<String> get stdout => _output.stream;
  @override
  void send(String command) {
    commands.add(command);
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

  final pgnFile = Platform.environment['ASC_TEST_USER_PGN'];
  test('provided legal PGN rounds use actual same-root Stockfish evidence', () async {
    final pgn = File(pgnFile!).readAsStringSync().replaceAll(RegExp(r'```pgn|```'), '');
    final games = PgnGame.parseMultiGamePgn(pgn);
    final selected = games.where((g) => ['1','2'].contains(g.headers['Round'])).toList();
    expect(selected, hasLength(2));
    final process = await Process.start('node', [wasm!]);
    final runner = _ProcessStockfishRunner(process);
    final ready = runner.stdout.firstWhere((line) => line == 'uciok');
    runner.send('uci');
    await ready.timeout(const Duration(seconds: 10));
    final engine = SharedStockfishService(runnerFactory: () async => runner);
    addTearDown(engine.dispose);
    for (final game in selected) {
      Position position = PgnGame.startingPosition(game.headers);
      final fen = position.fen;
      final ucis = <String>[];
      for (final node in game.moves.mainline()) {
        final move = position.parseSan(node.san);
        expect(move, isA<NormalMove>());
        ucis.add(ChessGameController.toStandardUci(position, move as NormalMove));
        position = position.playUnchecked(move);
      }
      expect(ucis, isNotEmpty);
      final report = await GameReviewService.analyzeGameAsync(
        initialFen: fen, uciMoves: ucis, isActiveRankedGame: false,
        stockfishService: engine);
      expect(report.analysisSource, GameReviewService.stockfishSource);
      expect(report.moves.length, ucis.length);
      for (final move in report.moves) {
        expect(move.accuracyInput, isNotNull);
        expect(move.actualDepth, greaterThanOrEqualTo(5));
        expect(move.moveAccuracy, move.accuracyInput!.accuracy);
      }
      debugPrint('Supplied round ${game.headers['Round']}: ${ucis.length} plies W=${report.whiteAccuracy} B=${report.blackAccuracy}');
      final outputDir = Platform.environment['ASC_TEST_REVIEW_EVIDENCE_DIR'];
      if (outputDir != null) {
        Directory(outputDir).createSync(recursive: true);
        File('$outputDir/android-r${game.headers['Round']}.json').writeAsStringSync(jsonEncode({
          'round': game.headers['Round'],
          'whiteAccuracy': report.whiteAccuracy, 'blackAccuracy': report.blackAccuracy,
          'positions': report.moves.map((m) => {
            'ply': m.ply, 'playedUci':m.uci, 'accuracy':m.moveAccuracy,
            'accuracyInput': m.accuracyInput!.toJson(),
          }).toList(),
        }));
      }
    }
  }, skip: wasm == null || pgnFile == null ? 'Set ASC_TEST_STOCKFISH_JS and ASC_TEST_USER_PGN' : false,
  timeout: const Timeout(Duration(minutes: 3)));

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

  test('same-root restricted search catches large loss and ignores next-position score', () async {
    final runner = _ReviewRunner([
      ['info depth 12 multipv 1 score cp 100 pv d2d4', 'bestmove d2d4'],
      ['info depth 12 multipv 1 score cp -2000 pv e2e4', 'bestmove e2e4'],
    ]);
    final service = SharedStockfishService(runnerFactory: () async => runner);
    addTearDown(service.dispose);
    final report = await GameReviewService.analyzeGameAsync(
      initialFen: Chess.initial.fen, uciMoves: ['e2e4'],
      isActiveRankedGame: false, stockfishService: service,
    );
    expect(report.analysisSource, GameReviewService.stockfishSource);
    expect(report.moves.single.cpLoss, 2100);
    expect(report.whiteAccuracy, lessThan(10));
    expect(report.blackAccuracy, isNull);
    expect(report.moves.single.accuracyInput!.best.value, 100);
    expect(report.moves.single.accuracyInput!.played.value, -2000);
    expect(runner.commands.where((s) => s.startsWith('position ')).toSet(), hasLength(1));
    expect(runner.commands.where((s) => s.contains('searchmoves e2e4')), hasLength(1));
  });

  test('restricted search can use a common completed depth, ignoring bounds', () async {
    final runner = _ReviewRunner([
      ['info depth 9 multipv 1 score cp 60 pv d2d4',
       'info depth 12 multipv 1 score cp 900 pv d2d4', 'bestmove d2d4'],
      ['info depth 9 multipv 1 score cp -80 pv e2e4',
       'info depth 12 multipv 1 score cp 700 lowerbound pv e2e4', 'bestmove e2e4'],
    ]);
    final service = SharedStockfishService(runnerFactory: () async => runner);
    addTearDown(service.dispose);
    final report = await GameReviewService.analyzeGameAsync(
      initialFen: Chess.initial.fen, uciMoves: ['e2e4'],
      isActiveRankedGame: false, stockfishService: service);
    expect(report.analysisSource, GameReviewService.stockfishSource);
    expect(report.moves.single.actualDepth, 9);
    expect(report.moves.single.accuracyInput!.best.value, 60);
    expect(report.moves.single.accuracyInput!.played.value, -80);
  });

  test('mate certainty and major errors lower aggregate; no zero evidence or blanket book credit', () {
    final best = (type:'cp', value:0);
    final mateLoss = (type:'mate', value:-1);
    final acc = GameReviewService.moveAccuracyFromScores(best,mateLoss);
    expect(acc, 8.5);
    expect(GameReviewService.aggregateStandardAccuracy([100,100,100,acc]), lessThan(60));
    expect(ReviewAccuracyInput.fromJson({'best':{'type':'cp','value':0}, 'played':{'type':'mate','value':0},'depth':12}), isNull);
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
