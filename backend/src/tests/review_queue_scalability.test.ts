import request from 'supertest';
import { describe, expect, it, vi } from 'vitest';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { signAccessToken } from '../auth/authService.js';
import { computeCanonicalPgnHash } from '../modules/reviews/reviewService.js';

function fixture() {
  const cfg = loadConfig();
  const store = new AscendraStore(cfg);
  const a = store.createUser({username:'QueueScaleA',email:'queuescalea@example.test',password:'StrongPassword123!'});
  const b = store.createUser({username:'QueueScaleB',email:'queuescaleb@example.test',password:'StrongPassword123!'});
  const m = store.createOnlineMatch({mode:'casual_online', timeCategory:'rapid',timeControlLabel:'10+0',initialSeconds:600,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
  store.applyOnlineMove(m.id,a.id,'e2e4');
  store.applyOnlineMove(m.id,b.id,'e7e5');
  store.resignOnlineMatch(m.id,b.id);
  const job = store.ensureAnalysisJob(m,'normal',3,a.id);
  const review = store.saveGameReview(m.id,a.id,{
    pgnHash:computeCanonicalPgnHash(m.initialFen,m.moves.map(v=>v.uci)),
    analysisLevel:'normal',engineName:'fixture',engineVersion:'test',
    actualAvgDepth:12, accuracyFormulaVersion:'legacy',classificationFormulaVersion:'fixture',wdlModelVersion:'fixture',
    executionEnv:'test',positions:m.moves.map((v,i)=>({ply:i+1,moveNumber:1,side:i===0?'w':'b',playedUci:v.uci,playedSan:v.san,evalBeforeCp:0,evalAfterCp:0,classification:'best'})),
    whiteAccuracy:100,blackAccuracy:100,verificationStatus:'unverified',completionStatus:'completed',
  } as Parameters<AscendraStore['saveGameReview']>[2]).review!;
  expect(store.getReviewsForMatch(m.id,a.id).normal?.id).toBe(review.id);
  return {cfg,store,a,b,m,job,review};
}
describe('bounded review queue lookup',()=>{
  it('scans global review and job maps a constant number of times for an empty 10,000-game queue', async()=>{
    const {cfg,store,a,m,job,review}=fixture();
    store.matches.clear();store.gameReviews.clear();store.analysisJobs.clear();
    for (let i=0;i<10000;i++) {
      const id='match-'+i, owner=i<1000?a.id:'other';
      store.matches.set(id,{...m,id,whiteUserId:owner,blackUserId:null});
      store.gameReviews.set(id,{...review,id,matchId:id,submittedByUserId:owner});
      store.analysisJobs.set(id,{...job,id,matchId:id,requestedByUserId:owner,status:'COMPLETED'});
    }
    const app=createApp(store,cfg);
    const reviewScans=vi.spyOn(store.gameReviews,'values');
    const jobScans=vi.spyOn(store.analysisJobs,'values');
    const token='Bearer '+signAccessToken({sub:a.id,username:a.username,role:a.role,isGuest:false,tv:1},cfg.jwtSecret);
    const res=await request(app).get('/api/v1/reviews/jobs/pending?analysisLevel=normal&limit=20').set('Authorization',token).expect(200);
    expect(res.body.jobs).toHaveLength(0);
    expect(reviewScans.mock.calls.length).toBeLessThanOrEqual(2);
    expect(jobScans.mock.calls.length).toBeLessThanOrEqual(4);
  });

  it('recreates stale-formula baseline, recovers expired leases, and excludes unsettled/opponent jobs',()=>{
    const {store,a,b,m,job,review}=fixture();
    const hidden={...m,id:'hidden'};
    store.matches.set(hidden.id,hidden);
    store.pendingOnlineSettlements.add(hidden.id);
    const hiddenJob=store.ensureAnalysisJob(hidden,'normal',1,a.id);
    const expired={...m,id:'expired'};
    store.matches.set(expired.id,expired);
    const expiredJob=store.ensureAnalysisJob(expired,'normal',2,a.id);
    expiredJob.status='PROCESSING';expiredJob.leaseExpiresAt=new Date(Date.now()-1000).toISOString();
    const otherJob=store.ensureAnalysisJob(expired,'normal',1,b.id);
    // A private opponent review cannot satisfy this player's baseline.
    store.gameReviews.set('other-review',{...review,id:'other-review',matchId:expired.id,submittedByUserId:b.id});
    const full=store.ensureAnalysisJob(expired,'full',1,a.id);
    const pending=store.getPendingAnalysisJobsForUser(a.id,20,true,'normal');
    expect(pending.map(j=>j.id)).toContain(job.id);
    expect(job.status).toBe('PENDING');
    expect(pending.map(j=>j.id)).toContain(expiredJob.id);
    expect(expiredJob.leaseExpiresAt).toBeNull();
    expect(pending.map(j=>j.id)).not.toContain(hiddenJob.id);
    expect(pending.map(j=>j.id)).not.toContain(otherJob.id);
    expect(pending.map(j=>j.id)).not.toContain(full.id);
    expect(store.getPendingAnalysisJobsForUser(a.id,20,true,'full').map(j=>j.id)).toEqual([full.id]);
    expect(store.getPendingAnalysisJobsForUser(a.id,20,true,'normal').map(j=>j.id)).toEqual(pending.map(j=>j.id));
  });
});
