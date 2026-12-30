import 'dart:async';
import 'dart:io';

import 'package:chess_ascendra/domain/updates/app_update_service.dart';
import 'package:chess_ascendra/features/updates/update_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _DeferredUpdater extends AppUpdateService {
  final download = Completer<File>();
  final permission = Completer<bool>();
  int installs = 0;
  bool cached = false;
  bool verified = true;
  VoidCallback? onInstall;

  @override
  Future<File?> findVerifiedApk({
    required InstalledAppVersion installed,
    required ReleaseAssetInfo asset,
  }) async => cached ? File('/tmp/verified.apk') : null;

  @override
  Future<bool> verifyDownloadedApk({
    required InstalledAppVersion installed,
    required ReleaseAssetInfo asset,
    required String filePath,
  }) async => verified && filePath == '/tmp/verified.apk';

  @override
  Future<File> downloadAndVerifyApk({
    required InstalledAppVersion installed,
    required ReleaseAssetInfo asset,
    required void Function(double, int, int) onProgress,
  }) => download.future;

  @override
  Future<bool> canRequestPackageInstalls() => permission.future;

  @override
  Future<void> installApk(String filePath) async {
    expect(filePath, '/tmp/verified.apk');
    installs++;
    onInstall?.call();
  }
}

const _asset = ReleaseAssetInfo(
  filename: 'CHESS-ASCENDRA.apk',
  url: 'https://github.com/HariAcharyaKhatri/CHESS-ASCENDRA/releases/latest/download/CHESS-ASCENDRA.apk',
  sizeBytes: 200,
  sha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
);
const _result = UpdateCheckResult(
  installed: InstalledAppVersion(
    versionName: '1.0.1', versionCode: 2001,
    updatesDir: '/tmp', supportedAbis: ['arm64-v8a'],
  ),
  latest: ReleaseManifest(
    versionName: '1.0.2', universalVersionCode: 2002,
    arm64VersionCode: 4002, tag: 'v1.0.2',
    releaseDate: '2026-12-29', productionSigned: true,
    changelog: [], universal: _asset,
  ),
  recommendedAsset: _asset,
  hasUpdate: true,
);

