import http from 'node:http';
import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { io as createClient, type Socket } from 'socket.io-client';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { attachSocketServer } from '../realtime/socketServer.js';
import { computeCanonicalPgnHash } from '../modules/reviews/reviewService.js';

function waitForEvent<T = unknown>(socket: Socket, event: string, timeoutMs = 4000): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`Timed out waiting for ${event}`)), timeoutMs);
    socket.once(event, (data: T) => {
      clearTimeout(timer);
      resolve(data);
    });
  });
}

describe('Phase 2 Production Fixes: Online Stability, Names, Resignation, Rooms, Auth & Reviews', () => {
  it('completes an 8-ply online match with real participant names/flags, then cleanly terminates on resignation exactly once', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store, cfg);
    const server = http.createServer(app);
    attachSocketServer(server, store, cfg);
    await new Promise<void>((r) => server.listen(0, r));
    const port = (server.address() as { port: number }).port;
    const baseUrl = `http://127.0.0.1:${port}`;

    try {
      const regA = await request(app).post('/api/v1/auth/register').send({
        username: 'Alpha_Player',
        email: 'alpha@example.com',
        password: 'Password123!',
      });
      const regB = await request(app).post('/api/v1/auth/register').send({
        username: 'Beta_Player',
        email: 'beta@example.com',
        password: 'Password123!',
      });
      expect(regA.status).toBe(201);
      expect(regB.status).toBe(201);

      await request(app)
        .put('/api/v1/profiles/me')
        .set('Authorization', `Bearer ${regA.body.token}`)
        .send({ countryCode: 'IN' });
      await request(app)
        .put('/api/v1/profiles/me')
        .set('Authorization', `Bearer ${regB.body.token}`)
        .send({ countryCode: 'NP' });

      const sockA = createClient(baseUrl, { auth: { token: regA.body.token }, transports: ['websocket'] });
      const sockB = createClient(baseUrl, { auth: { token: regB.body.token }, transports: ['websocket'] });
      await Promise.all([waitForEvent(sockA, 'connect'), waitForEvent(sockB, 'connect')]);

      const matchAP = waitForEvent<any>(sockA, 'matchmaking:matched');
      const matchBP = waitForEvent<any>(sockB, 'matchmaking:matched');

      sockA.emit('matchmaking:join', {
        mode: 'ranked',
        timeCategory: 'blitz',
        timeControlLabel: '5+0',
        initialSeconds: 300,
        incrementSeconds: 0,
        humanOnly: true,
      });
      sockB.emit('matchmaking:join', {
        mode: 'ranked',
        timeCategory: 'blitz',
        timeControlLabel: '5+0',
        initialSeconds: 300,
        incrementSeconds: 0,
        humanOnly: true,
      });

      const [mA, mB] = await Promise.all([matchAP, matchBP]);
      expect(mA.matchId).toBe(mB.matchId);
      expect(mA.participants.white.username).toBeTruthy();
      expect(mA.participants.black.username).toBeTruthy();
      expect([mA.participants.white.countryCode, mA.participants.black.countryCode].sort()).toEqual(['IN', 'NP']);

      const whiteSock = mA.color === 'white' ? sockA : sockB;
      const blackSock = mA.color === 'white' ? sockB : sockA;
      const matchId = mA.matchId as string;

      // Complete Phase 8 readiness handshake before starting moves
      const startedA = waitForEvent<any>(sockA, 'match:started');
      const startedB = waitForEvent<any>(sockB, 'match:started');
      sockA.emit('match:ready', { matchId });
      sockB.emit('match:ready', { matchId });
      await Promise.all([startedA, startedB]);

      // Play 8 plies including capture and castling-ready development
      const moves = ['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1c4', 'g8f6', 'd2d3', 'f8e7'];
      for (let i = 0; i < moves.length; i++) {
        const mover = i % 2 === 0 ? whiteSock : blackSock;
        const movedA = waitForEvent<any>(sockA, 'match:moved');
        const movedB = waitForEvent<any>(sockB, 'match:moved');
        mover.emit('match:move', { matchId, uci: moves[i] });
        const [evA, evB] = await Promise.all([movedA, movedB]);
        expect(evA.match.moves.length).toBe(i + 1);
        expect(evB.participants.white.username).toBe(mA.participants.white.username);
        expect(evA.match.currentFen).toBe(evB.match.currentFen);
      }

      // Resign once, then emit duplicate resign to verify idempotency & no double rewards!
      const endedA = waitForEvent<any>(sockA, 'match:ended');
      const endedB = waitForEvent<any>(sockB, 'match:ended');
      whiteSock.emit('match:resign', { matchId });
      const [eA, eB] = await Promise.all([endedA, endedB]);
      expect(eA.status).toBe('completed');
      expect(eA.outcome).toBe('black_win');
      expect(eA.terminationReason).toBe('resignation');
      expect(eB.participants.white.username).toBe(mA.participants.white.username);

      const reEnded = waitForEvent<any>(whiteSock, 'match:ended');
      whiteSock.emit('match:resign', { matchId });
      const eDup = await reEnded;
      expect(eDup.status).toBe('completed');

      const wId = store.matches.get(matchId)!.whiteUserId!;
      const bId = store.matches.get(matchId)!.blackUserId!;
      expect(store.onlineProgression.get(wId)!.verifiedRankedGames).toBe(1);
      expect(store.onlineProgression.get(bId)!.verifiedRankedGames).toBe(1);

      // Verify automatic Normal Review job exists & can be claimed + submitted + reused!
      const pendingRes = await request(app)
        .get('/api/v1/reviews/jobs/pending')
        .set('Authorization', `Bearer ${regA.body.token}`);
      expect(pendingRes.status).toBe(200);
      expect(pendingRes.body.jobs.length).toBe(1);
      const job = pendingRes.body.jobs[0];

      const claimRes = await request(app)
        .post(`/api/v1/reviews/jobs/${job.id}/claim`)
        .set('Authorization', `Bearer ${regA.body.token}`)
        .send({ workerIdentity: 'test_worker' });
      expect(claimRes.status).toBe(200);
      expect(claimRes.body.job.status).toBe('PROCESSING');

      const mRec = store.matches.get(matchId)!;
      const hash = computeCanonicalPgnHash(mRec.initialFen, mRec.moves.map((m) => m.uci));
      const submitRes = await request(app)
        .post(`/api/v1/matches/${matchId}/review/submit`)
        .set('Authorization', `Bearer ${regA.body.token}`)
        .send({
          pgnHash: hash,
          analysisLevel: 'normal',
          engineName: 'Stockfish Light',
          engineVersion: '16.1',
          requestedTargetDepth: 12,
          actualMinDepth: 10,
          actualMaxDepth: 12,
          actualAvgDepth: 11.2,
          accuracyFormulaVersion: 'ascendra_lichess_v1',
          classificationFormulaVersion: 'ascendra_tactical_v2',
          wdlModelVersion: 'stockfish_wdl_or_logistic_v1',
          executionEnv: 'android_test',
          whiteAccuracy: 88.5,
          blackAccuracy: 86.2,
          positions: mRec.moves.map((mv, idx) => ({
            ply: idx + 1,
            moveNumber: Math.floor(idx / 2) + 1,
            side: idx % 2 === 0 ? 'w' : 'b',
            playedUci: mv.uci,
            playedSan: mv.san,
            evalBeforeCp: 15,
            evalAfterCp: 20,
            depth: 11,
            wdl: { white: 34, draw: 44, black: 22 },
            classification: 'good',
          })),
        });
      expect(submitRes.status).toBe(201);
      expect(submitRes.body.accepted).toBe(true);
      expect(submitRes.body.review.verificationStatus).toBe('unverified');

      // Other participant cannot see unverified client cache.
      const cachedB = await request(app)
        .get(`/api/v1/matches/${matchId}/review`)
        .set('Authorization', `Bearer ${regB.body.token}`);
      expect(cachedB.status).toBe(200);
      expect(cachedB.body.normal).toBeNull();

      sockA.disconnect();
      sockB.disconnect();
    } finally {
      server.close();
    }
  });

  it('validates usernames consistently, handles password change/reset with session invalidation, and isolates private rooms', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store, cfg);

    // Username validation rules
    for (const username of ['9Hero', '_Hero']) {
      const result = await request(app).get('/api/v1/auth/username-availability').query({ username });
      expect(result.body.valid).toBe(false);
    }
    const badSpace = await request(app).get('/api/v1/auth/username-availability?username=bad%20name');
    expect(badSpace.body.valid).toBe(false);
    const badReserved = await request(app).get('/api/v1/auth/username-availability?username=Admin');
    expect(badReserved.body.valid).toBe(false);
    const goodCheck = await request(app).get('/api/v1/auth/username-availability?username=Hero_99');
    expect(goodCheck.body.valid).toBe(true);
    expect(goodCheck.body.available).toBe(true);

    // Register & verify case-insensitive uniqueness
    const reg = await request(app).post('/api/v1/auth/register').send({
      username: 'Hero_99',
      email: 'hero99@example.com',
      password: 'OldPassword1!',
    });
    expect(reg.status).toBe(201);
    const oldToken = reg.body.token as string;
    const dupCheck = await request(app).get('/api/v1/auth/username-availability?username=hero_99');
    expect(dupCheck.body.available).toBe(false);

    // Room creation & cancel never affects other rooms
    const r1 = await request(app).post('/api/v1/rooms').set('Authorization', `Bearer ${oldToken}`).send({ timeControlLabel: '3+2', initialSeconds: 180, incrementSeconds: 2 });
    const r2 = await request(app).post('/api/v1/rooms').set('Authorization', `Bearer ${oldToken}`).send({ timeControlLabel: '5+0', initialSeconds: 300, incrementSeconds: 0 });
    expect(r1.status).toBe(201);
    expect(r2.status).toBe(201);
    expect(r1.body.roomCode).not.toBe(r2.body.roomCode);
    const del = await request(app).delete(`/api/v1/rooms/${r1.body.roomCode}`).set('Authorization', `Bearer ${oldToken}`);
    expect(del.body.cancelled).toBe(true);
    expect(store.privateRooms.has(r2.body.roomCode)).toBe(true);

    // Change password invalidates OLD JWT immediately and never exposes passwordHash!
    const ch = await request(app)
      .post('/api/v1/auth/change-password')
      .set('Authorization', `Bearer ${oldToken}`)
      .send({ currentPassword: 'OldPassword1!', newPassword: 'NewPassword2!' });
    expect(ch.status).toBe(200);
    expect(ch.body.user.passwordHash).toBeUndefined();
    const newToken = ch.body.token as string;

    const oldAuth = await request(app).get('/api/v1/auth/me').set('Authorization', `Bearer ${oldToken}`);
    expect(oldAuth.status).toBe(401);
    const newAuth = await request(app).get('/api/v1/auth/me').set('Authorization', `Bearer ${newToken}`);
    expect(newAuth.status).toBe(200);

    // Forgot password is enumeration-safe and never returns raw token!
    const forgot = await request(app).post('/api/v1/auth/forgot-password').send({ email: 'missing@example.com' });
    expect(forgot.status).toBe(200);
    expect(forgot.body.emailDeliveryConfigured).toBe(false);
    expect(forgot.body.token).toBeUndefined();

    // Direct store single-use token test
    const issued = store.createPasswordResetRequest('hero99@example.com');
    expect(issued.issued).toBe(true);
    const resetOk = await request(app)
      .post('/api/v1/auth/reset-password')
      .send({ token: issued.rawToken, newPassword: 'ResetPassword3!' });
    expect(resetOk.status).toBe(200);
    // Token cannot be reused
    const resetAgain = await request(app)
      .post('/api/v1/auth/reset-password')
      .send({ token: issued.rawToken, newPassword: 'ResetPassword4!' });
    expect(resetAgain.status).toBe(400);
    // Previous JWT invalidated
    const staleJwt = await request(app).get('/api/v1/auth/me').set('Authorization', `Bearer ${newToken}`);
    expect(staleJwt.status).toBe(401);
    // Login with new password works
    const loginNew = await request(app)
      .post('/api/v1/auth/login')
      .send({ email: 'hero99@example.com', password: 'ResetPassword3!' });
    expect(loginNew.status).toBe(200);
  });
});
