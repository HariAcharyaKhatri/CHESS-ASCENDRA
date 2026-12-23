import 'package:flutter/services.dart';
import 'kingdoms_pack_manifest.dart';

enum ChessPieceColor { white, black }

enum ChessPieceType { king, queen, rook, bishop, knight, pawn }

class ResolvedPieceAsset {
  final String assetPath;
  final String format; // 'webp' | 'png' | 'svg'
  final bool isFallback;
  final bool isAtlasSheet;
  final AtlasFrameRect? sourceRect;
  final int? atlasWidth;
  final int? atlasHeight;

  const ResolvedPieceAsset({
    required this.assetPath,
    required this.format,
    required this.isFallback,
    this.isAtlasSheet = false,
    this.sourceRect,
    this.atlasWidth,
    this.atlasHeight,
  });
}

/// Modular piece, avatar, and sound asset resolver supporting:
///  1. Starlight player starter 512x512 transparent PNGs (`kingdoms_v1/starlight/`)
///  2. Official 27-army WebP sprite sheets (`kingdoms_v1/sheets/*.webp`, 1086x1448, 3x4 cells of 362x362)
///  3. Loose custom piece overrides (`assets/chess/armies/<armyId>/<color>/<piece>.{webp,png,svg}`)
///  4. Safe standard `cburnett` SVG fallback on any missing or corrupted entry
class PieceAssetResolver {
  static const String standardBase = 'assets/chess/standard';
  static const List<String> extensionPriority = ['webp', 'png', 'svg'];

  final Set<String> _availableAssets;
  final KingdomsPackManifest? kingdomsPack;
  final KingdomAtlasCache atlasCache;
  final Map<String, ResolvedPieceAsset> _cache = {};
  final Set<String> _brokenAssets = {};
  final bool developmentPlaceholderMode;

  PieceAssetResolver({
    required this._availableAssets,
    this.kingdomsPack,
    KingdomAtlasCache? atlasCache,
    this.developmentPlaceholderMode = false,
  }) : atlasCache = atlasCache ?? KingdomAtlasCache.instance;

