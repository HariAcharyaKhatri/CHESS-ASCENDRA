import 'dart:async';
import 'dart:convert';

import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/domain/analysis/background_review_worker.dart';
import 'package:chess_ascendra/domain/ai/chess_ai_engine.dart';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const fen = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';
final hash = 'a' * 64;

class FakeApi extends AscendraApiClient {
  final calls = <String>[];
  final submissions = <Map<String, dynamic>>[];
  bool existing = false;
  List<Map<String, dynamic>>? pendingJobs;
  int? serverTimestampMs;
  int leaseRemainingMs = 600000;
  @override
  Future<Map<String, dynamic>> getJson(String path, {Duration timeout = const Duration(seconds: 25)}) async {
    calls.add(path);
    if (path.startsWith('/reviews/jobs/pending')) {
      return {'jobs': pendingJobs ?? [
        {'id': 'full', 'analysisLevel': 'full'},
        {'id': 'job', 'matchId': 'match', 'requestedByUserId': 'owner', 'pgnHash': hash,
          'analysisLevel': 'normal', 'match': {'id': 'match', 'status': 'completed',
            'initialFen': fen, 'uciMoves': ['e2e4']}},
      ]};
    }
    return {'normal': existing ? {'id': 'saved', 'accuracyFormulaVersion': GameReviewService.accuracyFormulaVersion} : null};
  }

  @override
  Future<Map<String, dynamic>> postJson(String path, Map<String, dynamic> body,
      {Duration timeout = const Duration(seconds: 30)}) async {
    calls.add(path);
    if (path.endsWith('/claim')) {
      final now = serverTimestampMs ?? DateTime.now().millisecondsSinceEpoch;
      return {if (serverTimestampMs != null) 'serverTimestampMs': now,
        'job': {'id': path.split('/')[3], 'status': 'PROCESSING', 'workerIdentity': body['workerIdentity'],
          'pgnHash': hash, 'leaseExpiresAt': DateTime.fromMillisecondsSinceEpoch(
            now + leaseRemainingMs, isUtc: true).toIso8601String()}};
    }
    submissions.add(body);
    if (path.endsWith('/submit')) existing = true;
    return {};
  }
}

class CancelRunner implements StockfishSessionRunner {
  final output = StreamController<String>.broadcast();
  final started = Completer<void>();
  bool stopped = false, disposed = false;
  @override Stream<String> get stdout => output.stream;
  @override bool get isReady => !disposed;
  @override void send(String command) {
    if (command == 'isready') scheduleMicrotask(() => output.add('readyok'));
    if (command.startsWith('go ')) started.complete();
    if (command == 'stop') stopped = true;
  }
  @override Future<void> dispose() async { disposed = true; await output.close(); }
}

