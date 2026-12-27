import '../models/bot_model.dart';

/// Re-anchor to the server's own timestamp on reconnect or a delayed state.
/// Never subtract local wall time from a remote clock.
({int white, int black}) onlineClockSnapshot({
  required int whiteMs, required int blackMs, required bool whiteTurn,
  required bool running, required num? serverTimestampMs, required num? lastMoveAtMs,
}) {
  final elapsed = running && serverTimestampMs != null && lastMoveAtMs != null
      ? (serverTimestampMs - lastMoveAtMs).toInt() : 0;
  return (
    white: consumeClockMs(whiteMs, whiteTurn ? elapsed : 0),
    black: consumeClockMs(blackMs, whiteTurn ? 0 : elapsed),
  );
}
