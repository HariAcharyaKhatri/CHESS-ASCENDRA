/// Server clock budget, consumed from the start of the claim request by a
/// Stopwatch. Neither a user clock adjustment nor timezone affects this value.
int reviewLeaseBudgetMs(int requestedMs, Object? serverTimestampMs, Object? leaseExpiresAt) {
  final expires = DateTime.tryParse(leaseExpiresAt?.toString() ?? '');
  if (expires == null) return 0;
  // Legacy servers grant the requested duration for every new claim but omit
  // the reference time; the caller still subtracts request latency.
  if (serverTimestampMs == null) return requestedMs;
  if (serverTimestampMs is! num || !serverTimestampMs.isFinite) return 0;
  return (expires.millisecondsSinceEpoch - serverTimestampMs)
      .clamp(0, requestedMs).floor();
}
