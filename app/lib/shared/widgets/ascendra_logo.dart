import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/design_tokens.dart';
import '../../domain/relics/relic_system.dart';
import '../../domain/services/asset_resolver.dart';
import 'piece_asset_widget.dart';
import 'square_avatar.dart';

/// Official Chess Ascendra symbol-only brand mark (zero text inside logo).
/// Falls back cleanly to the procedural vector crest if the bitmap is missing.
class AscendraLogoMark extends StatelessWidget {
  final double size;
  final bool showWordmark;
  final bool onLightSurface;
  const AscendraLogoMark({
    super.key,
    this.size = 44,
    this.showWordmark = false,
    this.onLightSurface = false,
  });

  @override
  Widget build(BuildContext context) {
    final mark = Image.asset(
      'assets/icons/ascendra_logo_mark.png',
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _AscendraLogoPainter()),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular((size * 0.22).clamp(4.0, 20.0)),
      child: onLightSurface
          ? Container(
              width: size,
              height: size,
              padding: EdgeInsets.all(size * 0.08),
              color: const Color(0xFF02151B),
              child: mark,
            )
          : mark,
    );
  }
}

class _AscendraLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Charcoal octagonal crest backdrop
    final crest = Path()
      ..moveTo(w * 0.5, h * 0.04)
      ..lineTo(w * 0.92, h * 0.28)
      ..lineTo(w * 0.86, h * 0.78)
      ..lineTo(w * 0.5, h * 0.96)
      ..lineTo(w * 0.14, h * 0.78)
      ..lineTo(w * 0.08, h * 0.28)
      ..close();
    canvas.drawPath(crest, Paint()..color = const Color(0xFF151922));
    canvas.drawPath(
      crest,
      Paint()
        ..color = AscendraColors.gold.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.045,
    );

    // Ascending geometric chevron
    final chevron = Path()
      ..moveTo(w * 0.24, h * 0.58)
      ..lineTo(w * 0.5, h * 0.28)
      ..lineTo(w * 0.76, h * 0.58);
    canvas.drawPath(
      chevron,
      Paint()
        ..color = AscendraColors.gold
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = w * 0.055,
    );

    // Crown cross
    final crossPaint = Paint()..color = AscendraColors.gold;
    canvas.drawRect(Rect.fromCenter(center: Offset(w * 0.5, h * 0.21), width: w * 0.06, height: h * 0.14), crossPaint);
    canvas.drawRect(Rect.fromCenter(center: Offset(w * 0.5, h * 0.20), width: w * 0.16, height: h * 0.055), crossPaint);

    // Stylized King crown silhouette (ivory)
    final crown = Path()
      ..moveTo(w * 0.34, h * 0.44)
      ..lineTo(w * 0.42, h * 0.55)
      ..lineTo(w * 0.5, h * 0.38)
      ..lineTo(w * 0.58, h * 0.55)
      ..lineTo(w * 0.66, h * 0.44)
      ..lineTo(w * 0.62, h * 0.68)
      ..lineTo(w * 0.38, h * 0.68)
      ..close();
    canvas.drawPath(crown, Paint()..color = AscendraColors.ivory);

    // Base plinth (gold)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(w * 0.31, h * 0.72, w * 0.69, h * 0.80),
        Radius.circular(w * 0.03),
      ),
      Paint()..color = AscendraColors.goldSoft,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Lightweight GPU-composited 2.5D perspective bob for Kingdom King portraits.
/// Automatically pauses when reduced-motion / disableAnimations is enabled.
class KingdomDepthEntrance extends StatefulWidget {
  final Widget child;
  final bool enabled;
  const KingdomDepthEntrance({super.key, required this.child, this.enabled = true});

  @override
  State<KingdomDepthEntrance> createState() => _KingdomDepthEntranceState();
}

class _KingdomDepthEntranceState extends State<KingdomDepthEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3600),
  );

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _ctrl.repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = !widget.enabled || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (reduced) return widget.child;
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) {
        final t = (_ctrl.value - 0.5) * 2.0;
        final m = Matrix4.identity()
          ..setEntry(3, 2, 0.0014)
          ..rotateY(t * 0.055)
          ..setTranslationRaw(0.0, t * -2.8, 0.0);
        return Transform(alignment: Alignment.center, transform: m, child: child);
      },
      child: widget.child,
    );
  }
}

/// Compact Relic emblem recognizable at 16–24 dp with optional tooltip/details trigger.
class RelicBadgeWidget extends StatelessWidget {
  final RelicTier tier;
  final double size;
  final bool showTooltip;

  const RelicBadgeWidget({
    super.key,
    required this.tier,
    this.size = 20,
    this.showTooltip = true,
  });

  @override
  Widget build(BuildContext context) {
    final base = parseHexColor(tier.colorHex);
    final accent = parseHexColor(tier.accentHex);

    final badge = SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _RelicPainter(base: base, accent: accent)),
    );

    if (!showTooltip) return badge;
    return Tooltip(
      message: '${tier.name} (${tier.requiredVerifiedWins}+ verified ranked wins)',
      child: badge,
    );
  }
}

