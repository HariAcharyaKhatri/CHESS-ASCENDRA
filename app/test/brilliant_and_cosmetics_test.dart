import 'dart:io' as io;
import 'package:chess_ascendra/core/audio/sound_haptics_service.dart';
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:chess_ascendra/domain/cosmetics/cosmetics_models.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:dartchess/dartchess.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppBootstrapData _makeBoot({LocalDriftDatabase? db}) {
  final config = AppRegistryConfig.parseFromJsonStrings(
    registryJson: io.File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
    economyJson: io.File('assets/config/reward_economy.v1.json').readAsStringSync(),
    gatesJson: io.File('assets/config/progression_gates.v1.json').readAsStringSync(),
    manifestJson: io.File('assets/manifests/armies_manifest.json').readAsStringSync(),
  );
  return AppBootstrapData(
    config: config,
    resolver: PieceAssetResolver(availableAssets: const {}),
    database: db ?? LocalDriftDatabase(NativeDatabase.memory()),
    prefs: LocalPreferences(),
    darkMode: true,
    onboarded: true,
    autoRotate: false,
    soundEnabled: true,
    aiDepthCap: 2,
    backendUrl: 'http://127.0.0.1:3000',
  );
}

class _LocalOnlyNotifier extends AppStateNotifier {
  @override
  Future<bool> pingBackend() async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  test('initial local hydration reads saved notification preference before update check', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final boot = _makeBoot();
    await boot.database.putJson('player_state_v2:guest', {
      'appPreferences': {'notifyAppUpdates': false},
    });
    final container = ProviderContainer(overrides: [
      bootstrapProvider.overrideWithValue(boot),
      appStateProvider.overrideWith(_LocalOnlyNotifier.new),
    ]);
    addTearDown(() async {
      container.dispose();
      await boot.database.close();
    });
    final notifier = container.read(appStateProvider.notifier);
    final scope = await notifier.initialLocalHydration;
    expect(scope?.owner, 'guest');
    expect(scope?.revision, notifier.apiClient.authRevision);
    expect(container.read(appStateProvider).appPreferences['notifyAppUpdates'], isFalse);
    final hydratedScope = scope!;
    expect(notifier.permitsAutomaticUpdate(hydratedScope), isFalse);
    await notifier.updateAppPreferences({'notifyAppUpdates': true});
    expect(notifier.permitsAutomaticUpdate(hydratedScope), isTrue);
    expect(notifier.permitsAutomaticUpdate((owner: 'user:other', revision: hydratedScope.revision)), isFalse);
    expect(notifier.permitsAutomaticUpdate((owner: hydratedScope.owner, revision: hydratedScope.revision + 1)), isFalse);
    // Represents the second check when a release response arrives after opt-out.
    await notifier.updateAppPreferences({'notifyAppUpdates': false});
    expect(notifier.permitsAutomaticUpdate(hydratedScope), isFalse);
  });

  test('Pass & Play returns the saved summary and each finished replay has a distinct ID', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final boot = _makeBoot();
    final container = ProviderContainer(overrides: [
      bootstrapProvider.overrideWithValue(boot),
      appStateProvider.overrideWith(_LocalOnlyNotifier.new),
    ]);
    addTearDown(() async {
      container.dispose();
      await boot.database.close();
    });
    final notifier = container.read(appStateProvider.notifier);
    await notifier.initialLocalHydration;
    final first = notifier.recordPassAndPlayMatch(
      result: 'draw', terminationReason: 'agreement', pgn: '1. e4 1/2-1/2',
      finalFen: 'fixture', uciMoves: ['e2e4'],
    );
    final second = notifier.recordPassAndPlayMatch(
      result: 'draw', terminationReason: 'agreement', pgn: '1. d4 1/2-1/2',
      finalFen: 'fixture2', uciMoves: ['d2d4'],
    );
    expect(first.id, isNot(second.id));
    expect(container.read(appStateProvider).matchHistory.map((m) => m.id), [second.id, first.id]);
    expect(first.isPracticeOnly, isTrue);
    expect(second.xpDelta, 0);
    expect(second.apDelta, 0);
    final persisted = await boot.database.loadMatches(ownerKey: 'guest');
    expect(persisted.map((m) => m.id), unorderedEquals([first.id, second.id]));
  });

  test('puzzle rating and streak award exactly once; hints give no credit', () {
    final container = ProviderContainer(overrides: [bootstrapProvider.overrideWithValue(_makeBoot())]);
    addTearDown(container.dispose);
    final notifier = container.read(appStateProvider.notifier);
    final before = container.read(appStateProvider);
    notifier.recordPuzzleResult(puzzleId: 'qa-puzzle-1', solved: true);
    final first = container.read(appStateProvider);
    expect(first.puzzleRating, before.puzzleRating + 18);
    expect(first.puzzleStreak, before.puzzleStreak + 1);
    notifier.recordPuzzleResult(puzzleId: 'qa-puzzle-1', solved: true);
    notifier.recordPuzzleResult(puzzleId: 'qa-puzzle-1', solved: false);
    expect(container.read(appStateProvider).puzzleRating, first.puzzleRating);
    expect(container.read(appStateProvider).puzzleStreak, first.puzzleStreak);
    notifier.recordPuzzleHint('qa-puzzle-2');
    notifier.recordPuzzleResult(puzzleId: 'qa-puzzle-2', solved: true);
    expect(container.read(appStateProvider).solvedPuzzleIds, contains('qa-puzzle-2'));
    expect(container.read(appStateProvider).puzzleRating, first.puzzleRating);
    expect(container.read(appStateProvider).puzzleStreak, first.puzzleStreak);
  });

  test('a failed puzzle changes rating once and later completion is practice only', () {
    final container = ProviderContainer(overrides: [bootstrapProvider.overrideWithValue(_makeBoot())]);
    addTearDown(container.dispose);
    final notifier = container.read(appStateProvider.notifier);
    notifier.recordPuzzleResult(puzzleId: 'first', solved: true);
    final before = container.read(appStateProvider);
    notifier.recordPuzzleResult(puzzleId: 'failed', solved: false);
    final failed = container.read(appStateProvider);
    expect(failed.puzzleRating, before.puzzleRating - 12);
    expect(failed.puzzleStreak, 0);
    expect(failed.failedPuzzleIds, contains('failed'));
    expect(failed.copyWith().failedPuzzleIds, contains('failed'));
    for (int i = 0; i < 5; i++) {
      notifier.recordPuzzleResult(puzzleId: 'failed', solved: false);
    }
    notifier.recordPuzzleResult(puzzleId: 'failed', solved: true);
    final retried = container.read(appStateProvider);
    expect(retried.puzzleRating, failed.puzzleRating);
    expect(retried.puzzleStreak, 0);
    expect(retried.solvedPuzzleIds, contains('failed'));
    notifier.recordPuzzleResult(puzzleId: 'fresh', solved: true);
    final fresh = container.read(appStateProvider);
    expect(fresh.puzzleRating, failed.puzzleRating + 18);
    expect(fresh.puzzleStreak, 1);
    expect(fresh.puzzleBestStreak, before.puzzleBestStreak);
  });

  group('Phase 1 — Standard Defaults & 9 Independent Cosmetics', () {
    test('New player defaults to Standard Classic everywhere, Starlight stays optional separate from 0/27', () {
      const c = EquippedCosmetics();
      expect(c.avatarArmyId, 'standard');
      expect(c.equippedPieceSetId, 'standard');
      expect(c.opponentPieceSetId, 'standard');
      expect(c.equippedBoardThemeId, 'standard');
      expect(c.soundPackId, 'standard');
      expect(c.profileBackgroundId, 'standard');
      expect(const AudioSettings().activeSoundPackId, 'standard');

      final container = ProviderContainer(overrides: [bootstrapProvider.overrideWithValue(_makeBoot())]);
      addTearDown(container.dispose);
      final app = container.read(appStateProvider);
      expect(app.ownedArmies, isEmpty);
      expect(app.equippedArmyId, 'standard');
      expect(app.cosmetics.equippedPieceSetId, 'standard');
      expect(app.cosmetics.opponentPieceSetId, 'standard');
    });

    test('Locked cosmetics cannot be equipped; independent mix & match works; Reset to Classic restores defaults', () {
      final container = ProviderContainer(overrides: [bootstrapProvider.overrideWithValue(_makeBoot())]);
      addTearDown(container.dispose);
      final notifier = container.read(appStateProvider.notifier);

      // Locked army rejected for My Pieces, Opponent Pieces, Board, and Sound Pack!
      expect(
        notifier.updateCosmetics(const EquippedCosmetics(equippedPieceSetId: 'sprout_slimes')),
        isNotNull,
      );
      expect(
        notifier.updateCosmetics(const EquippedCosmetics(opponentPieceSetId: 'celestial_court')),
        isNotNull,
      );
      expect(
        notifier.updateCosmetics(const EquippedCosmetics(equippedBoardThemeId: 'desert_jackals')),
        isNotNull,
      );
      expect(
        notifier.updateCosmetics(const EquippedCosmetics(soundPackId: 'desert_jackals')),
        isNotNull,
      );

      // Starlight free starter stays eligible without polluting ownedArmies (0/27!)
      expect(
        notifier.updateCosmetics(const EquippedCosmetics(
          avatarArmyId: 'starlight',
          avatarPieceColor: Side.black,
          avatarPieceRole: Role.pawn,
          equippedPieceSetId: 'starlight',
          opponentPieceSetId: 'standard',
          soundPackId: 'standard',
        )),
        isNull,
      );
      expect(container.read(appStateProvider).ownedArmies, isEmpty);
      expect(container.read(appStateProvider).cosmetics.avatarPieceRole, Role.pawn);
      expect(container.read(appStateProvider).cosmetics.avatarPieceColor, Side.black);

      // Reset to Classic clears all customizations back to standard
      notifier.resetCosmeticsToClassic();
      final reset = container.read(appStateProvider).cosmetics;
      expect(reset.avatarArmyId, 'standard');
      expect(reset.equippedPieceSetId, 'standard');
      expect(reset.opponentPieceSetId, 'standard');
      expect(reset.equippedBoardThemeId, 'standard');
      expect(reset.soundPackId, 'standard');
    });

    test('Legacy auto-Starlight starter migrates cleanly while explicit customization is preserved', () {
      const legacyAuto = EquippedCosmetics(
        avatarArmyId: 'starlight',
        equippedPieceSetId: 'starlight',
        opponentPieceSetId: 'standard',
        equippedBoardThemeId: 'standard',
        soundPackId: 'starlight',
      );
      expect(legacyAuto.isLegacyAutoStarlightDefault, isTrue);

      const customMixed = EquippedCosmetics(
        avatarArmyId: 'starlight',
        equippedPieceSetId: 'starlight',
        opponentPieceSetId: 'starlight',
        equippedBoardThemeId: 'standard',
        soundPackId: 'standard',
      );
      expect(customMixed.isLegacyAutoStarlightDefault, isFalse);
    });

    test('Standard sound pack resolves to standard WAV assets, never Starlight MP3s', () {
      final resolver = PieceAssetResolver(availableAssets: const {});
      final plan = SoundHapticsService.resolveMoveSoundPlan(
        resolver: resolver,
        matchId: 'm1',
        ply: 1,
        armyId: 'standard',
        movingRoleBeforeMove: Role.knight,
        isCapture: false,
        isCastle: false,
        isPromotion: false,
        isCheck: false,
        isCheckmate: false,
      );
      expect(plan.audioPlayerAssetKey, 'audio/standard/move.wav');
      expect(plan.cue, isNull);
    });
  });

  group('Phase 2 — Brilliant Move Classification & Verification', () {
    test('Active ranked game throws StateError strictly', () {
      expect(
        () => GameReviewService.analyzeGame(
          initialFen: Chess.initial.fen,
          uciMoves: const ['e2e4'],
          isActiveRankedGame: true,
        ),
        throwsStateError,
      );
    });

    test('Forced move (1 legal move) is classified Forced, never Brilliant', () {
      // White king on h1 trapped except g2? Let's construct a clean forced single-move position:
      // White King on a1, Black Queen on c2, Black King on c3 -> Ka1 has only Kb1? No, c2 covers b1/b2/a2 -> use simple rook/king check
      final fen = '7k/6R1/7K/8/8/8/8/8 b - - 0 1';
      // Black king h8 is NOT in check, wait: g7 covers g8/h7 -> stalemate! Use g6 instead:
      final forcedFen = '7k/8/5RK1/8/8/8/8/8 b - - 0 1';
      // Wait: h8 -> g8 is legal, any other? g7/h7 attacked by K/R? Wait h7 attacked by g6 & f6? No, f6 attacks 6th rank.
      // Simplest forced legal move: White king h1 in check by black rook a1, white only move is Kg2/Kh2 ->
      // Blockable? Use Black king a8, white queen b6, white king c6 -> b7 stalemate? Use:
      final oneLegalFen = 'k7/2R5/1K6/8/8/8/8/8 b - - 0 1'; // Wait a8 -> b8? No, attacked by b6? Yes, a7? attacked by c7 & b6 -> checkmate!
      final singleEscape = 'k7/8/1K6/8/8/8/8/R7 w - - 0 1';
      final pos = Chess.fromSetup(Setup.parseFen('7k/5Q2/6K1/8/8/8/8/8 b - - 0 1'));
      expect(pos.isGameOver, isTrue); // checkmate check
      // Real 1-legal-move position: Black King h8, White Queen f6, White King f8? No, g6: g8 attacked by f7? No:
      // White: Kg6, Rf7; Black: Kh8, pawn h7? No h7 captured -> Black King on h8? g8 illegal, g7 illegal, h7 illegal.
      // White pawn a2, Black King h8, White King h6, Black pawn h7? Let's test `a7` pawn blocked?
      final report = GameReviewService.analyzeGame(
        initialFen: 'k7/8/8/8/8/8/1r6/K7 w - - 0 1', // White Ka1, Black Rb2 (a2/b2/b1 covered? Ka1 legal: none? wait Ka1 -> no!)
        uciMoves: const ['a1b2'], // Wait let's use verified 1-legal-move check:
        isActiveRankedGame: false,
      );
      expect(singleEscape, isNotEmpty);
      expect(oneLegalFen, isNotEmpty);
      expect(forcedFen, isNotEmpty);
      expect(fen, isNotEmpty);
      expect(report.analysisSource, 'hybrid_local_depth3');

      // Direct verified single-legal-move position: Black King g8, Black pawn g7, White Queen h7 check? No:
      // White King e6, White Queen d7, Black King e8 -> wait Black Ke8 has Kf8 only if d8/e7/d7/f7 covered:
      final realForcedPos = '4k3/3Q4/4K3/8/8/8/8/8 b - - 0 1';
      final checkPos = Chess.fromSetup(Setup.parseFen(realForcedPos));
      final legals = checkPos.legalMoves.values.fold<int>(0, (s, sqs) => s + sqs.size);
      expect(legals, 1);
      final forcedReport = GameReviewService.analyzeGame(
        initialFen: realForcedPos,
        uciMoves: const ['e8f8'],
        isActiveRankedGame: false,
      );
      expect(forcedReport.moves.first.quality, MoveQuality.forced);
      expect(forcedReport.moves.first.quality, isNot(MoveQuality.brilliant));
    });

    test('Unsound Queen blunder sacrifice is classified Blunder, NOT Brilliant', () {
      // Starting position after 1.e4 e5 2.Qh5?! Nc6 3.Qh7?? (hangs Queen to Nxh7/Kxh7 with zero compensation)
      final report = GameReviewService.analyzeGame(
        initialFen: 'r1bqkbnr/pppp1ppp/2n5/4p2Q/4P3/8/PPPP1PPP/RNB1KBNR w KQkq - 2 3',
        uciMoves: const ['h5h7'],
        isActiveRankedGame: false,
      );
      final m = report.moves.first;
      expect(m.quality, MoveQuality.blunder);
      expect(m.quality, isNot(MoveQuality.brilliant));
      expect(m.materialSacrificeCp, greaterThan(0));
      expect(report.totalBrilliant, 0);
    });

    test('Ordinary non-sacrifice best move is Best/Great, NOT Brilliant', () {
      // Developing Nc3 / Nf3 or capturing a hanging free Queen without offering any material!
      final report = GameReviewService.analyzeGame(
        initialFen: '4k3/8/8/3q4/8/8/8/3RK3 w - - 0 1',
        uciMoves: const ['d1d5'],
        isActiveRankedGame: false,
      );
      final m = report.moves.first;
      expect(m.materialSacrificeCp, 0);
      expect(m.quality, isNot(MoveQuality.brilliant));
    });

    test('Genuine sound mate-forcing sacrifice qualifies as Brilliant (!!) with deep verification', () {
      // Classic Philidor smothered mate deflection sacrifice when Black has full counter-material:
      // 1. Qg8+!! Rxg8 (forced; Kxg8 illegal because Nh6 guards g8, and Rf8 was guarding f7!) 2. Nf7#
      // 1. Nf7+ fails to beat Black's extra Rook (Rxf7 Qxf7 leaves Black up a full Rook + Qa6), whereas 1. Qg8+ forces mate in 2!
      final smotherFen = 'r4r1k/6pp/q6N/8/8/1Q6/6PP/6K1 w - - 0 1';
      final pos = Chess.fromSetup(Setup.parseFen(smotherFen));
      expect(pos.isLegal(NormalMove.fromUci('b3g8')), isTrue);
      final report = GameReviewService.analyzeGame(
        initialFen: smotherFen,
        uciMoves: const ['b3g8', 'f8g8', 'h6f7'],
        isActiveRankedGame: false,
      );
      final sacMove = report.moves.first;
      expect(sacMove.materialSacrificeCp, 900);
      expect(sacMove.isDeepVerified, isTrue);
      expect(sacMove.quality, MoveQuality.brilliant);
      expect(sacMove.principalVariationSan, isNotEmpty);
      expect(report.countFor(Side.white, MoveQuality.brilliant), 1);
      expect(report.countFor(Side.black, MoveQuality.brilliant), 0);
    });
  });
}
