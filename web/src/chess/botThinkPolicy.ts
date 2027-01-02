/** Offline bot pacing. These are tuning bands, not measured Elo ratings. */
export function offlineBotThinkPlan(input: {
  rating: number; initialSeconds: number; incrementSeconds: number;
  remainingMs?: number | null; humanThinkMs?: number; roll?: number; grandmaster?: boolean;
}) {
  const { rating, initialSeconds, incrementSeconds, remainingMs, grandmaster = false } = input;
  const band = Math.floor(Math.min(3200, Math.max(100, rating)) / 50) * 50;
  const estimated = initialSeconds + 40 * incrementSeconds;
  const [base, slope, cap] = initialSeconds <= 0 ? [1200, .70, 4000]
    : estimated < 180 ? [180, .12, 700]
    : estimated < 600 ? [450, .25, 1500]
    : estimated < 3600 ? [850, .55, 3200] : [1500, .75, 5000];
  const roll = Math.min(1, Math.max(0, input.roll ?? .5));
  let thinkMs = Math.min(cap, Math.round((base + slope * band) * (.85 + .30 * roll)));
  if (remainingMs != null) thinkMs = Math.min(thinkMs, Math.max(0, Math.min(Math.floor(remainingMs * .08), remainingMs - 150)));
  const fastClock = initialSeconds > 0 && estimated < 600;
  const lowClock = remainingMs != null && remainingMs < 5000;
  const multiPv = !grandmaster || fastClock || lowClock ? 1
    : (input.humanThinkMs ?? 0) >= 5000 && (remainingMs == null || remainingMs >= 15000) ? 3 : 2;
  return {
    ratingBand: band, thinkMs, searchMs: Math.max(1, Math.floor(thinkMs * .85)), multiPv,
    mistakeChance: grandmaster ? 0 : .65 * Math.pow(Math.min(1, Math.max(0, (2600 - band) / 2200)), 1.7),
  };
}

export function canPonderGm(input: { grandmaster: boolean; initialSeconds: number;
  incrementSeconds: number; remainingMs?: number | null }): boolean {
  return input.grandmaster && (input.initialSeconds <= 0 ||
    input.initialSeconds + 40 * input.incrementSeconds >= 600) &&
    (input.remainingMs == null || input.remainingMs >= 15000);
}
