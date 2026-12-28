import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { signAccessToken } from '../auth/authService.js';

describe('viewer-aware rating history privacy', () => {
  it('coarsens private current and migrated matches for other viewers while preserving participant and public history', async () => {
    const config = loadConfig(), store = new AscendraStore(config);
    const user = (name: string) => store.createUser({ username: name, email: name+'@example.invalid', password: 'FixturePass123!' });
    const a = user('PrivateAlpha'), b = user('PrivateBeta'), c = user('PublicGamma');
    const token = (u: typeof a) => 'Bearer '+signAccessToken({sub:u.id,username:u.username,role:u.role,isGuest:false,tv:u.tokenVersion ?? 1},config.jwtSecret);
    store.profiles.get(b.id)!.privacySettings!.showRecentGames = false;
    const match = (opponent: string, timestamp: string, migrated = false) => {
      const m = store.createOnlineMatch({mode:'ranked_online',timeCategory:'rapid',initialSeconds:600,incrementSeconds:0,timeControlLabel:'10+0',whiteUserId:a.id,blackUserId:opponent});
      Object.assign(m, {status:'completed', outcome:'white_win', completedAt:timestamp, ratingSystem:migrated?'overall_v1':'category_v2',ratingScope:'human_competitive',whiteRatingAfter:1220,blackRatingAfter:1180,ratingDeltaWhite:20,ratingDeltaBlack:-20});
      if (migrated) for (const [userId,rating,delta,outcome] of [[a.id,1240,20,'win'],[opponent,1160,-20,'loss']] as const) {
        store.migratedCategoryRatingPoints.push({userId,matchId:m.id,timeCategory:'rapid',timestamp,rating,before:rating-delta,delta,outcome});
      }
      return m;
    };
    const privateMatch = match(b.id, '2025-01-01T12:01:23.000Z');
    const migrated = match(b.id, '2025-01-01T12:17:34.000Z', true);
    const visible = match(c.id, '2025-01-02T10:20:30.000Z');
    const app = createApp(store, config);
    const url = (id: string) => `/api/v1/profiles/${id}/rating-history`;
    const anonA = await request(app).get(url(a.id)).expect(200);
    const anonB = await request(app).get(url(b.id)).expect(200);
    expect(anonA.headers['cache-control']).toContain('no-store');
    expect(anonA.body.series.rapid).toEqual([{timestamp:'2025-01-01',rating:1240,source:'daily_aggregate'},expect.objectContaining({matchId:visible.id})]);
    expect(anonB.body.series.rapid).toEqual([{timestamp:'2025-01-01',rating:1160,source:'daily_aggregate'}]);
    expect(JSON.stringify(anonA.body)).not.toContain(privateMatch.id);
    expect(JSON.stringify(anonA.body)).not.toContain(migrated.id);
    expect(anonA.body.series.overall).toEqual(anonA.body.series.rapid);
    const owner = (await request(app).get(url(a.id)).set('Authorization',token(a)).expect(200)).body.series.rapid;
    expect(owner.map((p:{matchId:string})=>p.matchId)).toEqual([privateMatch.id,migrated.id,visible.id]);
    expect(owner[1].source).toBe('phase11_replay');
    const participant = (await request(app).get(url(a.id)).set('Authorization',token(b)).expect(200)).body.series.rapid;
    expect(participant).toEqual(owner);
    const stranger = (await request(app).get(url(a.id)).set('Authorization',token(c)).expect(200)).body.series.rapid;
    expect(stranger).toEqual(anonA.body.series.rapid);
    const staleToken = token(a);
    a.tokenVersion = (a.tokenVersion ?? 1) + 1;
    expect((await request(app).get(url(a.id)).set('Authorization',staleToken).expect(200)).body.series.rapid).toEqual(anonA.body.series.rapid);
  });
});
