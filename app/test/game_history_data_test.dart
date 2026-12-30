import 'dart:io' as io;

import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/shared/widgets/country_flag_widget.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/models/game_history_entry.dart';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:dartchess/dartchess.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:chess_ascendra/features/history/game_history_body.dart';

StoredMatchSummary sample(
  String id, {
  Map<String, dynamic> metadata = const {},
}) => StoredMatchSummary(
  id: id,
  mode: 'Ranked Online',
  whiteName: 'Hari',
  blackName: 'Opponent A',
  result: '0-1',
  terminationReason: 'Checkmate',
  pgn: '[Result "0-1"]',
  initialFen: Chess.initial.fen,
  finalFen: Chess.initial.fen,
  uciMoves: const ['e2e4', 'd7d5'],
  playedAt: DateTime.utc(2026, 12, 26),
  historyMetadata: metadata,
);

void main() {
  test('compact history accuracy is always the record player side and current formula', () {
    final metadata = <String, dynamic>{
      'historyAccuracyVersion': GameReviewService.accuracyFormulaVersion,
      'whiteAccuracy': 81.8, 'blackAccuracy': 67.4,
    };
    final match = sample('accuracy');
    expect(GameHistoryEntry(match, metadata: metadata, playerSide: Side.white).playerAccuracy, 81.8);
    expect(GameHistoryEntry(match, metadata: metadata, playerSide: Side.black).playerAccuracy, 67.4);
    expect(GameHistoryEntry(match, metadata: metadata).playerAccuracy, isNull);
    expect(GameHistoryEntry(match, metadata: {...metadata, 'historyAccuracyVersion': 'legacy'}, playerSide: Side.white).playerAccuracy, isNull);
    expect(GameHistoryEntry(match, metadata: {...metadata, 'blackAccuracy': 101}, playerSide: Side.black).playerAccuracy, isNull);
  });

  test('AI history uses the actual display name and retains stable profile identity', () {
    final entry = GameHistoryEntry.fromServer({
      'id': 'ai-display', 'status': 'completed', 'whiteUserId': 'human',
      'mode': 'ranked_online', 'createdAt': '2026-12-26T00:00:00Z',
      'participants': {
        'white': {'id': 'human', 'username': 'real_handle', 'displayName': 'Human name'},
        'black': {'id': 'ai-id', 'username': 'ai_0207', 'displayName': 'Sam Choudhary', 'isAi': true},
      },
    }, 'human')!;
    expect(entry.participantUsername(Side.black), 'Sam Choudhary');
    expect(entry.participantUsername(Side.white), 'real_handle');
    expect(entry.profileTarget(Side.black)?.id, 'ai-id');
    expect(entry.profileTarget(Side.black)?.isAi, isTrue);
    // Previously saved local games have a real name in their summary, not metadata.
    final old = GameHistoryEntry(sample('old-ai'), playerSide: Side.white,
      metadata: const {'blackUsername': 'ai_0001', 'blackAiIdentityId': 'ai-id'});
    expect(old.participantUsername(Side.black), 'Opponent A');
  });

  test('legacy record with unknown relative result uses its real PGN result', () {
    final summary = StoredMatchSummary(
      id: 'legacy', mode: 'Ranked Online', whiteName: 'A', blackName: 'B',
      result: 'unknown', terminationReason: 'resignation', pgn: '[Result   "0-1"]',
      finalFen: '', uciMoves: const ['e2e4'], playedAt: DateTime.utc(2026),
    );
    expect(GameHistoryEntry(summary).score, '0-1');
  });

  test('server row preserves game result, exact rating, date, opening, moves and side', () {
    final entry = GameHistoryEntry.fromServer({
      'id': 'x',
      'status': 'completed',
      'whiteUserId': 'a',
      'blackUserId': 'b',
      'mode': 'ranked_online',
      'outcome': 'black_win',
      'terminationReason': 'checkmate',
      'timeCategory': 'blitz',
      'timeControlLabel': '3+2',
      'whiteRatingBefore': 974,
      'blackRatingAfter': 1001,
      'ratingDeltaWhite': -12.5,
      'durationSeconds': 300,
      'createdAt': '2026-12-26T00:00:00Z',
      'completedAt': '2026-12-26T00:05:00Z',
      'totalPlies': 56,
      'openingName': 'Scandinavian Defense',
      'ecoCode': 'B01',
      'whiteAccuracy': 68.3,
      'blackAccuracy': 84.5,
      'participants': {
        'white': {'displayName': 'Hari'},
        'black': {'displayName': 'Opponent A'},
      },
      'moves': [
        {'uci': 'e2e4'},
        {'uci': 'd7d5'},
      ],
      'initialFen': Chess.initial.fen,
    }, 'a')!;
    expect(entry.fullMoves, 28);
    expect(entry.score, '0-1');
    expect(entry.relativeResult, 'loss');
    expect(entry.playerSide, Side.white);
    expect(entry.playerLabel(Side.black), 'Opponent A (1001)');
    expect(entry.timeControl, '3+2');
    expect(entry.timeCategory, 'blitz');
    expect(entry.eco, 'B01');
    expect(entry.opening, 'Scandinavian Defense');
    expect(entry.ratingDelta, -12.5);
    expect(entry.number('whiteAccuracy'), 68.3);
    expect(entry.durationSeconds, 300);
  });

  testWidgets(
    'mobile game card displays names, ratings, result, opening and move count',
    (tester) async {
      final entry = GameHistoryEntry.fromServer({
        'id': 'game',
        'status': 'completed',
        'whiteUserId': 'a',
        'blackUserId': 'b',
        'mode': 'ranked_online',
        'outcome': 'black_win',
        'terminationReason': 'checkmate',
        'timeCategory': 'blitz',
        'timeControlLabel': '3+2',
        'whiteRatingBefore': 974,
        'blackRatingAfter': 1001,
        'ratingDeltaWhite': -12.5,
        'completedAt': '2026-12-26T00:05:00Z',
        'totalPlies': 56,
        'openingName': 'Scandinavian Defense',
        'ecoCode': 'B01',
        'participants': {
          'white': {'displayName': 'Hari'},
          'black': {'displayName': 'Opponent A'},
        },
      }, 'a')!;
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GameHistoryCard(entry: entry, onTap: () => tapped = true),
          ),
        ),
      );
      expect(find.text('0-1'), findsOneWidget);
      expect(find.textContaining('3+2'), findsOneWidget);
      expect(find.textContaining('28 moves'), findsOneWidget);
      expect(find.textContaining('Opponent A (1001)'), findsOneWidget);
      expect(find.textContaining('B01'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('0-1'));
      expect(tapped, isTrue);
    },
  );

  testWidgets('history names use stable human and AI IDs without opening game details', (tester) async {
    final entry = GameHistoryEntry.fromServer({
      'id': 'ai-match',
      'status': 'completed',
      'whiteUserId': null,
      'blackUserId': 'human-b',
      'mode': 'ranked_online',
      'aiIdentityId': 'ai-unique',
      'createdAt': '2026-12-26T00:00:00Z',
      'participants': {
        'white': {'id': 'ai-unique', 'displayName': 'Same name', 'isAi': true},
        'black': {'id': 'human-b', 'displayName': 'Same name', 'isAi': false},
      },
    }, 'human-b')!;
    int rowTaps = 0;
    final opened = <HistoryProfileTarget>[];
    await tester.pumpWidget(MaterialApp(home:Scaffold(
      body: GameHistoryCard(entry:entry,onTap:()=>rowTaps++,onOpenProfile:opened.add),
    )));
    await tester.tap(find.byKey(const ValueKey('history-profile-white')));
    await tester.tap(find.byKey(const ValueKey('history-profile-black')));
    expect(opened.map((p)=>p.id), ['ai-unique','human-b']);
    expect(opened.map((p)=>p.isAi), [true,false]);
    expect(rowTaps,0);
    await tester.tap(find.text(entry.score));
    expect(rowTaps,1);
    expect(tester.takeException(),isNull);
  });

  testWidgets('history has both identity placeholders and never invents an unknown flag', (tester) async {
    final entry = GameHistoryEntry.local(
      sample('local-old',metadata:{
        'whiteCountryCode':'IN', 'blackAiIdentityId':'ai-identity',
      }), username:'Hari',displayName:'',
    );
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:GameHistoryCard(
      entry:entry, isOwn:false, currentPlayerCountryCode:'US',
    ))));
    expect(find.byKey(const ValueKey('history-avatar-white')),findsOneWidget);
    expect(find.byKey(const ValueKey('history-avatar-black')),findsOneWidget);
    final whiteFlag = tester.widget<CountryFlagWidget>(find.byKey(const ValueKey('history-country-white')));
    final blackFlag = tester.widget<CountryFlagWidget>(find.byKey(const ValueKey('history-country-black')));
    expect(whiteFlag.countryCode,'IN', reason:'public record must not show current viewer country');
    expect(blackFlag.countryCode,isNull, reason:'missing flag stays neutral');
    expect(find.byIcon(Icons.smart_toy_outlined),findsOneWidget);
    expect(find.textContaining('· AI'),findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.takeException(),isNull);
  });

  test('legacy/local unknown bot names are not profile IDs; merge respects server missing IDs', () {
    final local = GameHistoryEntry.local(
      sample('x',metadata:{'whiteUserId':'a','blackAiIdentityId':'stale-ai'}),
      username:'Hari',displayName:'',
    );
    expect(local.profileTarget(Side.white)?.id,'a');
    expect(local.profileTarget(Side.black)?.id,'stale-ai');
    final remote = GameHistoryEntry.fromServer({
      'id':'x', 'status':'completed', 'whiteUserId':'a', 'blackUserId':null,
      'mode':'bot_campaign', 'botId':'bot_X', 'createdAt':'2026-12-26T00:00:00Z',
      'participants':{'white':{'displayName':'Hari','id':'a'},'black':{'displayName':'Opponent A','isAi':true}},
    },'a')!;
    final merged=mergeGameHistory([local],[remote]).single;
    expect(merged.profileTarget(Side.white)?.id,'a');
    expect(merged.profileTarget(Side.black),isNull);
    final offline=GameHistoryEntry.local(sample('offline'),username:'Hari',displayName:'');
    expect(offline.profileTarget(Side.white),isNull);
    expect(offline.profileTarget(Side.black),isNull);
  });

  test('server merge preserves local replay, aliases and unknown campaign identity', () {
    final local = GameHistoryEntry.local(
      sample(
        'x',
        metadata: {'playerColor': 'white', 'timeControlLabel': '3+2'},
      ),
      username: 'Hari',
      displayName: '',
    );
    final server = GameHistoryEntry.fromServer({
      'id': 'x',
      'status': 'completed',
      'whiteUserId': 'a',
      'blackUserId': null,
      'mode': 'bot_campaign',
      'botId': 'bot_X',
      'outcome': 'black_win',
      'createdAt': '2026-12-26T00:00:00Z',
      'participants': {
        'black': {'displayName': 'Opponent'},
      },
    }, 'a')!;
    final merged = mergeGameHistory([local], [server]).single;
    expect(merged.match.blackName, 'Opponent A');
    expect(merged.match.uciMoves, local.match.uciMoves);
    expect(merged.timeControl, '3+2');
    expect(merged.eco, 'B01');
    expect(merged.ratingDelta, isNull);
    expect(
      GameHistoryEntry.fromServer({'id': 'x', 'status': 'active'}, 'a'),
      isNull,
    );
  });

  test('DB paging preserves all owner-scoped matches and ignores malformed optional metadata', () async {
    final db = LocalDriftDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    for (var i = 0; i < 105; i++) {
      await db.saveMatch(
        sample(
          'a-$i',
          metadata: {'playerColor': 'white', 'timeControlLabel': '3+2'},
        ),
        ownerKey: 'user:a',
      );
    }
    await db.saveMatch(sample('b'), ownerKey: 'user:b');
    final first = await db.loadMatches(ownerKey: 'user:a', limit: 50);
    final second = await db.loadMatches(
      ownerKey: 'user:a',
      limit: 50,
      offset: 50,
    );
    final last = await db.loadMatches(
      ownerKey: 'user:a',
      limit: 50,
      offset: 100,
    );
    expect({
      ...first.map((m) => m.id),
      ...second.map((m) => m.id),
      ...last.map((m) => m.id),
    }, hasLength(105));
    expect((await db.loadMatches(ownerKey: 'user:b')).single.id, 'b');
    await db.customStatement(
      "UPDATE local_matches SET history_json='invalid' WHERE id='a-0'",
    );
    final rows = await db.loadMatches(ownerKey: 'user:a', limit: 110);
    expect(rows, hasLength(105));
    expect(rows.firstWhere((m) => m.id == 'a-0').historyMetadata, isEmpty);
    expect(rows.firstWhere((m) => m.id == 'a-1').playerColor, 'white');
  });

  test('v4 database migration keeps existing game when metadata column added', () async {
    final dir = await io.Directory.systemTemp.createTemp('history-migration');
    final file = io.File('${dir.path}/history.sqlite');
    var db = LocalDriftDatabase(NativeDatabase(file));
    // Construct an actual v4-shaped table from the current schema, then
    // reopen with v5 to exercise the upgrade path and preserve legacy records.
    await db.saveMatch(sample('before'), ownerKey: 'user:a');
    await db.customStatement(
      'ALTER TABLE local_matches DROP COLUMN history_json',
    );
    await db.customStatement('PRAGMA user_version = 4');
    await db.close();
    db = LocalDriftDatabase(NativeDatabase(file));
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
    final loaded = (await db.loadMatches(ownerKey: 'user:a')).single;
    expect(loaded.id, 'before');
    expect(loaded.historyMetadata, isEmpty);
    expect(await db.loadMatches(ownerKey: 'user:b'), isEmpty);
    await db.saveMatch(
      sample('after', metadata: {'timeControlLabel': '3+2'}),
      ownerKey: 'user:a',
    );
    expect(
      (await db.loadMatches(ownerKey: 'user:a'))
          .firstWhere((m) => m.id == 'after')
          .historyMetadata['timeControlLabel'],
      '3+2',
    );
  });
}
