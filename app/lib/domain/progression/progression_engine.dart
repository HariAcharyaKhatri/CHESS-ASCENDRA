import 'dart:math' as math;
import '../../core/config/app_config.dart';
import '../models/bot_model.dart';

class GateStatus {
  final int requiredOnlineGames;
  final int currentVerifiedRankedGames;
  final int remainingOnlineGames;
  final bool isGateSatisfied;
  final bool isPracticeOnly;

  const GateStatus({
    required this.requiredOnlineGames,
    required this.currentVerifiedRankedGames,
    required this.remainingOnlineGames,
    required this.isGateSatisfied,
    required this.isPracticeOnly,
  });
}

class ArmyUnlockStatus {
  final String armyId;
  final String botId;
  final bool owned;
  final GateStatus gate;
  final int conquestRequired;
  final int conquestCurrent;
  final bool conquestEligible;
  final int apPrice;
  final int currentAp;
  final bool currencyEligible;
  final int veteranGamesRequired;
  final int veteranWinsRequired;
  final int veteranGamesCurrent;
  final int veteranWinsCurrent;
  final bool veteranEligible;

  const ArmyUnlockStatus({
    required this.armyId,
    required this.botId,
    required this.owned,
    required this.gate,
    required this.conquestRequired,
    required this.conquestCurrent,
    required this.conquestEligible,
    required this.apPrice,
    required this.currentAp,
    required this.currencyEligible,
    required this.veteranGamesRequired,
    required this.veteranWinsRequired,
    required this.veteranGamesCurrent,
    required this.veteranWinsCurrent,
    required this.veteranEligible,
  });
}

/// Pure domain progression rules mirroring the authoritative backend.
class ProgressionEngine {
  static int calculatePlayerLevel(int totalXp, {int baseStepXp = 100}) {
    final safeXp = math.max(0, totalXp);
    return ((1 + math.sqrt(1 + (8 * safeXp) / baseStepXp)) / 2).floor();
  }

  static int xpForLevel(int level, {int baseStepXp = 100}) {
    final safe = math.max(1, level);
    return (baseStepXp * (safe - 1) * safe) ~/ 2;
  }

  static GateStatus evaluateGate({
    required BotEntry bot,
    required AppRegistryConfig config,
    required int verifiedRankedGames,
  }) {
    final requiredGames = config.onlineGateForElo(bot.targetElo);
    final remaining = math.max(0, requiredGames - verifiedRankedGames);
    return GateStatus(
      requiredOnlineGames: requiredGames,
      currentVerifiedRankedGames: verifiedRankedGames,
      remainingOnlineGames: remaining,
      isGateSatisfied: remaining == 0,
      isPracticeOnly: remaining > 0,
    );
  }

  /// Evaluates all 3 independent army unlock paths.
  /// STRICT INVARIANT: ZERO win-rate percentage rule!
  static ArmyUnlockStatus evaluateArmyUnlock({
    required BotEntry bot,
    required AppRegistryConfig config,
    required BotProgressState botProgress,
    required SavedPlayerCounters counters,
    required int apBalance,
    required bool owned,
    bool fairPlayClean = true,
  }) {
    final gate = evaluateGate(
      bot: bot,
      config: config,
      verifiedRankedGames: counters.verifiedRankedGames,
    );

    final conquestEligible = fairPlayClean &&
        gate.isGateSatisfied &&
        botProgress.unlocked &&
        botProgress.conquestWins >= bot.requiredConquestWins;

    final currencyEligible = fairPlayClean &&
        gate.isGateSatisfied &&
        apBalance >= bot.pointsPrice;

    // Absolute cumulative counts ONLY — never percentage win rate!
    final veteranEligible = fairPlayClean &&
        counters.verifiedRankedGames >= bot.veteranGamesRequired &&
        counters.verifiedRankedWins >= bot.veteranWinsRequired;

    return ArmyUnlockStatus(
      armyId: bot.armyId,
      botId: bot.id,
      owned: owned,
      gate: gate,
      conquestRequired: bot.requiredConquestWins,
      conquestCurrent: botProgress.conquestWins,
      conquestEligible: conquestEligible,
      apPrice: bot.pointsPrice,
      currentAp: apBalance,
      currencyEligible: currencyEligible,
      veteranGamesRequired: bot.veteranGamesRequired,
      veteranWinsRequired: bot.veteranWinsRequired,
      veteranGamesCurrent: counters.verifiedRankedGames,
      veteranWinsCurrent: counters.verifiedRankedWins,
      veteranEligible: veteranEligible,
    );
  }

  /// Computes provisional local XP/AP for bot campaign games.
  /// Practice games and gate-locked games ALWAYS return (0, 0).
  static ({int xp, int ap}) computeProvisionalBotReward({
    required BotEntry bot,
    required String result, // 'win' | 'draw' | 'loss'
    required bool isPracticeOnly,
    required bool isFirstDefeat,
    required bool alreadyOwnsArmy,
    required int rewardWinsPostOwnership,
  }) {
    if (isPracticeOnly) return (xp: 0, ap: 0);
    final scale = math.max(1.0, bot.targetElo / 400.0);
    if (result == 'loss') {
      return (xp: (10 * math.min(4.0, math.sqrt(scale))).round(), ap: 0);
    }
    if (result == 'draw') {
      return (xp: (20 * math.sqrt(scale)).round(), ap: 0);
    }
    double mult = isFirstDefeat ? 2.0 : 1.0;
    if (alreadyOwnsArmy && rewardWinsPostOwnership >= 3) {
      final excess = rewardWinsPostOwnership - 3;
      mult *= math.max(0.1, 0.25 / (1 + excess * 0.2));
    }
    return (
      xp: math.max(1, (40 * math.sqrt(scale) * mult).round()),
      ap: math.max(1, (15 * scale * mult).round()),
    );
  }
}