class _RelicPainter extends CustomPainter {
  final Color base;
  final Color accent;
  const _RelicPainter({required this.base, required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final diamond = Path()
      ..moveTo(w * 0.5, h * 0.06)
      ..lineTo(w * 0.90, h * 0.5)
      ..lineTo(w * 0.5, h * 0.94)
      ..lineTo(w * 0.10, h * 0.5)
      ..close();
    canvas.drawPath(diamond, Paint()..color = base);
    canvas.drawPath(
      diamond,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = (w * 0.10).clamp(1.0, 2.5),
    );
    final inner = Path()
      ..moveTo(w * 0.5, h * 0.28)
      ..lineTo(w * 0.68, h * 0.5)
      ..lineTo(w * 0.5, h * 0.72)
      ..lineTo(w * 0.32, h * 0.5)
      ..close();
    canvas.drawPath(inner, Paint()..color = accent.withValues(alpha: 0.75));
  }

  @override
  bool shouldRepaint(covariant _RelicPainter oldDelegate) =>
      oldDelegate.base != base || oldDelegate.accent != accent;
}

/// Unified King / Starter portrait avatar widget that prefers the supplied 320x320 PNG
/// from `kingdoms_v1/avatars/` in scrolling lists, headers, King detail, and VS intros.
/// Falls back cleanly to `PlayerAvatarWidget` if an avatar is absent or unreadable.
class KingAvatarWidget extends StatelessWidget {
  final PieceAssetResolver resolver;
  final String armyId;
  final Side fallbackColor;
  final Role fallbackRole;
  final Color frameColor;
  final Color backdropColor;
  final double size;

  const KingAvatarWidget({
    super.key,
    required this.resolver,
    required this.armyId,
    this.fallbackColor = Side.black,
    this.fallbackRole = Role.king,
    this.frameColor = AscendraColors.gold,
    this.backdropColor = AscendraColors.cardElevatedDark,
    this.size = 48,
  });

  @override
  Widget build(BuildContext context) {
    final avatarPath = resolver.resolveAvatar(armyId);
    if (avatarPath == null) {
      return PlayerAvatarWidget(
        resolver: resolver,
        armyId: armyId,
        pieceColor: fallbackColor,
        pieceRole: fallbackRole,
        frameColor: frameColor,
        backdropColor: backdropColor,
        size: size,
      );
    }

    final radius = size * 0.24;
    final borderW = (size * 0.045).clamp(1.2, 2.5);
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final decodePx = (size * dpr).round().clamp(64, 320);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            backdropColor.withValues(alpha: 0.95),
            Color.lerp(backdropColor, Colors.black, 0.45)!,
          ],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: frameColor, width: borderW),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular((radius - borderW).clamp(2.0, radius)),
        child: Image.asset(
          avatarPath,
          width: size,
          height: size,
          cacheWidth: decodePx,
          cacheHeight: decodePx,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => PieceAssetWidget(
            resolver: resolver,
            armyId: armyId,
            color: fallbackColor,
            role: fallbackRole,
            size: size * 0.72,
          ),
        ),
      ),
    );
  }
}

/// Unified player/King avatar supporting custom network WebP photos AND all 12 chess
/// piece variants from any eligible Army inside a themed procedural border frame.
/// Never displays broken image icons — falls back cleanly to the piece avatar on error.
class PlayerAvatarWidget extends StatelessWidget {
  final PieceAssetResolver resolver;
  final String armyId;
  final Side pieceColor;
  final Role pieceRole;
  final Color frameColor;
  final Color backdropColor;
  final double size;
  final String? avatarUrl;
  final String? displayName;

  const PlayerAvatarWidget({
    super.key,
    required this.resolver,
    this.armyId = 'standard',
    this.pieceColor = Side.white,
    this.pieceRole = Role.king,
    this.frameColor = AscendraColors.gold,
    this.backdropColor = AscendraColors.cardElevatedDark,
    this.size = 44,
    this.avatarUrl,
    this.displayName,
  });

  @override
  Widget build(BuildContext context) {
    final borderW = (size * 0.045).clamp(1.2, 2.5);
    final url = avatarUrl?.trim();
    final fallback = displayName != null ? InitialAvatar(name: displayName!, size: size) : Padding(
      padding: EdgeInsets.all(size * 0.10),
      child: PieceAssetWidget(
        resolver: resolver,
        armyId: armyId,
        color: pieceColor,
        role: pieceRole,
        size: size * 0.72,
      ),
    );

    if (url != null && url.isNotEmpty) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * .08),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              backdropColor.withValues(alpha: 0.95),
              Color.lerp(backdropColor, Colors.black, 0.45)!,
            ],
          ),
          border: Border.all(color: frameColor, width: borderW),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(size * .08),
          child: Image.network(
            url,
            width: size,
            height: size,
            fit: BoxFit.cover,
            // Before the first decoded frame the loading event may be null;
            // keep a visible piece instead of an empty ring. Never retain a
            // previous user's photo across URL/owner changes.
            key: ValueKey(url),
            frameBuilder: (_, child, frame, synchronous) =>
                synchronous || frame != null ? child : fallback,
            errorBuilder: (_, _, _) => fallback,
          ),
        ),
      );
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            backdropColor.withValues(alpha: 0.95),
            Color.lerp(backdropColor, Colors.black, 0.45)!,
          ],
        ),
        borderRadius: BorderRadius.circular(size * 0.08),
        border: Border.all(color: frameColor, width: borderW),
      ),
      child: fallback,
    );
  }
}

/// Procedural mini-preview of a themed chessboard (zero bitmap texture needed!).
class MiniBoardPreview extends StatelessWidget {
  final Color lightSquare;
  final Color darkSquare;
  final Color borderColor;
  final double size;

  const MiniBoardPreview({
    super.key,
    required this.lightSquare,
    required this.darkSquare,
    required this.borderColor,
    this.size = 56,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: borderColor, width: 2),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Column(
          children: List.generate(4, (r) {
            return Expanded(
              child: Row(
                children: List.generate(4, (c) {
                  return Expanded(
                    child: Container(
                      color: (r + c) % 2 == 0 ? lightSquare : darkSquare,
                    ),
                  );
                }),
              ),
            );
          }),
        ),
      ),
    );
  }
}
