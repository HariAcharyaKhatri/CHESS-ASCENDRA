import 'package:material_ui/material_ui.dart';

/// Lightweight original layered vector scenery for the three campaign chapters
/// (zero raster background packs). Wrapped in a `RepaintBoundary` so static
/// scenery never repaints during token movement or interaction.
///
/// Chapter 0 (100–1400 Elo): Verdant Highlands & Morning Citadel
/// Chapter 1 (1500–2300 Elo): Ember Peaks & Dusk Fortress
/// Chapter 2 (2400–3200 Elo): Celestial Starvault & Astral Spires
class ChapterSceneryView extends StatelessWidget {
  final int chapterIndex;
  final bool isMap;
  final bool highContrast;

  const ChapterSceneryView({
    super.key,
    required this.chapterIndex,
    this.isMap = false,
    this.highContrast = false,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: _ChapterSceneryPainter(
          chapterIndex: chapterIndex.clamp(0, 2),
          isMap: isMap,
          highContrast: highContrast,
        ),
      ),
    );
  }
}

class _ChapterSceneryPainter extends CustomPainter {
  final int chapterIndex;
  final bool isMap;
  final bool highContrast;

  const _ChapterSceneryPainter({
    required this.chapterIndex,
    required this.isMap,
    required this.highContrast,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    if (highContrast) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = const Color(0xFF0A0F14),
      );
      return;
    }

    final w = size.width;
    final h = size.height;
    final vw = 400.0;
    final vh = isMap ? 520.0 : 226.0;
    final sx = w / vw;
    final sy = h / vh;

    canvas.save();
    canvas.scale(sx, sy);

    switch (chapterIndex) {
      case 0:
        _paintHighlands(canvas, vw, vh);
      case 1:
        _paintEmberPeaks(canvas, vw, vh);
      default:
        _paintStarvault(canvas, vw, vh);
    }

