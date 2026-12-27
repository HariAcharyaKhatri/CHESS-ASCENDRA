import crypto from 'node:crypto';
import type { Request, Response, NextFunction, Router } from 'express';
import type { Pool, PoolClient } from 'pg';
import { z } from 'zod';
import type { AscendraStore } from '../store/inMemoryStore.js';
import { DomainError } from '../store/inMemoryStore.js';
import { MAX_PASSWORD_LENGTH, verifyAccessToken, verifyPasswordAsync } from '../auth/authService.js';
import type { UserRecord } from '../store/types.js';
import { createExpressRateLimiter } from '../security/rateLimiter.js';
import type { RedisCoordinator } from '../database/redisCoordinator.js';
import type { AdminSecurity } from './security.js';
import { assertEmailNotReserved,reserveEmailChange } from './emailReservation.js';
export { assertEmailNotReserved,assertNoEmailChangeInProgress } from './emailReservation.js';

const MIN_RESEND_MS=3*60_000;
const TTL_MS=30*60_000;
const MAX_CODE_ATTEMPTS=5;
const uuid=z.string().uuid();
const reason=z.string().trim().min(1).max(1000);
const email=z.string().trim().toLowerCase().email().max(254);
const sha=(value:string)=>crypto.createHash('sha256').update(value).digest('hex');
const sameHash=(a:string,b:string)=>a.length===b.length && crypto.timingSafeEqual(Buffer.from(a),Buffer.from(b));
const iso=(value:unknown)=>value==null?null:new Date(value as string | Date).toISOString();

export interface EmailRecoveryMailer {
  sendVerification:(newEmail:string,code:string)=>Promise<void>;
  sendPreviousNotice:(previousEmail:string)=>Promise<void>;
}
export interface EmailRecoveryDependencies {
  emailRecoveryMailer?:EmailRecoveryMailer;
  ensurePersisted?:()=>Promise<void>;
  redis?:RedisCoordinator;
}

/** Real opt-in transactional sender. A successful call means provider accepted
 * the request, not a guarantee that the recipient inbox has received mail. */
export function createEmailRecoveryMailer(apiKey:string|undefined,from:string|undefined,transport:typeof fetch=fetch):EmailRecoveryMailer|undefined {
  const key=apiKey?.trim(), sender=from?.trim();
  if(!key||!sender)return undefined;
  const send=async(to:string,subject:string,text:string)=>{
    const response=await transport('https://api.resend.com/emails',{
      method:'POST',headers:{Authorization:`Bearer ${key}`,'Content-Type':'application/json'},
      body:JSON.stringify({from:sender,to:[to],subject,text}),signal:AbortSignal.timeout(10_000),
    });
    if(!response.ok)throw new Error('Recovery email provider failed');
  };
  return {
    sendVerification:(address,code)=>send(address,'Verify your Chess Ascendra email change',
      `Your one-time email verification code is:\n\n${code}\n\nEnter it while signed in to the original Chess Ascendra account under Help & Support. It expires in 30 minutes. If you did not request this change, ignore this email.`),
    sendPreviousNotice:(address)=>send(address,'Chess Ascendra email changed',
      'The registered email on your Chess Ascendra account was changed after account ownership and the new address were verified. Existing sessions have been revoked. If you did not authorize this, contact Ascendra Help & Support immediately.'),
  };
}


function sameAccount(user:UserRecord|undefined,version:number,oldEmail:string|null):boolean {
  return Boolean(user&&user.status==='active'&&!user.isGuest&&user.email?.toLowerCase()===oldEmail?.toLowerCase()&&
    (user.tokenVersion??1)===version&&user.passwordHash);
}

function checkNewAddress(store:AscendraStore,uid:string,address:string):void {
  assertEmailNotReserved(store,address,uid);
  if([...store.users.values()].some(u=>u.id!==uid&&u.email?.toLowerCase()===address))
    throw new DomainError(409,'Proposed email is unavailable','EMAIL_EXISTS');
}

async function transaction<T>(pool:Pool,fn:(c:PoolClient)=>Promise<T>):Promise<T>{
  const c=await pool.connect();
  try{await c.query('BEGIN');const out=await fn(c);await c.query('COMMIT');return out;}
  catch(e){await c.query('ROLLBACK').catch(()=>undefined);throw e;}
  finally{c.release();}
}

function recoveryCase(row:Record<string,unknown>){
  return {id:String(row.id),newEmail:row.new_email??null,status:String(row.status),
    expiresAt:iso(row.expires_at),providerStatus:row.provider_status??null,
    previousNoticeStatus:row.previous_notice_status??null,createdAt:iso(row.created_at),
    ownershipVerifiedAt:iso(row.ownership_verified_at),completedAt:iso(row.completed_at)};
}

