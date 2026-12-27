import http from 'node:http';
import crypto from 'node:crypto';
import request from 'supertest';
import { io as ioClient, type Socket } from 'socket.io-client';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { signAccessToken } from '../auth/authService.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { attachSocketServer } from '../realtime/socketServer.js';
import { createAdminSecurity, type RestrictionType, type RestrictionRecord } from '../admin/security.js';
import { opsState, defaultRemoteSettings } from '../admin/adminOpsState.js';
import type { UserRecord } from '../store/types.js';

const cfg=loadConfig();
const fixture=async()=>{
  const store=new AscendraStore(cfg);
  const owner=store.createUser({username:'OwnerPolicy',email:'owner-policy@fixture.test',role:'admin'});
  const a=store.createUser({username:'AlphaPolicy',email:'alpha-policy@fixture.test',password:'FixtureOnly123!'});
  const b=store.createUser({username:'BetaPolicy',email:'beta-policy@fixture.test',password:'FixtureOnly123!'});
  const admin=createAdminSecurity({store,config:cfg,pool:null,env:{ADMIN_OWNER_USER_ID:owner.id}});
  await admin.initialize();
  const app=createApp(store,cfg,{admin});
  const token=(u:UserRecord)=>signAccessToken({sub:u.id,username:u.username,role:u.role,isGuest:u.isGuest,tv:u.tokenVersion??1},cfg.jwtSecret);
  const bearer=(u:UserRecord)=>'Bearer '+token(u);
  const restrict=(userId:string,type:RestrictionType,expiresAt:string|null=null):RestrictionRecord=>{
    const r:RestrictionRecord={id:crypto.randomUUID(),targetUserId:userId,issuedBy:owner.id,type,reasonCategory:'other',
      reason:'Synthetic policy test only',message:'Policy test restriction',evidence:null,createdAt:new Date().toISOString(),
      expiresAt,revokedAt:null,revokedBy:null,revocationReason:null};admin.cacheRestriction(r);return r;
  };
  return{store,owner,a,b,admin,app,bearer,token,restrict};
};

