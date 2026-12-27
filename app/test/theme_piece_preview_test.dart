import 'dart:io' as io;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/domain/services/kingdoms_pack_manifest.dart';
import 'package:chess_ascendra/features/profile/settings_theme_picker.dart';
import 'package:chess_ascendra/shared/widgets/piece_asset_widget.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:dartchess/dartchess.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'Theme picker renders real king thumbnails, updates board pieces, and preserves locks',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final pack = KingdomsPackManifest.parse(
        io.File('assets/chess/armies/kingdoms_v1/manifest.json')
            .readAsStringSync(),
      );
      final config = AppRegistryConfig.parseFromJsonStrings(
        registryJson: io.File('assets/config/bot_army_registry.v1.json')
            .readAsStringSync(),
        economyJson: io.File('assets/config/reward_economy.v1.json')
            .readAsStringSync(),
        gatesJson: io.File('assets/config/progression_gates.v1.json')
            .readAsStringSync(),
        manifestJson: io.File('assets/manifests/armies_manifest.json')
            .readAsStringSync(),
        kingdomsPack: pack,
      );
      final resolver = PieceAssetResolver(
        availableAssets: io.Directory('assets/chess')
            .listSync(recursive: true)
            .whereType<io.File>()
            .map((f) => f.path.replaceAll(r'\', '/'))
            .toSet(),
        kingdomsPack: pack,
      );
      final db = LocalDriftDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final boot = AppBootstrapData(
        config: config,
        resolver: resolver,
        database: db,
        prefs: LocalPreferences(),
        darkMode: true,
        onboarded: true,
        autoRotate: false,
        soundEnabled: false,
        aiDepthCap: 2,
        backendUrl: 'http://127.0.0.1:3000',
      );

      // All official sets have an actual king, not the standard fallback.
      for (final id in [
        'standard',
        'starlight',
        ...config.bots.map((b) => b.armyId),
      ]) {
        final asset = resolver.resolve(
          armyId: id,
          color: ChessPieceColor.white,
          type: ChessPieceType.king,
        );
        expect(asset.isFallback, isFalse, reason: id);
        expect(io.File(asset.assetPath).existsSync(), isTrue, reason: id);
      }
      // Optional local QA screenshot, never required by the regression suite.
      final captureDir = io.Platform.environment['ASC_THEME_CAPTURE_DIR'];
      final boundary = GlobalKey();
      if (captureDir != null) {
        final font = io.File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf');
        if (font.existsSync()) {
          final loader = FontLoader('PreviewFont')
            ..addFont(
              Future.value(ByteData.sublistView(font.readAsBytesSync())),
            );
          await tester.runAsync(loader.load);
          final icons = io.File('build/unit_test_assets/fonts/MaterialIcons-Regular.otf');
          if (icons.existsSync()) {
            final iconLoader = FontLoader('MaterialIcons')
              ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
            await tester.runAsync(iconLoader.load);
          }
        }
      }
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: ProviderScope(
            overrides: [bootstrapProvider.overrideWithValue(boot)],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: captureDir == null
                  ? null
                  : ThemeData(fontFamily: 'PreviewFont'),
              home: const ThemePickerScreen(),
            ),
          ),
        ),
      );
      await tester.pump();
      final boardKing = find.byKey(const ValueKey('theme-board-piece-15'));
      expect(tester.widget<PieceAssetWidget>(boardKing).armyId, 'standard');
      await tester.tap(find.text('Pieces'));
      await tester.pumpAndSettle();
      for (final id in ['standard', 'starlight', 'sprout_slimes']) {
        final finder = find.byKey(ValueKey('theme-piece-preview-$id'));
        expect(finder, findsOneWidget);
        final piece = tester.widget<PieceAssetWidget>(finder);
        expect(piece.armyId, id);
        expect(piece.role, Role.king);
        expect(piece.size, greaterThan(0));
      }
      if (captureDir != null) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 350));
        });
        await tester.pumpAndSettle();
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          io.Directory(captureDir).createSync(recursive: true);
          io.File('$captureDir/Theme-Piece-Picker.png')
              .writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.tap(
        find.byKey(const ValueKey('theme-piece-preview-starlight')),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<PieceAssetWidget>(boardKing).armyId, 'starlight');
      await tester.tap(
        find.byKey(const ValueKey('theme-piece-preview-sprout_slimes')),
      );
      await tester.pump();
      expect(find.textContaining('Unlock Sprout Slimes'), findsOneWidget);
      expect(tester.widget<PieceAssetWidget>(boardKing).armyId, 'starlight');
      // Flutter reports layout exceptions as test failures.
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
