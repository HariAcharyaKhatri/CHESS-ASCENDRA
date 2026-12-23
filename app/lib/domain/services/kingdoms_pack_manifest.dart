import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';

class AtlasFrameRect {
  final double x;
  final double y;
  final double w;
  final double h;

  const AtlasFrameRect({
    required this.x,
    required this.y,
    required this.w,
    required this.h,
  });

  ui.Rect toRect({double scaleX = 1.0, double scaleY = 1.0}) =>
      ui.Rect.fromLTWH(x * scaleX, y * scaleY, w * scaleX, h * scaleY);

  factory AtlasFrameRect.fromJson(Map<String, dynamic> j) => AtlasFrameRect(
        x: (j['x'] as num).toDouble(),
        y: (j['y'] as num).toDouble(),
        w: (j['w'] as num).toDouble(),
        h: (j['h'] as num).toDouble(),
      );
}

class KingdomSoundClip {
  final String asset; // full Flutter key starting with assets/
  final int durationMs;

  const KingdomSoundClip({required this.asset, required this.durationMs});

  factory KingdomSoundClip.fromJson(Map<String, dynamic> j) => KingdomSoundClip(
        asset: j['asset'] as String,
        durationMs: (j['durationMs'] as num?)?.toInt() ?? 300,
      );
}

class KingdomLoreHi {
  final String personality;
  final String style;
  final String story;
  final String taunt;

  const KingdomLoreHi({
    required this.personality,
    required this.style,
    required this.story,
    required this.taunt,
  });

  factory KingdomLoreHi.fromJson(Map<String, dynamic> j) => KingdomLoreHi(
        personality: j['personality'] as String? ?? '',
        style: j['style'] as String? ?? '',
        story: j['story'] as String? ?? '',
        taunt: j['taunt'] as String? ?? '',
      );
}

class KingdomEntry {
  final String armyId;
  final String? botId;
  final String sourceId;
  final String name;
  final String armyName;
  final int? targetElo;
  final String accentHex;
  final String? kingdom;
  final KingdomLoreHi? loreHi;
  final Map<String, String> pieces; // 'K','Q','R','B','N','P' -> official name
  final String avatarAsset;
  final String? sheetAsset;
  final Map<String, String>? images; // Starlight loose 512x512 PNGs ('wK'..'bP')
  final String soundName;
  final String soundLabelHi;
  final Map<String, KingdomSoundClip> soundClips; // 'select','K','Q','R','B','N','P'

  const KingdomEntry({
    required this.armyId,
    this.botId,
    required this.sourceId,
    required this.name,
    required this.armyName,
    this.targetElo,
    required this.accentHex,
    this.kingdom,
    this.loreHi,
    required this.pieces,
    required this.avatarAsset,
    this.sheetAsset,
    this.images,
    required this.soundName,
    required this.soundLabelHi,
    required this.soundClips,
  });

  bool get isPlayerStarter => armyId == 'starlight';

  String pieceNameForRoleCode(String roleCode) => pieces[roleCode] ?? roleCode;

  factory KingdomEntry.fromJson(Map<String, dynamic> j) {
    final sound = j['sound'] as Map<String, dynamic>? ?? const {};
    final rawClips = sound['clips'] as Map<String, dynamic>? ?? const {};
    final clips = rawClips.map(
      (k, v) => MapEntry(k, KingdomSoundClip.fromJson(v as Map<String, dynamic>)),
    );
    final rawPieces = j['pieces'] as Map<String, dynamic>? ?? const {};
    final rawImages = j['images'] as Map<String, dynamic>?;
    final rawLore = j['loreHi'] as Map<String, dynamic>?;

    return KingdomEntry(
      armyId: j['armyId'] as String,
      botId: j['botId'] as String?,
      sourceId: j['sourceId'] as String? ?? (j['armyId'] as String),
      name: j['name'] as String,
      armyName: j['armyName'] as String,
      targetElo: (j['targetElo'] as num?)?.toInt(),
      accentHex: j['accent'] as String? ?? '#C9A646',
      kingdom: j['kingdom'] as String?,
      loreHi: rawLore != null ? KingdomLoreHi.fromJson(rawLore) : null,
      pieces: rawPieces.map((k, v) => MapEntry(k, v.toString())),
      avatarAsset: j['avatar'] as String,
      sheetAsset: j['sheet'] as String?,
      images: rawImages?.map((k, v) => MapEntry(k, v.toString())),
      soundName: sound['name'] as String? ?? '',
      soundLabelHi: sound['labelHi'] as String? ?? '',
      soundClips: clips,
    );
  }
}

