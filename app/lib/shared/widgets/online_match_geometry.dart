import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

/// Geometry shared by the public search and live online board. Search replaces
/// contents, not the slots: the arriving match won't resize or move its board.
abstract final class OnlineMatchGeometry {
  static const double headerHeight = 46;
  static const double stripHeight = 36;
  static const double coordinateGutter = 13;
  static const EdgeInsets playerPadding = EdgeInsets.symmetric(horizontal: 12, vertical: 4);
  static const EdgeInsets footerPadding = EdgeInsets.fromLTRB(14, 4, 14, 10);

  static double playerHeight(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context);
    return 8 + math.max(36.0, (scale.scale(13.5) + scale.scale(10.5)) * 1.45);
  }

  static double footerHeight(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context);
    return 14 + math.max(48.0, scale.scale(14) * 1.35 + 22);
  }
}

/// Board and coordinate gutter calculation used by both actual board and
/// empty loading board. Stay inside the constraints even on narrow layouts.
double onlineBoardSide(BoxConstraints constraints, {required bool coordinates}) {
  final width = constraints.maxWidth;
  final height = constraints.hasBoundedHeight ? constraints.maxHeight : width;
  final gutter = coordinates ? OnlineMatchGeometry.coordinateGutter : 0.0;
  final side = math.min(width, height) - gutter;
  return math.max(0.0, coordinates ? math.min(900.0, side) : side);
}
