import { describe, expect, it } from 'vitest';
import request from 'supertest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { createApp } from '../app.js';
import { signAccessToken } from '../auth/authService.js';
import { defaultRemoteSettings, getAdminRemoteConfig, opsState,applyKingdomOverride,remoteSettingsSchema } from '../admin/adminOpsState.js';

function fixture() {
  const config=loadConfig(),store=new AscendraStore(config);
  const u=store.createUser({username:'GrantTester',email:'grant@test.invalid',password:'SecureExample123!'});
  const bot=config.registry.bots[4], state=opsState(store);
  const base={userId:u.id,reason:'Recovery fixture',issuedBy:'owner',createdAt:new Date().toISOString(),revokedAt:null,revokedBy:null,revokeReason:null};
  return {config,store,u,bot,state,base};
}

describe('Phase 12 administrative entitlement overlays',()=>{
  it('manual army grant is visible and equippable but never overwrites normal earned ownership',async()=>{
    const {config,store,u,bot,state,base}=fixture();
    expect(store.listArmiesForUser(u.id).find(x=>x.armyId===bot.armyId)?.owned).toBe(false);
    state.grants.set('a',{id:'a',...base,kind:'army',resourceId:bot.armyId});
    expect(store.getSnapshot(u.id).ownedArmyIds.has(bot.armyId)).toBe(true);
    expect(store.getUserSummary(u.id).ownedArmyIds).toContain(bot.armyId);
    expect(store.listArmiesForUser(u.id).find(x=>x.armyId===bot.armyId)).toMatchObject({owned:true,manualGrant:true,ownershipDetails:null});
    expect(store.armyOwnership.get(u.id)?.has(bot.armyId)).toBe(false);
    const app=createApp(store,config),token=signAccessToken({sub:u.id,username:u.username,role:u.role,isGuest:false},config.jwtSecret);
    const equip=await request(app).put('/api/v1/armies/'+bot.armyId+'/equip').set('Authorization','Bearer '+token);
    expect(equip.status).toBe(200);
    // An independent later-earned path is still valid after revoking only
    // the manual entitlement.
    store.armyOwnership.get(u.id)!.set(bot.armyId,{armyId:bot.armyId,unlockPath:'conquest',acquiredAt:new Date().toISOString(),revoked:false,revokedReason:null});
    state.grants.delete('a');
    expect(store.listArmiesForUser(u.id).find(x=>x.armyId===bot.armyId)).toMatchObject({owned:true,manualGrant:false,ownershipDetails:{unlockPath:'conquest'}});
    expect(store.profiles.get(u.id)?.equippedArmyId).toBe(bot.armyId);
  });
  it('manual kingdom grant allows play without fabricating a completed conquest or bypassing online gate',()=>{
    const {store,config,u,state,base}=fixture();
    const bot=config.registry.bots.find(x=>x.requiredOnlineGamesGate>0)!;
    expect(()=>store.startBotMatch(u.id,bot.id,'practice')).toThrow();
    state.grants.set('k',{id:'k',...base,kind:'kingdom',resourceId:bot.id});
    expect(store.listBotsForUser(u.id).find(b=>b.id===bot.id)?.progress).toMatchObject({unlocked:true,manualUnlock:true,defeatedOnce:false,conquestWins:0});
    expect(store.getSnapshot(u.id).reachedBotIds.has(bot.id)).toBe(true);
    expect(store.botProgress.get(u.id)?.get(bot.id)?.unlocked).toBe(false);
    expect(store.startBotMatch(u.id,bot.id,'campaign','white',undefined,{skipOpeningMove:true}).forcedPracticeOnly).toBe(true);
    state.grants.delete('k');
    expect(store.listBotsForUser(u.id).find(b=>b.id===bot.id)?.progress.unlocked).toBe(false);
  });
  it('a revoked/manual-only army cannot be equipped, and grants stay user-scoped',async()=>{
    const {config,store,u,bot,state,base}=fixture();
    const second=store.createUser({username:'NoGrant',email:'nogrant@test.invalid',password:'SecureExample123!'});
    state.grants.set('a',{id:'a',...base,kind:'army',resourceId:bot.armyId});
    expect(store.getSnapshot(second.id).ownedArmyIds.has(bot.armyId)).toBe(false);
    state.grants.get('a')!.revokedAt=new Date().toISOString();
    const app=createApp(store,config),token=signAccessToken({sub:u.id,username:u.username,role:u.role,isGuest:false},config.jwtSecret);
    const equip=await request(app).put('/api/v1/armies/'+bot.armyId+'/equip').set('Authorization','Bearer '+token);
    expect(equip.status).toBe(403);
    expect(store.armyOwnership.get(u.id)?.has(bot.armyId)).toBe(false);
  });
  it('Kingdom override changes real gate and purchase price without revoking earned armies',()=>{
    const {store,config,u}=fixture();
    const bot=config.registry.bots[0];
    store.armyOwnership.get(u.id)!.set(bot.armyId,{armyId:bot.armyId,unlockPath:'conquest',acquiredAt:new Date().toISOString(),revoked:false,revokedReason:null});
    applyKingdomOverride(store,bot.id,{enabled:false,armyAvailable:false,requiredConquestWins:2,
      requiredOnlineGamesGate:50,pointsPrice:42,veteranGamesRequired:10,veteranWinsRequired:5});
    const list=store.listBotsForUser(u.id).find(b=>b.id===bot.id)!;
    expect(list.enabled).toBe(false);expect(list.pointsPrice).toBe(42);expect(list.gate.requiredOnlineGames).toBe(50);
    expect(list.progress.unlocked).toBe(true);
    expect(list.progress.armyOwned).toBe(true);
    expect(()=>store.startBotMatch(u.id,bot.id,'practice')).toThrow('temporarily unavailable');
    const army=store.listArmiesForUser(u.id).find(a=>a.armyId===bot.armyId)!;
    expect(army.owned).toBe(true);expect(army.available).toBe(false);expect(army.unlockEvaluation.canUnlockAnyPath).toBe(false);
  });
  it('manual relic is a distinct visible cosmetic and cannot fabricate earned ranked wins',()=>{
    const {store,u,state,base}=fixture(),before=store.getPublicHumanProfile(u.id,u.id);
    state.grants.set('relic',{id:'relic',...base,kind:'relic',resourceId:'relic_diamond'});
    expect(store.getUserSummary(u.id).grantedRelics[0]).toMatchObject({id:'relic_diamond',provenance:'admin_granted'});
    const profile=store.getPublicHumanProfile(u.id,u.id);
    expect(profile.grantedRelics).toHaveLength(1);
    expect(profile.equippedRelic).toEqual(before.equippedRelic);
    expect(profile.onlineProgression.verifiedRankedWins).toBe(before.onlineProgression.verifiedRankedWins);
    state.grants.delete('relic');
    expect(store.getUserSummary(u.id).grantedRelics).toHaveLength(0);
    expect(store.getPublicHumanProfile(u.id,u.id).equippedRelic).toEqual(before.equippedRelic);
  });
  it('unrelated settings updates do not erase a saved online reward override',()=>{
    const existing=remoteSettingsSchema.parse({...defaultRemoteSettings,onlineRewardOverrides:{blitz:{
      winXp:100,drawXp:40,lossXpMin:5,lossXpMax:20,winAp:8,drawAp:0,lossAp:0
    }}});
    const patch=remoteSettingsSchema.partial().parse({voiceChessEnabled:false});
    expect(Object.keys(patch)).toEqual(['voiceChessEnabled']);
    expect(remoteSettingsSchema.parse({...existing,...patch}).onlineRewardOverrides.blitz?.winXp).toBe(100);
    expect(remoteSettingsSchema.partial().parse({})).toEqual({});
  });
  it('automatic fair play compensation does not duplicate an earlier full manual refund',()=>{
    const {store,u}=fixture();
    const opponent=store.createUser({username:'RefundOpponent'});
    const moderator=store.createUser({username:'RefundModerator',role:'moderator'});
    const m=store.createOnlineMatch({mode:'ranked_online',timeCategory:'blitz',timeControlLabel:'3+2',
      initialSeconds:180,incrementSeconds:2,whiteUserId:opponent.id,blackUserId:u.id});
    const moves=['e2e4','e7e5','g1f3','b8c6','f1c4','g8f6','d2d3','f8c5'];
    moves.forEach((uci,i)=>store.applyOnlineMove(m.id,i%2===0?opponent.id:u.id,uci));
    store.resignOnlineMatch(m.id,u.id);
    if(m.fairPlayStatus==='pending_verification'){
      for(const inv of [...store.investigations.values()].filter(x=>x.matchId===m.id))
        store.resolveInvestigation(moderator.id,inv.id,'cleared','Verified fixture');
    }
    const delta=m.ratingDeltaBlack;expect(delta).not.toBeNull();expect(delta!).toBeLessThan(0);
    const rating=store.getCategoryRating(u.id,'blitz');rating.rating+=Math.abs(delta!);
    const before=rating.rating;
    store.logAudit(moderator.id,'rating_refund_admin','user',u.id,{matchId:m.id,timeCategory:'blitz',delta:Math.abs(delta!)});
    store.investigations.set('manual-fp-fixture',{id:'manual-fp-fixture',userId:opponent.id,matchId:m.id,triggerReason:'Fixture review',
      signals:[],riskScore:50,status:'open',resolutionNotes:null,createdAt:new Date().toISOString(),resolvedAt:null});
    store.resolveInvestigation(moderator.id,'manual-fp-fixture','sanctioned','Confirmed fixture');
    expect(store.getCategoryRating(u.id,'blitz').rating).toBe(before);
    expect(store.auditLogs.some(a=>a.action==='rating_refund_fair_play'&&a.entityId===u.id)).toBe(false);
  });
  it('remote settings start safe and are isolated to each server store',()=>{
    const one=fixture(),two=fixture();
    expect(getAdminRemoteConfig(one.store)).toEqual(defaultRemoteSettings);
    opsState(one.store).settings={...defaultRemoteSettings,registrationEnabled:false,aiFallbackWaitSeconds:10};
    expect(getAdminRemoteConfig(two.store)).toEqual(defaultRemoteSettings);
    expect(getAdminRemoteConfig(one.store).registrationEnabled).toBe(false);
  });
});
