import 'dart:math' as math;

/// Offline pacing is a budget, not a measured Elo claim. Strength changes in
/// 50-point bands; the clock always takes precedence over the desired budget.
class BotThinkPlan {
  final int ratingBand, thinkMs, searchMs, multiPv;
  final double mistakeChance;
  const BotThinkPlan(this.ratingBand, this.thinkMs, this.searchMs, this.mistakeChance, this.multiPv);
}

BotThinkPlan offlineBotThinkPlan({
  required int rating,
  required int initialSeconds,
  required int incrementSeconds,
  int? remainingMs,
  int humanThinkMs = 0,
  double roll = 0.5,
  bool grandmaster = false,
}) {
  final band = ((rating.clamp(100, 3200) ~/ 50) * 50).toInt();
  final estimated = initialSeconds + 40 * incrementSeconds;
  final (base, slope, cap) = initialSeconds <= 0
      ? (1200, 0.70, 4000)
      : estimated < 180 ? (180, 0.12, 700)
      : estimated < 600 ? (450, 0.25, 1500)
      : estimated < 3600 ? (850, 0.55, 3200)
      : (1500, 0.75, 5000);
  var think = ((base + slope * band) * (0.85 + 0.30 * roll.clamp(0.0, 1.0))).round();
  think = math.min(cap, think);
  if (remainingMs != null) {
    // Reserve time for scheduling/UI and never intentionally spend more than 8%.
    think = math.min(think, math.max(0, math.min((remainingMs * 0.08).floor(), remainingMs - 150)));
  }
  final search = math.max(1, (think * 0.85).floor());
  final mistake = grandmaster ? 0.0 :
      (0.65 * math.pow(((2600 - band) / 2200).clamp(0.0, 1.0), 1.7)).toDouble();
  final fastClock = initialSeconds > 0 && estimated < 600;
  final lowClock = remainingMs != null && remainingMs < 5000;
  final roomForThree = remainingMs == null || remainingMs >= 15000;
  final pv = !grandmaster || fastClock || lowClock ? 1 :
      humanThinkMs >= 5000 && roomForThree ? 3 : 2;
  return BotThinkPlan(band, think, search, mistake, pv);
}

/// Background work is bounded to offline GMs in longer games, never low-rated bots.
bool canPonderGm({required bool grandmaster, required int initialSeconds,
    required int incrementSeconds, int? remainingMs}) =>
  grandmaster && (initialSeconds <= 0 || initialSeconds + 40 * incrementSeconds >= 600) &&
  (remainingMs == null || remainingMs >= 15000);
