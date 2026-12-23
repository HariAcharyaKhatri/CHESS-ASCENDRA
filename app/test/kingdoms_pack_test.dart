import 'dart:convert';
import 'dart:io' as io;
import 'package:chess_ascendra/core/audio/sound_haptics_service.dart';
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/cosmetics/cosmetics_models.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/progression/progression_engine.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/domain/services/kingdoms_pack_manifest.dart';
import 'package:chess_ascendra/shared/widgets/chess_board_widget.dart';
import 'package:chess_ascendra/shared/widgets/piece_asset_widget.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:dartchess/dartchess.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

KingdomsPackManifest _loadPack() {
  final raw = io.File('assets/chess/armies/kingdoms_v1/manifest.json').readAsStringSync();
  return KingdomsPackManifest.parse(raw);
}

Set<String> _allPackDiskAssets() {
  final out = <String>{};
  final root = io.Directory('assets/chess/armies/kingdoms_v1');
  for (final entity in root.listSync(recursive: true)) {
    if (entity is io.File) {
      final rel = entity.path.replaceAll('\\', '/');
      final idx = rel.indexOf('assets/');
      if (idx >= 0) out.add(rel.substring(idx));
    }
  }
  return out;
}

AppRegistryConfig _loadConfig(KingdomsPackManifest pack) {
  return AppRegistryConfig.parseFromJsonStrings(
    registryJson: io.File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
    economyJson: io.File('assets/config/reward_economy.v1.json').readAsStringSync(),
    gatesJson: io.File('assets/config/progression_gates.v1.json').readAsStringSync(),
    manifestJson: io.File('assets/manifests/armies_manifest.json').readAsStringSync(),
    kingdomsPack: pack,
  );
}