class KingdomsPackManifest {
  static const String manifestAssetPath = 'assets/chess/armies/kingdoms_v1/manifest.json';
  static const String starterArmyId = 'starlight';

  final int version;
  final int atlasWidth;
  final int atlasHeight;
  final int cellSize;
  final List<String> order;
  final Map<String, AtlasFrameRect> frames;
  final List<KingdomEntry> bots;
  final KingdomEntry playerStarter;
  final Map<String, KingdomEntry> _byArmyId;

  KingdomsPackManifest({
    required this.version,
    required this.atlasWidth,
    required this.atlasHeight,
    required this.cellSize,
    required this.order,
    required this.frames,
    required this.bots,
    required this.playerStarter,
  }) : _byArmyId = {
          for (final b in bots) b.armyId: b,
          playerStarter.armyId: playerStarter,
        };

  KingdomEntry? entryForArmy(String armyId) => _byArmyId[armyId];

  List<KingdomEntry> get allEntries => [...bots, playerStarter];

  static Future<KingdomsPackManifest?> loadFromAssets() async {
    try {
      final raw = await rootBundle.loadString(manifestAssetPath);
      return parse(raw);
    } catch (_) {
      return null;
    }
  }

  static KingdomsPackManifest parse(String rawJson) {
    final cleaned = rawJson.startsWith('\uFEFF') ? rawJson.substring(1) : rawJson;
    final j = jsonDecode(cleaned) as Map<String, dynamic>;
    final atlas = j['atlas'] as Map<String, dynamic>;
    final rawFrames = atlas['frames'] as Map<String, dynamic>;
    final frames = rawFrames.map(
      (k, v) => MapEntry(k, AtlasFrameRect.fromJson(v as Map<String, dynamic>)),
    );
    final bots = (j['bots'] as List<dynamic>)
        .map((e) => KingdomEntry.fromJson(e as Map<String, dynamic>))
        .toList();
    final player = KingdomEntry.fromJson(j['player'] as Map<String, dynamic>);

    return KingdomsPackManifest(
      version: (j['version'] as num).toInt(),
      atlasWidth: (atlas['width'] as num).toInt(),
      atlasHeight: (atlas['height'] as num).toInt(),
      cellSize: (atlas['cellSize'] as num).toInt(),
      order: (atlas['order'] as List<dynamic>).map((e) => e.toString()).toList(),
      frames: frames,
      bots: bots,
      playerStarter: player,
    );
  }
}

class _CachedAtlas {
  final ui.Image image;
  int refCount = 0;
  DateTime lastUsed = DateTime.now();

  _CachedAtlas(this.image);
}

/// Shared bounded LRU cache for decoded WebP sprite sheets.
/// - Deduplicates concurrent in-flight decodes per sheet path
/// - Never preloads all 27 sheets at startup
/// - Safely tracks active widget references before calling `ui.Image.dispose()`
/// - Records failed/corrupt sheets so widgets immediately fall back to standard SVGs
class KingdomAtlasCache {
  static final KingdomAtlasCache instance = KingdomAtlasCache();

  final int maxCachedSheets;
  final Map<String, _CachedAtlas> _entries = {};
  final Map<String, Future<ui.Image?>> _inFlight = {};
  final Set<String> _brokenAssets = {};

  KingdomAtlasCache({this.maxCachedSheets = 6});

  bool isBroken(String assetPath) => _brokenAssets.contains(assetPath);

  void markBroken(String assetPath) {
    _brokenAssets.add(assetPath);
  }

