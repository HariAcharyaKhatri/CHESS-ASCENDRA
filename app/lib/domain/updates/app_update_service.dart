import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

const _releaseRoot = 'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases';

String _checkedReleaseTag(String version, String tag) {
  if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) || tag != 'v$version') {
    throw const FormatException('Invalid release version/tag');
  }
  return tag;
}

String _pinnedReleaseAsset(String tag, String filename, String rawUrl) {
  final pinned = '$_releaseRoot/download/$tag/$filename';
  if (rawUrl != pinned && rawUrl != '$_releaseRoot/latest/download/$filename') {
    throw const FormatException('Unexpected release asset URL');
  }
  return pinned;
}

class ReleaseAssetInfo {
  final String filename;
  final String url;
  final int sizeBytes;
  final String sha256;

  bool get hasVerifiedChecksum => RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha256);
  static String githubDigest(Object? raw) {
    final match = RegExp(r'^sha256:([0-9a-fA-F]{64})$').firstMatch(raw?.toString() ?? '');
    return match?.group(1)?.toLowerCase() ?? '';
  }

  const ReleaseAssetInfo({
    required this.filename,
    required this.url,
    required this.sizeBytes,
    required this.sha256,
  });

  factory ReleaseAssetInfo.fromJson(Map<String, dynamic> json) {
    return ReleaseAssetInfo(
      filename: json['filename']?.toString() ?? '',
      url: json['url']?.toString() ?? '',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      sha256: (json['sha256']?.toString() ?? '').toLowerCase(),
    );
  }
}

class ReleaseManifest {
  final String versionName;
  final int universalVersionCode;
  final int arm64VersionCode;
  final String tag;
  final String releaseDate;
  final bool productionSigned;
  final List<String> changelog;
  final ReleaseAssetInfo universal;
  final ReleaseAssetInfo? arm64;

  const ReleaseManifest({
    required this.versionName,
    required this.universalVersionCode,
    required this.arm64VersionCode,
    required this.tag,
    required this.releaseDate,
    required this.productionSigned,
    required this.changelog,
    required this.universal,
    this.arm64,
  });

