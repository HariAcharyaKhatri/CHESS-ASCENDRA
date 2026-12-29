import http from 'node:http';
import request from 'supertest';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { signAccessToken } from '../auth/authService.js';
import { createApp } from '../app.js';
import { BotEnginePool } from '../modules/chess/botEnginePool.js';
import { evaluateWhiteCp, selectBotMoveDetailed } from '../modules/chess/botEngine.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { Chess } from 'chess.js';
import { hydrateStoreFromPayload, serializeStorePayload } from '../database/postgresPersistence.js';

const SCHOLARS_MATE_UCI = ['e2e4', 'e7e5', 'f1c4', 'b8c6', 'd1h5', 'g8f6', 'h5f7'];
const MATE_IN_1_CUSTOM_FEN = '6k1/5Q2/6K1/8/8/8/8/8 w - - 0 1';

describe('Phase 15 Server-Authoritative Campaign, Anti-Cheat & Reward Integrity', () => {
  const cfg = loadConfig();
  let store: AscendraStore;
  let app: ReturnType<typeof createApp>;
  let server: http.Server;
  let pool: BotEnginePool;

  const makeToken = (u: ReturnType<AscendraStore['createUser']>) =>
    signAccessToken({ sub: u.id, username: u.username, role: 'player', isGuest: false }, cfg.jwtSecret);

  beforeAll(async () => {
    store = new AscendraStore(cfg);
    pool = new BotEnginePool({ maxWorkers: 2, maxQueue: 8, forceInProcess: true });
    app = createApp(store, cfg, { botEnginePool: pool });
    server = http.createServer(app);
    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()));
  });

  afterAll(async () => {
    await pool.close();
    await new Promise<void>((resolve) => server.close(() => resolve()));
  });

  it('1 & 2. client cannot submit bot moves, override verificationLevel, or fabricate victory', async () => {
    const u = store.createUser({ username: 'AuthBotA', email: 'aba@test.com', password: 'StrongPassword123!' });
    const tok = makeToken(u);

    const startRes = await request(app)
      .post('/api/v1/bots/bot_mochi_100/matches')
      .set('Authorization', `Bearer ${tok}`)
      .send({ mode: 'campaign', playerColor: 'white', verificationLevel: 'server_authoritative' });
    expect(startRes.status).toBe(201);
    const matchId = startRes.body.match.id as string;
    expect(startRes.body.verificationLevel).toBe('server_authoritative');

    // Sending extra botMove/result/verificationLevel fields is strictly ignored; server drives bot!
    const mvRes = await request(app)
      .post(`/api/v1/bots/bot_mochi_100/matches/${matchId}/move`)
      .set('Authorization', `Bearer ${tok}`)
      .send({
        uci: 'e2e4',
        expectedPly: 0,
        idempotencyKey: 'mv-0-ignore-extra',
        botMove: 'f7f6',
        declaredResult: 'win',
        verificationLevel: 'server_authoritative',
      });
    expect(mvRes.status).toBe(200);
    expect(mvRes.body.playerMove.uci).toBe('e2e4');
    expect(mvRes.body.botMove).toBeTruthy();
    expect(mvRes.body.completion).toBeNull();
    expect(mvRes.body.match.status).toBe('active');
    expect(mvRes.body.match.verificationLevel).toBe('server_authoritative');

    // Calling /complete on an in-progress server-authoritative match MUST be rejected!
    const fakeComplete = await request(app)
      .post(`/api/v1/bots/bot_mochi_100/matches/${matchId}/complete`)
      .set('Authorization', `Bearer ${tok}`)
      .send({
        uciMoves: SCHOLARS_MATE_UCI,
        declaredResult: 'win',
        terminationReason: 'checkmate',
        idempotencyKey: 'fake-complete-override',
      });
    expect(fakeComplete.status).toBe(409);
    expect(fakeComplete.body.code).toBe('SERVER_AUTHORITATIVE_MATCH_IN_PROGRESS');
  });

  it('3 & 4. unverified client replay and custom FEN grant ZERO trusted XP, AP, conquest wins, or unlocks', async () => {
    const u = store.createUser({ username: 'ZeroReplay', email: 'zr@test.com', password: 'StrongPassword123!' });
    const tok = makeToken(u);

    // Client replay of Scholar's Mate without server moves -> ZERO rewards!
    const m1 = await request(app)
      .post('/api/v1/bots/bot_mochi_100/matches')
      .set('Authorization', `Bearer ${tok}`)
      .send({ mode: 'campaign', playerColor: 'white' });
    const rep = await request(app)
      .post(`/api/v1/bots/bot_mochi_100/matches/${m1.body.match.id}/complete`)
      .set('Authorization', `Bearer ${tok}`)
      .send({
        uciMoves: SCHOLARS_MATE_UCI,
        declaredResult: 'win',
        terminationReason: 'checkmate',
        idempotencyKey: 'unverified-scholars-mate',
      });
    expect(rep.status).toBe(200);
    expect(rep.body.unverifiedReplayBlocked).toBe(true);
    expect(rep.body.verificationLevel).toBe('client_replay_unverified');
    expect(rep.body.xp).toBe(0);
    expect(rep.body.ap).toBe(0);
    expect(rep.body.armyUnlocked).toBe(false);
    expect(rep.body.nextBotUnlocked).toBeNull();
    expect(store.profiles.get(u.id)!.totalXp).toBe(0);
    expect(store.profiles.get(u.id)!.apBalance).toBe(0);
    expect(store.botProgress.get(u.id)!.get('bot_mochi_100')!.conquestWins).toBe(0);
    expect(store.botProgress.get(u.id)!.get('bot_gobbo_400')!.unlocked).toBe(false);

    // Custom FEN mate-in-1 -> custom_position_practice, forced practice, ZERO rewards even via /move!
    const customStart = await request(app)
      .post('/api/v1/bots/bot_mochi_100/matches')
      .set('Authorization', `Bearer ${tok}`)
      .send({ mode: 'campaign', playerColor: 'white', initialFen: MATE_IN_1_CUSTOM_FEN });
    expect(customStart.status).toBe(201);
    expect(customStart.body.verificationLevel).toBe('custom_position_practice');
    expect(customStart.body.forcedPracticeOnly).toBe(true);
    expect(customStart.body.match.isRewardEligible).toBe(false);

    const customMate = await request(app)
      .post(`/api/v1/bots/bot_mochi_100/matches/${customStart.body.match.id}/move`)
      .set('Authorization', `Bearer ${tok}`)
      .send({ uci: 'f7g7', expectedPly: 0, idempotencyKey: 'custom-mate-mv' });
    expect(customMate.status).toBe(200);
    expect(customMate.body.completion.isPracticeOnly).toBe(true);
    expect(customMate.body.completion.xp).toBe(0);
    expect(customMate.body.completion.ap).toBe(0);
    expect(customMate.body.completion.armyUnlocked).toBe(false);
    expect(store.profiles.get(u.id)!.totalXp).toBe(0);
  });

  it('5, 6, 7 & 8. enforces ownership, botId parity, ply sequence, illegal rejection, and idempotent retries without regenerating bot move', async () => {
    const u1 = store.createUser({ username: 'SeqOwner', email: 'sqo@test.com', password: 'StrongPassword123!' });
    const u2 = store.createUser({ username: 'SeqIntruder', email: 'sqi@test.com', password: 'StrongPassword123!' });
    const t1 = makeToken(u1);
    const t2 = makeToken(u2);

    const started = await request(app)
      .post('/api/v1/bots/bot_mochi_100/matches')
      .set('Authorization', `Bearer ${t1}`)
      .send({ mode: 'campaign', playerColor: 'white' });
    const matchId = started.body.match.id as string;

    // Unauthorized user blocked from read, move, resign
    expect(
      (await request(app).get(`/api/v1/bots/bot_mochi_100/matches/${matchId}`).set('Authorization', `Bearer ${t2}`)).status,
    ).toBe(403);
    expect(
      (await request(app).post(`/api/v1/bots/bot_mochi_100/matches/${matchId}/move`).set('Authorization', `Bearer ${t2}`).send({ uci: 'e2e4', expectedPly: 0 })).status,
    ).toBe(403);
    expect(
      (await request(app).post(`/api/v1/bots/bot_mochi_100/matches/${matchId}/resign`).set('Authorization', `Bearer ${t2}`)).status,
    ).toBe(403);

    // Mismatched botId route rejected
    expect(
      (await request(app).post(`/api/v1/bots/bot_gobbo_400/matches/${matchId}/move`).set('Authorization', `Bearer ${t1}`).send({ uci: 'e2e4', expectedPly: 0 })).status,
    ).toBe(400);

    // Illegal move rejected without advancing ply
    const badMv = await request(app)
      .post(`/api/v1/bots/bot_mochi_100/matches/${matchId}/move`)
      .set('Authorization', `Bearer ${t1}`)
      .send({ uci: 'e2e5', expectedPly: 0 });
    expect(badMv.status).toBe(400);

    // Stale expectedPly rejected
    const stale = await request(app)
      .post(`/api/v1/bots/bot_mochi_100/matches/${matchId}/move`)
      .set('Authorization', `Bearer ${t1}`)
      .send({ uci: 'e2e4', expectedPly: 2 });
    expect(stale.status).toBe(409);
    expect(stale.body.code).toBe('STALE_PLY');

    // Valid move with idempotencyKey
    const first = await request(app)
      .post(`/api/v1/bots/bot_mochi_100/matches/${matchId}/move`)
      .set('Authorization', `Bearer ${t1}`)
      .send({ uci: 'e2e4', expectedPly: 0, idempotencyKey: 'idemp-ply0-abc' });
    expect(first.status).toBe(200);
    expect(first.body.duplicate).toBe(false);
    const botUci1 = first.body.botMove.uci;

    // Retrying exact same idempotencyKey returns EXACT original bot reply (never regenerates!)
    const retry = await request(app)
      .post(`/api/v1/bots/bot_mochi_100/matches/${matchId}/move`)
      .set('Authorization', `Bearer ${t1}`)
      .send({ uci: 'e2e4', expectedPly: 0, idempotencyKey: 'idemp-ply0-abc' });
    expect(retry.status).toBe(200);
    expect(retry.body.duplicate).toBe(true);
    expect(retry.body.botMove.uci).toBe(botUci1);
    expect(store.matches.get(matchId)!.moves.length).toBe(2);

    // Reusing same key with different UCI -> 409 IDEMPOTENCY_KEY_REUSE
    const reuse = await request(app)
      .post(`/api/v1/bots/bot_mochi_100/matches/${matchId}/move`)
      .set('Authorization', `Bearer ${t1}`)
      .send({ uci: 'd2d4', expectedPly: 0, idempotencyKey: 'idemp-ply0-abc' });
    expect(reuse.status).toBe(409);
    expect(reuse.body.code).toBe('IDEMPOTENCY_KEY_REUSE');
  });

  it('9, 10, 11 & 14. concurrent move safety, active match cap, resign loss rewards, final king 3-win rule, and idle expiration', async () => {
    const u = store.createUser({ username: 'CapPlayer', email: 'cap@test.com', password: 'StrongPassword123!' });
    const t = makeToken(u);

    const s1 = await request(app).post('/api/v1/bots/bot_mochi_100/matches').set('Authorization', `Bearer ${t}`).send({ mode: 'campaign' });
    const s2 = await request(app).post('/api/v1/bots/bot_mochi_100/matches').set('Authorization', `Bearer ${t}`).send({ mode: 'practice' });
    const s3 = await request(app).post('/api/v1/bots/bot_mochi_100/matches').set('Authorization', `Bearer ${t}`).send({ mode: 'practice' });
    expect(s1.status).toBe(201);
    expect(s2.status).toBe(201);
    expect(s3.status).toBe(201);

    // 4th active bot match blocked until resumed or resigned
    const s4 = await request(app).post('/api/v1/bots/bot_mochi_100/matches').set('Authorization', `Bearer ${t}`).send({ mode: 'practice' });
    expect(s4.status).toBe(409);
    expect(s4.body.code).toBe('TOO_MANY_ACTIVE_BOT_MATCHES');

    // Active matches endpoint lists 3
    const activeList = await request(app).get('/api/v1/bots/matches/active').set('Authorization', `Bearer ${t}`);
    expect(activeList.status).toBe(200);
    expect(activeList.body.matches).toHaveLength(3);

    // Concurrent move calls on same match: at most one commits ply 0->2
    const [c1, c2] = await Promise.all([
      request(app).post(`/api/v1/bots/bot_mochi_100/matches/${s1.body.match.id}/move`).set('Authorization', `Bearer ${t}`).send({ uci: 'e2e4', expectedPly: 0, idempotencyKey: 'conc-a' }),
      request(app).post(`/api/v1/bots/bot_mochi_100/matches/${s1.body.match.id}/move`).set('Authorization', `Bearer ${t}`).send({ uci: 'd2d4', expectedPly: 0, idempotencyKey: 'conc-b' }),
    ]);
    const okCount = [c1, c2].filter((r) => r.status === 200).length;
    const conflictCount = [c1, c2].filter((r) => r.status === 409).length;
    expect(okCount).toBe(1);
    expect(conflictCount).toBe(1);
    expect(store.matches.get(s1.body.match.id)!.moves.length).toBe(2);

    // Resigning a campaign match records a loss with ONLY configured loss reward (zero unlocks / conquest wins!)
    const resignRes = await request(app)
      .post(`/api/v1/bots/bot_mochi_100/matches/${s1.body.match.id}/resign`)
      .set('Authorization', `Bearer ${t}`);
    expect(resignRes.status).toBe(200);
    expect(resignRes.body.completion.armyUnlocked).toBe(false);
    expect(resignRes.body.completion.nextBotUnlocked).toBeNull();
    expect(store.botProgress.get(u.id)!.get('bot_mochi_100')!.lossCount).toBe(1);
    expect(store.botProgress.get(u.id)!.get('bot_mochi_100')!.conquestWins).toBe(0);
    expect(resignRes.body.completion.ap).toBe(0);

    // Idle expiration aborts old active matches safely
    store.matches.get(s2.body.match.id)!.lastMoveAtMs = Date.now() - AscendraStore.BOT_MATCH_IDLE_EXPIRY_MS - 10_000;
    expect(store.expireIdleBotMatches()).toBe(1);
    expect(store.matches.get(s2.body.match.id)!.terminationReason).toBe('idle_expired');
    expect(store.matches.get(s2.body.match.id)!.status).toBe('aborted');

    // Final King Aetherion requires strictly 3 server-authoritative wins
    store.onlineProgression.get(u.id)!.verifiedRankedGames = 3000;
    store.botProgress.get(u.id)!.get('bot_aetherion_3200')!.unlocked = true;
    for (let i = 1; i <= 3; i++) {
      const m = store.startBotMatch(u.id, 'bot_aetherion_3200', 'campaign', 'white', undefined, { skipOpeningMove: true });
      const seq: Array<[string, { uci: string; san: string } | null]> = [
        ['e2e4', { uci: 'e7e5', san: 'e5' }],
        ['f1c4', { uci: 'b8c6', san: 'Nc6' }],
        ['d1h5', { uci: 'g8f6', san: 'Nf6' }],
        ['h5f7', null],
      ];
      let out: Record<string, unknown> = {};
      for (const [pu, br] of seq) {
        const p = store.prepareBotCampaignMove(u.id, 'bot_aetherion_3200', m.match.id, pu, { expectedPly: m.match.moves.length });
        if (p.duplicate) throw new Error('unexpected dup');
        out = store.commitBotCampaignMove(u.id, p, br);
      }
      const comp = out.completion as { armyUnlocked: boolean; verificationLevel: string };
      expect(comp.verificationLevel).toBe('server_authoritative');
      expect(comp.armyUnlocked).toBe(i === 3);
    }
  });

  it('12 & 13. restart snapshot hydration preserves authoritative moves and idempotency without re-generating bot reply', async () => {
    const u = store.createUser({ username: 'RestartBot', email: 'rstb@test.com', password: 'StrongPassword123!' });
    const s = store.startBotMatch(u.id, 'bot_mochi_100', 'campaign', 'white', undefined, { skipOpeningMove: true });
    const prep = store.prepareBotCampaignMove(u.id, 'bot_mochi_100', s.match.id, 'e2e4', {
      expectedPly: 0,
      idempotencyKey: 'persist-key-001',
    });
    if (prep.duplicate) throw new Error('unexpected dup');
    const orig = store.commitBotCampaignMove(u.id, prep, { uci: 'e7e5', san: 'e5' });
    const second = store.prepareBotCampaignMove(u.id, 'bot_mochi_100', s.match.id, 'g1f3', {
      expectedPly: 2, idempotencyKey: 'persist-key-002',
    });
    if (second.duplicate) throw new Error('unexpected dup');
    store.commitBotCampaignMove(u.id, second, { uci: 'b8c6', san: 'Nc6' });
    const liveRetry = store.prepareBotCampaignMove(u.id, 'bot_mochi_100', s.match.id, 'e2e4',
      { expectedPly: 0, idempotencyKey: 'persist-key-001' });
    expect(liveRetry.duplicate).toBe(true);
    if (!liveRetry.duplicate) throw new Error('expected duplicate');
    expect(liveRetry.cachedResponse.ply).toBe(4);
    expect(liveRetry.cachedResponse.receiptPly).toBe(2);
    expect((liveRetry.cachedResponse.match as { moves: unknown[] }).moves).toHaveLength(4);
    expect([...store.botMoveIdempotency.values()][0].responseJson).not.toHaveProperty('match');
    const snap = JSON.parse(JSON.stringify(serializeStorePayload(store)));

    const restored = new AscendraStore(cfg);
    hydrateStoreFromPayload(restored, snap);
    const retry = restored.prepareBotCampaignMove(u.id, 'bot_mochi_100', s.match.id, 'e2e4', {
      expectedPly: 0,
      idempotencyKey: 'persist-key-001',
    });
    expect(retry.duplicate).toBe(true);
    if (retry.duplicate) {
      expect((retry.cachedResponse.botMove as { uci: string }).uci).toBe((orig.botMove as { uci: string }).uci);
    }
    if (!retry.duplicate) throw new Error('expected duplicate');
    expect(retry.cachedResponse.ply).toBe(4);
    expect(retry.cachedResponse.receiptPly).toBe(2);
    expect((retry.cachedResponse.match as { moves: unknown[] }).moves).toHaveLength(4);
    expect(restored.matches.get(s.match.id)!.moves.length).toBe(4);
  });

  it('15 & 16. AI fallback never touches veteran counters; human online match keeps human_online_authoritative; engine telemetry bounded', async () => {
    const u = store.createUser({ username: 'VetIso', email: 'veti@test.com', password: 'StrongPassword123!' });
    const opp = store.createUser({ username: 'VetOpp', email: 'veto@test.com', password: 'StrongPassword123!' });
    const ai = [...store.aiIdentities.values()][0];

    store.completeAiFallbackMatch(u.id, {
      aiIdentityId: ai.id,
      matchClassification: 'HUMAN_VS_AI_FALLBACK',
      timeCategory: 'blitz',
      timeControlLabel: '5+0',
      initialSeconds: 300,
      incrementSeconds: 0,
      playerColor: 'white',
      uciMoves: SCHOLARS_MATE_UCI,
      terminationReason: 'checkmate',
      declaredResult: 'win',
      idempotencyKey: 'ai-vet-iso-1',
    });
    expect(store.onlineProgression.get(u.id)!.verifiedRankedGames).toBe(0);
    expect(store.onlineProgression.get(u.id)!.verifiedRankedWins).toBe(0);
    expect(store.profiles.get(u.id)!.totalXp).toBe(0);

    const online = store.createOnlineMatch({
      mode: 'ranked_online',
      timeCategory: 'blitz',
      timeControlLabel: '5+0',
      initialSeconds: 300,
      incrementSeconds: 0,
      whiteUserId: u.id,
      blackUserId: opp.id,
    });
    expect(online.verificationLevel).toBe('human_online_authoritative');
    store.applyOnlineMove(online.id, u.id, 'e2e4');
    store.applyOnlineMove(online.id, opp.id, 'e7e5');
    store.finalizeOnlineMatch(online, 'white_win', 'resignation');
    expect(store.onlineProgression.get(u.id)!.verifiedRankedGames).toBe(1);

    // Engine book + alpha-beta + quiescence + eval bounds
    const bookMove = selectBotMoveDetailed('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1', 2000, { disableRandomness: true });
    expect(bookMove?.source).toBe('opening_book');
    const tacFen = '6k1/5Q2/6K1/8/8/8/8/8 w - - 0 1';
    const tacMove = selectBotMoveDetailed(tacFen, 2800, { disableRandomness: true });
    expect(tacMove).toBeTruthy();
    const tacCheck = new Chess(tacFen);
    tacCheck.move({ from: tacMove!.uci.slice(0, 2), to: tacMove!.uci.slice(2, 4) });
    expect(tacCheck.isCheckmate()).toBe(true);
    expect(tacMove?.ttEntries ?? 0).toBeLessThanOrEqual(16_384);
    expect(Math.abs(evaluateWhiteCp('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1', 60))).toBeLessThan(200);
  });

  it('backpressure rejects excess queued searches cleanly with 503 ENGINE_BUSY', async () => {
    const tinyPool = new BotEnginePool({ maxWorkers: 1, maxQueue: 1, forceInProcess: true });
    const fen = 'r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R w KQkq - 2 3';
    const results = await Promise.allSettled([
      tinyPool.selectMove(fen, 3200),
      tinyPool.selectMove(fen, 3200),
      tinyPool.selectMove(fen, 3200),
      tinyPool.selectMove(fen, 3200),
    ]);
    await tinyPool.close();
    const busyCount = results.filter(
      (r) => r.status === 'rejected' && (r.reason as { code?: string })?.code === 'ENGINE_BUSY',
    ).length;
    expect(busyCount).toBeGreaterThanOrEqual(1);
  });
});
