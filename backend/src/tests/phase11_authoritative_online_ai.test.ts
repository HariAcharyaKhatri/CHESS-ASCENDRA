import http from 'node:http';
import request from 'supertest';
import { io as ioClient, type Socket } from 'socket.io-client';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { attachSocketServer } from '../realtime/socketServer.js';
import { signAccessToken } from '../auth/authService.js';
import type { BotMoveTelemetry } from '../modules/chess/botEngine.js';
import { BotEnginePool } from '../modules/chess/botEnginePool.js';
import { Chess } from 'chess.js';

function waitFor<T = any>(socket: Socket, event: string, timeoutMs = 8000): Promise<T> {
  return new Promise((resolve, reject) => {
    const listener = (value: T) => { clearTimeout(timer); resolve(value); };
    const timer = setTimeout(() => {
      socket.off(event, listener);
      reject(new Error('Timeout waiting for ' + event));
    }, timeoutMs);
    socket.once(event, listener);
  });
}
const ack = (socket: Socket, event: string, payload: unknown) =>
  new Promise<any>((resolve, reject) => {
    socket.timeout(3000).emit(event, payload, (err: Error | null, value: any) => err ? reject(err) : resolve(value));
  });
const telemetry = (uci: string): BotMoveTelemetry => ({
  uci, san: '', depth: 1, nodes: 1, elapsedMs: 1, source: 'search', scoreCp: 0, ttEntries: 0,
});

