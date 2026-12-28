import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { signAccessToken } from '../auth/authService.js';
import { canonicalTimeControlLabel } from '../modules/ratings/categoryRatings.js';

describe('server-authoritative time control labels', () => {
  it('renders exact clocks even for fractional minutes', () => {
    expect(canonicalTimeControlLabel(30, 0)).toBe('0.5+0');
    expect(canonicalTimeControlLabel(90, 2)).toBe('1.5+2');
    expect(canonicalTimeControlLabel(120, 2)).toBe('2+2');
    expect(canonicalTimeControlLabel(31, 1)).toBe('31s+1');
    expect(canonicalTimeControlLabel(600, 0)).toBe('10+0');
  });
  it('normalizes room preview, join, challenge notification, recovery and accept', async () => {
    const config = loadConfig(), store = new AscendraStore(config), app = createApp(store, config);
    const a = store.createUser({username:'ClockAlice', email:'clockalice@example.test', password:'StrongPassword123!'});
    const b = store.createUser({username:'ClockBob', email:'clockbob@example.test', password:'StrongPassword123!'});
    store.friendships.get(a.id)!.add(b.id); store.friendships.get(b.id)!.add(a.id);
    const token = (u: typeof a) => 'Bearer '+signAccessToken({sub:u.id,username:u.username,role:u.role,isGuest:false},config.jwtSecret);
    const body = {timeControlLabel:'10+0',initialSeconds:30,incrementSeconds:0,mode:'ranked'};
    const room = (await request(app).post('/api/v1/rooms').set('Authorization',token(a)).send(body).expect(201)).body;
    expect(room.timeControlLabel).toBe('0.5+0');
    // Simulate a room persisted by the older server.
    store.privateRooms.get(room.roomCode)!.timeControlLabel='10+0';
    const preview=(await request(app).get('/api/v1/rooms/'+room.roomCode).set('Authorization',token(b)).expect(200)).body;
    expect(preview.room.timeControlLabel).toBe('0.5+0');
    const joined=(await request(app).post('/api/v1/rooms/'+room.roomCode+'/join').set('Authorization',token(b)).send({mode:'ranked'}).expect(200)).body;
    expect(joined.match).toMatchObject({timeControlLabel:'0.5+0',whiteTimeMs:30_000,blackTimeMs:30_000,timeCategory:'bullet'});
    store.abortOnlineMatch(joined.match.id,'test_cleanup',null);

    const challenge=(await request(app).post('/api/v1/friends/'+b.id+'/challenge').set('Authorization',token(a)).send(body).expect(201)).body;
    expect(challenge.timeControlLabel).toBe('0.5+0');
    store.friendChallenges.get(challenge.id)!.timeControlLabel='10+0';
    expect(store.listFriendChallenges(b.id).incoming[0].timeControlLabel).toBe('0.5+0');
    expect(store.listFriendChallenges(a.id).outgoing[0].timeControlLabel).toBe('0.5+0');
    const accepted=(await request(app).post('/api/v1/friends/challenges/'+challenge.id+'/respond').set('Authorization',token(b)).send({accept:true,mode:'ranked'}).expect(200)).body;
    expect(accepted.challenge.timeControlLabel).toBe('0.5+0');
    expect(accepted.match).toMatchObject({timeControlLabel:'0.5+0',whiteTimeMs:30_000,blackTimeMs:30_000});
    const legacy = store.matches.get(accepted.match.id)!;
    legacy.timeControlLabel='10+0';
    expect(store.enrichMatchPayload(legacy).timeControlLabel).toBe('0.5+0');
    expect(legacy.timeControlLabel).toBe('10+0'); // DTO correction, no rewrite of historical match
  });
  it('canonicalizes authoritative AI human clocks and keeps old rematch labels compatible', () => {
    const store = new AscendraStore(loadConfig());
    const a=store.createUser({username:'ClockHuman',email:'clockhuman@example.test',password:'StrongPassword123!'});
    const b=store.createUser({username:'ClockFriend',email:'clockfriend@example.test',password:'StrongPassword123!'});
    const ai=[...store.aiIdentities.values()].find(x=>x.active)!;
    const match=store.createOnlineAiMatch({mode:'casual_online',timeCategory:'bullet',initialSeconds:90,incrementSeconds:1,timeControlLabel:'20+0',humanUserId:a.id,aiIdentityId:ai.id,color:'white'});
    expect(match).toMatchObject({timeControlLabel:'1.5+1',whiteTimeMs:90_000,blackTimeMs:90_000});
    store.abortOnlineMatch(match.id,'test_cleanup',null);
    const prior=store.createOnlineMatch({mode:'casual_online',timeCategory:'blitz',timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
    store.applyOnlineMove(prior.id,a.id,'e2e4'); store.applyOnlineMove(prior.id,b.id,'e7e5');
    store.finalizeOnlineMatch(prior,'white_win','resignation');
    prior.timeControlLabel='300s+0';
    const rematch=store.requestOnlineRematch(prior.id,a.id,'casual');
    expect(rematch.kind).toBe('requested');
    if (rematch.kind === 'requested') expect(rematch.challenge.timeControlLabel).toBe('5+0');
  });
});
