import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { signAccessToken } from '../auth/authService.js';

describe('Social changes invalidate both sessions without exposing block details', () => {
  it('emits an opaque invalidation when a friendship or pending request changes', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store, cfg);
    const makeUser = (username: string) => {
      const user = store.createUser({ username, email: username.toLowerCase() + '@test.com', password: 'Password123!' });
      const token = signAccessToken({ sub: user.id, username, role: 'player', isGuest: false }, cfg.jwtSecret);
      return { user, token };
    };
    const a = makeUser('SocialInviteA'), b = makeUser('SocialInviteB');
    const events: Array<{ uid: string; event: string; payload: unknown }> = [];
    store.emitToUser = (uid, event, payload) => { events.push({ uid, event, payload }); };
    const invalidations = () => events.filter(e => e.event === 'friend:changed');
    const expectBoth = () => expect(invalidations()).toEqual([
      { uid: a.user.id, event: 'friend:changed', payload: {} },
      { uid: b.user.id, event: 'friend:changed', payload: {} },
    ]);
    store.friendships.get(a.user.id)!.add(b.user.id);
    store.friendships.get(b.user.id)!.add(a.user.id);
    const remove = () => request(app).delete('/api/v1/friends/' + b.user.id).set('Authorization', 'Bearer ' + a.token);
    await remove().expect(200);
    expectBoth();
    expect(store.friendships.get(b.user.id)?.has(a.user.id)).toBe(false);
    events.length = 0;
    await remove().expect(200);
    expect(invalidations()).toEqual([]);

    const pending = await request(app).post('/api/v1/friends/requests')
      .set('Authorization', 'Bearer ' + b.token).send({ receiverId: a.user.id }).expect(201);
    events.length = 0;
    const block = () => request(app).post('/api/v1/users/' + b.user.id + '/block')
      .set('Authorization', 'Bearer ' + a.token);
    await block().expect(200);
    expectBoth();
    expect(store.friendRequests.get(pending.body.id)?.status).toBe('cancelled');
    events.length = 0;
    await block().expect(200);
    expect(invalidations()).toEqual([]);
  });
});
