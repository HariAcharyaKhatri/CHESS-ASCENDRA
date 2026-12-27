import request from 'supertest';
import {describe,it,expect} from 'vitest';
import {loadConfig} from '../config/index.js';
import {AscendraStore} from '../store/inMemoryStore.js';
import {createApp} from '../app.js';
import {signAccessToken} from '../auth/authService.js';
import {serializeStorePayload,hydrateStoreFromPayload} from '../database/postgresPersistence.js';
import type {MatchRecord} from '../store/types.js';

const stats=(wins:number,draws:number,losses:number)=>({games:wins+draws+losses,wins,draws,losses});
describe('Phase13 unified completed online profile stats',()=>{
  it('counts real human and authoritative AI matches by result, actual timing and side, independent of Elo',async()=>{
    const cfg=structuredClone(loadConfig());
    const s=new AscendraStore(cfg);
    const a=s.createUser({username:'StatsAlice',email:'alice@example.test',password:'Password123!'});
    const b=s.createUser({username:'StatsBob',email:'bob@example.test',password:'Password123!'});
    const ai=[...s.aiIdentities.values()].find(i=>i.active)!;
    const make=(mode:'ranked_online'|'casual_online'|'friend_online',seconds:number,increment:number,white=true)=>s.createOnlineMatch({mode,timeCategory:'blitz',timeControlLabel:'test',initialSeconds:seconds,incrementSeconds:increment,whiteUserId:white?a.id:b.id,blackUserId:white?b.id:a.id});
    const play=(m:MatchRecord)=>{s.applyOnlineMove(m.id,m.whiteUserId!,'e2e4');s.applyOnlineMove(m.id,m.blackUserId!,'e7e5');};
    const ranked=make('ranked_online',180,0); play(ranked);s.resignOnlineMatch(ranked.id,b.id);
    expect(ranked.ratingScope).toBe('human_competitive');
    const casual=make('casual_online',60,0,false);play(casual);s.resignOnlineMatch(casual.id,a.id);
    const friend=make('friend_online',300,10);play(friend);s.finalizeOnlineMatch(friend,'draw','agreement');
    // Legacy time label differs, but stats are classified from actual base + 40 increments.
    friend.timeCategory='blitz';
    const onlineAi=s.createOnlineAiMatch({mode:'ranked_online',timeCategory:'classical',timeControlLabel:'60+0',initialSeconds:3600,incrementSeconds:0,humanUserId:a.id,aiIdentityId:ai.id,color:'black'});
    s.applyOnlineAiMove(onlineAi.id,0,'e2e4');s.applyOnlineMove(onlineAi.id,a.id,'e7e5');s.resignOnlineMatch(onlineAi.id,a.id);
    expect(onlineAi.ratingScope).toBe('human_competitive');
    const aborted=make('casual_online',60,0);s.resignOnlineMatch(aborted.id,a.id);
    const fake=(name:string,fields:Partial<MatchRecord>)=>s.matches.set(name,{...ranked,id:name,ratingScope:'unrated',ratingSystem:undefined,ratingDeltaWhite:null,ratingDeltaBlack:null,...fields});
    fake('campaign',{mode:'bot_campaign',botId:'fang',whiteUserId:a.id,blackUserId:null});
    fake('offline',{mode:'pass_and_play'});
    fake('legacy-ai',{mode:'bot_practice',aiIdentityId:ai.id,whiteUserId:a.id,blackUserId:null,verificationLevel:'client_replay_unverified'});
    fake('invalidated',{status:'invalidated'});
    fake('custom',{isCustomPosition:true});
    fake('not-finished',{status:'active'});
    const expected={legacyUnverifiedGames:0,onlineStats:stats(1,1,2),onlineStatsByCategory:{bullet:stats(0,0,1),blitz:stats(1,0,0),rapid:stats(0,1,0),classical:stats(0,0,1)},sideStats:{white:stats(1,1,0),black:stats(0,0,2)}};
    expect(s.getOnlineStatsForUser(a.id)).toEqual(expected);
    expect(s.getCompetitiveStats(a.id)).toEqual(stats(1,0,1));
    const token=signAccessToken({sub:a.id,username:a.username,role:a.role,isGuest:false,tv:1},cfg.jwtSecret);
    const app=createApp(s,cfg);
    const self=await request(app).get('/api/v1/auth/me').set('Authorization','Bearer '+token).expect(200);
    const pub=await request(app).get(`/api/v1/profiles/${a.id}`).expect(200);
    for(const [key,value] of Object.entries(expected)){
      expect(self.body[key]).toEqual(value);expect(pub.body[key]).toEqual(value);
    }
    expect(pub.body.createdAt).toBe(a.createdAt);
    const before=structuredClone(s.ratings.get(a.id));
    const restored=new AscendraStore(cfg);hydrateStoreFromPayload(restored,structuredClone(serializeStorePayload(s)));
    expect(restored.getOnlineStatsForUser(a.id)).toEqual(expected);
    expect(restored.ratings.get(a.id)).toEqual(before); // No retroactive awards on restart.
    expect(restored.getRatingHistoryForUser(a.id).series.blitz).toHaveLength(1);
    expect(restored.getRatingHistoryForUser(a.id).series.classical).toHaveLength(1);
  });
});
