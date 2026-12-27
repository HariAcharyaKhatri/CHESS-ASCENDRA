import crypto from 'node:crypto';
import type { NextFunction, Request, Response, RequestHandler } from 'express';
import { z } from 'zod';
import { DomainError } from '../store/inMemoryStore.js';
import type { UserRecord } from '../store/types.js';
import type { AdminSecurity, RestrictionRecord } from './security.js';
import { RESTRICTION_TYPES, restrictionFromRow, restrictionStatus, sanitizeAuditValue } from './security.js';

const categories = new Set([
  'abusive_language','harassment','hate_speech','spam','cheating','engine_assistance',
  'rating_manipulation','intentional_disconnection','inappropriate_username',
  'inappropriate_profile_image','impersonation','repeated_misconduct','other',
]);
const idSchema=z.string().uuid();
const reasonSchema=z.string().trim().min(1).max(1000);
const optionalText=z.string().trim().max(1000).nullable().optional();
const pageInt=(raw:unknown,fallback:number,max:number)=>{
  const n=typeof raw==='string' && /^\d+$/.test(raw)?Number(raw):fallback;
  return Math.max(0,Math.min(max,n));
};
function page(req:Request){
  return {limit:Math.max(1,pageInt(req.query.limit,30,100)),offset:pageInt(req.query.offset,0,1_000_000),
    q:typeof req.query.q==='string'?req.query.q.trim().slice(0,150).toLowerCase():''};
}
const iso=(v:unknown)=>new Date(v as string|Date).toISOString();
const exposeRestriction=(r:RestrictionRecord,now:number)=>({...r,status:restrictionStatus(r,now)});

function getTarget(admin:AdminSecurity,id:unknown):UserRecord {
  const uid=idSchema.parse(id);
  const u=admin.store.users.get(uid);
  if(!u || u.status==='deleted')throw new DomainError(404,'Player not found');
  return u;
}

function player(admin:AdminSecurity,u:UserRecord){
  const profile=admin.store.profiles.get(u.id);
  const ratings=admin.store.ratings.get(u.id);
  const presence=admin.store.getPresence(u.id,u.id);
  const active=admin.isOwner(u.id)?[]:admin.activeRestrictions(u.id);
  const effectiveStatus=active.some(r=>r.type==='account')?'banned':active.length>0 && u.status==='active'?'restricted':u.status;
  // Session counts and client version are not tracked by the existing player
  // auth model. Return null, never a fabricated zero/online device count.
  return {
    id:u.id,playerCode:u.playerCode,username:u.username,displayName:profile?.displayName??u.username,
    email:u.email,emailVerified:Boolean(u.emailVerified),isGuest:u.isGuest,status:effectiveStatus,accountStatus:u.status,
    countryCode:profile?.countryCode??'UN',createdAt:u.createdAt,role:u.role,
    online:presence.online,lastSeenAt:presence.lastSeenAt,lastActiveAt:presence.lastSeenAt,activeSessionCount:null,appVersion:null,
    isOwner:admin.isOwner(u.id),
    avatarUrl:(profile?.avatarVersion??0)>0?`/api/v1/profiles/${u.id}/avatar?size=master&v=${profile?.avatarVersion}`:null,
    ratings:ratings?{bullet:ratings.bullet,blitz:ratings.blitz,rapid:ratings.rapid,classical:ratings.classical}:null,
    activeRestrictions:active.map(r=>exposeRestriction(r,admin.now())),
  };
}

function exposeAudit(row:Record<string,unknown>){
  return {id:row.id,actorId:row.actor_id,targetUserId:row.target_user_id,action:row.action,reason:row.reason,
    before:sanitizeAuditValue(row.before_json),after:sanitizeAuditValue(row.after_json),reference:row.reference,
    success:row.success,createdAt:iso(row.created_at)};
}

