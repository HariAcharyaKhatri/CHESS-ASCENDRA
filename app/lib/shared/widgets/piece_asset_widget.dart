import 'dart:ui' as ui;
import 'package:dartchess/dartchess.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import '../../domain/services/asset_resolver.dart';

/// Unified piece renderer used across the chessboard, drag feedback, promotion picker,
/// captured piece tray, collection cards, inventory, army detail previews,
/// profile piece avatars, and match history replays.
///
/// Supports:
/// - Starlight loose 512x512 transparent PNGs
/// - Official 27-army WebP sprite atlases (`canvas.drawImageRect`, shared bounded LRU cache)
/// - Loose custom piece overrides (WebP/PNG/SVG)
/// - Safe standard `cburnett` SVG fallback on any missing or corrupted entry
class PieceAssetWidget extends StatefulWidget {
  final PieceAssetResolver resolver;
  final String armyId;
  final Side color;
  final Role role;
  final double size;

  const PieceAssetWidget({
    super.key,
    required this.resolver,
    required this.armyId,
    required this.color,
    required this.role,
    required this.size,
  });

  static ChessPieceColor mapSide(Side s) =>
      s == Side.white ? ChessPieceColor.white : ChessPieceColor.black;

  static ChessPieceType mapRole(Role r) => switch (r) {
        Role.king => ChessPieceType.king,
        Role.queen => ChessPieceType.queen,
        Role.rook => ChessPieceType.rook,
        Role.bishop => ChessPieceType.bishop,
        Role.knight => ChessPieceType.knight,
        Role.pawn => ChessPieceType.pawn,
      };

  @override
  State<PieceAssetWidget> createState() => _PieceAssetWidgetState();
}

class _PieceAssetWidgetState extends State<PieceAssetWidget> {
  ui.Image? _atlasImage;
  String? _retainedSheetPath;
  int _loadEpoch = 0;
  bool _failed = false;

  ResolvedPieceAsset _resolveCurrent() {
    return widget.resolver.resolve(
      armyId: widget.armyId,
      color: PieceAssetWidget.mapSide(widget.color),
      type: PieceAssetWidget.mapRole(widget.role),
    );
  }

  ResolvedPieceAsset _standardFallback() {
    return widget.resolver.resolveStandardFallback(
      PieceAssetWidget.mapSide(widget.color),
      PieceAssetWidget.mapRole(widget.role),
      isFallback: widget.armyId != 'standard',
    );
  }

  void _releaseSheet() {
    if (_retainedSheetPath != null) {
      widget.resolver.atlasCache.release(_retainedSheetPath!);
      _retainedSheetPath = null;
    }
    _atlasImage = null;
  }

  void _bindAsset({AssetBundle? bundle}) {
    final resolved = _resolveCurrent();
    if (!resolved.isAtlasSheet) {
      _loadEpoch++;
      _releaseSheet();
      _failed = false;
      return;
    }

    final sheetPath = resolved.assetPath;
    if (_retainedSheetPath == sheetPath && _atlasImage != null) {
      _failed = false;
      return;
    }

    _loadEpoch++;
    final epoch = _loadEpoch;
    _releaseSheet();
    _failed = false;

    final cached = widget.resolver.atlasCache.acquireCached(sheetPath);
    if (cached != null) {
      _atlasImage = cached;
      _retainedSheetPath = sheetPath;
      return;
    }

    widget.resolver.atlasCache
        .loadAndRetain(sheetPath, bundle: bundle)
        .then((img) {
      if (!mounted || epoch != _loadEpoch) {
        if (img != null) {
          widget.resolver.atlasCache.release(sheetPath);
        }
        return;
      }
      if (img == null) {
        widget.resolver.markAssetBroken(sheetPath);
        setState(() {
          _failed = true;
          _atlasImage = null;
          _retainedSheetPath = null;
        });
        return;
      }
      setState(() {
        _atlasImage = img;
        _retainedSheetPath = sheetPath;
        _failed = false;
      });
    });
  }

