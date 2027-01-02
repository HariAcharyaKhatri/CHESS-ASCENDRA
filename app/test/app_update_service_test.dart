import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:chess_ascendra/domain/updates/app_update_service.dart';
import 'package:chess_ascendra/features/updates/update_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _CacheUpdater extends AppUpdateService {
  @override
  Future<String> computeFileSha256(String path) async =>
      File(path).readAsStringSync() == 'valid'
          ? List.filled(64, 'a').join()
          : List.filled(64, 'b').join();
}

void main() {
  const sampleManifestJson = {
    'versionName': '1.0.50',
    'versionCode': 2050,
    'universalVersionCode': 2050,
    'arm64VersionCode': 4050,
    'tag': 'v1.0.50',
    'releaseDate': '2026-12-24T12:00:00Z',
    'productionSigned': true,
    'changelog': [
      'Connected production Render HTTPS backend',
      'Added in-app SHA-256 verified updater',
    ],
    'assets': {
      'universal': {
        'filename': 'CHESS-ASCENDRA.apk',
        'url': 'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest/download/CHESS-ASCENDRA.apk',
        'sizeBytes': 137656055,
        'sha256': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      },
      'arm64': {
        'filename': 'CHESS-ASCENDRA-arm64.apk',
        'url': 'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest/download/CHESS-ASCENDRA-arm64.apk',
        'sizeBytes': 63077123,
        'sha256': 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      },
    },
  };

  test('ReleaseManifest compares ARM64 & universal codes accurately without false ABI updates', () {
    final m = ReleaseManifest.fromJson(sampleManifestJson);
    expect(m.arm64VersionCode, 4050);
    expect(m.universalVersionCode, 2050);

    // Older ARM64 build -> update available, selects smaller ARM64 APK
    const oldArm64 = InstalledAppVersion(
      versionName: '1.0.0',
      versionCode: 2001,
      updatesDir: '/tmp/updates',
      supportedAbis: ['arm64-v8a', 'armeabi-v7a'],
    );
    expect(AppUpdateService.evaluateHasUpdate(installed: oldArm64, latest: m), true);
    expect(m.pickBestAsset(oldArm64.supportedAbis).filename, 'CHESS-ASCENDRA-arm64.apk');

    // Already on exact ARM64 release -> NO update prompt!
    const currentArm64 = InstalledAppVersion(
      versionName: '1.0.50',
      versionCode: 4050,
      updatesDir: '/tmp/updates',
      supportedAbis: ['arm64-v8a'],
    );
    expect(AppUpdateService.evaluateHasUpdate(installed: currentArm64, latest: m), false);

    // Already on exact universal release -> NO update prompt!
    const currentUniv = InstalledAppVersion(
      versionName: '1.0.50',
      versionCode: 2050,
      updatesDir: '/tmp/updates',
      supportedAbis: ['armeabi-v7a'],
    );
    expect(AppUpdateService.evaluateHasUpdate(installed: currentUniv, latest: m), false);
    expect(m.pickBestAsset(currentUniv.supportedAbis).filename, 'CHESS-ASCENDRA.apk');
  });

  test('GitHub release fallback uses validated SHA-256 digests', () async {
    final valid = List.filled(64, 'a').join();
    final client = MockClient((request) async {
      if (request.url.toString() == AppUpdateService.latestVersionJsonUrl) {
        return http.Response('', 404);
      }
      return http.Response(jsonEncode({
        'tag_name': 'v1.2.3',
        'assets': [
          {'name': 'CHESS-ASCENDRA.apk', 'size': 100,
            'browser_download_url': AppUpdateService.permanentApkUrl,
            'digest': 'sha256:$valid'},
          {'name': 'CHESS-ASCENDRA-arm64.apk', 'size': 50,
            'browser_download_url': AppUpdateService.permanentApkUrl.replaceAll('.apk', '-arm64.apk'),
            'digest': 'sha256:${List.filled(64, 'z').join()}'},
        ],
      }), 200);
    });
    final result = await AppUpdateService().fetchLatestManifest(client: client);
    expect(result!.universal.sha256, valid);
    expect(result.universal.url, contains('/releases/download/v1.2.3/CHESS-ASCENDRA.apk'));
    expect(result.arm64!.url, contains('/releases/download/v1.2.3/CHESS-ASCENDRA-arm64.apk'));
    expect(result.universal.hasVerifiedChecksum, isTrue);
    expect(result.arm64!.hasVerifiedChecksum, isFalse);
    expect(ReleaseAssetInfo.githubDigest('md5:$valid'), isEmpty);
    expect(ReleaseAssetInfo.githubDigest('sha256:abc'), isEmpty);
  });

  test('legacy latest links are pinned to manifest version before download', () {
    final m = ReleaseManifest.fromJson(sampleManifestJson);
    expect(m.universal.url, contains('/releases/download/v1.0.50/CHESS-ASCENDRA.apk'));
    expect(m.arm64!.url, contains('/releases/download/v1.0.50/CHESS-ASCENDRA-arm64.apk'));
    expect(m.universal.sha256, List.filled(64, 'a').join());
    expect(() => ReleaseManifest.fromJson({...sampleManifestJson, 'tag': 'v1.0.51'}), throwsFormatException);
    expect(() => ReleaseManifest.fromJson({...sampleManifestJson, 'versionName': '../unsafe'}), throwsFormatException);
  });

  test('isVersionNameNewer compares semantic versions properly', () {
    expect(AppUpdateService.isVersionNameNewer('1.0.10', '1.0.2'), true);
    expect(AppUpdateService.isVersionNameNewer('1.1.0', '1.0.99'), true);
    expect(AppUpdateService.isVersionNameNewer('1.0.5', '1.0.5'), false);
    expect(AppUpdateService.isVersionNameNewer('1.0.4', '1.0.5'), false);
  });

  testWidgets('UpdateAvailableDialog displays versions, size, changelog, Update Now & Later', (tester) async {
    final m = ReleaseManifest.fromJson(sampleManifestJson);
    const installed = InstalledAppVersion(
      versionName: '1.0.0',
      versionCode: 2001,
      updatesDir: '/tmp/updates',
      supportedAbis: ['arm64-v8a'],
    );
    final result = UpdateCheckResult(
      installed: installed,
      latest: m,
      recommendedAsset: m.pickBestAsset(installed.supportedAbis),
      hasUpdate: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UpdateAvailableDialog(update: result, service: AppUpdateService()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Update Available'), findsOneWidget);
    expect(find.textContaining('Current version: v1.0.0 (2001)'), findsOneWidget);
    expect(find.textContaining('Latest version: v1.0.50'), findsOneWidget);
    expect(find.textContaining('60.2 MB'), findsOneWidget);
    expect(find.textContaining('Connected production Render HTTPS backend'), findsOneWidget);
    expect(find.text('Update Now'), findsOneWidget);
    expect(find.text('Later'), findsOneWidget);
  });

  test('only matching, reverified cache is reused after dialog recreation', () async {
    final dir = Directory.systemTemp.createTempSync('ascendra-update-test');
    try {
      final asset = ReleaseAssetInfo(
        filename: 'CHESS-ASCENDRA.apk',
        url: AppUpdateService.permanentApkUrl,
        sizeBytes: 5,
        sha256: List.filled(64, 'a').join(),
      );
      final installed = InstalledAppVersion(
        versionName: '1.0.0', versionCode: 2000,
        updatesDir: dir.path, supportedAbis: const [],
      );
      final file = File('${dir.path}${Platform.pathSeparator}chess-ascendra-${asset.sha256}.apk');
      final updater = _CacheUpdater();
      expect(await updater.findVerifiedApk(installed: installed, asset: asset), isNull);
      file.writeAsStringSync('valid');
      final cached = await updater.downloadAndVerifyApk(
        installed: installed, asset: asset, onProgress: (progress, received, total) {},
      );
      expect(cached.path, file.path); // no HTTP request needed
      final recreated = _CacheUpdater();
      expect((await recreated.findVerifiedApk(installed: installed, asset: asset))?.path, file.path);
      file.writeAsStringSync('wrong');
      expect(await recreated.verifyDownloadedApk(
        installed: installed, asset: asset, filePath: file.path,
      ), isFalse);
      expect(await recreated.findVerifiedApk(installed: installed, asset: asset), isNull);
      expect(await recreated.verifyDownloadedApk(
        installed: installed, asset: asset, filePath: '${dir.path}/other.apk',
      ), isFalse);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
  test('cache pruning preserves current, claimed, recent, and unrelated files', () async {
    final dir = Directory.systemTemp.createTempSync('ascendra-prune-test');
    try {
      final now = DateTime.now();
      final old = now.subtract(const Duration(hours: 3));
      final updater = _CacheUpdater();
      final installed = InstalledAppVersion(
        versionName: '1.0.0', versionCode: 2000,
        updatesDir: dir.path, supportedAbis: const [],
      );
      ReleaseAssetInfo asset(String hex) => ReleaseAssetInfo(
        filename: 'CHESS-ASCENDRA.apk',
        url: AppUpdateService.permanentApkUrl,
        sizeBytes: 5, sha256: List.filled(64, hex).join(),
      );
      File create(String hex, DateTime time) {
        final file = File('${dir.path}/chess-ascendra-${asset(hex).sha256}.apk');
        file.writeAsStringSync('valid');
        file.setLastModifiedSync(time);
        return file;
      }
      final claimed = create('a', old);
      expect(await updater.findVerifiedApk(installed: installed, asset: asset('a')), isNotNull);
      final current = create('b', old);
      final stale = create('c', old);
      final recent = create('d', now);
      final other = File('${dir.path}/unrelated.apk')..writeAsStringSync('other');
      final staging = Directory('${dir.path}/download-test')..createSync();
      await updater.pruneObsoleteApks(installed: installed, asset: asset('b'), now: now);
      expect(claimed.existsSync(), isTrue);
      expect(current.existsSync(), isTrue);
      expect(stale.existsSync(), isFalse);
      expect(recent.existsSync(), isTrue);
      expect(other.existsSync(), isTrue);
      expect(staging.existsSync(), isTrue);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('verifyDownloadedApk and pruneObsoleteApks normalize mixed slashes across platforms', () async {
    final dir = Directory.systemTemp.createTempSync('ascendra-slash-test');
    try {
      final now = DateTime.now();
      final old = now.subtract(const Duration(hours: 3));
      final updater = _CacheUpdater();
      final forwardDir = dir.path.replaceAll('\\', '/');
      final installed = InstalledAppVersion(
        versionName: '1.0.0', versionCode: 2000,
        updatesDir: forwardDir, supportedAbis: const [],
      );
      ReleaseAssetInfo asset(String hex) => ReleaseAssetInfo(
        filename: 'CHESS-ASCENDRA.apk',
        url: AppUpdateService.permanentApkUrl,
        sizeBytes: 5, sha256: List.filled(64, hex).join(),
      );
      final claimed = File('${dir.path}${Platform.pathSeparator}chess-ascendra-${asset('a').sha256}.apk')
        ..writeAsStringSync('valid')
        ..setLastModifiedSync(old);
      final current = File('${dir.path}${Platform.pathSeparator}chess-ascendra-${asset('f').sha256}.apk')
        ..writeAsStringSync('valid')
        ..setLastModifiedSync(old);
      final stale = File('${dir.path}${Platform.pathSeparator}chess-ascendra-${asset('0').sha256}.apk')
        ..writeAsStringSync('valid')
        ..setLastModifiedSync(old);
      // Verify using backslash-normalized path while updatesDir uses forward slashes.
      expect(await updater.verifyDownloadedApk(installed: installed, asset: asset('a'), filePath: claimed.path), isTrue);
      await updater.pruneObsoleteApks(installed: installed, asset: asset('f'), now: now);
      expect(claimed.existsSync(), isTrue);
      expect(current.existsSync(), isTrue);
      expect(stale.existsSync(), isFalse);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

}
