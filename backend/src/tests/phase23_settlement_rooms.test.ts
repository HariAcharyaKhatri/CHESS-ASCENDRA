import request from 'supertest';
import { describe, expect, it, vi } from 'vitest';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { signAccessToken } from '../auth/authService.js';
import { persistOnlineSettlement } from '../modules/chess/terminalPreview.js';

function fixture() {
  const config = loadConfig(), store = new AscendraStore(config);
  const a = store.createUser({username:'Settlement_A',email:'sa@example.invalid',password:'FixturePass123!'});
  const b = store.createUser({username:'Settlement_B',email:'sb@example.invalid',password:'FixturePass123!'});
  const token=(u:typeof a)=>'Bearer '+signAccessToken({sub:u.id,username:u.username,role:u.role,isGuest:false},config.jwtSecret);
  const human=()=>store.createOnlineMatch({mode:'casual_online',timeCategory:'blitz',initialSeconds:300,incrementSeconds:0,timeControlLabel:'5+0',whiteUserId:a.id,blackUserId:b.id});
  const ai=()=>{
    const opponent = [...store.aiIdentities.values()].find(x=>x.active)!;
    return store.createOnlineAiMatch({mode:'casual_online',timeCategory:'blitz',initialSeconds:300,incrementSeconds:0,timeControlLabel:'5+0',humanUserId:a.id,aiIdentityId:opponent.id,color:'white'});
  };
  return {config,store,a,b,token,human,ai};
}
describe('Phase23 durable result and draw state',()=>{
  it('gates new online games and affected profile reads until result save succeeds',async()=>{
    const {config,store,a,b,token,human}=fixture(), app=createApp(store,config);
    const m=human();store.applyOnlineMove(m.id,a.id,'e2e4');store.applyOnlineMove(m.id,b.id,'e7e5');
    store.finalizeOnlineMatch(m,'white_win','resignation');
    let release!:()=>void;
    const save=persistOnlineSettlement(store,m,()=>new Promise<void>(r=>release=r));
    await Promise.resolve();
    expect(store.getActiveCompetitiveMatchForUser(a.id)).toBeNull();
    expect(()=>human()).toThrow(/result is still being saved/);
    await request(app).get('/api/v1/auth/me').set('Authorization',token(a)).expect(409);
    await request(app).get('/api/v1/profiles/'+a.id).expect(409);
    await request(app).get('/api/v1/profiles/'+a.id+'/rating-history').expect(409);
    release();await save;
    await request(app).get('/api/v1/auth/me').set('Authorization',token(a)).expect(200);
    expect(human().status).toBe('active');
  });
  it('aborted room releases code and legacy orphan can be cancelled, active room remains protected',()=>{
    const {store,a,b}=fixture();
    const room=store.createPrivateRoom(a.id,'5+0',300,0);
    const joined=store.joinPrivateRoom(room.roomCode,b.id);
    expect(store.cancelPrivateRoom(room.roomCode,a.id)).toBe(false);
    store.abortOnlineMatch(joined.match.id,'readiness_timeout');
    expect(store.getPrivateRoom(room.roomCode)).toBeUndefined();
    store.privateRooms.set(room.roomCode,{...room,status:'started',matchId:'missing'});
    expect(store.cancelPrivateRoom(room.roomCode,a.id)).toBe(true);
  });
  it('REST draw state revision orders snapshots, duplicate offers do not bump it',async()=>{
    const {config,store,a,b,token,human}=fixture(), app=createApp(store,config);
    const m=human();store.applyOnlineMove(m.id,a.id,'e2e4');store.applyOnlineMove(m.id,b.id,'e7e5');
    const events:Array<{event:string,payload:any}>=[];
    store.emitToUser=(_id,event,payload)=>events.push({event,payload});
    const post=(u:typeof a,action:string)=>request(app).post('/api/v1/matches/'+m.id+'/draw').set('Authorization',token(u)).send({action});
    const before=m.revision??1;
    const offer=(await post(a,'offer').expect(200)).body;
    expect(offer.revision).toBe(before+1);
    expect((await post(a,'offer').expect(200)).body.revision).toBe(before+1);
    const decline=(await post(b,'decline').expect(200)).body;
    expect(decline.revision).toBe(before+2);
    expect(decline.match.drawOfferedBy).toBeNull();
    expect(events.find(e=>e.event==='match:draw_declined')?.payload.revision).toBe(before+2);
  });
  it('failed AI rematch creation is removed; retry returns a fresh readiness window',async()=>{
    const {config,store,a,token,ai}=fixture();
    const prior=ai();store.applyOnlineMove(prior.id,a.id,'e2e4');store.applyOnlineAiMove(prior.id,1,'e7e5');store.finalizeOnlineMatch(prior,'white_win','resignation');
    const persist=vi.fn<()=>Promise<void>>().mockRejectedValueOnce(new Error('test flush failure')).mockResolvedValue(undefined);
    const app=createApp(store,config,{ensurePersisted:persist});
    const post=()=>request(app).post('/api/v1/matches/'+prior.id+'/rematch').set('Authorization',token(a)).send({mode:'casual'});
    await post().expect(500);
    expect(store.getActiveCompetitiveMatchForUser(a.id)).toBeNull();
    const res=(await post().expect(201)).body;
    expect(res.match.readinessDeadlineMs).toBeGreaterThan(Date.now()+14_000);
    expect(store.pendingOnlineCreations.size).toBe(0);
  });
  it('AI rematch preparation cannot become ready before persistence resumes; resets deadline',async()=>{
    const {config,store,a,token,ai}=fixture();
    const prior=ai();store.applyOnlineMove(prior.id,a.id,'e2e4');store.applyOnlineAiMove(prior.id,1,'e7e5');store.finalizeOnlineMatch(prior,'white_win','resignation');
    let release!:()=>void, entered!:()=>void;
    const begun=new Promise<void>(r=>entered=r);
    const app=createApp(store,config,{ensurePersisted:()=>new Promise<void>(r=>{release=r;entered();})});
    const response=request(app).post('/api/v1/matches/'+prior.id+'/rematch').set('Authorization',token(a)).send({mode:'casual'}).then(x=>x);
    await begun;
    const pending=store.getActiveCompetitiveMatchForUser(a.id)!;
    expect(store.pendingOnlineCreations.has(pending.id)).toBe(true);
    expect(()=>store.markMatchPlayerReady(pending.id,a.id)).toThrow(/still being prepared/);
    // Simulate time passing while database persistence is blocked.
    pending.readinessDeadlineMs=Date.now()-1;
    release();
    const res=await response;
    expect(res.status).toBe(201);
    expect(res.body.match.readinessDeadlineMs).toBeGreaterThan(Date.now()+14_000);
  });
});
