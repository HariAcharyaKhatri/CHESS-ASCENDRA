import http from 'node:http';
import request from 'supertest';
import { io as ioClient, type Socket } from 'socket.io-client';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { attachSocketServer } from '../realtime/socketServer.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { signAccessToken } from '../auth/authService.js';

function waitForEvent<T>(socket: Socket, event: string, timeoutMs = 4500): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`Timeout waiting for ${event}`)), timeoutMs);
    socket.once(event, (data: T) => {
      clearTimeout(timer);
      resolve(data);
    });
  });
}

describe('Phase 8 Multiplayer Lifecycle, Readiness, Challenges, Disconnect & Abort Rules', () => {
  const cfg = loadConfig();
  const store = new AscendraStore(cfg);
  const app = createApp(store, cfg);
  const server = http.createServer(app);
  const ioServer = attachSocketServer(server, store, cfg);
  let port = 0;

  beforeAll(async () => {
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()));
    port = (server.address() as { port: number }).port;
  });

  afterAll(async () => {
    ioServer.close();
    await new Promise<void>((resolve) => server.close(() => resolve()));
  });

  const makeUser = (name: string) => {
    const u = store.createUser({ username: name, email: `${name.toLowerCase()}@test.com`, password: 'Password123!' });
    const tok = signAccessToken({ sub: u.id, username: u.username, role: 'player', isGuest: false }, cfg.jwtSecret);
    return { u, tok };
  };

  const befriend = (a: string, b: string) => {
    store.friendships.get(a)!.add(b);
    store.friendships.get(b)!.add(a);
  };

  it('enforces friend-only challenges, dedupe, 10s cooldown, 30s expiry, idempotent accept & unfriend invalidation', async () => {
    const a = makeUser('P8Alice');
    const b = makeUser('P8Bob');
    const stranger = makeUser('P8Stranger');

    // Stranger (not a friend) is blocked with 403
    const nonFriendRes = await request(app)
      .post(`/api/v1/friends/${stranger.u.id}/challenge`)
      .set('Authorization', `Bearer ${a.tok}`)
      .send({ timeControlLabel: '5+0', initialSeconds: 300, incrementSeconds: 0, mode: 'casual' });
    expect(nonFriendRes.status).toBe(403);
    expect(nonFriendRes.body.code).toBe('NOT_FRIENDS');

    // Make mutual friends and test dedupe + cooldown + expiry
    befriend(a.u.id, b.u.id);
    const ch1 = await request(app)
      .post(`/api/v1/friends/${b.u.id}/challenge`)
      .set('Authorization', `Bearer ${a.tok}`)
      .send({ timeControlLabel: '10+0', initialSeconds: 600, incrementSeconds: 0, mode: 'casual' })
      .expect(201);
    expect(ch1.body.expiresAt).toBeTruthy();

    // Duplicate challenge while pending returns the SAME challenge id (never spams!)
    const chDup = await request(app)
      .post(`/api/v1/friends/${b.u.id}/challenge`)
      .set('Authorization', `Bearer ${a.tok}`)
      .send({ timeControlLabel: '10+0', initialSeconds: 600, incrementSeconds: 0, mode: 'casual' })
      .expect(201);
    expect(chDup.body.id).toBe(ch1.body.id);

    // Decline then immediately re-challenge -> blocked by 10s cooldown (429)
    await request(app)
      .post(`/api/v1/friends/challenges/${ch1.body.id}/respond`)
      .set('Authorization', `Bearer ${b.tok}`)
      .send({ action: 'decline' })
      .expect(200);
    const cooled = await request(app)
      .post(`/api/v1/friends/${b.u.id}/challenge`)
      .set('Authorization', `Bearer ${a.tok}`)
      .send({ timeControlLabel: '10+0', initialSeconds: 600, incrementSeconds: 0, mode: 'casual' });
    expect(cooled.status).toBe(429);

    // Bypass cooldown and test server-side 30s expiry
    store.challengeCooldowns.delete(`${a.u.id}:${b.u.id}`);
    const chExp = await request(app)
      .post(`/api/v1/friends/${b.u.id}/challenge`)
      .set('Authorization', `Bearer ${a.tok}`)
      .send({ timeControlLabel: '5+0', initialSeconds: 300, incrementSeconds: 0, mode: 'casual' })
      .expect(201);
    store.friendChallenges.get(chExp.body.id)!.expiresAt = new Date(Date.now() - 1000).toISOString();
    const expiredAccept = await request(app)
      .post(`/api/v1/friends/challenges/${chExp.body.id}/respond`)
      .set('Authorization', `Bearer ${b.tok}`)
      .send({ accept: true });
    expect(expiredAccept.status).toBe(409);
    expect(expiredAccept.body.code).toBe('CHALLENGE_EXPIRED');

    // Unfriend invalidates pending challenge
    store.challengeCooldowns.delete(`${a.u.id}:${b.u.id}`);
    const chUnf = await request(app)
      .post(`/api/v1/friends/${b.u.id}/challenge`)
      .set('Authorization', `Bearer ${a.tok}`)
      .send({ timeControlLabel: '5+0', initialSeconds: 300, incrementSeconds: 0, mode: 'casual' })
      .expect(201);
    await request(app).delete(`/api/v1/friends/${b.u.id}`).set('Authorization', `Bearer ${a.tok}`).expect(200);
    expect(store.friendChallenges.get(chUnf.body.id)?.status).toBe('cancelled');

    // Re-befriend and test idempotent accept (supports { accept: true } AND { action: 'accept' }!)
    befriend(a.u.id, b.u.id);
    store.challengeCooldowns.delete(`${a.u.id}:${b.u.id}`);
    const chOk = await request(app)
      .post(`/api/v1/friends/${b.u.id}/challenge`)
      .set('Authorization', `Bearer ${a.tok}`)
      .send({ timeControlLabel: '10+0', initialSeconds: 600, incrementSeconds: 0, mode: 'casual' })
      .expect(201);
    const acc1 = await request(app)
      .post(`/api/v1/friends/challenges/${chOk.body.id}/respond`)
      .set('Authorization', `Bearer ${b.tok}`)
      .send({ action: 'accept' })
      .expect(200);
    const acc2 = await request(app)
      .post(`/api/v1/friends/challenges/${chOk.body.id}/respond`)
      .set('Authorization', `Bearer ${b.tok}`)
      .send({ accept: true })
      .expect(200);
    expect(acc1.body.match.id).toBe(acc2.body.match.id);
    expect(acc2.body.idempotent).toBe(true);
    expect(acc1.body.match.status).toBe('waiting_for_players');
    expect(acc1.body.match.lastMoveAtMs).toBeNull();
    // Clean up pending match so subsequent tests aren't affected
    store.abortOnlineMatch(acc1.body.match.id, 'test_cleanup', null);
  });

  it('keeps clocks paused until BOTH players emit match:ready, and aborts 0/1-ply terminations without DB/stats pollution', async () => {
    const w = makeUser('P8ReadyW');
    const b = makeUser('P8ReadyB');
    befriend(w.u.id, b.u.id);
    const url = `http://127.0.0.1:${port}`;
    const sockW = ioClient(url, { auth: { token: w.tok }, transports: ['websocket'] });
    const sockB = ioClient(url, { auth: { token: b.tok }, transports: ['websocket'] });
    const sockWTab2 = ioClient(url, { auth: { token: w.tok }, transports: ['websocket'] });
    await Promise.all([
      waitForEvent(sockW, 'connect'),
      waitForEvent(sockB, 'connect'),
      waitForEvent(sockWTab2, 'connect'),
    ]);

    const acceptedW = waitForEvent<any>(sockW, 'friend:challenge_accepted');
    const ch = await request(app)
      .post(`/api/v1/friends/${b.u.id}/challenge`)
      .set('Authorization', `Bearer ${w.tok}`)
      .send({ timeControlLabel: '3+0', initialSeconds: 180, incrementSeconds: 0, mode: 'casual' })
      .expect(201);
    await request(app)
      .post(`/api/v1/friends/challenges/${ch.body.id}/respond`)
      .set('Authorization', `Bearer ${b.tok}`)
      .send({ accept: true })
      .expect(200);
    const accEv = await acceptedW;
    const matchId = accEv.matchId as string;

    // Only White marks ready -> status stays waiting_for_players, clock NOT running!
    const stateAfter1 = waitForEvent<any>(sockW, 'match:state');
    sockW.emit('match:ready', { matchId });
    const s1 = await stateAfter1;
    expect(s1.status).toBe('waiting_for_players');
    expect(s1.lastMoveAtMs).toBeNull();
    expect(s1.readyWhite).toBe(true);
    expect(s1.readyBlack).toBe(false);

    // Moves rejected before both players ready
    const errP = waitForEvent<{ message: string }>(sockW, 'error');
    sockW.emit('match:move', { matchId, uci: 'e2e4' });
    expect((await errP).message).toMatch(/waiting/i);

    // Closing White's 2nd tab MUST NOT mark White offline (multi-socket aware!)
    sockWTab2.disconnect();
    await new Promise((r) => setTimeout(r, 80));
    expect(store.onlinePresence.has(w.u.id)).toBe(true);
    expect(store.matches.get(matchId)?.disconnectedWhiteAtMs).toBeNull();

    // Now Black marks ready -> match:started fires and clocks start ticking!
    const startedW = waitForEvent<any>(sockW, 'match:started');
    const startedB = waitForEvent<any>(sockB, 'match:started');
    sockB.emit('match:ready', { matchId });
    const [stW, stB] = await Promise.all([startedW, startedB]);
    expect(stW.status).toBe('active');
    expect(stB.lastMoveAtMs).toBeTruthy();

    // White plays ONLY 1 move (1 ply < 2!), then resigns -> MUST ABORT & DELETE cleanly!
    const mv1 = waitForEvent<any>(sockB, 'match:moved');
    sockW.emit('match:move', { matchId, uci: 'e2e4' });
    await mv1;

    const abortedW = waitForEvent<any>(sockW, 'match:aborted');
    const abortedB = waitForEvent<any>(sockB, 'match:aborted');
    sockB.emit('match:resign', { matchId });
    const [abW, abB] = await Promise.all([abortedW, abortedB]);
    expect(abW.status).toBe('aborted');
    expect(abB.outcome).toBe('aborted');
    // Match deleted from store + ZERO stats/ratings/jobs recorded!
    expect(store.matches.has(matchId)).toBe(false);
    expect(store.onlineProgression.get(w.u.id)!.totalRecordedGames).toBe(0);
    expect(store.onlineProgression.get(b.u.id)!.totalRecordedGames).toBe(0);
    expect([...store.analysisJobs.values()].filter((j) => j.matchId === matchId)).toHaveLength(0);

    // Also verify disconnect grace expiry with >= 2 plies yields disconnect_timeout (distinct from resignation!)
    const m2 = store.createOnlineMatch({
      mode: 'ranked_online',
      timeCategory: 'bullet',
      timeControlLabel: '1+0',
      initialSeconds: 60,
      incrementSeconds: 0,
      whiteUserId: w.u.id,
      blackUserId: b.u.id,
      requireReadiness: false,
    });
    expect(m2.disconnectGraceSeconds).toBe(10);
    store.applyOnlineMove(m2.id, w.u.id, 'e2e4');
    store.applyOnlineMove(m2.id, b.u.id, 'e7e5');
    m2.disconnectedBlackAtMs = Date.now() - 12_000;
    sockW.emit('match:join', { matchId: m2.id });
    const endDisc = waitForEvent<any>(sockW, 'match:ended', 3500);
    try {
      const eDisc = await endDisc;
      expect(eDisc.outcome).toBe('white_win');
      expect(eDisc.terminationReason).toBe('disconnect_timeout');
    } finally {
      sockW.disconnect();
      sockB.disconnect();
    }
  });

  it('aborts unstarted matches automatically after readiness deadline expires', async () => {
    const w = makeUser('P8DeadW');
    const b = makeUser('P8DeadB');
    const m = store.createOnlineMatch({
      mode: 'casual_online',
      timeCategory: 'blitz',
      timeControlLabel: '3+0',
      initialSeconds: 180,
      incrementSeconds: 0,
      whiteUserId: w.u.id,
      blackUserId: b.u.id,
      requireReadiness: true,
    });
    expect(m.status).toBe('waiting_for_players');
    const url = `http://127.0.0.1:${port}`;
    const sockW = ioClient(url, { auth: { token: w.tok }, transports: ['websocket'] });
    await waitForEvent(sockW, 'connect');
    const abEv = waitForEvent<any>(sockW, 'match:aborted', 3000);
    // Register the socket listener before expiring the deadline so the server
    // tick cannot abort and emit into an empty listener list during handshake.
    m.readinessDeadlineMs = Date.now() - 500;
    const ab = await abEv;
    expect(ab.matchId).toBe(m.id);
    expect(ab.terminationReason).toBe('readiness_timeout');
    expect(store.matches.has(m.id)).toBe(false);
    sockW.disconnect();
  });
});
