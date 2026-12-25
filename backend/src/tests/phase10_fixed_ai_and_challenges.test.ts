import request from 'supertest';
import { describe, expect, it, vi } from 'vitest';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { AscendraStore } from '../store/inMemoryStore.js';

describe('Phase 10 — Fixed AI Ratings, Separate Leaderboards, Duplicate Challenge Cleanup & Durable Register', () => {
  it('freezes AI ratings on win/loss/draw while updating human AI competitive rating and keeping official human rating isolated', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store, cfg);
    const human = store.createUser({ username: 'P10Human', email: 'p10h@test.com', password: 'Password123!' });
    const login = await request(app).post('/api/v1/auth/login').send({ email: 'p10h@test.com', password: 'Password123!' }).expect(200);
    const token = login.body.token as string;
    const ai = [...store.aiIdentities.values()][0];
    const startAiBlitz = ai.ratings.blitz.rating;
    const startAiStrength = ai.calibratedStrengthElo;
    const startHumanRanked = store.ratings.get(human.id)!.blitz.rating;

    // 4-move Scholar's mate win for human (White)
    const resWin = await request(app)
      .post('/api/v1/ai/matches/complete')
      .set('Authorization', `Bearer ${token}`)
      .send({
        aiIdentityId: ai.id,
        timeCategory: 'blitz',
        timeControlLabel: '5+0',
        initialSeconds: 300,
        incrementSeconds: 0,
        playerColor: 'white',
        uciMoves: ['e2e4', 'e7e5', 'd1h5', 'b8c6', 'f1c4', 'g8f6', 'h5f7'],
        declaredResult: 'win',
        terminationReason: 'checkmate',
        idempotencyKey: 'p10-win-1',
        matchClassification: 'HUMAN_VS_AI_FALLBACK',
      })
      .expect(201);

    expect(resWin.body.humanRatingDelta).toBeGreaterThan(0);
    expect(resWin.body.aiOpponent.rating.rating).toBe(startAiBlitz);
    expect(resWin.body.aiOpponent.ratingDelta).toBe(0);
    expect(resWin.body.aiOpponent.fixedRating).toBe(true);
    expect(resWin.body.match.ratingScope).toBe('ai_competitive');
    expect(resWin.body.match.opponentFixedRating).toBe(true);
    expect(ai.calibratedStrengthElo).toBe(startAiStrength);
    expect(ai.wins + ai.losses + ai.draws).toBe(1);
    expect(store.ratings.get(human.id)!.blitz.rating).toBe(startHumanRanked);

    // Draw also keeps AI rating fixed
    const resDraw = await request(app)
      .post('/api/v1/ai/matches/complete')
      .set('Authorization', `Bearer ${token}`)
      .send({
        aiIdentityId: ai.id,
        timeCategory: 'blitz',
        timeControlLabel: '5+0',
        initialSeconds: 300,
        incrementSeconds: 0,
        playerColor: 'white',
        uciMoves: ['e2e4', 'e7e5', 'g1f3', 'b8c6'],
        declaredResult: 'draw',
        terminationReason: 'agreement',
        idempotencyKey: 'p10-draw-1',
        matchClassification: 'HUMAN_VS_AI_FALLBACK',
      })
      .expect(201);
    expect(resDraw.body.aiOpponent.rating.rating).toBe(startAiBlitz);
    expect(resDraw.body.aiOpponent.ratingDelta).toBe(0);
    expect(ai.draws).toBe(1);

    // Separate leaderboard categories
    const lbHumans = await request(app).get('/api/v1/leaderboards/blitz?category=humans').expect(200);
    const lbAiComp = await request(app).get('/api/v1/leaderboards/blitz?category=ai_competitive').expect(200);
    const lbAiOpps = await request(app).get('/api/v1/leaderboards/blitz?category=ai').expect(200);
    expect(lbHumans.body.entries.length).toBe(0); // Human vs Human untouched!
    expect(lbAiComp.body.entries.length).toBe(1);
    expect(lbAiComp.body.entries[0].username).toBe('P10Human');
    expect(lbAiComp.body.entries[0].ratingScope).toBe('ai_competitive');
    expect(lbAiOpps.body.entries.length).toBeGreaterThan(0);
    expect(lbAiOpps.body.entries[0].fixedRating).toBe(true);
  });

  it('deduplicates legacy duplicate pending challenges and expires stale ones on sweep/list', () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const a = store.createUser({ username: 'P10Alice', email: 'p10a@test.com', password: 'Password123!' });
    const b = store.createUser({ username: 'P10Bob', email: 'p10b@test.com', password: 'Password123!' });
    store.friendships.get(a.id)!.add(b.id);
    store.friendships.get(b.id)!.add(a.id);

    const now = Date.now();
    // Simulate legacy duplicate pending records injected from old snapshot
    store.friendChallenges.set('old-1', {
      id: 'old-1', challengerId: a.id, opponentId: b.id, timeControlLabel: '5+0',
      initialSeconds: 300, incrementSeconds: 0, status: 'pending', matchId: null,
      createdAt: new Date(now - 60_000).toISOString(), expiresAt: new Date(now - 30_000).toISOString(), respondedAt: null,
    });
    store.friendChallenges.set('dup-1', {
      id: 'dup-1', challengerId: a.id, opponentId: b.id, timeControlLabel: '5+0',
      initialSeconds: 300, incrementSeconds: 0, status: 'pending', matchId: null,
      createdAt: new Date(now - 5_000).toISOString(), expiresAt: new Date(now + 25_000).toISOString(), respondedAt: null,
    });
    store.friendChallenges.set('dup-2', {
      id: 'dup-2', challengerId: a.id, opponentId: b.id, timeControlLabel: '5+0',
      initialSeconds: 300, incrementSeconds: 0, status: 'pending', matchId: null,
      createdAt: new Date(now - 1_000).toISOString(), expiresAt: new Date(now + 29_000).toISOString(), respondedAt: null,
    });

    const list = store.listFriendChallenges(b.id);
    expect(list.incoming.length).toBe(1);
    expect(list.incoming[0].id).toBe('dup-2');
    expect(store.friendChallenges.get('old-1')?.status).toBe('expired');
    expect(store.friendChallenges.get('dup-1')?.status).toBe('expired');
  });

  it('awaits ensurePersisted durably before returning 201 on registration', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    let persisted = false;
    const ensurePersisted = vi.fn(async () => {
      await new Promise((r) => setTimeout(r, 25));
      persisted = true;
    });
    const app = createApp(store, cfg, { ensurePersisted });
    await request(app)
      .post('/api/v1/auth/register')
      .send({ username: 'P10Durable', email: 'p10dur@test.com', password: 'Password123!' })
      .expect(201);
    expect(ensurePersisted).toHaveBeenCalledTimes(1);
    expect(persisted).toBe(true);
  });
});
