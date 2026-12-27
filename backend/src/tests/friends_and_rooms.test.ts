import http from 'node:http';
import request from 'supertest';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { io as ioClient, type Socket } from 'socket.io-client';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { attachSocketServer } from '../realtime/socketServer.js';
import { signAccessToken } from '../auth/authService.js';

function waitForEvent<T = unknown>(socket: Socket, event: string, timeoutMs = 5000): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`Timed out waiting for '${event}'`)), timeoutMs);
    socket.once(event, (data: T) => {
      clearTimeout(timer);
      resolve(data);
    });
  });
}

describe('Friends, Direct 1v1 Challenges, Private Room Time Controls & Draw Relays', () => {
  let server: http.Server;
  let store: AscendraStore;
  let app: ReturnType<typeof createApp>;
  let port: number;
  let jwtSecret: string;

  beforeAll(async () => {
    const cfg = loadConfig();
    jwtSecret = cfg.jwtSecret;
    store = new AscendraStore(cfg);
    app = createApp(store, cfg);
    server = http.createServer(app);
    attachSocketServer(server, store, cfg);
    await new Promise<void>((resolve) => {
      server.listen(0, '127.0.0.1', () => resolve());
    });
    const addr = server.address();
    port = typeof addr === 'object' && addr ? addr.port : 3002;
  });

  afterAll(async () => {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  });

  it('supports friend requests list, duplicate prevention, direct 1v1 challenge with custom time control, and casual-only match rules', async () => {
    const alice = store.createUser({ username: 'FriendAlice', email: 'fa@test.com', password: 'Password123!' });
    const bob = store.createUser({ username: 'FriendBob', email: 'fb@test.com', password: 'Password123!' });
    const tokA = signAccessToken({ sub: alice.id, username: alice.username, role: 'player', isGuest: false }, jwtSecret);
    const tokB = signAccessToken({ sub: bob.id, username: bob.username, role: 'player', isGuest: false }, jwtSecret);

    // Search excludes self
    const search = await request(app)
      .get('/api/v1/users/search?q=Friend')
      .set('Authorization', `Bearer ${tokA}`)
      .expect(200);
    expect(search.body.users.map((u: { id: string }) => u.id)).toEqual([bob.id]);

    // Send friend request & prevent duplicate
    const reqRes = await request(app)
      .post('/api/v1/friends/requests')
      .set('Authorization', `Bearer ${tokA}`)
      .send({ receiverId: bob.id })
      .expect(201);
    await request(app)
      .post('/api/v1/friends/requests')
      .set('Authorization', `Bearer ${tokA}`)
      .send({ receiverId: bob.id })
      .expect(409);

    // Bob lists incoming requests & accepts
    const reqList = await request(app)
      .get('/api/v1/friends/requests')
      .set('Authorization', `Bearer ${tokB}`)
      .expect(200);
    expect(reqList.body.incoming).toHaveLength(1);
    expect(reqList.body.incoming[0].username).toBe('FriendAlice');

    await request(app)
      .post(`/api/v1/friends/requests/${reqRes.body.id}/respond`)
      .set('Authorization', `Bearer ${tokB}`)
      .send({ accept: true })
      .expect(200);

    // Connect sockets to verify real-time notifications
    const url = `http://127.0.0.1:${port}`;
    const sockA = ioClient(url, { auth: { token: tokA }, transports: ['websocket'] });
    const sockB = ioClient(url, { auth: { token: tokB }, transports: ['websocket'] });
    await Promise.all([waitForEvent(sockA, 'connect'), waitForEvent(sockB, 'connect')]);

    // Direct 1v1 challenge with 10+5 Rapid
    const challengeEvent = waitForEvent<{ timeControlLabel: string; challengerUsername: string }>(
      sockB,
      'friend:challenge',
    );
    const chRes = await request(app)
      .post(`/api/v1/friends/${bob.id}/challenge`)
      .set('Authorization', `Bearer ${tokA}`)
      .send({ timeControlLabel: '10+5', initialSeconds: 600, incrementSeconds: 5, mode: 'casual' })
      .expect(201);
    const pushed = await challengeEvent;
    expect(pushed.timeControlLabel).toBe('10+5');
    expect(pushed.challengerUsername).toBe('FriendAlice');

    // Bob accepts -> Alice gets friend:challenge_accepted, match is casual friend_online 10+5
    const acceptedEvent = waitForEvent<{ matchId: string; timeControlLabel: string; color: string }>(
      sockA,
      'friend:challenge_accepted',
    );
    const acceptRes = await request(app)
      .post(`/api/v1/friends/challenges/${chRes.body.id}/respond`)
      .set('Authorization', `Bearer ${tokB}`)
      .send({ accept: true })
      .expect(200);
    const acceptedPush = await acceptedEvent;
    expect(acceptedPush.matchId).toBe(acceptRes.body.match.id);
    expect(acceptedPush.timeControlLabel).toBe('10+5');
    expect(acceptRes.body.match.mode).toBe('friend_online');
    expect(acceptRes.body.match.isRewardEligible).toBe(false);
    expect(acceptRes.body.match.initialSeconds).toBe(600);
    expect(acceptRes.body.match.incrementSeconds).toBe(5);

    // Join both sockets to match and complete Phase 8 readiness handshake!
    const matchId = acceptRes.body.match.id;
    sockA.emit('match:join', { matchId });
    sockB.emit('match:join', { matchId });
    await Promise.all([waitForEvent(sockA, 'match:state'), waitForEvent(sockB, 'match:state')]);
    const startedA = waitForEvent<{ status: string }>(sockA, 'match:started');
    const startedB = waitForEvent<{ status: string }>(sockB, 'match:started');
    sockA.emit('match:ready', { matchId });
    sockB.emit('match:ready', { matchId });
    await Promise.all([startedA, startedB]);

    // Play 2 plies (1 full move each) so draw agreement records as completed draw instead of abort
    const mv1 = waitForEvent(sockB, 'match:moved');
    sockA.emit('match:move', { matchId, uci: 'e2e4' });
    await mv1;
    const mv2 = waitForEvent(sockA, 'match:moved');
    sockB.emit('match:move', { matchId, uci: 'e7e5' });
    await mv2;

    const offerEv = waitForEvent<{ by: string }>(sockB, 'match:draw_offered');
    sockA.emit('match:offer_draw', { matchId });
    expect((await offerEv).by).toBe(alice.id);

    const declineEv = waitForEvent<{ by: string }>(sockA, 'match:draw_declined');
    sockB.emit('match:decline_draw', { matchId });
    expect((await declineEv).by).toBe(bob.id);

    const offerEv2 = waitForEvent(sockB, 'match:draw_offered');
    sockA.emit('match:offer_draw', { matchId });
    await offerEv2;

    const endEv = waitForEvent<{ outcome: string; terminationReason: string }>(sockA, 'match:ended');
    sockB.emit('match:accept_draw', { matchId });
    const ended = await endEv;
    expect(ended.outcome).toBe('draw');
    expect(ended.terminationReason).toBe('agreement');

    // Friend match must NOT count as ranked online game or change ratings
    expect(store.getUserSummary(alice.id).onlineProgression.verifiedRankedGames).toBe(0);
    expect(store.getUserSummary(alice.id).ratings.rapid.rating).toBe(1200);

    // Private room with custom 3+2 Blitz emits room:joined to host when guest joins
    const roomRes = await request(app)
      .post('/api/v1/rooms')
      .set('Authorization', `Bearer ${tokA}`)
      .send({ timeControlLabel: '3+2', initialSeconds: 180, incrementSeconds: 2 })
      .expect(201);
    const joinedEv = waitForEvent<{ roomCode: string; timeControlLabel: string; initialSeconds: number }>(
      sockA,
      'room:joined',
    );
    const joinRes = await request(app)
      .post(`/api/v1/rooms/${roomRes.body.roomCode}/join`)
      .set('Authorization', `Bearer ${tokB}`)
      .expect(200);
    const joinedPush = await joinedEv;
    expect(joinedPush.roomCode).toBe(roomRes.body.roomCode);
    expect(joinedPush.timeControlLabel).toBe('3+2');
    expect(joinedPush.initialSeconds).toBe(180);
    expect(joinRes.body.match.mode).toBe('friend_online');
    expect(joinRes.body.match.incrementSeconds).toBe(2);

    // Third user cannot join active match via socket
    const eve = store.createUser({ username: 'SpyEve', email: 'eve@test.com', password: 'Password123!' });
    const tokE = signAccessToken({ sub: eve.id, username: eve.username, role: 'player', isGuest: false }, jwtSecret);
    const sockE = ioClient(url, { auth: { token: tokE }, transports: ['websocket'] });
    await waitForEvent(sockE, 'connect');
    const errEv = waitForEvent<{ message: string }>(sockE, 'error');
    sockE.emit('match:join', { matchId: joinRes.body.match.id });
    expect((await errEv).message).toMatch(/participant/i);

    sockA.disconnect();
    sockB.disconnect();
    sockE.disconnect();
  });
});
