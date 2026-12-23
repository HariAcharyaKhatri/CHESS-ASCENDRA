import 'package:flutter/services.dart';

enum ChessPieceColor { white, black }

enum ChessPieceType { king, queen, rook, bishop, knight, pawn }

class ResolvedPieceAsset {
  final String assetPath;
  final String format; // 'webp' | 'png' | 'svg'
  final bool isFallback;

  const ResolvedPieceAsset({
    required this.assetPath,
    required this.format,
    required this.isFallback,
  });
}

/// Modular piece asset resolver supporting WebP, PNG, and SVG with automatic
/// per-piece fallback to the licensed standard `cburnett` SVG set.
class PieceAssetResolver {
  static const String standardBase = 'assets/chess/standard';
  static const List<String> extensionPriority = ['webp', 'png', 'svg'];

  final Set<String> _availableAssets;
  final Map<String, ResolvedPieceAsset> _cache = {};
  final bool developmentPlaceholderMode;

  PieceAssetResolver({
    required this._availableAssets,
    this.developmentPlaceholderMode = true,
  });

  static Future<PieceAssetResolver> fromFlutterAssetManifest({
    bool developmentPlaceholderMode = true,
  }) async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      return PieceAssetResolver(
        availableAssets: manifest.listAssets().toSet(),
        developmentPlaceholderMode: developmentPlaceholderMode,
      );
    } catch (_) {
      return PieceAssetResolver(
        availableAssets: const {},
        developmentPlaceholderMode: developmentPlaceholderMode,
      );
    }
  }

  static String colorFolder(ChessPieceColor color) =>
      color == ChessPieceColor.white ? 'white' : 'black';

  static String pieceFileStem(ChessPieceType type) => switch (type) {
        ChessPieceType.king => 'king',
        ChessPieceType.queen => 'queen',
        ChessPieceType.rook => 'rook',
        ChessPieceType.bishop => 'bishop',
        ChessPieceType.knight => 'knight',
        ChessPieceType.pawn => 'pawn',
      };

  ResolvedPieceAsset resolve({
    required String armyId,
    required ChessPieceColor color,
    required ChessPieceType type,
  }) {
    final c = colorFolder(color);
    final p = pieceFileStem(type);
    final key = '$armyId/$c/$p';
    final cached = _cache[key];
    if (cached != null) return cached;

    if (armyId != 'standard' && !developmentPlaceholderMode) {
      for (final ext in extensionPriority) {
        final candidate = 'assets/chess/armies/$armyId/$c/$p.$ext';
        if (_availableAssets.contains(candidate)) {
          final res = ResolvedPieceAsset(
            assetPath: candidate,
            format: ext,
            isFallback: false,
          );
          _cache[key] = res;
          return res;
        }
      }
    } else if (armyId != 'standard') {
      // Even during development placeholder mode, if the owner drops a file into
      // an army folder it can be discovered automatically!
      for (final ext in extensionPriority) {
        final candidate = 'assets/chess/armies/$armyId/$c/$p.$ext';
        if (_availableAssets.contains(candidate)) {
          final res = ResolvedPieceAsset(
            assetPath: candidate,
            format: ext,
            isFallback: false,
          );
          _cache[key] = res;
          return res;
        }
      }
    }

    final fallback = ResolvedPieceAsset(
      assetPath: '$standardBase/$c/$p.svg',
      format: 'svg',
      isFallback: armyId != 'standard',
    );
    _cache[key] = fallback;
    return fallback;
  }

  /// Reports how many of the 12 expected piece assets exist for a given army.
  int countInstalledPieces(String armyId) {
    int count = 0;
    for (final c in ChessPieceColor.values) {
      for (final t in ChessPieceType.values) {
        final resolved = resolve(armyId: armyId, color: c, type: t);
        if (!resolved.isFallback && armyId != 'standard') count++;
      }
    }
    return count;
  }

  bool isArmyFullyInstalled(String armyId) => countInstalledPieces(armyId) == 12;
}