  bool _boundOnce = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_boundOnce) {
      _boundOnce = true;
      _bindAsset(bundle: DefaultAssetBundle.of(context));
    }
  }

  @override
  void didUpdateWidget(covariant PieceAssetWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resolver != widget.resolver ||
        oldWidget.armyId != widget.armyId ||
        oldWidget.color != widget.color ||
        oldWidget.role != widget.role) {
      _bindAsset(bundle: DefaultAssetBundle.of(context));
    }
  }

  @override
  void dispose() {
    _loadEpoch++;
    _releaseSheet();
    super.dispose();
  }

  Widget _buildSvg(String path) {
    return SvgPicture.asset(
      path,
      width: widget.size,
      height: widget.size,
      fit: BoxFit.contain,
    );
  }

  @override
  Widget build(BuildContext context) {
    final resolved = _failed ? _standardFallback() : _resolveCurrent();

    if (resolved.format == 'svg') {
      return _buildSvg(resolved.assetPath);
    }

    if (resolved.isAtlasSheet) {
      final frame = resolved.sourceRect;
      final img = _atlasImage;
      if (img == null || frame == null || _retainedSheetPath != resolved.assetPath) {
        // Show standard silhouette cleanly while sheet decodes (never invisible or full-sheet!)
        return _buildSvg(_standardFallback().assetPath);
      }

      final srcWidth = (resolved.atlasWidth ?? img.width).toDouble();
      final srcHeight = (resolved.atlasHeight ?? img.height).toDouble();
      final scaleX = srcWidth > 0 ? img.width / srcWidth : 1.0;
      final scaleY = srcHeight > 0 ? img.height / srcHeight : 1.0;

      return SizedBox(
        width: widget.size,
        height: widget.size,
        child: CustomPaint(
          painter: _AtlasCellPainter(
            image: img,
            sourceRect: frame.toRect(scaleX: scaleX, scaleY: scaleY),
          ),
        ),
      );
    }

    // Loose PNG or WebP (e.g., Starlight 512x512 starter pieces)
    final fallbackPath = _standardFallback().assetPath;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final decodePx = (widget.size * dpr).round().clamp(48, 512);
    return Image.asset(
      resolved.assetPath,
      width: widget.size,
      height: widget.size,
      cacheWidth: decodePx,
      cacheHeight: decodePx,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          widget.resolver.markAssetBroken(resolved.assetPath);
        });
        return _buildSvg(fallbackPath);
      },
    );
  }
}

class _AtlasCellPainter extends CustomPainter {
  final ui.Image image;
  final ui.Rect sourceRect;

  const _AtlasCellPainter({
    required this.image,
    required this.sourceRect,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || sourceRect.isEmpty) return;

    // Fit cell proportionally inside destination square while preserving full artwork & baseline.
    final dstSize = size.shortestSide;
    final aspect = sourceRect.width / sourceRect.height;
    double drawW = dstSize;
    double drawH = dstSize;
    if (aspect > 1.0) {
      drawH = dstSize / aspect;
    } else if (aspect < 1.0) {
      drawW = dstSize * aspect;
    }
    final dx = (size.width - drawW) / 2.0;
    final dy = (size.height - drawH) / 2.0;
    final dstRect = ui.Rect.fromLTWH(dx, dy, drawW, drawH);

    // Clip to exact cell destination to prevent adjacent cell bleed.
    canvas.save();
    canvas.clipRect(dstRect);

    // Slightly inset sourceRect by 0.5 source px ONLY on internal sheet boundaries to stop
    // bilinear neighbor bleeding without cropping crowns or bases.
    final clampedSrc = ui.Rect.fromLTRB(
      sourceRect.left.clamp(0.0, image.width.toDouble()),
      sourceRect.top.clamp(0.0, image.height.toDouble()),
      sourceRect.right.clamp(0.0, image.width.toDouble()),
      sourceRect.bottom.clamp(0.0, image.height.toDouble()),
    );

    canvas.drawImageRect(
      image,
      clampedSrc,
      dstRect,
      Paint()
        ..isAntiAlias = true
        ..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AtlasCellPainter oldDelegate) =>
      !identical(oldDelegate.image, image) || oldDelegate.sourceRect != sourceRect;
}
