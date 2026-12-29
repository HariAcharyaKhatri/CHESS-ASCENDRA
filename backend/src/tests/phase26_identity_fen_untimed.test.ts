import crypto from 'node:crypto';
import request from 'supertest';
import { describe, expect, it, vi } from 'vitest';
import { createApp } from '../app.js';
import { signAccessToken } from '../auth/authService.js';
import { loadConfig } from '../config/index.js';
import { isStandardStartFen, STANDARD_START_FEN } from '../modules/chess/chessRules.js';
import { AscendraStore } from '../store/inMemoryStore.js';

describe('Phase 26 identifier allocation', () => {
  it('retries player-code collisions and fails without adding a duplicate when random allocation is exhausted', () => {
    const store = new AscendraStore(loadConfig());
    const first = store.createUser({ username: 'CodeFirst' });
    first.playerCode = 'ASC-AAAAAA';
    let calls = 0;
    const random = vi.spyOn(crypto, 'randomInt').mockImplementation((() => calls++ < 6 ? 0 : 1) as typeof crypto.randomInt);
    try {
      const second = store.createUser({ username: 'CodeSecond' });
      expect(second.playerCode).toBe('ASC-BBBBBB');
      expect(first.playerCode).toBe('ASC-AAAAAA');
      random.mockImplementation((() => 0) as typeof crypto.randomInt);
      const size = store.users.size;
      expect(() => store.createUser({ username: 'CodeThird' })).toThrow('Could not allocate a unique code');
      expect(store.users.size).toBe(size);
    } finally {
      random.mockRestore();
    }
  });

  it('retries private room collisions without overwriting the original host, even when exhausted', () => {
    const store = new AscendraStore(loadConfig());
    const first = store.createUser({ username: 'RoomFirst' });
    const second = store.createUser({ username: 'RoomSecond' });
    let calls = 0;
    const random = vi.spyOn(crypto, 'randomInt').mockImplementation((() => calls++ < 12 ? 0 : 1) as typeof crypto.randomInt);
    try {
      const room1 = store.createPrivateRoom(first.id, '5+0', 300, 0);
      const room2 = store.createPrivateRoom(second.id, '5+0', 300, 0);
      expect(room1.roomCode).toBe('AAAAAA');
      expect(room2.roomCode).toBe('BBBBBB');
      expect(store.privateRooms.get(room1.roomCode)?.hostUserId).toBe(first.id);
      random.mockImplementation((() => 0) as typeof crypto.randomInt);
      const size = store.privateRooms.size;
      expect(() => store.createPrivateRoom(second.id, '5+0', 300, 0)).toThrow('Could not allocate a unique code');
      expect(store.privateRooms.size).toBe(size);
      expect(store.privateRooms.get(room1.roomCode)?.hostUserId).toBe(first.id);
    } finally {
      random.mockRestore();
    }
  });
});

describe('Phase 26 complete standard start eligibility', () => {
  it('requires both move counters, keeps altered start practice-only, and preserves normal campaign', () => {
    const store = new AscendraStore(loadConfig());
    const player = store.createUser({ username: 'CounterPlayer' });
    const bot = store.config.registry.bots[0].id;
    expect(isStandardStartFen(STANDARD_START_FEN)).toBe(true);
    const normal = store.startBotMatch(player.id, bot, 'campaign', 'white', STANDARD_START_FEN);
    expect(normal.match.mode).toBe('bot_campaign');
    for (const counters of ['149 1', '0 12']) {
      const fen = STANDARD_START_FEN.replace(/0 1$/, counters);
      expect(isStandardStartFen(fen)).toBe(false);
      const start = store.startBotMatch(player.id, bot, 'campaign', 'white', fen);
      expect(start.match).toMatchObject({ mode: 'bot_practice', isCustomPosition: true, isRewardEligible: false });
      expect(start.forcedPracticeOnly).toBe(true);
    }
  });
});

describe('Phase 26 untimed practice archive', () => {
  it('records untimed without a fabricated clock and rejects invalid untimed combinations; retains legacy timed replay', async () => {
    const config = loadConfig();
    const store = new AscendraStore(config);
    const human = store.createUser({ username: 'UntimedPlayer' });
    const ai = [...store.aiIdentities.values()][0];
    const app = createApp(store, config);
    const token = 'Bearer ' + signAccessToken({ sub: human.id, username: human.username, role: human.role, isGuest: false }, config.jwtSecret);
    const body = {
      aiIdentityId: ai.id, matchClassification: 'HUMAN_VS_AI_PRACTICE', timeCategory: 'untimed',
      timeControlLabel: 'untimed', initialSeconds: 0, incrementSeconds: 0, playerColor: 'white',
      uciMoves: ['e2e4','e7e5','d1h5','b8c6','f1c4','g8f6','h5f7'],
      terminationReason: 'checkmate', declaredResult: 'win', idempotencyKey: 'untimed-practice-fixture',
    };
    const post = (patch: Record<string, unknown> = {}) => request(app).post('/api/v1/ai/matches/complete').set('Authorization', token).send({ ...body, ...patch });
    await post({ matchClassification: 'HUMAN_VS_AI_FALLBACK' }).expect(400);
    await post({ initialSeconds: 600 }).expect(400);
    await post({ incrementSeconds: 1 }).expect(400);
    await post({ timeCategory: 'rapid' }).expect(400);
    const archived = await post().expect(201);
    expect(archived.body.match).toMatchObject({ timeCategory: 'untimed', timeControlLabel: 'untimed', initialSeconds: 0, incrementSeconds: 0, mode: 'bot_practice', ratingScope: 'unrated', isRewardEligible: false, xpAwardedWhite: 0, apAwardedWhite: 0 });
    expect(archived.body.humanAiPracticeRating).toBeNull();
    expect(archived.body.match.pgn).toContain('[TimeControl "-"]');
    expect((await post().expect(201)).body.duplicate).toBe(true);
    const timed = await post({ timeCategory: 'rapid', timeControlLabel: '10+0', initialSeconds: 600, idempotencyKey: 'timed-practice-fixture' }).expect(201);
    expect(timed.body.match).toMatchObject({ timeCategory: 'rapid', timeControlLabel: '10+0', initialSeconds: 600, ratingScope: 'unrated' });
    expect(timed.body.match.pgn).toContain('[TimeControl "600+0"]');
  });
});
