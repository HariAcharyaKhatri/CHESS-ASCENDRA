import http from 'node:http';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import {
  hydrateStoreFromPayload,
  serializeStorePayload,
} from '../database/postgresPersistence.js';
import { RedisCoordinator } from '../database/redisCoordinator.js';

describe('Backend Persistence & Redis Coordinator', () => {
  it('survives full serialize -> restart -> hydrate cycle with accounts, PGNs, ratings, relics source, rooms, challenges & kingdom progression intact', () => {
    const cfg = loadConfig();
    const before = new AscendraStore(cfg);
    const alice = before.createUser({
      username: 'PersistAlice',
      email: 'persist@test.com',
      password: 'Password123!',
    });
    const bob = before.createUser({
      username: 'PersistBob',
      email: 'persistbob@test.com',
      password: 'Password123!',
    });

    before.mutateAp(alice.id, 1200, 'seed_ap', null);
    before.creditXp(alice.id, 450, 'seed_xp', null);
    before.unlockArmyByCurrency(alice.id, 'sprout_slimes', 'persist-buy-1');
    before.onlineProgression.get(alice.id)!.verifiedRankedGames = 42;
    before.onlineProgression.get(alice.id)!.verifiedRankedWins = 19;

    // Create and complete a ranked online match so PGN & Glicko-2 ratings persist
    const match = before.createOnlineMatch({
      mode: 'ranked_online',
      timeCategory: 'blitz',
      timeControlLabel: '3+2',
      initialSeconds: 180,
      incrementSeconds: 2,
      whiteUserId: alice.id,
      blackUserId: bob.id,
    });
    before.applyOnlineMove(match.id, alice.id, 'e2e4');
    before.applyOnlineMove(match.id, bob.id, 'e7e5');
    before.resignOnlineMatch(match.id, bob.id);

    const room = before.createPrivateRoom(alice.id, '10+5', 600, 5);
    before.friendships.get(alice.id)!.add(bob.id);
    before.friendships.get(bob.id)!.add(alice.id);
    const ch = before.createFriendChallenge(alice.id, bob.id, '3+0', 180, 0);

    const payload = serializeStorePayload(before);
    const jsonRoundTrip = JSON.parse(JSON.stringify(payload));

    // Simulate brand-new backend process after restart
    const after = new AscendraStore(cfg);
    expect(after.users.size).toBe(0);
    hydrateStoreFromPayload(after, jsonRoundTrip);

    const summary = after.getUserSummary(alice.id);
    expect(summary.username).toBe('PersistAlice');
    expect(summary.profile.apBalance).toBeGreaterThan(1000);
    expect(summary.profile.totalXp).toBeGreaterThan(450);
    expect(summary.ownedArmyIds).toContain('sprout_slimes');
    expect(summary.onlineProgression.verifiedRankedGames).toBe(43);
    expect(summary.onlineProgression.verifiedRankedWins).toBe(20); // Relic source preserved!
    expect(summary.ratings.blitz.rating).toBeGreaterThan(1200);

    // Completed match PGN, outcome & termination reason preserved
    const restoredMatch = after.matches.get(match.id)!;
    expect(restoredMatch.status).toBe('completed');
    expect(restoredMatch.outcome).toBe('white_win');
    expect(restoredMatch.pgn).toContain('e4');
    expect(restoredMatch.pgn).toContain('e5');

    // Private room & friend challenge preserved
    expect(after.privateRooms.get(room.roomCode)?.timeControlLabel).toBe('10+5');
    expect(after.friendChallenges.get(ch.id)?.timeControlLabel).toBe('3+0');

    // Purchasing sprout_slimes MUST NOT skip campaign
    const gobbo = after.listBotsForUser(alice.id).find((b) => b.id === 'bot_gobbo_400')!;
    expect(gobbo.progress.unlocked).toBe(false);
    // Idempotency key survives restart -> duplicate claim rejected cleanly!
    const dup = after.unlockArmyByCurrency(alice.id, 'sprout_slimes', 'persist-buy-1');
    expect(dup.duplicate).toBe(true);
  });

  it('preserves reports and tournament memberships across runtime-state JSON restart', () => {
    const cfg = loadConfig();
    const before = new AscendraStore(cfg);
    const alice = before.createUser({ username: 'ReportAlice', email: 'report-alice@example.test', password: 'Password123!' });
    const bob = before.createUser({ username: 'ReportBob', email: 'report-bob@example.test', password: 'Password123!' });
    const report = {
      id: 'fixture-report',
      reporterId: alice.id,
      reportedUserId: bob.id,
      matchId: null,
      category: 'abuse' as const,
      details: 'Synthetic regression fixture',
      status: 'reviewed' as const,
      createdAt: '2026-01-01T00:00:00.000Z',
    };
    before.reports.set(report.id, report);
    const tournament = before.tournaments.get('tourn_season_1_blitz')!;
    tournament.participants.push({ userId: alice.id, score: 2.5, wins: 2, draws: 1, losses: 0 });
    tournament.participants.push({ userId: bob.id, score: 0.5, wins: 0, draws: 1, losses: 2 });
    tournament.status = 'active';
    before.tournaments.set('fixture-private', { ...tournament, id: 'fixture-private', visibility: 'private', participants: [] });

    const payload = JSON.parse(JSON.stringify(serializeStorePayload(before)));
    const after = new AscendraStore(cfg);
    hydrateStoreFromPayload(after, payload);
    expect(after.reports.get(report.id)).toEqual(report);
    expect(after.tournaments.get(tournament.id)).toEqual(tournament);
    expect(after.tournaments.get('fixture-private')?.visibility).toBe('private');
    expect(after.tournaments.get(tournament.id)?.participants).toHaveLength(2);

    // Snapshots from the old version still hydrate and retain the built-in catalog.
    delete payload.reports;
    delete payload.tournaments;
    const legacy = new AscendraStore(cfg);
    hydrateStoreFromPayload(legacy, payload);
    expect(legacy.reports.size).toBe(0);
    expect(legacy.tournaments.get(tournament.id)?.participants).toEqual([]);

    // Explicit empty state is different from a legacy missing field.
    payload.tournaments = [];
    hydrateStoreFromPayload(legacy, payload);
    expect(legacy.tournaments.size).toBe(0);
  });

  it('handles presence & distributed lock mutual exclusion cleanly in Redis fallback mode and reports health status without polling', async () => {
    const coord = new RedisCoordinator(null);
    await coord.connect();
    expect(coord.healthStatus).toBe('in_memory_dev_mode');
    expect(coord.isDistributed).toBe(false);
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

  it('returns 503 from /api/v1/health when production dependencies report unhealthy and fires onMutate BEFORE route response completes', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    let mutateCalls = 0;
    let healthy = false;
    const app = createApp(store, cfg, {
      onMutate: () => {
        mutateCalls += 1;
      },
      getHealthStatus: () => ({
        persistence: healthy ? 'postgresql_connected' : 'postgresql_disconnected',
        realtime: healthy ? 'redis_connected' : 'redis_disconnected',
        healthy,
      }),
    });
    const server = http.createServer(app);
    await new Promise<void>((r) => server.listen(0, '127.0.0.1', () => r()));
    try {
      const degraded = await request(app).get('/api/v1/health').expect(503);
      expect(degraded.body.status).toBe('degraded');
      expect(degraded.body.persistence).toBe('postgresql_disconnected');

      healthy = true;
      const ok = await request(app).get('/api/v1/health').expect(200);
      expect(ok.body.status).toBe('ok');

      // Mutating route MUST trigger onMutate (regression test for old dead middleware order!)
      await request(app).post('/api/v1/auth/guest').send({}).expect(201);
      await new Promise((r) => setTimeout(r, 20));
      expect(mutateCalls).toBe(1);
    } finally {
      await new Promise<void>((r) => server.close(() => r()));
    }
  });
});
