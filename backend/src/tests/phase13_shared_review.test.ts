import { describe,expect,it } from 'vitest';
import request from 'supertest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { signAccessToken } from '../auth/authService.js';
import { analyzeSharedReview, sharedCacheMatches } from '../modules/reviews/sharedReview.js';
import { SharedReviewQueue } from '../modules/reviews/sharedReviewQueue.js';
import { serializeStorePayload,hydrateStoreFromPayload } from '../database/postgresPersistence.js';

describe('independently computed shared reviews',()=>{
  it('prioritizes recent campaign and all online AI but ignores stale saved campaign',async()=>{
    const store=new AscendraStore(loadConfig());
    const a=store.createUser({username:'GuardQaA',email:'guarda@example.test',password:'StrongPassword123!'});
    const b=store.createUser({username:'GuardQaB',email:'guardb@example.test',password:'StrongPassword123!'});
    const match=store.createOnlineMatch({mode:'casual_online',timeCategory:'rapid',timeControlLabel:'10+0',initialSeconds:600,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
    store.applyOnlineMove(match.id,a.id,'e2e4');store.applyOnlineMove(match.id,b.id,'e7e5');store.resignOnlineMatch(match.id,b.id);
    const saved={...match,id:'saved-campaign',status:'active' as const,botId:'mochi',verificationLevel:'server_authoritative' as const,lastMoveAtMs:Date.now()-3600000};
    store.matches.set(saved.id,saved);
    let calls=0;const q=new SharedReviewQueue(store,undefined,async()=>{calls++;throw new Error('test');},true,()=>true);
    expect(q.request(match,a.id,'normal').status).toBe('processing');expect(calls).toBe(1);
    saved.lastMoveAtMs=Date.now();
    expect(new SharedReviewQueue(store,undefined,undefined,true,()=>true).request(match,a.id,'normal').status).toBe('unavailable');
    saved.lastMoveAtMs=Date.now()-3600000;saved.aiIdentityId='online-ai';
    expect(new SharedReviewQueue(store,undefined,undefined,true,()=>true).request(match,a.id,'normal').status).toBe('unavailable');
  });
  it('both participants reuse exactly one real engine calculation, no forged/outsider access, survives snapshot restart',async()=>{
    const cfg=loadConfig(),store=new AscendraStore(cfg);
    const a=store.createUser({username:'ShareQaA',email:'sharea@example.test',password:'StrongPassword123!'});
    const b=store.createUser({username:'ShareQaB',email:'shareb@example.test',password:'StrongPassword123!'});
    const c=store.createUser({username:'ShareQaC',email:'sharec@example.test',password:'StrongPassword123!'});
    const token=(u:typeof a)=>'Bearer '+signAccessToken({sub:u.id,username:u.username,role:'player',isGuest:false},cfg.jwtSecret);
    const match=store.createOnlineMatch({mode:'casual_online',timeCategory:'rapid',timeControlLabel:'10+0',initialSeconds:600,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
    let calls=0,saves=0;
    let releaseSave!:()=>void;
    const saveGate=new Promise<void>(resolve=>{releaseSave=resolve;});
    const queue=new SharedReviewQueue(store,async()=>{saves++;if(saves===1)await saveGate;},async(...args)=>{calls++;return analyzeSharedReview(...args);});
    const app=createApp(store,cfg,{sharedReviewQueue:queue});
    const path='/api/v1/matches/'+match.id+'/review';
    expect((await request(app).post(path+'/shared').set('Authorization',token(a)).send({})).status).toBe(409);
    for(const [u,move] of [[a,'f2f3'],[b,'e7e5'],[a,'g2g4'],[b,'d8h4']] as const)store.applyOnlineMove(match.id,u.id,move);
    expect(match.status).toBe('completed');
    expect((await request(app).post(path+'/shared').send({})).status).toBe(401);
    expect((await request(app).post(path+'/shared').set('Authorization',token(c)).send({})).status).toBe(403);
    expect((await request(app).post(path+'/shared').set('Authorization',token(a)).send({positions:[],whiteAccuracy:100})).status).toBe(400);
    const started=Date.now();
    expect((await request(app).post(path+'/shared').set('Authorization',token(a)).send({})).status).toBe(202);
    const concurrent=await request(app).post(path+'/shared').set('Authorization',token(b)).send({});
    expect([200,202]).toContain(concurrent.status);
    try {
      for(let i=0;i<80&&saves===0;i++)await new Promise(r=>setTimeout(r,100));
      expect(saves).toBe(1);
      expect(store.pendingSharedReviews.size).toBe(1);
      const duringSave=await request(app).get(path).set('Authorization',token(b));
      expect(duringSave.body.preferred).toBeNull();
      expect(duringSave.body.jobs[0].status).toBe('PENDING');
      expect(store.getReviewStatusForMatch(match.id,b.id)).toBe('pending');
      expect((await request(app).post(path+'/shared').set('Authorization',token(a)).send({})).status).toBe(202);
    } finally {releaseSave();}
    let got:any;
    for(let i=0;i<80;i++){
      got=await request(app).post(path+'/shared').set('Authorization',token(b)).send({});
      if(got.status===200)break;
      await new Promise(r=>setTimeout(r,100));
    }
    expect(got.status).toBe(200);
    const r=got.body.review;
    expect(calls).toBe(1);expect(saves).toBe(2);
    expect(r.verificationStatus).toBe('verified');
    expect(r.positions).toHaveLength(4);expect(r.positions[2].accuracy).toBeLessThan(25);
    expect(r.whiteAccuracy).toBeLessThan(70);expect(r.blackAccuracy).toBeGreaterThan(70);
    expect(r.actualAvgDepth).toBeGreaterThan(5);
    expect(r.positions[3].evalAfterCp).toBe(-1000);
    expect((await request(app).post(path+'/shared').set('Authorization',token(a)).send({})).body.review.id).toBe(r.id);
    expect((await request(app).get(path).set('Authorization',token(b))).body.preferred.id).toBe(r.id);
    expect((await request(app).get(path).set('Authorization',token(c))).status).toBe(403);
    const restored=new AscendraStore(cfg);hydrateStoreFromPayload(restored,serializeStorePayload(store));
    const freshQueue=new SharedReviewQueue(restored,undefined,async()=>{throw new Error('must reuse');});
    const reused=freshQueue.request(restored.matches.get(match.id)!,a.id,'normal');
    expect(reused.status).toBe('ready');
    expect(sharedCacheMatches({...r,classificationFormulaVersion:'old'},match,'normal')).toBe(false);
    expect(sharedCacheMatches(r,match,'full')).toBe(false);
    expect((await request(app).post(path+'/submit').set('Authorization',token(a)).send(r)).status).toBe(403);
    console.log('Real Stockfish Fool’s Mate:',Date.now()-started,'ms elapsed; engine',r.totalDurationMs,'ms; depth',r.actualAvgDepth,'W/B',r.whiteAccuracy,r.blackAccuracy);
  },20000);
});
