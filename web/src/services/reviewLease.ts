// Lease timestamps are in the server's UTC clock domain. Conservatively start
// the granted duration at request initiation, so network latency cannot extend it.
export function reviewLeaseDeadline(
  claimStarted: number, requestedMs: number, serverTimestampMs: number | undefined,
  leaseExpiresAt: string | null | undefined,
): number {
  const expiration = Date.parse(leaseExpiresAt ?? '');
  if (!Number.isFinite(expiration)) return claimStarted;
  // Older servers omit the timestamp but always grant the freshly claimed
  // requested duration (bounded by the server's existing lease limits).
  const remaining = serverTimestampMs === undefined ? requestedMs :
    Number.isFinite(serverTimestampMs) ? expiration - serverTimestampMs : 0;
  return claimStarted + Math.max(0, Math.min(requestedMs, remaining));
}
