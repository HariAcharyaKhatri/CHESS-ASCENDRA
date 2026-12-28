import type { AscendraStore } from '../../store/inMemoryStore.js';
import type { MatchRecord } from '../../store/types.js';

/** A terminal board is authoritative in memory, but rating/reward settlement
 * must still be durably persisted before sending match:ended. Never include
 * uncommitted rewards or ratings in this presentation-only payload. */
export function terminalPreview(match: MatchRecord) {
  if (match.status !== 'completed' || !match.outcome || match.outcome === 'aborted') return null;
  return {
    matchId: match.id, id: match.id, status: 'settling' as const,
    initialFen: match.initialFen, currentFen: match.currentFen,
    whiteUserId: match.whiteUserId, blackUserId: match.blackUserId,
    timeControlLabel: match.timeControlLabel, initialSeconds: match.initialSeconds, incrementSeconds: match.incrementSeconds,
    timeCategory: match.timeCategory, mode: match.mode, aiIdentityId: match.aiIdentityId,
    moves: match.moves.map(m => ({ ply: m.ply, uci: m.uci, san: m.san, fenAfter: m.fenAfter })),
    plyCount: match.moves.length, revision: match.revision ?? 1,
    whiteTimeMs: match.whiteTimeMs, blackTimeMs: match.blackTimeMs,
    outcome: match.outcome, terminationReason: match.terminationReason,
  };
}


/** REST and Socket.IO share the same in-flight flush. Failed persistence keeps
 * the result fenced, and the existing socket sweep can retry it safely. */
export function persistOnlineSettlement(store: AscendraStore, match: MatchRecord, persist?: () => Promise<void>) {
  const existing = store.onlineSettlementInFlight.get(match.id);
  if (existing) return existing;
  store.pendingOnlineSettlements.add(match.id);
  const pending = Promise.resolve().then(() => persist?.()).then(() => {
    store.pendingOnlineSettlements.delete(match.id);
  }).finally(() => {
    store.onlineSettlementInFlight.delete(match.id);
  });
  store.onlineSettlementInFlight.set(match.id,pending);
  return pending;
}
