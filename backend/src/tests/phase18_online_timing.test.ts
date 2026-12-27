import http from 'node:http';
import request from 'supertest';
import { io as ioClient, type Socket } from 'socket.io-client';
import { afterEach, describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { attachSocketServer, onlineAiThinkDelayMs } from '../realtime/socketServer.js';
import { signAccessToken } from '../auth/authService.js';

describe('Phase 18 online timing', () => {
  it('varies thinking time while preserving first move and low clock safety', () => {
    expect(onlineAiThinkDelayMs(600, 600000, 0, 1)).toBe(0);
    expect(onlineAiThinkDelayMs(60, 5000, 2, 1)).toBe(0);
    expect(onlineAiThinkDelayMs(60, 60000, 2, 0)).toBe(180);
    expect(onlineAiThinkDelayMs(60, 60000, 2, 1)).toBe(650);
    expect(onlineAiThinkDelayMs(600, 600000, 8, 1)).toBe(3000);
    expect(onlineAiThinkDelayMs(600, 5100, 8, 1)).toBeLessThanOrEqual(408);
  });

  const sockets: Socket[] = [];
  let server: http.Server | undefined;
  let io: ReturnType<typeof attachSocketServer> | undefined;
  afterEach(async () => {
    for (const s of sockets.splice(0)) s.disconnect();
    if (io) await new Promise<void>(r => io!.close(() => r()));
    if (server?.listening) await new Promise<void>(r => server!.close(() => r()));
    server = undefined; io = undefined;
  });
  it('uses 120s for 10-minute games even with legacy grace; handles grace, both offline, and earlier flag', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    server = http.createServer(createApp(store,cfg));
    io = attachSocketServer(server,store,cfg);
    await new Promise<void>(r => server!.listen(0,'127.0.0.1',r));
    const port = (server.address() as {port:number}).port;
    let serial = 0;
    const create = () => {
      serial++;
      const a = store.createUser({ username: 'TimeWhite'+serial, email:'tw'+serial+'@test.com', password:'Password123!' });
      const b = store.createUser({ username: 'TimeBlack'+serial, email:'tb'+serial+'@test.com', password:'Password123!' });
      const match = store.createOnlineMatch({ mode:'ranked_online', timeCategory:'rapid', timeControlLabel:'10+0', initialSeconds:600, incrementSeconds:0, whiteUserId:a.id, blackUserId:b.id, requireReadiness:false });
      expect(match.disconnectGraceSeconds).toBe(120);
      store.applyOnlineMove(match.id,a.id,'e2e4');
      store.applyOnlineMove(match.id,b.id,'e7e5');
      match.disconnectGraceSeconds = 30; // persisted pre-upgrade match
      expect(store.enrichMatchPayload(match).disconnectGraceSeconds).toBe(120);
      return {a,b,match};
    };
    const pending = create(), abandoned = create(), both = create(), flag = create(), reconnect = create();
    const now = Date.now();
    pending.match.disconnectedBlackAtMs = now-60_000;
    abandoned.match.disconnectedBlackAtMs = now-121_000;
    both.match.disconnectedWhiteAtMs = now-121_000;
    both.match.disconnectedBlackAtMs = now-20_000;
    flag.match.disconnectedBlackAtMs = now-121_000;
    flag.match.lastMoveAtMs = now-200_000;
    flag.match.whiteTimeMs = 10_000; // deadline earlier than black's abandonment
    reconnect.match.disconnectedWhiteAtMs = now-60_000;
    const token = signAccessToken({sub:reconnect.a.id,username:reconnect.a.username,role:'player',isGuest:false},cfg.jwtSecret);
    const socket = ioClient('http://127.0.0.1:'+port,{auth:{token},transports:['websocket']});
    sockets.push(socket);
    await new Promise<void>((r,reject) => {socket.once('connect',r); socket.once('connect_error',reject);});
    await new Promise(r => setTimeout(r,1250));
    expect(pending.match.status).toBe('active');
    expect(abandoned.match.outcome).toBe('white_win');
    expect(abandoned.match.terminationReason).toBe('disconnect_timeout');
    expect(store.matches.has(both.match.id)).toBe(false);
    expect(store.onlineProgression.get(both.a.id)?.totalRecordedGames).toBe(0);
    expect(flag.match.outcome).toBe('black_win');
    expect(flag.match.terminationReason).toBe('timeout');
    expect(reconnect.match.status).toBe('active');
    expect(reconnect.match.disconnectedWhiteAtMs).toBeNull();
  });
  it('REST move, resignation and draw cannot override earlier disconnect deadline', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store,cfg);
    const actions = [
      {path:'move', body:{uci:'g1f3'}},
      {path:'resign', body:{}},
      {path:'draw', body:{action:'claim_timeout'}},
    ];
    for (const [i,action] of actions.entries()) {
      const a = store.createUser({username:'RestWhite'+i,email:'rw'+i+'@test.com',password:'Password123!'});
      const b = store.createUser({username:'RestBlack'+i,email:'rb'+i+'@test.com',password:'Password123!'});
      const m = store.createOnlineMatch({mode:'ranked_online',timeCategory:'rapid',timeControlLabel:'10+0',initialSeconds:600,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id,requireReadiness:false});
      store.applyOnlineMove(m.id,a.id,'e2e4'); store.applyOnlineMove(m.id,b.id,'e7e5');
      m.disconnectedBlackAtMs = Date.now()-121_000;
      const token = signAccessToken({sub:a.id,username:a.username,role:'player',isGuest:false},cfg.jwtSecret);
      await request(app).post('/api/v1/matches/'+m.id+'/'+action.path).set('Authorization','Bearer '+token).send(action.body).expect(200);
      expect(m.terminationReason).toBe('disconnect_timeout');
      expect(m.outcome).toBe('white_win');
      expect(m.moves).toHaveLength(2);
    }
  });});
