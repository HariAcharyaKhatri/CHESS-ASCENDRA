import request from 'supertest';
import http from 'node:http';
import { io as connect } from 'socket.io-client';
import { attachSocketServer } from '../realtime/socketServer.js';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { signAccessToken } from '../auth/authService.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';

function fixture() {
  const cfg = loadConfig(), store = new AscendraStore(cfg);
  const a = store.createUser({username:'DrawClaimA',email:'drawclaima@test.com',password:'Password123!'});
  const b = store.createUser({username:'DrawClaimB',email:'drawclaimb@test.com',password:'Password123!'});
  const c = store.createUser({username:'DrawClaimC',email:'drawclaimc@test.com',password:'Password123!'});
  const token = (u: typeof a) => 'Bearer '+signAccessToken({sub:u.id,username:u.username,role:'player',isGuest:false},cfg.jwtSecret);
  const match = store.createOnlineMatch({mode:'casual_online',timeCategory:'blitz',timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
  const path='/api/v1/matches/'+match.id+'/draw';
  const app=createApp(store,cfg);
  const cycle = () => {
    for(const [u,uci] of [[a,'g1f3'],[b,'g8f6'],[a,'f3g1'],[b,'f6g8']] as const) {
      store.applyOnlineMove(match.id,u.id,uci);
    }
  };
  const claim = (u: typeof a) => request(app).post(path).set('Authorization',token(u)).send({action:'claim_draw'});
  return {cfg,store,a,b,c,token,app,match,cycle,claim};
}
describe('online rule-based draw claims',()=>{
  it('exposes the real claim and awards a draw without requiring opponent agreement',async()=>{
    const {store,a,b,c,match,cycle,claim}=fixture();
    await claim(a).expect(400);
    cycle();
    expect(store.enrichMatchPayload(match).drawClaimReason).toBeNull();
    cycle();
    expect(match.status).toBe('active');
    expect(store.enrichMatchPayload(match).drawClaimReason).toBe('threefold_repetition');
    await claim(c).expect(403);
    await claim(b).expect(409);
    const res=await claim(a).expect(200);
    expect(res.body.match.outcome).toBe('draw');
    expect(res.body.match.terminationReason).toBe('threefold_repetition');
    expect(res.body.match.drawClaimReason).toBeNull();
    await claim(a).expect(409);
  });
  it('does not let a player claim after their time expires',async()=>{
    const {a,match,cycle,claim}=fixture();
    cycle();cycle();
    match.whiteTimeMs=1;
    match.lastMoveAtMs=Date.now()-100;
    const res=await claim(a).expect(200);
    expect(res.body.match.outcome).toBe('black_win');
    expect(res.body.match.terminationReason).toBe('timeout');
  });
  it('broadcasts the claimed draw to both live clients over Socket.IO',async()=>{
    const {cfg,store,a,b,token,app,match,cycle}=fixture();
    cycle();cycle();
    const server=http.createServer(app),shutdown=new AbortController();
    const io=attachSocketServer(server,store,cfg,{shutdownSignal:shutdown.signal});
    await new Promise<void>(resolve=>server.listen(0,'127.0.0.1',resolve));
    const url='http://127.0.0.1:'+(server.address() as {port:number}).port;
    const sockets=[a,b].map(u=>connect(url,{auth:{token:token(u).slice(7)},transports:['websocket'],autoConnect:false}));
    const wait=(socket:typeof sockets[0],event:string)=>new Promise<any>((resolve,reject)=>{
      const timer=setTimeout(()=>reject(new Error('Timed out: '+event)),3000);
      socket.once(event,(payload)=>{clearTimeout(timer);resolve(payload);});
    });
    const ack=(socket:typeof sockets[0],event:string)=>new Promise<any>((resolve,reject)=>{
      socket.timeout(3000).emit(event,{matchId:match.id},(err:Error|null,reply:any)=>err?reject(err):resolve(reply));
    });
    try {
      for (const socket of sockets) {const ready=wait(socket,'connect');socket.connect();await ready;await ack(socket,'match:join');}
      const ended=sockets.map(socket=>wait(socket,'match:ended'));
      expect((await ack(sockets[0],'match:claim_draw')).ok).toBe(true);
      for(const result of await Promise.all(ended)){
        expect(result.outcome).toBe('draw');expect(result.terminationReason).toBe('threefold_repetition');
      }
    } finally {
      sockets.forEach(socket=>socket.disconnect());shutdown.abort();
      await new Promise<void>(resolve=>io.close(()=>resolve()));
    }
  });
  it('only exposes a valid fifty-move claim in active online play',()=>{
    const {store,match}=fixture();
    match.currentFen=match.currentFen.replace(' 0 1',' 100 51');
    expect(store.enrichMatchPayload(match).drawClaimReason).toBe('fifty_move_rule');
    match.status='completed';
    expect(store.enrichMatchPayload(match).drawClaimReason).toBeNull();
  });
});
