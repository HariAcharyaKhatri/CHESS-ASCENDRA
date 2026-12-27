import crypto from 'node:crypto';
import fs from 'node:fs';
import pg from 'pg';
import request from 'supertest';
import {afterAll,beforeAll,describe,expect,it,vi} from 'vitest';
import {loadConfig} from '../config/index.js';
import {AscendraStore} from '../store/inMemoryStore.js';
import {signAccessToken,hashResetToken} from '../auth/authService.js';
import type {UserRecord} from '../store/types.js';
import {createApp} from '../app.js';
import {createAdminSecurity,decodeAdminTotpSecret,totpAt,type AdminSecurity} from '../admin/security.js';
import {createEmailRecoveryMailer,overlayVerifiedEmailCommits} from '../admin/emailRecovery.js';
import {reserveEmailChange} from '../admin/emailReservation.js';
import {registerAdminOperations} from '../admin/operations.js';

const cfg=loadConfig(), secretText='GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';
const secret=decodeAdminTotpSecret(secretText)!;
const pwd='FixtureOnlyPassword123!';
const mkToken=(u:UserRecord)=>signAccessToken({sub:u.id,username:u.username,role:u.role,isGuest:u.isGuest,tv:u.tokenVersion},cfg.jwtSecret);
const api='/api/v1', adminBase=api+'/admin', playerBase=api+'/account/email-change';

describe('Phase 12 email recovery primitives',()=>{
  it('uses opt-in delivery and separate verification/previous-address notifications without exposing API keys',async()=>{
    expect(createEmailRecoveryMailer(undefined,'fixture@example.test')).toBeUndefined();
    const transport=vi.fn(async()=>new Response('',{status:200})) as unknown as typeof fetch;
    const sender=createEmailRecoveryMailer('fixture-provider-key','fixture@example.test',transport)!;
    const code=crypto.randomBytes(32).toString('base64url');
    await sender.sendVerification('new@example.test',code);await sender.sendPreviousNotice('old@example.test');
    const calls=(transport as unknown as ReturnType<typeof vi.fn>).mock.calls as Array<[string,RequestInit]>;
    expect(calls).toHaveLength(2);
    expect(JSON.parse(String(calls[0][1].body)).text).toContain(code);
    expect(JSON.parse(String(calls[1][1].body)).text).not.toContain(code);
    expect(JSON.parse(String(calls[1][1].body)).text).not.toContain('new@example.test');
  });
  it('serializes account ownership mutations and reserves the proposed address',()=>{
    const store=new AscendraStore(cfg);
    const u=store.createUser({username:'FixtureOld',email:'old@fixture.test',password:pwd});
    const guest=store.createUser({username:'FixtureGuest',isGuest:true});
    const existing=store.createPasswordResetRequest(u.email!);
    const release=reserveEmailChange(store,u.id,'new@fixture.test');
    try{
      expect(()=>store.createUser({username:'FixtureDuplicate',email:'NEW@fixture.test'})).toThrow('Email unavailable');
      expect(()=>store.upgradeGuest(guest.id,{username:'FixtureUpgrade',email:'new@fixture.test',passwordHash:'fixture'})).toThrow('Email unavailable');
      expect(()=>store.changePassword(u.id,pwd,'AnotherFixturePass123!')).toThrow('security update in progress');
      expect(store.createPasswordResetRequest(u.email!).issued).toBe(false);
      expect(()=>store.resetPasswordWithToken(existing.rawToken!,'AnotherFixturePass123!')).toThrow('security update in progress');
      expect(()=>store.deleteAndAnonymizeAccount(u.id,{confirmText:'DELETE',password:pwd})).toThrow('security update in progress');
    }finally{release();}
    expect(store.createUser({username:'FixtureDuplicate',email:'new@fixture.test'}).email).toBe('new@fixture.test');
  });
});

