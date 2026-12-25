import http from 'node:http';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import request from 'supertest';
import { io as ioClient, type Socket } from 'socket.io-client';
import { Chess } from 'chess.js';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { attachSocketServer } from '../realtime/socketServer.js';
import { signAccessToken } from '../auth/authService.js';
import { adjudicateTimeout, hasPossibleMatingSequence } from '../modules/chess/chessRules.js';

function waitForEvent<T = unknown>(socket: Socket, event: string, timeoutMs = 5000): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`Timed out waiting for '${event}'`)), timeoutMs);
    socket.once(event, (data: T) => {
      clearTimeout(timer);
      resolve(data);
    });
  });
}

describe('Rules parity, castling UCI, and clocks from ply 1', () => {
  let server: http.Server;
  let store: AscendraStore;
  let port: number;
  let jwtSecret: string;

  beforeAll(async () => {
    const cfg = loadConfig();
    jwtSecret = cfg.jwtSecret;
    store = new AscendraStore(cfg);
    const app = createApp(store, cfg);
    server = http.createServer(app);
    attachSocketServer(server, store, cfg);
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()));
    const addr = server.address();
    port = typeof addr === 'object' && addr ? addr.port : 3002;
  });

  afterAll(async () => {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  });

  it('matches FIDE 6.9 timeout mating material parity cases with Flutter', () => {
    const cases: Array<[string, 'w' | 'b', string, string]> = [
      ['8/4k3/8/8/8/8/5q2/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/8/8/5r2/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/8/8/5p2/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/8/5bn1/8/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/8/5nn1/8/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/3b4/3B4/8/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/4P3/4b3/8/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/8/5n2/8/4K3 w - - 0 1', 'w', 'draw', 'timeout_insufficient_material'],
      ['8/4k3/8/8/8/5b2/8/4K3 w - - 0 1', 'w', 'draw', 'timeout_insufficient_material'],
      ['8/4k3/8/8/4b3/3B4/8/4K3 w - - 0 1', 'w', 'draw', 'timeout_insufficient_material'],
    ];

    for (const [fen, flagged, expectedOutcome, expectedReason] of cases) {
      const adj = adjudicateTimeout(fen, flagged);
      expect(adj.outcome, fen).toBe(expectedOutcome);
      expect(adj.terminationReason, fen).toBe(expectedReason);
      expect(hasPossibleMatingSequence(new Chess(fen), flagged === 'w' ? 'b' : 'w'), fen).toBe(
        expectedOutcome !== 'draw',
      );
    }
  });

  it('accepts standard castle UCI e1g1 and rejects king-onto-rook e1h1', async () => {
    const w = store.createUser({ username: 'CastleW', email: 'cw@test.com', password: 'Password123!' });
    const b = store.createUser({ username: 'CastleB', email: 'cb@test.com', password: 'Password123!' });
    const m = store.createOnlineMatch({
      mode: 'casual_online',
      timeCategory: 'blitz',
      timeControlLabel: '3+0',
      initialSeconds: 180,
      incrementSeconds: 0,
      whiteUserId: w.id,
      blackUserId: b.id,
    });
    store.applyOnlineMove(m.id, w.id, 'e2e4');
    store.applyOnlineMove(m.id, b.id, 'e7e5');
    store.applyOnlineMove(m.id, w.id, 'g1f3');
    store.applyOnlineMove(m.id, b.id, 'b8c6');
    store.applyOnlineMove(m.id, w.id, 'f1c4');
    store.applyOnlineMove(m.id, b.id, 'g8f6');

    expect(() => store.applyOnlineMove(m.id, w.id, 'e1h1')).toThrow();
    const res = store.applyOnlineMove(m.id, w.id, 'e1g1');
    expect(res.timeout).toBe(false);
    expect(res.move?.uci).toBe('e1g1');
    expect(res.move?.san).toBe('O-O');
  });

  it('runs server clock and increment from ply 1 and flags expired clock on claim_timeout without waiting for a move', async () => {
    const w = store.createUser({ username: 'ClockW', email: 'clw@test.com', password: 'Password123!' });
    const b = store.createUser({ username: 'ClockB', email: 'clb@test.com', password: 'Password123!' });
    const m = store.createOnlineMatch({
      mode: 'casual_online',
      timeCategory: 'bullet',
      timeControlLabel: '1+2',
      initialSeconds: 60,
      incrementSeconds: 2,
      whiteUserId: w.id,
      blackUserId: b.id,
    });
    // Simulate 1500ms spent on ply 1!
    m.lastMoveAtMs = Date.now() - 1500;
    store.applyOnlineMove(m.id, w.id, 'e2e4');
    // Clock decreased by ~1500ms and increment +2000ms added -> should be > 60000ms!
    expect(m.whiteTimeMs).toBeGreaterThan(60000);
    expect(m.whiteTimeMs).toBeLessThan(61000);

    // Complete ply 2 so timeout is a valid completed game (>= 2 plies per Phase 8 abort rule!)
    store.applyOnlineMove(m.id, b.id, 'e7e5');
    store.applyOnlineMove(m.id, w.id, 'g1f3');

    // Simulate Black running out of time WITHOUT submitting a move
    m.blackTimeMs = 1000;
    m.lastMoveAtMs = Date.now() - 2500;
    const tokW = signAccessToken({ sub: w.id, username: w.username, role: 'player', isGuest: false }, jwtSecret);
    const app = createApp(store, loadConfig());
    const res = await request(app)
      .post(`/api/v1/matches/${m.id}/draw`)
      .set('Authorization', `Bearer ${tokW}`)
      .send({ action: 'claim_timeout' });

    expect(res.status).toBe(200);
    expect(res.body.match.status).toBe('completed');
    expect(res.body.match.outcome).toBe('white_win');
    expect(res.body.match.terminationReason).toBe('timeout');

    // Also test Socket.IO claim_timeout broadcast after >= 2 plies
    const w2 = store.createUser({ username: 'SockCW', email: 'scw@test.com', password: 'Password123!' });
    const b2 = store.createUser({ username: 'SockCB', email: 'scb@test.com', password: 'Password123!' });
    const m2 = store.createOnlineMatch({
      mode: 'casual_online',
      timeCategory: 'bullet',
      timeControlLabel: '1+0',
      initialSeconds: 60,
      incrementSeconds: 0,
      whiteUserId: w2.id,
      blackUserId: b2.id,
    });
    store.applyOnlineMove(m2.id, w2.id, 'e2e4');
    store.applyOnlineMove(m2.id, b2.id, 'e7e5');
    const tokW2 = signAccessToken({ sub: w2.id, username: w2.username, role: 'player', isGuest: false }, jwtSecret);
    const sock = ioClient(`http://127.0.0.1:${port}`, { auth: { token: tokW2 }, transports: ['websocket'] });
    await waitForEvent(sock, 'connect');
    sock.emit('match:join', { matchId: m2.id });
    m2.whiteTimeMs = 1000;
    m2.lastMoveAtMs = Date.now() - 2500;
    const endedP = waitForEvent<{ outcome: string; terminationReason: string }>(sock, 'match:ended');
    sock.emit('match:claim_timeout', { matchId: m2.id });
    const ended = await endedP;
    expect(ended.outcome).toBe('black_win');
    expect(ended.terminationReason).toBe('timeout');
    sock.disconnect();
  });
});
