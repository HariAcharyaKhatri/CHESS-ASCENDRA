import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/domain/services/online_clock_snapshot.dart';

void main() {
  test('reconnect clocks consume elapsed server time, only for active side', () {
    expect(onlineClockSnapshot(whiteMs: 60000, blackMs: 50000, whiteTurn: true,
      running: true, serverTimestampMs: 10000, lastMoveAtMs: 7000), (white: 57000, black: 50000));
    expect(onlineClockSnapshot(whiteMs: 1000, blackMs: 2000, whiteTurn: false,
      running: true, serverTimestampMs: 10000, lastMoveAtMs: 7000), (white: 1000, black: 0));
    expect(onlineClockSnapshot(whiteMs: 1000, blackMs: 2000, whiteTurn: false,
      running: false, serverTimestampMs: 10000, lastMoveAtMs: 7000), (white: 1000, black: 2000));
    expect(onlineClockSnapshot(whiteMs: 1000, blackMs: 2000, whiteTurn: true,
      running: true, serverTimestampMs: null, lastMoveAtMs: 7000), (white: 1000, black: 2000));
  });
}
