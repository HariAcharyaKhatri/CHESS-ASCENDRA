import { describe,expect,it } from 'vitest';
import request from 'supertest';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { AdminSecurity } from '../admin/security.js';
import { bindAdminAccess } from '../admin/playerAccess.js';
import { ownerEntitlements, relicCatalogue } from '../admin/adminOpsState.js';
import { createApp } from '../app.js';
import { signAccessToken } from '../auth/authService.js';

describe('Phase 14 immutable owner access',()=>{
  it('grants all catalogue cosmetics and practice access exclusively to configured owner, without forged progression',async()=>{
    const config=loadConfig(),store=new AscendraStore(config);
    const owner=store.createUser({username:'OwnerFixture',email:'owner@fixture.invalid',password:'SafePassword123!'});
    const outsider=store.createUser({username:'UnrelatedFixture',email:'unrelated@fixture.invalid',password:'SafePassword123!'});
    const admin=new AdminSecurity({store,config,pool:null,env:{ADMIN_OWNER_USER_ID:owner.id}});
    const app=createApp(store,config,{admin});
    const token=(user:typeof owner,role=user.role)=>'Bearer '+signAccessToken({sub:user.id,username:user.username,role,isGuest:false},config.jwtSecret);
    const ownerAuth=token(owner), outsiderAuth=token(outsider,'admin');
    const high=config.registry.bots.find(b=>b.requiredOnlineGamesGate>0)!;
    const before=store.getUserSummary(owner.id);
    const self=await request(app).get('/api/v1/auth/me').set('Authorization',ownerAuth);
    expect(self.status).toBe(200);
    expect(self.body.ownerEntitlements.kingdomIds).toHaveLength(config.registry.bots.length);
    expect(self.body.ownedArmyIds).toHaveLength(config.registry.bots.length);
    expect(self.body.ownerEntitlements.relicIds).toHaveLength(relicCatalogue().filter(r=>r.requiredVerifiedWins>0).length);
    expect(self.body.grantedRelics).toHaveLength(self.body.ownerEntitlements.relicIds.length);
    const bots=await request(app).get('/api/v1/bots').set('Authorization',ownerAuth);
    expect(bots.status).toBe(200);
    expect(bots.body.bots.every((b:any)=>b.progress.unlocked&&b.progress.armyOwned)).toBe(true);
    const highRow=bots.body.bots.find((b:any)=>b.id===high.id);
    expect(highRow.progress).toMatchObject({ownerUnlock:true,ownerArmyGrant:true,earnedUnlocked:false,earnedArmyOwned:false,defeatedOnce:false,conquestWins:0});
    expect(highRow.playModeAllowed).toBe('practice_only');
    expect((await request(app).put('/api/v1/armies/'+high.armyId+'/equip').set('Authorization',ownerAuth)).status).toBe(200);
    const other=await request(app).get('/api/v1/auth/me').set('Authorization',outsiderAuth);
    expect(other.body.ownerEntitlements).toBeNull();
    expect(other.body.ownedArmyIds).not.toContain(high.armyId);
    expect((await request(app).put('/api/v1/armies/'+high.armyId+'/equip').set('Authorization',outsiderAuth).send({ownerEntitlements:true})).status).toBe(403);
    const match=store.startBotMatch(owner.id,high.id,'campaign','white',undefined,{skipOpeningMove:true});
    expect(match.forcedPracticeOnly).toBe(true);
    expect(match.match.isRewardEligible).toBe(false);
    expect(()=>store.startBotMatch(outsider.id,high.id,'practice')).toThrow('Defeat the previous');
    expect(store.armyOwnership.get(owner.id)?.has(high.armyId)).toBe(false);
    expect(store.botProgress.get(owner.id)?.get(high.id)?.unlocked).toBe(false);
    const after=store.getUserSummary(owner.id);
    expect(after.ratings).toEqual(before.ratings);
    expect(after.profile.totalXp).toBe(before.profile.totalXp);
    expect(after.profile.apBalance).toBe(before.profile.apBalance);
    expect(after.onlineProgression).toEqual(before.onlineProgression);
    expect(after.titles).toEqual(before.titles);
    const publicOwner=await request(app).get('/api/v1/profiles/'+owner.id).set('Authorization',outsiderAuth);
    expect(publicOwner.status).toBe(200);expect(publicOwner.body.ownerEntitlements).toBeUndefined();
    expect((await request(app).post('/api/v1/account/delete').set('Authorization',ownerAuth).send({password:'SafePassword123!',confirmText:'DELETE'})).body.code).toBe('ADMIN_OWNER_PROTECTED');
    expect(()=>admin.assertTargetNotOwner(owner.id)).toThrow('owner account is protected');
    expect(()=>admin.assertTargetNotOwner(outsider.id)).not.toThrow();
    expect((await request(app).get('/api/v1/admin/players').set('Authorization',ownerAuth)).status).not.toBe(200);
    // Changing server configuration removes only the previous owner's overlay.
    const otherAdmin=new AdminSecurity({store,config,pool:null,env:{ADMIN_OWNER_USER_ID:outsider.id}});
    bindAdminAccess(store,otherAdmin);
    expect(ownerEntitlements(store,owner.id)).toBeNull();
    expect(ownerEntitlements(store,outsider.id)?.armyIds).toContain(high.armyId);
    owner.status='banned';
    bindAdminAccess(store,admin);
    expect(ownerEntitlements(store,owner.id)).toBeNull(); // no fair-play status bypass
  });
  it('ignores only stale administrative restrictions on owner and never bypasses account status or token auth',async()=>{
    const config=loadConfig(),store=new AscendraStore(config);
    const owner=store.createUser({username:'OwnerAuthFixture',email:'authowner@fixture.invalid',password:'SafePassword123!'});
    const other=store.createUser({username:'OtherAuthFixture',email:'authother@fixture.invalid',password:'SafePassword123!'});
    const admin=new AdminSecurity({store,config,pool:null,env:{ADMIN_OWNER_USER_ID:owner.id}});
    const app=createApp(store,config,{admin});
    for(const user of [owner,other])admin.cacheRestriction({
      id:'row-'+user.id,targetUserId:user.id,issuedBy:other.id,type:'account',reasonCategory:'other',reason:'stale test only',message:null,evidence:null,
      createdAt:new Date().toISOString(),expiresAt:null,revokedAt:null,revokedBy:null,revocationReason:null});
    const token=(u:typeof owner)=>'Bearer '+signAccessToken({sub:u.id,username:u.username,role:u.role,isGuest:false},config.jwtSecret);
    expect(admin.hasRestriction(owner.id,'account')).toBe(false);
    expect(admin.hasRestriction(other.id,'account')).toBe(true);
    expect((await request(app).get('/api/v1/auth/me').set('Authorization',token(owner))).status).toBe(200);
    expect((await request(app).get('/api/v1/auth/me').set('Authorization',token(other))).status).toBe(401);
    expect((await request(app).get('/api/v1/auth/me')).status).toBe(401);
    owner.status='banned';
    expect((await request(app).get('/api/v1/auth/me').set('Authorization',token(owner))).status).toBe(401);
  });
});
