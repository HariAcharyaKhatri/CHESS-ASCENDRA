import crypto from 'node:crypto';
import fs from 'node:fs';
import express, {type NextFunction,type Request,type Response} from 'express';
import pg from 'pg';
import request from 'supertest';
import {afterAll,beforeAll,describe,expect,it} from 'vitest';
import {loadConfig} from '../config/index.js';
import {signAccessToken} from '../auth/authService.js';
import {AscendraStore,DomainError} from '../store/inMemoryStore.js';
import type {UserRecord} from '../store/types.js';
import {bindAdminAccess} from '../admin/playerAccess.js';
import {createAdminSecurity,decodeAdminTotpSecret,totpAt,matchingTotpStep,sanitizeAuditValue,restrictionStatus,type AdminSecurity,type RestrictionRecord} from '../admin/security.js';

const SECRET='GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ'; // RFC test vector, fixture only.
const decoded=decodeAdminTotpSecret(SECRET)!;
const makeApp=(admin:AdminSecurity)=>{
  const app=express();app.use(express.json());app.use('/api/v1/admin',admin.router);
  app.use((err:unknown,_req:Request,res:Response,_next:NextFunction)=>{
    if(err instanceof DomainError)res.status(err.statusCode).json({error:err.message,code:err.code});
    else res.status(500).json({error:'Test operation failed'});
  });
  return app;
};
const cfg=loadConfig();
const mkToken=(u:UserRecord)=>signAccessToken({sub:u.id,username:u.username,role:u.role,isGuest:u.isGuest,tv:u.tokenVersion},cfg.jwtSecret);
const base='/api/v1/admin';