const dbUrl=process.env.PHASE12_ADMIN_TEST_DATABASE_URL;
const local=(()=>{try{return !!dbUrl&&['localhost','127.0.0.1','::1'].includes(new URL(dbUrl).hostname);}catch{return false;}})();
describe.skipIf(!local)('Phase 12 verified email PostgreSQL + actual REST integration',()=>{
  let pool:pg.Pool,schema:string,store:AscendraStore,admin:AdminSecurity;
  let app:ReturnType<typeof createApp>,owner:UserRecord,player:UserRecord,attacker:UserRecord,second:UserRecord;
  let ownerToken:string,adminToken:string,playerToken:string,attackerToken:string,now:number;
  const deliveries=new Map<string,string>(), previous:string[]=[];
  const env=()=>({ADMIN_OWNER_USER_ID:owner.id,ADMIN_TOTP_SECRET_BASE32:secretText});
  const auth=(r:request.Test,token=playerToken)=>r.set('Authorization','Bearer '+token);
  const elevated=(r:request.Test)=>auth(r,ownerToken).set('X-Ascendra-Admin-Session',adminToken);
  const code=()=>totpAt(secret,Math.floor(now/30_000));
  // Exact normalized user/token subset used by application persistence. No
  // production writes, only a unique isolated test schema.
  const persist=async()=>{
    for(const u of store.users.values()){
      await pool.query(`INSERT INTO users(id,player_code,username,email,password_hash,is_guest,role,status,token_version,email_verified)
        VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10) ON CONFLICT(id) DO UPDATE SET email=EXCLUDED.email,
         token_version=EXCLUDED.token_version,email_verified=EXCLUDED.email_verified,password_hash=EXCLUDED.password_hash,status=EXCLUDED.status`,
        [u.id,u.playerCode,u.username,u.email,u.passwordHash,u.isGuest,u.role,u.status,u.tokenVersion??1,u.emailVerified??false]);
    }
    for(const t of store.passwordResetTokens.values())await pool.query(`INSERT INTO password_reset_tokens(id,user_id,token_hash,expires_at,used_at,created_at)
      VALUES($1,$2,$3,$4,$5,$6) ON CONFLICT(id) DO UPDATE SET used_at=EXCLUDED.used_at`,[t.id,t.userId,t.tokenHash,t.expiresAt,t.usedAt,t.createdAt]);
  };
  beforeAll(async()=>{
    pool=new pg.Pool({connectionString:dbUrl,max:1,idleTimeoutMillis:0});
    schema='email_fixture_'+crypto.randomBytes(6).toString('hex');
    await pool.query('CREATE SCHEMA '+schema);await pool.query('SET search_path TO '+schema);
    // Use actual initial normalized base tables from migrations (pgcrypto
    // UUID default is built-in on supported PostgreSQL/PGlite versions).
    const dir=new URL('../database/migrations/',import.meta.url);
    for(const file of fs.readdirSync(dir).filter(f=>f.endsWith('.sql')).sort()){
      // PGlite fixture server must be created with pgcrypto extension available.
      await pool.query(fs.readFileSync(new URL(file,dir),'utf8'));
    }
    store=new AscendraStore(cfg);
    owner=store.createUser({username:'OwnerRecovery',email:'owner@fixture.test',password:pwd});
    player=store.createUser({username:'PlayerRecovery',email:'old@fixture.test',password:pwd});
    attacker=store.createUser({username:'OtherRecovery',email:'other@fixture.test',password:pwd});
    second=store.createUser({username:'SecondRecovery',email:'second@fixture.test',password:pwd});
    ownerToken=mkToken(owner);playerToken=mkToken(player);attackerToken=mkToken(attacker);
    await persist();
    now=Math.floor(Date.now()/30_000)*30_000+1000;
    admin=createAdminSecurity({store,config:cfg,pool,env:env(),now:()=>now});
    await admin.initialize();
    const ops=registerAdminOperations(admin,store,{ensurePersisted:persist,emailRecoveryMailer:{
      sendVerification:async(address,token)=>{deliveries.set(address,token);},
      sendPreviousNotice:async(address)=>{previous.push(address);throw new Error('fixture previous-address provider failure');},
    }});
    await ops.ready;
    app=createApp(store,cfg,{admin,adminPublicRouter:ops.publicRouter,ensurePersisted:persist});
    const login=await auth(request(app).post(adminBase+'/session'),ownerToken).send({code:code()});
    expect(login.status).toBe(201);adminToken=login.body.sessionToken;
    now+=30_000;
    expect((await elevated(request(app).post(adminBase+'/session/step-up')).send({code:code()})).status).toBe(200);
  },30_000);
  afterAll(async()=>{
    if(pool){
      if(schema)await pool.query('DROP SCHEMA IF EXISTS '+schema+' CASCADE');
      await pool.end();
    }
  },20_000);
  it('requires owner-reviewed case, actual account/session password ownership, and exact proposed address',async()=>{
    const newEmail='new@fixture.test';
    expect((await auth(request(app).post(adminBase+'/players/'+player.id+'/recovery'),attackerToken).send({reason:'unauthorized',newEmail})).status).toBe(403);
    const opened=await elevated(request(app).post(adminBase+'/players/'+player.id+'/recovery')).send({reason:'Verified account recovery fixture',newEmail});
    expect(opened.status).toBe(201);const id=opened.body.id;
    expect(opened.body.status).toBe('ownership_verification_required');
    const own=await auth(request(app).get(playerBase));expect(own.status).toBe(200);expect(own.body.items[0].newEmail).toBe(newEmail);
    const other=await auth(request(app).get(playerBase),attackerToken);expect(other.body.items).toEqual([]);
    expect((await auth(request(app).post(playerBase+'/'+id+'/authorize'),attackerToken).send({currentPassword:pwd,newEmail})).status).toBe(404);
    expect((await auth(request(app).post(playerBase+'/'+id+'/authorize')).send({currentPassword:'wrong-password',newEmail})).status).toBe(401);
    expect((await auth(request(app).post(playerBase+'/'+id+'/authorize')).send({currentPassword:pwd,newEmail:'not-reviewed@fixture.test'})).status).toBe(409);
    const sent=await auth(request(app).post(playerBase+'/'+id+'/authorize')).send({currentPassword:pwd,newEmail});
    expect(sent.status).toBe(200);expect(sent.body.status).toBe('provider_accepted');
    const token=deliveries.get(newEmail)!;expect(token).toMatch(/^[A-Za-z0-9_-]{43}$/);
    expect(JSON.stringify(sent.body)).not.toContain(token);
    expect(JSON.stringify((await elevated(request(app).get(adminBase+'/players/'+player.id+'/recovery'))).body)).not.toContain(token);
    const secretRow=(await pool.query('SELECT token_hash FROM admin_email_verifications WHERE case_id=$1',[id])).rows[0];
    expect(secretRow.token_hash).toBe(crypto.createHash('sha256').update(token).digest('hex'));
    expect(player.email).toBe('old@fixture.test');
    expect((await auth(request(app).post(playerBase+'/'+id+'/confirm'),attackerToken).send({token})).status).toBe(409);
    expect((await auth(request(app).post(playerBase+'/'+id+'/confirm')).send({token:crypto.randomBytes(32).toString('base64url')})).status).toBe(409);
    expect(Number((await pool.query('SELECT attempts FROM admin_email_verifications WHERE case_id=$1',[id])).rows[0].attempts)).toBe(1);

    // Existing old-mailbox password reset codes must become unusable.
    const reset=store.createPasswordResetRequest(player.email!);expect(reset.issued).toBe(true);await persist();
    const staleVersion=player.tokenVersion!,oldEmail=player.email!;
    const committed=await auth(request(app).post(playerBase+'/'+id+'/confirm')).send({token});
    expect(committed.status).toBe(200);expect(committed.body).toEqual({status:'completed',previousNoticeStatus:'failed',reauthenticationRequired:true});
    expect(previous).toEqual([oldEmail]);expect(player.email).toBe(newEmail);expect(player.emailVerified).toBe(true);
    expect(player.tokenVersion).toBe(staleVersion+1);expect(store.passwordResetTokens.get(hashResetToken(reset.rawToken!))?.usedAt).toBeTruthy();
    expect(()=>store.resetPasswordWithToken(reset.rawToken!,'AnotherFixturePassword123!')).toThrow('already been used');
    expect((await auth(request(app).get(api+'/auth/me'))).status).toBe(401);
    const newLogin=await request(app).post(api+'/auth/login').send({email:newEmail,password:pwd});
    expect(newLogin.status).toBe(200);playerToken=newLogin.body.token;
    expect((await request(app).post(api+'/auth/login').send({email:oldEmail,password:pwd})).status).toBe(401);
    expect((await auth(request(app).post(playerBase+'/'+id+'/confirm')).send({token})).status).toBe(409);

    // Simulate the actual persistence updater replaying a stale captured user
    // row and old reset-code row after the new email transaction committed.
    await pool.query('UPDATE users SET email=$2,email_verified=false,token_version=$3 WHERE id=$1',[player.id,oldEmail,staleVersion]);
    await pool.query('UPDATE password_reset_tokens SET used_at=NULL WHERE user_id=$1',[player.id]);
    const dbPlayer=(await pool.query('SELECT email,email_verified,token_version FROM users WHERE id=$1',[player.id])).rows[0];
    expect(dbPlayer.email).toBe(newEmail);expect(dbPlayer.email_verified).toBe(true);expect(Number(dbPlayer.token_version)).toBe(staleVersion+1);
    expect((await pool.query('SELECT used_at FROM password_reset_tokens WHERE user_id=$1',[player.id])).rows[0].used_at).toBeTruthy();

    // A stale runtime_state_sync snapshot is restored securely by startup overlay.
    player.email=oldEmail;player.emailVerified=false;player.tokenVersion=staleVersion;
    store.passwordResetTokens.get(hashResetToken(reset.rawToken!))!.usedAt=null;
    await overlayVerifiedEmailCommits(admin);
    expect(player.email).toBe(newEmail);expect(player.emailVerified).toBe(true);expect(player.tokenVersion).toBe(staleVersion+1);
    expect(store.passwordResetTokens.get(hashResetToken(reset.rawToken!))?.usedAt).toBeTruthy();
    expect((await pool.query('SELECT token_hash,completed_at,previous_notice_status FROM admin_email_verifications WHERE case_id=$1',[id])).rows[0]).toMatchObject({token_hash:null,previous_notice_status:'failed'});
  },20_000);

  it('checks duplicate email again at finalization after successful provider verification; admin cancellation invalidates token',async()=>{
    const newEmail='claimed@fixture.test';
    const opened=await elevated(request(app).post(adminBase+'/players/'+second.id+'/recovery')).send({reason:'Duplicate race fixture',newEmail});
    expect(opened.status).toBe(201);const id=opened.body.id,secondToken=mkToken(second);
    const sent=await auth(request(app).post(playerBase+'/'+id+'/authorize'),secondToken).send({currentPassword:pwd,newEmail});
    expect(sent.status).toBe(200);
    const claimed=store.createUser({username:'AddressClaimant',email:newEmail,password:pwd});
    await persist();
    const r=await auth(request(app).post(playerBase+'/'+id+'/confirm'),secondToken).send({token:deliveries.get(newEmail)});
    expect(r.status).toBe(409);expect(second.email).toBe('second@fixture.test');expect(claimed.email).toBe(newEmail);
    expect((await elevated(request(app).post(adminBase+'/players/'+second.id+'/recovery/'+id+'/cancel')).send({reason:'Do not transfer duplicate address'})).status).toBe(200);
    expect((await auth(request(app).post(playerBase+'/'+id+'/confirm'),secondToken).send({token:deliveries.get(newEmail)})).status).toBe(409);
  },20_000);

  it('invalidates pending verification after password change, expiration, and missing email provider',async()=>{
    const own=(r:request.Test,t:string)=>auth(r,t).set('X-Forwarded-For','198.51.100.27'); // isolated fixture network
    const start=async(address:string,password:string,token:string)=>{
      const opened=await elevated(request(app).post(adminBase+'/players/'+second.id+'/recovery')).send({reason:'Additional security fixture',newEmail:address});
      expect(opened.status).toBe(201);
      const id=opened.body.id;
      expect((await own(request(app).post(playerBase+'/'+id+'/authorize'),token).send({currentPassword:password,newEmail:address})).status).toBe(200);
      return {id,code:deliveries.get(address)!};
    };
    const before=mkToken(second),pending=await start('changed-password@fixture.test',pwd,before);
    const nextPassword='ChangedFixturePassword123!';
    store.changePassword(second.id,pwd,nextPassword);await persist();
    const after=mkToken(second);
    expect((await own(request(app).post(playerBase+'/'+pending.id+'/confirm'),before).send({token:pending.code})).status).toBe(401);
    expect((await own(request(app).post(playerBase+'/'+pending.id+'/confirm'),after).send({token:pending.code})).status).toBe(409);
    expect(second.email).toBe('second@fixture.test');
    expect((await elevated(request(app).post(adminBase+'/players/'+second.id+'/recovery/'+pending.id+'/cancel')).send({reason:'Fixture cancelled'})).status).toBe(200);
    const expired=await start('expired-proof@fixture.test',nextPassword,after);
    now+=31*60_000;
    expect((await own(request(app).post(playerBase+'/'+expired.id+'/confirm'),after).send({token:expired.code})).status).toBe(409);
    expect(second.email).toBe('second@fixture.test');
    // Removing email provider config must never silently authorize a change.
    const offlineAdmin=createAdminSecurity({store,config:cfg,pool,env:env(),now:()=>now});
    await offlineAdmin.initialize();
    const offlineOps=registerAdminOperations(offlineAdmin,store,{ensurePersisted:persist});
    await offlineOps.ready;
    const offlineApp=createApp(store,cfg,{admin:offlineAdmin,adminPublicRouter:offlineOps.publicRouter,ensurePersisted:persist});
    const listed=await own(request(offlineApp).get(playerBase),after);
    expect(listed.body.available).toBe(false);
    expect((await own(request(offlineApp).post(playerBase+'/'+expired.id+'/authorize'),after).send({currentPassword:nextPassword,newEmail:'expired-proof@fixture.test'})).body.code).toBe('EMAIL_RECOVERY_UNAVAILABLE');
    expect(second.email).toBe('second@fixture.test');
  },20_000);
});
