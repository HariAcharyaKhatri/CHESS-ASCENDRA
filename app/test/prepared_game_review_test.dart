import 'dart:async';

import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:chess_ascendra/domain/analysis/prepared_game_review.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/updates/app_update_service.dart';
import 'package:dartchess/dartchess.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _DelayedSharedApi extends AscendraApiClient {
  final requested = Completer<void>();
  final response = Completer<Map<String, dynamic>>();
  int reads = 0;
  @override
  String? get authenticatedUserId => 'test-owner';
  @override
  Future<String?> loadToken() async => 'test-token';
  @override
  Future<Map<String, dynamic>> getJson(String path,
      {Duration timeout = const Duration(seconds: 25)}) async {
    reads++;
    return {};
  }
  @override
  Future<Map<String, dynamic>> postJson(String path, Map<String, dynamic> body,
      {Duration timeout = const Duration(seconds: 30)}) {
    if (!requested.isCompleted) requested.complete();
    return response.future;
  }
}

class _HeldReadyApi extends _DelayedSharedApi {
  final getStarted = Completer<void>();
  final ready = Completer<Map<String, dynamic>>();

  @override
  Future<Map<String, dynamic>> getJson(String path,
      {Duration timeout = const Duration(seconds: 25)}) {
    reads++;
    if (!getStarted.isCompleted) getStarted.complete();
    return ready.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final p1 = Chess.initial.playUnchecked(NormalMove.fromUci('e2e4'));
  final match = StoredMatchSummary(id: 'prepared-review', mode: 'Ranked Online',
    whiteName: 'Player', blackName: 'Opponent', result: '1-0',
    terminationReason: 'resignation', pgn: '1. e4 1-0',
    initialFen: Chess.initial.fen, finalFen: p1.fen,
    uciMoves: const ['e2e4'], playedAt: DateTime.utc(2026),
    isVerifiedServer: true);
  final report = GameReviewReport(openingName: 'Test opening',
    evalGraphCp: const [0, 25], evalGraphWinPercent: const [50, 51],
    whiteAccuracy: null, blackAccuracy: null,
    moves: [AnalyzedMove(ply: 1, san: 'e4', uci: 'e2e4',
      fenBefore: Chess.initial.fen, fenAfter: p1.fen, playedBy: Side.white,
      evalAfterCp: 25, winPercentAfter: 51, cpLoss: 0,
      quality: MoveQuality.book, explanation: 'Book move')],
  );

  Map<String, dynamic> diskReport({required bool verified, required String classification}) {
    const input = ReviewAccuracyInput(best: (type: 'cp', value: 25),
      played: (type: 'cp', value: 25), depth: 8);
    return {
      'matchId': match.id, 'analysisLevel': 'normal',
      'provenance': verified ? 'server_worker' : 'device',
      'verificationStatus': verified ? 'verified' : 'unverified',
      'executionEnv': verified ? 'server_stockfish_v1' : 'android_on_device',
      'completionStatus': 'completed',
      'accuracyFormulaVersion': GameReviewService.accuracyFormulaVersion,
      'classificationFormulaVersion': verified ? 'ascendra-shared-v3' :
          GameReviewService.classificationFormulaVersion,
      'initialFen': Chess.initial.fen, 'whiteAccuracy': input.accuracy,
      'blackAccuracy': null,
      'positions': [{
        'ply': 1, 'playedUci': 'e2e4', 'side': 'w', 'classification': classification,
        'evalBeforeCp': 25, 'evalAfterCp': 25, 'depth': input.depth,
        'accuracy': input.accuracy, 'accuracyInput': input.toJson(),
      }],
    };
  }

  for (final verified in [true, false]) {
    test('cold ${verified ? 'verified' : 'unverified'} disk cache respects trust while GET is held', () async {
      final database = LocalDriftDatabase(NativeDatabase.memory());
      final api = _HeldReadyApi();
      final cacheKey = 'game-review-v4:test-owner:${match.id}';
      await database.putJson(cacheKey, diskReport(verified: verified, classification: 'book'));
      var starts = 0;
      final preparation = PreparedGameReview.acquire(
        match: match, owner: 'user:test-owner', api: api, database: database,
        ownerCurrent: () => true,
        engine: ({required String initialFen, required List<String> uciMoves,
                  required bool isActiveRankedGame}) {
          starts++;
          return const Stream<GameReviewProgress>.empty();
        });
      addTearDown(() async {
        preparation.release();
        if (!api.ready.isCompleted) api.ready.complete({});
        if (!api.response.isCompleted) api.response.complete({'status': 'unavailable'});
        await database.close();
      });
      final completed = Completer<GameReviewReport>();
      void observe() {
        final report = preparation.report;
        if (report != null && !completed.isCompleted) completed.complete(report);
      }
      preparation.addListener(observe);
      observe();
      await api.getStarted.future.timeout(const Duration(seconds: 5));
      if (verified) {
        final cached = await completed.future.timeout(const Duration(seconds: 5));
        expect(api.ready.isCompleted, isFalse, reason: 'A trusted disk hit must not wait on GET');
        expect(cached.countFor(Side.white, MoveQuality.book), 1);
        // Even a later verified server response cannot replace the already
        // displayed report or overwrite its persisted cache in this session.
        api.ready.complete({'normal': diskReport(verified: true, classification: 'best')});
        await Future<void>.delayed(Duration.zero);
        expect(preparation.report, same(cached));
        final persisted = await database.getJson(cacheKey);
        expect((persisted!['positions'] as List).first['classification'], 'book');
      } else {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(preparation.report, isNull, reason: 'Unverified cache must still yield to a verified server result');
        api.ready.complete({'normal': diskReport(verified: true, classification: 'best')});
        final shared = await completed.future.timeout(const Duration(seconds: 5));
        expect(shared.countFor(Side.white, MoveQuality.best), 1);
        expect(shared.analysisSource, 'Verified server Stockfish normal');
      }
      expect(starts, 0);
      expect(api.requested.isCompleted, isFalse, reason: 'Do not start another shared engine job');
      preparation.removeListener(observe);
    });
  }

  test('local analysis starts before pending shared server, and review adopts the exact in-flight and completed report', () async {
    final database = LocalDriftDatabase(NativeDatabase.memory());
    final api = _DelayedSharedApi();
    final stream = StreamController<GameReviewProgress>();
    final started = Completer<void>();
    var starts = 0;
    PreparedGameReview acquire({bool preview = false}) => PreparedGameReview.acquire(
      match: match, owner: 'user:test-owner', api: api, database: database,
      ownerCurrent: () => true, preview: preview,
      engine: ({required String initialFen, required List<String> uciMoves,
                required bool isActiveRankedGame}) {
        starts++;
        started.complete();
        return stream.stream;
      },
    );
    final preview = acquire(preview: true);
    await started.future.timeout(const Duration(seconds: 5));
    await api.requested.future.timeout(const Duration(seconds: 5));
    expect(api.response.isCompleted, isFalse,
      reason: 'Local search must not await the server queue deadline');
    PreparedGameReview.reserveHandoff(
      match: match, owner: 'user:test-owner', api: api);
    preview.release();
    final detail = acquire();
    expect(identical(preview, detail), isTrue);
    expect(detail.fromPreview, isTrue);
    final finished = Completer<void>();
    detail.addListener(() {
      if (detail.report != null && !finished.isCompleted) finished.complete();
    });
    stream.add(GameReviewProgress(done: 1, total: 1, report: report));
    await finished.future.timeout(const Duration(seconds: 5));
    expect(detail.report, same(report));
    expect(detail.report!.countFor(Side.white, MoveQuality.book), 1);
    detail.release();
    final reopened = acquire();
    expect(reopened.report, same(report));
    expect(starts, 1);
    expect(api.reads, 1);
    reopened.release();
    api.response.complete({'status': 'unavailable'});
    await stream.close();
    await database.close();
  });

  test('verified shared completion stops the competing device stream', () async {
    final database = LocalDriftDatabase(NativeDatabase.memory());
    final api = _DelayedSharedApi();
    final stream = StreamController<GameReviewProgress>();
    final started = Completer<void>();
    final cancelled = Completer<void>();
    stream.onCancel = () {
      if (!cancelled.isCompleted) cancelled.complete();
    };
    final preparation = PreparedGameReview.acquire(
      match: match, owner: 'user:test-owner', api: api, database: database,
      ownerCurrent: () => true, preview: true,
      engine: ({required String initialFen, required List<String> uciMoves,
                required bool isActiveRankedGame}) {
        started.complete();
        return stream.stream;
      });
    await started.future.timeout(const Duration(seconds: 5));
    await api.requested.future.timeout(const Duration(seconds: 5));
    const input = ReviewAccuracyInput(best: (type: 'cp', value: 25),
      played: (type: 'cp', value: 25), depth: 8);
    api.response.complete({'status': 'ready', 'review': {
      'matchId': match.id, 'analysisLevel': 'normal',
      'provenance': 'server_worker', 'verificationStatus': 'verified',
      'executionEnv': 'server_stockfish_v1', 'completionStatus': 'completed',
      'accuracyFormulaVersion': GameReviewService.accuracyFormulaVersion,
      'classificationFormulaVersion': 'ascendra-shared-v3',
      'initialFen': Chess.initial.fen, 'whiteAccuracy': input.accuracy, 'blackAccuracy': null,
      'positions': [{
        'ply': 1, 'playedUci': 'e2e4', 'side': 'w', 'classification': 'best',
        'evalBeforeCp': 25, 'evalAfterCp': 25, 'depth': input.depth,
        'accuracy': input.accuracy, 'accuracyInput': input.toJson(),
      }],
    }});
    await cancelled.future.timeout(const Duration(seconds: 5));
    expect(preparation.report?.analysisSource, 'Verified server Stockfish normal');
    expect(preparation.report?.countFor(Side.white, MoveQuality.best), 1);
    expect(preparation.freshLocal, isFalse);
    preparation.release();
    await stream.close();
    await database.close();
  });

  for (final startGame in [false, true]) {
    test('${startGame ? 'New Game' : 'ordinary close'} cancels unfinished preparation synchronously', () async {
    final database = LocalDriftDatabase(NativeDatabase.memory());
    final api = _DelayedSharedApi();
    final stream = StreamController<GameReviewProgress>();
    final started = Completer<void>();
    final cancelled = Completer<void>();
    stream.onCancel = () {
      if (!cancelled.isCompleted) cancelled.complete();
    };
    final preparation = PreparedGameReview.acquire(
      match: match, owner: 'user:test-owner', api: api, database: database,
      ownerCurrent: () => true, preview: true,
      engine: ({required String initialFen, required List<String> uciMoves,
                required bool isActiveRankedGame}) {
        started.complete();
        return stream.stream;
      });
    await started.future.timeout(const Duration(seconds: 5));
    if (startGame) {
      PreparedGameReview.cancelForGameStart(match: match, owner: 'user:test-owner', api: api);
      expect(preparation.current, isFalse, reason: 'Cancel before the old result route is disposed');
    }
    preparation.release();
    expect(preparation.current, isFalse);
    expect(preparation.report, isNull);
    await cancelled.future.timeout(const Duration(seconds: 5));
    api.response.complete({'status': 'unavailable'});
    await stream.close();
    await database.close();
    });
  }

  test('an active game cancels unfinished preparation and prevents publication', () async {
    final database = LocalDriftDatabase(NativeDatabase.memory());
    final api = _DelayedSharedApi();
    final stream = StreamController<GameReviewProgress>();
    final started = Completer<void>();
    final cancelled = Completer<void>();
    stream.onCancel = () { if (!cancelled.isCompleted) cancelled.complete(); };
    final game = Object();
    addTearDown(() => AppUpdateService.setActiveGame(false, owner: game));
    final preparation = PreparedGameReview.acquire(
      match: match, owner: 'user:test-owner', api: api, database: database,
      ownerCurrent: () => true, preview: true,
      engine: ({required String initialFen, required List<String> uciMoves,
                required bool isActiveRankedGame}) {
        started.complete();
        return stream.stream;
      });
    await started.future.timeout(const Duration(seconds: 5));
    AppUpdateService.setActiveGame(true, owner: game);
    await cancelled.future.timeout(const Duration(seconds: 5));
    expect(preparation.report, isNull);
    expect(preparation.current, isFalse);
    api.response.complete({'status': 'unavailable'});
    preparation.release();
    await stream.close();
    await database.close();
  });
}
