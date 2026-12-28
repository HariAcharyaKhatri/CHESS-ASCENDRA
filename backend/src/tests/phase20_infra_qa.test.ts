import { afterEach, describe, expect, it, vi } from 'vitest';
import request from 'supertest';
import sharp from 'sharp';
import * as auth from '../auth/authService.js';
import { createApp } from '../app.js';
import { loadConfig } from '../config/index.js';
import { AscendraStore } from '../store/inMemoryStore.js';
import { PostgresPersistence } from '../database/postgresPersistence.js';
import { MemoryAvatarStorage, type StoredAvatarRecord } from '../modules/avatars/avatarService.js';

const config=loadConfig();
const createFixture=()=>{
  const store=new AscendraStore(config);
  const user=store.createUser({username:'QualityFixture',email:'quality@example.test',password:'OldPassword123'});
  const token=auth.signAccessToken({sub:user.id,username:user.username,role:user.role,isGuest:false,tv:user.tokenVersion??1},config.jwtSecret);
  return {store,user,token};
};
function deferred<T=void>() {
  let resolve!: (v:T)=>void;
  const promise=new Promise<T>(r=>resolve=r);
  return {promise,resolve};
}
afterEach(()=>{vi.restoreAllMocks();vi.useRealTimers();});
describe('Phase 20 backend QA regressions',()=>{
  it('denies stale login verification after credential rotation',async()=>{
    const {store,user}=createFixture(), entered=deferred(), release=deferred<boolean>();
    vi.spyOn(auth,'verifyPasswordAsync').mockImplementationOnce(async()=>{entered.resolve();return release.promise;});
    const pending=request(createApp(store,config)).post('/api/v1/auth/login')
      .send({email:user.email,password:'OldPassword123'}).then(r=>r);
    await entered.promise;
    user.passwordHash='rotated';
    user.tokenVersion=(user.tokenVersion??1)+1;
    release.resolve(true);
    expect((await pending).status).toBe(401);
  });
  it('denies stale password change after another credential rotation',async()=>{
    const {store,user,token}=createFixture(), entered=deferred(), release=deferred<string>();
    vi.spyOn(auth,'verifyPasswordAsync').mockResolvedValueOnce(true);
    vi.spyOn(auth,'hashPasswordAsync').mockImplementationOnce(async()=>{entered.resolve();return release.promise;});
    const pending=request(createApp(store,config)).post('/api/v1/auth/change-password').set('Authorization','Bearer '+token)
      .send({currentPassword:'OldPassword123',newPassword:'NewPassword123'}).then(r=>r);
    await entered.promise;
    user.passwordHash='rotated';
    user.tokenVersion=(user.tokenVersion??1)+1;
    release.resolve('stale');
    expect((await pending).status).toBe(401);
    expect(user.passwordHash).toBe('rotated');
  });
  it('disallows joining a completed tournament',async()=>{
    const {store,token}=createFixture();
    const t=[...store.tournaments.values()][0];
    t.status='completed';
    await request(createApp(store,config)).post('/api/v1/tournaments/'+t.id+'/join').set('Authorization','Bearer '+token).expect(409);
    expect(t.participants).toHaveLength(0);
  });
  it('serializes account deletion against delayed avatar storage',async()=>{
    const {store,user,token}=createFixture();
    const entered=deferred(), release=deferred();
    const avatars=new MemoryAvatarStorage();
    const put=avatars.put.bind(avatars);
    vi.spyOn(avatars,'put').mockImplementationOnce(async (record:StoredAvatarRecord)=>{entered.resolve();await release.promise;await put(record);});
    const app=createApp(store,config,{avatarStorage:avatars});
    const png=await sharp({create:{width:64,height:64,channels:3,background:'#123456'}}).png().toBuffer();
    const uploading=request(app).put('/api/v1/profiles/me/avatar').set('Authorization','Bearer '+token).set('Content-Type','image/png').send(png).then(r=>r);
    await entered.promise;
    const remove=()=>request(app).post('/api/v1/account/delete').set('Authorization','Bearer '+token).send({confirmText:'DELETE',password:'OldPassword123'});
    await remove().expect(409);
    release.resolve();
    expect((await uploading).status).toBe(200);
    await remove().expect(200);
    expect(await avatars.get(user.id)).toBeNull();
    expect(store.users.get(user.id)?.status).toBe('deleted');
  });
  it('mirrors frozen ledger data and skips reviews already committed',async()=>{
    const {store,user}=createFixture();
    const opp=store.createUser({username:'OtherFixture',email:'other@example.test',password:'Password123'});
    const game=store.createOnlineMatch({mode:'ranked_online',timeCategory:'rapid',timeControlLabel:'10+0',initialSeconds:600,incrementSeconds:0,whiteUserId:user.id,blackUserId:opp.id});
    store.creditXp(user.id,3,'first',game.id);
    // Immutable review DTO; SQL fixture only needs record identity and match FK.
    store.gameReviews.set('review',{id:'review',matchId:game.id} as never);
    const db=new PostgresPersistence('postgres://test:test@localhost:5432/test');
    const calls:Array<{sql:string,args?:unknown[]}>=[]; let mutated=false;
    const query=async(sql:string,args?:unknown[])=>{
      calls.push({sql,args});
      if(!mutated&&sql==='BEGIN'){
        mutated=true;
        // Simulate a new settlement while the first transaction is awaiting SQL.
        store.creditXp(user.id,5,'later',game.id);
      }
      return {rows:[]};
    };
    Object.assign(db,{pool:{connect:async()=>({query,release:()=>{}}),end:async()=>{}}});
    await db.flush(store);
    expect(calls.filter(c=>c.sql.includes('INSERT INTO xp_transactions')).map(c=>c.args?.[3])).toEqual(['first']);
    expect(calls.filter(c=>c.sql.includes('INSERT INTO game_reviews'))).toHaveLength(1);
    calls.length=0;
    Object.assign(db,{needsFullSnapshot:true});
    await db.flush(store);
    expect(calls.filter(c=>c.sql.includes('INSERT INTO xp_transactions')).map(c=>c.args?.[3])).toEqual(['later']);
    expect(calls.filter(c=>c.sql.includes('INSERT INTO game_reviews'))).toHaveLength(0);
  });
  it('retries dirty persistence automatically after a transient flush failure',async()=>{
    const {store}=createFixture();
    vi.useFakeTimers();
    const db=new PostgresPersistence('postgres://test:test@localhost:5432/test');
    const flush=vi.spyOn(db,'flush').mockRejectedValueOnce(new Error('temporary')).mockResolvedValue();
    db.markDirty(store,true);
    await vi.advanceTimersByTimeAsync(150);
    expect(db.isConnected).toBe(false);
    expect(flush).toHaveBeenCalledTimes(1);
    await vi.advanceTimersByTimeAsync(1000);
    expect(flush).toHaveBeenCalledTimes(2);
    expect(db.isConnected).toBe(true);
    await db.close(store);
  });
});
