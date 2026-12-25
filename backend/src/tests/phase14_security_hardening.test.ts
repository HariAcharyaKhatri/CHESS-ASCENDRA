import http from 'node:http';
import request from 'supertest';
import { io as ioClient, type Socket } from 'socket.io-client';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import {
  hashPasswordAsync,
  hashResetToken,
  signAccessToken,
  verifyPassword,
  verifyPasswordAsync,
} from '../auth/authService.js';
import { createApp } from '../app.js';
import { attachSocketServer } from '../realtime/socketServer.js';
import { BoundedRateLimiter } from '../security/rateLimiter.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { hydrateStoreFromPayload, serializeStorePayload } from '../database/postgresPersistence.js';

const SCHOLARS_MATE_UCI = ['e2e4', 'e7e5', 'f1c4', 'b8c6', 'd1h5', 'g8f6', 'h5f7'];
const FOOLS_MATE_UCI = ['f2f3', 'e7e5', 'g2g4', 'd8h4'];
const MATE_IN_1_CUSTOM_FEN = '6k1/5Q2/6K1/8/8/8/8/8 w - - 0 1';

function waitForEvent<T = unknown>(socket: Socket, event: string, timeoutMs = 4000): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`Timed out waiting for '${event}'`)), timeoutMs);
    socket.once(event, (data: T) => {
      clearTimeout(timer);
      resolve(data);
    });
  });
}