describe('Phase 11 server-authoritative online AI transport', () => {
  let server: http.Server;
  let store: AscendraStore;
  let app: ReturnType<typeof createApp>;
  let socket: Socket;
  let token: string;
  let port: number;
  let realEngine: BotEnginePool | null = null;
  let userId: string;
  let releaseFirstBot: () => void;
  let firstBotGate: Promise<void>;
  let releaseSettlement: () => void;
  let settlementGate: Promise<void>;
  let settlementObserved: boolean;
  let terminalFlushDone: boolean;
  let calls: Array<{ fen: string; elo: number }>;
  let engineOverride: ((fen: string, elo: number) => Promise<BotMoveTelemetry | null>) | null;

  beforeEach(async () => {
    const cfg = loadConfig();
    store = new AscendraStore(cfg);
    const user = store.createUser({ username: 'ServerAiUser', email: 'server-ai@test.com', password: 'Password123!' });
    userId = user.id;
    token = signAccessToken({ sub: user.id, username: user.username, role: 'player', isGuest: false }, cfg.jwtSecret);
    firstBotGate = new Promise(resolve => { releaseFirstBot = resolve; });
    settlementGate = new Promise(resolve => { releaseSettlement = resolve; });
    settlementObserved = false;
    terminalFlushDone = false;
    calls = [];
    engineOverride = null;
    realEngine = null;
    const botEnginePool = {
      selectMove: async (fen: string, elo: number): Promise<BotMoveTelemetry | null> => {
        calls.push({ fen, elo });
        if (engineOverride) return engineOverride(fen, elo);
        if (realEngine) return realEngine.selectMove(fen, elo);
        if (calls.length === 1) await firstBotGate;
        const next = ['e7e5', 'b8c6', 'g8f6'][calls.length - 1];
        if (!next) throw new Error('Unexpected scripted turn');
        return telemetry(next);
      },
    };
    const ensurePersisted = async () => {
      if ([...store.matches.values()].some(m => m.status === 'completed')) {
        settlementObserved = true;
        await settlementGate;
        terminalFlushDone = true;
      }
    };
    app = createApp(store, cfg, { ensurePersisted });
    server = http.createServer(app);
    attachSocketServer(server, store, cfg, { botEnginePool, ensurePersisted });
    await new Promise<void>(resolve => server.listen(0, '127.0.0.1', resolve));
    port = (server.address() as {port: number}).port;
    socket = ioClient('http://127.0.0.1:' + port, { auth: { token }, transports: ['websocket'] });
    await waitFor(socket, 'connect');
    // The offer selects White deterministically so the client cannot dictate color.
    vi.spyOn(Math, 'random').mockReturnValue(0.1);
  });

  afterEach(async () => {
    releaseFirstBot?.();
    releaseSettlement?.();
    vi.restoreAllMocks();
    socket?.disconnect();
    await realEngine?.close();
    await new Promise<void>(resolve => server.close(() => resolve()));
  });

  const offerRanked = async (color: 'white' | 'black' = 'white') => {
    const offered = waitFor(socket, 'matchmaking:fallback_ready');
    const joined = await ack(socket, 'matchmaking:join', {
      mode: 'ranked', timeCategory: 'bullet', timeControlLabel: '1+0', initialSeconds: 60,
      incrementSeconds: 0, humanOnly: false, serverAi: true,
    });
    expect(joined.ok).toBe(true);
    const offer = await offered;
    expect(offer.serverAi).toBe(true);
    expect(offer.color).toBe(color);
    expect(offer.aiOpponent.isAi).toBe(true);
    return offer;
  };

  it('only the offered AI starts one server match; bot moves and final Elo are authoritative and settlement precedes result', async () => {
    const offer = await offerRanked();
    const original = store.getCategoryRating(userId, 'bullet').rating;
    const ai = store.aiIdentities.get(offer.aiOpponent.id)!;
    const fixed = ai.calibratedStrengthElo;
    const wrong = [...store.aiIdentities.keys()].find(id => id !== ai.id)!;
    expect((await ack(socket, 'matchmaking:accept_ai', { offerId: offer.offerId, aiIdentityId: wrong })).ok).toBe(false);
    const matched = waitFor(socket, 'matchmaking:matched');
    const selection = { offerId: offer.offerId, aiIdentityId: ai.id };
    const acceptance = await ack(socket, 'matchmaking:accept_ai', selection);
    expect(acceptance.ok).toBe(true);
    const matchEvent = await matched;
    const id = matchEvent.matchId;
    expect(matchEvent.isAi).toBe(true);
    expect(matchEvent.participants.black.isAi).toBe(true);
    expect(matchEvent.participants.black.rating).toBe(fixed);
    expect(matchEvent.match.verificationLevel).toBe('server_authoritative');
    expect(store.matches.get(id)?.blackUserId).toBeNull();
    expect(matchEvent.match.mode).toBe('ranked_online');
    expect((await ack(socket, 'matchmaking:accept_ai', selection)).ok).toBe(false);
    expect((await ack(socket, 'matchmaking:join', {
      mode: 'ranked', initialSeconds: 60, incrementSeconds: 0, humanOnly: true, serverAi: true,
    })).ok).toBe(false);
    expect((await ack(socket, 'match:ready', { matchId: id })).ok).toBe(true);
    expect(store.matches.get(id)?.status).toBe('active');

    expect((await ack(socket, 'match:move', { matchId: id, uci: 'e2e4' })).ok).toBe(true);
    expect(calls.length).toBe(1);
    // The human cannot play the AI's turn over either Socket.IO or REST.
    expect((await ack(socket, 'match:move', { matchId: id, uci: 'e7e5' })).ok).toBe(false);
    await request(app).post('/api/v1/matches/' + id + '/move')
      .set('Authorization', 'Bearer ' + token).send({ uci: 'e7e5' }).expect(403);
    expect(store.matches.get(id)?.moves.length).toBe(1);
    const firstReply = waitFor(socket, 'match:moved');
    releaseFirstBot();
    expect((await firstReply).match.moves.length).toBe(2);

    // Server replies may arrive before the move acknowledgement, so listen
    // for the exact ply rather than assuming event ordering.
    const play = (humanUci: string, targetPly: number) => new Promise<void>((resolve, reject) => {
      const timer = setTimeout(() => { socket.off('match:moved', cb); reject(new Error('Bot reply timeout')); }, 3000);
      const cb = (event: any) => {
        if (event.match.moves.length === targetPly) {
          clearTimeout(timer); socket.off('match:moved', cb); resolve();
        }
      };
      socket.on('match:moved', cb);
      void ack(socket, 'match:move', { matchId: id, uci: humanUci }).then(r => {
        if (!r.ok) { clearTimeout(timer); socket.off('match:moved', cb); reject(new Error(String(r.message))); }
      }, reject);
    });
    await play('f1c4', 4);
    await play('d1h5', 6);
    expect(calls.map(c => c.elo)).toEqual([fixed, fixed, fixed]);
    const endPromise = waitFor(socket, 'match:ended');
    const previewPromise = waitFor<any>(socket, 'match:terminal_preview');
    let ended = false;
    void endPromise.then(() => { ended = true; });
    const finishing = ack(socket, 'match:move', { matchId: id, uci: 'h5f7' });
    await vi.waitFor(() => expect(settlementObserved).toBe(true));
    const preview = await previewPromise;
    expect(preview.status).toBe('settling');
    expect(preview.outcome).toBe('white_win');
    expect(preview.terminationReason).toBe('checkmate');
    expect(preview.moves.at(-1).uci).toBe('h5f7');
    expect(preview.currentFen).toBe(store.matches.get(id)?.currentFen);
    expect(preview.ratingDeltaWhite).toBeUndefined();
    expect(preview.xpAwardedWhite).toBeUndefined();
    const during = (await request(app).get('/api/v1/matches/' + id)
      .set('Authorization','Bearer '+token).expect(200)).body;
    expect(during.status).toBe('settling');
    expect(during.ratingDeltaWhite).toBeUndefined();
    await request(app).post('/api/v1/matches/'+id+'/rematch')
      .set('Authorization','Bearer '+token).send({mode:'ranked'}).expect(409);
    expect(ended).toBe(false);
    expect(terminalFlushDone).toBe(false);
    releaseSettlement();
    const end = await endPromise;
    expect(terminalFlushDone).toBe(true);
    expect((await finishing).ok).toBe(true);
    expect(end.outcome).toBe('white_win');
    expect(end.terminationReason).toBe('checkmate');
    expect(end.moves.map((m: any) => m.uci)).toEqual(['e2e4', 'e7e5', 'f1c4', 'b8c6', 'd1h5', 'g8f6', 'h5f7']);
    expect(end.ratingSystem).toBe('category_v2');
    expect(end.ratingScope).toBe('human_competitive');
    expect(store.getCategoryRating(userId, 'bullet').rating).toBeGreaterThan(original);
    expect(store.aiIdentities.get(ai.id)?.calibratedStrengthElo).toBe(fixed);
    const after = store.getCategoryRating(userId, 'bullet').rating;
    // A forged client replay and a retried terminal action cannot grant Elo.
    await request(app).post('/api/v1/ai/matches/complete')
      .set('Authorization', 'Bearer ' + token).send({
        aiIdentityId: ai.id, matchClassification: 'HUMAN_VS_AI_FALLBACK',
        timeCategory: 'bullet', timeControlLabel: '1+0', initialSeconds: 60, incrementSeconds: 0,
        playerColor: 'white', uciMoves: end.moves.map((m: any) => m.uci),
        declaredResult: 'win', terminationReason: 'checkmate', idempotencyKey: 'forged-client-replay-123',
      }).expect(201);
    expect((await ack(socket, 'match:resign', {matchId: id})).ok).toBe(true);
    expect(store.getCategoryRating(userId, 'bullet').rating).toBe(after);
  }, 20_000);

  it('matches online AI against the chosen category rating, not Rapid or an overall alias', async () => {
    store.getCategoryRating(userId, 'bullet').rating = 2025;
    store.getCategoryRating(userId, 'rapid').rating = 1050;
    const offered = await offerRanked();
    expect(Math.abs(offered.aiOpponent.calibratedStrengthElo - 2025)).toBeLessThanOrEqual(350);
    expect(Math.abs(offered.aiOpponent.calibratedStrengthElo - 1050)).toBeGreaterThan(350);
    expect((await ack(socket, 'matchmaking:leave', {})).ok).toBe(true);
  }, 12000);

  it('legacy base-only hint routes to the actual estimated time category and pairs equal controls', async () => {
    const cfg = store.config;
    const other = store.createUser({username:'Phase12PairUser',email:'phase12-pair@test.com',password:'Password123!'});
    store.getCategoryRating(userId,'blitz').rating=1700;
    store.getCategoryRating(other.id,'blitz').rating=1701;
    store.getCategoryRating(userId,'rapid').rating=1300;
    store.getCategoryRating(other.id,'rapid').rating=2500;
    const tok=signAccessToken({sub:other.id,username:other.username,role:'player',isGuest:false},cfg.jwtSecret);
    const second=ioClient('http://127.0.0.1:'+port,{auth:{token:tok},transports:['websocket']});
    try {
      await waitFor(second,'connect');
      const request={mode:'ranked',timeCategory:'bullet',timeControlLabel:'2+2',initialSeconds:120,incrementSeconds:2,humanOnly:true,serverAi:true};
      expect((await ack(socket,'matchmaking:join',request)).ok).toBe(true);
      const matched=waitFor(socket,'matchmaking:matched');
      const reply=await ack(second,'matchmaking:join',{...request,timeCategory:'blitz',timeControlLabel:'120s+2'});
      expect(reply.ok).toBe(true);
      const event=await matched;
      expect(event.match.timeCategory).toBe('blitz');
      expect(event.match.timeControlLabel).toBe('2+2');
      expect(event.timeControlLabel).toBe('2+2');
      expect([event.participants.white.rating,event.participants.black.rating].sort()).toEqual([1700,1701]);
    } finally {second.disconnect();}
  }, 8000);

  it('a real engine moves first when the human plays Black and reconnect restores the same server position', async () => {
    vi.mocked(Math.random).mockReturnValue(0.9);
    realEngine = new BotEnginePool({ forceInProcess: true });
    const offer = await offerRanked('black');
    const matched = waitFor(socket, 'matchmaking:matched');
    expect((await ack(socket, 'matchmaking:accept_ai', {
      offerId: offer.offerId, aiIdentityId: offer.aiOpponent.id,
    })).ok).toBe(true);
    const {matchId} = await matched;
    const opening = waitFor(socket, 'match:moved');
    await ack(socket, 'match:ready', {matchId});
    const played = (await opening).match;
    expect(played.moves.length).toBe(1);
    const chess = new Chess(played.initialFen);
    expect(chess.move(played.moves[0].san)).toBeTruthy();
    expect(chess.fen()).toBe(played.currentFen);
    expect(chess.turn()).toBe('b');
    expect(store.matches.get(matchId)?.blackUserId).toBe(userId);
    expect(store.matches.get(matchId)?.whiteUserId).toBeNull();
    socket.disconnect();
    socket = ioClient('http://127.0.0.1:' + port, { auth: {token}, transports: ['websocket'] });
    await waitFor(socket, 'connect');
    const snapshot = waitFor(socket, 'match:state');
    await ack(socket, 'match:join', {matchId});
    const resumed = await snapshot;
    expect(resumed.currentFen).toBe(played.currentFen);
    expect(resumed.moves.length).toBe(1);
    expect(resumed.participants.white.isAi).toBe(true);
    const original = store.getCategoryRating(userId, 'bullet').rating;
    await ack(socket, 'match:resign', {matchId});
    expect(store.getCategoryRating(userId, 'bullet').rating).toBe(original);
  }, 15_000);

  it('a transient engine failure after seven full moves retries without aborting or changing Elo', async () => {
    const ai = [...store.aiIdentities.values()].find(a => a.active)!;
    const match = store.createOnlineAiMatch({
      mode: 'ranked_online', timeCategory: 'blitz', timeControlLabel: '3+2',
      initialSeconds: 180, incrementSeconds: 2, humanUserId: userId, aiIdentityId: ai.id,
      color: 'black',
    });
    const script = ['d2d4', 'd7d5', 'c2c4', 'e7e6', 'b1c3', 'g8f6', 'c1g5', 'f8e7',
      'e2e3', 'e8g8', 'g1f3', 'b8d7', 'f1d3', 'd5c4'];
    for (const [ply, uci] of script.entries()) {
      if (ply % 2 === 0) store.applyOnlineAiMove(match.id, ply, uci);
      else store.applyOnlineMove(match.id, userId, uci);
    }
    expect(match.moves).toHaveLength(14);
    const beforeRating = store.getCategoryRating(userId, 'blitz').rating;
    let attempts = 0;
    engineOverride = async () => {
      if (++attempts === 1) throw new Error('Bot search timed out');
      return telemetry('d3c4');
    };
    const result = new Promise<any>((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('no recovered bot move')), 5000);
      socket.once('match:aborted', e => { clearTimeout(timer); reject(new Error('unexpected abort: ' + e.terminationReason)); });
      socket.once('match:moved', e => { clearTimeout(timer); resolve(e); });
    });
    await ack(socket, 'match:join', { matchId: match.id });
    const resumed = await result;
    expect(resumed.match.moves).toHaveLength(15);
    expect(resumed.match.moves[14].uci).toBe('d3c4');
    expect(attempts).toBe(2);
    expect(match.status).toBe('active');
    expect(store.getCategoryRating(userId, 'blitz').rating).toBe(beforeRating);
    expect(calls.every(c => c.elo === ai.calibratedStrengthElo)).toBe(true);
  }, 8000);

  it('a permanent engine failure aborts unrated only after bounded retries and sends the real reason/mode', async () => {
    const ai = [...store.aiIdentities.values()].find(a => a.active)!;
    const match = store.createOnlineAiMatch({
      mode: 'ranked_online', timeCategory: 'blitz', timeControlLabel: '3+2',
      initialSeconds: 180, incrementSeconds: 2, humanUserId: userId, aiIdentityId: ai.id,
      color: 'white',
    });
    store.applyOnlineMove(match.id, userId, 'e2e4');
    store.applyOnlineAiMove(match.id, 1, 'e7e5');
    store.applyOnlineMove(match.id, userId, 'g1f3');
    const original = store.getCategoryRating(userId, 'blitz').rating;
    engineOverride = async () => { throw new Error('Engine unavailable'); };
    const aborted = waitFor(socket, 'match:aborted');
    await ack(socket, 'match:join', { matchId: match.id });
    const result = await aborted;
    expect(calls).toHaveLength(3);
    expect(result.terminationReason).toBe('ai_engine_unavailable');
    expect(result.mode).toBe('ranked_online');
    expect(result.plyCount).toBe(3);
    expect(store.matches.has(match.id)).toBe(false);
    expect(store.getCategoryRating(userId, 'blitz').rating).toBe(original);
  }, 8000);

  it('a client disconnect or abort while a bot search is in flight cannot award rating', async () => {
    const offer = await offerRanked();
    const matched = waitFor(socket, 'matchmaking:matched');
    expect((await ack(socket, 'matchmaking:accept_ai', {
      offerId: offer.offerId, aiIdentityId: offer.aiOpponent.id,
    })).ok).toBe(true);
    const {matchId} = await matched;
    await ack(socket, 'match:ready', {matchId});
    await ack(socket, 'match:move', {matchId, uci: 'e2e4'});
    expect(calls.length).toBe(1);
    const original = store.getCategoryRating(userId, 'bullet').rating;
    const aborted = waitFor(socket, 'match:aborted');
    expect((await ack(socket, 'match:resign', {matchId})).ok).toBe(true);
    expect((await aborted).status).toBe('aborted');
    releaseFirstBot();
    await new Promise(r => setTimeout(r, 100));
    expect(store.matches.has(matchId)).toBe(false);
    expect(store.getCategoryRating(userId, 'bullet').rating).toBe(original);
  }, 15_000);
});
