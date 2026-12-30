import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { createApp } from '../app.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { signAccessToken } from '../auth/authService.js';
import type { MatchRecord } from '../store/types.js';

function setup() {
  const cfg = structuredClone(loadConfig());
  const store = new AscendraStore(cfg);
  const a = store.createUser({username:'QaStoreAlice',email:'qastorea@example.test',password:'StrongPassword123!'});
  const b = store.createUser({username:'QaStoreBob',email:'qastoreb@example.test',password:'StrongPassword123!'});
  const token = 'Bearer ' + signAccessToken({sub:a.id,username:a.username,role:a.role,isGuest:false,tv:1},cfg.jwtSecret);
  const game = (mode:'ranked_online'|'casual_online') => {
    const m = store.createOnlineMatch({mode,timeCategory:'blitz',timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,whiteUserId:a.id,blackUserId:b.id});
    store.applyOnlineMove(m.id,a.id,'e2e4');
    store.applyOnlineMove(m.id,b.id,'e7e5');
    store.resignOnlineMatch(m.id,a.id);
    return m;
  };
  return {cfg, store, a, b, token, game};
}

describe('Phase23 store regressions',()=>{
  it('filters review jobs before applying the limit, preserving explicit Full requests',async()=>{
    const {cfg,store,a,token,game}=setup();
    const match=game('casual_online');
    for(let i=0;i<20;i++){
      const m={...match,id:'full-fixture-'+i};
      store.matches.set(m.id,m);
      store.ensureAnalysisJob(m,'full',2,a.id);
    }
    const hidden={...match,id:'pending-fixture'};
    store.matches.set(hidden.id,hidden);
    store.ensureAnalysisJob(hidden,'full',1,a.id);
    store.pendingOnlineSettlements.add(hidden.id);
    const app=createApp(store,cfg);
    const pending=await request(app).get('/api/v1/reviews/jobs/pending?limit=20').set('Authorization',token).expect(200);
    expect(pending.body.jobs.some((j:{matchId:string})=>j.matchId===hidden.id)).toBe(false);
    expect(pending.body.jobs.every((j:{analysisLevel:string})=>j.analysisLevel==='full')).toBe(true);
    const normal=await request(app).get('/api/v1/reviews/jobs/pending?limit=20&analysisLevel=normal').set('Authorization',token).expect(200);
    expect(normal.body.jobs).toHaveLength(20);
    expect(normal.body.jobs.every((j:{analysisLevel:string})=>j.analysisLevel==='normal')).toBe(true);
    const full=await request(app).get('/api/v1/reviews/jobs/pending?limit=20&analysisLevel=full').set('Authorization',token).expect(200);
    expect(full.body.jobs).toHaveLength(20);
    expect(full.body.jobs.every((j:{analysisLevel:string})=>j.analysisLevel==='full')).toBe(true);
  });

  it('validates all profile fields before mutating existing profile and username',async()=>{
    const {cfg,store,a,token}=setup();
    const before=structuredClone(store.getUserSummary(a.id));
    expect(()=>store.updateUserProfile(a.id,{username:'NewUser', displayName:'  '})).toThrow();
    expect(()=>store.updateUserProfile(a.id,{displayName:'New Name',firstName:'New',countryCode:'ZZ'})).toThrow();
    const app=createApp(store,cfg);
    await request(app).put('/api/v1/profiles/me').set('Authorization',token).send({displayName:'New Name',firstName:'New',countryCode:'ZZ'}).expect(400);
    expect(store.getUserSummary(a.id)).toEqual(before);
    await request(app).put('/api/v1/profiles/me').set('Authorization',token).send({displayName:'New Name',countryCode:'IN'}).expect(200);
    expect(store.profiles.get(a.id)?.displayName).toBe('New Name');
  });

  it('counts only prior authoritative ranked quick losses, holding the third not the second',()=>{
    const {cfg,store,a,game}=setup();
    store.config.economy.antiFarming.repeatedQuickLossCountThreshold=3;
    const practice=game('casual_online');
    store.matches.set('practice-copy',{...practice,id:'practice-copy',mode:'bot_practice',blackUserId:null,verificationLevel:'client_replay_unverified'});
    store.matches.set('unverified-copy',{...practice,id:'unverified-copy',mode:'ranked_online',verificationLevel:'client_replay_unverified'});
    const first=game('ranked_online');
    const second=game('ranked_online');
    expect(first.fairPlayStatus).toBe('clear');
    expect(second.fairPlayStatus).toBe('clear');
    expect(first.ratingScope).toBe('human_competitive');
    expect(second.ratingScope).toBe('human_competitive');
    const third=game('ranked_online');
    expect(third.fairPlayStatus).toBe('pending_verification');
    expect(third.ratingDeltaWhite).toBeNull();
    expect([...store.investigations.values()].find(i=>i.matchId===third.id)?.signals).toContain('repeated_quick_resignation_farming');
    expect(store.onlineProgression.get(a.id)?.pendingVerificationGames).toBe(1);
  });

  it('exposes distinct authoritative online AI totals while preserving rated counters',async()=>{
    const {cfg,store,a}=setup();
    const ai=[...store.aiIdentities.values()].find(x=>x.active)!;
    const play=(mode:'ranked_online'|'casual_online',color:'white'|'black',outcome:'white_win'|'black_win'|'draw')=>{
      const m=store.createOnlineAiMatch({mode,timeCategory:'blitz',timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,humanUserId:a.id,aiIdentityId:ai.id,color});
      if(color==='white'){store.applyOnlineMove(m.id,a.id,'e2e4');store.applyOnlineAiMove(m.id,1,'e7e5');}
      else{store.applyOnlineAiMove(m.id,0,'e2e4');store.applyOnlineMove(m.id,a.id,'e7e5');}
      store.finalizeOnlineMatch(m,outcome,'agreement');
      return m;
    };
    const casual=play('casual_online','white','white_win');
    play('casual_online','black','white_win');
    play('ranked_online','white','draw');
    const add=(id:string,patch:Partial<MatchRecord>)=>store.matches.set(id,{...casual,id,...patch});
    add('offline',{mode:'bot_practice',verificationLevel:'client_replay_unverified'});
    add('invalid',{status:'invalidated'});
    add('custom',{isCustomPosition:true});
    add('pending',{});
    store.pendingOnlineSettlements.add('pending');
    const previouslyRated={games:ai.totalGames,wins:ai.wins,losses:ai.losses,draws:ai.draws};
    const res=await request(createApp(store,cfg)).get('/api/v1/ai/opponents/'+ai.id).expect(200);
    expect(res.body.onlineStats).toEqual({games:3,wins:1,losses:1,draws:1});
    expect(res.body.totalGames).toBe(previouslyRated.games);
    expect(res.body.recentMatches.some((m:{id:string})=>m.id==='pending')).toBe(false);
    expect(store.getAiOpponentProfile(ai.id).onlineStats).toEqual(res.body.onlineStats);
    expect({games:ai.totalGames,wins:ai.wins,losses:ai.losses,draws:ai.draws}).toEqual(previouslyRated);
  });
});


describe('Partial privacy updates across devices', () => {
  it('preserves unrelated private fields on partial requests and validates before mutation', async () => {
    const {cfg, store, a, token} = setup();
    const app = createApp(store, cfg);
    const put = (privacySettings: Record<string, unknown>) =>
      request(app).put('/api/v1/profiles/me').set('Authorization', token).send({privacySettings});
    await put({showRecentGames: false, showCountry: false}).expect(200);
    await put({showOnlineStatus: false}).expect(200);
    expect(store.profiles.get(a.id)?.privacySettings).toMatchObject({
      showRecentGames: false, showCountry: false, showOnlineStatus: false,
    });
    const before = structuredClone(store.profiles.get(a.id)?.privacySettings);
    await put({showRecentGames: true, allowChallenges: 'invalid'}).expect(400);
    expect(store.profiles.get(a.id)?.privacySettings).toEqual(before);
    await put({allowChallenges: false}).expect(200);
    expect(store.profiles.get(a.id)?.privacySettings).toMatchObject({
      showRecentGames: false, showCountry: false, showOnlineStatus: false, allowChallenges: false,
    });
  });
});
