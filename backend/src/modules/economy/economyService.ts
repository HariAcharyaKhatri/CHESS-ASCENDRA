import type { RewardEconomyConfig, TimeCategory } from '../../config/index.js';

export type GameResultPerspective = 'win' | 'draw' | 'loss';

export interface OnlineRewardInput {
  timeCategory: TimeCategory;
  result: GameResultPerspective;
  plyCount: number;
  opponentRating: number;
  playerRating: number;
  wasComeback: boolean;
  isLegitimateCompletion: boolean;
  isRewardEligible: boolean;
}

export interface BotRewardInput {
  targetElo: number;
  result: GameResultPerspective;
  plyCount: number;
  isFirstDefeat: boolean;
  alreadyOwnsArmy: boolean;
  rewardEligibleWinsPostOwnership: number;
  isRewardEligible: boolean;
  isPracticeMode: boolean;
}

export interface ComputedReward {
  xp: number;
  ap: number;
  reason: string;
}

/**
 * Unbounded Player Level from cumulative XP:
 *   cumulativeXpForLevel(L) = 100 * (L - 1) * L / 2
 */
export function calculatePlayerLevel(totalXp: number, baseStepXp = 100): number {
  const safeXp = Math.max(0, Math.trunc(totalXp));
  const discriminant = 1 + (8 * safeXp) / baseStepXp;
  return Math.floor((1 + Math.sqrt(discriminant)) / 2);
}

export function cumulativeXpForLevel(level: number, baseStepXp = 100): number {
  const safeLevel = Math.max(1, Math.trunc(level));
  return Math.trunc((baseStepXp * (safeLevel - 1) * safeLevel) / 2);
}

/**
 * Computes integer-only XP and AP for a verified online game.
 * Raw accuracy / engine correlation is NEVER rewarded alone.
 */
export function computeOnlineReward(
  economy: RewardEconomyConfig,
  input: OnlineRewardInput,
): ComputedReward {
  if (!input.isRewardEligible || !input.isLegitimateCompletion) {
    return { xp: 0, ap: 0, reason: 'ineligible_or_non_legitimate_game' };
  }

  const tier = economy.onlineRewards[input.timeCategory];
  if (input.result === 'loss') {
    const lengthFactor = Math.min(1, Math.max(0, (input.plyCount - 6) / 60));
    const ratingGapBonus = input.opponentRating > input.playerRating ? 0.15 : 0;
    const rawSpan = tier.lossXpMax - tier.lossXpMin;
    const xp = Math.trunc(
      Math.min(
        tier.lossXpMax,
        Math.round(tier.lossXpMin + rawSpan * Math.min(1, lengthFactor + ratingGapBonus)),
      ),
    );
    return { xp, ap: tier.lossAp, reason: `online_${input.timeCategory}_loss` };
  }

  if (input.result === 'draw') {
    const complexityBonus = input.plyCount >= 40 ? 1.1 : 1.0;
    return {
      xp: Math.trunc(Math.round(tier.drawXp * complexityBonus)),
      ap: Math.trunc(tier.drawAp),
      reason: `online_${input.timeCategory}_draw`,
    };
  }

  // Victory: opponent strength, meaningful game complexity, and comeback bonus (capped)
  let bonusRatio = 0;
  if (input.opponentRating > input.playerRating) {
    bonusRatio += Math.min(0.18, (input.opponentRating - input.playerRating) / 1500);
  }
  if (input.plyCount >= 30) {
    bonusRatio += Math.min(0.10, (input.plyCount - 30) / 500);
  }
  if (input.wasComeback) {
    bonusRatio += 0.08;
  }
  bonusRatio = Math.min(economy.botRewards.maxPerformanceBonusRatio, bonusRatio);

  const xp = Math.trunc(Math.round(tier.winXp * (1 + bonusRatio)));
  const ap = Math.trunc(Math.round(tier.winAp * (1 + bonusRatio * 0.5)));

  return { xp, ap, reason: `online_${input.timeCategory}_win` };
}

/**
 * Computes integer-only XP and AP for a Bot Campaign conquest game.
 * Practice games and gate-locked practice-only wins ALWAYS return 0 XP and 0 AP.
 */
