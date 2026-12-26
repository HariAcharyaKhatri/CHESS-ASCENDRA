import request from 'supertest';
import { describe, it, expect, vi } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { PostgresPersistence, hydrateStoreFromPayload, serializeStorePayload, overlayRecoveredActiveMoves, rebaseRecoveredOnlineClocks } from '../database/postgresPersistence.js';
import { createRecoveryEmailSender } from '../modules/auth/recoveryEmail.js';

const cfg = loadConfig();
const newStore = () => new AscendraStore(cfg);
const botId = 'bot_mochi_100';
const params = { mode: 'casual_online' as const, timeCategory: 'blitz' as const, timeControlLabel: '3+2', initialSeconds: 180, incrementSeconds: 2 };

describe('unpublished late QA fixes', () => {
  it('grants no XP or AP for five immediate campaign resignations', () => {
    const store = newStore();
    const user = store.createUser({ username: 'LateXP' });
    for (let i = 0; i < 5; i++) {
      const { match } = store.startBotMatch(user.id, botId, 'campaign');
      const outcome = store.resignBotMatch(user.id, botId, match.id);
      expect(outcome.completion?.xp).toBe(0);
      expect(outcome.completion?.ap).toBe(0);
    }
    expect(store.profiles.get(user.id)?.totalXp).toBe(0);
    expect(store.xpTransactions).toHaveLength(0);
  });

  it('upgrades only the authenticated guest, preserving identity, progress and revoking its old token', async () => {
    const store = newStore();
    const app = createApp(store, cfg);
    const guest = await request(app).post('/api/v1/auth/guest').send({});
    expect(guest.status).toBe(201);
    const { id, playerCode } = guest.body.user;
    const token = guest.body.token;
    store.creditXp(id, 300, 'fixture', null);
    store.mutateAp(id, 25, 'fixture', null);
    const registered = await request(app).post('/api/v1/auth/register')
      .set('Authorization', `Bearer ${token}`)
      .send({ username: 'UpgradedGuest', email: 'upgrade@example.test', password: 'Password123!' });
    expect(registered.status).toBe(201);
    expect(registered.body.user).toMatchObject({
      id, playerCode, isGuest: false, username: 'UpgradedGuest', profile: { totalXp: 300, apBalance: 25 },
    });
    expect(store.users.size).toBe(1);
    expect((await request(app).get('/api/v1/auth/me').set('Authorization', `Bearer ${token}`)).status).toBe(401);
    expect((await request(app).post('/api/v1/auth/login').send({ email: 'upgrade@example.test', password: 'Password123!' })).body.user.id).toBe(id);
    const replay = await request(app).post('/api/v1/auth/register').set('Authorization', `Bearer ${token}`)
      .send({ username: 'DifferentUser', email: 'other@example.test', password: 'Password123!' });
    expect(replay.status).toBe(401);
    expect(store.users.size).toBe(1);
  });

  it('does not upgrade a guest into an already registered email', async () => {
    const store = newStore();
    const app = createApp(store, cfg);
    store.createUser({ username: 'ExistingUser', email: 'taken@example.test', password: 'Password123!' });
    const guest = await request(app).post('/api/v1/auth/guest').send({});
    const denied = await request(app).post('/api/v1/auth/register')
      .set('Authorization', `Bearer ${guest.body.token}`)
      .send({ username: 'NewGuestName', email: 'taken@example.test', password: 'Password123!' });
    expect(denied.status).toBe(409);
    expect(store.users.get(guest.body.user.id)?.isGuest).toBe(true);
  });

  it('restores newer online moves, FEN, PGN, clocks and revision after snapshot restart', () => {
    const store = newStore();
    const white = store.createUser({ username: 'ClockWhite' });
    const black = store.createUser({ username: 'ClockBlack' });
    const match = store.createOnlineMatch({ ...params, whiteUserId: white.id, blackUserId: black.id });
    const snapshot = JSON.parse(JSON.stringify(serializeStorePayload(store)));
    match.lastMoveAtMs = Date.now() - 4500;
    store.applyOnlineMove(match.id, white.id, 'e2e4');
    match.lastMoveAtMs = Date.now() - 3200;
    store.applyOnlineMove(match.id, black.id, 'e7e5');
    const restored = newStore();
    hydrateStoreFromPayload(restored, snapshot);
    const m = restored.matches.get(match.id)!;
    overlayRecoveredActiveMoves(m, {
      current_fen: match.currentFen, pgn: match.pgn, white_time_ms: match.whiteTimeMs, black_time_ms: match.blackTimeMs,
      last_move_at: new Date(match.lastMoveAtMs!),
    }, match.moves);
    expect(m.moves).toHaveLength(2);
    expect(m.currentFen).toBe(match.currentFen);
    expect(m.pgn).toBe(match.pgn);
    expect(m.whiteTimeMs).toBe(match.whiteTimeMs);
    expect(m.blackTimeMs).toBe(match.blackTimeMs);
    expect(m.revision).toBe(match.revision);
    m.lastMoveAtMs = Date.now() - 10 * 60_000;
    rebaseRecoveredOnlineClocks(restored, Date.now());
    expect(restored.claimOnlineTimeout(m.id).timedOut).toBe(false);
    expect(restored.applyOnlineMove(m.id, white.id, 'g1f3').match.moves).toHaveLength(3);
  });

  it('intermediate online move persists only normalized active match and move, not a full snapshot', async () => {
    const store = newStore();
    const white = store.createUser({ username: 'PersistW' });
    const black = store.createUser({ username: 'PersistB' });
    const match = store.createOnlineMatch({ ...params, whiteUserId: white.id, blackUserId: black.id });
    const persistence = new PostgresPersistence('postgresql://test:test@localhost:5432/test');
    const query = vi.fn(async (_sql: string, _args?: unknown[]) => ({ rows: [] }));
    const fakeClient = { query, release: vi.fn() };
    // Never opens a real database. Capture the SQL this transaction would send.
    Object.assign(persistence, { pool: { connect: async () => fakeClient }, needsFullSnapshot: false });
    store.applyOnlineMove(match.id, white.id, 'e2e4');
    await persistence.flush(store);
    const statements = query.mock.calls.map(call => String(call[0]));
    expect(statements.some(sql => sql.includes('INSERT INTO matches'))).toBe(true);
    expect(statements.some(sql => sql.includes('INSERT INTO match_moves'))).toBe(true);
    expect(statements.some(sql => sql.includes('runtime_state_sync'))).toBe(false);
    expect(statements.some(sql => sql.includes('INSERT INTO users'))).toBe(false);
    query.mockClear();
    await persistence.flush(store);
    expect(query.mock.calls.map(call => String(call[0])).some(sql => sql.includes('INSERT INTO matches'))).toBe(false);
  });

  it('email recovery sends only a hashed-at-rest token via the configured sender, never in the API response', async () => {
    const store = newStore();
    store.createUser({ username: 'RecoverUser', email: 'recovery@example.test', password: 'Password123!' });
    const sent = vi.fn(async (_email: string, _token: string) => {});
    const persisted = vi.fn(async () => {});
    const app = createApp(store, cfg, { sendPasswordReset: sent, ensurePersisted: persisted });
    const found = await request(app).post('/api/v1/auth/forgot-password').send({ email: 'recovery@example.test' });
    const unknown = await request(app).post('/api/v1/auth/forgot-password').send({ email: 'missing@example.test' });
    expect(found.body).toEqual(unknown.body);
    expect(found.body.emailDeliveryConfigured).toBe(true);
    await vi.waitFor(() => expect(sent).toHaveBeenCalledTimes(1));
    const raw = sent.mock.calls[0][1];
    expect(persisted).toHaveBeenCalledBefore(sent);
    expect(JSON.stringify(found.body)).not.toContain(raw);
    expect([...store.passwordResetTokens.keys()]).not.toContain(raw);
    expect((await request(app).post('/api/v1/auth/reset-password').send({ token: raw, newPassword: 'ChangedPassword123!' })).status).toBe(200);
    expect((await request(app).post('/api/v1/auth/reset-password').send({ token: raw, newPassword: 'ChangedPassword456!' })).status).toBe(400);
  });

  it('provider is opt-in and constructs a private transactional email without a real network request', async () => {
    expect(createRecoveryEmailSender(undefined, 'sender@example.test')).toBeUndefined();
    const mockedFetch = vi.fn(async (_url: string | URL | Request, _init?: RequestInit) => new Response('{}', { status: 200 }));
    const send = createRecoveryEmailSender('test-key', 'sender@example.test', mockedFetch as typeof fetch)!;
    await send('receiver@example.test', 'synthetic-one-use-token');
    const [url, init] = mockedFetch.mock.calls[0];
    expect(url).toBe('https://api.resend.com/emails');
    expect(JSON.parse(String(init?.body))).toMatchObject({ to: ['receiver@example.test'], text: expect.stringContaining('synthetic-one-use-token') });
  });
});
