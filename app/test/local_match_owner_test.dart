import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';

void main() {
  test('local history isolates same match ID by account and preserves setup', () async {
    final db = LocalDriftDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const fen = '4k3/8/8/8/8/8/4P3/4K3 w - - 0 42';
    final match = StoredMatchSummary(
      id: 'same-game-id',
      mode: 'Casual Online',
      whiteName: 'White',
      blackName: 'Black',
      result: 'draw',
      terminationReason: 'agreement',
      pgn: '*',
      initialFen: fen,
      finalFen: fen,
      uciMoves: const [],
      whiteArmyId: 'starlight',
      blackArmyId: 'standard',
      playedAt: DateTime.utc(2026),
    );
    await db.saveMatch(match, ownerKey: 'user:A');
    await db.saveMatch(match, ownerKey: 'user:B');
    expect(await db.loadMatches(ownerKey: 'guest'), isEmpty);
    expect(await db.loadMatches(ownerKey: 'user:C'), isEmpty);
    for (final owner in ['user:A', 'user:B']) {
      final stored = (await db.loadMatches(ownerKey: owner)).single;
      expect(stored.initialFen, fen);
      expect(stored.whiteArmyId, 'starlight');
      expect(stored.blackArmyId, 'standard');
    }
  });
}