export function computeBotReward(
  economy: RewardEconomyConfig,
  input: BotRewardInput,
): ComputedReward {
  if (input.isPracticeMode || !input.isRewardEligible) {
    return { xp: 0, ap: 0, reason: 'practice_or_gate_locked_no_reward' };
  }

  const br = economy.botRewards;
  const eloScale = Math.max(1, input.targetElo / br.eloScaleDivisor);

  if (input.result === 'loss') {
    return {
      xp: Math.trunc(Math.round(br.baseLossXp * Math.min(4, Math.sqrt(eloScale)))),
      ap: 0,
      reason: 'bot_conquest_loss',
    };
  }

  if (input.result === 'draw') {
    return {
      xp: Math.trunc(Math.round(br.baseDrawXp * Math.sqrt(eloScale))),
      ap: 0,
      reason: 'bot_conquest_draw',
    };
  }

  let multiplier = input.isFirstDefeat ? br.firstDefeatBonusMultiplier : br.conquestRepeatMultiplier;

  // Anti-farming decay after army ownership and threshold wins
  if (input.alreadyOwnsArmy && input.rewardEligibleWinsPostOwnership >= br.postConquestFarmingDecay.fullRewardWinsAfterOwnership) {
    const excess = input.rewardEligibleWinsPostOwnership - br.postConquestFarmingDecay.fullRewardWinsAfterOwnership;
    const decayed = br.postConquestFarmingDecay.reducedMultiplier / (1 + excess * 0.2);
    multiplier *= Math.max(br.postConquestFarmingDecay.minimumMultiplier, decayed);
  }

  const xp = Math.trunc(Math.max(1, Math.round(br.baseWinXp * Math.sqrt(eloScale) * multiplier)));
  const ap = Math.trunc(Math.max(1, Math.round(br.baseWinAp * eloScale * multiplier)));

  return {
    xp,
    ap,
    reason: input.isFirstDefeat ? 'bot_first_defeat_bonus' : 'bot_conquest_win',
  };
}

/**
 * Economy simulation helper to inspect AP inflation under different player behaviors.
 */
export function simulateEconomy(
  economy: RewardEconomyConfig,
  params: {
    days: number;
    blitzWinsPerDay: number;
    rapidWinsPerDay: number;
    bot100RepeatWinsPerDay: number;
  },
): {
  totalOnlineAp: number;
  totalBotRepeatAp: number;
  totalAp: number;
  daysToUnlockAetherionAt500k: number;
} {
  let totalOnlineAp = 0;
  let totalBotRepeatAp = 0;
  let postOwnershipWins = 3;

  for (let d = 0; d < params.days; d++) {
    for (let i = 0; i < params.blitzWinsPerDay; i++) {
      totalOnlineAp += computeOnlineReward(economy, {
        timeCategory: 'blitz',
        result: 'win',
        plyCount: 50,
        opponentRating: 1200,
        playerRating: 1200,
        wasComeback: false,
        isLegitimateCompletion: true,
        isRewardEligible: true,
      }).ap;
    }
    for (let i = 0; i < params.rapidWinsPerDay; i++) {
      totalOnlineAp += computeOnlineReward(economy, {
        timeCategory: 'rapid',
        result: 'win',
        plyCount: 50,
        opponentRating: 1200,
        playerRating: 1200,
        wasComeback: false,
        isLegitimateCompletion: true,
        isRewardEligible: true,
      }).ap;
    }
    for (let i = 0; i < params.bot100RepeatWinsPerDay; i++) {
      totalBotRepeatAp += computeBotReward(economy, {
        targetElo: 100,
        result: 'win',
        plyCount: 40,
        isFirstDefeat: false,
        alreadyOwnsArmy: true,
        rewardEligibleWinsPostOwnership: postOwnershipWins++,
        isRewardEligible: true,
        isPracticeMode: false,
      }).ap;
    }
  }

  const totalAp = totalOnlineAp + totalBotRepeatAp;
  const apPerDay = params.days > 0 ? totalAp / params.days : 0;
  return {
    totalOnlineAp,
    totalBotRepeatAp,
    totalAp,
    daysToUnlockAetherionAt500k: apPerDay > 0 ? Math.ceil(500000 / apPerDay) : Number.POSITIVE_INFINITY,
  };
}
