import type { RewardEconomyConfig } from '../../config/index.js';

export interface FairPlayMatchInput {
  userId: string;
  opponentUserId: string | null;
  mode: string;
  plyCount: number;
  terminationReason: string;
  moveElapsedMs: number[];
  recentQuickLossesInWindow: number;
  recentGamesVsSameOpponent: number;
  engineTopMatchRatio?: number;
  forcedMovesExcluded?: boolean;
  playerReportCount: number;
  hasRatingManipulationPattern?: boolean;
}

export interface FairPlayScreeningResult {
  riskScore: number;
  flags: string[];
  recommendedAction: 'clear' | 'hold_reward' | 'deep_review';
  isLegitimateCompletion: boolean;
  explanation: string;
}

/**
 * Multi-signal statistical Fair Play screening.
 * NEVER bans solely on a single game, high accuracy, or high ELO.
 * Genuine early checkmates and genuine resignations remain reward-eligible.
 */
export function screenMatchForFairPlay(
  economy: RewardEconomyConfig,
  input: FairPlayMatchInput,
): FairPlayScreeningResult {
  const af = economy.antiFarming;
  const flags: string[] = [];
  let riskScore = 0;

  // Genuine early checkmate ALWAYS remains legitimate
  if (input.terminationReason === 'checkmate') {
    // Still collect behavioral flags if other severe anomalies exist
  }

  // Repeated suspicious quick resignations (NOT a single short game)
  if (
    input.terminationReason === 'resignation' &&
    input.plyCount <= af.suspiciousResignPliesThreshold &&
    input.recentQuickLossesInWindow + 1 >= af.repeatedQuickLossCountThreshold
  ) {
    flags.push('repeated_quick_resignation_farming');
    riskScore += 45;
  }

  // Repeated same-opponent collusion pattern
  if (
    input.opponentUserId &&
    input.recentGamesVsSameOpponent >= af.sameOpponentRankedGamesThreshold
  ) {
    flags.push('same_opponent_collusion_frequency');
    riskScore += 35;
  }

  // Robotic move-timing consistency across >= 12 moves
  if (input.moveElapsedMs.length >= 12) {
    const sample = input.moveElapsedMs.slice(4);
    const mean = sample.reduce((a, b) => a + b, 0) / sample.length;
    if (mean > 250) {
      const variance = sample.reduce((sum, v) => sum + (v - mean) ** 2, 0) / sample.length;
      const cv = Math.sqrt(variance) / mean;
      if (cv < 0.08) {
        flags.push('uniform_mechanical_move_timing');
        riskScore += 25;
      }
    }
  }

  // External engine correlation signal (NEVER triggers ban on its own!)
  if (
    input.engineTopMatchRatio !== undefined &&
    input.forcedMovesExcluded &&
    input.plyCount >= 24 &&
    input.engineTopMatchRatio >= 0.94
  ) {
    flags.push('elevated_engine_correlation_single_game_review_only');
    riskScore += 30;
  }

  if (input.hasRatingManipulationPattern) {
    flags.push('rating_manipulation_pattern');
    riskScore += 35;
  }

  if (input.playerReportCount >= 3) {
    flags.push('multiple_player_reports');
    riskScore += 20;
  }

  const clampedScore = Math.min(100, riskScore);
  let recommendedAction: 'clear' | 'hold_reward' | 'deep_review' = 'clear';
  if (clampedScore >= 60) {
    recommendedAction = 'deep_review';
  } else if (clampedScore >= 35) {
    recommendedAction = 'hold_reward';
  }

  const isLegitimateCompletion = !flags.includes('repeated_quick_resignation_farming');

  return {
    riskScore: clampedScore,
    flags,
    recommendedAction,
    isLegitimateCompletion,
    explanation:
      flags.length === 0
        ? 'No suspicious Fair Play signals detected.'
        : `Flagged for multi-signal review: ${flags.join(', ')} (risk=${clampedScore}). Single-game metrics never trigger automatic bans.`,
  };
}