    canvas.restore();
  }

  void _paintHighlands(Canvas canvas, double vw, double vh) {
    final skyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF23617A),
          Color(0xFF78BDB9),
          Color(0xFFFFC784),
          Color(0xFF37857F),
          Color(0xFF133D4A),
        ],
        stops: [0.0, 0.29, 0.43, 0.74, 1.0],
      ).createShader(Rect.fromLTWH(0, 0, vw, vh));
    canvas.drawRect(Rect.fromLTWH(0, 0, vw, vh), skyPaint);

    // Warm sun & halo
    canvas.drawCircle(
      const Offset(274, 91),
      61,
      Paint()..color = const Color(0xFFFFE1A2).withValues(alpha: 0.22),
    );
    canvas.drawCircle(const Offset(274, 91), 46, Paint()..color = const Color(0xFFFFDF9C));

    // Soft clouds
    final cloudPaint = Paint()..color = const Color(0xFFFCF5D7).withValues(alpha: 0.50);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(63, 49, 82, 6), const Radius.circular(3)), cloudPaint);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(310, 77, 90, 6), const Radius.circular(3)), cloudPaint);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(125, 90, 116, 5), const Radius.circular(3)), cloudPaint);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(166, 35, 62, 4), const Radius.circular(2)), cloudPaint);

    // Far peaks
    final farPeaks = Path()
      ..moveTo(0, 92)
      ..lineTo(45, 117)
      ..lineTo(110, 66)
      ..lineTo(140, 105)
      ..lineTo(163, 97)
      ..lineTo(200, 118)
      ..lineTo(235, 86)
      ..lineTo(282, 123)
      ..lineTo(353, 54)
      ..lineTo(400, 92)
      ..lineTo(400, vh)
      ..lineTo(0, vh)
      ..close();
    canvas.drawPath(farPeaks, Paint()..color = const Color(0xFF568799));

    // Snow caps
    final snowPaint = Paint()..color = const Color(0xFFBEDBCD);
    canvas.drawPath(
      Path()
        ..moveTo(75, 94)
        ..lineTo(110, 66)
        ..lineTo(140, 105)
        ..lineTo(111, 85)
        ..lineTo(103, 91)
        ..lineTo(99, 84)
        ..close(),
      snowPaint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(317, 89)
        ..lineTo(353, 54)
        ..lineTo(392, 85)
        ..lineTo(365, 72)
        ..lineTo(367, 84)
        ..lineTo(351, 70)
        ..close(),
      snowPaint,
    );

    // Mid mountains
    canvas.drawPath(
      Path()
        ..moveTo(0, 128)
        ..lineTo(45, 95)
        ..lineTo(105, 140)
        ..lineTo(138, 112)
        ..lineTo(191, 155)
        ..lineTo(256, 113)
        ..lineTo(286, 136)
        ..lineTo(335, 108)
        ..lineTo(400, 115)
        ..lineTo(400, vh)
        ..lineTo(0, vh)
        ..close(),
      Paint()..color = const Color(0xFF397687),
    );

    // Rolling highland valley
    canvas.drawPath(
      Path()
        ..moveTo(0, 99)
        ..quadraticBezierTo(69, 109, 113, 147)
        ..lineTo(175, 130)
        ..lineTo(249, 168)
        ..lineTo(344, 120)
        ..lineTo(400, 90)
        ..lineTo(400, vh)
        ..lineTo(0, vh)
        ..close(),
      Paint()..color = const Color(0xFF23586A),
    );

    // Distant citadel silhouette
    _drawCitadel(
      canvas,
      dx: isMap ? 195 : 230,
      dy: isMap ? 38 : 54,
      bodyColor: const Color(0xFF1C4A5B),
      flagColor: const Color(0xFFF79556),
      windowColor: const Color(0xFFFFD593),
    );

    // Foreground terraces
    canvas.drawPath(
      Path()
        ..moveTo(0, 132)
        ..quadraticBezierTo(120, 184, 180, 146)
        ..quadraticBezierTo(290, 100, 400, 109)
        ..lineTo(400, vh)
        ..lineTo(0, vh)
        ..close(),
      Paint()..color = const Color(0xFF1F5760),
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, 142)
        ..quadraticBezierTo(66, 107, 203, 170)
        ..quadraticBezierTo(310, 210, 400, 128)
        ..lineTo(400, vh)
        ..lineTo(0, vh)
        ..close(),
      Paint()..color = const Color(0xFF194856),
    );

    if (isMap) {
      canvas.drawPath(
        Path()
          ..moveTo(0, 166)
          ..quadraticBezierTo(94, 211, 200, 184)
          ..quadraticBezierTo(300, 157, 400, 140)
          ..lineTo(400, vh)
          ..lineTo(0, vh)
          ..close(),
        Paint()..color = const Color(0xFF236269),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0, 253)
          ..quadraticBezierTo(186, 148, 400, 272)
          ..lineTo(400, vh)
          ..lineTo(0, vh)
          ..close(),
        Paint()..color = const Color(0xFF337875),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0, 287)
          ..quadraticBezierTo(235, 402, 400, 250)
          ..lineTo(400, vh)
          ..lineTo(0, vh)
          ..close(),
        Paint()..color = const Color(0xFF246062),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0, 439)
          ..quadraticBezierTo(108, 318, 400, 420)
          ..lineTo(400, vh)
          ..lineTo(0, vh)
          ..close(),
        Paint()..color = const Color(0xFF1B5258),
      );
      // Winding highland river
      canvas.drawPath(
        Path()
          ..moveTo(168, 180)
          ..quadraticBezierTo(245, 196, 210, 235)
          ..quadraticBezierTo(175, 274, 210, 313)
          ..quadraticBezierTo(245, 352, 211, 392)
          ..quadraticBezierTo(180, 440, 249, vh)
          ..lineTo(154, vh)
          ..quadraticBezierTo(200, 500, 179, 436)
          ..quadraticBezierTo(165, 380, 189, 328)
          ..quadraticBezierTo(212, 285, 192, 246)
          ..quadraticBezierTo(172, 206, 168, 180)
          ..close(),
        Paint()..color = const Color(0xFF66B3A8).withValues(alpha: 0.55),
      );
    }

    _drawPines(canvas, const Color(0xFF103B43), const Color(0xFF164B4B));
  }

  void _paintEmberPeaks(Canvas canvas, double vw, double vh) {
    final skyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF1C1F3A),
          Color(0xFF53304A),
          Color(0xFFD17A54),
          Color(0xFF4F2B36),
          Color(0xFF1A1E2B),
        ],
        stops: [0.0, 0.28, 0.45, 0.72, 1.0],
      ).createShader(Rect.fromLTWH(0, 0, vw, vh));
    canvas.drawRect(Rect.fromLTWH(0, 0, vw, vh), skyPaint);

    // Dusk sun glow
    canvas.drawCircle(
      const Offset(136, 98),
      66,
      Paint()..color = const Color(0xFFFFB273).withValues(alpha: 0.18),
    );
    canvas.drawCircle(const Offset(136, 98), 40, Paint()..color = const Color(0xFFFFC078));

    // Distant jagged basalt spires
    canvas.drawPath(
      Path()
        ..moveTo(0, 128)
        ..lineTo(38, 74)
        ..lineTo(68, 110)
        ..lineTo(118, 88)
        ..lineTo(172, 122)
        ..lineTo(224, 62)
        ..lineTo(256, 102)
        ..lineTo(306, 52)
        ..lineTo(348, 98)
        ..lineTo(400, 70)
        ..lineTo(400, vh)
        ..lineTo(0, vh)
        ..close(),
      Paint()..color = const Color(0xFF43293A),
    );

    _drawCitadel(
      canvas,
      dx: 245,
      dy: isMap ? 44 : 58,
      bodyColor: const Color(0xFF281C2B),
      flagColor: const Color(0xFFF7C971),
      windowColor: const Color(0xFFFFAD5E),
    );

    canvas.drawPath(
      Path()
        ..moveTo(0, 148)
        ..quadraticBezierTo(112, 116, 215, 162)
        ..quadraticBezierTo(315, 198, 400, 128)
        ..lineTo(400, vh)
        ..lineTo(0, vh)
        ..close(),
      Paint()..color = const Color(0xFF2F2031),
    );

    if (isMap) {
      canvas.drawPath(
        Path()
          ..moveTo(0, 232)
          ..quadraticBezierTo(140, 172, 400, 250)
          ..lineTo(400, vh)
          ..lineTo(0, vh)
          ..close(),
        Paint()..color = const Color(0xFF3A2533),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0, 326)
          ..quadraticBezierTo(230, 412, 400, 290)
          ..lineTo(400, vh)
          ..lineTo(0, vh)
          ..close(),
        Paint()..color = const Color(0xFF261D2C),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0, 428)
          ..quadraticBezierTo(140, 344, 400, 422)
          ..lineTo(400, vh)
          ..lineTo(0, vh)
          ..close(),
        Paint()..color = const Color(0xFF1B1927),
      );
      // Warm lava/ember ravine seam
      canvas.drawPath(
        Path()
          ..moveTo(188, 196)
          ..quadraticBezierTo(240, 256, 186, 320)
          ..quadraticBezierTo(142, 380, 206, vh)
          ..lineTo(192, vh)
          ..quadraticBezierTo(132, 380, 174, 320)
          ..quadraticBezierTo(226, 256, 180, 196)
          ..close(),
        Paint()..color = const Color(0xFFE58C4E).withValues(alpha: 0.42),
      );
    }

    _drawPines(canvas, const Color(0xFF1B1624), const Color(0xFF251A2A));
  }

  void _paintStarvault(Canvas canvas, double vw, double vh) {
    final skyPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF0A1426),
          Color(0xFF1D284D),
          Color(0xFF3E356B),
          Color(0xFF1E324B),
          Color(0xFF0D1D29),
        ],
        stops: [0.0, 0.28, 0.50, 0.78, 1.0],
      ).createShader(Rect.fromLTWH(0, 0, vw, vh));
    canvas.drawRect(Rect.fromLTWH(0, 0, vw, vh), skyPaint);

    // Subtle deterministic starfield
    final starPaint = Paint()..color = const Color(0xFFF4F5ED).withValues(alpha: 0.65);
    for (int i = 0; i < 36; i++) {
      final sx = ((i * 89 + 23) % 380) + 10.0;
      final sy = ((i * 47 + 13) % (isMap ? 185 : 110)) + 8.0;
      canvas.drawCircle(Offset(sx, sy), (i % 3 == 0) ? 1.8 : 1.0, starPaint);
    }

    // Soft aurora ribbon
    canvas.drawPath(
      Path()
        ..moveTo(0, 96)
        ..quadraticBezierTo(110, 46, 212, 86)
        ..quadraticBezierTo(300, 120, 400, 62)
        ..lineTo(400, 118)
        ..quadraticBezierTo(295, 162, 195, 116)
        ..quadraticBezierTo(98, 86, 0, 128)
        ..close(),
      Paint()..color = const Color(0xFF80E3CF).withValues(alpha: 0.14),
    );

    // Crescent halo & moon
    canvas.drawCircle(
      const Offset(292, 74),
      44,
      Paint()..color = const Color(0xFFF7C971).withValues(alpha: 0.15),
    );
    canvas.drawCircle(const Offset(292, 74), 24, Paint()..color = const Color(0xFFFBE0A6));
    canvas.drawCircle(const Offset(301, 68), 21, Paint()..color = const Color(0xFF1A2546));

    // Distant celestial spires & terraces
    canvas.drawPath(
      Path()
        ..moveTo(0, 138)
        ..lineTo(54, 108)
        ..lineTo(124, 136)
        ..lineTo(192, 84)
        ..lineTo(240, 126)
        ..lineTo(316, 98)
        ..lineTo(400, 132)
        ..lineTo(400, vh)
        ..lineTo(0, vh)
        ..close(),
      Paint()..color = const Color(0xFF202A4B),
    );

    _drawCitadel(
      canvas,
      dx: 196,
      dy: isMap ? 32 : 48,
      bodyColor: const Color(0xFF15223B),
      flagColor: const Color(0xFF80E3CF),
      windowColor: const Color(0xFFF7C971),
    );

    if (isMap) {
      canvas.drawPath(
        Path()
          ..moveTo(0, 218)
          ..quadraticBezierTo(180, 152, 400, 232)
          ..lineTo(400, vh)
          ..lineTo(0, vh)
          ..close(),
        Paint()..color = const Color(0xFF1B2B47),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0, 314)
          ..quadraticBezierTo(215, 396, 400, 278)
          ..lineTo(400, vh)
          ..lineTo(0, vh)
          ..close(),
        Paint()..color = const Color(0xFF13263A),
      );
      canvas.drawPath(
        Path()
          ..moveTo(0, 426)
          ..quadraticBezierTo(140, 342, 400, 420)
          ..lineTo(400, vh)
          ..lineTo(0, vh)
          ..close(),
        Paint()..color = const Color(0xFF0E2030),
      );
      // Shimmering astral river path
      canvas.drawPath(
        Path()
          ..moveTo(192, 178)
          ..quadraticBezierTo(246, 230, 198, 294)
          ..quadraticBezierTo(154, 360, 212, 426)
          ..quadraticBezierTo(234, 474, 218, vh)
          ..lineTo(176, vh)
          ..quadraticBezierTo(198, 466, 178, 412)
          ..quadraticBezierTo(136, 352, 178, 290)
          ..quadraticBezierTo(220, 232, 180, 178)
          ..close(),
        Paint()..color = const Color(0xFF80E3CF).withValues(alpha: 0.22),
      );
    }
  }

  void _drawCitadel(
    Canvas canvas, {
    required double dx,
    required double dy,
    required Color bodyColor,
    required Color flagColor,
    required Color windowColor,
  }) {
    canvas.save();
    canvas.translate(dx, dy);
    final keep = Path()
      ..moveTo(-48, 96)
      ..lineTo(-48, 69)
      ..lineTo(-41, 69)
      ..lineTo(-41, 43)
      ..lineTo(-46, 43)
      ..lineTo(-35, 22)
      ..lineTo(-25, 43)
      ..lineTo(-29, 43)
      ..lineTo(-29, 59)
      ..lineTo(-14, 59)
      ..lineTo(-14, 24)
      ..lineTo(-18, 24)
      ..lineTo(-6, 0)
      ..lineTo(6, 24)
      ..lineTo(2, 24)
      ..lineTo(2, 50)
      ..lineTo(8, 50)
      ..lineTo(8, 36)
      ..lineTo(6, 36)
      ..lineTo(14, 22)
      ..lineTo(22, 36)
      ..lineTo(19, 36)
      ..lineTo(19, 60)
      ..lineTo(27, 60)
      ..lineTo(27, 44)
      ..lineTo(23, 44)
      ..lineTo(33, 23)
      ..lineTo(44, 44)
      ..lineTo(40, 44)
      ..lineTo(40, 96)
      ..close();
    canvas.drawPath(keep, Paint()..color = bodyColor);
    canvas.drawLine(
      const Offset(-6, 9),
      const Offset(-6, -9),
      Paint()
        ..color = bodyColor
        ..strokeWidth = 2,
    );
    canvas.drawPath(
      Path()
        ..moveTo(-6, -9)
        ..lineTo(13, -6)
        ..lineTo(-6, -3)
        ..close(),
      Paint()..color = flagColor,
    );
    final winPaint = Paint()
      ..color = windowColor
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.square;
    canvas.drawLine(const Offset(-36, 50), const Offset(-36, 56), winPaint);
    canvas.drawLine(const Offset(-7, 26), const Offset(-7, 32), winPaint);
    canvas.drawLine(const Offset(12, 32), const Offset(12, 37), winPaint);
    canvas.drawLine(const Offset(33, 35), const Offset(33, 42), winPaint);
    canvas.restore();
  }

  void _drawPines(Canvas canvas, Color darkTree, Color lightTree) {
    final pDark = Paint()..color = darkTree;
    final pLight = Paint()..color = lightTree;
    for (int i = 0; i < 42; i++) {
      final x = ((i * 67 + 17) % 400).toDouble();
      final y = isMap
          ? (216 + (x - 200).abs() * 0.48 + (i * 17 % 248))
          : (175 + (x - 200).abs() * 0.15 + (i * 29 % 39));
      if (isMap && x > 70 && x < 330 && i % 3 != 0) continue;
      final sc = 0.25 + (i % 8) * 0.095;
      canvas.save();
      canvas.translate(x, y);
      canvas.scale(sc);
      final tree = Path()
        ..moveTo(0, -55)
        ..lineTo(-11, -29)
        ..lineTo(-6, -29)
        ..lineTo(-17, -13)
        ..lineTo(-10, -13)
        ..lineTo(-21, 1)
        ..lineTo(21, 1)
        ..lineTo(10, -13)
        ..lineTo(17, -13)
        ..lineTo(6, -29)
        ..lineTo(11, -29)
        ..close();
      canvas.drawPath(tree, i.isEven ? pLight : pDark);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ChapterSceneryPainter old) =>
      old.chapterIndex != chapterIndex ||
      old.isMap != isMap ||
      old.highContrast != highContrast;
}
