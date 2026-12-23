import type { BotRegistryEntry, ProgressionGatesConfig } from '../../config/index.js';

export interface PlayerProgressionSnapshot {
  verifiedRankedGames: number;
  verifiedRankedWins: number;
  apBalance: number;
  fairPlayClean: boolean;
  reachedBotIds: Set<string>;
  botConquestWins: Record<string, number>;
  ownedArmyIds: Set<string>;
}

export interface GateStatus {
  requiredOnlineGames: number;
  currentVerifiedRankedGames: number;
  remainingOnlineGames: number;
  isGateSatisfied: boolean;
  isPracticeOnly: boolean;
}

export interface ArmyUnlockEvaluation {
  armyId: string;
  botId: string;
  alreadyOwned: boolean;
  gate: GateStatus;
  conquest: {
    requiredWins: number;
    currentWins: number;
    eligible: boolean;
    requiresSequentialReach: boolean;
    reachedSequentially: boolean;
  };
  currency: {
    pointsPrice: number;
    currentAp: number;
    eligible: boolean;
  };
  veteran: {
    requiredGames: number;
    requiredWins: number;
    currentGames: number;
    currentWins: number;
    eligible: boolean;
    requiresMinWinRatePercentage: false;
  };
  canUnlockAnyPath: boolean;
}

export function evaluateOnlineGate(
  bot: BotRegistryEntry,
  gates: ProgressionGatesConfig,
  verifiedRankedGames: number,
): GateStatus {
  const configuredGate = gates.onlineGatesByElo[String(bot.targetElo)] ?? bot.requiredOnlineGamesGate;
  const requiredOnlineGames = Math.max(0, configuredGate);
  const current = Math.max(0, Math.trunc(verifiedRankedGames));
  const remainingOnlineGames = Math.max(0, requiredOnlineGames - current);
  const isGateSatisfied = remainingOnlineGames === 0;
  return {
    requiredOnlineGames,
    currentVerifiedRankedGames: current,
    remainingOnlineGames,
    isGateSatisfied,
    isPracticeOnly: !isGateSatisfied,
  };
}

/**
 * Evaluates all three independent unlock paths for an army.
 * STRICT RULES:
 * - No percentage-based win rate requirement anywhere.
 * - Online progression games are cumulative, never consumed.
 * - Currency/Veteran unlocks NEVER mark the bot as defeated or skip campaign opponents.
 */
export function evaluateArmyUnlock(
  bot: BotRegistryEntry,
  gates: ProgressionGatesConfig,
  snapshot: PlayerProgressionSnapshot,
): ArmyUnlockEvaluation {
  const gate = evaluateOnlineGate(bot, gates, snapshot.verifiedRankedGames);
  const reachedSequentially = snapshot.reachedBotIds.has(bot.id);
  const conquestWins = snapshot.botConquestWins[bot.id] ?? 0;

  const conquestEligible =
    snapshot.fairPlayClean &&
    gate.isGateSatisfied &&
    reachedSequentially &&
    conquestWins >= bot.requiredConquestWins;

  const currencyEligible =
    snapshot.fairPlayClean &&
    gate.isGateSatisfied &&
    snapshot.apBalance >= bot.pointsPrice;

  // CRITICAL: Strict cumulative counts ONLY. Zero win-rate percentage requirement.
  const veteranEligible =
    snapshot.fairPlayClean &&
    snapshot.verifiedRankedGames >= bot.veteranGamesRequired &&
    snapshot.verifiedRankedWins >= bot.veteranWinsRequired;

  return {
    armyId: bot.armyId,
    botId: bot.id,
    alreadyOwned: snapshot.ownedArmyIds.has(bot.armyId),
    gate,
    conquest: {
      requiredWins: bot.requiredConquestWins,
      currentWins: conquestWins,
      eligible: conquestEligible,
      requiresSequentialReach: true,
      reachedSequentially,
    },
    currency: {
      pointsPrice: bot.pointsPrice,
      currentAp: snapshot.apBalance,
      eligible: currencyEligible,
    },
    veteran: {
      requiredGames: bot.veteranGamesRequired,
      requiredWins: bot.veteranWinsRequired,
      currentGames: snapshot.verifiedRankedGames,
      currentWins: snapshot.verifiedRankedWins,
      eligible: veteranEligible,
      requiresMinWinRatePercentage: false,
    },
    canUnlockAnyPath: conquestEligible || currencyEligible || veteranEligible,
  };
}

export function resolveAetherionTitles(
  completedPaths: Set<'conquest' | 'currency' | 'veteran'>,
  gates: ProgressionGatesConfig,
): Array<{ code: string; label: string }> {
  const titles: Array<{ code: string; label: string }> = [];
  if (completedPaths.has('conquest')) {
    titles.push({ code: 'aetherion_conquest', label: gates.finalBoss.conquestPath.titleAwarded });
  }
  if (completedPaths.has('currency')) {
    titles.push({ code: 'aetherion_currency', label: gates.finalBoss.currencyPath.titleAwarded });
  }
  if (completedPaths.has('veteran')) {
    titles.push({ code: 'aetherion_veteran', label: gates.finalBoss.veteranPath.titleAwarded });
  }
  if (
    completedPaths.has('conquest') &&
    completedPaths.has('currency') &&
    completedPaths.has('veteran')
  ) {
    titles.push({ code: 'aetherion_all_three', label: gates.finalBoss.allThreePathsTitle });
  }
  return titles;
}