describe('Phase 12 player-facing policy enforcement',()=>{
  it('blocks account login and existing bearer; independent chat restriction leaves chess available',async()=>{
    const {store,a,b,app,bearer,restrict}=await fixture();
    restrict(a.id,'chat');
    const match=store.createOnlineMatch({mode:'ranked_online',timeCategory:'blitz',timeControlLabel:'3+2',initialSeconds:180,incrementSeconds:2,whiteUserId:a.id,blackUserId:b.id});
    expect(match.status).toBe('active');
    const login=await request(app).post('/api/v1/auth/login').send({email:a.email,password:'FixtureOnly123!'});
    expect(login.status).toBe(200);
    restrict(a.id,'account');
    const denied=await request(app).post('/api/v1/auth/login').send({email:a.email,password:'FixtureOnly123!'});
    expect(denied.status).toBe(403);expect(denied.body.code).toBe('ACCOUNT_RESTRICTION');
    expect(denied.body.restriction.type).toBe('account');
    expect(denied.body.restriction.reason).toBeUndefined();
    expect((await request(app).get('/api/v1/auth/me').set('Authorization',bearer(a))).status).toBe(401);
    expect(()=>store.createOnlineMatch({mode:'ranked_online',timeCategory:'blitz',timeControlLabel:'3+2',initialSeconds:180,incrementSeconds:2,whiteUserId:a.id,blackUserId:b.id})).toThrow(/restriction/i);
  });
  it('restricts profile and ranked independently; expires temporary restrictions; hides leaderboard rows before rank',async()=>{
    const {store,a,b,app,bearer,restrict}=await fixture();
    restrict(a.id,'username');
    const change=await request(app).put('/api/v1/profiles/me').set('Authorization',bearer(a)).send({username:'NewPolicyName'});
    expect(change.status).toBe(403);
    expect((await request(app).put('/api/v1/profiles/me').set('Authorization',bearer(a)).send({displayName:'Alpha Display'})).status).toBe(200);
    restrict(a.id,'leaderboard');
    for(const u of [a,b]){const r=store.getCategoryRating(u.id,'blitz');r.gamesPlayed=3;r.rating=u.id===a.id?1700:1400;}
    const result=await request(app).get('/api/v1/leaderboards/blitz?category=humans');
    expect(result.status).toBe(200);expect(JSON.stringify(result.body)).not.toContain(a.id);expect(JSON.stringify(result.body)).toContain(b.id);
    restrict(a.id,'ranked',new Date(Date.now()-1000).toISOString());
    expect(store.createOnlineMatch({mode:'ranked_online',timeCategory:'blitz',timeControlLabel:'3+0',initialSeconds:180,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id}).status).toBe('active');
  });
  it('enforces friend restrictions and server remote configuration without interrupting existing games',async()=>{
    const {store,a,b,app,bearer,restrict}=await fixture();
    store.friendships.get(a.id)!.add(b.id);store.friendships.get(b.id)!.add(a.id);
    restrict(b.id,'friend');
    expect((await request(app).post('/api/v1/friends/'+b.id+'/challenge').set('Authorization',bearer(a)).send({initialSeconds:180,incrementSeconds:2,timeControlLabel:'3+2',mode:'ranked'})).status).toBe(403);
    const game=store.createOnlineMatch({mode:'casual_online',timeCategory:'blitz',timeControlLabel:'3+0',initialSeconds:180,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
    opsState(store).settings={...defaultRemoteSettings,maintenanceMode:true};
    expect((await request(app).post('/api/v1/rooms').set('Authorization',bearer(a)).send({initialSeconds:180,incrementSeconds:2,timeControlLabel:'3+2'})).status).toBe(503);
    expect((await request(app).post('/api/v1/matches/'+game.id+'/move').set('Authorization',bearer(a)).send({uci:'e2e4'})).status).toBe(200);
    expect(game.moves).toHaveLength(1);
  });
  it('normal owner bearer cannot access legacy private match or staff routes; owner cannot self-delete',async()=>{
    const {store,a,b,owner,app,bearer}=await fixture();
    const game=store.createOnlineMatch({mode:'casual_online',timeCategory:'blitz',timeControlLabel:'3+0',initialSeconds:180,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
    expect((await request(app).get('/api/v1/matches/'+game.id).set('Authorization',bearer(owner))).status).toBe(403);
    expect((await request(app).get('/api/v1/fair-play/investigations').set('Authorization',bearer(owner))).status).toBeGreaterThanOrEqual(400);
    expect((await request(app).delete('/api/v1/account').set('Authorization',bearer(owner)).send({confirmText:'DELETE'})).status).toBe(403);
  });
  it('rejects stale expectedPly while preserving legacy move compatibility',async()=>{
    const {store,a,b,app,bearer}=await fixture();
    const game=store.createOnlineMatch({mode:'casual_online',timeCategory:'blitz',timeControlLabel:'3+0',initialSeconds:180,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
    const endpoint='/api/v1/matches/'+game.id+'/move';
    expect((await request(app).post(endpoint).set('Authorization',bearer(a)).send({uci:'e2e4',expectedPly:0})).status).toBe(200);
    expect((await request(app).post(endpoint).set('Authorization',bearer(b)).send({uci:'e7e5'})).status).toBe(200);
    const stale=await request(app).post(endpoint).set('Authorization',bearer(a)).send({uci:'g1f3',expectedPly:0});
    expect(stale.status).toBe(409);expect(stale.body.code).toBe('STALE_MOVE');expect(game.moves).toHaveLength(2);
    expect((await request(app).post(endpoint).set('Authorization',bearer(a)).send({uci:'g1f3',expectedPly:2})).status).toBe(200);
    expect(game.moves).toHaveLength(3);
  });
  it('Socket.IO denies new ranked games but permits casual; denies all events after an account restriction',async()=>{
    const {store,a,app,token,restrict}=await fixture();
    const server=http.createServer(app);const io=attachSocketServer(server,store,cfg);
    await new Promise<void>(resolve=>server.listen(0,'127.0.0.1',resolve));
    const port=(server.address() as {port:number}).port;
    const socket:Socket=ioClient('http://127.0.0.1:'+port,{auth:{token:token(a)},transports:['websocket']});
    try {
      await new Promise<void>((resolve,reject)=>{socket.once('connect',resolve);socket.once('connect_error',reject);});
      const ack=(event:string,payload:unknown)=>new Promise<any>((resolve,reject)=>socket.timeout(3000).emit(event,payload,(err:unknown,res:unknown)=>err?reject(err):resolve(res)));
      restrict(a.id,'ranked');
      const base={initialSeconds:180,incrementSeconds:2,timeCategory:'blitz',timeControlLabel:'3+2',humanOnly:true,serverAi:true};
      expect((await ack('matchmaking:join',{...base,mode:'ranked'})).ok).toBe(false);
      expect((await ack('matchmaking:join',{...base,mode:'casual'})).ok).toBe(true);
      restrict(a.id,'account');
      const denied=await ack('presence:heartbeat',{});
      expect(denied.ok).toBe(false);
    }finally{socket.disconnect();await new Promise<void>(resolve=>io.close(()=>resolve()));}
  },12000);
});