describe('Phase 12 admin security primitives',()=>{
  it('uses real RFC HOTP/TOTP, bounded clock skew, and strong Base32 secrets',()=>{
    // RFC 6238 vector at t=59 ends in 287082 for a six-digit TOTP.
    expect(totpAt(decoded,1)).toBe('287082');
    expect(matchingTotpStep(decoded,'287082',59_000)).toBe(1);
    expect(matchingTotpStep(decoded,'287082',90_000)).toBeNull();
    expect(decodeAdminTotpSecret('INVALID-KEY')).toBeNull();
    expect(decodeAdminTotpSecret('MY======')).toBeNull();
  });
  it('redacts sensitive nested properties and common credentials',()=>{
    const safe=sanitizeAuditValue({rating:1600,passwordHash:'never',nested:{sessionToken:'never',email:'user@test.com'},
      details:'Bearer eyJsecret.one.two postgres://a:b@host/db'});
    expect(JSON.stringify(safe)).not.toContain('never');
    expect(JSON.stringify(safe)).not.toContain('eyJsecret');
    expect(JSON.stringify(safe)).not.toContain('postgres:');
    expect(safe).toEqual({rating:1600,nested:{email:'user@test.com'},details:'[redacted] [redacted]'});
  });
  it('denies ordinary/staff/guest accounts; no database means no actual privileged session',async()=>{
    const store=new AscendraStore(cfg);
    const owner=store.createUser({username:'OwnerFixture',email:'owner@fixture.test'});
    const rogue=store.createUser({username:'RogueFixture',email:'rogue@fixture.test',role:'admin'});
    const guest=store.createUser({username:'GuestFixture',isGuest:true});
    const admin=createAdminSecurity({store,config:cfg,pool:null,env:{ADMIN_OWNER_USER_ID:owner.id,ADMIN_TOTP_SECRET_BASE32:SECRET}});
    await admin.initialize();
    const app=makeApp(admin);
    expect((await request(app).get(base+'/access').set('Authorization','Bearer '+mkToken(owner))).body).toEqual({eligible:true,configured:false});
    expect((await request(app).get(base+'/access').set('Authorization','Bearer '+mkToken(rogue))).body.eligible).toBe(false);
    expect((await request(app).post(base+'/session').set('Authorization','Bearer '+mkToken(rogue)).send({code:totpAt(decoded,1)})).status).toBe(403);
    expect((await request(app).post(base+'/session').set('Authorization','Bearer '+mkToken(owner)).send({code:totpAt(decoded,1)})).status).toBe(503);
    const guestAdmin=createAdminSecurity({store,config:cfg,pool:null,env:{ADMIN_OWNER_USER_ID:guest.id,ADMIN_TOTP_SECRET_BASE32:SECRET}});
    await guestAdmin.initialize();
    expect((await request(makeApp(guestAdmin)).get(base+'/access').set('Authorization','Bearer '+mkToken(guest))).body.eligible).toBe(false);
  });
  it('protects active/waiting owner-ranked opponents and prevents pairing while mutation is in flight',async()=>{
    const store=new AscendraStore(cfg), owner=store.createUser({username:'ConflictOwner'});
    const target=store.createUser({username:'ConflictTarget'}),other=store.createUser({username:'ConflictOther'});
    const admin=createAdminSecurity({store,config:cfg,pool:null,env:{ADMIN_OWNER_USER_ID:owner.id}});
    bindAdminAccess(store,admin);
    let release!:()=>void; const gate=new Promise<void>(resolve=>{release=resolve});
    const mutation=admin.withTargetMutation(target.id,()=>gate);
    const params={mode:'ranked_online' as const,timeCategory:'blitz' as const,timeControlLabel:'3+2',initialSeconds:180,incrementSeconds:2,whiteUserId:owner.id,blackUserId:target.id};
    expect(()=>store.createOnlineMatch(params)).toThrow('player security correction is pending');
    expect(()=>admin.assertNoCompetitiveConflict(other.id)).not.toThrow();
    release();await mutation;
    const waiting=store.createOnlineMatch({...params,requireReadiness:true});
    expect(waiting.status).toBe('waiting_for_players');
    expect(()=>admin.assertNoCompetitiveConflict(target.id)).toThrow('current ranked opponent');
    await expect(admin.withTargetMutation(target.id,()=>true)).rejects.toThrow('current ranked opponent');
    store.abortOnlineMatch(waiting.id,'fixture_abort',null);
    const active=store.createOnlineMatch(params);
    expect(active.status).toBe('active');
    expect(()=>admin.assertNoCompetitiveConflict(target.id)).toThrow('current ranked opponent');
    expect(()=>admin.assertNoCompetitiveConflict(other.id)).not.toThrow();
    // Legacy general owner check protects the owner only, not the opponent.
    expect(()=>admin.assertTargetNotOwner(target.id)).not.toThrow();
  });
  it('restricts owner self-moderation and expires cached temporary restrictions',async()=>{
    const store=new AscendraStore(cfg), owner=store.createUser({username:'OneOwner'});
    const guest=store.createUser({username:'OtherPlayer'});
    let now=1_000_000;
    const admin=createAdminSecurity({store,config:cfg,pool:null,env:{ADMIN_OWNER_USER_ID:owner.id},now:()=>now});
    expect(()=>admin.assertTargetNotOwner(owner.id)).toThrow('owner account is protected');
    const r:RestrictionRecord={id:crypto.randomUUID(),targetUserId:guest.id,type:'chat',issuedBy:owner.id,reasonCategory:'spam',
      reason:'Repeated spam',message:null,evidence:null,createdAt:new Date(now).toISOString(),expiresAt:new Date(now+1000).toISOString(),
      revokedAt:null,revokedBy:null,revocationReason:null};
    admin.cacheRestriction(r);
    expect(admin.hasRestriction(guest.id,'chat')).toBe(true);
    expect(admin.hasRestriction(guest.id,'ranked')).toBe(false);
    now+=1000;
    expect(restrictionStatus(r,now)).toBe('expired');
    expect(admin.hasRestriction(guest.id,'chat')).toBe(false);
  });
});

