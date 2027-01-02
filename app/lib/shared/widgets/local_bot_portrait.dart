import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';

/// Offline bot portrait: renders bundled 320×320 WebP illustration when
/// available, with a deterministic vector fallback if an asset is missing.
class LocalBotPortrait extends StatelessWidget {
  final int seed;
  final double size;
  final String? assetPath;
  const LocalBotPortrait({
    super.key,
    required this.seed,
    required this.size,
    this.assetPath,
  });

  static const _backdrops = [
    Color(0xff386d65), Color(0xff8e604b), Color(0xff665c83),
    Color(0xff436984), Color(0xff836344), Color(0xff486b52),
  ];

  Widget _fallback() => CustomPaint(
    painter: _PortraitPainter(seed, _backdrops[seed % _backdrops.length]),
  );

  @override
  Widget build(BuildContext context) {
    final path = assetPath;
    final decodePx = (size * 2).round().clamp(64, 320);
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * .08),
        child: SizedBox.square(
          dimension: size,
          child: path == null || path.isEmpty
              ? _fallback()
              : Image.asset(
                  path,
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  cacheWidth: decodePx,
                  cacheHeight: decodePx,
                  filterQuality: FilterQuality.medium,
                  frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : _fallback(),
                  errorBuilder: (_, _, _) => _fallback(),
                ),
        ),
      ),
    );
  }
}

class _PortraitPainter extends CustomPainter {
  final int seed;
  final Color backdrop;
  const _PortraitPainter(this.seed, this.backdrop);
  static const skins = [
    Color(0xffc58b64), Color(0xffa96848), Color(0xffe0ad86),
    Color(0xff86543d), Color(0xffd49a70),
  ];
  static const shirts = [
    Color(0xff538db0), Color(0xffbd7154), Color(0xff6d8b68),
    Color(0xffbba15f), Color(0xff8677ac),
  ];
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100, size.height / 100);
    final p = Paint()..isAntiAlias = true;
    void oval(double x, double y, double w, double h, Color c) {
      p.color = c;
      canvas.drawOval(Rect.fromLTWH(x, y, w, h), p);
    }
    void line(double x, double y, double x2, double y2, Color c, double width) {
      p..color = c..strokeWidth = width..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(x,y), Offset(x2,y2), p);
    }
    final skin = skins[seed % skins.length];
    final hair = seed % 4 == 0 ? const Color(0xff51372d) : const Color(0xff29252b);
    p.shader = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
      colors: [Color.lerp(backdrop, Colors.white, .15)!, backdrop]).createShader(const Rect.fromLTWH(0,0,100,100));
    canvas.drawRect(const Rect.fromLTWH(0,0,100,100), p);
    p.shader = null;
    if (seed % 3 == 0) oval(21, 10, 58, 76, hair);
    oval(7, 73, 86, 56, shirts[seed % shirts.length]);
    p.color = skin;
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(42, 61, 16, 23), const Radius.circular(6)), p);
    oval(26, 37, 10, 15, skin); oval(64, 37, 10, 15, skin);
    oval(31, 19, 38, 52, skin);
    oval(28, 13, 44, 26, hair);
    if (seed % 2 == 0) {
      oval(30, 18, 25, 15, hair);
    } else {
      oval(46, 16, 25, 15, hair);
    }
    line(37, 39, 44, 38, hair, 2); line(56, 38, 63, 39, hair, 2);
    oval(39, 42, 4, 5, hair); oval(57, 42, 4, 5, hair);
    line(50, 45, 48, 52, const Color(0xffa86c50), 1.5);
    line(44, 58, 55, 58, const Color(0xff75483b), 2);
    if (seed % 4 == 1) {
      p..color = hair..style = PaintingStyle.stroke..strokeWidth = 1.7;
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(35,40,12,9), const Radius.circular(3)), p);
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(53,40,12,9), const Radius.circular(3)), p);
      p.style = PaintingStyle.fill;
      line(47, 43, 53, 43, hair, 1.5);
    }
    if (seed % 5 == 2) {
      // Beard and moustache silhouette, kept below the eyes.
      p.color = hair;
      final beard = Path()..moveTo(34, 53)..quadraticBezierTo(50, 70, 66, 53)
        ..quadraticBezierTo(64, 71, 50, 75)..quadraticBezierTo(36, 71, 34, 53)..close();
      canvas.drawPath(beard, p);
      line(43, 56, 57, 56, hair, 3);
    }
    if (seed % 6 == 3) {
      // A contrasting cap gives some silhouettes a different outline.
      p.color = shirts[(seed + 2) % shirts.length];
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(27, 11, 46, 19), const Radius.circular(10)), p);
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(25, 26, 55, 5), const Radius.circular(3)), p);
    }
    if (seed % 7 == 0) {
      p.color = const Color(0x22ffffff);
      canvas.drawCircle(const Offset(50,88), math.min(3.0, 3.0), p);
    }
  }
  @override
  bool shouldRepaint(covariant _PortraitPainter oldDelegate) => oldDelegate.seed != seed || oldDelegate.backdrop != backdrop;
}
