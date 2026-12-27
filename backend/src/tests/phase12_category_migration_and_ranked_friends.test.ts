import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { signAccessToken } from '../auth/authService.js';
import { hydrateStoreFromPayload, serializeStorePayload } from '../database/postgresPersistence.js';
import { classifyTimeControl, categoryRatingAfter } from '../modules/ratings/categoryRatings.js';
import { createInitialRating } from '../modules/ratings/glicko2.js';
import type { MatchRecord } from '../store/types.js';

function setup() {
  const cfg = structuredClone(loadConfig());
  const store = new AscendraStore(cfg);
  const a = store.createUser({username:'Phase12Alice',email:'alice@example.test',password:'StrongPassword124!'});
  const b = store.createUser({username:'Phase12Bob',email:'bob@example.test',password:'StrongPassword124!'});
  const mod = store.createUser({username:'Phase12Mod',role:'moderator'});
  store.friendships.get(a.id)!.add(b.id);store.friendships.get(b.id)!.add(a.id);
  const ai = [...store.aiIdentities.values()].find(i => i.active && Math.abs(i.calibratedStrengthElo-1200)<100)!;
  const auth = (user: typeof a) => 'Bearer ' + signAccessToken({sub:user.id,username:user.username,role:user.role,isGuest:false,tv:1},cfg.jwtSecret);
  const app = createApp(store,cfg);
  return {cfg,store,a,b,mod,ai,auth,app};
}
const playHuman = (f:ReturnType<typeof setup>,m:MatchRecord) => {
  if (m.status==='waiting_for_players') {
    f.store.markMatchPlayerReady(m.id,m.whiteUserId!); f.store.markMatchPlayerReady(m.id,m.blackUserId!);
  }
  f.store.applyOnlineMove(m.id,m.whiteUserId!,'e2e4');
  f.store.applyOnlineMove(m.id,m.blackUserId!,'e7e5');
  f.store.resignOnlineMatch(m.id,m.blackUserId!);
};