export async function overlayVerifiedEmailCommits(admin:AdminSecurity):Promise<void>{
  if(!admin.pool)return;
  const latest=await admin.pool.query(`SELECT DISTINCT ON (user_id) user_id,new_email,token_version,committed_at
    FROM admin_verified_email_commits ORDER BY user_id,sequence DESC`);
  for(const row of latest.rows){
    const u=admin.store.users.get(String(row.user_id));
    if(!u || u.status==='deleted' || u.isGuest)continue;
    u.email=String(row.new_email);u.emailVerified=true;
    admin.applyTokenFloor(u.id,Number(row.token_version));
    const since=Date.parse(iso(row.committed_at)!);
    for(const tok of admin.store.passwordResetTokens.values()){
      if(tok.userId===u.id && Date.parse(tok.createdAt)<=since && !tok.usedAt)tok.usedAt=iso(row.committed_at);
    }
  }
}

/** Register owner-reviewed and player-consented email recovery. The admin can
 * open/cancel a case but has no API that approves ownership or changes email. */
export function registerEmailRecovery(admin:AdminSecurity,store:AscendraStore,publicRouter:Router,deps:EmailRecoveryDependencies={}){
  const configured=Boolean(deps.emailRecoveryMailer&&admin.configured);
  const ready=overlayVerifiedEmailCommits(admin);
  const wrap=(fn:(req:Request,res:Response)=>Promise<unknown>)=>(req:Request,res:Response,next:NextFunction)=>{
    void ready.then(()=>admin.withPlayerMutation(req,()=>fn(req,res))).catch(next);
  };
  const playerAuth=(req:Request)=>{
    const h=req.get('authorization')??'';
    if(!h.startsWith('Bearer ')||h.length>4096)throw new DomainError(401,'Sign in required');
    try {
      const tok=verifyAccessToken(h.slice(7),store.config.jwtSecret),u=store.users.get(tok.sub);
      if(!u||u.isGuest||u.status!=='active'||!u.email||!u.passwordHash||tok.isGuest||
        (u.tokenVersion??1)!==(tok.tv??1)||admin.hasRestriction(u.id,'account')||admin.isOwner(u.id))
        throw new Error('Unavailable');
      return {u,version:tok.tv??1,oldEmail:u.email.toLowerCase()};
    }catch{throw new DomainError(401,'An active registered account session is required','ACCOUNT_UNAVAILABLE');}
  };
  const requireRecovery=()=>{if(!configured)throw new DomainError(503,'Verified email delivery is not configured','EMAIL_RECOVERY_UNAVAILABLE');return admin.requireDb();};
  const authorizeLimiter=createExpressRateLimiter({name:'email_change_authorize',maxRequests:5,windowMs:15*60_000,redis:deps.redis});
  const confirmLimiter=createExpressRateLimiter({name:'email_change_confirm',maxRequests:15,windowMs:15*60_000,redis:deps.redis});
  const caseSelect=`SELECT c.id,c.user_id,c.new_email,c.status,c.created_at,v.provider_status,v.previous_notice_status,v.expires_at,v.ownership_verified_at,v.completed_at
    FROM admin_recovery_cases c LEFT JOIN admin_email_verifications v ON v.case_id=c.id`;

  publicRouter.get('/account/email-change',wrap(async(req,res)=>{
    const {u}=playerAuth(req);
    res.setHeader('Cache-Control','no-store');
    if(!admin.pool)return res.json({available:false,items:[]});
    const rows=await admin.pool.query(`${caseSelect} WHERE c.user_id=$1 ORDER BY c.created_at DESC LIMIT 20`,[u.id]);
    return res.json({available:configured,items:rows.rows.map(recoveryCase)});
  }));

  publicRouter.post('/account/email-change/:caseId/authorize',authorizeLimiter,wrap(async(req,res)=>{
    const auth=playerAuth(req), db=requireRecovery(), cid=uuid.parse(req.params.caseId);
    const b=z.object({currentPassword:z.string().min(1).max(MAX_PASSWORD_LENGTH),newEmail:email}).strict().parse(req.body);
    const valid=auth.u.passwordHash?await verifyPasswordAsync(b.currentPassword,auth.u.passwordHash):false;
    if(!valid)throw new DomainError(401,'Current password is incorrect','INVALID_CREDENTIALS');
    // A stale session or altered account during password verification is not proof.
    if(!sameAccount(store.users.get(auth.u.id),auth.version,auth.oldEmail))throw new DomainError(401,'Account changed; sign in again');
    if(b.newEmail===auth.oldEmail)throw new DomainError(409,'Choose a different email address');
    checkNewAddress(store,auth.u.id,b.newEmail);
    const code=crypto.randomBytes(32).toString('base64url'), digest=sha(code), now=new Date(admin.now()), expires=new Date(now.getTime()+TTL_MS);
    await transaction(db,async c=>{
      const cases=await c.query('SELECT * FROM admin_recovery_cases WHERE id=$1 AND user_id=$2 FOR UPDATE',[cid,auth.u.id]);
      const row=cases.rows[0];
      if(!row||!['ownership_verification_required','email_verification_pending'].includes(row.status))throw new DomainError(404,'Open recovery case not found');
      if(typeof row.new_email!=='string'||row.new_email.toLowerCase()!==b.newEmail)throw new DomainError(409,'Email does not match the reviewed recovery case');
      const previous=await c.query('SELECT ownership_verified_at,provider_status FROM admin_email_verifications WHERE case_id=$1',[cid]);
      if(previous.rows[0]&&Date.parse(iso(previous.rows[0].ownership_verified_at)!)>now.getTime()-MIN_RESEND_MS)
        throw new DomainError(429,'Please wait before requesting another verification code');
      if(!sameAccount(store.users.get(auth.u.id),auth.version,auth.oldEmail))throw new DomainError(401,'Account changed; sign in again');
      const exists=await c.query('SELECT 1 FROM users WHERE lower(email)=$1 AND id<>$2 LIMIT 1',[b.newEmail,auth.u.id]);
      if(exists.rowCount)throw new DomainError(409,'Proposed email is unavailable','EMAIL_EXISTS');
      await c.query(`INSERT INTO admin_email_verifications(case_id,user_id,old_email,new_email,ownership_token_version,ownership_verified_at,token_hash,expires_at,provider_status)
        VALUES($1,$2,$3,$4,$5,$6,$7,$8,'pending') ON CONFLICT(case_id) DO UPDATE SET old_email=EXCLUDED.old_email,
        new_email=EXCLUDED.new_email,ownership_token_version=EXCLUDED.ownership_token_version,ownership_verified_at=EXCLUDED.ownership_verified_at,
        token_hash=EXCLUDED.token_hash,expires_at=EXCLUDED.expires_at,provider_status='pending',attempts=0,used_at=NULL,completed_at=NULL,previous_notice_status='not_attempted'`,
        [cid,auth.u.id,auth.oldEmail,b.newEmail,auth.version,now,digest,expires]);
      await c.query("UPDATE admin_recovery_cases SET status='email_verification_pending' WHERE id=$1",[cid]);
      await admin.auditPlayerRecovery(auth.u.id,{action:'email_change_ownership_verified',targetUserId:auth.u.id,reason:'Current account password and active session verified',reference:cid},c);
    });
    let providerAccepted=false;
    try{await deps.emailRecoveryMailer!.sendVerification(b.newEmail,code);providerAccepted=true;}catch{/* raw token never logged */}
    await transaction(db,async c=>{
      const changed=await c.query(`UPDATE admin_email_verifications SET provider_status=$3,token_hash=CASE WHEN $3='failed' THEN NULL ELSE token_hash END
        WHERE case_id=$1 AND token_hash=$2 AND used_at IS NULL RETURNING case_id`,[cid,digest,providerAccepted?'provider_accepted':'failed']);
      if(!changed.rowCount)throw new DomainError(409,'Recovery request was changed or cancelled');
      await admin.auditPlayerRecovery(auth.u.id,{action:providerAccepted?'email_change_verification_provider_accepted':'email_change_verification_delivery_failed',
        targetUserId:auth.u.id,reason:providerAccepted?'Email provider accepted verification request':'Email provider did not accept verification request',reference:cid,success:providerAccepted},c);
    });
    if(!providerAccepted)throw new DomainError(503,'Verification email delivery failed. Try again later.','EMAIL_DELIVERY_FAILED');
    res.setHeader('Cache-Control','no-store');
    res.json({status:'provider_accepted',expiresAt:expires.toISOString()});
  }));

  publicRouter.post('/account/email-change/:caseId/confirm',confirmLimiter,wrap(async(req,res)=>{
    const auth=playerAuth(req),db=requireRecovery(),cid=uuid.parse(req.params.caseId);
    const b=z.object({token:z.string().trim().regex(/^[A-Za-z0-9_-]{43}$/)}).strict().parse(req.body);
    const digest=sha(b.token);
    // An invalid attempt is durably committed rather than rolled back with the
    // request error, preserving the bounded code attempt counter.
    const checked=await transaction(db,async c=>{
      const row=(await c.query(`SELECT v.*,c.status AS case_status FROM admin_email_verifications v
        JOIN admin_recovery_cases c ON c.id=v.case_id WHERE v.case_id=$1 AND v.user_id=$2 FOR UPDATE OF v,c`,[cid,auth.u.id])).rows[0];
      const invalid=!row||row.case_status!=='email_verification_pending'||row.provider_status!=='provider_accepted'||
        row.used_at||!row.token_hash||Number(row.attempts)>=MAX_CODE_ATTEMPTS||Date.parse(iso(row.expires_at)!)<=admin.now()||
        row.old_email!==auth.oldEmail||Number(row.ownership_token_version)!==auth.version;
      if(invalid)return null;
      if(!sameHash(String(row.token_hash),digest)){
        await c.query('UPDATE admin_email_verifications SET attempts=attempts+1 WHERE case_id=$1',[cid]);
        await admin.auditPlayerRecovery(auth.u.id,{action:'email_change_code_rejected',targetUserId:auth.u.id,reason:'Invalid verification code',reference:cid,success:false},c);
        return null;
      }
      return {newEmail:String(row.new_email),oldEmail:String(row.old_email)};
    });
    if(!checked)throw new DomainError(409,'Verification code invalid or expired','EMAIL_VERIFICATION_INVALID');
    checkNewAddress(store,auth.u.id,checked.newEmail);
    admin.assertNoCompetitiveConflict(auth.u.id);
    const release=reserveEmailChange(store,auth.u.id,checked.newEmail);
    let completedAt:string|null=null, committedVersion:number|null=null;
    try{
      await admin.withTargetMutation(auth.u.id,async()=>{
      if(!deps.ensurePersisted)throw new DomainError(503,'Durable account storage unavailable');
      // Bring normalized user/token rows up to date before transactional change.
      await deps.ensurePersisted();
      if(!sameAccount(store.users.get(auth.u.id),auth.version,auth.oldEmail)||admin.hasRestriction(auth.u.id,'account'))
        throw new DomainError(401,'Account changed; sign in again');
      const result=await transaction(db,async c=>{
        const row=(await c.query(`SELECT v.*,c.status AS case_status FROM admin_email_verifications v
          JOIN admin_recovery_cases c ON c.id=v.case_id WHERE v.case_id=$1 AND v.user_id=$2 FOR UPDATE OF v,c`,[cid,auth.u.id])).rows[0];
        if(!row||row.case_status!=='email_verification_pending'||row.provider_status!=='provider_accepted'||row.used_at||
          !row.token_hash||!sameHash(String(row.token_hash),digest)||Number(row.attempts)>=MAX_CODE_ATTEMPTS||
          Date.parse(iso(row.expires_at)!)<=admin.now()||Number(row.ownership_token_version)!==auth.version||
          row.old_email!==auth.oldEmail||row.new_email!==checked.newEmail)
          throw new DomainError(409,'Verification is no longer valid');
        // Serialize with sign-out-all and account ban floors. Creating the floor
        // when absent allows the row lock even for never-revoked accounts.
        await c.query('INSERT INTO admin_account_session_floor(target_user_id,min_token_version) VALUES($1,$2) ON CONFLICT DO NOTHING',[auth.u.id,auth.version]);
        const floor=await c.query('SELECT min_token_version FROM admin_account_session_floor WHERE target_user_id=$1 FOR UPDATE',[auth.u.id]);
        if(Number(floor.rows[0]?.min_token_version)>auth.version)throw new DomainError(401,'Account changed; sign in again');
        const user=(await c.query('SELECT id,email,token_version,status,is_guest FROM users WHERE id=$1 FOR UPDATE',[auth.u.id])).rows[0];
        if(!user||String(user.email).toLowerCase()!==auth.oldEmail||Number(user.token_version)!==auth.version||user.status!=='active'||user.is_guest)
          throw new DomainError(409,'Account storage changed; sign in again');
        checkNewAddress(store,auth.u.id,checked.newEmail);
        const duplicate=await c.query('SELECT 1 FROM users WHERE lower(email)=$1 AND id<>$2 LIMIT 1',[checked.newEmail,auth.u.id]);
        if(duplicate.rowCount)throw new DomainError(409,'Proposed email is unavailable','EMAIL_EXISTS');
        if(!sameAccount(store.users.get(auth.u.id),auth.version,auth.oldEmail)||admin.hasRestriction(auth.u.id,'account'))
          throw new DomainError(401,'Account changed; sign in again');
        const version=await admin.revokePlayerSessions(c,auth.u.id);
        const done=new Date(admin.now());
        await c.query(`INSERT INTO admin_verified_email_commits(case_id,user_id,old_email,new_email,token_version,committed_at)
          VALUES($1,$2,$3,$4,$5,$6)`,[cid,auth.u.id,checked.oldEmail,checked.newEmail,version,done]);
        await c.query('UPDATE users SET email=$2,email_verified=true,token_version=$3 WHERE id=$1',[auth.u.id,checked.newEmail,version]);
        await c.query('UPDATE password_reset_tokens SET used_at=$2 WHERE user_id=$1 AND used_at IS NULL',[auth.u.id,done]);
        await c.query(`UPDATE admin_email_verifications SET used_at=$2,completed_at=$2,token_hash=NULL WHERE case_id=$1`,[cid,done]);
        await c.query("UPDATE admin_recovery_cases SET status='completed' WHERE id=$1",[cid]);
        await admin.auditPlayerRecovery(auth.u.id,{action:'email_change_completed',targetUserId:auth.u.id,reason:'Verified new email and ownership; existing sessions revoked',
          before:{email:checked.oldEmail},after:{email:checked.newEmail},reference:cid},c);
        return {version,done:done.toISOString()};
      }).catch(e=>{
        if((e as {code?:string})?.code==='23505')throw new DomainError(409,'Proposed email is unavailable','EMAIL_EXISTS');
        throw e;
      });
      committedVersion=result.version;completedAt=result.done;
      const u=store.users.get(auth.u.id);
      if(u && u.status!=='deleted'){
        u.email=checked.newEmail;u.emailVerified=true;
        admin.notifySessionRevocation(auth.u.id,committedVersion);
        for(const tok of store.passwordResetTokens.values())if(tok.userId===u.id&&!tok.usedAt)tok.usedAt=completedAt;
      }
      // The normalized rows and append-only transition are already durable.
      // Snapshot failure cannot revert the committed email after restart.
      void deps.ensurePersisted().catch(()=>undefined);
      });
    }finally{release();}

    // Previous-address notification is best effort, never blocks ownership
    // verification and never discloses the newly registered email address.
    let notice:'provider_accepted'|'failed'|'not_configured'='not_configured';
    if(deps.emailRecoveryMailer){
      try{await deps.emailRecoveryMailer.sendPreviousNotice(checked.oldEmail);notice='provider_accepted';}catch{notice='failed';}
    }
    try{
      await transaction(db,async c=>{
        await c.query('UPDATE admin_email_verifications SET previous_notice_status=$2 WHERE case_id=$1',[cid,notice]);
        await admin.auditPlayerRecovery(auth.u.id,{action:'email_change_previous_address_notice',targetUserId:auth.u.id,
          reason:notice==='provider_accepted'?'Provider accepted previous-address security notice':'Previous-address security notice unavailable',
          reference:cid,success:notice==='provider_accepted'},c);
      });
    }catch{/* Email change is already committed; don't retry or pretend delivery. */ notice='failed';}
    res.setHeader('Cache-Control','no-store');
    res.json({status:'completed',previousNoticeStatus:notice,reauthenticationRequired:true});
  }));

  admin.router.post('/players/:id/recovery/:caseId/cancel',admin.requireStepUp,wrap(async(req,res)=>{
    const uid=uuid.parse(req.params.id),cid=uuid.parse(req.params.caseId),b=z.object({reason}).parse(req.body);
    admin.assertTargetNotOwner(uid);
    await transaction(admin.requireDb(),async c=>{
      const row=(await c.query('SELECT id,status FROM admin_recovery_cases WHERE id=$1 AND user_id=$2 FOR UPDATE',[cid,uid])).rows[0];
      if(!row||!['ownership_verification_required','email_verification_pending'].includes(row.status))throw new DomainError(404,'Open recovery case not found');
      await c.query("UPDATE admin_recovery_cases SET status='cancelled' WHERE id=$1",[cid]);
      await c.query('UPDATE admin_email_verifications SET token_hash=NULL,used_at=COALESCE(used_at,$2) WHERE case_id=$1',[cid,new Date(admin.now())]);
      await admin.audit(req,{action:'email_recovery_case_cancelled',targetUserId:uid,reason:b.reason,before:{status:row.status},after:{status:'cancelled'},reference:cid},c);
    });
    res.json({status:'cancelled'});
  }));
  return {configured,ready};
}
