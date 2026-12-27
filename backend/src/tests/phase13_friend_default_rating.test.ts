import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { signAccessToken } from '../auth/authService.js';

describe('Phase 13 rated-by-default friend challenge', () => {
  it('defaults new challenges to rated, preserves pending casual and requires explicit ranked acceptance', async () => {
    const config = structuredClone(loadConfig());
    const store = new AscendraStore(config);
    const a = store.createUser({ username: 'P13Alice', email: 'p13a@example.test', password: 'StrongPassword123!' });
    const b = store.createUser({ username: 'P13Bob', email: 'p13b@example.test', password: 'StrongPassword123!' });
    store.friendships.get(a.id)!.add(b.id);
    store.friendships.get(b.id)!.add(a.id);
    const token = (u: typeof a) => 'Bearer ' + signAccessToken({sub:u.id,username:u.username,role:u.role,isGuest:false,tv:1}, config.jwtSecret);
    const app = createApp(store, config);
    const send = (body: Record<string, unknown> = {}) =>
      request(app).post('/api/v1/friends/'+b.id+'/challenge').set('Authorization', token(a)).send(body);
    const respond = (id: string, body: Record<string, unknown>) =>
      request(app).post('/api/v1/friends/challenges/'+id+'/respond').set('Authorization',token(b)).send(body);
    const control = {timeControlLabel:'3+2',initialSeconds:180,incrementSeconds:2};

    const old = store.createFriendChallenge(a.id,b.id,'5+0',300,0,'casual');
    // Historic challenge omitted mode before opt-in existed: keep it casual.
    delete old.mode;
    const duplicate = await send(control).expect(201);
    expect(duplicate.body.id).toBe(old.id);
    expect(duplicate.body.mode ?? 'casual').toBe('casual');
    await respond(old.id,{accept:true,mode:'ranked'}).expect(409);
    const legacy = await respond(old.id,{accept:true}).expect(200);
    expect(legacy.body.match.mode).toBe('friend_online');
    store.abortOnlineMatch(legacy.body.match.id,'test_cleanup',null);
    store.challengeCooldowns.delete(a.id+':'+b.id);

    const fresh = await send(control).expect(201);
    expect(fresh.body.mode).toBe('ranked');
    expect(Date.parse(fresh.body.expiresAt)-Date.parse(fresh.body.createdAt)).toBe(30_000);
    const second = await send({...control,mode:'casual'}).expect(201);
    expect(second.body.id).toBe(fresh.body.id);
    expect(second.body.mode).toBe('ranked');
    expect(second.body.expiresAt).toBe(fresh.body.expiresAt);
    await respond(fresh.body.id,{accept:true}).expect(409);
    const accepted = await respond(fresh.body.id,{accept:true,mode:'ranked'}).expect(200);
    expect(accepted.body.match.mode).toBe('ranked_online');
    expect(accepted.body.match.timeCategory).toBe('blitz');
    expect(accepted.body.match.origin).toBe('friend_challenge');
    store.abortOnlineMatch(accepted.body.match.id,'test_cleanup',null);
    store.challengeCooldowns.delete(a.id+':'+b.id);

    const casual = await send({...control,mode:'casual'}).expect(201);
    expect(casual.body.mode).toBe('casual');
    const casualAccepted = await respond(casual.body.id,{accept:true,mode:'casual'}).expect(200);
    expect(casualAccepted.body.match.mode).toBe('friend_online');

    // Direct store calls also have the new default; private room defaults are unchanged.
    store.abortOnlineMatch(casualAccepted.body.match.id,'test_cleanup',null);
    store.challengeCooldowns.delete(a.id+':'+b.id);
    expect(store.createFriendChallenge(a.id,b.id,'3+2',180,2).mode).toBe('ranked');
    expect(store.createPrivateRoom(a.id,'5+0',300,0).mode).toBe('casual');
  });
});