void main() {
  tearDown(() => AppUpdateService.setActiveGame(false));

  test('installer rejects active games and reserved challenge transitions', () async {
    AppUpdateService.setActiveGame(true);
    await expectLater(AppUpdateService().installApk('/tmp/a.apk'), throwsStateError);
    AppUpdateService.setActiveGame(false);
    final finish = AppUpdateService.beginMatchTransition();
    try {
      await expectLater(AppUpdateService().installApk('/tmp/a.apk'), throwsStateError);
    } finally {
      finish();
    }
    expect(AppUpdateService.canLaunchInstaller, isTrue);
  });

  test('disposing a replaced game preserves the newer active game', () async {
    final previous = Object();
    final next = Object();
    addTearDown(() {
      AppUpdateService.setActiveGame(false, owner: previous);
      AppUpdateService.setActiveGame(false, owner: next);
    });
    AppUpdateService.setActiveGame(true, owner: previous);
    // Result appears; pushReplacement mounts the new game before disposing old.
    AppUpdateService.setActiveGame(false, owner: previous);
    AppUpdateService.setActiveGame(true, owner: next);
    AppUpdateService.setActiveGame(false, owner: previous);
    expect(AppUpdateService.isInActiveGame, isTrue);
    expect(AppUpdateService.canLaunchInstaller, isFalse);
    await expectLater(AppUpdateService().installApk('/tmp/a.apk'), throwsStateError);
    // Undo/rematch within the same state must not stack registrations.
    AppUpdateService.setActiveGame(true, owner: next);
    AppUpdateService.setActiveGame(false, owner: next);
    expect(AppUpdateService.isInActiveGame, isFalse);
    expect(AppUpdateService.canLaunchInstaller, isTrue);
  });

  testWidgets('download completing under a newly pushed match does not install',
      (tester) async {
    final updater = _DeferredUpdater();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: Builder(
        builder: (context) => Scaffold(body: TextButton(
          onPressed: () => showUpdateDialog(context, update: _result, service: updater),
          child: const Text('Check'),
        )),
      ),
    ));
    await tester.tap(find.text('Check'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Update Now'));
    await tester.pump();
    AppUpdateService.setActiveGame(true);
    navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('New match')),
    ));
    await tester.pump();
    updater.download.complete(File('/tmp/verified.apk'));
    await tester.pumpAndSettle();
    expect(updater.installs, 0);
    expect(find.text('New match'), findsOneWidget);
    AppUpdateService.setActiveGame(false);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('Install APK'), findsOneWidget);
    updater.permission.complete(true);
    await tester.tap(find.text('Install APK'));
    await tester.pumpAndSettle();
    expect(updater.installs, 1);
  });

  testWidgets('pending permission check rechecks game before install', (tester) async {
    final updater = _DeferredUpdater();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
      UpdateAvailableDialog(update: _result, service: updater),
    )));
    await tester.tap(find.text('Update Now'));
    await tester.pump();
    updater.download.complete(File('/tmp/verified.apk'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Install APK'));
    await tester.pump();
    AppUpdateService.setActiveGame(true);
    updater.permission.complete(true);
    await tester.pumpAndSettle();
    expect(updater.installs, 0);
    AppUpdateService.setActiveGame(false);
    await tester.tap(find.text('Install APK'));
    await tester.pumpAndSettle();
    expect(updater.installs, 1);
  });

  testWidgets('native installer dispatch dismisses update dialog; recheck reuses verified APK', (tester) async {
    final updater = _DeferredUpdater()..cached = true;
    updater.permission.complete(true);
    updater.onInstall = () => expect(find.text('Update Available'), findsNothing);
    await tester.pumpWidget(MaterialApp(home: Builder(
      builder: (context) => Scaffold(body: TextButton(
        onPressed: () => showUpdateDialog(context, update: _result, service: updater),
        child: const Text('Check again'),
      )),
    )));
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('Update Now'), findsNothing);
    expect(find.text('Install APK'), findsOneWidget);
    await tester.tap(find.text('Install APK'));
    await tester.pumpAndSettle();
    expect(updater.installs, 1);
    expect(find.text('Update Available'), findsNothing);
    expect(find.text('Done'), findsNothing);
    // Simulate returning from a cancelled native installer. The user can
    // reopen via Check for Updates, without another APK download.
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('Install APK'), findsOneWidget);
    await tester.tap(find.text('Install APK'));
    await tester.pumpAndSettle();
    expect(updater.installs, 2);
    expect(find.text('Update Available'), findsNothing);
    expect(updater.download.isCompleted, isFalse);
  });

  testWidgets('match starts while update dialog exits: do not launch installer', (tester) async {
    final updater = _DeferredUpdater()..cached = true;
    updater.permission.complete(true);
    await tester.pumpWidget(MaterialApp(home: Builder(
      builder: (context) => Scaffold(body: TextButton(
        onPressed: () => showUpdateDialog(context, update: _result, service: updater),
        child: const Text('Check'),
      )),
    )));
    await tester.tap(find.text('Check'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Install APK'));
    await tester.pump(); // verified, begins closing dialog
    AppUpdateService.setActiveGame(true);
    await tester.pumpAndSettle();
    expect(updater.installs, 0);
    expect(find.text('Update Available'), findsNothing);
  });

  testWidgets('missing or altered cached APK requires download, not installer', (tester) async {
    final updater = _DeferredUpdater()
      ..cached = true
      ..verified = false;
    updater.permission.complete(true);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
      UpdateAvailableDialog(update: _result, service: updater),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Install APK'));
    await tester.pumpAndSettle();
    expect(updater.installs, 0);
    expect(find.textContaining('cached APK is missing or no longer verified'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });
}