  static Future<PieceAssetResolver> fromFlutterAssetManifest({
    KingdomsPackManifest? kingdomsPack,
    bool developmentPlaceholderMode = false,
  }) async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      return PieceAssetResolver(
        availableAssets: manifest.listAssets().toSet(),
        kingdomsPack: kingdomsPack,
        developmentPlaceholderMode: developmentPlaceholderMode,
      );
    } catch (_) {
      return PieceAssetResolver(
        availableAssets: const {},
        kingdomsPack: kingdomsPack,
        developmentPlaceholderMode: developmentPlaceholderMode,
      );
    }
  }

  void markAssetBroken(String assetPath) {
    _brokenAssets.add(assetPath);
    atlasCache.markBroken(assetPath);
    _cache.clear();
  }

  bool isAssetBroken(String assetPath) =>
      _brokenAssets.contains(assetPath) || atlasCache.isBroken(assetPath);

  static String colorFolder(ChessPieceColor color) =>
      color == ChessPieceColor.white ? 'white' : 'black';

  static String colorCode(ChessPieceColor color) =>
      color == ChessPieceColor.white ? 'w' : 'b';

  static String roleCode(ChessPieceType type) => switch (type) {
        ChessPieceType.king => 'K',
        ChessPieceType.queen => 'Q',
        ChessPieceType.rook => 'R',
        ChessPieceType.bishop => 'B',
        ChessPieceType.knight => 'N',
        ChessPieceType.pawn => 'P',
      };

  static String pieceFileStem(ChessPieceType type) => switch (type) {
        ChessPieceType.king => 'king',
        ChessPieceType.queen => 'queen',
        ChessPieceType.rook => 'rook',
        ChessPieceType.bishop => 'bishop',
        ChessPieceType.knight => 'knight',
        ChessPieceType.pawn => 'pawn',
      };

  static String pieceCode(ChessPieceColor color, ChessPieceType type) =>
      '${colorCode(color)}${roleCode(type)}';

  /// Strips EXACTLY ONE leading `assets/` prefix for `audioplayers`' `AssetSource`.
  /// Never modifies `rootBundle` image asset keys.
  static String toAudioPlayersAssetKey(String fullAssetPath) {
    if (fullAssetPath.startsWith('assets/')) {
      return fullAssetPath.substring('assets/'.length);
    }
    return fullAssetPath;
  }

  ResolvedPieceAsset resolveStandardFallback(ChessPieceColor color, ChessPieceType type, {required bool isFallback}) {
    final c = colorFolder(color);
    final p = pieceFileStem(type);
    return ResolvedPieceAsset(
      assetPath: '$standardBase/$c/$p.svg',
      format: 'svg',
      isFallback: isFallback,
    );
  }

  ResolvedPieceAsset resolve({
    required String armyId,
    required ChessPieceColor color,
    required ChessPieceType type,
  }) {
    final c = colorFolder(color);
    final p = pieceFileStem(type);
    final code = pieceCode(color, type);
    final key = '$armyId/$code';
    final cached = _cache[key];
    if (cached != null) return cached;

    if (armyId != 'standard') {
      // 1. Check supplied kingdoms_v1 manifest (Starlight PNGs or 27-army WebP sheets)
      final pack = kingdomsPack;
      final entry = pack?.entryForArmy(armyId);
      if (pack != null && entry != null) {
        final loosePng = entry.images?[code];
        if (loosePng != null &&
            _availableAssets.contains(loosePng) &&
            !isAssetBroken(loosePng)) {
          final res = ResolvedPieceAsset(
            assetPath: loosePng,
            format: 'png',
            isFallback: false,
          );
          _cache[key] = res;
          return res;
        }

        final sheet = entry.sheetAsset;
        final frame = pack.frames[code];
        if (sheet != null &&
            frame != null &&
            _availableAssets.contains(sheet) &&
            !isAssetBroken(sheet)) {
          final res = ResolvedPieceAsset(
            assetPath: sheet,
            format: 'webp',
            isFallback: false,
            isAtlasSheet: true,
            sourceRect: frame,
            atlasWidth: pack.atlasWidth,
            atlasHeight: pack.atlasHeight,
          );
          _cache[key] = res;
          return res;
        }
      }

      // 2. Loose per-piece custom asset override
      for (final ext in extensionPriority) {
        final candidate = 'assets/chess/armies/$armyId/$c/$p.$ext';
        if (_availableAssets.contains(candidate) && !isAssetBroken(candidate)) {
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

    // 3. Safe standard SVG fallback (never crashes, never blank, never loops)
    final fallback = resolveStandardFallback(color, type, isFallback: armyId != 'standard');
    _cache[key] = fallback;
    return fallback;
  }

  /// Resolves supplied 320x320 King/player avatar PNG for list/header/VS previews.
  String? resolveAvatar(String armyId) {
    final entry = kingdomsPack?.entryForArmy(armyId);
    if (entry != null &&
        _availableAssets.contains(entry.avatarAsset) &&
        !isAssetBroken(entry.avatarAsset)) {
      return entry.avatarAsset;
    }
    return null;
  }

  /// Resolves per-army MP3 sound clip (`select`, `K`, `Q`, `R`, `B`, `N`, `P`).
  String? resolveSoundClip(String armyId, String cue) {
    final clip = kingdomsPack?.entryForArmy(armyId)?.soundClips[cue];
    if (clip == null) return null;
    if (_availableAssets.contains(clip.asset) && !isAssetBroken(clip.asset)) {
      return clip.asset;
    }
    return null;
  }

  /// Reports how many of the 12 expected piece assets resolve without falling back.
  int countInstalledPieces(String armyId) {
    if (armyId == 'standard') return 12;
    int count = 0;
    for (final c in ChessPieceColor.values) {
      for (final t in ChessPieceType.values) {
        final resolved = resolve(armyId: armyId, color: c, type: t);
        if (!resolved.isFallback) count++;
      }
    }
    return count;
  }

  bool isArmyFullyInstalled(String armyId) => countInstalledPieces(armyId) == 12;
}
