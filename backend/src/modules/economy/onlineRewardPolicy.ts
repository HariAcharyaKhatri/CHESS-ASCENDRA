import { z } from 'zod';
import type { OnlineRewardTier, RewardEconomyConfig, TimeCategory } from '../../config/index.js';

// Deliberately bounded, integer-only, victory-oriented and AP only on wins.
// Rewards must remain subordinate to the existing verification/anti-farming pipeline.
const xp = z.number().int().min(0).max(1000);
export const onlineRewardTierSchema = z.object({
  winXp: xp, drawXp: xp, lossXpMin: xp, lossXpMax: xp,
  winAp: z.number().int().min(0).max(300), drawAp: z.literal(0), lossAp: z.literal(0),
}).strict().superRefine((tier,ctx) => {
  if (tier.lossXpMin > tier.lossXpMax || tier.lossXpMax > tier.drawXp || tier.drawXp > tier.winXp)
    ctx.addIssue({code:'custom',message:'Require lossXpMin <= lossXpMax <= drawXp <= winXp'});
});

export function captureOnlineRewardTier(economy: RewardEconomyConfig, category: TimeCategory,
    overrides?: Partial<Record<TimeCategory,OnlineRewardTier>>): OnlineRewardTier {
  const tier=overrides?.[category] ?? economy.onlineRewards[category];
  return {...tier};
}

/** Only the recorded match-time tier may override the packaged online reward formula.
 * Pre-Phase12 matches with no snapshot always retain packaged default rewards.
 */
export function economyWithOnlineRewardTier(economy: RewardEconomyConfig, category: TimeCategory,
    tier?: OnlineRewardTier): RewardEconomyConfig {
  return tier ? {...economy,onlineRewards:{...economy.onlineRewards,[category]:tier}} : economy;
}
