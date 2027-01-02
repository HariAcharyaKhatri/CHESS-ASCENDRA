import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/domain/ai/gm_repertoire.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/models/local_bot_draft.dart';
import 'package:chess_ascendra/domain/models/local_bot_roster.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('offline draft round trips side, clocks and assistance', () {
    const draft = LocalBotDraft(id: 'game', botId: 'local-test', side: 'black',
      startedAt: '2027-01-01T00:00:00Z', moves: ['e2e4', 'e7e5'],
      time: TimeControlPreset.untimed, hints: true, takebacks: false,
      whiteMs: 0, blackMs: 0, hintsUsed: 2, takebacksUsed: 1,
      clockHistory: [(white: 1000, black: 900)]);
    final restored = LocalBotDraft.fromJson(draft.toJson())!;
    expect(restored.side, 'black');
    expect(restored.moves, draft.moves);
    expect(restored.clockHistory, draft.clockHistory);
    expect(restored.hintsUsed, 2);
    expect(LocalBotDraft.fromJson({...draft.toJson(), 'side': 'invalid'}), isNull);
    expect(LocalBotDraft.fromJson({...draft.toJson(), 'moves': ['e9e4']}), isNull);
  });

  test('GM books use legal observed moves for each colour', () async {
    final gm = localBotForId('local-pentala-harikrishna')!;
    final game = Chess.fromSetup(Setup.parseFen(Chess.initial.fen));
    final white = await GmRepertoire.choose(profile: gm, fen: game.fen,
      initialFen: Chess.initial.fen, sanHistory: const []);
    expect(white, isNotNull);
    expect(['e2e4', 'd2d4', 'c2c4', 'g1f3'], contains(white!.uci));
    final black = await GmRepertoire.choose(profile: gm,
      fen: 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
      initialFen: Chess.initial.fen, sanHistory: const ['e4']);
    expect(black, isNotNull);
    expect(await GmRepertoire.choose(profile: gm, fen: game.fen,
      initialFen: 'custom', sanHistory: const []), isNull);
  });

  test('GM peaks and named exception are not capped with ordinary bots', () {
    expect(localBotRoster.where((p) => !p.isInfinityBoss && !p.isGrandmaster && p.name != 'Ishani Rajput')
      .every((p) => p.rating < 2600), isTrue);
    expect(localBotForId('local-viswanathan-anand')!.rating, 2817);
    expect(localBotForId('local-ishani-rajput')!.rating, 2500);
    expect(localBotForId('local-kajal-khatri')!.name, 'Kajal');
    expect(localBotForId('local-manish-rana')!.name, 'Manish');
    expect(localBotRoster.firstWhere((p) => p.isInfinityBoss).rating, 3200);
  });
}
