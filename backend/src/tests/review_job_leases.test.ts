import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { signAccessToken } from '../auth/authService.js';

describe('idle on-device review lease lifecycle', () => {
  it('rotates paused work behind untouched jobs and applies exclusions before limiting', () => {
    const cfg=loadConfig(), store=new AscendraStore(cfg);
    const a=store.createUser({username:'QueueFixtureA'}), b=store.createUser({username:'QueueFixtureB'});
    const make=()=>{
      const m=store.createOnlineMatch({mode:'casual_online',timeCategory:'rapid',timeControlLabel:'10+0',initialSeconds:600,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
      store.applyOnlineMove(m.id,a.id,'e2e4');store.applyOnlineMove(m.id,b.id,'e7e5');store.resignOnlineMatch(m.id,b.id);
      return store.ensureAnalysisJob(m,'normal',3,a.id);
    };
    const first=make(), second=make(), third=make();
    store.claimAnalysisJob(first.id,a.id,'web_bg_first');
    store.failAnalysisJob(first.id,a.id,'CANCELLED','web_bg_first',true);
    expect(first.attemptCount).toBe(0);
    expect(store.getPendingAnalysisJobsForUser(a.id,2,false,'normal').map(j=>j.id).sort()).toEqual([second.id,third.id].sort());
    expect(store.getPendingAnalysisJobsForUser(a.id,1,false,'normal',new Set([second.id,third.id])).map(j=>j.id)).toEqual([first.id]);
  });
  it('pauses without exhausting attempts, refuses stale devices and preserves genuine failure limits', async () => {
    const cfg = loadConfig();
    const store = new AscendraStore(cfg);
    const app = createApp(store, cfg);
    const a = store.createUser({username:'LeaseQaA',email:'leasea@example.test',password:'StrongPassword123!'});
    const b = store.createUser({username:'LeaseQaB',email:'leaseb@example.test',password:'StrongPassword123!'});
    const token = (u: typeof a) => 'Bearer ' + signAccessToken({sub:u.id,username:u.username,role:'player',isGuest:false},cfg.jwtSecret);
    const match = store.createOnlineMatch({mode:'casual_online', timeCategory:'rapid',timeControlLabel:'10+0',initialSeconds:600,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
    store.applyOnlineMove(match.id,a.id,'e2e4');
    store.applyOnlineMove(match.id,b.id,'e7e5');
    store.resignOnlineMatch(match.id,b.id);
    const job = store.getPendingAnalysisJobsForUser(a.id)[0];
    const base = '/api/v1/reviews/jobs/'+job.id;
    const claim = (workerIdentity:string) => request(app).post(base+'/claim').set('Authorization',token(a)).send({workerIdentity});
    const fail = (workerIdentity:string, cancelled:boolean) => request(app).post(base+'/fail').set('Authorization',token(a)).send({workerIdentity,cancelled,reason:cancelled?'CANCELLED':'test failure'});
    const first = await claim('android_bg_first');
    expect(first.body.job.attemptCount).toBe(1);
    expect(Number.isFinite(first.body.serverTimestampMs)).toBe(true);
    const remaining = Date.parse(first.body.job.leaseExpiresAt) - first.body.serverTimestampMs;
    expect(remaining).toBeGreaterThan(0);
    expect(remaining).toBeLessThanOrEqual(120_000);
    expect((await fail('web_bg_other',true)).status).toBe(409);
    expect((await fail('android_bg_first',true)).body.job.status).toBe('PAUSED');
    expect(job.attemptCount).toBe(0);
    expect(store.getPendingAnalysisJobsForUser(a.id).find(j=>j.id===job.id)?.status).toBe('PAUSED');
    expect((await claim('web_bg_second')).body.job.attemptCount).toBe(1);
    expect((await fail('android_bg_first',true)).status).toBe(409);
    expect(job.workerIdentity).toBe('web_bg_second');
    expect((await request(app).post(base+'/fail').set('Authorization',token(a)).send({reason:'CANCELLED'})).status).toBe(409);
    expect((await fail('web_bg_second',false)).body.job.status).toBe('PENDING');
    for(let i=2;i<=job.maxAttempts;i++){
      expect((await claim('web_bg_retry_'+i)).body.job.attemptCount).toBe(i);
      expect((await fail('web_bg_retry_'+i,false)).body.job.status).toBe(i===job.maxAttempts?'FAILED':'PENDING');
    }
    expect((await claim('android_bg_final')).status).toBe(409);
  });
});