void main() {
  setUp(() {
    SoundHapticsService.debugPlayHook = null;
    SoundHapticsService.clearDedupeCacheForTest();
  });

  tearDown(() {
    SoundHapticsService.debugPlayHook = null;
    SoundHapticsService.clearDedupeCacheForTest();
  });

  group('Official kingdoms_v1 Pack Integration', () {
    test('all 27x12 bot frames, 12 Starlight PNGs, 28 avatars, and 196 MP3s resolve accurately', () {
      final pack = _loadPack();
      final diskAssets = _allPackDiskAssets();
      final cfg = _loadConfig(pack);
      final resolver = PieceAssetResolver(
        availableAssets: diskAssets,
        kingdomsPack: pack,
        developmentPlaceholderMode: false,
      );

      expect(pack.bots.length, 27);
      expect(pack.atlasWidth, 1086);
      expect(pack.atlasHeight, 1448);
      expect(pack.cellSize, 362);
      expect(pack.order, const ['wK', 'wQ', 'wR', 'wB', 'wN', 'wP', 'bK', 'bQ', 'bR', 'bB', 'bN', 'bP']);

      int soundCount = 0;
      for (final bot in cfg.bots) {
        final entry = pack.entryForArmy(bot.armyId);
        expect(entry, isNotNull, reason: 'Missing pack entry for ${bot.armyId}');
        expect(entry!.botId, bot.id);
        expect(entry.targetElo, bot.targetElo);
        expect(entry.armyName, bot.armyName);
        expect(resolver.resolveAvatar(bot.armyId), isNotNull);

        for (final c in ChessPieceColor.values) {
          for (final t in ChessPieceType.values) {
            final res = resolver.resolve(armyId: bot.armyId, color: c, type: t);
            expect(res.isFallback, false);
            expect(res.isAtlasSheet, true);
            expect(res.format, 'webp');
            expect(res.sourceRect, isNotNull);
            final r = res.sourceRect!;
            expect(r.w, 362);
            expect(r.h, 362);
            expect(r.x >= 0 && r.x + r.w <= 1086, true);
            expect(r.y >= 0 && r.y + r.h <= 1448, true);
          }
        }
        expect(resolver.countInstalledPieces(bot.armyId), 12);

        for (final cue in const ['select', 'K', 'Q', 'R', 'B', 'N', 'P']) {
          final s = resolver.resolveSoundClip(bot.armyId, cue);
          expect(s, isNotNull, reason: 'Missing MP3 $cue for ${bot.armyId}');
          expect(s!.startsWith('assets/chess/armies/kingdoms_v1/sfx/'), true);
          final stripped = PieceAssetResolver.toAudioPlayersAssetKey(s);
          expect(stripped.startsWith('assets/'), false);
          expect(stripped.startsWith('chess/armies/kingdoms_v1/sfx/'), true);
          soundCount++;
        }
      }

      // Starlight separate starter (NOT Mochi, 12 loose PNGs, 1 avatar, 7 MP3s)
      final starlight = pack.playerStarter;
      expect(starlight.armyId, 'starlight');
      expect(starlight.armyId == cfg.bots.first.armyId, false);
      expect(resolver.resolveAvatar('starlight'), isNotNull);
      for (final c in ChessPieceColor.values) {
        for (final t in ChessPieceType.values) {
          final res = resolver.resolve(armyId: 'starlight', color: c, type: t);
          expect(res.isFallback, false);
          expect(res.isAtlasSheet, false);
          expect(res.format, 'png');
        }
      }
      for (final cue in const ['select', 'K', 'Q', 'R', 'B', 'N', 'P']) {
        expect(resolver.resolveSoundClip('starlight', cue), isNotNull);
        soundCount++;
      }
      expect(soundCount, 196);

      // Specific named piece checks from owner request
      expect(pack.entryForArmy('desert_jackals')!.pieces['N'], 'Arabian Horse');
      expect(pack.entryForArmy('desert_jackals')!.soundName, 'Gold Bangles');
      expect(pack.entryForArmy('thunder_lions')!.pieces['N'], 'Thunder Pegasus');
    });

    test('toAudioPlayersAssetKey strips EXACTLY ONE leading assets/ prefix', () {
      expect(
        PieceAssetResolver.toAudioPlayersAssetKey('assets/chess/armies/kingdoms_v1/sfx/desert_jackals_N.mp3'),
        'chess/armies/kingdoms_v1/sfx/desert_jackals_N.mp3',
      );
      expect(
        PieceAssetResolver.toAudioPlayersAssetKey('assets/assets/nested.mp3'),
        'assets/nested.mp3',
      );
      expect(
        PieceAssetResolver.toAudioPlayersAssetKey('audio/standard/move.wav'),
        'audio/standard/move.wav',
      );
    });

    test('corrupted or missing custom sheet/PNG falls back cleanly to standard SVG', () {
      final pack = _loadPack();
      final resolver = PieceAssetResolver(
        availableAssets: _allPackDiskAssets(),
        kingdomsPack: pack,
        atlasCache: KingdomAtlasCache(maxCachedSheets: 2),
      );
      final sahirSheet = pack.entryForArmy('desert_jackals')!.sheetAsset!;
      resolver.markAssetBroken(sahirSheet);

      final knightAfterFail = resolver.resolve(
        armyId: 'desert_jackals',
        color: ChessPieceColor.black,
        type: ChessPieceType.knight,
      );
      expect(knightAfterFail.isFallback, true);
      expect(knightAfterFail.isAtlasSheet, false);
      expect(knightAfterFail.format, 'svg');
      expect(knightAfterFail.assetPath, 'assets/chess/standard/black/knight.svg');
      expect(resolver.countInstalledPieces('desert_jackals'), 0);

      final starlightPawn = pack.playerStarter.images!['wP']!;
      resolver.markAssetBroken(starlightPawn);
      final pawnAfterFail = resolver.resolve(
        armyId: 'starlight',
        color: ChessPieceColor.white,
        type: ChessPieceType.pawn,
      );
      expect(pawnAfterFail.isFallback, true);
      expect(pawnAfterFail.assetPath, 'assets/chess/standard/white/pawn.svg');
    });

    test('installed media never bypasses locks; new player starts 0/27 with Starlight', () async {
      SharedPreferences.setMockInitialValues({});
      final pack = _loadPack();
      final cfg = _loadConfig(pack);
      final resolver = PieceAssetResolver(availableAssets: _allPackDiskAssets(), kingdomsPack: pack);
      final container = ProviderContainer(
        overrides: [
          bootstrapProvider.overrideWithValue(AppBootstrapData(
            config: cfg,
            resolver: resolver,
            database: LocalDriftDatabase(NativeDatabase.memory()),
            prefs: LocalPreferences(),
            darkMode: true,
            onboarded: true,
            autoRotate: true,
            soundEnabled: true,
            aiDepthCap: 2,
            backendUrl: 'http://127.0.0.1:3000',
          )),
        ],
      );
      addTearDown(container.dispose);

      final state = container.read(appStateProvider);
      expect(state.ownedArmies.length, 0);
      expect(state.cosmetics.equippedPieceSetId, 'standard');
      expect(state.cosmetics.opponentPieceSetId, 'standard');
      expect(state.cosmetics.avatarArmyId, 'standard');
      expect(state.onlineVisualMode, 'classic');

      final notifier = container.read(appStateProvider.notifier);
      // Cannot equip locked armies even though artwork is 100% installed!
      expect(
        notifier.updateCosmetics(state.cosmetics.copyWith(equippedPieceSetId: 'desert_jackals')),
        isNotNull,
      );
      expect(
        notifier.updateCosmetics(state.cosmetics.copyWith(avatarArmyId: 'celestial_court')),
        isNotNull,
      );
      // Free starter Starlight pawn avatar + Classic online toggle both allowed
      expect(
        notifier.updateCosmetics(
          state.cosmetics.copyWith(
            avatarArmyId: 'starlight',
            avatarPieceColor: Side.black,
            avatarPieceRole: Role.pawn,
          ),
        ),
        isNull,
      );
      final updated = container.read(appStateProvider);
      expect(updated.ownedArmies.length, 0);
      expect(updated.cosmetics.avatarPieceRole, Role.pawn);
      expect(updated.cosmetics.avatarPieceColor, Side.black);

      // Persistence round-trip (JSON) preserves Starlight pawn avatar
      final restored = EquippedCosmetics.fromJson(
        jsonDecode(jsonEncode(updated.cosmetics.toJson())) as Map<String, dynamic>,
      );
      expect(restored.avatarArmyId, 'starlight');
      expect(restored.avatarPieceColor, Side.black);
      expect(restored.avatarPieceRole, Role.pawn);

      // Legacy save explicitly choosing 'standard' is preserved by fromJson
      final legacy = EquippedCosmetics.fromJson({'equippedPieceSetId': 'standard'});
      expect(legacy.equippedPieceSetId, 'standard');
      expect(legacy.avatarArmyId, 'standard');

      // Online Classic mode strictly resolves to 'standard'
      notifier.setOnlineVisualMode('classic');
      final onlineMyArmy =
          container.read(appStateProvider).onlineVisualMode == 'fantasy'
              ? container.read(appStateProvider).cosmetics.equippedPieceSetId
              : 'standard';
      expect(onlineMyArmy, 'standard');
    });

    test('audio rules: role clips, capture/EP, castling K once, promotion P->Q, priority, dedupe, mute', () async {
      final pack = _loadPack();
      final resolver = PieceAssetResolver(availableAssets: _allPackDiskAssets(), kingdomsPack: pack);
      final played = <String>[];
      SoundHapticsService.debugPlayHook = (key, vol) => played.add('$key@$vol');

      const unmuted = AudioSettings(masterVolume: 1.0, sfxVolume: 1.0, gameplaySoundsEnabled: true, hapticsEnabled: false);
      const muted = AudioSettings(masterVolume: 0.0, sfxVolume: 1.0, gameplaySoundsEnabled: true, hapticsEnabled: false);

      // Sahir's Knight (Arabian Horse) & selection (Gold Bangles)
      await SoundHapticsService.playArmyClip(resolver: resolver, settings: unmuted, armyId: 'desert_jackals', cue: 'select');
      await SoundHapticsService.playMoveCue(
        resolver: resolver,
        settings: unmuted,
        matchId: 'm1',
        ply: 1,
        armyId: 'desert_jackals',
        movingRoleBeforeMove: Role.knight,
        isCapture: true,
        isCastle: false,
        isPromotion: false,
        isCheck: false,
        isCheckmate: false,
      );
      // Duplicate event for same (matchId, ply) MUST be suppressed
      await SoundHapticsService.playMoveCue(
        resolver: resolver,
        settings: unmuted,
        matchId: 'm1',
        ply: 1,
        armyId: 'desert_jackals',
        movingRoleBeforeMove: Role.knight,
        isCapture: true,
        isCastle: false,
        isPromotion: false,
        isCheck: false,
        isCheckmate: false,
      );

      // Castling uses K once (verify ChessGameController records isCastle=true, capturedRole=null!)
      final castleCtrl = ChessGameController.fromFen('r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1');
      expect(castleCtrl.playUci('e1g1'), true);
      expect(castleCtrl.lastMove!.isCastle, true);
      expect(castleCtrl.lastMove!.capturedRole, isNull);
      expect(castleCtrl.lastMove!.movedRole, Role.king);
      await SoundHapticsService.playMoveCue(
        resolver: resolver,
        settings: unmuted,
        matchId: 'm2',
        ply: castleCtrl.lastMove!.ply,
        armyId: 'starlight',
        movingRoleBeforeMove: castleCtrl.lastMove!.movedRole,
        isCapture: false,
        isCastle: castleCtrl.lastMove!.isCastle,
        isPromotion: false,
        isCheck: false,
        isCheckmate: false,
      );

      // En passant uses moving Pawn role
      final epCtrl = ChessGameController.fromFen('4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1');
      expect(epCtrl.playUci('e5d6'), true);
      expect(epCtrl.lastMove!.capturedRole, Role.pawn);
      expect(epCtrl.lastMove!.movedRole, Role.pawn);
      await SoundHapticsService.playMoveCue(
        resolver: resolver,
        settings: unmuted,
        matchId: 'm3',
        ply: epCtrl.lastMove!.ply,
        armyId: 'thunder_lions',
        movingRoleBeforeMove: epCtrl.lastMove!.movedRole,
        isCapture: true,
        isCastle: false,
        isPromotion: false,
        isCheck: false,
        isCheckmate: false,
      );

      // Promotion plays P on promotion ply, then Q on subsequent move!
      final promoCtrl = ChessGameController.fromFen('4k3/P7/8/8/8/8/8/4K3 w - - 0 1');
      expect(promoCtrl.playUci('a7a8q'), true);
      expect(promoCtrl.lastMove!.movedRole, Role.pawn);
      expect(promoCtrl.lastMove!.promotionRole, Role.queen);
      await SoundHapticsService.playMoveCue(
        resolver: resolver,
        settings: unmuted,
        matchId: 'm4',
        ply: promoCtrl.lastMove!.ply,
        armyId: 'starlight',
        movingRoleBeforeMove: promoCtrl.lastMove!.movedRole,
        isCapture: false,
        isCastle: false,
        isPromotion: true,
        isCheck: false,
        isCheckmate: false,
      );
      expect(promoCtrl.playUci('e8f7'), true);
      expect(promoCtrl.playUci('a8b7'), true);
      expect(promoCtrl.lastMove!.movedRole, Role.queen);
      await SoundHapticsService.playMoveCue(
        resolver: resolver,
        settings: unmuted,
        matchId: 'm4',
        ply: promoCtrl.lastMove!.ply,
        armyId: 'starlight',
        movingRoleBeforeMove: promoCtrl.lastMove!.movedRole,
        isCapture: false,
        isCastle: false,
        isPromotion: false,
        isCheck: false,
        isCheckmate: false,
      );

      // Checkmate suppresses move clip so victory/defeat is never masked
      await SoundHapticsService.playMoveCue(
        resolver: resolver,
        settings: unmuted,
        matchId: 'm5',
        ply: 4,
        armyId: 'starlight',
        movingRoleBeforeMove: Role.queen,
        isCapture: false,
        isCastle: false,
        isPromotion: false,
        isCheck: true,
        isCheckmate: true,
      );

      // Muted produces ZERO playback
      await SoundHapticsService.playMoveCue(
        resolver: resolver,
        settings: muted,
        matchId: 'm6',
        ply: 1,
        armyId: 'desert_jackals',
        movingRoleBeforeMove: Role.knight,
        isCapture: false,
        isCastle: false,
        isPromotion: false,
        isCheck: false,
        isCheckmate: false,
      );

      expect(played, [
        'chess/armies/kingdoms_v1/sfx/desert_jackals_select.mp3@1.0',
        'chess/armies/kingdoms_v1/sfx/desert_jackals_N.mp3@1.0',
        'chess/armies/kingdoms_v1/sfx/starlight_K.mp3@1.0',
        'chess/armies/kingdoms_v1/sfx/thunder_lions_P.mp3@1.0',
        'chess/armies/kingdoms_v1/sfx/starlight_P.mp3@1.0',
        'chess/armies/kingdoms_v1/sfx/starlight_Q.mp3@1.0',
      ]);
    });

    testWidgets('mixed armies (Starlight vs Mochi) keep side colors/armies on board flip', (tester) async {
      final pack = _loadPack();
      final resolver = PieceAssetResolver(availableAssets: _allPackDiskAssets(), kingdomsPack: pack);
      final ctrl = ChessGameController();

      Widget boardWidget(bool flipped) => MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 320,
                height: 320,
                child: ChessBoardWidget(
                  board: ctrl.board,
                  sideToMove: ctrl.turn,
                  resolver: resolver,
                  whiteArmyId: 'starlight',
                  blackArmyId: 'sprout_slimes',
                  flipped: flipped,
                  legalDestinationsFor: ctrl.legalDestinationsFrom,
                  isPromotionMove: ctrl.isPromotionMove,
                ),
              ),
            ),
          );

      await tester.pumpWidget(boardWidget(false));
      await tester.pump();
      final widgetsUnflipped = tester.widgetList<PieceAssetWidget>(find.byType(PieceAssetWidget)).toList();
      expect(widgetsUnflipped.where((w) => w.armyId == 'starlight' && w.color == Side.white).length, 16);
      expect(widgetsUnflipped.where((w) => w.armyId == 'sprout_slimes' && w.color == Side.black).length, 16);

      await tester.pumpWidget(boardWidget(true));
      await tester.pump();
      final widgetsFlipped = tester.widgetList<PieceAssetWidget>(find.byType(PieceAssetWidget)).toList();
      expect(widgetsFlipped.where((w) => w.armyId == 'starlight' && w.color == Side.white).length, 16);
      expect(widgetsFlipped.where((w) => w.armyId == 'sprout_slimes' && w.color == Side.black).length, 16);
    });

    test('final Veteran rule preserved: 10,000 ranked games + 4,000 wins, zero win-rate %', () {
      final pack = _loadPack();
      final cfg = _loadConfig(pack);
      final aetherion = cfg.bots.last;

      ArmyUnlockStatus eval(int g, int w) => ProgressionEngine.evaluateArmyUnlock(
            bot: aetherion,
            config: cfg,
            botProgress: BotProgressState(botId: aetherion.id, unlocked: false),
            counters: SavedPlayerCounters(verifiedRankedGames: g, verifiedRankedWins: w),
            apBalance: 0,
            owned: false,
          );

      expect(eval(10000, 3999).veteranEligible, false);
      expect(eval(9999, 5000).veteranEligible, false);
      expect(eval(10000, 4000).veteranEligible, true);
      expect(eval(20000, 4000).veteranEligible, true);
    });
  });
}
