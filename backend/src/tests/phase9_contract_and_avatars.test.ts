import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { signAccessToken } from '../auth/authService.js';

describe('Phase 9 Canonical Match Contract, Avatars & Profile Bio', () => {
  it('returns canonical match contract with whitePlayerId/blackPlayerId, avatarUrl, readiness & exact 5+0 time control', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store, cfg);
    const w = store.createUser({ username: 'P9White', email: 'p9w@test.com', password: 'Password123!' });
    const b = store.createUser({ username: 'P9Black', email: 'p9b@test.com', password: 'Password123!' });
    store.profiles.get(w.id)!.avatarVersion = 3;
    store.profiles.get(w.id)!.countryCode = 'IN';
    store.profiles.get(b.id)!.countryCode = 'NP';

    const tokW = signAccessToken({ sub: w.id, username: w.username, role: 'player', isGuest: false }, cfg.jwtSecret);
    const tokB = signAccessToken({ sub: b.id, username: b.username, role: 'player', isGuest: false }, cfg.jwtSecret);

    // Update bio cleanly via PUT /profiles/me
    const upd = await request(app)
      .put('/api/v1/profiles/me')
      .set('Authorization', `Bearer ${tokW}`)
      .send({ bio: 'Tactical Rapid specialist' })
      .expect(200);
    expect(upd.body.user.profile.bio).toBe('Tactical Rapid specialist');

    // Public profile exposes avatarVersion + avatarUrl + bio + relationship flags
    const pub = await request(app)
      .get(`/api/v1/profiles/${w.id}`)
      .set('Authorization', `Bearer ${tokB}`)
      .expect(200);
    expect(pub.body.avatarVersion).toBe(3);
    expect(pub.body.avatarUrl).toBe(`/api/v1/profiles/${w.id}/avatar?size=master&v=3`);
    expect(pub.body.bio).toBe('Tactical Rapid specialist');
    expect(pub.body.profile.avatarVersion).toBe(3);

    // Create 5+0 match requiring readiness -> verify exact authoritative fields
    const m = store.createOnlineMatch({
      mode: 'friend_online',
      timeCategory: 'blitz',
      timeControlLabel: '5+0',
      initialSeconds: 300,
      incrementSeconds: 0,
      whiteUserId: w.id,
      blackUserId: b.id,
      requireReadiness: true,
    });

    const getRes = await request(app)
      .get(`/api/v1/matches/${m.id}`)
      .set('Authorization', `Bearer ${tokB}`)
      .expect(200);
    expect(getRes.body.matchId).toBe(m.id);
    expect(getRes.body.whitePlayerId).toBe(w.id);
    expect(getRes.body.blackPlayerId).toBe(b.id);
    expect(getRes.body.timeControlLabel).toBe('5+0');
    expect(getRes.body.initialSeconds).toBe(300);
    expect(getRes.body.incrementSeconds).toBe(0);
    expect(getRes.body.whiteTimeMs).toBe(300000);
    expect(getRes.body.blackTimeMs).toBe(300000);
    expect(getRes.body.activeColor).toBe('white');
    expect(getRes.body.readiness).toEqual({ white: false, black: false });
    expect(getRes.body.serverTimestampMs).toBeGreaterThan(0);
    expect(getRes.body.participants.white.avatarVersion).toBe(3);
    expect(getRes.body.participants.white.avatarUrl).toBe(`/api/v1/profiles/${w.id}/avatar?size=thumb&v=3`);
    expect(getRes.body.participants.black.avatarVersion).toBe(0);
    expect(getRes.body.participants.black.avatarUrl).toBeNull();

    // Friend challenge acceptance must ALSO return canonical enriched match (whitePlayerId/blackPlayerId/participants.avatarUrl)
    store.matches.delete(m.id);
    store.friendships.get(w.id)!.add(b.id);
    store.friendships.get(b.id)!.add(w.id);
    const ch = store.createFriendChallenge(w.id, b.id, '5+0', 300, 0, 'casual');
    const accRes = await request(app)
      .post(`/api/v1/friends/challenges/${ch.id}/respond`)
      .set('Authorization', `Bearer ${tokB}`)
      .send({ accept: true })
      .expect(200);
    expect(accRes.body.match.matchId).toBe(accRes.body.match.id);
    expect(accRes.body.match.whitePlayerId).toBe(w.id);
    expect(accRes.body.match.blackPlayerId).toBe(b.id);
    expect(accRes.body.match.timeControlLabel).toBe('5+0');
    expect(accRes.body.match.participants.white.avatarVersion).toBe(3);
    expect(accRes.body.match.participants.white.avatarUrl).toBe(`/api/v1/profiles/${w.id}/avatar?size=thumb&v=3`);
    expect(accRes.body.match.participants.black.avatarUrl).toBeNull();
  });
});
