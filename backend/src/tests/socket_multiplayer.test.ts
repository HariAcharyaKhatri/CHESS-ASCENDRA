import http from 'node:http';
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

describe('Real Two-Client Socket.IO Multiplayer End-to-End', () => {
  let server: http.Server;
  let store: AscendraStore;
  let port: number;
  let jwtSecret: string;
  let persistHook: (() => Promise<void>) | undefined;

  beforeAll(async () => {
    const cfg = loadConfig();
    jwtSecret = cfg.jwtSecret;
    store = new AscendraStore(cfg);
    const app = createApp(store, cfg);
    server = http.createServer(app);
    attachSocketServer(server, store, cfg, {ensurePersisted: () => persistHook?.() ?? Promise.resolve()});
    await new Promise<void>((resolve) => {
      server.listen(0, '127.0.0.1', () => resolve());
    });
    const addr = server.address();
    port = typeof addr === 'object' && addr ? addr.port : 3001;
  });

  afterAll(async () => {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  });

  it('pairs two independent clients, syncs real-time moves & clocks, handles reconnect, adjudicates checkmate, updates Glicko-2 ratings & verified rewards', async () => {
    const pA = store.createUser({ username: 'SocketAlice', email: 'sa@test.com', password: 'Password123!' });
    const pB = store.createUser({ username: 'SocketBob', email: 'sb@test.com', password: 'Password123!' });

    const tokA = signAccessToken({ sub: pA.id, username: pA.username, role: 'player', isGuest: false }, jwtSecret);
    const tokB = signAccessToken({ sub: pB.id, username: pB.username, role: 'player', isGuest: false }, jwtSecret);

    const url = `http://127.0.0.1:${port}`;
    const sockA = ioClient(url, { auth: { token: tokA }, transports: ['websocket'] });
    const sockB = ioClient(url, { auth: { token: tokB }, transports: ['websocket'] });

    await Promise.all([waitForEvent(sockA, 'connect'), waitForEvent(sockB, 'connect')]);

    let releaseSave!:()=>void, enteredSave!:()=>void;
    const saveBegun = new Promise<void>(r=>enteredSave=r);
    persistHook = ()=>new Promise<void>(r=>{releaseSave=r;enteredSave();});
    let matchedEarly = false;
    sockA.once('matchmaking:matched',()=>{matchedEarly=true;});
    // Queue both clients for 3+2 Blitz Ranked matchmaking
    const matchedAP = waitForEvent<{ matchId: string; color: string }>(sockA, 'matchmaking:matched');
    const matchedBP = waitForEvent<{ matchId: string; color: string }>(sockB, 'matchmaking:matched');

    sockA.emit('matchmaking:join', {
      mode: 'ranked',
      timeCategory: 'blitz',
      timeControlLabel: '3+2',
      initialSeconds: 180,
      incrementSeconds: 2,
    });
    sockB.emit('matchmaking:join', {
      mode: 'ranked',
      timeCategory: 'blitz',
      timeControlLabel: '3+2',
      initialSeconds: 180,
      incrementSeconds: 2,
    });

    await saveBegun;
    const prepared = store.getActiveCompetitiveMatchForUser(pA.id)!;
    expect(store.pendingOnlineCreations.has(prepared.id)).toBe(true);
    expect(matchedEarly).toBe(false);
    expect(()=>store.markMatchPlayerReady(prepared.id,pA.id)).toThrow(/still being prepared/);
    prepared.readinessDeadlineMs=Date.now()-1;
    persistHook=undefined;
    releaseSave();
    const [matchA, matchB] = await Promise.all([matchedAP, matchedBP]);
    expect(matchA.matchId).toBe(matchB.matchId);
    expect(matchA.color).not.toBe(matchB.color);
    expect(prepared.readinessDeadlineMs).toBeGreaterThan(Date.now()+14_000);

    const whiteSock = matchA.color === 'white' ? sockA : sockB;
    const blackSock = matchA.color === 'white' ? sockB : sockA;
    const whiteUser = matchA.color === 'white' ? pA : pB;
    const blackUser = matchA.color === 'white' ? pB : pA;
    const matchId = matchA.matchId;

    // Complete Phase 8 readiness handshake before starting moves
    const startedW = waitForEvent<{ status: string }>(whiteSock, 'match:started');
    const startedB = waitForEvent<{ status: string }>(blackSock, 'match:started');
    whiteSock.emit('match:ready', { matchId });
    blackSock.emit('match:ready', { matchId });
    await Promise.all([startedW, startedB]);

    // Play real-time Scholar's Mate setup
    const moved1 = waitForEvent<{ match: { currentFen: string; moves: unknown[] } }>(blackSock, 'match:moved');
    whiteSock.emit('match:move', { matchId, uci: 'e2e4' });
    const m1 = await moved1;
    expect(m1.match.moves.length).toBe(1);

    // Test out-of-turn rejection via Socket.IO
    const errPromise = waitForEvent<{ message: string }>(whiteSock, 'error');
    whiteSock.emit('match:move', { matchId, uci: 'd2d4' });
    const err = await errPromise;
    expect(err.message).toMatch(/turn/i);

    // Continue moves
    for (const [sock, uci] of [
      [blackSock, 'e7e5'],
      [whiteSock, 'f1c4'],
      [blackSock, 'b8c6'],
      [whiteSock, 'd1h5'],
    ] as Array<[Socket, string]>) {
      const waitMoved = waitForEvent(sock === whiteSock ? blackSock : whiteSock, 'match:moved');
      sock.emit('match:move', { matchId, uci });
      await waitMoved;
    }

    // Test real disconnect + reconnect + state resync for Black client!
    const blackTok = matchA.color === 'white' ? tokB : tokA;
    const beforeDisconnectRevision = store.matches.get(matchId)?.revision ?? 0;
    const disconnectedP = waitForEvent<{revision:number; serverTimestampMs:number; deadlineMs:number; graceSeconds:number; plyCount:number}>(whiteSock,'match:opponent_disconnected');
    blackSock.disconnect();
    const disconnected = await disconnectedP;
    expect(disconnected.revision).toBeGreaterThan(beforeDisconnectRevision);
    expect(disconnected.deadlineMs - disconnected.serverTimestampMs).toBe(disconnected.graceSeconds * 1000);
    expect(disconnected.plyCount).toBe(5);
    const reconnectedP = waitForEvent<{revision:number; serverTimestampMs:number}>(whiteSock,'match:opponent_reconnected');
    const blackReconn = ioClient(url, { auth: { token: blackTok }, transports: ['websocket'] });
    await waitForEvent(blackReconn, 'connect');
    const reconnected = await reconnectedP;
    expect(reconnected.revision).toBeGreaterThan(disconnected.revision);
    expect(reconnected.serverTimestampMs).toBeGreaterThanOrEqual(disconnected.serverTimestampMs);
    const statePromise = waitForEvent<{ currentFen: string; moves: unknown[]; whiteTimeMs: number; blackTimeMs: number }>(blackReconn, 'match:state');
    blackReconn.emit('match:join', { matchId });
    const resynced = await statePromise;
    expect(resynced.moves.length).toBe(5);
    expect(resynced.whiteTimeMs).toBeGreaterThan(0);
    expect(resynced.blackTimeMs).toBeGreaterThan(0);

    // Resume & complete Scholar's Mate
    const moved6 = waitForEvent(whiteSock, 'match:moved');
    blackReconn.emit('match:move', { matchId, uci: 'g8f6' });
    await moved6;

    const endedPromise = waitForEvent<{ outcome: string; terminationReason: string; xpAwardedWhite: number; apAwardedWhite: number; ratingDeltaWhite: number }>(blackReconn, 'match:ended');
    whiteSock.emit('match:move', { matchId, uci: 'h5f7' });
    const ended = await endedPromise;

    expect(ended.outcome).toBe('white_win');
    expect(ended.terminationReason).toBe('checkmate');
    expect(ended.xpAwardedWhite).toBeGreaterThan(0);
    expect(ended.apAwardedWhite).toBeGreaterThan(0);
    expect(ended.ratingDeltaWhite).toBeGreaterThan(0);

    // Check authoritative Glicko-2 rating + verified ranked counters + Relic progress!
    const whiteSummary = store.getUserSummary(whiteUser.id);
    const blackSummary = store.getUserSummary(blackUser.id);
    expect(whiteSummary.ratings.blitz.rating).toBeGreaterThan(1200);
    expect(blackSummary.ratings.blitz.rating).toBeLessThan(1200);
    expect(whiteSummary.onlineProgression.verifiedRankedGames).toBe(1);
    expect(whiteSummary.onlineProgression.verifiedRankedWins).toBe(1);
    expect(blackSummary.onlineProgression.verifiedRankedGames).toBe(1);
    expect(blackSummary.onlineProgression.losses).toBe(1);

    whiteSock.disconnect();
    blackReconn.disconnect();
  });
});
