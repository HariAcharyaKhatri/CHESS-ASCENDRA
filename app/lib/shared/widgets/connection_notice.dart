import 'dart:async';
import 'dart:io' show NetworkInterface;
import 'package:material_ui/material_ui.dart';

// A stationary, short-lived notice; unlike a floating snackbar it does not
// slide across the board. Tapping an unavailable action never starts a game.
OverlayEntry? _connectionNotice;
Future<void> showConnectionNotice(BuildContext context) async {
  var message = 'Server unavailable. Please try again later.';
  try {
    final interfaces = await NetworkInterface.list(includeLoopback: false, includeLinkLocal: false)
        .timeout(const Duration(seconds: 1));
    if (interfaces.isEmpty) message = 'No internet connection.';
  } catch (_) {
    message = 'Unable to connect. Check your internet or try again later.';
  }
  if (!context.mounted) return;
  _connectionNotice?.remove();
  _connectionNotice = null;
  final overlay = Overlay.of(context);
  final entry = OverlayEntry(builder: (context) => Positioned(
    left: 20, right: 20, bottom: 80,
    child: IgnorePointer(child: Center(child: Material(
      color: const Color(0xff243639), borderRadius: BorderRadius.circular(12),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Semantics(liveRegion: true, child: Text(
          message,
          textAlign: TextAlign.center, style: const TextStyle(color: Colors.white))),
      ),
    ))),
  ));
  _connectionNotice = entry;
  overlay.insert(entry);
  Timer(const Duration(seconds: 3), () {
    if (identical(_connectionNotice, entry)) {
      entry.remove();
      _connectionNotice = null;
    }
  });
}
