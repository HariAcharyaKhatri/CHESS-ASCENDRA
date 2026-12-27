import { describe, expect, it } from 'vitest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { hydrateStoreFromPayload, serializeStorePayload } from '../database/postgresPersistence.js';
import { createInitialRating } from '../modules/ratings/glicko2.js';
import type { MatchRecord } from '../store/types.js';

const mate = ['e2e4','e7e5','d1h5','b8c6','f1c4','g8f6','h5f7'];
function setup() {
  const store = new AscendraStore(structuredClone(loadConfig()));
  const u = store.createUser({ username:'OverallAlice' });
  const v = store.createUser({ username:'OverallBob' });
  const ai = [...store.aiIdentities.values()].find(a => Math.abs(a.calibratedStrengthElo-1200)<30)!;
  return { store,u,v,ai };
}
function createAi(f: ReturnType<typeof setup>, color:'white'|'black'='white', mode:'ranked_online'|'casual_online'='ranked_online', ready=false) {
  return f.store.createOnlineAiMatch({mode,timeCategory:'blitz',timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,humanUserId:f.u.id,aiIdentityId:f.ai.id,color,requireReadiness:ready});
}
function playAi(f: ReturnType<typeof setup>, match:MatchRecord, moves=mate) {
  for (const [i,uci] of moves.entries()) {
    if ((i%2===0)===(match.playerColor==='white')) f.store.applyOnlineMove(match.id,f.u.id,uci);
    else f.store.applyOnlineAiMove(match.id,i,uci);
  }
}
describe('Phase 12 authoritative category rating',()=>{
  it('preserves distinct archived categories and never imports practice rating',()=>{
    const f=setup(),map=f.store.ratings.get(f.u.id)!;
    map.rapid={...createInitialRating(),rating:1401,rd:80,gamesPlayed:15};
    map.blitz={...createInitialRating(),rating:1590,rd:65,gamesPlayed:15};
    map.bullet={...createInitialRating(),rating:1900,rd:40,gamesPlayed:12};
    map.classical={...createInitialRating(),rating:2200,rd:65,gamesPlayed:15};
    map.overall={...map.blitz,rating:1700};
    f.store.profiles.get(f.u.id)!.aiPracticeRatings!.rapid.rating=2900;
    const archived=structuredClone(map);
    const payload=structuredClone(serializeStorePayload(f.store));
    delete payload.ratingArchitectureVersion;
    const restored=new AscendraStore(f.store.config);
    hydrateStoreFromPayload(restored,payload);
    expect(restored.ratings.get(f.u.id)).toEqual(archived);
    expect(restored.profiles.get(f.u.id)!.aiPracticeRatings!.rapid.rating).toBe(2900);
    expect(restored.getUserSummary(f.u.id).ratings.rapid).toEqual(archived.rapid);
    expect(restored.getUserSummary(f.u.id).ratings.blitz).toEqual(archived.blitz);
    expect(restored.categoryRatingMigrationBackups.get(f.u.id)?.original).toEqual(archived);
  });
  it('uses one pool within each category for ranked human and ranked AI; AI rating stays fixed',()=>{
    const f=setup(), start=f.store.getCategoryRating(f.u.id,'blitz').rating;
    const fixed=structuredClone(f.ai.ratings);
    const aiMatch=createAi(f,'white','ranked_online',true);
    expect(aiMatch.readyBlack).toBe(true);
    expect(f.store.markMatchPlayerReady(aiMatch.id,f.u.id).startedNow).toBe(true);
    expect(()=>f.store.createOnlineMatch({mode:'ranked_online',timeCategory:'rapid',timeControlLabel:'10+0',initialSeconds:600,incrementSeconds:0,whiteUserId:f.u.id,blackUserId:f.v.id})).toThrow();
    expect(()=>f.store.applyOnlineAiMove(aiMatch.id,0,'e2e4')).toThrow();
    f.store.applyOnlineMove(aiMatch.id,f.u.id,mate[0]);
    expect(()=>f.store.applyOnlineMove(aiMatch.id,f.u.id,mate[1])).toThrow();
    expect(()=>f.store.applyOnlineAiMove(aiMatch.id,0,mate[1])).toThrow();
    mate.slice(1).forEach((uci,i)=> i%2===0?f.store.applyOnlineAiMove(aiMatch.id,i+1,uci):f.store.applyOnlineMove(aiMatch.id,f.u.id,uci));
    expect(aiMatch.outcome).toBe('white_win');
    expect(aiMatch.ratingScope).toBe('human_competitive');
    expect(aiMatch.ratingSystem).toBe('category_v2');
    expect(aiMatch.ratingDeltaWhite).toBeGreaterThan(0);
    expect(aiMatch.ratingDeltaBlack).toBe(0);
    expect(f.ai.ratings).toEqual(fixed);
    expect(f.store.onlineProgression.get(f.u.id)!.verifiedRankedWins).toBe(0);
    const aiWin=f.store.getCategoryRating(f.u.id,'blitz').rating;
    expect(aiWin).toBeGreaterThan(start);
    f.store.finalizeOnlineMatch(aiMatch,'white_win','checkmate');
    expect(f.store.getCategoryRating(f.u.id,'blitz').rating).toBe(aiWin);
    const human=f.store.createOnlineMatch({mode:'ranked_online',timeCategory:'blitz',timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,whiteUserId:f.u.id,blackUserId:f.v.id});
    f.store.applyOnlineMove(human.id,f.u.id,'e2e4');
    f.store.applyOnlineMove(human.id,f.v.id,'e7e5');
    f.store.resignOnlineMatch(human.id,f.v.id);
    expect(human.whiteRatingBefore).toBe(aiWin);
    expect(f.store.getCategoryRating(f.u.id,'blitz').rating).toBeGreaterThan(aiWin);
    expect(f.store.getCategoryRating(f.v.id,'blitz').rating).toBeLessThan(start);
    expect(f.store.ratings.get(f.u.id)!.rapid.rating).toBe(start);
    expect(f.store.ratings.get(f.u.id)!.blitz.rating).toBeGreaterThan(aiWin);
    const summary = f.store.getUserSummary(f.u.id);
    expect(summary.ratings.rapid).toEqual(summary.ratings.overall);
    expect(summary.competitiveStats).toEqual({games:2,wins:2,losses:0,draws:0});
    expect(f.store.getRatingHistoryForUser(f.u.id).series.blitz).toHaveLength(2);
    expect(f.store.getRatingHistoryForUser(f.u.id).series.rapid).toHaveLength(0);
    expect(summary.competitiveStatsByCategory.blitz).toEqual({games:2,wins:2,losses:0,draws:0});
    expect(f.store.queryLeaderboard({timeCategory:'blitz',category:'humans'}).entries.find(e=>e.userId===f.u.id)?.rating).toBe(Math.round(summary.ratings.blitz.rating));
    expect(f.store.queryLeaderboard({timeCategory:'rapid',category:'humans'}).entries.find(e=>e.userId===f.u.id)).toBeUndefined();
    const restored=new AscendraStore(f.store.config);
    hydrateStoreFromPayload(restored,JSON.parse(JSON.stringify(serializeStorePayload(f.store))));
    expect(restored.getCategoryRating(f.u.id,'blitz')).toEqual(summary.ratings.blitz);
    expect(restored.getRatingHistoryForUser(f.u.id).series.blitz).toHaveLength(2);
  });
  it('rated AI loss decreases human rating; casual, aborted and engine timeout cannot increase it',()=>{
    const f=setup();const lost=createAi(f,'white');
    playAi(f,lost,['f2f3','e7e5','g2g4','d8h4']);
    expect(f.store.getCategoryRating(f.u.id,'blitz').rating).toBeLessThan(1200);
    const after=f.store.getCategoryRating(f.u.id,'blitz').rating;
    const casual=createAi(f,'white','casual_online');
    playAi(f,casual);
    expect(casual.ratingScope).toBe('unrated');
    expect(f.store.getCategoryRating(f.u.id,'blitz').rating).toBe(after);
    const early=createAi(f);
    f.store.resignOnlineMatch(early.id,f.u.id);
    expect(f.store.matches.has(early.id)).toBe(false);
    expect(f.store.getCategoryRating(f.u.id,'blitz').rating).toBe(after);
    const timed=createAi(f);
    f.store.applyOnlineMove(timed.id,f.u.id,'e2e4');
    f.store.applyOnlineAiMove(timed.id,1,'e7e5');
    f.store.applyOnlineMove(timed.id,f.u.id,'g1f3');
    timed.lastMoveAtMs=Date.now()-timed.blackTimeMs-1000;
    expect(f.store.claimOnlineTimeout(timed.id).aborted).toBe(true);
    expect(f.store.getCategoryRating(f.u.id,'blitz').rating).toBe(after);
  });
  it('legacy legal checkmate submissions with fresh idempotency keys remain unrated, AI statistics unchanged',()=>{
    const f=setup();
    const payload={aiIdentityId:f.ai.id,matchClassification:'HUMAN_VS_AI_FALLBACK' as const,timeCategory:'blitz' as const,timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,playerColor:'white' as const,uciMoves:mate,terminationReason:'checkmate',declaredResult:'win' as const,idempotencyKey:'legacy-forge-1'};
    const first=f.store.completeAiFallbackMatch(f.u.id,payload);
    const next=f.store.completeAiFallbackMatch(f.u.id,{...payload,idempotencyKey:'legacy-forge-2'});
    expect(first.match?.ratingScope).toBe('unrated');
    expect(next.match?.ratingScope).toBe('unrated');
    expect(f.store.getCategoryRating(f.u.id,'blitz').rating).toBe(1200);
    expect(f.ai.totalGames).toBe(0);
  });
  it('does not rate repeatedly farmed same opponent; preserves original AI and kingdom ratings',()=>{
    const f=setup();
    f.store.config.economy.antiFarming.sameOpponentRankedGamesThreshold=1;
    const a=createAi(f);playAi(f,a);
    const rating=f.store.getCategoryRating(f.u.id,'blitz').rating;
    const b=createAi(f);playAi(f,b);
    expect(b.ratingScope).toBe('unrated');
    expect(f.store.getCategoryRating(f.u.id,'blitz').rating).toBe(rating);
    const kingdom=f.store.startBotMatch(f.u.id,'bot_mochi_100','campaign');
    f.store.resignBotMatch(f.u.id,'bot_mochi_100',kingdom.match.id);
    expect(f.store.getCategoryRating(f.u.id,'blitz').rating).toBe(rating);
  });
  it('holds suspicious repeated quick resignations against AI; moderator clears exactly once',()=>{
    const f=setup(), mod=f.store.createUser({username:'OverallMod',role:'moderator'});
    f.store.config.economy.antiFarming.repeatedQuickLossCountThreshold=2;
    const first=createAi(f);
    playAi(f,first,['e2e4','e7e5']);
    f.store.resignOnlineMatch(first.id,f.u.id);
    expect(first.ratingScope).toBe('human_competitive');
    const before=f.store.getCategoryRating(f.u.id,'blitz').rating;
    const second=createAi(f);
    playAi(f,second,['e2e4','e7e5']);
    f.store.resignOnlineMatch(second.id,f.u.id);
    expect(second.fairPlayStatus).toBe('pending_verification');
    expect(second.ratingDeltaWhite).toBeNull();
    expect(f.store.getCategoryRating(f.u.id,'blitz').rating).toBe(before);
    expect(f.store.onlineProgression.get(f.u.id)!.pendingVerificationGames).toBe(1);
    const inv=[...f.store.investigations.values()].find(x=>x.matchId===second.id)!;
    f.store.resolveInvestigation(mod.id,inv.id,'cleared','reviewed');
    expect(second.ratingScope).toBe('human_competitive');
    expect(f.store.onlineProgression.get(f.u.id)!.pendingVerificationGames).toBe(0);
    const after=f.store.getCategoryRating(f.u.id,'blitz').rating;
    expect(after).toBeLessThan(before);
    f.store.resolveInvestigation(mod.id,inv.id,'cleared','retry');
    expect(f.store.getCategoryRating(f.u.id,'blitz').rating).toBe(after);
  });

});
