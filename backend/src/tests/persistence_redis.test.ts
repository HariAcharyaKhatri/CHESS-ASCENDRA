import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import {
  hydrateStoreFromPayload,
  serializeStorePayload,
} from '../database/postgresPersistence.js';
import { RedisCoordinator } from '../database/redisCoordinator.js';

describe('Backend Persistence & Redis Coordinator', () => {
  it('survives full serialize -> restart -> hydrate cycle with accounts, XP/AP ledger, army ownership, campaign & verified counters intact', () => {
    const cfg = loadConfig();
    const before = new AscendraStore(cfg);
    const alice = before.createUser({
      username: 'PersistAlice',
      email: 'persist@test.com',
      password: 'Password123!',
    });

    before.mutateAp(alice.id, 1200, 'seed_ap', null);
    before.creditXp(alice.id, 450, 'seed_xp', null);
    before.unlockArmyByCurrency(alice.id, 'sprout_slimes', 'persist-buy-1');
    before.onlineProgression.get(alice.id)!.verifiedRankedGames = 42;
    before.onlineProgression.get(alice.id)!.verifiedRankedWins = 19;

    const payload = serializeStorePayload(before);
    const jsonRoundTrip = JSON.parse(JSON.stringify(payload));

    // Simulate brand-new backend process after restart
    const after = new AscendraStore(cfg);
    expect(after.users.size).toBe(0);
    hydrateStoreFromPayload(after, jsonRoundTrip);

    const summary = after.getUserSummary(alice.id);
    expect(summary.username).toBe('PersistAlice');
    expect(summary.profile.apBalance).toBe(1000); // 1200 - 200
    expect(summary.profile.totalXp).toBe(450);
    expect(summary.ownedArmyIds).toContain('sprout_slimes');
    expect(summary.onlineProgression.verifiedRankedGames).toBe(42);
    expect(summary.onlineProgression.verifiedRankedWins).toBe(19);
    // Purchasing sprout_slimes MUST NOT skip campaign
    const gobbo = after.listBotsForUser(alice.id).find((b) => b.id === 'bot_gobbo_400')!;
    expect(gobbo.progress.unlocked).toBe(false);
    // Idempotency key survives restart -> duplicate claim rejected cleanly!
    const dup = after.unlockArmyByCurrency(alice.id, 'sprout_slimes', 'persist-buy-1');
    expect(dup.duplicate).toBe(true);
    expect(after.profiles.get(alice.id)!.apBalance).toBe(1000);
  });

  it('handles presence & distributed lock mutual exclusion cleanly in Redis fallback mode', async () => {
    const coord = new RedisCoordinator(null);
    await coord.connect();
    await coord.setOnline('u1');
    expect(await coord.isOnline('u1')).toBe(true);
    await coord.setOffline('u1');
    expect(await coord.isOnline('u1')).toBe(false);

    expect(await coord.acquireLock('match_123', 5000)).toBe(true);
    expect(await coord.acquireLock('match_123', 5000)).toBe(false);
    await coord.releaseLock('match_123');
    expect(await coord.acquireLock('match_123', 5000)).toBe(true);
    await coord.close();
  });
});
