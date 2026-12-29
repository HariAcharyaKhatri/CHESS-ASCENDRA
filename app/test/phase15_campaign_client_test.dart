import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/data/network/campaign_match_client.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';

void main() {
  group('Phase 15 CampaignMatchClient protocol', () {
    test('submits expectedPly and idempotencyKey without client bot moves', () async {
      final captured = <String, dynamic>{};
      final client = CampaignMatchClient.withHandlers(
        onGet: (path) async => {'matches': []},
        onPost: (path, body) async {
          captured['path'] = path;
          captured['body'] = Map<String, dynamic>.from(body);
          return {
            'duplicate': false,
            'ply': 2,
            'verificationLevel': 'server_authoritative',
            'playerMove': {'uci': 'e2e4'},
            'botMove': {'uci': 'e7e5', 'san': 'e5'},
            'match': {
              'id': 'match-1',
              'status': 'active',
              'currentFen': 'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2',
              'pgn': '1. e4 e5',
              'moves': [
                {'ply': 1, 'uci': 'e2e4'},
                {'ply': 2, 'uci': 'e7e5'},
              ],
            },
          };
        },
      );

      final key = CampaignMatchClient.buildMoveKey(
        matchId: 'match-1',
        expectedPly: 0,
        uci: 'E2E4',
      );
      final res = await client.submitMove(
        botId: 'bot_mochi_100',
        matchId: 'match-1',
        uci: 'E2E4',
        expectedPly: 0,
        idempotencyKey: key,
      );

      expect(captured['path'], '/bots/bot_mochi_100/matches/match-1/move');
      final body = captured['body'] as Map<String, dynamic>;
      expect(body['uci'], 'e2e4');
      expect(body['expectedPly'], 0);
      expect(body['idempotencyKey'], key);
      expect(body.containsKey('botMove'), isFalse);
      expect(body.containsKey('declaredResult'), isFalse);
      expect(res.botMoveUci, 'e7e5');
      expect(res.ply, 2);
      expect(res.verificationLevel, 'server_authoritative');
    });

    test('retries preserve identical idempotency key and parse duplicate flag', () async {
      final seenKeys = <String>[];
      final client = CampaignMatchClient.withHandlers(
        onGet: (_) async => {},
        onPost: (_, body) async {
          seenKeys.add(body['idempotencyKey'].toString());
          return {
            'duplicate': seenKeys.length > 1,
            'ply': 2,
            'verificationLevel': 'server_authoritative',
            'botMove': {'uci': 'c7c5', 'san': 'c5'},
            'match': {'id': 'm-2', 'status': 'active', 'currentFen': '', 'pgn': ''},
          };
        },
      );

      final key = CampaignMatchClient.buildMoveKey(matchId: 'm-2', expectedPly: 0, uci: 'e2e4');
      final r1 = await client.submitMove(botId: 'bot_mochi_100', matchId: 'm-2', uci: 'e2e4', expectedPly: 0, idempotencyKey: key);
      final r2 = await client.submitMove(botId: 'bot_mochi_100', matchId: 'm-2', uci: 'e2e4', expectedPly: 0, idempotencyKey: key);
      expect(seenKeys, [key, key]);
      expect(r1.duplicate, isFalse);
      expect(r2.duplicate, isTrue);
      expect(r1.botMoveUci, r2.botMoveUci);
    });

    test('duplicate keeps receipt ply distinct from current snapshot', () {
      final res = CampaignMoveResult.fromJson({
        'duplicate': true, 'ply': 2, 'receiptPly': 2,
        'match': {'id': 'm', 'moves': List.generate(4, (i) => {'ply': i + 1})},
      });
      expect(res.ply, 4);
      expect(res.receiptPly, 2);
    });

    test('surfaces 503 ENGINE_BUSY cleanly for retry handling', () async {
      final client = CampaignMatchClient.withHandlers(
        onGet: (_) async => {},
        onPost: (_, _) async => throw const ApiException(503, 'Bot engine is busy'),
      );
      expect(
        () => client.submitMove(
          botId: 'bot_mochi_100',
          matchId: 'm-3',
          uci: 'e2e4',
          expectedPly: 0,
          idempotencyKey: 'k-busy-1',
        ),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 503)),
      );
    });

    test('labels offline, custom FEN, and practice distinct from server-verified rewards', () {
      expect(
        CampaignMatchClient.formatRewardSummary(
          isPracticeOnly: false,
          isCustomPosition: true,
          isServerAuthoritative: false,
          xp: 0,
          ap: 0,
        ),
        contains('Custom position'),
      );
      expect(
        CampaignMatchClient.formatRewardSummary(
          isPracticeOnly: true,
          isCustomPosition: false,
          isServerAuthoritative: false,
          xp: 0,
          ap: 0,
        ),
        contains('Practice mode'),
      );
      expect(
        CampaignMatchClient.formatRewardSummary(
          isPracticeOnly: false,
          isCustomPosition: false,
          isServerAuthoritative: false,
          xp: 50,
          ap: 10,
        ),
        contains('Offline provisional'),
      );
      expect(
        CampaignMatchClient.formatRewardSummary(
          isPracticeOnly: false,
          isCustomPosition: false,
          isServerAuthoritative: true,
          xp: 50,
          ap: 10,
        ),
        '+50 XP • +10 AP (server-verified)',
      );
    });

    test('StoredMatchSummary preserves verification metadata across serialization', () {
      final s = StoredMatchSummary(
        id: 'sum-1',
        mode: 'Campaign Conquest',
        whiteName: 'P1',
        blackName: 'Mochi',
        result: '1-0',
        terminationReason: 'Checkmate',
        pgn: '1. e4 e5',
        finalFen: 'fen',
        uciMoves: const ['e2e4', 'e7e5'],
        isVerifiedServer: true,
        isPracticeOnly: false,
        xpDelta: 60,
        apDelta: 20,
        playedAt: DateTime.utc(2026, 12, 25),
      );
      final restored = StoredMatchSummary.fromJson(s.toJson());
      expect(restored.isVerifiedServer, isTrue);
      expect(restored.isPracticeOnly, isFalse);
      expect(restored.xpDelta, 60);
    });
  });
}
