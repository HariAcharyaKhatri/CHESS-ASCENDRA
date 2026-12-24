enum ReviewAccessMode { free, rewardedAd, premium, freeFallback }

class ReviewAccessDecision {
  final bool allowed;
  final String source; // 'free_policy' | 'free_fallback' | 'rewarded_ad' | 'premium'
  final String reason;

  const ReviewAccessDecision({
    required this.allowed,
    required this.source,
    required this.reason,
  });
}

/// Provider-independent Game Review access policy for future rewarded-ad support.
///
/// IMPORTANT: Advertisements are strictly DISABLED in the current release.
/// No ad SDKs, ad permissions, tracking IDs, or consent prompts are bundled.
/// Both Normal Review and Full Game Review open directly for free.
class ReviewAccessPolicy {
  final bool advertisementsEnabled;
  final ReviewAccessMode reviewAccessMode;
  final bool allowFreeReviewWhenAdUnavailable;

  const ReviewAccessPolicy({
    this.advertisementsEnabled = false,
    this.reviewAccessMode = ReviewAccessMode.free,
    this.allowFreeReviewWhenAdUnavailable = true,
  });

  static const defaults = ReviewAccessPolicy();

  ReviewAccessDecision evaluate({
    required String analysisLevel, // 'normal' | 'full'
    bool alreadyEntitled = false,
    bool adAvailable = false,
    bool adRewardVerified = false,
  }) {
    if (analysisLevel == 'normal' || alreadyEntitled) {
      return const ReviewAccessDecision(
        allowed: true,
        source: 'free_policy',
        reason: 'Always free or already unlocked.',
      );
    }
    if (!advertisementsEnabled || reviewAccessMode == ReviewAccessMode.free) {
      return const ReviewAccessDecision(
        allowed: true,
        source: 'free_policy',
        reason: 'Full Game Review is currently free.',
      );
    }
    if (reviewAccessMode == ReviewAccessMode.rewardedAd) {
      if (adRewardVerified) {
        return const ReviewAccessDecision(
          allowed: true,
          source: 'rewarded_ad',
          reason: 'Verified rewarded ad completion.',
        );
      }
      if (!adAvailable && allowFreeReviewWhenAdUnavailable) {
        return const ReviewAccessDecision(
          allowed: true,
          source: 'free_fallback',
          reason: 'Ad unavailable; free fallback granted.',
        );
      }
      return const ReviewAccessDecision(
        allowed: false,
        source: 'rewarded_ad',
        reason: 'Rewarded ad required for Full Review.',
      );
    }
    return const ReviewAccessDecision(
      allowed: true,
      source: 'free_fallback',
      reason: 'Fallback free access.',
    );
  }
}
