import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../domain/services/asset_resolver.dart';

/// Unified piece renderer used across the chessboard, promotion picker,
/// captured piece tray, collection cards, inventory, army detail previews,
/// and match history replays. Supports WebP, PNG, and SVG with safe fallback.
class PieceAssetWidget extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final resolved = resolver.resolve(
      armyId: armyId,
      color: mapSide(color),
      type: mapRole(role),
    );

    if (resolved.format == 'svg') {
      return SvgPicture.asset(
        resolved.assetPath,
        width: size,
        height: size,
        fit: BoxFit.contain,
      );
    }

    return Image.asset(
      resolved.assetPath,
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => SvgPicture.asset(
        '${PieceAssetResolver.standardBase}/${PieceAssetResolver.colorFolder(mapSide(color))}/${PieceAssetResolver.pieceFileStem(mapRole(role))}.svg',
        width: size,
        height: size,
        fit: BoxFit.contain,
      ),
    );
  }
}
