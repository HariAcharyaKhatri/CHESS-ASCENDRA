import http from 'node:http';
import request from 'supertest';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { io as ioClient, type Socket } from 'socket.io-client';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { attachSocketServer } from '../realtime/socketServer.js';
import { signAccessToken } from '../auth/authService.js';
import {
  ACCURACY_FORMULA_VERSION,
  CLASSIFICATION_FORMULA_VERSION,
  WDL_MODEL_VERSION,
  computeCanonicalPgnHash,
  evaluateReviewAccessPolicy,
} from '../modules/reviews/reviewService.js';

function waitForEvent<T = unknown>(socket: Socket, event: string, timeoutMs = 8000): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`Timeout waiting for ${event}`)), timeoutMs);
    socket.once(event, (d: T) => {
      clearTimeout(timer);
      resolve(d);
    });
  });
}

describe('Master Production Features: AI Population, Dynamic Ratings, Profiles, Review Cache & Ad Policy', () => {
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
    await new Promise<void>((r) => server.listen(0, '127.0.0.1', () => r()));
    const addr = server.address();
    port = typeof addr === 'object' && addr ? addr.port : 3003;
  });

  afterAll(async () => {
    await new Promise<void>((r) => server.close(() => r()));
  });

  it('seeds >= 200 permanent fictional AI identities with zero fabricated matches and separate namespace from human usernames', async () => {
    const res = await request(app).get('/api/v1/ai/opponents?limit=50').expect(200);
    expect(res.body.total).toBeGreaterThanOrEqual(200);
    const sample = res.body.opponents[0];
    expect(sample.totalGames).toBe(0);
    expect(sample.wins).toBe(0);
    expect(sample.losses).toBe(0);
    expect(sample.countryCode).toBeTruthy();

    // Real user can register an available username even if an AI shares the display name!
    const aiName = store.aiIdentities.values().next().value!.displayName.replace(/\s+/g, '');
    const u = store.createUser({ username: aiName.slice(0, 20), email: 'realuser@test.com', password: 'Password123!' });
    expect(u.id).toBeTruthy();

    // Re-seeding is strictly idempotent
    const beforeCount = store.aiIdentities.size;
    store.seedAiPopulation(220);
    expect(store.aiIdentities.size).toBe(beforeCount);
  });

  it('updates dynamic AI ratings + separate human AI practice ratings without touching ranked ratings/counters, and prevents duplicate updates', async () => {
    const human = store.createUser({ username: 'AiTesterOne', email: 'ait1@test.com', password: 'Password123!' });
    const tok = signAccessToken({ sub: human.id, username: human.username, role: 'player', isGuest: false }, jwtSecret);
    const ai = [...store.aiIdentities.values()][0];
    const aiInitialBlitz = ai.ratings.blitz.rating;

    const payload = {
      aiIdentityId: ai.id,
      matchClassification: 'HUMAN_VS_AI_FALLBACK',
      timeCategory: 'blitz',
      timeControlLabel: '3+2',
      initialSeconds: 180,
      incrementSeconds: 2,
      playerColor: 'white',
      uciMoves: ['e2e4', 'e7e5', 'f1c4', 'b8c6', 'd1h5', 'g8f6', 'h5f7'],
      terminationReason: 'checkmate',
      declaredResult: 'win',
      idempotencyKey: 'ai-match-unique-001',
    };

    const res1 = await request(app)
      .post('/api/v1/ai/matches/complete')
      .set('Authorization', `Bearer ${tok}`)
      .send(payload)
      .expect(201);

    expect(res1.body.duplicate).toBe(false);
    // Phase 10 policy: Human AI competitive rating updates; AI opponent rating stays strictly FIXED!
    expect(res1.body.humanAiPracticeRating.rating).toBeGreaterThan(1200);
    expect(res1.body.aiOpponent.rating.rating).toBe(aiInitialBlitz);
    expect(res1.body.aiOpponent.ratingDelta).toBe(0);
    expect(res1.body.aiOpponent.fixedRating).toBe(true);

    // STRICT INVARIANT: Human competitive ranked ratings, games & wins remain UNTOUCHED!
    const summary = store.getUserSummary(human.id);
    expect(summary.ratings.blitz.rating).toBe(1200);
    expect(summary.ratings.blitz.gamesPlayed).toBe(0);
    expect(summary.onlineProgression.verifiedRankedGames).toBe(0);
    expect(summary.onlineProgression.verifiedRankedWins).toBe(0);

    // Duplicate idempotencyKey cannot double-update AI rating!
    const aiRatingAfterFirst = store.aiIdentities.get(ai.id)!.ratings.blitz.rating;
    const res2 = await request(app)
      .post('/api/v1/ai/matches/complete')
      .set('Authorization', `Bearer ${tok}`)
      .send(payload)
      .expect(201);
    expect(res2.body.duplicate).toBe(true);
    expect(store.aiIdentities.get(ai.id)!.ratings.blitz.rating).toBe(aiRatingAfterFirst);

    // Automatic Normal Review job was scheduled even without user opening Game Review!
    const pendingJobs = await request(app)
      .get('/api/v1/reviews/jobs/pending')
      .set('Authorization', `Bearer ${tok}`)
      .expect(200);
    expect(pendingJobs.body.jobs.some((j: { matchId: string; analysisLevel: string }) => j.matchId === res1.body.match.id && j.analysisLevel === 'normal')).toBe(true);

    // AI profile reflects actual recorded match (1 loss)
    const aiProfile = await request(app).get(`/api/v1/ai/opponents/${ai.id}`).expect(200);
    expect(aiProfile.body.totalGames).toBe(1);
    expect(aiProfile.body.losses).toBe(1);
    expect(aiProfile.body.ratingHistory).toHaveLength(1);
  });

  it('supports country catalog, profile editing, privacy guard, and review cache integrity (Full > Normal, hash validation, ads OFF)', async () => {
    const p1 = store.createUser({ username: 'ProfileOne', email: 'pr1@test.com', password: 'Password123!' });
    const p2 = store.createUser({ username: 'ProfileTwo', email: 'pr2@test.com', password: 'Password123!' });
    const tok1 = signAccessToken({ sub: p1.id, username: p1.username, role: 'player', isGuest: false }, jwtSecret);
    const tok2 = signAccessToken({ sub: p2.id, username: p2.username, role: 'player', isGuest: false }, jwtSecret);

    const countries = await request(app).get('/api/v1/countries').expect(200);
    expect(countries.body.countries.some((c: { code: string }) => c.code === 'IN')).toBe(true);

    const upd = await request(app)
      .put('/api/v1/profiles/me')
      .set('Authorization', `Bearer ${tok1}`)
      .send({ countryCode: 'IN', favoriteOpening: 'Sicilian Defense', privacySettings: { showCountry: true, showRecentGames: false, allowChallenges: true } })
      .expect(200);
    expect(upd.body.user.profile.countryCode).toBe('IN');
    expect(upd.body.user.profile.countryFlag).toBe('🇮🇳');

    await request(app).get(`/api/v1/profiles/${p1.id}/matches`).set('Authorization', `Bearer ${tok2}`).expect(403);

    // Complete a 2-move ranked match to test review cache rules
    const match = store.createOnlineMatch({
      mode: 'ranked_online',
      timeCategory: 'blitz',
      timeControlLabel: '3+2',
      initialSeconds: 180,
      incrementSeconds: 2,
      whiteUserId: p1.id,
      blackUserId: p2.id,
    });
    store.applyOnlineMove(match.id, p1.id, 'e2e4');
    store.applyOnlineMove(match.id, p2.id, 'e7e5');
    store.resignOnlineMatch(match.id, p2.id);

    const pgnHash = computeCanonicalPgnHash(match.initialFen, match.moves.map((m) => m.uci));
    const baseReview = {
      pgnHash,
      engineName: 'Stockfish',
      engineVersion: 'light-test',
      accuracyFormulaVersion: ACCURACY_FORMULA_VERSION,
      classificationFormulaVersion: CLASSIFICATION_FORMULA_VERSION,
      wdlModelVersion: WDL_MODEL_VERSION,
      executionEnv: 'android_arm64',
      whiteAccuracy: 94.2,
      blackAccuracy: 91.5,
      positions: [
        { ply: 1, moveNumber: 1, side: 'w', playedUci: 'e2e4', playedSan: 'e4', depth: 12, evalBeforeCp: 20, evalAfterCp: 22, wdl: { white: 55, draw: 35, black: 10 }, classification: 'book' },
        { ply: 2, moveNumber: 1, side: 'b', playedUci: 'e7e5', playedSan: 'e5', depth: 12, evalBeforeCp: 22, evalAfterCp: 20, wdl: { white: 54, draw: 36, black: 10 }, classification: 'book' },
      ],
    };

    // Unauthorized user cannot submit or read match review
    const eve = store.createUser({ username: 'RevEve', email: 'reveve@test.com', password: 'Password123!' });
    const tokEve = signAccessToken({ sub: eve.id, username: eve.username, role: 'player', isGuest: false }, jwtSecret);
    await request(app).get(`/api/v1/matches/${match.id}/review`).set('Authorization', `Bearer ${tokEve}`).expect(403);

    // Wrong PGN hash rejected
    await request(app)
      .post(`/api/v1/matches/${match.id}/review/submit`)
      .set('Authorization', `Bearer ${tok1}`)
      .send({ ...baseReview, pgnHash: '0'.repeat(64), analysisLevel: 'normal' })
      .expect(400);

    // Submit Normal Review (client provenance MUST be tagged unverified!)
    const normRes = await request(app)
      .post(`/api/v1/matches/${match.id}/review/submit`)
      .set('Authorization', `Bearer ${tok1}`)
      .send({ ...baseReview, analysisLevel: 'normal', actualAvgDepth: 12, actualMinDepth: 12, actualMaxDepth: 12 })
      .expect(201);
    expect(normRes.body.review.verificationStatus).toBe('unverified');
    expect(normRes.body.review.provenance).toBe('on_device');

    // Upgrade to Full Review (depth 22)
    await request(app)
      .post(`/api/v1/matches/${match.id}/review/submit`)
      .set('Authorization', `Bearer ${tok1}`)
      .send({ ...baseReview, analysisLevel: 'full', actualAvgDepth: 22, actualMinDepth: 20, actualMaxDepth: 24 })
      .expect(201);

    // Lower-depth Full Review cannot overwrite depth-22 Full Review
    const downgrade = await request(app)
      .post(`/api/v1/matches/${match.id}/review/submit`)
      .set('Authorization', `Bearer ${tok1}`)
      .send({ ...baseReview, analysisLevel: 'full', actualAvgDepth: 14, actualMinDepth: 14, actualMaxDepth: 14 })
      .expect(200);
    expect(downgrade.body.accepted).toBe(false);
    expect(downgrade.body.review.actualAvgDepth).toBe(22);

    // Owner's preferred review returns Full; unverified client reviews are not shared.
    const fetched = await request(app).get(`/api/v1/matches/${match.id}/review`).set('Authorization', `Bearer ${tok1}`).expect(200);
    const opponentView = await request(app).get(`/api/v1/matches/${match.id}/review`).set('Authorization', `Bearer ${tok2}`).expect(200);
    expect(opponentView.body.preferred).toBeNull();
    expect(fetched.body.preferred.analysisLevel).toBe('full');
    expect(fetched.body.normal.analysisLevel).toBe('normal');
    expect(fetched.body.policy.allowed).toBe(true);

    const policy = await request(app).get('/api/v1/reviews/policy').expect(200);
    expect(policy.body.advertisementsEnabled).toBe(false);
    expect(policy.body.reviewAccessMode).toBe('FREE');

    // Isolated policy test: future rewarded-ad unavailable fallback grants free access!
    const fallback = evaluateReviewAccessPolicy({
      level: 'full',
      alreadyEntitled: false,
      adAvailable: false,
      policy: { advertisementsEnabled: true, reviewAccessMode: 'REWARDED_AD', allowFreeReviewWhenAdUnavailable: true },
    });
    expect(fallback.allowed).toBe(true);
    expect(fallback.source).toBe('free_fallback');
  });

  it('offers AI without leaving the human queue; only the exact offered AI may be accepted once', async () => {
    const solo = store.createUser({ username: 'SoloBullet', email: 'solo@test.com', password: 'Password123!' });
    const tok = signAccessToken({ sub: solo.id, username: solo.username, role: 'player', isGuest: false }, jwtSecret);
    const sock = ioClient(`http://127.0.0.1:${port}`, { auth: { token: tok }, transports: ['websocket'] });
    const join = { mode: 'ranked', timeCategory: 'bullet', timeControlLabel: '1+0', initialSeconds: 60, incrementSeconds: 0, humanOnly: false };
    try {
      await waitForEvent(sock, 'connect');
      const queuedP = waitForEvent<{ fallbackAfterSeconds: number }>(sock, 'matchmaking:queued');
      const offerP = waitForEvent<any>(sock, 'matchmaking:fallback_ready', 8000);
      let started = 0;
      sock.on('matchmaking:ai_matched', () => started++);
      sock.emit('matchmaking:join', join);
      expect((await queuedP).fallbackAfterSeconds).toBe(5);
      const offer = await offerP;
      expect(offer.aiOpponent.isAi).toBe(true);
      expect(started).toBe(0);
      const ack = (event: string, payload: any) => new Promise<any>(resolve => sock.emit(event, payload, resolve));
      const wrong = [...store.aiIdentities.keys()].find(id => id !== offer.aiOpponent.id)!;
      const denied = await ack('matchmaking:accept_ai', { offerId: offer.offerId, aiIdentityId: wrong });
      expect(denied.ok).toBe(false);
      expect(started).toBe(0);
      const accept = { offerId: offer.offerId, aiIdentityId: offer.aiOpponent.id };
      const confirmedP = waitForEvent<any>(sock, 'matchmaking:ai_matched');
      expect((await ack('matchmaking:accept_ai', accept)).ok).toBe(true);
      expect(await confirmedP).toEqual(offer);
      expect((await ack('matchmaking:accept_ai', accept)).ok).toBe(false);
      expect(started).toBe(1);
    } finally { sock.disconnect(); }
  }, 12000);

  it('human arrival wins after an AI offer; human-only ticket cannot accept a stale offer', async () => {
    const a = store.createUser({ username: 'OfferRaceA', email: 'racea@test.com', password: 'Password123!' });
    const b = store.createUser({ username: 'OfferRaceB', email: 'raceb@test.com', password: 'Password123!' });
    const makeSocket = (u: typeof a) => ioClient(`http://127.0.0.1:${port}`, { auth: { token: signAccessToken({ sub: u.id, username: u.username, role: 'player', isGuest: false }, jwtSecret) }, transports: ['websocket'] });
    const first = makeSocket(a), second = makeSocket(b);
    const join = { mode: 'casual', timeCategory: 'bullet', timeControlLabel: '1+1', initialSeconds: 60, incrementSeconds: 1, humanOnly: false };
    try {
      await Promise.all([waitForEvent(first, 'connect'), waitForEvent(second, 'connect')]);
      const offerP = waitForEvent<any>(first, 'matchmaking:fallback_ready', 8000);
      first.emit('matchmaking:join', join);
      const offer = await offerP;
      const matchP = waitForEvent<any>(first, 'matchmaking:matched');
      const secondMatchP = waitForEvent<any>(second, 'matchmaking:matched');
      second.emit('matchmaking:join', { ...join, humanOnly: true });
      const [match, secondMatch] = await Promise.all([matchP, secondMatchP]);
      expect(match.matchId).toBe(secondMatch.matchId);
      expect(match.incrementSeconds).toBe(1);
      const accepted = await new Promise<any>(resolve => first.emit('matchmaking:accept_ai', { offerId: offer.offerId, aiIdentityId: offer.aiOpponent.id }, resolve));
      expect(accepted.ok).toBe(false);
    } finally { first.disconnect(); second.disconnect(); }
  }, 12000);

});