  factory ReleaseManifest.fromJson(Map<String, dynamic> json) {
    final version = json['versionName']?.toString() ?? '';
    final tag = _checkedReleaseTag(version, json['tag']?.toString() ?? 'v$version');
    final assets = (json['assets'] as Map<String, dynamic>?) ?? const {};
    ReleaseAssetInfo readAsset(String key, String filename) {
      final asset = ReleaseAssetInfo.fromJson(assets[key] as Map<String, dynamic>);
      if (asset.filename != filename || asset.sizeBytes <= 0) {
        throw const FormatException('Invalid release asset');
      }
      return ReleaseAssetInfo(filename: filename,
        url: _pinnedReleaseAsset(tag, filename, asset.url),
        sizeBytes: asset.sizeBytes, sha256: asset.sha256);
    }
    final baseCode = (json['versionCode'] as num?)?.toInt() ?? 0;
    final univCode = (json['universalVersionCode'] as num?)?.toInt() ?? baseCode;
    final armCode = (json['arm64VersionCode'] as num?)?.toInt() ?? (univCode + 2000);
    return ReleaseManifest(
      versionName: version,
      universalVersionCode: univCode,
      arm64VersionCode: armCode,
      tag: tag,
      releaseDate: json['releaseDate']?.toString() ?? '',
      productionSigned: json['productionSigned'] as bool? ?? false,
      changelog: ((json['changelog'] as List<dynamic>?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      universal: readAsset('universal', 'CHESS-ASCENDRA.apk'),
      arm64: assets['arm64'] is Map<String, dynamic>
          ? readAsset('arm64', 'CHESS-ASCENDRA-arm64.apk')
          : null,
    );
  }

  ReleaseAssetInfo pickBestAsset(List<String> supportedAbis) {
    final prefersArm64 = supportedAbis.any((a) => a.toLowerCase().contains('arm64'));
    if (prefersArm64 && arm64 != null && arm64!.url.isNotEmpty) {
      return arm64!;
    }
    return universal;
  }

  int latestCodeForInstalled(InstalledAppVersion installed) {
    final isArm64 = installed.supportedAbis.any((a) => a.toLowerCase().contains('arm64'));
    if (isArm64 && arm64 != null && installed.versionCode >= 4000) {
      return arm64VersionCode;
    }
    return universalVersionCode;
  }
}

class InstalledAppVersion {
  final String versionName;
  final int versionCode;
  final String updatesDir;
  final List<String> supportedAbis;

  const InstalledAppVersion({
    required this.versionName,
    required this.versionCode,
    required this.updatesDir,
    required this.supportedAbis,
  });
}

class UpdateCheckResult {
  final InstalledAppVersion installed;
  final ReleaseManifest latest;
  final ReleaseAssetInfo recommendedAsset;
  final bool hasUpdate;

  const UpdateCheckResult({
    required this.installed,
    required this.latest,
    required this.recommendedAsset,
    required this.hasUpdate,
  });
}

/// Checks GitHub Releases (`version.json`), streams APK downloads with progress,
/// verifies SHA-256 natively in Kotlin, and launches Android's user-consent installer.
class AppUpdateService {
  static const String latestVersionJsonUrl =
      'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest/download/version.json';
  static const String latestReleaseApiUrl =
      'https://api.github.com/repos/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest';
  static const String permanentApkUrl =
      'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest/download/CHESS-ASCENDRA.apk';

  static const MethodChannel _channel = MethodChannel('com.haryx.chessascendra/updater');
  static String? _dismissedTagThisSession;
  // Replacement routes mount before the old route is disposed. Each active
  // gameplay screen therefore releases only its own registration.
  static final Set<Object> _activeGameOwners = Set<Object>.identity();
  static final Object _defaultGameOwner = Object();
  static int _pendingMatchTransitions = 0;
  static bool _installerLaunching = false;
  // A dialog may still hold a verified path, and Android can keep reading
  // a granted URI after the launcher returns. Never prune a claimed APK in
  // this process (successful app updates start a fresh process).
  static final Set<String> _claimedApkPaths = {};

  static bool get isInstallerLaunching => _installerLaunching;
  static bool get canLaunchInstaller =>
      !isInActiveGame && _pendingMatchTransitions == 0 && !_installerLaunching;

  /// Reserve a challenge acceptance/navigation before the gameplay screen mounts.
  static void Function() beginMatchTransition() {
    _pendingMatchTransitions++;
    var released = false;
    return () {
      if (released) return;
      released = true;
      _pendingMatchTransitions--;
    };
  }

  static void setActiveGame(bool active, {Object? owner}) {
    final key = owner ?? _defaultGameOwner;
    if (active) {
      _activeGameOwners.add(key);
    } else {
      _activeGameOwners.remove(key);
    }
  }

  static bool get isInActiveGame => _activeGameOwners.isNotEmpty;

  static const Set<String> _allowedHosts = {
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
  };

  /// Verifies update asset URL strictly uses HTTPS on the expected GitHub repository hosts.
  static bool isTrustedDownloadUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
    final host = uri.host.toLowerCase();
    if (!_allowedHosts.contains(host)) return false;
    if (host == 'github.com') {
      return uri.path.startsWith('/HariAcharyaKhatri/CHESS-ASCENDRA/');
    }
    return true;
  }

  static void dismissForSession(String tag) {
    _dismissedTagThisSession = tag;
  }

  static bool isDismissedThisSession(String tag) => _dismissedTagThisSession == tag;

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '—';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static bool isVersionNameNewer(String latest, String current) {
    List<int> parse(String v) => v
        .split('+')
        .first
        .split('-')
        .first
        .split('.')
        .map((p) => int.tryParse(p) ?? 0)
        .toList();
    final a = parse(latest);
    final b = parse(current);
    final len = a.length > b.length ? a.length : b.length;
    for (int i = 0; i < len; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av != bv) return av > bv;
    }
    return false;
  }

