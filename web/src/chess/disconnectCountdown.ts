// Time on the server and performance.now() have different origins.
// Convert the remaining duration once and use monotonic elapsed time thereafter.
export function disconnectDeadline(
  deadlineMs: unknown, serverTimestampMs: unknown, graceSeconds: unknown, now: number,
): number | null {
  if (typeof graceSeconds !== 'number' || !Number.isFinite(graceSeconds) || graceSeconds < 0) return null;
  const maxMs = graceSeconds * 1000;
  const remaining = typeof deadlineMs === 'number' && Number.isFinite(deadlineMs) &&
    typeof serverTimestampMs === 'number' && Number.isFinite(serverTimestampMs)
    ? Math.max(0, Math.min(maxMs, deadlineMs - serverTimestampMs))
    : maxMs;
  return now + remaining;
}

export function disconnectSeconds(deadline: number | null, now: number): number | null {
  return deadline === null ? null : Math.max(0, Math.ceil((deadline - now) / 1000));
}

// undefined means an older server omitted the field; null means connected/terminal.
export function snapshotDisconnectDeadline(
  match: Record<string, unknown>, color: 'white' | 'black', now: number,
): number | null | undefined {
  if (match.status !== 'active') return null;
  const key = color === 'white' ? 'disconnectedBlackAtMs' : 'disconnectedWhiteAtMs';
  if (!Object.prototype.hasOwnProperty.call(match, key)) return undefined;
  const disconnected = match[key];
  if (disconnected == null) return null;
  if (typeof disconnected !== 'number' || !Number.isFinite(disconnected)) return undefined;
  const grace = match.disconnectGraceSeconds;
  if (typeof grace !== 'number' || !Number.isFinite(grace) || grace < 0) return undefined;
  return disconnectDeadline(disconnected + grace * 1000, match.serverTimestampMs, grace, now) ?? undefined;
}