  ui.Image? peek(String assetPath) {
    final entry = _entries[assetPath];
    if (entry == null) return null;
    entry.lastUsed = DateTime.now();
    return entry.image;
  }

  void retain(String assetPath) {
    final entry = _entries[assetPath];
    if (entry != null) {
      entry.refCount++;
      entry.lastUsed = DateTime.now();
    }
  }

  void release(String assetPath) {
    final entry = _entries[assetPath];
    if (entry != null && entry.refCount > 0) {
      entry.refCount--;
    }
    _evictIfNeeded();
  }

  /// Retains an already-cached image and returns it synchronously (or null if uncached).
  ui.Image? acquireCached(String assetPath) {
    final entry = _entries[assetPath];
    if (entry == null) return null;
    entry.refCount++;
    entry.lastUsed = DateTime.now();
    return entry.image;
  }

  /// Checks whether `assetPath` is valid & retains it if cached when returning from `load()`.
  /// Callers MUST pair every non-null return with `release(assetPath)`.
  Future<ui.Image?> loadAndRetain(String assetPath, {AssetBundle? bundle}) async {
    if (_brokenAssets.contains(assetPath)) return null;
    final cached = acquireCached(assetPath);
    if (cached != null) return cached;

    final loaded = await load(assetPath, bundle: bundle);
    if (loaded == null) return null;
    final entry = _entries[assetPath];
    if (entry != null && identical(entry.image, loaded)) {
      entry.refCount++;
      entry.lastUsed = DateTime.now();
      return entry.image;
    }
    return null;
  }

  Future<ui.Image?> load(String assetPath, {AssetBundle? bundle}) {
    if (_brokenAssets.contains(assetPath)) return Future.value(null);
    final existing = _entries[assetPath];
    if (existing != null) {
      existing.lastUsed = DateTime.now();
      return Future.value(existing.image);
    }
    final pending = _inFlight[assetPath];
    if (pending != null) return pending;

    final future = _decodeSheet(assetPath, bundle ?? rootBundle).whenComplete(() {
      _inFlight.remove(assetPath);
    });
    _inFlight[assetPath] = future;
    return future;
  }

  Future<ui.Image?> _decodeSheet(String assetPath, AssetBundle bundle) async {
    try {
      final data = await bundle.load(assetPath);
      final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        _entries[assetPath] = _CachedAtlas(frame.image);
        _evictIfNeeded(excludeKey: assetPath);
        return frame.image;
      } finally {
        codec.dispose();
      }
    } catch (_) {
      _brokenAssets.add(assetPath);
      return null;
    }
  }

  void _evictIfNeeded({String? excludeKey}) {
    if (_entries.length <= maxCachedSheets) return;
    final candidates = _entries.entries
        .where((e) => e.value.refCount <= 0 && e.key != excludeKey)
        .toList()
      ..sort((a, b) => a.value.lastUsed.compareTo(b.value.lastUsed));
    while (_entries.length > maxCachedSheets && candidates.isNotEmpty) {
      final victim = candidates.removeAt(0);
      _entries.remove(victim.key);
      victim.value.image.dispose();
    }
  }

  /// Evicts only unreferenced cached sheets (`refCount <= 0`), leaving active gameplay sheets pinned.
  /// Returns the number of disposed sheets so tests and telemetry can observe cleanup accurately.
  int evictUnused() {
    final victims = _entries.entries.where((e) => e.value.refCount <= 0).toList();
    for (final v in victims) {
      _entries.remove(v.key);
      v.value.image.dispose();
    }
    return victims.length;
  }

  int get cachedSheetCount => _entries.length;
  int get inFlightCount => _inFlight.length;
  int get totalRefCount => _entries.values.fold(0, (sum, e) => sum + e.refCount);
  int get brokenAssetCount => _brokenAssets.length;
  List<String> get cachedSheetKeys => List.unmodifiable(_entries.keys);

  void clearForTest() {
    for (final entry in _entries.values) {
      entry.image.dispose();
    }
    _entries.clear();
    _inFlight.clear();
    _brokenAssets.clear();
  }
}