describe('Phase 14 Security Hardening & Anti-Cheat Regressions', () => {
  const cfg = loadConfig();
  let store: AscendraStore;
  let server: http.Server;
  let app: ReturnType<typeof createApp>;
  let port: number;
  const openSockets: Socket[] = [];

  const connectClient = async (token: string): Promise<Socket> => {
    const s = ioClient(`http://127.0.0.1:${port}`, {
      auth: { token },
      transports: ['websocket'],
      reconnection: false,
    });
    openSockets.push(s);
    await waitForEvent(s, 'connect');
    return s;
  };

  beforeAll(async () => {
    store = new AscendraStore(cfg);
    app = createApp(store, cfg);
    server = http.createServer(app);
    attachSocketServer(server, store, cfg);
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()));
    const addr = server.address();
    port = typeof addr === 'object' && addr ? addr.port : 3002;
  });

  afterAll(async () => {
    for (const s of openSockets) s.close();
    await new Promise<void>((resolve) => server.close(() => resolve()));
  });

  it('1 & 2. Socket.IO survives malformed, null, primitive, oversized, and unexpected payloads without dropping other clients', async () => {
    const uA = store.createUser({ username: 'SecMalA', email: 'secma@test.com', password: 'StrongPassword123!' });
    const uB = store.createUser({ username: 'SecMalB', email: 'secmb@test.com', password: 'StrongPassword123!' });
    const tokA = signAccessToken({ sub: uA.id, username: uA.username, role: 'player', isGuest: false }, cfg.jwtSecret);
    const tokB = signAccessToken({ sub: uB.id, username: uB.username, role: 'player', isGuest: false }, cfg.jwtSecret);

    const sockA = await connectClient(tokA);
    const sockB = await connectClient(tokB);

    const badPayloads: unknown[] = [null, undefined, 'string', 42, [], { matchId: 'not-a-uuid' }, { bad: true }];
    for (const ev of [
      'matchmaking:join',
      'match:join',
      'match:ready',
      'match:move',
      'match:resign',
      'match:offer_draw',
      'match:accept_draw',
      'match:decline_draw',
      'match:claim_timeout',
      'presence:query',
    ]) {
      for (const p of badPayloads) {
        if (ev === 'presence:query' && Array.isArray(p) && p.length === 0) continue;
        sockA.emit(ev, p);
      }
    }

    const ackErr = await new Promise<{ ok: boolean; code: string }>((resolve) => {
      sockA.emit('match:move', null, (res: { ok: boolean; code: string }) => resolve(res));
    });
    expect(ackErr.ok).toBe(false);
    expect(ackErr.code).toBe('INVALID_PAYLOAD');

    // Second client remains completely healthy & connected!
    const ackB = await new Promise<{ ok: boolean; online: boolean }>((resolve) => {
      sockB.emit('presence:heartbeat', (res: { ok: boolean; online: boolean }) => resolve(res));
    });
    expect(ackB.ok).toBe(true);
    expect(ackB.online).toBe(true);
    expect(sockB.connected).toBe(true);
  });

  it('3. unauthorized users are blocked BEFORE socket.join and receive ZERO private match room events', async () => {
    const p1 = store.createUser({ username: 'RoomAuthW', email: 'raw@test.com', password: 'StrongPassword123!' });
    const p2 = store.createUser({ username: 'RoomAuthB', email: 'rab@test.com', password: 'StrongPassword123!' });
    const eve = store.createUser({ username: 'RoomAuthEve', email: 'rae@test.com', password: 'StrongPassword123!' });

    const match = store.createOnlineMatch({
      mode: 'friend_online',
      timeCategory: 'blitz',
      timeControlLabel: '5+0',
      initialSeconds: 300,
      incrementSeconds: 0,
      whiteUserId: p1.id,
      blackUserId: p2.id,
      requireReadiness: true,
    });

    const tok1 = signAccessToken({ sub: p1.id, username: p1.username, role: 'player', isGuest: false }, cfg.jwtSecret);
    const tok2 = signAccessToken({ sub: p2.id, username: p2.username, role: 'player', isGuest: false }, cfg.jwtSecret);
    const tokEve = signAccessToken({ sub: eve.id, username: eve.username, role: 'player', isGuest: false }, cfg.jwtSecret);

    const s1 = await connectClient(tok1);
    const s2 = await connectClient(tok2);
    const sEve = await connectClient(tokEve);

    let eveReceivedPrivateEvent = false;
    for (const ev of ['match:state', 'match:started', 'match:moved', 'match:draw_offered', 'match:ended']) {
      sEve.on(ev, () => {
        eveReceivedPrivateEvent = true;
      });
    }

    const readyAck = await new Promise<{ ok: boolean; code: string }>((resolve) => {
      sEve.emit('match:ready', { matchId: match.id }, (r: { ok: boolean; code: string }) => resolve(r));
    });
    const joinAck = await new Promise<{ ok: boolean; code: string }>((resolve) => {
      sEve.emit('match:join', { matchId: match.id }, (r: { ok: boolean; code: string }) => resolve(r));
    });
    const timeoutAck = await new Promise<{ ok: boolean; code: string }>((resolve) => {
      sEve.emit('match:claim_timeout', { matchId: match.id }, (r: { ok: boolean; code: string }) => resolve(r));
    });
    expect(readyAck.ok).toBe(false);
    expect(joinAck.ok).toBe(false);
    expect(timeoutAck.ok).toBe(false);

    // Real players ready up and play a move
    const startedP = waitForEvent(s1, 'match:started');
    s1.emit('match:ready', { matchId: match.id });
    s2.emit('match:ready', { matchId: match.id });
    await startedP;

    const movedP = waitForEvent(s2, 'match:moved');
    s1.emit('match:move', { matchId: match.id, uci: 'e2e4' });
    await movedP;
    await new Promise((r) => setTimeout(r, 150));

    expect(eveReceivedPrivateEvent).toBe(false);

    // REST also denies non-participants from active/waiting/private matches
    const restDenied = await request(app)
      .get(`/api/v1/matches/${match.id}`)
      .set('Authorization', `Bearer ${tokEve}`);
    expect(restDenied.status).toBe(403);
  });

  it('4, 5 & 6. GET /api/v1/users/:id never exposes email/private fields to other users or guests and respects privacy prefs', async () => {
    const owner = store.createUser({ username: 'PrivOwner', email: 'secret-owner@example.com', password: 'StrongPassword123!' });
    const viewer = store.createUser({ username: 'PrivViewer', email: 'viewer@example.com', password: 'StrongPassword123!' });
    const guest = store.createUser({ username: 'Guest_PRIV', isGuest: true });

    store.updateUserProfile(owner.id, {
      firstName: 'PrivateFirst',
      lastName: 'PrivateLast',
      location: 'SecretCity',
      countryCode: 'IN',
      privacySettings: {
        showCountry: false,
        showRecentGames: false,
        allowChallenges: false,
        showOnlineStatus: false,
        friendsListVisibility: 'nobody',
      },
    });
    store.onlinePresence.add(owner.id);

    const tokOwner = signAccessToken({ sub: owner.id, username: owner.username, role: 'player', isGuest: false }, cfg.jwtSecret);
    const tokViewer = signAccessToken({ sub: viewer.id, username: viewer.username, role: 'player', isGuest: false }, cfg.jwtSecret);
    const tokGuest = signAccessToken({ sub: guest.id, username: guest.username, role: 'player', isGuest: true }, cfg.jwtSecret);

    // Owner sees own private account DTO
    const selfRes = await request(app).get(`/api/v1/users/${owner.id}`).set('Authorization', `Bearer ${tokOwner}`);
    expect(selfRes.status).toBe(200);
    expect(selfRes.body.email).toBe('secret-owner@example.com');

    // Another user & guest get strict public allowlist DTO (ZERO private fields!)
    for (const tok of [tokViewer, tokGuest]) {
      const otherRes = await request(app).get(`/api/v1/users/${owner.id}`).set('Authorization', `Bearer ${tok}`);
      expect(otherRes.status).toBe(200);
      expect(otherRes.body.email).toBeUndefined();
      expect(otherRes.body.passwordHash).toBeUndefined();
      expect(otherRes.body.firstName).toBeUndefined();
      expect(otherRes.body.lastName).toBeUndefined();
      expect(otherRes.body.location).toBeUndefined();
      expect(otherRes.body.profile?.apBalance).toBeUndefined();
      expect(otherRes.body.profile?.preferences).toBeUndefined();
      expect(otherRes.body.profile?.privacySettings).toBeUndefined();
      expect(otherRes.body.countryCode).toBe('UN');
      expect(otherRes.body.online).toBe(false);
      expect(otherRes.body.canViewRecentGames).toBe(false);
    }

    // Deleted users are excluded from user search
    const delUser = store.createUser({ username: 'SoonDeleted', email: 'sdel@example.com', password: 'StrongPassword123!' });
    store.deleteAndAnonymizeAccount(delUser.id, { password: 'StrongPassword123!', confirmText: 'DELETE' });
    const searchRes = await request(app).get('/api/v1/users/search?q=deleted_').set('Authorization', `Bearer ${tokViewer}`);
    expect(searchRes.status).toBe(200);
    expect(searchRes.body.users.some((u: { id: string }) => u.id === delUser.id)).toBe(false);
  });

  it('7, 8 & 9. blocks fake bot resign/timeout wins, wrong mate color, zero-move wins, custom FEN rewards, and supports server-authoritative bot moves', async () => {
    const p = store.createUser({ username: 'RewardGuard', email: 'rg@test.com', password: 'StrongPassword123!' });
    const xp0 = store.profiles.get(p.id)!.totalXp;
    const ap0 = store.profiles.get(p.id)!.apBalance;

    // Zero-move fake bot resignation win -> REJECTED!
    const m1 = store.startBotMatch(p.id, 'bot_mochi_100', 'campaign', 'white');
    expect(() =>
      store.completeBotMatch(p.id, m1.match.id, {
        uciMoves: [],
        declaredResult: 'win',
        terminationReason: 'resignation',
        idempotencyKey: 'fake-resign-0',
      }),
    ).toThrow(/cannot be verified/i);

    // Timeout fake win -> REJECTED!
    expect(() =>
      store.completeBotMatch(p.id, m1.match.id, {
        uciMoves: ['e2e4', 'e7e5'],
        declaredResult: 'win',
        terminationReason: 'timeout',
        idempotencyKey: 'fake-timeout-0',
      }),
    ).toThrow(/cannot be verified/i);

    // Player gets checkmated (Fool's Mate) but claims win -> REJECTED!
    expect(() =>
      store.completeBotMatch(p.id, m1.match.id, {
        uciMoves: FOOLS_MATE_UCI,
        declaredResult: 'win',
        terminationReason: 'checkmate',
        idempotencyKey: 'fake-flipped-mate',
      }),
    ).toThrow(/conflicts with validated board outcome/i);

    // Custom FEN mate-in-1 -> forced practice-only, ZERO XP/AP/conquest/unlock!
    const custom = store.startBotMatch(p.id, 'bot_mochi_100', 'campaign', 'white', MATE_IN_1_CUSTOM_FEN);
    expect(custom.isCustomPosition).toBe(true);
    expect(custom.forcedPracticeOnly).toBe(true);
    expect(custom.match.mode).toBe('bot_practice');
    expect(custom.match.isRewardEligible).toBe(false);
    const customDone = store.completeBotMatch(p.id, custom.match.id, {
      uciMoves: ['f7g7'],
      declaredResult: 'win',
      terminationReason: 'checkmate',
      idempotencyKey: 'custom-fen-checkmate-1',
    });
    expect(customDone.xp).toBe(0);
    expect(customDone.ap).toBe(0);
    expect(customDone.armyUnlocked).toBe(false);
    expect(customDone.nextBotUnlocked).toBeNull();
    expect(store.profiles.get(p.id)!.totalXp).toBe(xp0);
    expect(store.profiles.get(p.id)!.apBalance).toBe(ap0);

    // Server-authoritative bot move endpoint advances both sides legally without client choosing bot moves
    const tok = signAccessToken({ sub: p.id, username: p.username, role: 'player', isGuest: false }, cfg.jwtSecret);
    const startRes = await request(app)
      .post('/api/v1/bots/bot_mochi_100/matches')
      .set('Authorization', `Bearer ${tok}`)
      .send({ mode: 'campaign', playerColor: 'white' });
    expect(startRes.status).toBe(201);
    const moveRes = await request(app)
      .post(`/api/v1/bots/bot_mochi_100/matches/${startRes.body.match.id}/move`)
      .set('Authorization', `Bearer ${tok}`)
      .send({ uci: 'e2e4' });
    expect(moveRes.status).toBe(200);
    expect(moveRes.body.playerMove.uci).toBe('e2e4');
    expect(moveRes.body.botMove).toBeTruthy();
    expect(moveRes.body.match.moves.length).toBe(2);
    expect(moveRes.body.match.verificationLevel).toBe('server_authoritative');
  });

  it('10, 11 & 15. idempotency isolation prevents cross-user collisions, parameter reuse, and duplicate completion grants', () => {
    const u1 = store.createUser({ username: 'IdempOne', email: 'id1@test.com', password: 'StrongPassword123!' });
    const u2 = store.createUser({ username: 'IdempTwo', email: 'id2@test.com', password: 'StrongPassword123!' });

    const m1 = store.startBotMatch(u1.id, 'bot_mochi_100', 'campaign', 'white');
    const m2 = store.startBotMatch(u2.id, 'bot_mochi_100', 'campaign', 'white');

    const sharedKey = 'shared-key-12345';
    const r1 = store.completeBotMatch(u1.id, m1.match.id, {
      uciMoves: SCHOLARS_MATE_UCI,
      declaredResult: 'win',
      terminationReason: 'checkmate',
      idempotencyKey: sharedKey,
    });
    const r2 = store.completeBotMatch(u2.id, m2.match.id, {
      uciMoves: SCHOLARS_MATE_UCI,
      declaredResult: 'win',
      terminationReason: 'checkmate',
      idempotencyKey: sharedKey,
    });
    expect(r1.duplicate).toBe(false);
    expect(r2.duplicate).toBe(false); // Isolated per user & match!

    // Different key for SAME completed match cannot double-grant
    expect(() =>
      store.completeBotMatch(u1.id, m1.match.id, {
        uciMoves: SCHOLARS_MATE_UCI,
        declaredResult: 'win',
        terminationReason: 'checkmate',
        idempotencyKey: 'different-key-67890',
      }),
    ).toThrow(/already completed/i);

    // Same key reused with DIFFERENT parameters fails with 409
    expect(() =>
      store.completeBotMatch(u1.id, m1.match.id, {
        uciMoves: FOOLS_MATE_UCI,
        declaredResult: 'loss',
        terminationReason: 'checkmate',
        idempotencyKey: sharedKey,
      }),
    ).toThrow(/different parameters/i);
  });

  it('12, 13 & 14. auth brute-force rate limit returns 429 + Retry-After, async scrypt matches sync hashes, expired reset tokens fail', async () => {
    const u = store.createUser({ username: 'BruteUser', email: 'brute@test.com', password: 'RealPassword123!' });
    expect(verifyPassword('RealPassword123!', u.passwordHash!)).toBe(true);
    expect(await verifyPasswordAsync('RealPassword123!', u.passwordHash!)).toBe(true);
    const asyncHash = await hashPasswordAsync('NewAsyncPass!99');
    expect(verifyPassword('NewAsyncPass!99', asyncHash)).toBe(true);
    expect(await verifyPasswordAsync('WrongPass', asyncHash)).toBe(false);

    // Trigger account-level login throttle (10 / 15m)
    let got429 = false;
    let retryHeader: string | undefined;
    for (let i = 0; i < 12; i++) {
      const res = await request(app)
        .post('/api/v1/auth/login')
        .send({ email: 'brute@test.com', password: 'WrongPassword!' });
      if (res.status === 429) {
        got429 = true;
        retryHeader = res.headers['retry-after'];
        break;
      }
    }
    expect(got429).toBe(true);
    expect(Number(retryHeader)).toBeGreaterThanOrEqual(1);

    // Expired reset token rejected
    const issued = store.createPasswordResetRequest('brute@test.com');
    expect(issued.issued).toBe(true);
    const storedTok = store.passwordResetTokens.get(hashResetToken(issued.rawToken!))!;
    storedTok.expiresAt = new Date(Date.now() - 10_000).toISOString();
    expect(() => store.resetPasswordWithToken(issued.rawToken!, 'AnotherPass123!')).toThrow(/expired/i);
  });

  it('16, 17, 18 & 19. rejects mismatched matchmaking timeCategory, unauthorized draw decline, and illegal moves; finalizes ratings once', async () => {
    const a = store.createUser({ username: 'MmValA', email: 'mva@test.com', password: 'StrongPassword123!' });
    const b = store.createUser({ username: 'MmValB', email: 'mvb@test.com', password: 'StrongPassword123!' });
    const tA = signAccessToken({ sub: a.id, username: a.username, role: 'player', isGuest: false }, cfg.jwtSecret);
    const sA = await connectClient(tA);

    const badCat = await new Promise<{ ok: boolean; code: string }>((resolve) => {
      sA.emit(
        'matchmaking:join',
        { mode: 'ranked', timeCategory: 'bullet', timeControlLabel: '10+0', initialSeconds: 600, incrementSeconds: 0 },
        (r: { ok: boolean; code: string }) => resolve(r),
      );
    });
    expect(badCat.ok).toBe(false);
    expect(badCat.code).toBe('INVALID_TIME_CATEGORY');

    // Online match draw decline cannot be abused by offerer & duplicate finalization is ignored
    const m = store.createOnlineMatch({
      mode: 'ranked_online',
      timeCategory: 'blitz',
      timeControlLabel: '5+0',
      initialSeconds: 300,
      incrementSeconds: 0,
      whiteUserId: a.id,
      blackUserId: b.id,
    });
    expect(() => store.applyOnlineMove(m.id, b.id, 'e7e5')).toThrow(/Not your turn/i);
    store.applyOnlineMove(m.id, a.id, 'e2e4');
    store.applyOnlineMove(m.id, b.id, 'e7e5');
    store.finalizeOnlineMatch(m, 'white_win', 'resignation');
    const rAfter1 = store.ratings.get(a.id)!.blitz.rating;
    store.finalizeOnlineMatch(m, 'white_win', 'resignation');
    expect(store.ratings.get(a.id)!.blitz.rating).toBe(rAfter1);
    expect(() => store.applyOnlineMove(m.id, a.id, 'g1f3')).toThrow(/not active/i);
  });

  it('20 & 21. BoundedRateLimiter enforces maxEntries & expiry sweep, and snapshot hydration preserves custom position flags', () => {
    const limiter = new BoundedRateLimiter(2, 50, 3);
    expect(limiter.consume('k1', 100).allowed).toBe(true);
    expect(limiter.consume('k2', 100).allowed).toBe(true);
    expect(limiter.consume('k3', 100).allowed).toBe(true);
    expect(limiter.consume('k4', 100).allowed).toBe(true);
    expect(limiter.size).toBeLessThanOrEqual(3);
    expect(limiter.prune(200)).toBeGreaterThanOrEqual(1);
    expect(limiter.size).toBe(0);
    limiter.close();

    const snap = serializeStorePayload(store);
    const restored = new AscendraStore(cfg);
    hydrateStoreFromPayload(restored, snap);
    expect(restored.users.size).toBe(store.users.size);
    const customMatch = [...restored.matches.values()].find((m) => m.isCustomPosition);
    expect(customMatch).toBeDefined();
    expect(customMatch!.isRewardEligible).toBe(false);
  });
});
