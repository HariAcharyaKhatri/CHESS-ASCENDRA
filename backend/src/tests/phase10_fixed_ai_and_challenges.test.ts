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

  it('keeps one challenge, one popup event and the original 30-second expiry', () => {
    const store = new AscendraStore(loadConfig());
    const a = store.createUser({ username: 'QAChallengeA', email: 'qaca@test.com', password: 'Password123!' });
    const b = store.createUser({ username: 'QAChallengeB', email: 'qacb@test.com', password: 'Password123!' });
    store.friendships.get(a.id)!.add(b.id);
    store.friendships.get(b.id)!.add(a.id);
    const emit = vi.fn();
    store.emitToUser = emit;
    const first = store.createFriendChallenge(a.id, b.id, '5+0', 300, 0);
    const repeated = store.createFriendChallenge(a.id, b.id, '15+10', 900, 10);
    expect(repeated.id).toBe(first.id);
    expect(repeated.timeControlLabel).toBe('5+0');
    expect(Date.parse(first.expiresAt!) - Date.parse(first.createdAt)).toBe(30_000);
    expect(emit.mock.calls.filter((call) => call[1] === 'friend:challenge')).toHaveLength(1);
    expect(store.expirePendingChallenges(Date.parse(first.expiresAt!) - 1)).toHaveLength(0);
    expect(store.expirePendingChallenges(Date.parse(first.expiresAt!))).toHaveLength(1);
  });

  it('rejects directly read or joined expired private rooms without a later create', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store, cfg);
    const a = store.createUser({ username: 'QARoomHost', email: 'qarh@test.com', password: 'Password123!' });
    const b = store.createUser({ username: 'QARoomGuest', email: 'qarg@test.com', password: 'Password123!' });
    const login = await request(app).post('/api/v1/auth/login').send({ email: 'qarg@test.com', password: 'Password123!' }).expect(200);
    const headers = `Bearer ${login.body.token}`;
    const getRoom = store.createPrivateRoom(a.id, '5+0', 300, 0);
    const joinRoom = store.createPrivateRoom(a.id, '5+0', 300, 0);
    getRoom.createdAt = joinRoom.createdAt = new Date(Date.now() - 31 * 60_000).toISOString();
    await request(app).get(`/api/v1/rooms/${getRoom.roomCode}`).set('Authorization', headers).expect(404);
    await request(app).post(`/api/v1/rooms/${joinRoom.roomCode}/join`).set('Authorization', headers).expect(404);
    const fresh = store.createPrivateRoom(a.id, '5+0', 300, 0);
    const joined = store.joinPrivateRoom(fresh.roomCode, b.id);
    fresh.createdAt = new Date(Date.now() - 31 * 60_000).toISOString();
    expect(store.getPrivateRoom(fresh.roomCode)?.matchId).toBe(joined.match.id);
  });

  it('rejects blocked, suspended or already-playing room participants without consuming the room', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store, cfg);
    const host = store.createUser({ username: 'RoomHostQA', email: 'hostqa@test.com', password: 'Password123!' });
    const guest = store.createUser({ username: 'RoomGuestQA', email: 'guestqa@test.com', password: 'Password123!' });
    const third = store.createUser({ username: 'ThirdRoomQA', email: 'thirdqa@test.com', password: 'Password123!' });
    const login = await request(app).post('/api/v1/auth/login').send({ email: 'guestqa@test.com', password: 'Password123!' }).expect(200);
    const bearer = `Bearer ${login.body.token}`;
    const room = store.createPrivateRoom(host.id, '5+0', 300, 0);
    const join = () => request(app).post(`/api/v1/rooms/${room.roomCode}/join`).set('Authorization', bearer);
    store.blocks.get(host.id)!.add(guest.id);
    expect((await join().expect(403)).body.code).toBe('USER_BLOCKED');
    store.blocks.get(host.id)!.delete(guest.id);
    store.blocks.get(guest.id)!.add(host.id);
    await join().expect(403);
    store.blocks.get(guest.id)!.delete(host.id);
    host.status = 'banned';
    await join().expect(403);
    host.status = 'active';
    const active = store.createOnlineMatch({ mode: 'casual_online', whiteUserId: host.id, blackUserId: third.id,
      timeCategory: 'blitz', timeControlLabel: '5+0', initialSeconds: 300, incrementSeconds: 0 });
    expect((await join().expect(409)).body.code).toBe('ALREADY_IN_MATCH');
    active.status = 'completed';
    const waiting = store.createOnlineMatch({ mode: 'friend_online', whiteUserId: guest.id, blackUserId: third.id,
      timeCategory: 'blitz', timeControlLabel: '5+0', initialSeconds: 300, incrementSeconds: 0, requireReadiness: true });
    await join().expect(409);
    expect(room.status).toBe('open');
    expect(room.matchId).toBeNull();
    expect(store.matches.size).toBe(2);
    waiting.status = 'completed';
    await join().expect(200);
    expect(room.status).toBe('started');
  });

  it('block cancels pending friend requests in both directions and unblock does not restore them', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store, cfg);
    const a = store.createUser({ username: 'BlockAliceQA', email: 'blocka@test.com', password: 'Password123!' });
    const b = store.createUser({ username: 'BlockBobQA', email: 'blockb@test.com', password: 'Password123!' });
    const token = async (email: string) => `Bearer ${(await request(app).post('/api/v1/auth/login').send({email, password:'Password123!'}).expect(200)).body.token}`;
    const ta = await token('blocka@test.com'), tb = await token('blockb@test.com');
    const fr = await request(app).post('/api/v1/friends/requests').set('Authorization', ta).send({receiverId:b.id}).expect(201);
    await request(app).post(`/api/v1/users/${a.id}/block`).set('Authorization', tb).expect(200);
    expect(store.friendRequests.get(fr.body.id)?.status).toBe('cancelled');
    await request(app).post(`/api/v1/friends/requests/${fr.body.id}/respond`).set('Authorization', tb).send({accept:true}).expect(409);
    await request(app).post('/api/v1/friends/requests').set('Authorization', ta).send({receiverId:b.id}).expect(403);
    await request(app).post('/api/v1/friends/requests').set('Authorization', tb).send({receiverId:a.id}).expect(403);
    const list = await request(app).get('/api/v1/users/me/blocked').set('Authorization', tb).expect(200);
    expect(list.body.users).toEqual([{id:a.id, username:a.username, displayName:a.username}]);
    await request(app).delete(`/api/v1/users/${a.id}/block`).set('Authorization', tb).expect(200);
    expect(store.friendships.get(a.id)?.has(b.id)).toBe(false);
    await request(app).post('/api/v1/friends/requests').set('Authorization', ta).send({receiverId:b.id}).expect(201);
  });

  it('applies a 24-hour directional cooldown from friend request rejection and limits notifications', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store, cfg);
    const a = store.createUser({ username: 'CooldownAQA', email: 'coola@test.com', password: 'Password123!' });
    const b = store.createUser({ username: 'CooldownBQA', email: 'coolb@test.com', password: 'Password123!' });
    const token = async (email: string) => `Bearer ${(await request(app).post('/api/v1/auth/login').send({email, password:'Password123!'}).expect(200)).body.token}`;
    const ta = await token('coola@test.com'), tb = await token('coolb@test.com');
    const send = () => request(app).post('/api/v1/friends/requests').set('Authorization', ta).send({receiverId:b.id});
    const fr = await send().expect(201);
    const record = store.friendRequests.get(fr.body.id)!;
    record.createdAt = new Date(Date.now() - 2 * 86400_000).toISOString();
    await request(app).post(`/api/v1/friends/requests/${record.id}/respond`).set('Authorization', tb).send({accept:false}).expect(200);
    expect(record.respondedAt).toBeTruthy();
    expect((await send().expect(429)).body.code).toBe('FRIEND_REQUEST_COOLDOWN');
    record.respondedAt = new Date(Date.now() - 86400_000 - 1000).toISOString();
    await send().expect(201);
    for (let i = 0; i < 105; i++) store.pushNotification(b.id, 'qa', String(i), 'dummy');
    expect(store.notifications.get(b.id)).toHaveLength(100);
    const alerts = await request(app).get('/api/v1/notifications').set('Authorization', tb).expect(200);
    expect(alerts.body.notifications).toHaveLength(100);
    expect(alerts.body.notifications[0].title).toBe('104');
    expect(alerts.body.notifications[99].title).toBe('5');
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