/** Affected record mutations and their audit entries share one DB transaction. */
export function registerAdminCore(admin:AdminSecurity) {
  const router=admin.router;
  const route=(fn:(req:Request,res:Response)=>Promise<unknown>,action?:string):RequestHandler=>
    (req,res,next)=>{
      void Promise.resolve().then(()=>action?admin.withPlayerMutation(req,()=>fn(req,res)):fn(req,res)).catch(async(err:unknown)=>{
        if(action){
          try{
            const uid=typeof req.params.id==='string' && idSchema.safeParse(req.params.id).success?req.params.id:null;
            // Validation/auth details can contain request secrets. Record only the
            // failed action and safe category, not the supplied request body.
            await admin.audit(req,{action,targetUserId:uid,reason:err instanceof DomainError?err.code??'Rejected operation':'Operation failed',success:false});
          }catch{/* Original error remains primary. */}
        }
        next(err);
      });
    };
  const notify=(uid:string,title:string,message:string)=>{
    admin.store.pushNotification(uid,'security',title,message);
    // Restrictions/audit are already durable. A notification snapshot failure
    // must not turn a successful ban into an apparently failed/retryable ban.
    void admin.ensurePersisted?.().catch(()=>undefined);
  };

  router.get('/players',admin.requireSession,route(async(req,res)=>{
    const {q,limit,offset}=page(req);
    const matched=[...admin.store.users.values()].filter(u=>u.status!=='deleted' && (!q ||
      [u.username,u.playerCode,u.id,u.email,admin.store.profiles.get(u.id)?.displayName].some(v=>v?.toLowerCase().includes(q))))
      .sort((a,b)=>b.createdAt.localeCompare(a.createdAt)||a.id.localeCompare(b.id));
    res.json({items:matched.slice(offset,offset+limit).map(u=>player(admin,u)),total:matched.length});
  }));

  router.get('/players/:id',admin.requireSession,route(async(req,res)=>{
    const u=getTarget(admin,req.params.id);
    const db=admin.requireDb();
    const [restrictions,warnings,audit]=await Promise.all([
      db.query('SELECT * FROM admin_restrictions WHERE target_user_id=$1 ORDER BY created_at DESC LIMIT 100',[u.id]),
      db.query('SELECT * FROM admin_warnings WHERE target_user_id=$1 ORDER BY created_at DESC LIMIT 100',[u.id]),
      db.query('SELECT * FROM admin_console_audit WHERE target_user_id=$1 ORDER BY created_at DESC LIMIT 100',[u.id]),
    ]);
    const profile=admin.store.profiles.get(u.id);
    const recentGames=[...admin.store.matches.values()].filter(m=>(m.status==='completed'||m.status==='invalidated')&&
      (m.whiteUserId===u.id||m.blackUserId===u.id))
      .sort((a,b)=>(b.completedAt??b.createdAt).localeCompare(a.completedAt??a.createdAt)).slice(0,30)
      .map(m=>({id:m.id,mode:m.mode,timeCategory:m.timeCategory,timeControlLabel:m.timeControlLabel,
        whiteUserId:m.whiteUserId,blackUserId:m.blackUserId,aiIdentityId:m.aiIdentityId,botId:m.botId,
        outcome:m.outcome,terminationReason:m.terminationReason,status:m.status,pgn:m.pgn,
        createdAt:m.createdAt,completedAt:m.completedAt,moves:m.moves.length}));
    res.json({player:{...player(admin,u),
      totalXp:profile?.totalXp??null,apBalance:profile?.apBalance??null,playerLevel:profile?.playerLevel??null,
      xp:profile?.totalXp??null,ap:profile?.apBalance??null,level:profile?.playerLevel??null,
      profile:profile?{totalXp:profile.totalXp,apBalance:profile.apBalance,playerLevel:profile.playerLevel,
        puzzleRating:profile.puzzleRating,equippedArmyId:profile.equippedArmyId,preferredTheme:profile.preferredTheme??'standard'}:null,
      equippedArmyId:profile?.equippedArmyId??null,preferredTheme:profile?.preferredTheme??null,
      puzzleRating:profile?.puzzleRating??null,highestDefeatedBotElo:profile?.highestDefeatedBotElo??null},
      restrictions:restrictions.rows.map(r=>exposeRestriction(restrictionFromRow(r),admin.now())),
      warnings:warnings.rows.map(w=>({id:w.id,issuedBy:w.issued_by,targetUserId:w.target_user_id,
        reason:w.reason,message:w.player_message,evidence:w.evidence_ref,createdAt:iso(w.created_at)})),
      progression:[...(admin.store.botProgress.get(u.id)?.values()??[])],armies:[...(admin.store.armyOwnership.get(u.id)?.values()??[])],
      onlineProgression:admin.store.onlineProgression.get(u.id)??null,
      recentGames,audit:audit.rows.map(exposeAudit)});
  }));

  router.get('/audit',admin.requireSession,route(async(req,res)=>{
    const {limit,offset,q}=page(req);
    const args=[q,limit,offset];
    const filter="WHERE ($1='' OR lower(action) LIKE '%'||$1||'%' OR lower(reason) LIKE '%'||$1||'%' OR CAST(target_user_id as text) LIKE '%'||$1||'%')";
    const db=admin.requireDb();
    const [rows,count]=await Promise.all([
      db.query(`SELECT * FROM admin_console_audit ${filter} ORDER BY created_at DESC,id DESC LIMIT $2 OFFSET $3`,args),
      db.query(`SELECT count(*) AS total FROM admin_console_audit ${filter}`,[q]),
    ]);
    res.json({items:rows.rows.map(exposeAudit),total:Number(count.rows[0]?.total??0)});
  }));

  router.post('/players/:id/restrictions',admin.requireStepUp,route(async(req,res)=>{
    const u=getTarget(admin,req.params.id);admin.assertTargetNotOwner(u.id);
    const schema=z.object({type:z.enum(RESTRICTION_TYPES),durationSeconds:z.number().int().min(1).max(315_576_000).nullable().optional(),
      expiresAt:z.string().datetime({offset:true}).optional(),reasonCategory:z.string().trim().min(1).max(80),
      reason:reasonSchema,message:optionalText,evidence:optionalText}).refine(
        x=> (x.durationSeconds!==undefined)!==Boolean(x.expiresAt),{message:'Specify durationSeconds (null permanent) or expiresAt'});
    const b=schema.parse(req.body);
    const category=b.reasonCategory.toLowerCase().replace(/[\s-]+/g,'_');
    if(!categories.has(category))throw new DomainError(400,'Unknown restriction reason category','INVALID_REASON_CATEGORY');
    const now=admin.now();
    const expiration=b.expiresAt?Date.parse(b.expiresAt):b.durationSeconds===null?null:now+Number(b.durationSeconds)*1000;
    if(expiration!==null&&(!Number.isFinite(expiration)||expiration<=now||expiration>now+315_576_000_000))throw new DomainError(400,'Expiration must be in the future');
    const row:RestrictionRecord={id:crypto.randomUUID(),targetUserId:u.id,issuedBy:admin.actor(req).userId,
      type:b.type,reasonCategory:category,reason:b.reason,message:b.message??null,evidence:b.evidence??null,
      createdAt:new Date(now).toISOString(),expiresAt:expiration===null?null:new Date(expiration).toISOString(),
      revokedAt:null,revokedBy:null,revocationReason:null};
    const db=admin.requireDb(),client=await db.connect();
    let tokenFloor:number|null=null;
    try{
      await client.query('BEGIN');
      await client.query(`INSERT INTO admin_restrictions(id,target_user_id,issued_by,restriction_type,reason_category,reason,player_message,evidence_ref,created_at,expires_at)
        VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)`,[row.id,u.id,row.issuedBy,row.type,row.reasonCategory,row.reason,row.message,row.evidence,row.createdAt,row.expiresAt]);
      if(row.type==='account') tokenFloor=await admin.revokePlayerSessions(client,u.id);
      await admin.audit(req,{action:'restriction_issued',targetUserId:u.id,reason:row.reason,after:row,reference:row.id},client);
      await client.query('COMMIT');
    }catch(e){await client.query('ROLLBACK');throw e;}
    finally{client.release();}
    admin.cacheRestriction(row);
    if(tokenFloor!==null)admin.notifySessionRevocation(u.id,tokenFloor);
    notify(u.id,'Account access updated',row.message??`Your ${row.type} access is restricted${row.expiresAt?' until '+row.expiresAt:' until revoked'}. Reason: ${row.reasonCategory.replace(/_/g,' ')}. Open Help & Support to appeal.`);
    res.status(201).json({...exposeRestriction(row,admin.now()),restriction:exposeRestriction(row,admin.now())});
  },'restriction_issued'));

  router.delete('/players/:id/restrictions/:restrictionId',admin.requireStepUp,route(async(req,res)=>{
    const u=getTarget(admin,req.params.id);
    // Restoring the owner if a stale restriction was created by a prior owner
    // configuration is safe; creating owner restrictions is prohibited.
    const rid=idSchema.parse(req.params.restrictionId), b=z.object({reason:reasonSchema}).parse(req.body);
    const db=admin.requireDb(),c=await db.connect();
    let updated!:RestrictionRecord;
    try{
      await c.query('BEGIN');
      const before=await c.query('SELECT * FROM admin_restrictions WHERE id=$1 AND target_user_id=$2 FOR UPDATE',[rid,u.id]);
      if(!before.rowCount)throw new DomainError(404,'Restriction not found');
      const old=restrictionFromRow(before.rows[0]);
      if(old.revokedAt)throw new DomainError(409,'Restriction already revoked');
      const result=await c.query(`UPDATE admin_restrictions SET revoked_at=$3,revoked_by=$4,revocation_reason=$5
        WHERE id=$1 AND target_user_id=$2 AND revoked_at IS NULL RETURNING *`,[rid,u.id,new Date(admin.now()),admin.actor(req).userId,b.reason]);
      if(!result.rowCount)throw new DomainError(409,'Restriction already revoked');
      updated=restrictionFromRow(result.rows[0]);
      await admin.audit(req,{action:'restriction_revoked',targetUserId:u.id,reason:b.reason,before:old,after:updated,reference:rid},c);
      await c.query('COMMIT');
    }catch(e){await c.query('ROLLBACK');throw e;}finally{c.release();}
    admin.cacheRestriction(updated);
    // Revoking one restriction never alters another or resurrects old sessions.
    notify(u.id,'Access restriction removed',`A ${updated.type} restriction was revoked. Other active restrictions remain in effect.`);
    res.json({...exposeRestriction(updated,admin.now()),restriction:exposeRestriction(updated,admin.now())});
  },'restriction_revoked'));

  router.post('/players/:id/warnings',admin.requireStepUp,route(async(req,res)=>{
    const u=getTarget(admin,req.params.id);admin.assertTargetNotOwner(u.id);
    const b=z.object({reason:reasonSchema,message:optionalText,evidence:optionalText}).parse(req.body);
    const warning={id:crypto.randomUUID(),targetUserId:u.id,issuedBy:admin.actor(req).userId,reason:b.reason,
      message:b.message??null,evidence:b.evidence??null,createdAt:new Date(admin.now()).toISOString()};
    const c=await admin.requireDb().connect();
    try{
      await c.query('BEGIN');
      await c.query(`INSERT INTO admin_warnings(id,target_user_id,issued_by,reason,player_message,evidence_ref,created_at)
        VALUES($1,$2,$3,$4,$5,$6,$7)`,Object.values(warning));
      await admin.audit(req,{action:'warning_issued',targetUserId:u.id,reason:b.reason,after:warning,reference:warning.id},c);
      await c.query('COMMIT');
    }catch(e){await c.query('ROLLBACK');throw e;}finally{c.release();}
    notify(u.id,'Account warning',warning.message??'A warning has been recorded. Open Help & Support for further information.');
    res.status(201).json(warning);
  },'warning_issued'));
}
