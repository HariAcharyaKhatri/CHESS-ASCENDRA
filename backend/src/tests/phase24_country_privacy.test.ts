import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { signAccessToken } from '../auth/authService.js';

describe('match country privacy', () => {
  it.each(['white', 'black'] as const)('redacts legacy country metadata on the %s side without changing history', async playerColor => {
    const config = loadConfig(), store = new AscendraStore(config);
    const human = store.createUser({ username: 'CountryPrivate', email: 'country-private@example.test', password: 'FixturePass123!' });
    const viewer = store.createUser({ username: 'CountryViewer', email: 'country-viewer@example.test', password: 'FixturePass123!' });
    const token = (u: typeof human) => 'Bearer ' + signAccessToken({ sub: u.id, username: u.username, role: u.role, isGuest: false }, config.jwtSecret);
    const profile = store.profiles.get(human.id)!;
    profile.countryCode = 'NP';
    profile.privacySettings!.showRecentGames = true;
    profile.privacySettings!.showCountry = false;
    const ai = [...store.aiIdentities.values()].find(a => a.countryCode !== 'NP')!;
    const app = createApp(store, config);
    const body = {
      aiIdentityId: ai.id, matchClassification: 'HUMAN_VS_AI_FALLBACK', timeCategory: 'blitz',
      timeControlLabel: '3+2', initialSeconds: 180, incrementSeconds: 2, playerColor,
      uciMoves: ['e2e4','e7e5','d1h5','b8c6','f1c4','g8f6','h5f7'],
      terminationReason: 'checkmate', declaredResult: playerColor === 'white' ? 'win' : 'loss',
      idempotencyKey: 'country-private-legacy-001',
    };
    const result = await request(app).post('/api/v1/ai/matches/complete').set('Authorization', token(human)).send(body).expect(201);
    const id: string = result.body.match.id;
    const stored = store.matches.get(id)!;
    const humanField = playerColor === 'white' ? 'whiteCountryCode' : 'blackCountryCode';
    const aiField = playerColor === 'white' ? 'blackCountryCode' : 'whiteCountryCode';
    const check = (match: Record<string, unknown>) => {
      expect(match[humanField]).toBe('UN');
      expect(match[aiField]).toBe(ai.countryCode);
    };
    check(result.body.match);
    const retry = await request(app).post('/api/v1/ai/matches/complete').set('Authorization', token(human)).send(body).expect(201);
    expect(retry.body.duplicate).toBe(true);
    check(retry.body.match);
    const enriched = store.enrichMatchPayload(stored);
    check(enriched);
    expect(enriched.participants[playerColor].countryCode).toBe('UN');
    check((await request(app).get('/api/v1/matches/'+id).set('Authorization', token(viewer)).expect(200)).body);
    const history = await request(app).get('/api/v1/profiles/'+human.id+'/matches').set('Authorization', token(viewer)).expect(200);
    check(history.body.matches.find((m: { id: string }) => m.id === id));
    const aiHistory = await request(app).get('/api/v1/ai/opponents/'+ai.id).expect(200);
    check(aiHistory.body.recentMatches.find((m: { id: string }) => m.id === id));
    expect(stored[humanField]).toBe('NP');
    expect(stored[aiField]).toBe(ai.countryCode);
    // The original recorded country remains available when privacy is changed.
    profile.privacySettings!.showCountry = true;
    expect(store.enrichMatchPayload(stored)[humanField]).toBe('NP');
    expect(store.getAiOpponentProfile(ai.id).recentMatches.find(m => m.id === id)?.[humanField]).toBe('NP');
  });
});