String jwt(String id) => 'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': id})))}.x';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeApi api;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    api = FakeApi();
    await api.saveToken(jwt('owner'));
  });

  test('only idle normal job; saves real complete engine report once', () async {
    bool allowed = false;
    final report = GameReviewService.analyzeGame(initialFen: fen, uciMoves: ['e2e4'], isActiveRankedGame: false);
    final worker = BackgroundReviewWorker(api: api, isAllowed: () => allowed,
      engine: ({required initialFen, required uciMoves, required isActiveRankedGame}) =>
        Stream.value(GameReviewProgress(done: 1, total: 1, report: report)));
    expect(await worker.runOnce(), isFalse);
    expect(api.calls, isEmpty);
    allowed = true;
    expect(await worker.runOnce(), isTrue);
    expect(Uri.parse(api.calls.first).queryParameters['analysisLevel'], 'normal');
    expect(api.submissions.single['analysisLevel'], 'normal');
    expect((api.submissions.single['positions'] as List).length, 1);
    expect(await worker.runOnce(), isTrue);
    expect(api.submissions.length, 1);
    worker.dispose();
  });

  test('a valid server lease survives a device clock years ahead', () async {
    api.serverTimestampMs = DateTime.utc(2020).millisecondsSinceEpoch;
    final report = GameReviewService.analyzeGame(initialFen: fen,
        uciMoves: ['e2e4'], isActiveRankedGame: false);
    final worker = BackgroundReviewWorker(api: api, isAllowed: () => true,
      engine: ({required initialFen, required uciMoves, required isActiveRankedGame}) =>
        Stream.value(GameReviewProgress(done: 1, total: 1, report: report)));
    expect(await worker.runOnce(), isTrue);
    expect(api.calls.last, '/matches/match/review/submit');
    worker.dispose();
  });

  test('short server lease is released without starting the engine', () async {
    api.serverTimestampMs = DateTime.utc(2020).millisecondsSinceEpoch;
    api.leaseRemainingMs = 1000;
    var started = false;
    final worker = BackgroundReviewWorker(api: api, isAllowed: () => true,
      engine: ({required initialFen, required uciMoves, required isActiveRankedGame}) {
        started = true;
        return const Stream<GameReviewProgress>.empty();
      });
    expect(await worker.runOnce(), isFalse);
    expect(started, isFalse);
    expect(api.calls.last, '/reviews/jobs/job/fail');
    expect(api.submissions.single['cancelled'], isTrue);
    worker.dispose();
  });

  test('job failure backs off and later polling selects an independent job', () async {
    Map<String, dynamic> job(String id) => {
      'id': id, 'matchId': id, 'requestedByUserId': 'owner', 'pgnHash': hash,
      'analysisLevel': 'normal', 'match': {
        'id': id, 'status': 'completed', 'initialFen': fen, 'uciMoves': ['e2e4'],
      },
    };
    api.pendingJobs = [job('stalled'), job('short')];
    final report = GameReviewService.analyzeGame(initialFen: fen,
        uciMoves: ['e2e4'], isActiveRankedGame: false);
    var attempts = 0;
    final worker = BackgroundReviewWorker(api: api, isAllowed: () => true,
      engine: ({required initialFen, required uciMoves, required isActiveRankedGame}) {
        attempts++;
        return attempts == 1 ? const Stream<GameReviewProgress>.empty()
            : Stream.value(GameReviewProgress(done: 1, total: 1, report: report));
      });
    expect(await worker.runOnce(), isFalse);
    expect(api.calls.last, '/reviews/jobs/stalled/fail');
    expect(await worker.runOnce(), isTrue);
    expect(api.calls, contains('/reviews/jobs/short/claim'));
    expect(api.calls.last, '/matches/short/review/submit');
    expect(api.calls.where((c) => c.contains('exclude=stalled')), isNotEmpty);
    worker.dispose();
  });

  test('interruption cancels stream and releases only current lease', () async {
    final started = Completer<void>();
    bool cancelled = false;
    final stream = StreamController<GameReviewProgress>(
      onListen: () => started.complete(), onCancel: () { cancelled = true; });
    final worker = BackgroundReviewWorker(api: api, isAllowed: () => true,
      engine: ({required initialFen, required uciMoves, required isActiveRankedGame}) => stream.stream);
    final run = worker.runOnce();
    await started.future;
    worker.setForeground(false);
    expect(await run, isFalse);
    expect(cancelled, isTrue);
    expect(api.calls.last, '/reviews/jobs/job/fail');
    expect(api.submissions.single['cancelled'], isTrue);
    expect(api.submissions.single['workerIdentity'], startsWith('android_bg_'));
    worker.dispose();
  });

  test('account change cancels engine and never releases with new token', () async {
    final started = Completer<void>();
    final stream = StreamController<GameReviewProgress>(onListen: () => started.complete());
    final worker = BackgroundReviewWorker(api: api, isAllowed: () => true,
      engine: ({required initialFen, required uciMoves, required isActiveRankedGame}) => stream.stream);
    final run = worker.runOnce();
    await started.future;
    await api.saveToken(jwt('other'));
    expect(await run, isFalse);
    expect(api.submissions, isEmpty);
    worker.dispose();
  });
  test('native in-flight review search stops and retires old runner on cancel', () async {
    final runner = CancelRunner();
    final service = SharedStockfishService(runnerFactory: () async => runner);
    bool cancelled = false;
    final result = service.searchUci(setOptions: [], positionCommand: 'position startpos',
      goCommand: 'go nodes 100000', isCancelled: () => cancelled);
    await runner.started.future;
    cancelled = true;
    expect(await result.timeout(const Duration(seconds: 2)), isNull);
    expect(runner.stopped, isTrue);
    expect(runner.disposed, isTrue);
    expect(service.hasLiveEngine, isFalse);
  });

}