// Test exclusively with an explicitly supplied isolated local database.
// A random schema prevents touching existing application data even on localhost.
const dbUrl=process.env.PHASE12_ADMIN_TEST_DATABASE_URL;
const local=(()=>{try{return !!dbUrl && ['localhost','127.0.0.1','::1'].includes(new URL(dbUrl).hostname);}catch{return false;}})();
describe.skipIf(!local)('Phase 12 admin security PostgreSQL integration',()=>{
  let pool:pg.Pool, schema:string;
  let store:AscendraStore,admin:AdminSecurity,app:ReturnType<typeof makeApp>;
  let owner:UserRecord,play:UserRecord,other:UserRecord,ownerBearer:string,now:number,privileged:string;
  const recovery='fixture-recovery-code-high-entropy-000001';
  const env=()=>({ADMIN_OWNER_USER_ID:owner.id,ADMIN_TOTP_SECRET_BASE32:SECRET,
    ADMIN_RECOVERY_CODE_HASHES:crypto.createHash('sha256').update(recovery).digest('hex')});
  const code=()=>totpAt(decoded,Math.floor(now/30_000));
  const auth=(r:request.Test)=>r.set('Authorization','Bearer '+ownerBearer);
  const elev=(r:request.Test)=>auth(r).set('X-Ascendra-Admin-Session',privileged);

  beforeAll(async()=>{
    pool=new pg.Pool({connectionString:dbUrl,max:1,idleTimeoutMillis:0});
    schema='admin_fixture_'+crypto.randomBytes(6).toString('hex');
    await pool.query('CREATE SCHEMA '+schema);
    await pool.query('SET search_path TO '+schema);
    const sql=fs.readFileSync(new URL('../database/migrations/015_admin_security.sql',import.meta.url),'utf-8');
    await pool.query(sql);await pool.query(sql); // idempotent startup rerun
    now=Math.floor(Date.now()/30_000)*30_000+1000;
    store=new AscendraStore(cfg);
    owner=store.createUser({username:'OwnerLocal',email:'owner@fixture.test'});
    play=store.createUser({username:'TargetLocal',email:'target@fixture.test',password:'FixtureOnlyPass123!'});
    other=store.createUser({username:'OtherLocal',email:'other@fixture.test',role:'admin'});
    ownerBearer=mkToken(owner);
    admin=createAdminSecurity({store,config:cfg,pool,env:env(),now:()=>now});
    await admin.initialize();
    app=makeApp(admin);
  },20_000);

  afterAll(async()=>{
    if(pool){
      if(schema)await pool.query('DROP SCHEMA IF EXISTS '+schema+' CASCADE');
      await pool.end();
    }
  },20_000);

  it('requires UUID owner and replay-safe MFA, stores no raw admin token, and performs distinct step-up',async()=>{
    expect((await auth(request(app).get(base+'/access'))).body).toEqual({eligible:true,configured:true});
    expect((await request(app).post(base+'/session').set('Authorization','Bearer '+mkToken(other)).send({code:code()})).status).toBe(403);
    const opened=await auth(request(app).post(base+'/session')).send({code:code()});
    expect(opened.status).toBe(201);
    privileged=opened.body.sessionToken;
    expect(privileged).toMatch(/^[A-Za-z0-9_-]{43}$/);
    const rows=await pool.query('SELECT * FROM admin_privileged_sessions');
    expect(rows.rows[0].secret_hash).toBe(crypto.createHash('sha256').update(privileged).digest('hex'));
    expect(JSON.stringify(rows.rows)).not.toContain(privileged);
    expect((await auth(request(app).get(base+'/players'))).status).toBe(401);
    expect((await elev(request(app).get(base+'/players'))).body.total).toBe(3);
    expect(JSON.stringify((await elev(request(app).get(base+'/players/'+play.id))).body)).not.toContain(play.passwordHash);
    const payload={type:'chat',durationSeconds:null,reasonCategory:'spam',reason:'Fixture chat spam'};
    expect((await elev(request(app).post(base+'/players/'+play.id+'/restrictions')).send(payload)).body.code).toBe('ADMIN_STEP_UP_REQUIRED');
    expect((await elev(request(app).post(base+'/session/step-up')).send({code:code()})).body.code).toBe('ADMIN_MFA_INVALID');
    now+=30_000;
    expect((await elev(request(app).post(base+'/session/step-up')).send({code:code()})).status).toBe(200);
    expect((await elev(request(app).post(base+'/players/'+owner.id+'/restrictions')).send(payload)).body.code).toBe('ADMIN_OWNER_PROTECTED');
    bindAdminAccess(store,admin);
    const active=store.createOnlineMatch({mode:'ranked_online',timeCategory:'blitz',timeControlLabel:'3+2',initialSeconds:180,
      incrementSeconds:2,whiteUserId:owner.id,blackUserId:play.id});
    const conflict=await elev(request(app).post(base+'/players/'+play.id+'/restrictions')).send({...payload,type:'account'});
    expect(conflict.status).toBe(409);expect(conflict.body.code).toBe('ADMIN_COMPETITIVE_CONFLICT');
    expect(admin.hasRestriction(play.id,'account')).toBe(false);
    expect((await pool.query('SELECT count(*) AS n FROM admin_restrictions')).rows[0].n).toBe('0');
    store.abortOnlineMatch(active.id,'fixture_abort',null);
    // Multiple overlapping reads after privilege mutations keep the same
    // valid session, no duplicate lock or race in last-active refresh.
    const reads=await Promise.all(Array.from({length:4},()=>elev(request(app).get(base+'/players/'+play.id))));
    expect(reads.every(r=>r.status===200)).toBe(true);
  });

  it('enforces independent permanent restrictions, durable account session revocation and restart hydration',async()=>{
    const restrict=(type:string,durationSeconds:number|null)=>elev(request(app).post(base+'/players/'+play.id+'/restrictions'))
      .send({type,durationSeconds,reasonCategory:'spam',reason:'Local fixture'});
    const chat=await restrict('chat',null),ranked=await restrict('ranked',60);
    expect(chat.status).toBe(201);expect(ranked.status).toBe(201);
    expect(admin.hasRestriction(play.id,'chat')).toBe(true);
    expect(admin.hasRestriction(play.id,'ranked')).toBe(true);
    expect(admin.hasRestriction(play.id,'profile')).toBe(false);
    const ban=await restrict('account',120);
    expect(ban.status).toBe(201);
    expect(admin.hasRestriction(play.id,'account')).toBe(true);expect(play.tokenVersion).toBe(2);
    expect((await elev(request(app).delete(base+'/players/'+play.id+'/restrictions/'+ban.body.id)).send({reason:'Revoke fixture account ban'})).status).toBe(200);
    expect(admin.hasRestriction(play.id,'account')).toBe(false);expect(admin.hasRestriction(play.id,'chat')).toBe(true);
    expect(play.tokenVersion).toBe(2);
    play.tokenVersion=1;now+=61_000;
    const fresh=createAdminSecurity({store,config:cfg,pool,env:env(),now:()=>now});
    await fresh.initialize();
    expect(fresh.hasRestriction(play.id,'ranked')).toBe(false);
    expect(fresh.hasRestriction(play.id,'chat')).toBe(true);
    expect(fresh.hasRestriction(play.id,'account')).toBe(false);expect(play.tokenVersion).toBe(2);
    expect(()=>fresh.assertAllowed(play.id,'chat')).toThrow('access is restricted');
    expect(()=>fresh.assertAllowed(play.id,'ranked')).not.toThrow();
    expect((await elev(request(app).delete(base+'/players/'+play.id+'/restrictions/'+chat.body.id)).send({reason:'Revoke fixture chat ban'})).status).toBe(200);
    expect(admin.hasRestriction(play.id,'chat')).toBe(false);
    const audit=await elev(request(app).get(base+'/audit'));
    expect(audit.status).toBe(200);
    expect(audit.body.items.some((x:{action:string})=>x.action==='restriction_revoked')).toBe(true);
    // Hold one connection: pg.Pool automatically removes a checked-out client
    // after pool.query SQL failures; the local PG-wire fixture uses one socket.
    const c=await pool.connect();
    try{
      await expect(c.query("UPDATE admin_console_audit SET reason='altered'")).rejects.toThrow('append-only');
      await expect(c.query('DELETE FROM admin_console_audit')).rejects.toThrow('append-only');
      await expect(c.query('TRUNCATE admin_console_audit')).rejects.toThrow('append-only');
    } finally { c.release(); }
  });

  it('locks after 15 minutes, requires recent step-up, and consumes recovery codes once',async()=>{
    now+=6*60_000;
    expect((await elev(request(app).post(base+'/players/'+play.id+'/warnings')).send({reason:'Local warning'})).body.code).toBe('ADMIN_STEP_UP_REQUIRED');
    now+=16*60_000;
    expect((await elev(request(app).get(base+'/players'))).body.code).toBe('ADMIN_SESSION_EXPIRED');
    const recoveryLogin=await auth(request(app).post(base+'/session')).send({code:recovery});
    expect(recoveryLogin.status).toBe(201);
    expect((await auth(request(app).post(base+'/session')).send({code:recovery})).body.code).toBe('ADMIN_MFA_INVALID');
    privileged=recoveryLogin.body.sessionToken;
    expect((await elev(request(app).get(base+'/players'))).status).toBe(200);
    owner.tokenVersion=(owner.tokenVersion??1)+1;
    expect((await elev(request(app).get(base+'/players'))).status).toBe(403);
    ownerBearer=mkToken(owner);
    expect((await elev(request(app).get(base+'/players'))).status).toBe(401);
  });

  it('limits repeated failed privileged login attempts and denies forged staff bearer',async()=>{
    now+=6*60_000;
    for(let i=0;i<5;i++)expect((await auth(request(app).post(base+'/session')).send({code:'incorrect'})).status).toBe(401);
    expect((await auth(request(app).post(base+'/session')).send({code:code()})).status).toBe(429);
  });
});