describe('Phase12 time categories, ranked friends and migration',()=>{
  it('uses base + 40 increments exact category boundaries and refuses client choice of pool',()=>{
    for(const [base,inc,cat] of [
      [179,0,'bullet'],[180,0,'blitz'],[599,0,'blitz'],[600,0,'rapid'],[3599,0,'rapid'],[3600,0,'classical'],
      [60,2,'bullet'],[120,2,'blitz'],[300,10,'rapid'],[1800,45,'classical'],
    ] as const) expect(classifyTimeControl(base,inc)).toBe(cat);
    const f=setup();
    const m=f.store.createOnlineMatch({mode:'ranked_online',timeCategory:'bullet',timeControlLabel:'2+2',initialSeconds:120,incrementSeconds:2,whiteUserId:f.a.id,blackUserId:f.b.id});
    expect(m.timeCategory).toBe('blitz');
    playHuman(f,m);
    expect(m.ratingSystem).toBe('category_v2');
    expect(f.store.getCategoryRating(f.a.id,'blitz').rating).toBeGreaterThan(1200);
    expect(f.store.getCategoryRating(f.a.id,'bullet').rating).toBe(1200);
  });
  it('ranked friend challenges and rooms require explicit acknowledgement and share a hard anti-farming cap',async()=>{
    const f=setup();
    f.store.config.economy.antiFarming.sameOpponentRankedGamesThreshold=1;
    const ch=await request(f.app).post('/api/v1/friends/'+f.b.id+'/challenge').set('Authorization',f.auth(f.a)).send({mode:'ranked',initialSeconds:180,incrementSeconds:2,timeControlLabel:'3+2'}).expect(201);
    expect(ch.body.mode).toBe('ranked');
    const path='/api/v1/friends/challenges/'+ch.body.id+'/respond';
    await request(f.app).post(path).set('Authorization',f.auth(f.b)).send({accept:true}).expect(409);
    const accepted=await request(f.app).post(path).set('Authorization',f.auth(f.b)).send({accept:true,mode:'ranked'}).expect(200);
    const m=f.store.matches.get(accepted.body.match.id)!;
    expect(m.origin).toBe('friend_challenge');expect(m.mode).toBe('ranked_online');
    playHuman(f,m);
    const inv=[...f.store.investigations.values()].find(i=>i.matchId===m.id)!;
    expect(inv).toBeTruthy();
    f.store.resolveInvestigation(f.mod.id,inv.id,'cleared','Legitimate game');
    expect(m.ratingScope).toBe('human_competitive');
    const after=f.store.getCategoryRating(f.a.id,'blitz').rating;
    const room=await request(f.app).post('/api/v1/rooms').set('Authorization',f.auth(f.a)).send({mode:'ranked',initialSeconds:600,incrementSeconds:5,timeControlLabel:'10+5'}).expect(201);
    const join='/api/v1/rooms/'+room.body.roomCode+'/join';
    await request(f.app).post(join).set('Authorization',f.auth(f.b)).send({}).expect(409);
    const joined=await request(f.app).post(join).set('Authorization',f.auth(f.b)).send({mode:'ranked'}).expect(200);
    const second=f.store.matches.get(joined.body.match.id)!;
    expect(second.origin).toBe('private_room');expect(second.mode).toBe('ranked_online');
    playHuman(f,second);
    const secondInv=[...f.store.investigations.values()].find(i=>i.matchId===second.id)!;
    f.store.resolveInvestigation(f.mod.id,secondInv.id,'cleared','Manual review');
    expect(second.ratingScope).toBe('unrated');
    expect(f.store.getCategoryRating(f.a.id,'rapid').rating).toBe(1200);
    expect(f.store.getCategoryRating(f.a.id,'blitz').rating).toBe(after);
  });
  it('replays only verified Phase11 settlements onto archived categories and restart is idempotent',()=>{
    const f=setup();
    const m=f.store.createOnlineMatch({mode:'ranked_online',timeCategory:'blitz',timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,whiteUserId:f.a.id,blackUserId:f.b.id});
    playHuman(f,m);
    const originalAfter=f.store.getCategoryRating(f.a.id,'blitz').rating;
    // Represent pre-Phase12 snapshot: archived categories and one verified Phase11 overall result.
    const old=f.store.ratings.get(f.a.id)!;const oldB=f.store.ratings.get(f.b.id)!;
    old.overall={...old.blitz};oldB.overall={...oldB.blitz};old.blitz={...createInitialRating(),rating:1425,gamesPlayed:8,rd:100};
    oldB.blitz=createInitialRating();old.rapid={...createInitialRating(),rating:1750,gamesPlayed:12,rd:70};
    m.ratingSystem='overall_v1';
    // Keep original historic category and delta but reclassify on effective time for migration.
    m.initialSeconds=300;m.incrementSeconds=10;m.timeCategory='blitz';m.timeControlLabel='5+10';
    const expected=categoryRatingAfter(old.rapid,oldB.rapid,1);
    const payload=structuredClone(serializeStorePayload(f.store));delete payload.ratingArchitectureVersion;
    const restored=new AscendraStore(f.cfg);hydrateStoreFromPayload(restored,payload);
    expect(restored.getCategoryRating(f.a.id,'blitz')).toEqual(old.blitz);
    expect(restored.getCategoryRating(f.a.id,'rapid')).toEqual(expected);
    expect(restored.ratings.get(f.a.id)!.overall?.rating).toBe(originalAfter);
    expect(restored.migratedCategoryRatingPoints).toHaveLength(2);
    expect(restored.matches.get(m.id)!.ratingSystem).toBe('overall_v1');
    expect(restored.getRatingHistoryForUser(f.a.id).series.rapid[0].source).toBe('phase11_replay');
    expect(restored.getRatingHistoryForUser(f.a.id).series.blitz).toHaveLength(0);
    const restarted=new AscendraStore(f.cfg);hydrateStoreFromPayload(restarted,structuredClone(serializeStorePayload(restored)));
    expect(restarted.getCategoryRating(f.a.id,'rapid')).toEqual(expected);
    expect(restarted.migratedCategoryRatingPoints).toEqual(restored.migratedCategoryRatingPoints);
    expect(restarted.categoryRatingMigrationBackups.get(f.a.id)?.original).toEqual(old);
  });
  it('missing overall history with no established category maps to one documented pool, never all four',()=>{
    const f=setup();
    f.store.ratings.get(f.a.id)!.overall={...createInitialRating(),rating:1570,gamesPlayed:20,rd:85};
    const payload=structuredClone(serializeStorePayload(f.store));delete payload.ratingArchitectureVersion;
    const restored=new AscendraStore(f.cfg);hydrateStoreFromPayload(restored,payload);
    expect(restored.getCategoryRating(f.a.id,'rapid').rating).toBe(1570);
    for(const c of ['bullet','blitz','classical'] as const)expect(restored.getCategoryRating(f.a.id,c).rating).toBe(1200);
    expect(restored.categoryRatingMigrationBackups.get(f.a.id)?.fallbackCategory).toBe('rapid');
  });
});
