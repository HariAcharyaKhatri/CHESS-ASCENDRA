import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { signAccessToken } from '../auth/authService.js';

describe('public viewer authentication', () => {
  it('rotated JWT becomes anonymous across profile, friends, presence and ranks', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store, cfg);
    const owner = store.createUser({username:'ViewerOwner',email:'viewerowner@example.test',password:'StrongPassword123!'});
    const friend = store.createUser({username:'ViewerFriend',email:'viewerfriend@example.test',password:'StrongPassword123!'});
    store.friendships.get(owner.id)!.add(friend.id);
    store.friendships.get(friend.id)!.add(owner.id);
    store.updateUserProfile(owner.id,{firstName:'Private Owner',location:'Private Location',countryCode:'IN',privacySettings:{showCountry:false,showRecentGames:false,showOnlineStatus:false,friendsListVisibility:'nobody',allowChallenges:true}});
    store.onlinePresence.add(owner.id);
    store.lastSeenAtMs.set(owner.id,Date.now());
    store.getCategoryRating(owner.id,'rapid').gamesPlayed = 1;
    const token = signAccessToken({sub:owner.id,username:owner.username,role:'player',isGuest:false,tv:1},cfg.jwtSecret);
    const auth = (value: string) => 'Bearer '+value;
    const prof = '/api/v1/profiles/'+owner.id;
    const presence = '/api/v1/presence?ids='+owner.id;
    const rank = '/api/v1/leaderboards/rapid';
    const p = await request(app).get(prof).set('Authorization',auth(token));
    expect(p.body.firstName).toBe('Private Owner');
    expect(p.body.location).toBe('Private Location');
    expect(p.body.canViewRecentGames).toBe(true);
    expect((await request(app).get(prof+'/friends').set('Authorization',auth(token))).body.friends).toHaveLength(1);
    expect((await request(app).get(presence).set('Authorization',auth(token))).body.states[owner.id].online).toBe(true);
    expect((await request(app).get(rank).set('Authorization',auth(token))).body.currentUserRank.id).toBe(owner.id);
    const rotated = await request(app).post('/api/v1/auth/change-password').set('Authorization',auth(token))
      .send({currentPassword:'StrongPassword123!',newPassword:'NewPassword123!'});
    expect(rotated.status).toBe(200);
    expect((await request(app).get('/api/v1/auth/me').set('Authorization',auth(token))).status).toBe(401);
    for (const path of [prof,prof+'/friends',presence,rank]) {
      const anonymous = await request(app).get(path);
      const stale = await request(app).get(path).set('Authorization',auth(token));
      expect(stale.status).toBe(200);
      expect(stale.body).toEqual(anonymous.body);
    }
    expect((await request(app).get(prof).set('Authorization',auth(rotated.body.token))).body.firstName).toBe('Private Owner');
    expect((await request(app).get(prof+'/friends').set('Authorization',auth(rotated.body.token))).body.friends).toHaveLength(1);
  });
  it('banned, deleted, missing and malformed identities cannot see friends-only data', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store,cfg);
    const owner = store.createUser({username:'ViewerPrivate',email:'viewerprivate@example.test',password:'StrongPassword123!'});
    const viewer = store.createUser({username:'ViewerBlocked',email:'viewerblocked@example.test',password:'StrongPassword123!'});
    store.friendships.get(owner.id)!.add(viewer.id);
    store.friendships.get(viewer.id)!.add(owner.id);
    store.updateUserProfile(owner.id,{privacySettings:{showCountry:true,showRecentGames:true,allowChallenges:true,friendsListVisibility:'friends'}});
    const token = signAccessToken({sub:viewer.id,username:viewer.username,role:'player',isGuest:false,tv:1},cfg.jwtSecret);
    const path='/api/v1/profiles/'+owner.id+'/friends';
    const get = (t:string)=>request(app).get(path).set('Authorization','Bearer '+t);
    expect((await get(token)).body.friends).toHaveLength(1);
    for (const status of ['banned','deleted'] as const) {
      viewer.status=status;
      expect((await get(token)).body).toEqual({friends:[],total:0,private:true});
    }
    store.users.delete(viewer.id);
    expect((await get(token)).body).toEqual({friends:[],total:0,private:true});
    expect((await get('not-a-valid-jwt')).body).toEqual({friends:[],total:0,private:true});
  });
});
