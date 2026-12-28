import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/features/online/online_gameplay_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pending visual move is immediate, legal and does not mutate authority', () {
    final game = ChessGameController();
    final originalFen = game.fen;
    final preview = onlineMovePreview(game, 'e2e4');
    expect(preview, isNotNull);
    expect(preview!.fen, isNot(originalFen));
    expect(preview.moves.length, 1);
    expect(game.fen, originalFen);
    expect(game.moves, isEmpty);
    expect(onlineMovePreview(game, 'e2e5'), isNull);
    // On confirmation the authoritative board exactly matches the preview.
    expect(game.playUci('e2e4'), isTrue);
    expect(game.fen, preview.fen);
    expect(game.moves.length, 1);
  });
  test('draw revisions reject delayed offers and snapshots after decline', () {
    final decline = onlineDrawSnapshot({
      'matchId': 'a', 'revision': 9, 'drawOfferedBy': null,
    }, matchId: 'a', lastRevision: 8, lastPly: 10,
      terminal: false, offered: false);
    expect(decline, isNotNull);
    expect(decline!['drawOfferedBy'], isNull);
    expect(decline['revision'], 9);
    expect(onlineSnapshotIsStale({
      'status': 'active', 'revision': 8, 'plyCount': 10, 'drawOfferedBy': 'A',
    }, 9, 10), isTrue);
    expect(onlineDrawSnapshot({
      'matchId': 'a', 'revision': 8, 'drawOfferedBy': 'A',
    }, matchId: 'a', lastRevision: 9, lastPly: 10,
      terminal: false, offered: true), isNull);
    expect(onlineDrawSnapshot({
      'matchId': 'b', 'revision': 10, 'drawOfferedBy': 'A',
    }, matchId: 'a', lastRevision: 9, lastPly: 10,
      terminal: false, offered: true), isNull);
    expect(onlineDrawSnapshot({
      'matchId': 'a', 'revision': 10, 'drawOfferedBy': 'A',
    }, matchId: 'a', lastRevision: 9, lastPly: 10,
      terminal: true, offered: true), isNull);
    expect(onlineDrawSnapshot({
      'match': {'id': 'a', 'revision': 10, 'drawOfferedBy': 'A'},
    }, matchId: 'a', lastRevision: 9, lastPly: 10,
      terminal: false, offered: true)?['drawOfferedBy'], 'A');
  });
}
