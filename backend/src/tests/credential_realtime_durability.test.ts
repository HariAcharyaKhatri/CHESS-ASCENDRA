import http from 'node:http';
import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { io as ioClient, type Socket } from 'socket.io-client';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { attachSocketServer } from '../realtime/socketServer.js';
import { signAccessToken } from '../auth/authService.js';

function deferred() {
  let resolve!: () => void;
  const promise = new Promise<void>(r => resolve = r);
  return {promise, resolve};
}
const cfg = loadConfig();
const oldPassword = 'OldPassword123!';
const newPassword = 'NewPassword123!';
const tokenFor = (user: ReturnType<AscendraStore['createUser']>) =>
  signAccessToken({sub:user.id,username:user.username,role:user.role,isGuest:user.isGuest,tv:user.tokenVersion??1},cfg.jwtSecret);

describe('credential durability and session revocation', () => {
  it('waits for storage before returning success; failed flush fences login until retry succeeds', async () => {
    const store = new AscendraStore(cfg);
    const user = store.createUser({username:'DurableUser',email:'durable@example.test',password:oldPassword});
    const entered = deferred(), release = deferred();
    let fail = true, persisted = user.tokenVersion;
    const app = createApp(store,cfg,{ensurePersisted:async()=>{
      entered.resolve();
      await release.promise;
      if(fail) throw new Error('test storage failure');
      persisted=user.tokenVersion;
    }});
    let replied=false;
    const changing=request(app).post('/api/v1/auth/change-password').set('Authorization','Bearer '+tokenFor(user))
      .send({currentPassword:oldPassword,newPassword}).then(r=>{replied=true;return r;});
    await entered.promise;
    expect(replied).toBe(false);
    expect(persisted).toBe(1);
    release.resolve();
    const failed=await changing;
    expect(failed.status).toBe(503);
    expect(failed.body.token).toBeUndefined();
    const login=()=>request(app).post('/api/v1/auth/login').send({email:user.email,password:newPassword});
    expect((await login()).status).toBe(503);
    fail=false;
    const recovered=await login();
    expect(recovered.status).toBe(200);
    expect(persisted).toBe(2);
    expect(recovered.body.token).toBeTruthy();
  });

  it('disconnects a passive old session on reset, drops its queue ticket, allows the new session',async()=>{
    const store=new AscendraStore(cfg);
    const a=store.createUser({username:'SocketResetA',email:'reset-a@example.test',password:oldPassword});
    const b=store.createUser({username:'SocketResetB',email:'reset-b@example.test',password:oldPassword});
    const app=createApp(store,cfg,{ensurePersisted:async()=>{}});
    const server=http.createServer(app);
    const io=attachSocketServer(server,store,cfg);
    await new Promise<void>(resolve=>server.listen(0,'127.0.0.1',resolve));
    const url='http://127.0.0.1:'+(server.address() as {port:number}).port;
    const sockets:Socket[]=[];
    const connect=async(token:string)=>{
      const s=ioClient(url,{auth:{token},transports:['websocket'],reconnection:false});
      sockets.push(s);
      await new Promise<void>((resolve,reject)=>{s.once('connect',resolve);s.once('connect_error',reject);});
      return s;
    };
    const base={mode:'ranked',initialSeconds:180,incrementSeconds:2,timeCategory:'blitz',timeControlLabel:'3+2',humanOnly:true,serverAi:true};
    const queue=(s:Socket)=>new Promise<any>((resolve,reject)=>s.timeout(3000).emit('matchmaking:join',base,(err:unknown,res:unknown)=>err?reject(err):resolve(res)));
    try {
      const old=await connect(tokenFor(a));
      expect((await queue(old)).ok).toBe(true);
      let staleChallenge=false;
      old.on('friend:challenge',()=>{staleChallenge=true;});
      const disconnected=new Promise<void>(resolve=>old.once('disconnect',()=>resolve()));
      const reset=store.createPasswordResetRequest(a.email!);
      expect(reset.rawToken).toBeTruthy();
      expect((await request(app).post('/api/v1/auth/reset-password').send({token:reset.rawToken,newPassword})).status).toBe(200);
      await disconnected;
      store.emitToUser?.(a.id,'friend:challenge',{id:'fixture'});
      const other=await connect(tokenFor(b));
      expect((await queue(other)).ok).toBe(true);
      expect(store.getActiveCompetitiveMatchForUser(a.id)).toBeNull();
      expect(staleChallenge).toBe(false);
      const fresh=await connect(tokenFor(a));
      const received=new Promise<void>(resolve=>fresh.once('friend:challenge',()=>resolve()));
      store.emitToUser?.(a.id,'friend:challenge',{id:'new-fixture'});
      await received;
      expect((await queue(fresh)).ok).toBe(true);
      expect(store.getActiveCompetitiveMatchForUser(a.id)).not.toBeNull();
    } finally {
      for(const s of sockets)s.disconnect();
      await new Promise<void>(resolve=>io.close(()=>resolve()));
    }
  },15000);
});
