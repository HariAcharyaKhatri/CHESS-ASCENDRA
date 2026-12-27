import 'dart:async';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/services/ai_fallback_offer.dart';
import 'package:chess_ascendra/domain/services/ai_result_outbox.dart';
import 'package:shared_preferences/shared_preferences.dart';

StoredMatchSummary summary(String id) => StoredMatchSummary(
  id: id, mode: 'Online AI Practice', whiteName: 'A', blackName: 'Bot',
  result: 'win', terminationReason: 'Checkmate', pgn: 'test PGN',
  finalFen: 'test FEN', uciMoves: ['e2e4', 'e7e5'], playedAt: DateTime.utc(2026),
  isPracticeOnly: true,
);
Map<String, dynamic> payload(String id) => {'idempotencyKey': id, 'playerColor': 'white', 'uciMoves': ['e2e4', 'e7e5']};
Map<String, dynamic> accepted(String id, {String scope = 'ai_competitive', double? ratingDelta}) =>
    {'match': {'id': id, 'ratingScope': scope, 'ratingDeltaWhite': ratingDelta}};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('offline result survives database reopen, stable key replay adopts server ID once', () async {
    final dir = await Directory.systemTemp.createTemp('asc-outbox-test');
    final file = File('${dir.path}/local.sqlite');
    var db = LocalDriftDatabase(NativeDatabase(file));
    addTearDown(() async { await db.close(); await dir.delete(recursive: true); });
    final local = summary('temp-1');
    await db.enqueueAiResult('user:a', local, payload(local.id));
    final first = AiResultOutbox(db);
    await first.flush(owner: 'user:a', canSend: () => true,
      send: (_) async => throw const SocketException('offline'), onUpdated: (_) {});
    expect((await db.loadMatches(ownerKey: 'user:a')).single.aiSyncStatus, 'pending');
    await db.close();
    db = LocalDriftDatabase(NativeDatabase(file));
    expect(await db.pendingAiResults('user:b'), isEmpty);
    final keys = <String>[];
    final outbox = AiResultOutbox(db);
    await outbox.flush(owner: 'user:a', canSend: () => true,
      send: (body) async { keys.add(body['idempotencyKey'] as String); return accepted('server-1', ratingDelta: -12.5); },
      onUpdated: (_) {});
    await outbox.flush(owner: 'user:a', canSend: () => true,
      send: (_) async => throw StateError('must not replay confirmed'), onUpdated: (_) {});
    final duplicate = await db.enqueueAiResult('user:a', local, payload(local.id));
    expect(duplicate.id, 'server-1');
    expect(keys, ['temp-1']);
    final history = await db.loadMatches(ownerKey: 'user:a');
    expect(history.single.id, 'server-1');
    expect(history.single.clientMatchId, 'temp-1');
    expect(history.single.aiSyncStatus, 'confirmed');
    expect(history.single.aiRatingDelta, -12.5);
    expect(history.single.aiSyncLabel, 'Archived result');
    expect(await db.loadMatches(ownerKey: 'user:b'), isEmpty);
  });

  test('permanent replay rejection is terminal while transient auth/rate limit remain pending', () async {
    final db = LocalDriftDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final outbox = AiResultOutbox(db);
    for (final status in [401, 429, 503, 422]) {
      if ((await db.pendingAiResults('user:a')).isEmpty) {
        await db.enqueueAiResult('user:a', summary('temp'), payload('temp'));
      }
      await outbox.flush(owner: 'user:a', canSend: () => true,
        send: (_) async => throw ApiException(status, 'error'), onUpdated: (_) {});
      expect((await db.loadMatches(ownerKey: 'user:a')).single.aiSyncStatus,
        status == 422 ? 'rejected' : 'pending');
    }
    expect(await db.pendingAiResults('user:a'), isEmpty);
  });

  test('in-flight response remains only original owner; account switch stops subsequent sends', () async {
    final db = LocalDriftDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final outbox = AiResultOutbox(db);
    await db.enqueueAiResult('user:a', summary('one'), payload('one'));
    await db.enqueueAiResult('user:a', summary('two'), payload('two'));
    final started = Completer<void>();
    final response = Completer<Map<String, dynamic>>();
    var isCurrent = true;
    var sends = 0;
    final flush = outbox.flush(owner: 'user:a', canSend: () => isCurrent,
      send: (_) { sends++; started.complete(); return response.future; },
      onUpdated: (_) {});
    await started.future;
    isCurrent = false;
    response.complete(accepted('server-a'));
    await flush;
    expect(sends, 1);
    expect((await db.pendingAiResults('user:a')).single.summary.id, 'two');
    expect((await db.loadMatches(ownerKey: 'user:a')).any((m) => m.id == 'server-a'), isTrue);
    expect(await db.loadMatches(ownerKey: 'user:b'), isEmpty);
  });

  test('concurrent flush cannot submit same result twice; server-unrated stays unrated', () async {
    final db = LocalDriftDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final outbox = AiResultOutbox(db);
    await db.enqueueAiResult('user:a', summary('one'), payload('one'));
    var sends = 0;
    Future<Map<String, dynamic>> send(_) async { sends++; return accepted('server-u', scope: 'unrated'); }
    await Future.wait([
      outbox.flush(owner: 'user:a', canSend: () => true, send: send, onUpdated: (_) {}),
      outbox.flush(owner: 'user:a', canSend: () => true, send: send, onUpdated: (_) {}),
    ]);
    expect(sends, 1);
    final row = (await db.loadMatches(ownerKey: 'user:a')).single;
    expect(row.id, 'server-u');
    expect(row.aiSyncStatus, 'unrated');
    expect(row.aiSyncLabel, 'Unrated');
  });

  test('unsupported result never enters the outbox and guest cannot submit authenticated replay', () async {
    final db = LocalDriftDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.enqueueAiResult('user:a', summary('no-rating'), null);
    expect(await db.pendingAiResults('user:a'), isEmpty);
    expect((await db.loadMatches(ownerKey: 'user:a')).single.aiSyncStatus, 'unrated');
    await expectLater(db.enqueueAiResult('guest', summary('bad'), payload('bad')), throwsArgumentError);
  });

  test('AI fallback offer must match precise mode/time and carry offer identity', () {
    const tc = TimeControlPreset(label: '3+2', category: TimeCategory.blitz, initialSeconds: 180, incrementSeconds: 2);
    final offer = {'offerId': 'offer1', 'mode': 'ranked', 'timeCategory': 'blitz',
      'timeControlLabel': '3+2', 'initialSeconds': 180, 'incrementSeconds': 2,
      'aiOpponent': {'id': 'identity1', 'displayName': 'Ananya'}};
    expect(parseAiFallbackOffer(offer, 'ranked', tc)?['offerId'], 'offer1');
    expect(parseAiFallbackOffer({...offer, 'offerId': null}, 'ranked', tc), isNull);
    expect(parseAiFallbackOffer({...offer, 'incrementSeconds': 0}, 'ranked', tc), isNull);
    expect(parseAiFallbackOffer(offer, 'casual', tc), isNull);
  });

  test('Human only preference survives fresh LocalPreferences wrapper', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = LocalPreferences();
    expect(await prefs.getHumanOnly(), isFalse);
    await prefs.setHumanOnly(true);
    expect(await LocalPreferences().getHumanOnly(), isTrue);
    expect(await prefs.getPremoveLimit(),1);
    await prefs.setPremoveLimit(5);
    expect(await LocalPreferences().getPremoveLimit(),5);
    await prefs.setPremoveLimit(99);
    expect(await LocalPreferences().getPremoveLimit(),1);
  });
}
