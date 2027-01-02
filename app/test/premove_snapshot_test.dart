import 'package:chess_ascendra/domain/services/premove_queue.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  PremoveSnapshotAction classify({
    bool syncing = false, bool active = true, bool same = false,
    bool extendsOne = true, Side previous = Side.black,
    Side current = Side.white, int? pending, bool matches = false,
  }) => classifyPremoveSnapshot(
    syncing: syncing, active: active, samePosition: same, extendsOnePly: extendsOne,
    previousTurn: previous, currentTurn: current, mySide: Side.white,
    previousPly: 4, pendingPly: pending, pendingPositionMatches: matches,
  );

  test('a fresh opponent snapshot consumes once; duplicates keep the queue', () {
    expect(classify(), PremoveSnapshotAction.consume);
    expect(classify(same: true, extendsOne: false), PremoveSnapshotAction.keep);
    expect(classify(syncing: true), PremoveSnapshotAction.clear);
    expect(classify(extendsOne: false), PremoveSnapshotAction.clear);
    expect(classify(active: false), PremoveSnapshotAction.clear);
  });

  test('pending own move is confirmed without discarding dependent premoves', () {
    expect(classify(pending: 4, matches: true, previous: Side.white, current: Side.black),
      PremoveSnapshotAction.confirmPending);
    expect(classify(pending: 4, same: true, extendsOne: false), PremoveSnapshotAction.keep);
    expect(classify(pending: 4, matches: false), PremoveSnapshotAction.clear);
    expect(classify(previous: Side.white, current: Side.black), PremoveSnapshotAction.clear);
  });
}
