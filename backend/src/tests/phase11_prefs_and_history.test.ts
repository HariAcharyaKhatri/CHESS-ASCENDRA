import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { AscendraStore } from '../store/inMemoryStore.js';

describe('Phase 11 — Cross-Platform Preferences, Rating History & Filtered Game History', () => {
  it('persists validated theme & settings preferences and rejects unsupported themes', async () => {
    const config = loadConfig();
    const store = new AscendraStore(config);
    const app = createApp(store, config);

    const reg = await request(app).post('/api/v1/auth/register').send({
      username: 'PrefTester11',
      email: 'preftester11@example.com',
      password: 'StrongPassword123!',
    });
    expect(reg.status).toBe(201);
    const token = reg.body.token as string;
    const userId = reg.body.user.id as string;

    const bad = await request(app)
      .put('/api/v1/profiles/me/preferences')
      .set('Authorization', `Bearer ${token}`)
      .send({ appTheme: 'neon_rainbow_invalid' });
    expect(bad.status).toBe(400);

    const save = await request(app)
      .put('/api/v1/profiles/me/preferences')
      .set('Authorization', `Bearer ${token}`)
      .send({
        appTheme: 'classic_olive',
        boardTheme: 'olive',
        pieceSet: 'standard',
        soundPack: 'wood',
        interactionMode: 'both',
        enablePremoves: true,
        autoQueen: true,
        notifyChallenges: true,
        reviewAutoStart: true,
        highContrast: false,
        reducedMotion: true,
      });
    expect(save.status).toBe(200);
    expect(save.body.preferences.appTheme).toBe('classic_olive');
    expect(save.body.preferences.boardTheme).toBe('olive');
    expect(save.body.preferences.autoQueen).toBe(true);
    expect(save.body.preferredTheme).toBe('classic_olive');

    const getPrefs = await request(app)
      .get('/api/v1/profiles/me/preferences')
      .set('Authorization', `Bearer ${token}`);
    expect(getPrefs.status).toBe(200);
    expect(getPrefs.body.preferences.appTheme).toBe('classic_olive');

    const prof = await request(app)
      .get(`/api/v1/profiles/${userId}`)
      .set('Authorization', `Bearer ${token}`);
    expect(prof.status).toBe(200);
    expect(prof.body.equippedRelic.id).toBe('unranked');
    expect(prof.body.friendsCount).toBe(0);
    expect(prof.body.aiPracticeStats.games).toBe(0);
    expect(prof.body.profile.preferences.appTheme).toBe('classic_olive');

    const rhEmpty = await request(app).get(`/api/v1/profiles/${userId}/rating-history`);
    expect(rhEmpty.status).toBe(200);
    expect(rhEmpty.body.series.rapid).toEqual([]);
    expect(rhEmpty.body.series.ai_competitive).toEqual([]);
  });

  it('returns filtered match history with participants and reviewStatus plus rating-history points', async () => {
    const config = loadConfig();
    const store = new AscendraStore(config);
    const app = createApp(store, config);

    const reg = await request(app).post('/api/v1/auth/register').send({
      username: 'HistTester11',
      email: 'histtester11@example.com',
      password: 'StrongPassword123!',
    });
    const token = reg.body.token as string;
    const userId = reg.body.user.id as string;

    const aiList = await request(app).get('/api/v1/ai/opponents?limit=1');
    const aiId = aiList.body.opponents[0].id as string;

    const done = await request(app)
      .post('/api/v1/ai/matches/complete')
      .set('Authorization', `Bearer ${token}`)
      .send({
        aiIdentityId: aiId,
        matchClassification: 'HUMAN_VS_AI_PRACTICE',
        timeCategory: 'rapid',
        timeControlLabel: '10+0',
        initialSeconds: 600,
        incrementSeconds: 0,
        playerColor: 'white',
        uciMoves: ['f2f3', 'e7e5', 'g2g4', 'd8h4'],
        terminationReason: 'checkmate',
        declaredResult: 'loss',
        idempotencyKey: 'phase11-hist-test-001',
      });
    expect(done.status).toBe(201);

    const allHist = await request(app)
      .get(`/api/v1/profiles/${userId}/matches`)
      .set('Authorization', `Bearer ${token}`);
    expect(allHist.status).toBe(200);
    expect(allHist.body.matches).toHaveLength(1);
    expect(allHist.body.matches[0].reviewStatus).toBe('pending');
    expect(allHist.body.matches[0].participants).toBeTruthy();

    const aiOnly = await request(app)
      .get(`/api/v1/profiles/${userId}/matches?opponentType=ai&result=loss&timeCategory=rapid`)
      .set('Authorization', `Bearer ${token}`);
    expect(aiOnly.body.matches).toHaveLength(1);

    const humanOnly = await request(app)
      .get(`/api/v1/profiles/${userId}/matches?opponentType=human`)
      .set('Authorization', `Bearer ${token}`);
    expect(humanOnly.body.matches).toHaveLength(0);

    const rh = await request(app).get(`/api/v1/profiles/${userId}/rating-history`);
    expect(rh.status).toBe(200);
    expect(rh.body.series.ai_competitive.length).toBeGreaterThanOrEqual(1);
    expect(rh.body.series.ai_rapid).toEqual(rh.body.series.ai_competitive);
    expect(rh.body.series.ai_blitz).toEqual([]);
    const blitz = await request(app)
      .post('/api/v1/ai/matches/complete')
      .set('Authorization', `Bearer ${token}`)
      .send({
        aiIdentityId: aiId,
        matchClassification: 'HUMAN_VS_AI_FALLBACK',
        timeCategory: 'blitz', timeControlLabel: '5+0',
        initialSeconds: 300, incrementSeconds: 0,
        playerColor: 'white',
        uciMoves: ['f2f3', 'e7e5', 'g2g4', 'd8h4'],
        terminationReason: 'checkmate', declaredResult: 'loss',
        idempotencyKey: 'phase11-hist-blitz-002',
      });
    expect(blitz.status).toBe(201);
    const split = await request(app).get(`/api/v1/profiles/${userId}/rating-history`).expect(200);
    expect(split.body.series.ai_rapid).toHaveLength(1);
    expect(split.body.series.ai_blitz).toHaveLength(1);
    expect(split.body.series.ai_competitive).toEqual(split.body.series.ai_rapid);
    expect(split.body.currentRatings.ai_blitz).toBe(Math.round(blitz.body.humanAiPracticeRating.rating));
    expect(split.body.currentRatings.ai_rapid).toBe(rh.body.currentRatings.ai_rapid);
    expect(split.body.currentRatings.blitz).toBe(rh.body.currentRatings.blitz);

  });
});
