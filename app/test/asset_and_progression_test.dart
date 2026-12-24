import 'dart:io' as io;
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/domain/ai/chess_ai_engine.dart';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:chess_ascendra/domain/chess/chess_game_controller.dart';
import 'package:chess_ascendra/domain/cosmetics/cosmetics_models.dart';
import 'package:chess_ascendra/domain/models/bot_model.dart';
import 'package:chess_ascendra/domain/progression/progression_engine.dart';
import 'package:chess_ascendra/domain/puzzles/puzzle_repository.dart';
import 'package:chess_ascendra/domain/relics/relic_system.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_test/flutter_test.dart';

AppRegistryConfig _loadTestConfig() {
  return AppRegistryConfig.parseFromJsonStrings(
    registryJson: io.File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
    economyJson: io.File('assets/config/reward_economy.v1.json').readAsStringSync(),
    gatesJson: io.File('assets/config/progression_gates.v1.json').readAsStringSync(),
    manifestJson: io.File('assets/manifests/armies_manifest.json').readAsStringSync(),
  );
}

void main() {
  group('Asset Resolver Fallback, Registry, AI, Puzzles & Progression', () {
    test('loads all 27 exact official bots & armies', () {
      final cfg = _loadTestConfig();
      expect(cfg.bots.length, 27);
      expect(cfg.bots.first.kingName, 'Mochi');
      expect(cfg.bots.first.armyName, 'Sprout Slimes');
      expect(cfg.bots.first.targetElo, 100);
      expect(cfg.bots[9].kingName, 'Ignis');
      expect(cfg.bots[9].targetElo, 1500);
      expect(cfg.bots[10].kingName, 'Zephyros');
      expect(cfg.bots[10].targetElo, 1600);
      expect(cfg.bots.last.kingName, 'Aetherion');
      expect(cfg.bots.last.armyName, 'Celestial Court');
      expect(cfg.bots.last.targetElo, 3200);
    });

    test('missing fantasy assets fall back per piece to standard cburnett SVG', () {
      final resolver = PieceAssetResolver(
        availableAssets: {
          'assets/chess/armies/sprout_slimes/white/king.webp',
        },
      );
      final customKing = resolver.resolve(
        armyId: 'sprout_slimes',
        color: ChessPieceColor.white,
        type: ChessPieceType.king,
      );
      expect(customKing.isFallback, false);
      expect(customKing.assetPath, 'assets/chess/armies/sprout_slimes/white/king.webp');

      final missingQueen = resolver.resolve(
        armyId: 'sprout_slimes',
        color: ChessPieceColor.white,
        type: ChessPieceType.queen,
      );
      expect(missingQueen.isFallback, true);
      expect(missingQueen.assetPath, 'assets/chess/standard/white/queen.svg');
      expect(resolver.countInstalledPieces('sprout_slimes'), 1);
      expect(resolver.isArmyFullyInstalled('sprout_slimes'), false);
    });

    test('Aetherion Veteran path enforces absolute counts with ZERO win-rate % rule', () {
      final cfg = _loadTestConfig();
      final aetherion = cfg.bots.last;

      ArmyUnlockStatus eval(int games, int wins) => ProgressionEngine.evaluateArmyUnlock(
            bot: aetherion,
            config: cfg,
            botProgress: BotProgressState(botId: aetherion.id, unlocked: false),
            counters: SavedPlayerCounters(verifiedRankedGames: games, verifiedRankedWins: wins),
            apBalance: 0,
            owned: false,
          );

      expect(eval(10000, 3999).veteranEligible, false);
      expect(eval(9999, 5000).veteranEligible, false);
      expect(eval(10000, 4000).veteranEligible, true);
      expect(eval(20000, 4000).veteranEligible, true);
    });

    test('Practice-only / gate-locked bot rewards are strictly 0 XP and 0 AP', () {
      final cfg = _loadTestConfig();
      final zephyros = cfg.bots[10]; // 1600 ELO, gate 1
      final gate0 = ProgressionEngine.evaluateGate(
        bot: zephyros,
        config: cfg,
        verifiedRankedGames: 0,
      );
      expect(gate0.isPracticeOnly, true);
      expect(gate0.remainingOnlineGames, 1);

      final r = ProgressionEngine.computeProvisionalBotReward(
        bot: zephyros,
        result: 'win',
        isPracticeOnly: gate0.isPracticeOnly,
        isFirstDefeat: true,
        alreadyOwnsArmy: false,
        rewardWinsPostOwnership: 0,
      );
      expect(r.xp, 0);
      expect(r.ap, 0);

      final gate1 = ProgressionEngine.evaluateGate(
        bot: zephyros,
        config: cfg,
        verifiedRankedGames: 1,
      );
      expect(gate1.isPracticeOnly, false);
      expect(gate1.isGateSatisfied, true);
    });

    test('active ranked games block GameReviewService analysis', () {
      expect(
        () => GameReviewService.analyzeGame(
          initialFen: Chess.initial.fen,
          uciMoves: const ['e2e4', 'e7e5'],
          isActiveRankedGame: true,
        ),
        throwsStateError,
      );

      final report = GameReviewService.analyzeGame(
        initialFen: Chess.initial.fen,
        uciMoves: const ['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1b5'],
        isActiveRankedGame: false,
      );
      expect(report.openingName, contains('Ruy Lopez'));
      expect(report.moves.length, 5);
    });

    test('all bundled puzzles have mathematically legal solution moves', () {
      for (final pz in PuzzleRepository.puzzles) {
        final ctrl = ChessGameController.fromFen(pz.fen);
        for (final uci in pz.solutionUci) {
          expect(ctrl.playUci(uci), true, reason: 'Invalid solution move $uci in ${pz.id}');
        }
      }
    });

    test('Hybrid AI isolate engine returns legal moves across benchmark positions', () async {
      final cfg = _loadTestConfig();
      const harness = EngineBenchmarkHarness(HybridLocalChessEngine());
      final result = await harness.benchmarkBot(cfg.bots.first, [
        Chess.initial.fen,
        'r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQK2R w KQkq - 4 4',
      ]);
      expect(result.positionsTested, 2);
      expect(result.legalMovesReturned, 2);
    });

    test('all 27 army theme manifests and 10 Relic tiers load accurately', () {
      final themes = ArmyThemeManifest.parseAll(
        io.File('assets/config/army_themes.v1.json').readAsStringSync(),
      );
      expect(themes.length, 28); // standard + 27 official armies
      expect(themes.containsKey('sprout_slimes'), true);
      expect(themes.containsKey('celestial_court'), true);

      expect(RelicSystem.evaluate(0).currentHighest.name, 'Unranked');
      expect(RelicSystem.evaluate(9).currentHighest.name, 'Unranked');
      expect(RelicSystem.evaluate(10).currentHighest.name, 'Bronze Relic');
      expect(RelicSystem.evaluate(100).currentHighest.name, 'Golden Relic');
      expect(RelicSystem.evaluate(1000).currentHighest.name, 'Royal Relic');
      expect(RelicSystem.evaluate(4000).currentHighest.name, 'Celestial Relic');
      expect(RelicSystem.evaluate(10000).currentHighest.name, 'Ascendant Relic');
    });
  });
}