  static bool evaluateHasUpdate({
    required InstalledAppVersion installed,
    required ReleaseManifest latest,
  }) {
    if (isVersionNameNewer(latest.versionName, installed.versionName)) {
      return true;
    }
    final latestCode = latest.latestCodeForInstalled(installed);
    return latestCode > installed.versionCode;
  }

  Future<InstalledAppVersion?> getInstalledVersion() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getAppVersion');
      if (raw == null) return null;
      return InstalledAppVersion(
        versionName: raw['versionName']?.toString() ?? '1.0.0',
        versionCode: (raw['versionCode'] as num?)?.toInt() ?? 1,
        updatesDir: raw['updatesDir']?.toString() ?? '',
        supportedAbis: ((raw['supportedAbis'] as List<dynamic>?) ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
    } catch (_) {
      return null;
    }
  }

  Future<ReleaseManifest?> fetchLatestManifest({http.Client? client}) async {
    final httpClient = client ?? http.Client();
    final shouldClose = client == null;
    try {
      try {
        final res = await httpClient
            .get(Uri.parse(latestVersionJsonUrl), headers: const {'Accept': 'application/json'})
            .timeout(const Duration(seconds: 12));
        if (res.statusCode == 200 && res.body.isNotEmpty) {
          final decoded = jsonDecode(res.body) as Map<String, dynamic>;
          return ReleaseManifest.fromJson(decoded);
        }
      } catch (_) {
        // Mirror unavailable; continue with the official GitHub Releases API.
      }

      // Fallback: inspect GitHub Releases latest API if version.json mirror is unavailable.
      final apiRes = await httpClient
          .get(
            Uri.parse(latestReleaseApiUrl),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 12));
      if (apiRes.statusCode == 200 && apiRes.body.isNotEmpty) {
        final data = jsonDecode(apiRes.body) as Map<String, dynamic>;
        final tag = data['tag_name']?.toString() ?? '';
        final vName = tag.startsWith('v') ? tag.substring(1) : '';
        _checkedReleaseTag(vName, tag);
        final assets = (data['assets'] as List<dynamic>? ?? const [])
            .cast<Map<String, dynamic>>();
        final versionAsset = assets.where((a) => a['name'] == 'version.json').firstOrNull;
        final vUrl = versionAsset?['browser_download_url']?.toString();
        if (vUrl != null && isTrustedDownloadUrl(vUrl)) {
          try {
            final vRes = await httpClient.get(Uri.parse(_pinnedReleaseAsset(tag, 'version.json', vUrl))).timeout(const Duration(seconds: 12));
            if (vRes.statusCode == 200) {
              final manifest = ReleaseManifest.fromJson(jsonDecode(vRes.body) as Map<String, dynamic>);
              if (manifest.tag == tag) return manifest;
            }
          } catch (_) {
            // The APK asset's GitHub-provided digest is the next verification source.
          }
        }
        final apkAsset = assets.where((a) => a['name'] == 'CHESS-ASCENDRA.apk').firstOrNull;
        final armAsset = assets.where((a) => a['name'] == 'CHESS-ASCENDRA-arm64.apk').firstOrNull;
        if (apkAsset != null) {
          return ReleaseManifest(
            versionName: vName,
            universalVersionCode: 0,
            arm64VersionCode: 0,
            tag: tag,
            releaseDate: data['published_at']?.toString() ?? '',
            productionSigned: false,
            changelog: (data['body']?.toString() ?? '')
                .split('\n')
                .map((l) => l.trim())
                .where((l) => l.startsWith('- '))
                .map((l) => l.substring(2))
                .toList(),
            universal: ReleaseAssetInfo(
              filename: 'CHESS-ASCENDRA.apk',
              url: _pinnedReleaseAsset(tag, 'CHESS-ASCENDRA.apk', apkAsset['browser_download_url']?.toString() ?? ''),
              sizeBytes: (apkAsset['size'] as num?)?.toInt() ?? 0,
              sha256: ReleaseAssetInfo.githubDigest(apkAsset['digest']),
            ),
            arm64: armAsset != null
                ? ReleaseAssetInfo(
                    filename: 'CHESS-ASCENDRA-arm64.apk',
                    url: _pinnedReleaseAsset(tag, 'CHESS-ASCENDRA-arm64.apk', armAsset['browser_download_url']?.toString() ?? ''),
                    sizeBytes: (armAsset['size'] as num?)?.toInt() ?? 0,
                    sha256: ReleaseAssetInfo.githubDigest(armAsset['digest']),
                  )
                : null,
          );
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      if (shouldClose) httpClient.close();
    }
  }

  Future<UpdateCheckResult?> checkForUpdates() async {
    final installed = await getInstalledVersion();
    if (installed == null) return null;
    final latest = await fetchLatestManifest();
    if (latest == null) return null;
    final asset = latest.pickBestAsset(installed.supportedAbis);
    await pruneObsoleteApks(installed: installed, asset: asset);
    return UpdateCheckResult(
      installed: installed,
      latest: latest,
      recommendedAsset: asset,
      hasUpdate: evaluateHasUpdate(installed: installed, latest: latest),
    );
  }

  Future<bool> canRequestPackageInstalls() async {
    try {
      return await _channel.invokeMethod<bool>('canRequestPackageInstalls') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openInstallPermissionSettings() async {
    if (!canLaunchInstaller) {
      throw StateError('Finish your match before changing install permissions.');
    }
    _installerLaunching = true;
    try {
      await _channel.invokeMethod<void>('openInstallPermissionSettings');
    } finally {
      _installerLaunching = false;
    }
  }

  Future<String> computeFileSha256(String path) async {
    final digest = await _channel.invokeMethod<String>('sha256File', {'path': path});
    if (digest == null || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(digest)) {
      throw StateError('Failed to verify APK checksum');
    }
    return digest.toLowerCase();
  }

  static String _normalizePath(String path) {
    final normalized = p.normalize(path);
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  // The digest-specific cache cannot be mistaken for a different release or ABI.
  File? _cachedApk(InstalledAppVersion installed, ReleaseAssetInfo asset) {
    if (installed.updatesDir.isEmpty || !asset.hasVerifiedChecksum ||
        !isTrustedDownloadUrl(asset.url)) {
      return null;
    }
    return File(p.join(installed.updatesDir, 'chess-ascendra-${asset.sha256.toLowerCase()}.apk'));
  }

  /// Keep the current release and every path claimed by a live dialog or
  /// installer. Only clean old digest-named files, never staging directories,
  /// other cache contents, or recently downloaded packages. The age grace
  /// also protects an installer whose originating process was reclaimed.
  Future<void> pruneObsoleteApks({
    required InstalledAppVersion installed,
    required ReleaseAssetInfo asset,
    DateTime? now,
  }) async {
    final keep = _cachedApk(installed, asset);
    if (keep == null) return;
    final keepKey = _normalizePath(keep.path);
    final cutoff = (now ?? DateTime.now()).subtract(const Duration(hours: 1));
    final pattern = RegExp(r'^chess-ascendra-[a-f0-9]{64}\.apk$');
    try {
      final directory = Directory(installed.updatesDir);
      if (!await directory.exists()) return;
      await for (final entry in directory.list(followLinks: false)) {
        final entryKey = _normalizePath(entry.path);
        if (entry is! File ||
            !pattern.hasMatch(entry.uri.pathSegments.last) ||
            entryKey == keepKey ||
            _claimedApkPaths.contains(entryKey)) {
          continue;
        }
        try {
          if ((await entry.lastModified()).isBefore(cutoff) &&
              !_claimedApkPaths.contains(entryKey)) {
            // Check and remove synchronously: no other Dart task can claim
            // this path between our final check and deletion.
            entry.deleteSync();
          }
        } catch (_) {
          // Cache cleanup is best effort; never block an update on it.
        }
      }
    } catch (_) {}
  }

  Future<bool> verifyDownloadedApk({
    required InstalledAppVersion installed,
    required ReleaseAssetInfo asset,
    required String filePath,
  }) async {
    final file = _cachedApk(installed, asset);
    if (file == null || _normalizePath(file.path) != _normalizePath(filePath)) return false;
    _claimedApkPaths.add(_normalizePath(file.path));
    try {
      if (!file.existsSync() ||
          (asset.sizeBytes > 0 && file.lengthSync() != asset.sizeBytes)) {
        return false;
      }
      return await computeFileSha256(file.path) == asset.sha256.toLowerCase();
    } catch (_) {
      return false;
    }
  }

  Future<File?> findVerifiedApk({
    required InstalledAppVersion installed,
    required ReleaseAssetInfo asset,
  }) async {
    final file = _cachedApk(installed, asset);
    if (file != null && await verifyDownloadedApk(
        installed: installed, asset: asset, filePath: file.path)) {
      return file;
    }
    return null;
  }

  Future<File> downloadAndVerifyApk({
    required InstalledAppVersion installed,
    required ReleaseAssetInfo asset,
    required void Function(double progress, int received, int total) onProgress,
  }) async {
    if (!isTrustedDownloadUrl(asset.url)) {
      throw StateError('Untrusted update download URL rejected.');
    }
    if (!asset.hasVerifiedChecksum) {
      throw StateError('Missing verified SHA-256 checksum in release manifest.');
    }
    if (installed.updatesDir.isEmpty) {
      throw StateError('Update cache directory unavailable');
    }
    final dir = Directory(installed.updatesDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final cached = await findVerifiedApk(installed: installed, asset: asset);
    if (cached != null) return cached;
    final dest = _cachedApk(installed, asset)!;
    _claimedApkPaths.add(_normalizePath(dest.path));
    // Only publish a complete verified file. A cancelled download cannot
    // truncate an APK another dialog has already verified.
    final stagingDir = dir.createTempSync('download-');
    final staging = File('${stagingDir.path}/update.apk');

    final client = http.Client();
    IOSink? sink;
    try {
      final request = http.Request('GET', Uri.parse(asset.url));
      final streamed = await client.send(request).timeout(const Duration(seconds: 30));
      if (streamed.statusCode != 200) {
        throw HttpException('Download failed (HTTP ${streamed.statusCode})');
      }
      final total = streamed.contentLength ?? asset.sizeBytes;
      int received = 0;
      sink = staging.openWrite();
      await for (final chunk in streamed.stream.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        received += chunk.length;
        onProgress(total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0, received, total);
      }
      await sink.flush();
      await sink.close();
      sink = null;

      final actual = await computeFileSha256(staging.path);
      if (actual != asset.sha256.toLowerCase() ||
          (asset.sizeBytes > 0 && staging.lengthSync() != asset.sizeBytes)) {
        throw StateError('SHA-256 verification failed. The download was deleted for safety.');
      }
      return await staging.rename(dest.path);
    } catch (_) {
      await sink?.close();
      rethrow;
    } finally {
      client.close();
      if (stagingDir.existsSync()) stagingDir.deleteSync(recursive: true);
    }
  }

  /// Manual release-page fallback, never an unsigned or unchecked in-app install.
  Future<void> openReleasePage() async {
    await _channel.invokeMethod<void>('openReleasePage');
  }

  Future<void> installApk(String filePath) async {
    if (!canLaunchInstaller) {
      throw StateError('Finish your match before installing the update.');
    }
    _installerLaunching = true;
    try {
      await _channel.invokeMethod<void>('installApk', {'path': filePath});
    } finally {
      _installerLaunching = false;
    }
  }
}
