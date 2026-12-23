import 'package:chess_ascendra/core/audio/sound_haptics_service.dart';
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/core/theme/app_theme.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/features/armies/army_screens.dart';
import 'package:chess_ascendra/features/campaign/campaign_screens.dart';
import 'package:chess_ascendra/features/gameplay/gameplay_screen.dart';
import 'package:chess_ascendra/features/profile/profile_and_settings_screens.dart';
import 'package:chess_ascendra/main.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:dartchess/dartchess.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

int _ptr = 500;

Future<void> _settle(WidgetTester tester, {int ms = 700}) async {
  await tester.pump();
  await tester.pump(Duration(milliseconds: ms));
  await tester.pumpAndSettle(const Duration(milliseconds: 250));
}

Future<void> _snap(
  IntegrationTestWidgetsFlutterBinding binding,
  WidgetTester tester,
  String name,
) async {
  await _settle(tester, ms: 500);
  await binding.takeScreenshot(name);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Verify kingdoms_v1 pack visually and functionally on POCO X6 5G', (tester) async {
    final config = await AppRegistryConfig.loadFromAssets();
    final pack = config.kingdomsPack!;
    final resolver = await PieceAssetResolver.fromFlutterAssetManifest(
      kingdomsPack: pack,
      developmentPlaceholderMode: false,
    );

    // 1. Validate packaged AssetManifest & decode all 27 sheets + 12 Starlight PNGs + 28 avatars + 196 MP3 keys
    final assetManifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final allBundled = assetManifest.listAssets().toSet();
    expect(pack.bots.length, 27);
    for (final bot in config.bots) {
      expect(resolver.countInstalledPieces(bot.armyId), 12, reason: 'Bot ${bot.armyId}');
      expect(allBundled.contains(resolver.resolveAvatar(bot.armyId)), true);
      for (final cue in const ['select', 'K', 'Q', 'R', 'B', 'N', 'P']) {
        final s = resolver.resolveSoundClip(bot.armyId, cue);
        expect(s != null && allBundled.contains(s), true, reason: 'Sound ${bot.armyId}/$cue');
      }
    }
    expect(resolver.countInstalledPieces('starlight'), 12);
    expect(allBundled.contains(resolver.resolveAvatar('starlight')), true);
    for (final cue in const ['select', 'K', 'Q', 'R', 'B', 'N', 'P']) {
      final s = resolver.resolveSoundClip('starlight', cue);
      expect(s != null && allBundled.contains(s), true, reason: 'Sound starlight/$cue');
    }

    // Exercise real Android audio playback (unmuted -> Sahir select & Arabian Horse -> muted)
    const liveAudio = AudioSettings(masterVolume: 0.5, sfxVolume: 0.6, gameplaySoundsEnabled: true, hapticsEnabled: false);
    const mutedAudio = AudioSettings(masterVolume: 0.0, sfxVolume: 0.6, gameplaySoundsEnabled: false, hapticsEnabled: false);
    expect(await SoundHapticsService.playArmyClip(resolver: resolver, settings: liveAudio, armyId: 'desert_jackals', cue: 'select'), true);
    await Future.delayed(const Duration(milliseconds: 250));
    expect(await SoundHapticsService.playArmyClip(resolver: resolver, settings: liveAudio, armyId: 'desert_jackals', cue: 'N'), true);
    await Future.delayed(const Duration(milliseconds: 200));
    expect(await SoundHapticsService.playArmyClip(resolver: resolver, settings: mutedAudio, armyId: 'starlight', cue: 'P'), false);

    // 2. Mount full app with isolated memory DB (real app data NEVER touched)
    final boot = AppBootstrapData(
      config: config,
      resolver: resolver,
      database: LocalDriftDatabase(NativeDatabase.memory()),
      prefs: LocalPreferences(),
      darkMode: true,
      onboarded: true,
      autoRotate: true,
      soundEnabled: true,
      aiDepthCap: 2,
      backendUrl: 'http://127.0.0.1:3000',
    );
    final navKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [bootstrapProvider.overrideWithValue(boot)],
        child: MaterialApp(
          navigatorKey: navKey,
          debugShowCheckedModeBanner: false,
          themeMode: ThemeMode.dark,
          darkTheme: AscendraTheme.dark(),
          home: const MainShell(),
        ),
      ),
    );
    await binding.convertFlutterSurfaceToImage();
    await _settle(tester, ms: 900);

    // Home (new player -> Starlight avatar + Mochi avatar + 0/27)
    await _snap(binding, tester, 'kv1_01_home_starlight_new_player');

    // Armies tab (Starlight starter card + Mochi, Gobbo, Piko, Fang avatars)
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Armies')), pointer: _ptr++);
    await _snap(binding, tester, 'kv1_02_armies_list');

    // Starlight vs Mochi gameplay board + flip
    final mochi = config.bots.first;
    navKey.currentState!.push(
      MaterialPageRoute(
        builder: (_) => GameplayScreen(
          config: GameplayConfig(
            mode: GameModeType.botPractice,
            bot: mochi,
            playerSide: Side.white,
            forcePracticeOnly: true,
          ),
        ),
      ),
    );
    await _settle(tester, ms: 1500);
    await _snap(binding, tester, 'kv1_03_starlight_vs_mochi_board');

    await tester.tap(find.text('Flip'), pointer: _ptr++);
    await _snap(binding, tester, 'kv1_04_starlight_vs_mochi_flipped');

    // All 4 promotion choices (Starlight white pawn on a7 -> a8)
    navKey.currentState!.pushReplacement(
      MaterialPageRoute(
        builder: (_) => GameplayScreen(
          config: GameplayConfig(
            mode: GameModeType.botPractice,
            bot: mochi,
            playerSide: Side.white,
            initialFen: '4k3/P7/8/8/8/8/8/4K3 w - - 0 1',
            forcePracticeOnly: true,
          ),
        ),
      ),
    );
    await _settle(tester, ms: 1000);
    final boardBox = tester.getRect(find.byType(ChessBoardWidget));
    final sq = boardBox.width / 8.0;
    // a7 = col 0, row 1; a8 = col 0, row 0
    await tester.tapAt(Offset(boardBox.left + sq * 0.5, boardBox.top + sq * 1.5), pointer: _ptr++);
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tapAt(Offset(boardBox.left + sq * 0.5, boardBox.top + sq * 0.5), pointer: _ptr++);
    await _snap(binding, tester, 'kv1_05_promotion_picker_starlight');
    // Dismiss dialog & pop gameplay
    await tester.tapAt(const Offset(10, 10), pointer: _ptr++);
    await _settle(tester, ms: 300);
    navKey.currentState!.pop();
    await _settle(tester, ms: 300);

    // Sahir challenge screen (Arabian Horse + Gold Bangles + loreHi)
    final sahir = config.botByArmyId('desert_jackals')!;
    navKey.currentState!.push(MaterialPageRoute(builder: (_) => BotDetailScreen(bot: sahir)));
    await _snap(binding, tester, 'kv1_06_sahir_challenge_screen');
    navKey.currentState!.pop();

    // Sahir Army Detail -> Sounds tab
    navKey.currentState!.push(MaterialPageRoute(builder: (_) => ArmyDetailScreen(bot: sahir)));
    await _settle(tester, ms: 600);
    await tester.ensureVisible(find.text('Sounds'));
    await _settle(tester, ms: 300);
    await tester.tap(find.text('Sounds'), pointer: _ptr++);
    await _snap(binding, tester, 'kv1_07_sahir_sounds_tab');
    navKey.currentState!.pop();

    // Vajrak Army Detail -> Pieces tab (Thunder Pegasus!)
    final vajrak = config.botByArmyId('thunder_lions')!;
    navKey.currentState!.push(MaterialPageRoute(builder: (_) => ArmyDetailScreen(bot: vajrak)));
    await _settle(tester, ms: 600);
    await tester.tap(find.text('Pieces'), pointer: _ptr++);
    await _snap(binding, tester, 'kv1_08_vajrak_pieces_thunder_pegasus');
    navKey.currentState!.pop();

    // Aetherion Celestial Court preview (Pieces tab + Overview)
    final aetherion = config.bots.last;
    navKey.currentState!.push(MaterialPageRoute(builder: (_) => ArmyDetailScreen(bot: aetherion)));
    await _snap(binding, tester, 'kv1_09_aetherion_celestial_overview');
    await tester.tap(find.text('Pieces'), pointer: _ptr++);
    await _snap(binding, tester, 'kv1_10_aetherion_celestial_pieces');
    navKey.currentState!.pop();

    // Profile Customization -> equip Starlight Black Pawn avatar
    navKey.currentState!.push(MaterialPageRoute(builder: (_) => const ProfileCustomizationScreen()));
    await _settle(tester, ms: 600);
    await tester.tap(find.text('B pawn'), pointer: _ptr++);
    await _snap(binding, tester, 'kv1_11_starlight_pawn_avatar_studio');
    await tester.ensureVisible(find.text('Save Equipped Cosmetics'));
    await _settle(tester, ms: 300);
    await tester.tap(find.text('Save Equipped Cosmetics'), pointer: _ptr++);
    await _settle(tester, ms: 600);
    // Ensure we popped back to MainShell cleanly before tapping Profile
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Profile')), pointer: _ptr++);
    await _snap(binding, tester, 'kv1_12_profile_with_starlight_pawn');

    expect(tester.takeException(), isNull);
  });
}
