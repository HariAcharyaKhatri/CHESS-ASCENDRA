import '../theme/design_tokens.dart';

/// Centralized animation policy honoring reduced motion & speed multiplier settings.
/// Keeps routine transitions fast (150–300 ms) and never delays legal moves or chess clocks.
class AscendraAnimationPolicy {
  final bool reducedMotion;
  final double speedMultiplier; // 0.5 (slower) .. 1.0 (normal) .. 2.0 (snappy)

  const AscendraAnimationPolicy({
    this.reducedMotion = false,
    this.speedMultiplier = 1.0,
  });

  Duration scale(Duration base) {
    if (reducedMotion) return Duration.zero;
    final ms = (base.inMilliseconds / speedMultiplier.clamp(0.5, 2.0)).round();
    return Duration(milliseconds: ms.clamp(60, 450));
  }

  Duration get fast => scale(AscendraDurations.fast);
  Duration get normal => scale(AscendraDurations.normal);
  Duration get slow => scale(AscendraDurations.slow);
  Duration get splash => reducedMotion ? Duration.zero : scale(AscendraDurations.splash);
}
