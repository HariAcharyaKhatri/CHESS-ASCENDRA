import { trackRequestWork } from '../runtime/shutdownDrain.js';
import crypto from 'node:crypto';
import { Router, type NextFunction, type Request, type Response } from 'express';
import type { PoolClient, Pool } from 'pg';
import { z } from 'zod';
import { verifyAccessToken, verifyPasswordAsync, MAX_PASSWORD_LENGTH, validateUsername } from '../auth/authService.js';
import type { AscendraStore } from '../store/inMemoryStore.js';
import { DomainError } from '../store/inMemoryStore.js';
import type { MatchRecord } from '../store/types.js';
import type { TimeCategory } from '../config/index.js';
import { getCountryByCode, isValidCountryCode } from '../modules/ai/countryCatalog.js';
import { createExpressRateLimiter } from '../security/rateLimiter.js';
import type { RedisCoordinator } from '../database/redisCoordinator.js';
import type { BotEnginePool } from '../modules/chess/botEnginePool.js';
import type { AdminSecurity } from './security.js';
import { registerEmailRecovery, type EmailRecoveryMailer } from './emailRecovery.js';
import type { AvatarStorageProvider } from '../modules/avatars/avatarService.js';
import {
  type AdminGrant, type AdminRemoteSettings, defaultRemoteSettings, getAdminRemoteConfig,
  effectiveArmyOwned, ownerEntitlements, opsState, remoteSettingsSchema, kingdomOverrideSchema, kingdomEnabled, kingdomArmyAvailable, applyKingdomOverride, relicCatalogue,
} from './adminOpsState.js';

export interface AdminOpsDeps {
  ensurePersisted?: () => Promise<void>;
  sendPasswordReset?: (email:string, token:string) => Promise<void>;
  getHealthStatus?: () => { persistence:string; realtime:string; healthy:boolean };
  getStorageStats?: () => Promise<{totalBytes:number;tables:Array<{tableName:string;totalBytes:number;rowEstimate:number}>}>;
  botEnginePool?: BotEnginePool;
  getRuntimeMetrics?: ()=>{apiLatencyMs:number|null;apiP95LatencyMs:number|null;apiSampleCount:number;websocketConnections:number|null};
  redis?: RedisCoordinator;
  emailRecoveryMailer?: EmailRecoveryMailer;
  avatarStorage?: AvatarStorageProvider;
}

const reason = z.string().trim().min(3).max(1000);
const uuid = z.string().uuid();
const categories = z.enum(['bullet','blitz','rapid','classical']);
const idempotencyKey = z.string().trim().min(8).max(128);
const paging = z.object({
  page:z.coerce.number().int().min(1).max(10000).default(1),
  limit:z.coerce.number().int().min(1).max(100).default(50),
  search:z.string().trim().max(100).optional(),
});
const wrap = (f:(req:Request,res:Response)=>Promise<unknown>|unknown) =>
  (req:Request,res:Response,next:NextFunction) => { trackRequestWork(Promise.resolve().then(()=>{if(!res.destroyed)return f(req,res);})).catch(next); };
function pageList<T>(req:Request,items:T[]) {
  const p=paging.parse(req.query);
  const search=p.search?.toLocaleLowerCase();
  const matched=search?items.filter(i=>JSON.stringify(i).toLocaleLowerCase().includes(search)):items;
  return {items:matched.slice((p.page-1)*p.limit,p.page*p.limit),total:matched.length,page:p.page,limit:p.limit};
}
function requireDb(admin:AdminSecurity):Pool {
  if(!admin.pool) throw new DomainError(503,'Administration storage is not configured');
  return admin.pool;
}
async function transaction<T>(pool:Pool, fn:(db:PoolClient)=>Promise<T>):Promise<T> {
  const db=await pool.connect();
  try {await db.query('BEGIN'); const out=await fn(db); await db.query('COMMIT');return out;}
  catch(e){await db.query('ROLLBACK').catch(()=>{});throw e;}finally{db.release();}
}
const dateIso=(v:unknown) => v == null ? null : new Date(String(v)).toISOString();
function grantRow(r:Record<string,any>):AdminGrant {
  return {id:r.id,userId:r.user_id,kind:r.kind,resourceId:r.resource_id,reason:r.reason,issuedBy:r.issued_by,
    createdAt:dateIso(r.created_at)!,revokedAt:dateIso(r.revoked_at),revokedBy:r.revoked_by,revokeReason:r.revoke_reason};
}
function announcementRow(r:Record<string,any>) {
  return {id:r.id,title:r.title,message:r.message,audience:r.audience,userId:r.user_id,type:r.type,
    internalLink:r.internal_link,startsAt:dateIso(r.starts_at),expiresAt:dateIso(r.expires_at),createdAt:dateIso(r.created_at),
    updatedAt:dateIso(r.updated_at),withdrawnAt:dateIso(r.withdrawn_at)};
}
function adjustmentRow(r:Record<string,any>) {
  return {id:r.id,userId:r.user_id,kind:r.kind,category:r.category,before:r.before_value,after:r.after_value,
    reason:r.reason,matchId:r.match_id,reversalOf:r.reversal_of,status:r.status,createdBy:r.created_by,
    createdAt:dateIso(r.created_at),appliedAt:dateIso(r.applied_at)};
}
function ticketRow(r:Record<string,any>) {
  return {id:r.id,userId:r.user_id,subject:r.subject,category:r.category,priority:r.priority,status:r.status,matchId:r.match_id,
    createdAt:dateIso(r.created_at),updatedAt:dateIso(r.updated_at)};
}
function recoveryRow(r:Record<string,any>) {
  return {id:r.id,userId:r.user_id,proposedEmail:r.new_email,newEmail:r.new_email,status:r.status,reason:r.reason,createdAt:dateIso(r.created_at),providerStatus:r.provider_status??null,previousNoticeStatus:r.previous_notice_status??null,expiresAt:dateIso(r.expires_at),ownershipVerifiedAt:dateIso(r.ownership_verified_at),completedAt:dateIso(r.completed_at)};
}
function sanitizeMessage(raw:string):string {
  // Support messages are free text, not a credential-collection surface.
  if (/\b(?:password|reset[ _-]?token|jwt|api[ _-]?key|authorization|secret)\s*[:=]\s*\S+/i.test(raw)
      || /\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/.test(raw)) {
    throw new DomainError(400,'Please remove credentials or tokens from support messages');
  }
  return raw;
}
function gameItem(store:AscendraStore,m:MatchRecord,ownerId?:string) {
  const ai=m.aiIdentityId?store.aiIdentities.get(m.aiIdentityId):null;
  const bot=m.botId?store.getBotById(m.botId):null;
  const whiteHuman = m.whiteUserId?store.users.get(m.whiteUserId):null;
  const blackHuman = m.blackUserId?store.users.get(m.blackUserId):null;
  const active=['active','waiting','waiting_for_players'].includes(m.status);
  const blocked=active && (m.whiteUserId===ownerId || m.blackUserId===ownerId);
  let whiteTimeMs=m.whiteTimeMs,blackTimeMs=m.blackTimeMs;
  if(m.status==='active' && m.lastMoveAtMs) {
    const elapsed=Math.max(0,Date.now()-m.lastMoveAtMs);
    if(m.currentFen.split(' ')[1]==='w')whiteTimeMs=Math.max(0,whiteTimeMs-elapsed);
    else blackTimeMs=Math.max(0,blackTimeMs-elapsed);
  }
  return {
    id:m.id,mode:m.mode,timeCategory:m.timeCategory,timeControlLabel:m.timeControlLabel,status:m.status,
    whiteUserId:m.whiteUserId,blackUserId:m.blackUserId,
    whiteName:whiteHuman?.username??(m.playerColor==='black'?(ai?.displayName??bot?.kingName??'Bot'):'—'),
    blackName:blackHuman?.username??(m.playerColor==='white'?(ai?.displayName??bot?.kingName??'Bot'):'—'),
    whiteRating:m.whiteRatingBefore??(m.whiteUserId && m.timeCategory!=='untimed'?store.ratings.get(m.whiteUserId)?.[m.timeCategory]?.rating:null),
    blackRating:m.blackRatingBefore??(m.blackUserId && m.timeCategory!=='untimed'?store.ratings.get(m.blackUserId)?.[m.timeCategory]?.rating:null),
    aiIdentityId:m.aiIdentityId??null,botId:m.botId??null,isAi:Boolean(m.aiIdentityId||m.botId),createdAt:m.createdAt,completedAt:m.completedAt,
    currentFen:blocked?null:m.currentFen,whiteTimeMs,blackTimeMs,moveCount:m.moves.length,
    terminationReason:m.terminationReason, outcome:m.outcome, durationSeconds:m.durationSeconds??null,
    disconnectedWhite:Boolean(m.disconnectedWhiteAtMs),disconnectedBlack:Boolean(m.disconnectedBlackAtMs),
    ownActiveMatch:blocked,canAbort:active&&!blocked && ['ranked_online','casual_online','friend_online'].includes(m.mode) && Boolean(m.whiteUserId||m.blackUserId),
  };
}
function player(store:AscendraStore, id:string) {
  const user=store.users.get(uuid.parse(id));
  if(!user || user.status==='deleted')throw new DomainError(404,'Player not found');
  return user;
}
function publicUser(store:AscendraStore,req:Request,required=true,admin?:AdminSecurity):string|null {
  const hdr=req.headers.authorization;
  if(!hdr?.startsWith('Bearer ')){if(required)throw new DomainError(401,'Sign in required');return null;}
  try {
    const token=verifyAccessToken(hdr.slice(7),store.config.jwtSecret);
    const u=store.users.get(token.sub);
    if(!u || u.status!=='active' || admin?.hasRestriction(u.id,'account') || (u.tokenVersion??1)!==(token.tv??1))throw new Error('Account unavailable');
    return u.id;
  }catch{if(required)throw new DomainError(401,'Sign in required');return null;}
}
const aiOverrideSchema=z.object({
  active:z.boolean(),displayName:z.string().trim().min(2).max(40),countryCode:z.string().length(2).toUpperCase(),
  countryFlag:z.string().min(1).max(12),calibratedStrengthElo:z.number().int().min(100).max(3200)
}).strict();
function applyAiOverride(store:AscendraStore,id:string,payload:unknown){
  const ai=store.aiIdentities.get(id);
  if(!ai)return;
  const v=aiOverrideSchema.parse(payload),country=getCountryByCode(v.countryCode);
  if(country.code!==v.countryCode||country.flag!==v.countryFlag)throw new Error('Invalid stored AI country override');
  Object.assign(ai,v);
}
const sha=(s:string)=>crypto.createHash('sha256').update(s).digest('hex');

export function registerAdminOperations(admin:AdminSecurity,store:AscendraStore,deps:AdminOpsDeps={}) {
  const router=admin.router;
  const publicRouter=Router();
  const emailRecovery=registerEmailRecovery(admin,store,publicRouter,{emailRecoveryMailer:deps.emailRecoveryMailer,ensurePersisted:deps.ensurePersisted,redis:deps.redis});
  const state=opsState(store);
  const ready=(async()=>{
    await emailRecovery.ready;
    if(!admin.pool)return;
    const grants=await admin.pool.query('SELECT * FROM admin_manual_grants WHERE revoked_at IS NULL');
    for(const r of grants.rows)state.grants.set(r.id,grantRow(r));
    for(const profile of store.profiles.values()){
      if(profile.equippedArmyId==='standard')continue;
      const earned=store.armyOwnership.get(profile.userId)?.get(profile.equippedArmyId);
      if((!earned||earned.revoked)&&!effectiveArmyOwned(store,profile.userId,profile.equippedArmyId))profile.equippedArmyId='standard';
    }
    const aiOverrides=await admin.pool.query('SELECT ai_id,payload FROM admin_ai_overrides');
    for(const row of aiOverrides.rows){
      applyAiOverride(store,row.ai_id,row.payload);
      const v=store.aiIdentities.get(row.ai_id);
      if(v)await admin.pool.query('UPDATE ai_identities SET display_name=$2,country_code=$3,calibrated_strength_elo=$4,active=$5 WHERE id=$1',[v.id,v.displayName,v.countryCode,v.calibratedStrengthElo,v.active]);
    }
    const kingdomOverrides=await admin.pool.query('SELECT bot_id,payload FROM admin_kingdom_overrides');
    for(const row of kingdomOverrides.rows){
      const v=kingdomOverrideSchema.parse(row.payload);
      if(v.veteranWinsRequired>v.veteranGamesRequired)throw new Error('Invalid stored Kingdom override');
      applyKingdomOverride(store,row.bot_id,v);
      await admin.pool.query('UPDATE bots SET required_conquest_wins=$2,required_online_games_gate=$3,points_price=$4,veteran_games_required=$5,veteran_wins_required=$6 WHERE id=$1',
        [row.bot_id,v.requiredConquestWins,v.requiredOnlineGamesGate,v.pointsPrice,v.veteranGamesRequired,v.veteranWinsRequired]);
    }
    const config=await admin.pool.query('SELECT version,settings,created_at FROM admin_remote_settings ORDER BY version DESC LIMIT 1');
    if(config.rows[0]){
      state.settings=remoteSettingsSchema.parse({...defaultRemoteSettings,...config.rows[0].settings});
      state.version=String(config.rows[0].version);
      state.updatedAt=dateIso(config.rows[0].created_at);
    }
  })();
  // If creation is synchronous and start-up is still in progress, requests
  // await hydration; server bootstrap should also await this before listen.
  const read=(path:string,fn:(req:Request,res:Response)=>unknown|Promise<unknown>) =>
    router.get(path,admin.requireSession,wrap(async(req,res)=>{await ready;return fn(req,res);}));
  const mutate=(path:string,fn:(req:Request,res:Response)=>unknown|Promise<unknown>) =>
    router.post(path,admin.requireStepUp,wrap(async(req,res)=>{
      await ready;
      try{return await admin.withPlayerMutation(req,()=>fn(req,res));}
      catch(err){
        // No raw body, error stack, password or token is kept in the audit.
        // This receipt documents the failed authorized action, not a claim
        // that an uncertain downstream storage write was rolled back.
        const raw=typeof req.params.id==='string'?req.params.id:'';
        const target=path.startsWith('/players/')&&store.users.has(raw)?raw:undefined;
        await admin.audit(req,{action:'admin_operation_failed',targetUserId:target,
          reason:typeof req.body?.reason==='string'?req.body.reason.slice(0,1000):'Invalid or unavailable administrative operation',
          after:{operation:path,status:err instanceof DomainError?err.statusCode:err instanceof z.ZodError?400:500},success:false}).catch(()=>{});
        throw err;
      }
    }));
  const userLocks=new Set<string>();
  async function locked<T>(id:string,fn:()=>Promise<T>):Promise<T>{
    if(userLocks.has(id))throw new DomainError(409,'Another administrative operation is in progress');
    userLocks.add(id);try{return await fn();}finally{userLocks.delete(id);}
  }
  function mustPersist() {
    if(!deps.ensurePersisted)throw new DomainError(503,'Durable game state persistence is required');
    return deps.ensurePersisted;
  }
  // Real in-process aggregates. Unknown metrics are deliberately null.
  read('/overview',async(req,res)=>{
    const minDay=new Date();minDay.setUTCHours(0,0,0,0);
    const midnight=minDay.getTime(), now=Date.now();
    const users=[...store.users.values()].filter(u=>u.status!=='deleted' && !u.isGuest);
    const games=[...store.matches.values()];
    const filter=z.object({days:z.coerce.number().int().min(1).max(90).default(7),from:z.string().datetime().optional(),to:z.string().datetime().optional()}).parse(req.query);
    const end=filter.to?Date.parse(filter.to):now;
    const start=filter.from?Date.parse(filter.from):Date.parse(new Date(end).toISOString().slice(0,10))-(filter.days-1)*86_400_000;
    if(start>end || end-start>90*86_400_000)throw new DomainError(400,'Invalid date range (maximum 90 days)');
    const buckets=new Map<string,{date:string;registrations:number;matches:number;completed:number;human:number;ai:number}>();
    for(let day=Date.parse(new Date(start).toISOString().slice(0,10));day<=end;day+=86_400_000) {
      const date=new Date(day).toISOString().slice(0,10);
      buckets.set(date,{date,registrations:0,matches:0,completed:0,human:0,ai:0});
    }
    for(const u of users){if(Date.parse(u.createdAt)>=start&&Date.parse(u.createdAt)<=end){const b=buckets.get(u.createdAt.slice(0,10));if(b)b.registrations++;}}
    for(const m of games){if(Date.parse(m.createdAt)>=start&&Date.parse(m.createdAt)<=end){const b=buckets.get(m.createdAt.slice(0,10));if(b){b.matches++;if(m.status==='completed')b.completed++;if(m.aiIdentityId||m.botId)b.ai++;else if(m.whiteUserId&&m.blackUserId)b.human++;}}}
    // Last active heartbeat does not constitute a durable historical DAU/MAU.
    const support=await requireDb(admin).query("SELECT count(*)::int count FROM admin_support_tickets WHERE status NOT IN ('resolved','closed')");
    const storage=deps.getStorageStats?await deps.getStorageStats().catch(()=>null):null;
    const pendingJobs=[...store.analysisJobs.values()].filter(j=>!['COMPLETED','FAILED','CANCELLED'].includes(j.status));
    res.json({metrics:{
      registeredPlayers:users.length,onlinePlayers:store.onlinePresence.size,
      activeMatches:games.filter(m=>m.status==='active').length,
      humanMatches:games.filter(m=>m.whiteUserId&&m.blackUserId).length,
      aiMatches:games.filter(m=>m.aiIdentityId||m.botId).length,
      dailyRegistrations:users.filter(u=>Date.parse(u.createdAt)>=midnight).length,
      dailyActiveUsers:null, monthlyActiveUsers:null,
      gamesToday:games.filter(m=>Date.parse(m.createdAt)>=midnight).length,
      completedGames:games.filter(m=>m.status==='completed').length,
      // Legacy aborted games are intentionally deleted by authoritative store.
      abortedGames:null,pendingReviews:pendingJobs.length,
      pendingReports:[...store.reports.values()].filter(r=>['open','escalated','under_review','action_required','appealed'].includes(r.status)).length,
      openSupportTickets:support.rows[0]?.count??0,
      suspendedAccounts:users.filter(u=>['suspended','banned','restricted'].includes(u.status)).length,
      databaseBytes:storage?.totalBytes??null,apiLatencyMs:deps.getRuntimeMetrics?.().apiLatencyMs??null,
    },trends:[...buckets.values()],notices:['Historical daily/monthly active users and deleted abort counts are unavailable; API latency is process-local when sampled.']});
  });
  read('/games',(req,res)=>{
    const q=z.object({status:z.enum(['active','waiting','waiting_for_players','completed','invalidated','aborted']).optional()}).parse(req.query);
    const matches=[...store.matches.values()].filter(m=>!q.status||m.status===q.status).sort((a,b)=>b.createdAt.localeCompare(a.createdAt));
    res.json(pageList(req,matches.map(m=>gameItem(store,m,admin.ownerId??undefined))));
  });
  read('/games/:id',(req,res)=>{
    const m=store.matches.get(uuid.parse(req.params.id));
    if(!m)throw new DomainError(404,'Match not found');
    const item=gameItem(store,m,admin.ownerId??undefined);
    res.json({...item,pgn:item.ownActiveMatch?null:m.pgn,moves:item.ownActiveMatch?[]:m.moves,
      ratingDeltaWhite:m.ratingDeltaWhite,ratingDeltaBlack:m.ratingDeltaBlack,verificationLevel:m.verificationLevel,fairPlayStatus:m.fairPlayStatus});
  });
  mutate('/games/:id/abort',async(req,res)=>{
    const body=z.object({reason,confirmation:z.literal('ABORT')}).parse(req.body);
    const id=uuid.parse(req.params.id),m=store.matches.get(id);
    if(!m)throw new DomainError(404,'Match not found');
    if(m.whiteUserId===admin.ownerId || m.blackUserId===admin.ownerId)throw new DomainError(403,'Cannot administer your own match');
    if(!['active','waiting','waiting_for_players'].includes(m.status))throw new DomainError(409,'Only uncompleted matches may be aborted');
    if(!['ranked_online','casual_online','friend_online'].includes(m.mode))throw new DomainError(400,'Only online matches may be aborted here');
    mustPersist();
    const before=gameItem(store,m,admin.ownerId??undefined);
    // Record the decision first. If durable logging is unavailable, do not kill a game.
    await admin.audit(req,{action:'match_abort_requested',reason:body.reason,before,reference:id});
    const current=store.matches.get(id);
    if(current!==m || !['active','waiting','waiting_for_players'].includes(m.status))throw new DomainError(409,'Match state changed; no action taken');
    const payload=store.abortOnlineMatch(id,'administrative_technical_abort');
    if(!payload)throw new DomainError(409,'Match no longer abortable');
    const event={...payload,status:'aborted',outcome:'aborted',terminationReason:'administrative_technical_abort'};
    for(const uid of [payload.whiteUserId,payload.blackUserId])if(uid)store.emitToUser?.(uid,'match:aborted',event);
    await mustPersist()();
    await admin.audit(req,{action:'match_abort_completed',reason:body.reason,before,after:{status:'aborted'},reference:id});
    res.json({aborted:true,id});
  });

  read('/players/:id/grants',async(req,res)=>{
    const u=player(store,String(req.params.id));
    const rows=await requireDb(admin).query('SELECT * FROM admin_manual_grants WHERE user_id=$1 ORDER BY created_at DESC',[u.id]);
    const profile=store.profiles.get(u.id);
    const result=pageList(req,rows.rows.map(grantRow));
    res.json({...result,catalog:{kingdoms:store.config.registry.bots.map(b=>({id:b.id,armyId:b.armyId,name:b.kingName,elo:b.targetElo,artwork:b.assets.portraitPath})),
      armies:store.config.registry.bots.map(b=>({id:b.armyId,name:b.armyName,artwork:b.assets.armyArtworkPath,pieceDirectory:b.assets.pieceDirectory})),relics:relicCatalogue().filter(r=>r.requiredVerifiedWins>0).map(r=>({...r,artwork:r.assetPath}))},
      ownerEntitlements:ownerEntitlements(store,u.id),
      balances:{xp:profile?.totalXp??null,ap:profile?.apBalance??null},availableKinds:['kingdom','army',...(relicCatalogue().length?['relic']:[])]});
  });
  mutate('/players/:id/grants',async(req,res)=>{
    const u=player(store,String(req.params.id));admin.assertTargetNotOwner(u.id);
    if(u.isGuest || u.status!=='active')throw new DomainError(409,'Grants require an active registered account');
    const body=z.object({kind:z.enum(['kingdom','army','relic']),ids:z.array(z.string().min(1).max(100)).min(1).max(27),reason,confirmBulk:z.boolean().optional()}).parse(req.body);
    const ids=[...new Set(body.ids)];
    if(ids.length>1&&!body.confirmBulk)throw new DomainError(400,'Bulk grants require explicit confirmation');
    for(const id of ids){const valid=body.kind==='kingdom'?store.getBotById(id):body.kind==='army'?store.getBotByArmyId(id):relicCatalogue().find(r=>r.id===id&&r.requiredVerifiedWins>0);if(!valid)throw new DomainError(400,'Unknown catalogue item');}
    const actor=admin.actor(req).userId;
    const granted=await transaction(requireDb(admin),async db=>{
      const out:AdminGrant[]=[];
      for(const resource of ids){
        const result=await db.query(`INSERT INTO admin_manual_grants(user_id,kind,resource_id,reason,issued_by)
          VALUES($1,$2,$3,$4,$5) ON CONFLICT DO NOTHING RETURNING *`,[u.id,body.kind,resource,body.reason,actor]);
        if(result.rows[0])out.push(grantRow(result.rows[0]));
      }
      await admin.audit(req,{action:'manual_grant',targetUserId:u.id,reason:body.reason,after:{kind:body.kind,requested:ids,granted:out.map(g=>g.id)}},db);
      return out;
    });
    for(const g of granted)state.grants.set(g.id,g);
    if(granted.length)store.pushNotification(u.id,'admin_grant','Rewards granted','An administrator granted progression items to your account.');
    res.status(201).json({items:granted,alreadyGranted:ids.length-granted.length});
  });
  mutate('/players/:id/grants/:grantId/revoke',async(req,res)=>{
    const u=player(store,String(req.params.id));admin.assertTargetNotOwner(u.id);
    const grantId=uuid.parse(req.params.grantId),body=z.object({reason}).parse(req.body);
    const actor=admin.actor(req).userId;
    const grant=await transaction(requireDb(admin),async db=>{
      const existing=await db.query('SELECT * FROM admin_manual_grants WHERE id=$1 AND user_id=$2 FOR UPDATE',[grantId,u.id]);
      if(!existing.rows[0])throw new DomainError(404,'Grant not found');
      if(existing.rows[0].revoked_at)return grantRow(existing.rows[0]);
      const result=await db.query('UPDATE admin_manual_grants SET revoked_at=now(),revoked_by=$3,revoke_reason=$4 WHERE id=$1 AND user_id=$2 RETURNING *',[grantId,u.id,actor,body.reason]);
      const g=grantRow(result.rows[0]);
      await admin.audit(req,{action:'manual_grant_revoke',targetUserId:u.id,reason:body.reason,before:grantRow(existing.rows[0]),after:g,reference:grantId},db);
      return g;
    });
    state.grants.delete(grantId);
    // Manual grant never owns the ordinary earned record. Restore standard
    // only if equipped and neither the independent earned nor another grant exists.
    const profile=store.profiles.get(u.id),earned=store.armyOwnership.get(u.id)?.get(grant.resourceId);
    if(grant.kind==='army'&&profile?.equippedArmyId===grant.resourceId&&(!earned||earned.revoked)&&!effectiveArmyOwned(store,u.id,grant.resourceId)){
      profile.equippedArmyId='standard';
      await mustPersist()();
    }
    res.json(grant);
  });

  async function adjustmentReplay(userId:string,kind:'rating'|'rewards',key:string,fingerprint:string) {
    const prior=await requireDb(admin).query('SELECT * FROM admin_adjustments WHERE user_id=$1 AND kind=$2 AND idempotency_key=$3',[userId,kind,key]);
    if(!prior.rows[0])return null;
    if(prior.rows[0].fingerprint!==fingerprint)throw new DomainError(409,'Idempotency key was used with a different request');
    if(prior.rows[0].status!=='applied')throw new DomainError(409,'Previous adjustment needs reconciliation; do not retry with a new key');
    return adjustmentRow(prior.rows[0]);
  }
  // Apply a single, idempotent write-ahead adjustment. Snapshot persistence is
  // the authoritative runtime write path. If its outcome is uncertain, leave
  // the durable ledger pending/uncertain and refuse replay (never double grant).
  async function applyAdjustment(req:Request,p:{
    userId:string; kind:'rating'|'rewards'; category?:TimeCategory; key:string; fingerprint:string;
    before:Record<string,unknown>; after:Record<string,unknown>; reason:string; matchId?:string|null; reversalOf?:string|null;
    apply:()=>void;
  }) {
    const persist=mustPersist(),db=requireDb(admin);
    const previous=await adjustmentReplay(p.userId,p.kind,p.key,p.fingerprint);if(previous)return previous;
    // Pending rows block further adjustments to this user until support checks
    // persistence, preventing accidental additional grants after a crash.
    if(p.reversalOf){
      const reversed=await db.query('SELECT id FROM admin_adjustments WHERE reversal_of=$1',[p.reversalOf]);
      if(reversed.rowCount)throw new DomainError(409,'Adjustment already reversed or reversal needs reconciliation');
    }
    const uncertain=await db.query("SELECT id FROM admin_adjustments WHERE user_id=$1 AND status<>'applied' LIMIT 1",[p.userId]);
    if(uncertain.rowCount)throw new DomainError(409,'An earlier adjustment needs reconciliation');
    const actor=admin.actor(req).userId;
    const row=await transaction(db,async client=>{
      const result=await client.query(`INSERT INTO admin_adjustments(user_id,kind,category,idempotency_key,fingerprint,before_value,after_value,reason,match_id,reversal_of,created_by)
        VALUES($1,$2,$3,$4,$5,$6::jsonb,$7::jsonb,$8,$9,$10,$11) RETURNING *`,[
          p.userId,p.kind,p.category??null,p.key,p.fingerprint,JSON.stringify(p.before),JSON.stringify(p.after),p.reason,p.matchId??null,p.reversalOf??null,actor]);
      const resultRow=result.rows[0];
      await admin.audit(req,{action:`${p.kind}_adjustment_requested`,targetUserId:p.userId,reason:p.reason,before:p.before,after:p.after,reference:resultRow.id},client);
      return resultRow;
    });
    try {
      // The caller checks the profile/rating is still live before mutating,
      // in the same JS turn as this application.
      p.apply();
      await persist();
      return await transaction(db,async client=>{
        const result=await client.query("UPDATE admin_adjustments SET status='applied',applied_at=now() WHERE id=$1 RETURNING *",[row.id]);
        await admin.audit(req,{action:`${p.kind}_adjustment_applied`,targetUserId:p.userId,reason:p.reason,before:p.before,after:p.after,reference:row.id},client);
        return adjustmentRow(result.rows[0]);
      });
    } catch(e) {
      // A persistence failure is ambiguous: the DB may have committed. Do
      // not roll back memory blindly or replay a pending transaction.
      await db.query("UPDATE admin_adjustments SET status='uncertain' WHERE id=$1 AND status='pending'",[row.id]).catch(()=>{});
      await admin.audit(req,{action:`${p.kind}_adjustment_uncertain`,targetUserId:p.userId,reason:p.reason,reference:row.id,success:false}).catch(()=>{});
      throw new DomainError(503,'Adjustment outcome requires reconciliation; do not repeat it');
    }
  }
  read('/players/:id/adjustments',async(req,res)=>{
    const user=player(store,String(req.params.id));
    const rows=await requireDb(admin).query('SELECT * FROM admin_adjustments WHERE user_id=$1 ORDER BY created_at DESC',[user.id]);
    res.json(pageList(req,rows.rows.map(adjustmentRow)));
  });
  mutate('/players/:id/rewards',async(req,res)=>{
    const u=player(store,String(req.params.id));admin.assertTargetNotOwner(u.id);
    const b=z.object({xpDelta:z.number().int().min(-1_000_000).max(1_000_000).default(0),apDelta:z.number().int().min(-1_000_000).max(1_000_000).default(0),reason,idempotencyKey}).parse(req.body);
    if(!b.xpDelta&&!b.apDelta)throw new DomainError(400,'No adjustment specified');
    const replay=await adjustmentReplay(u.id,'rewards',b.idempotencyKey,sha(JSON.stringify(b)));if(replay){res.json(replay);return;}
    const response=await locked(u.id,async()=>{
      const profile=store.profiles.get(u.id);if(!profile)throw new DomainError(404,'Profile not available');
      const before={xp:profile.totalXp,ap:profile.apBalance},after={xp:before.xp+b.xpDelta,ap:before.ap+b.apDelta};
      if(after.xp<0||after.ap<0)throw new DomainError(400,'Balances cannot be negative');
      return applyAdjustment(req,{userId:u.id,kind:'rewards',key:b.idempotencyKey,fingerprint:sha(JSON.stringify(b)),before,after,reason:b.reason,apply:()=>{
        if(profile.totalXp!==before.xp||profile.apBalance!==before.ap)throw new Error('Balances changed while applying adjustment');
        store.creditXp(u.id,b.xpDelta,'admin_correction',null);
        store.mutateAp(u.id,b.apDelta,'admin_correction',null);
      }});
    });
    res.json(response);
  });
  mutate('/players/:id/ratings',async(req,res)=>{
    const u=player(store,String(req.params.id));admin.assertTargetNotOwner(u.id);
    const b=z.object({category:categories,delta:z.number().finite().min(-1000).max(1000),reason,idempotencyKey,matchId:uuid.optional()}).parse(req.body);
    if(!b.delta)throw new DomainError(400,'No rating adjustment specified');
    const previous=await adjustmentReplay(u.id,'rating',b.idempotencyKey,sha(JSON.stringify(b)));if(previous){res.json(previous);return;}
    if(b.matchId){
      const m=store.matches.get(b.matchId);
      if(!m||!['completed','invalidated'].includes(m.status)||![m.whiteUserId,m.blackUserId].includes(u.id))throw new DomainError(400,'Match does not belong to this player and rating category');
      const replay=m.ratingSystem==='overall_v1'?store.migratedCategoryRatingPoints.find(p=>p.matchId===m.id&&p.userId===u.id):undefined;
      if(m.ratingSystem==='overall_v1'&&!replay)throw new DomainError(400,'Archived match has no attributable active-category rating loss');
      if((replay?.timeCategory??m.timeCategory)!==b.category)throw new DomainError(400,'Match does not belong to this rating category');
      // A match-linked credit is a refund only if it compensates a recorded
      // loss exactly once. Generic manual corrections need no match reference.
      const loss=replay?.delta??(m.whiteUserId===u.id?m.ratingDeltaWhite:m.ratingDeltaBlack);
      const rated=m.ratingScope==='human_competitive'||(!m.ratingSystem&&m.mode==='ranked_online'&&Boolean(m.whiteUserId&&m.blackUserId));
      if(!rated||!loss||loss>=0||Math.abs(b.delta-Math.abs(loss))>0.0001)throw new DomainError(400,'Match refund must compensate the full recorded competitive rating loss exactly once');
      if(store.auditLogs.some(a=>a.action==='rating_refund_fair_play'&&a.entityId===u.id&&a.details.matchId===b.matchId&&a.details.timeCategory===b.category)){
        throw new DomainError(409,'This match was already refunded by fair play');
      }
      const prior=await requireDb(admin).query("SELECT id,idempotency_key FROM admin_adjustments WHERE user_id=$1 AND kind='rating' AND match_id=$2 AND reversal_of IS NULL",[u.id,b.matchId]);
      if(prior.rows.some(r=>r.idempotency_key!==b.idempotencyKey))throw new DomainError(409,'This match already has a rating refund');
    }
    const response=await locked(u.id,async()=>{
      if(store.getActiveCompetitiveMatchForUser(u.id))throw new DomainError(409,'Cannot adjust rating during an active match');
      const current=store.getCategoryRating(u.id,b.category);
      const before={...current},newRating=current.rating+b.delta;
      if(newRating<100||newRating>4000)throw new DomainError(400,'Rating outside permitted adjustment range');
      const after={...current,rating:newRating,peakRating:Math.max(current.peakRating??current.rating,newRating)};
      return applyAdjustment(req,{userId:u.id,kind:'rating',category:b.category,key:b.idempotencyKey,fingerprint:sha(JSON.stringify(b)),before,after,reason:b.reason,matchId:b.matchId,
        apply:()=>{
          if(store.getActiveCompetitiveMatchForUser(u.id)||store.getCategoryRating(u.id,b.category).rating!==before.rating)throw new Error('Rating changed while applying adjustment');
          store.ratings.get(u.id)![b.category]=after;
          if(b.matchId)store.logAudit(admin.actor(req).userId,'rating_refund_admin','user',u.id,{matchId:b.matchId,timeCategory:b.category,delta:b.delta});
        }});
    });
    res.json(response);
  });
  mutate('/players/:id/adjustments/:adjId/reverse',async(req,res)=>{
    const u=player(store,String(req.params.id));admin.assertTargetNotOwner(u.id);
    const body=z.object({reason,idempotencyKey}).parse(req.body),adjId=uuid.parse(req.params.adjId);
    const db=requireDb(admin);
    const result=await db.query("SELECT * FROM admin_adjustments WHERE id=$1 AND user_id=$2 AND status='applied' AND reversal_of IS NULL",[adjId,u.id]);
    const original=result.rows[0];
    if(!original)throw new DomainError(404,'Applied adjustment not found');
    const replay=await adjustmentReplay(u.id,original.kind,body.idempotencyKey,sha(JSON.stringify({adjId,...body})));if(replay){res.json(replay);return;}
    const response=await locked(u.id,async()=>{
      if(original.kind==='rating'){
        const cat=categories.parse(original.category);
        if(original.match_id&&store.matches.get(original.match_id)?.status==='invalidated')throw new DomainError(409,'A finalized fair-play correction cannot be reversed through its refund record');
        if(store.getActiveCompetitiveMatchForUser(u.id))throw new DomainError(409,'Player is currently in a match');
        const before={...store.getCategoryRating(u.id,cat)},rating=before.rating-(Number(original.after_value.rating)-Number(original.before_value.rating));
        if(rating<100||rating>4000)throw new DomainError(409,'Reversal would make rating invalid');
        const after={...before,rating};
        return applyAdjustment(req,{userId:u.id,kind:'rating',category:cat,key:body.idempotencyKey,fingerprint:sha(JSON.stringify({adjId,...body})),before,after,reason:body.reason,reversalOf:adjId,apply:()=>{
          if(store.getActiveCompetitiveMatchForUser(u.id)||store.getCategoryRating(u.id,cat).rating!==before.rating)throw new Error('Rating changed');
          store.ratings.get(u.id)![cat]=after;
          if(original.match_id)store.logAudit(admin.actor(req).userId,'rating_refund_admin_reversed','user',u.id,{matchId:original.match_id,timeCategory:cat,delta:-(Number(original.after_value.rating)-Number(original.before_value.rating))});
        }});
      }
      const p=store.profiles.get(u.id);if(!p)throw new DomainError(404,'Profile not found');
      const dx=Number(original.before_value.xp)-Number(original.after_value.xp), da=Number(original.before_value.ap)-Number(original.after_value.ap);
      const before={xp:p.totalXp,ap:p.apBalance},after={xp:p.totalXp+dx,ap:p.apBalance+da};
      if(after.xp<0||after.ap<0)throw new DomainError(409,'Reversal would make balance negative');
      return applyAdjustment(req,{userId:u.id,kind:'rewards',key:body.idempotencyKey,fingerprint:sha(JSON.stringify({adjId,...body})),before,after,reason:body.reason,reversalOf:adjId,apply:()=>{
        if(p.totalXp!==before.xp||p.apBalance!==before.ap)throw new Error('Balance changed');
        store.creditXp(u.id,dx,'admin_reversal',null);store.mutateAp(u.id,da,'admin_reversal',null);
      }});
    });
    res.json(response);
  });

  read('/players/:id/recovery',async(req,res)=>{
    const u=player(store,String(req.params.id));
    const result=await requireDb(admin).query(`SELECT c.*,v.provider_status,v.previous_notice_status,v.expires_at,v.ownership_verified_at,v.completed_at
      FROM admin_recovery_cases c LEFT JOIN admin_email_verifications v ON v.case_id=c.id WHERE c.user_id=$1 ORDER BY c.created_at DESC`,[u.id]);
    res.json({...pageList(req,result.rows.map(recoveryRow)),emailConfigured:Boolean(deps.sendPasswordReset),
      verifiedEmail:Boolean(u.emailVerified),emailChangeAvailable:emailRecovery.configured,
      emailChangeNote:emailRecovery.configured?'Player must authenticate, prove account ownership and verify the proposed new email. Admin cannot transfer ownership directly.':'Case may be opened; verified email delivery is not configured.'});
  });
  mutate('/players/:id/password-reset',async(req,res)=>{
    const u=player(store,String(req.params.id));admin.assertTargetNotOwner(u.id);
    const b=z.object({reason}).parse(req.body);
    if(!deps.sendPasswordReset)throw new DomainError(503,'Password recovery email delivery is not configured');
    if(u.isGuest||!u.email||!u.emailVerified||u.status!=='active')throw new DomainError(409,'Verified active email account required');
    await locked(u.id,async()=>{
      const now=Date.now();
      const recent=[...store.passwordResetTokens.values()].some(t=>t.userId===u.id&&Date.parse(t.createdAt)>now-5*60_000);
      if(recent)throw new DomainError(429,'Please wait before sending another reset link');
      await admin.audit(req,{action:'password_reset_requested',targetUserId:u.id,reason:b.reason});
      const reset=store.createPasswordResetRequest(u.email!);
      if(!reset.issued||reset.userId!==u.id||!reset.rawToken)throw new DomainError(409,'Reset request cannot be issued');
      await mustPersist()();
      try {
        await deps.sendPasswordReset!(u.email!,reset.rawToken);
        await admin.audit(req,{action:'password_reset_dispatched',targetUserId:u.id,reason:b.reason});
      }catch{
        // Invalidate newly issued token on known send failure. No token is
        // exposed or logged, including in the API response.
        const token=store.passwordResetTokens.get(sha(reset.rawToken));if(token)token.usedAt=new Date().toISOString();
        await mustPersist()();
        await admin.audit(req,{action:'password_reset_delivery_failed',targetUserId:u.id,reason:b.reason,success:false});
        throw new DomainError(503,'Reset link delivery failed');
      }
    });
    res.json({status:'provider_accepted'});
  });
  mutate('/players/:id/recovery',async(req,res)=>{
    const u=player(store,String(req.params.id));admin.assertTargetNotOwner(u.id);
    if(u.isGuest)throw new DomainError(409,'Registered account required');
    const b=z.object({reason,newEmail:z.string().trim().toLowerCase().email().max(254).optional()}).parse(req.body);
    if(b.newEmail && [...store.users.values()].some(other=>other.id!==u.id&&other.email?.toLowerCase()===b.newEmail))throw new DomainError(400,'Proposed email is unavailable');
    const actor=admin.actor(req).userId;
    const record=await transaction(requireDb(admin),async db=>{
      const rows=await db.query("SELECT * FROM admin_recovery_cases WHERE user_id=$1 AND status IN ('ownership_verification_required','email_verification_pending') LIMIT 1",[u.id]);
      if(rows.rowCount)throw new DomainError(409,'A recovery case is already open');
      const result=await db.query('INSERT INTO admin_recovery_cases(user_id,new_email,reason,issued_by) VALUES($1,$2,$3,$4) RETURNING *',[u.id,b.newEmail??null,b.reason,actor]);
      const r=recoveryRow(result.rows[0]);await admin.audit(req,{action:'ownership_recovery_case_opened',targetUserId:u.id,reason:b.reason,after:{status:r.status,caseId:r.id},reference:r.id},db);return r;
    });
    res.status(201).json(record);
  });

  // Account support actions are explicit and independently audited. The
  // immutable owner is never a target and no credential is returned.
  mutate('/players/:id/profile',async(req,res)=>{
    const u=player(store,String(req.params.id));admin.assertTargetNotOwner(u.id);
    const body=z.object({reason,username:z.string().trim().min(3).max(24).optional(),
      displayName:z.string().trim().min(2).max(32).optional(),countryCode:z.string().trim().toUpperCase().length(2).optional()}).strict().parse(req.body);
    if(!body.username&&!body.displayName&&!body.countryCode)throw new DomainError(400,'No supported profile correction specified');
    if(body.username){
      const check=validateUsername(body.username);
      if(!check.valid)throw new DomainError(400,check.error??'Invalid username');
      if([...store.users.values()].some(v=>v.id!==u.id&&v.status!=='deleted'&&v.username.toLowerCase()===check.normalized.toLowerCase()))throw new DomainError(409,'Username unavailable');
      body.username=check.normalized;
    }
    if(body.countryCode&&!isValidCountryCode(body.countryCode))throw new DomainError(400,'Unsupported country');
    const profile=store.profiles.get(u.id);if(!profile)throw new DomainError(404,'Profile not found');
    const before={username:u.username,displayName:profile.displayName,countryCode:profile.countryCode??null};
    const persist=mustPersist();
    await locked(u.id,async()=>{
      let floor:number|null=null;
      await transaction(requireDb(admin),async db=>{
        if(body.username&&body.username!==u.username)floor=await admin.revokePlayerSessions(db,u.id);
        await admin.audit(req,{action:'profile_correction_requested',targetUserId:u.id,reason:body.reason,before,
          after:{username:body.username??before.username,displayName:body.displayName??before.displayName,countryCode:body.countryCode??before.countryCode}},db);
      });
      if(floor!==null)admin.notifySessionRevocation(u.id,floor);
      store.updateUserProfile(u.id,{username:body.username,displayName:body.displayName,countryCode:body.countryCode});
      await persist();
      await admin.audit(req,{action:'profile_correction_applied',targetUserId:u.id,reason:body.reason,before,
        after:{username:u.username,displayName:profile.displayName,countryCode:profile.countryCode??null}});
    });
    res.json({id:u.id,username:u.username,displayName:profile.displayName,countryCode:profile.countryCode??null});
  });
  mutate('/players/:id/logout',async(req,res)=>{
    const u=player(store,String(req.params.id));admin.assertTargetNotOwner(u.id);
    const b=z.object({reason}).parse(req.body);
    const floor=await transaction(requireDb(admin),async db=>{
      const v=await admin.revokePlayerSessions(db,u.id);
      await admin.audit(req,{action:'all_player_sessions_revoked',targetUserId:u.id,reason:b.reason,after:{revoked:true}},db);
      return v;
    });
    admin.notifySessionRevocation(u.id,floor);
    await deps.ensurePersisted?.();
    res.json({revoked:true});
  });
  mutate('/players/:id/avatar/remove',async(req,res)=>{
    const u=player(store,String(req.params.id));admin.assertTargetNotOwner(u.id);
    const b=z.object({reason,confirmation:z.literal('REMOVE')}).parse(req.body);
    const profile=store.profiles.get(u.id);if(!profile)throw new DomainError(404,'Profile not found');
    if(!deps.avatarStorage)throw new DomainError(503,'Administration avatar storage is unavailable');
    const persist=mustPersist(), before={avatarVersion:profile.avatarVersion??0};
    await admin.audit(req,{action:'avatar_removal_requested',targetUserId:u.id,reason:b.reason,before});
    await deps.avatarStorage.delete(u.id);profile.avatarVersion=0;
    await persist();
    await admin.audit(req,{action:'avatar_removed',targetUserId:u.id,reason:b.reason,before,after:{avatarVersion:0}});
    res.json({removed:true,avatarVersion:0});
  });
  read('/appeals',(req,res)=>res.json(pageList(req,[...store.appeals.values()].sort((a,b)=>b.createdAt.localeCompare(a.createdAt)))));
  mutate('/appeals/:id',async(req,res)=>{
    const id=uuid.parse(req.params.id),b=z.object({status:z.enum(['under_review','approved','denied']),reason,restoreAccess:z.boolean().optional()}).parse(req.body);
    const a=store.appeals.get(id);if(!a)throw new DomainError(404,'Appeal not found');
    const u=player(store,a.userId);admin.assertTargetNotOwner(u.id);
    const sanction=store.sanctions.get(a.sanctionId);
    if(!sanction||sanction.userId!==u.id)throw new DomainError(409,'Appeal sanction no longer exists');
    if(!['submitted','under_review'].includes(a.status))throw new DomainError(409,'Appeal has already been decided');
    if(b.restoreAccess&&(b.status!=='approved'||!['temporary_ban','permanent_ban'].includes(sanction.sanctionType)))throw new DomainError(400,'Explicit approved ban appeal required for account restoration');
    const persist=mustPersist(), before={status:a.status,sanctionActive:sanction.active,accountStatus:u.status};
    await admin.withTargetMutation(u.id,async()=>{
    await admin.audit(req,{action:'appeal_decision_requested',targetUserId:u.id,reason:b.reason,before,reference:id});
    // No automated reward refund; this is independent, manually reviewed access
    // restoration and never removes unrelated active bans or restrictions.
    if(b.restoreAccess){
      sanction.active=false;
      const other=[...store.sanctions.values()].some(s=>s.id!==sanction.id&&s.userId===u.id&&s.active&&['temporary_ban','permanent_ban'].includes(s.sanctionType));
      if(!other&&!admin.hasRestriction(u.id,'account')&&['banned','suspended'].includes(u.status))u.status='active';
    }
    a.status=b.status;a.reviewerNotes=b.reason;
    await persist();
    await admin.audit(req,{action:'appeal_decision_applied',targetUserId:u.id,reason:b.reason,before,after:{status:a.status,sanctionActive:sanction.active,accountStatus:u.status},reference:id});
    store.pushNotification(u.id,'appeal_reviewed','Appeal reviewed','An administrator has reviewed your appeal.');
    });
    res.json({id,status:a.status,accountStatus:u.status});
  });
  read('/bots',(req,res)=>{
    const list=[...store.aiIdentities.values()].map(a=>({id:a.id,displayName:a.displayName,handle:a.handle,
      countryCode:a.countryCode,countryFlag:a.countryFlag,avatarId:a.avatarId,personality:a.personality,openingPreferences:a.openingPreferences,
      calibratedStrengthElo:a.calibratedStrengthElo,active:a.active,totalGames:a.totalGames,wins:a.wins,losses:a.losses,draws:a.draws,
      engineConfig:a.engineConfig,winRate:a.totalGames?a.wins/a.totalGames:null,editableFields:['active','displayName','countryCode','calibratedStrengthElo']}));
    res.json(pageList(req,list));
  });
  mutate('/bots/:id',async(req,res)=>{
    const b=z.object({reason,active:z.boolean().optional(),displayName:z.string().trim().min(2).max(40).optional(),countryCode:z.string().length(2).toUpperCase().optional(),calibratedStrengthElo:z.number().int().min(100).max(3200).optional()}).strict().parse(req.body);
    const id=uuid.parse(req.params.id),ai=store.aiIdentities.get(id);
    if(!ai)throw new DomainError(404,'AI identity not found');
    if([...store.matches.values()].some(m=>m.aiIdentityId===id&&['active','waiting_for_players','waiting'].includes(m.status)))throw new DomainError(409,'Cannot modify an AI currently in a match');
    const country=b.countryCode?getCountryByCode(b.countryCode):null;
    if(b.countryCode&&country?.code!==b.countryCode)throw new DomainError(400,'Unsupported country');
    if(b.countryCode&&b.countryCode!==ai.countryCode&&!b.displayName)throw new DomainError(400,'Changing country requires confirming the display name as well');
    const before={active:ai.active,displayName:ai.displayName,countryCode:ai.countryCode,countryFlag:ai.countryFlag,calibratedStrengthElo:ai.calibratedStrengthElo};
    const after={active:b.active??ai.active,displayName:b.displayName??ai.displayName,countryCode:country?.code??ai.countryCode,countryFlag:country?.flag??ai.countryFlag,calibratedStrengthElo:b.calibratedStrengthElo??ai.calibratedStrengthElo};
    await locked('ai:'+id,async()=>{
      state.changingAi.add(id);
      try {
      const actor=admin.actor(req).userId;
      const safe=aiOverrideSchema.parse(after);
      await transaction(requireDb(admin),async db=>{
        if([...store.matches.values()].some(m=>m.aiIdentityId===id&&['active','waiting_for_players','waiting'].includes(m.status)))throw new DomainError(409,'AI entered a match; try later');
        await db.query(`INSERT INTO admin_ai_overrides(ai_id,payload,modified_by) VALUES($1,$2::jsonb,$3)
          ON CONFLICT(ai_id) DO UPDATE SET payload=EXCLUDED.payload,modified_by=EXCLUDED.modified_by,updated_at=now()`,[id,JSON.stringify(safe),actor]);
        await db.query('UPDATE ai_identities SET display_name=$2,country_code=$3,calibrated_strength_elo=$4,active=$5 WHERE id=$1',[id,safe.displayName,safe.countryCode,safe.calibratedStrengthElo,safe.active]);
        await admin.audit(req,{action:'bot_configuration_applied',reason:b.reason,before,after,reference:id},db);
      });
      applyAiOverride(store,id,safe);
      } finally { state.changingAi.delete(id); }
    });
    res.json({id,...after});
  });
  const kingdomItem=(b:typeof store.config.registry.bots[number])=>({...b,enabled:kingdomEnabled(store,b.id),armyAvailable:kingdomArmyAvailable(store,b.id),
    editableFields:['enabled','armyAvailable','requiredConquestWins','requiredOnlineGamesGate','pointsPrice','veteranGamesRequired','veteranWinsRequired']});
  read('/kingdoms',(req,res)=>res.json({...pageList(req,store.config.registry.bots.map(kingdomItem)),notice:'Identity, artwork, Elo ladder and order remain deployment-managed. Earned progression is preserved.'}));
  mutate('/kingdoms/:id',async(req,res)=>{
    const id=z.string().min(3).max(120).parse(req.params.id);
    const bot=store.getBotById(id);if(!bot)throw new DomainError(404,'Kingdom not found');
    const b=z.object({reason,settings:kingdomOverrideSchema.partial()}).parse(req.body);
    if(!Object.keys(b.settings).length)throw new DomainError(400,'No supported Kingdom controls specified');
    await locked('kingdom:'+id,async()=>{
      state.changingKingdoms.add(id);
      try {
      if([...store.matches.values()].some(m=>m.botId===id&&m.status==='active'))throw new DomainError(409,'Wait for active Kingdom games to finish');
      const before=kingdomOverrideSchema.parse({enabled:kingdomEnabled(store,id),armyAvailable:kingdomArmyAvailable(store,id),
        requiredConquestWins:bot.requiredConquestWins,requiredOnlineGamesGate:store.config.gates.onlineGatesByElo[String(bot.targetElo)]??bot.requiredOnlineGamesGate,
        pointsPrice:bot.pointsPrice,veteranGamesRequired:bot.veteranGamesRequired,veteranWinsRequired:bot.veteranWinsRequired});
      const after=kingdomOverrideSchema.parse({...before,...b.settings});
      if(after.veteranWinsRequired>after.veteranGamesRequired)throw new DomainError(400,'Required wins cannot exceed required games');
      const actor=admin.actor(req).userId;
      await transaction(requireDb(admin),async db=>{
        if([...store.matches.values()].some(m=>m.botId===id&&m.status==='active'))throw new DomainError(409,'Kingdom game started; retry later');
        await db.query(`INSERT INTO admin_kingdom_overrides(bot_id,payload,modified_by) VALUES($1,$2::jsonb,$3)
          ON CONFLICT(bot_id) DO UPDATE SET payload=EXCLUDED.payload,modified_by=EXCLUDED.modified_by,updated_at=now()`,[id,JSON.stringify(after),actor]);
        await db.query('UPDATE bots SET required_conquest_wins=$2,required_online_games_gate=$3,points_price=$4,veteran_games_required=$5,veteran_wins_required=$6 WHERE id=$1',
          [id,after.requiredConquestWins,after.requiredOnlineGamesGate,after.pointsPrice,after.veteranGamesRequired,after.veteranWinsRequired]);
        await admin.audit(req,{action:'kingdom_configuration_applied',reason:b.reason,before,after,reference:id},db);
      });
      applyKingdomOverride(store,id,after);
      } finally {state.changingKingdoms.delete(id);}
    });
    res.json(kingdomItem(bot));
  });
  read('/reports',(req,res)=>{
    const q=z.object({status:z.enum(['open','reviewed','dismissed','escalated','under_review','action_required','resolved','rejected','appealed']).optional()}).parse(req.query);
    const items=[...store.reports.values()].filter(r=>!q.status||r.status===q.status).sort((a,b)=>b.createdAt.localeCompare(a.createdAt));
    res.json({...pageList(req,items),investigations:[...store.investigations.values()].sort((a,b)=>Number(['cleared','sanctioned'].includes(a.status))-Number(['cleared','sanctioned'].includes(b.status))||b.createdAt.localeCompare(a.createdAt)).slice(0,100),appeals:[...store.appeals.values()].slice(0,100)});
  });
  read('/investigations',(req,res)=>{
    const {status}=z.object({status:z.enum(['open','screening','deep_review','cleared','sanctioned']).optional()}).parse(req.query);
    const items=[...store.investigations.values()].filter(i=>!status||i.status===status).sort((a,b)=>b.createdAt.localeCompare(a.createdAt));
    res.json(pageList(req,items));
  });
  mutate('/investigations/:id/resolve',async(req,res)=>{
    const {decision,notes}=z.object({decision:z.enum(['cleared','sanctioned']),notes:z.string().trim().min(3).max(1000)}).parse(req.body);
    const id=uuid.parse(req.params.id), investigation=store.investigations.get(id);
    if(!investigation)throw new DomainError(404,'Investigation not found');
    const m=investigation.matchId?store.matches.get(investigation.matchId):undefined;
    if(investigation.userId===admin.ownerId||admin.isOwner(m?.whiteUserId)||admin.isOwner(m?.blackUserId))throw new DomainError(403,'Cannot resolve an investigation involving the owner');
    const before={...investigation}, actor=admin.actor(req).userId, persist=mustPersist();
    const result=await admin.withTargetMutation(investigation.userId,async()=>{
      await admin.audit(req,{action:'investigation_resolution_requested',targetUserId:investigation.userId,reason:notes,before,reference:id});
      const outcome=store.resolveInvestigation(actor,id,decision,notes);
      const user=store.users.get(investigation.userId);
      if(user&&decision==='sanctioned'&&before.status!=='sanctioned'){
        user.tokenVersion=(user.tokenVersion??1)+1;
        store.onCredentialVersionChanged?.(user.id);
      }
      await persist();
      if(user&&decision==='sanctioned')admin.notifySessionRevocation(user.id,user.tokenVersion??1);
      await admin.audit(req,{action:'investigation_resolved',targetUserId:investigation.userId,reason:notes,before,after:outcome,reference:id});
      return outcome;
    });
    res.json(result);
  });
  mutate('/reports/:id',async(req,res)=>{
    const b=z.object({status:z.enum(['open','reviewed','dismissed','escalated','under_review','action_required','resolved','rejected','appealed']),reason}).parse(req.body);
    const id=uuid.parse(req.params.id),r=store.reports.get(id);
    if(!r)throw new DomainError(404,'Report not found');
    if(r.reportedUserId===admin.ownerId || r.reporterId===admin.ownerId)throw new DomainError(403,'Cannot administer a report involving the owner');
    admin.assertNoCompetitiveConflict(r.reporterId);
    const before={status:r.status},after={status:b.status},persist=mustPersist();
    await admin.withTargetMutation(r.reportedUserId,async()=>{
    await admin.audit(req,{action:'report_status_requested',targetUserId:r.reportedUserId,reason:b.reason,before,after,reference:id});
    r.status=b.status;
    await persist();
    await admin.audit(req,{action:'report_status_applied',targetUserId:r.reportedUserId,reason:b.reason,before,after,reference:id});
    });
    res.json(r);
  });

  const ticketCategories=z.enum(['account_recovery','lost_progression','missing_rewards','incorrect_rating','game_crash','matchmaking','voice_chess','player_report','ban_appeal','other']);
  const ticketCreate=z.object({subject:z.string().trim().min(3).max(140),category:ticketCategories,message:z.string().trim().min(5).max(4000),matchId:uuid.optional()});
  const bodyText=z.string().trim().min(1).max(4000);
  const insertTicket=async(db:PoolClient,uid:string,body:z.infer<typeof ticketCreate>)=>{
    if(body.matchId){
      const m=store.matches.get(body.matchId);
      if(!m||!([m.whiteUserId,m.blackUserId].includes(uid)))throw new DomainError(400,'Match not available to this player');
    }
    const count=await db.query("SELECT COUNT(*)::int count FROM admin_support_tickets WHERE user_id=$1 AND created_at>now()-INTERVAL '1 hour'",[uid]);
    if(Number(count.rows[0]?.count??0)>=3)throw new DomainError(429,'Too many recent support requests');
    const result=await db.query('INSERT INTO admin_support_tickets(user_id,subject,category,match_id) VALUES($1,$2,$3,$4) RETURNING *',[
      uid,body.subject,body.category,body.matchId??null]);
    const row=result.rows[0];
    await db.query('INSERT INTO admin_support_messages(ticket_id,actor_id,body) VALUES($1,$2,$3)',[row.id,uid,sanitizeMessage(body.message)]);
    return ticketRow(row);
  };
  const getMessages=async(db:Pool,id:string,includeInternal:boolean)=>{
    const result=await db.query('SELECT id,actor_id,body,internal,created_at FROM admin_support_messages WHERE ticket_id=$1 AND ($2::boolean OR NOT internal) ORDER BY created_at DESC LIMIT 300',[id,includeInternal]);
    return result.rows.reverse().map(r=>({id:r.id,actorId:r.actor_id,body:r.body,internal:r.internal,createdAt:dateIso(r.created_at)}));
  };
  read('/support',async(req,res)=>{
    const q=z.object({status:z.enum(['open','in_progress','awaiting_player','resolved','closed']).optional()}).parse(req.query);
    const pagingInput=paging.parse(req.query);
    const search=pagingInput.search??'';
    const args=[q.status??null,search,pagingInput.limit,(pagingInput.page-1)*pagingInput.limit];
    const filter="WHERE ($1::text IS NULL OR t.status=$1) AND ($2::text='' OR t.subject ILIKE '%'||$2||'%' OR u.username ILIKE '%'||$2||'%' OR t.id::text=$2)";
    const counts=await requireDb(admin).query(`SELECT count(*)::int count FROM admin_support_tickets t JOIN users u ON u.id=t.user_id ${filter}`,args.slice(0,2));
    const rows=await requireDb(admin).query(`SELECT t.*,u.username FROM admin_support_tickets t JOIN users u ON u.id=t.user_id ${filter} ORDER BY updated_at DESC LIMIT $3 OFFSET $4`,args);
    res.json({items:rows.rows.map(r=>({...ticketRow(r),username:r.username})),total:counts.rows[0]?.count??0,page:pagingInput.page,limit:pagingInput.limit});
  });
  read('/support/:id',async(req,res)=>{
    const id=uuid.parse(req.params.id),db=requireDb(admin),rows=await db.query('SELECT * FROM admin_support_tickets WHERE id=$1',[id]);
    if(!rows.rows[0])throw new DomainError(404,'Ticket not found');
    res.json({...ticketRow(rows.rows[0]),messages:await getMessages(db,id,true)});
  });
  mutate('/support/:id',async(req,res)=>{
    const id=uuid.parse(req.params.id),b=z.object({reason,status:z.enum(['open','in_progress','awaiting_player','resolved','closed']).optional(),
      priority:z.enum(['low','normal','high','urgent']).optional(),reply:bodyText.optional(),internalNote:bodyText.optional()}).parse(req.body);
    if(!b.status&&!b.priority&&!b.reply&&!b.internalNote)throw new DomainError(400,'No ticket updates specified');
    const actor=admin.actor(req).userId;
    const target=(await requireDb(admin).query('SELECT user_id FROM admin_support_tickets WHERE id=$1',[id])).rows[0]?.user_id;
    if(!target)throw new DomainError(404,'Ticket not found');
    const ticket=await admin.withTargetMutation(target,()=>transaction(requireDb(admin),async db=>{
      const existing=await db.query('SELECT * FROM admin_support_tickets WHERE id=$1 FOR UPDATE',[id]);
      const row=existing.rows[0];if(!row)throw new DomainError(404,'Ticket not found');
      admin.assertTargetNotOwner(row.user_id);
      const result=await db.query('UPDATE admin_support_tickets SET status=COALESCE($2,status), priority=COALESCE($3,priority),updated_at=now() WHERE id=$1 RETURNING *',[id,b.status??null,b.priority??null]);
      if(b.reply)await db.query('INSERT INTO admin_support_messages(ticket_id,actor_id,body,internal) VALUES($1,$2,$3,false)',[id,actor,sanitizeMessage(b.reply)]);
      if(b.internalNote)await db.query('INSERT INTO admin_support_messages(ticket_id,actor_id,body,internal) VALUES($1,$2,$3,true)',[id,actor,sanitizeMessage(b.internalNote)]);
      await admin.audit(req,{action:'support_ticket_updated',targetUserId:row.user_id,reason:b.reason,before:{status:row.status,priority:row.priority},
        after:{status:result.rows[0].status,priority:result.rows[0].priority,replied:Boolean(b.reply),internalNoteAdded:Boolean(b.internalNote)},reference:id},db);
      return ticketRow(result.rows[0]);
    }));
    if(b.reply)store.pushNotification(ticket.userId,'support_reply','Support replied','Open Help & Support to read the reply.');
    res.json({...ticket,messages:await getMessages(requireDb(admin),id,true)});
  });
  // An account ban revokes all ordinary tokens. Let a banned player
  // verify their credentials solely to submit an appeal; never mint a session,
  // reveal whether an account exists, or store raw credentials.
  const appealIpLimiter=createExpressRateLimiter({name:'support_appeal_ip',maxRequests:6,windowMs:30*60_000,redis:deps.redis});
  const appealAccountLimiter=createExpressRateLimiter({name:'support_appeal_account',maxRequests:4,windowMs:30*60_000,redis:deps.redis,
    keyFn:req=>typeof req.body?.email==='string'&&req.body.email.length<=254?sha(req.body.email.trim().toLowerCase()):null});
  publicRouter.post('/support/appeal',appealIpLimiter,appealAccountLimiter,wrap(async(req,res)=>{
    await ready; const db=requireDb(admin);
    const body=z.object({email:z.string().trim().toLowerCase().email().max(254),password:z.string().min(1).max(MAX_PASSWORD_LENGTH),
      statement:z.string().trim().min(10).max(4000)}).parse(req.body);
    sanitizeMessage(body.statement);
    const u=[...store.users.values()].find(v=>!v.isGuest&&v.email?.toLowerCase()===body.email);
    // Constant-form password hashing for missing or non-password accounts.
    const valid=await verifyPasswordAsync(body.password,u?.passwordHash??('support_dummy_salt:'+ '0'.repeat(128))).catch(()=>false);
    if(valid&&u&&u.id!==admin.ownerId&&(u.status==='banned'||u.status==='suspended'||admin.hasRestriction(u.id,'account'))){
      await transaction(db,client=>insertTicket(client,u.id,{subject:'Account restriction appeal',category:'ban_appeal',message:body.statement})).catch(err=>{
        if(!(err instanceof DomainError&&err.statusCode===429))throw err;
      });
    }
    res.status(202).json({message:'If the credentials match a restricted account, the appeal has been submitted for review.'});
  }));
  publicRouter.get('/support/tickets',wrap(async(req,res)=>{
    await ready;const uid=publicUser(store,req,true,admin)!;
    const p=paging.parse(req.query),db=requireDb(admin);
    const result=await db.query('SELECT * FROM admin_support_tickets WHERE user_id=$1 ORDER BY updated_at DESC LIMIT $2 OFFSET $3',[uid,p.limit,(p.page-1)*p.limit]);
    const total=await db.query('SELECT count(*)::int count FROM admin_support_tickets WHERE user_id=$1',[uid]);
    res.json({items:result.rows.map(ticketRow),total:total.rows[0]?.count??0,page:p.page,limit:p.limit});
  }));
  publicRouter.post('/support/tickets',wrap(async(req,res)=>{
    await ready;const uid=publicUser(store,req,true,admin)!,body=ticketCreate.parse(req.body);
    const record=await transaction(requireDb(admin),db=>insertTicket(db,uid,body));res.status(201).json(record);
  }));
  publicRouter.get('/support/tickets/:id',wrap(async(req,res)=>{
    await ready;const uid=publicUser(store,req,true,admin)!,id=uuid.parse(req.params.id),db=requireDb(admin);
    const rows=await db.query('SELECT * FROM admin_support_tickets WHERE id=$1 AND user_id=$2',[id,uid]);
    if(!rows.rows[0])throw new DomainError(404,'Ticket not found');
    res.json({...ticketRow(rows.rows[0]),messages:await getMessages(db,id,false)});
  }));
  publicRouter.post('/support/tickets/:id/replies',wrap(async(req,res)=>{
    await ready;const uid=publicUser(store,req,true,admin)!,id=uuid.parse(req.params.id),body=z.object({message:bodyText}).parse(req.body);
    await transaction(requireDb(admin),async db=>{
      const row=await db.query('SELECT * FROM admin_support_tickets WHERE id=$1 AND user_id=$2 FOR UPDATE',[id,uid]);
      if(!row.rows[0])throw new DomainError(404,'Ticket not found');
      const count=await db.query("SELECT count(*)::int count FROM admin_support_messages WHERE ticket_id=$1 AND actor_id=$2 AND created_at>now()-INTERVAL '1 hour'",[id,uid]);
      if(Number(count.rows[0]?.count??0)>=15)throw new DomainError(429,'Too many recent replies');
      if(row.rows[0].status==='closed')throw new DomainError(409,'Ticket closed; open a new request if needed');
      await db.query('INSERT INTO admin_support_messages(ticket_id,actor_id,body) VALUES($1,$2,$3)',[id,uid,sanitizeMessage(body.message)]);
      await db.query("UPDATE admin_support_tickets SET status=CASE WHEN status IN ('resolved','awaiting_player') THEN 'open' ELSE status END,updated_at=now() WHERE id=$1",[id]);
    });
    res.status(201).json({accepted:true});
  }));

  read('/config',async(req,res)=>{
    const versions=await requireDb(admin).query('SELECT version,settings,reason,created_at FROM admin_remote_settings ORDER BY version DESC LIMIT 30');
    res.json({settings:state.settings,version:state.version,updatedAt:state.updatedAt,availableKeys:Object.keys(defaultRemoteSettings),
      history:versions.rows.map(r=>({version:String(r.version),settings:r.settings,reason:r.reason,createdAt:dateIso(r.created_at)}))});
  });
  async function saveSettings(req:Request,settings:AdminRemoteSettings,why:string) {
    if(settings.mandatoryWebUpdate&&!settings.minimumSupportedWebVersion)throw new DomainError(400,'Mandatory web update requires a minimum supported version');
    const before={...state.settings},actor=admin.actor(req).userId;
    const row=await transaction(requireDb(admin),async db=>{
      const result=await db.query('INSERT INTO admin_remote_settings(settings,reason,issued_by) VALUES($1::jsonb,$2,$3) RETURNING *',[JSON.stringify(settings),why,actor]);
      await admin.audit(req,{action:'remote_settings_updated',reason:why,before,after:settings,reference:String(result.rows[0].version)},db);
      return result.rows[0];
    });
    state.settings=settings;state.version=String(row.version);state.updatedAt=dateIso(row.created_at);
    return {settings,version:state.version,updatedAt:state.updatedAt,availableKeys:Object.keys(defaultRemoteSettings)};
  }
  mutate('/config',async(req,res)=>{
    const body=z.object({settings:remoteSettingsSchema.partial(),reason,expectedVersion:z.string().nullable().optional()}).parse(req.body);
    if(!Object.keys(body.settings).length)throw new DomainError(400,'No supported settings update specified');
    const out=await locked('settings',async()=>{
      if(body.expectedVersion!==undefined&&body.expectedVersion!==state.version)throw new DomainError(409,'Settings have changed; refresh before saving');
      return saveSettings(req,remoteSettingsSchema.parse({...state.settings,...body.settings}),body.reason);
    });res.json(out);
  });
  mutate('/config/rollback',async(req,res)=>{
    const b=z.object({version:z.string().regex(/^\d+$/),reason}).parse(req.body),db=requireDb(admin);
    const result=await db.query('SELECT settings FROM admin_remote_settings WHERE version=$1',[b.version]);
    if(!result.rows[0])throw new DomainError(404,'Configuration version not found');
    res.json(await locked('settings',()=>saveSettings(req,remoteSettingsSchema.parse({...defaultRemoteSettings,...result.rows[0].settings}),b.reason)));
  });
  publicRouter.get('/app-controls',wrap(async(_req,res)=>{
    await ready;res.json({settings:getAdminRemoteConfig(store),version:state.version,updatedAt:state.updatedAt});
  }));

  const announcementsSchema=z.object({
    title:z.string().trim().min(3).max(120),message:z.string().trim().min(3).max(1000),
    audience:z.enum(['all','player','android','web']),userId:uuid.optional(),reason,
    type:z.enum(['notice','maintenance','update','event','compensation']).default('notice'),
    internalLink:z.string().trim().regex(/^\/(?!\/)[A-Za-z0-9/_?&=.%#-]*$/).max(200).nullable().optional(),
    startsAt:z.string().datetime().optional(),expiresAt:z.string().datetime().nullable().optional(),
  });
  function parseAnnouncement(req:Request) {
    const b=announcementsSchema.parse(req.body);
    if((b.audience==='player')!==Boolean(b.userId))throw new DomainError(400,'Individual announcement requires exactly one recipient');
    if(b.userId){player(store,b.userId);admin.assertNoCompetitiveConflict(b.userId);}
    const start=b.startsAt??new Date().toISOString();
    if(b.expiresAt&&Date.parse(b.expiresAt)<=Date.parse(start))throw new DomainError(400,'Expiration must be after start time');
    return {...b,start};
  }
  read('/announcements',async(req,res)=>{
    const db=requireDb(admin),p=paging.parse(req.query),search=p.search??'';
    const counts=await db.query("SELECT count(*)::int count FROM admin_announcement WHERE ($1='' OR title ILIKE '%'||$1||'%')",[search]);
    const rows=await db.query("SELECT * FROM admin_announcement WHERE ($1='' OR title ILIKE '%'||$1||'%') ORDER BY created_at DESC LIMIT $2 OFFSET $3",[search,p.limit,(p.page-1)*p.limit]);
    res.json({items:rows.rows.map(announcementRow),total:counts.rows[0]?.count??0,page:p.page,limit:p.limit});
  });
  mutate('/announcements',async(req,res)=>{
    const b=parseAnnouncement(req),actor=admin.actor(req).userId;
    const item=await transaction(requireDb(admin),async db=>{
      const count=await db.query("SELECT count(*)::int count FROM admin_announcement WHERE created_at>now()-INTERVAL '1 hour'");
      if(Number(count.rows[0]?.count??0)>=5)throw new DomainError(429,'Too many recent announcements');
      const duplicate=await db.query("SELECT id FROM admin_announcement WHERE title=$1 AND message=$2 AND audience=$3 AND user_id IS NOT DISTINCT FROM $4 AND withdrawn_at IS NULL AND (expires_at IS NULL OR expires_at>now()) LIMIT 1",[b.title,b.message,b.audience,b.userId??null]);
      if(duplicate.rowCount)throw new DomainError(409,'An identical announcement is already active or scheduled');
      const result=await db.query(`INSERT INTO admin_announcement(title,message,audience,user_id,starts_at,expires_at,type,internal_link,issued_by)
        VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING *`,[b.title,b.message,b.audience,b.userId??null,b.start,b.expiresAt??null,b.type,b.internalLink??null,actor]);
      const row=announcementRow(result.rows[0]);await admin.audit(req,{action:'announcement_published',reason:b.reason,after:row,reference:row.id},db);return row;
    });
    res.status(201).json(item);
  });
  mutate('/announcements/:id',async(req,res)=>{
    const id=uuid.parse(req.params.id),b=parseAnnouncement(req);
    const item=await transaction(requireDb(admin),async db=>{
      const existing=await db.query('SELECT * FROM admin_announcement WHERE id=$1 AND withdrawn_at IS NULL FOR UPDATE',[id]);
      if(!existing.rows[0])throw new DomainError(404,'Announcement not found');
      const result=await db.query(`UPDATE admin_announcement SET title=$2,message=$3,audience=$4,user_id=$5,starts_at=$6,expires_at=$7,type=$8,internal_link=$9,updated_at=now() WHERE id=$1 RETURNING *`,
        [id,b.title,b.message,b.audience,b.userId??null,b.start,b.expiresAt??null,b.type,b.internalLink??null]);
      const row=announcementRow(result.rows[0]);await admin.audit(req,{action:'announcement_edited',reason:b.reason,before:announcementRow(existing.rows[0]),after:row,reference:id},db);return row;
    });res.json(item);
  });
  mutate('/announcements/:id/withdraw',async(req,res)=>{
    const id=uuid.parse(req.params.id),b=z.object({reason}).parse(req.body);
    const row=await transaction(requireDb(admin),async db=>{
      const result=await db.query('UPDATE admin_announcement SET withdrawn_at=COALESCE(withdrawn_at,now()),updated_at=now() WHERE id=$1 RETURNING *',[id]);
      if(!result.rows[0])throw new DomainError(404,'Announcement not found');
      await admin.audit(req,{action:'announcement_withdrawn',reason:b.reason,reference:id},db);return announcementRow(result.rows[0]);
    });res.json(row);
  });
  publicRouter.get('/announcements',wrap(async(req,res)=>{
    await ready;
    if(!admin.pool){res.json({items:[]});return;}
    const uid=publicUser(store,req,false,admin),platform=req.query.platform==='android'?'android':'web';
    const result=await admin.pool.query(`SELECT * FROM admin_announcement WHERE withdrawn_at IS NULL AND starts_at<=now()
      AND (expires_at IS NULL OR expires_at>now()) AND (audience='all' OR audience=$1 OR (audience='player' AND user_id=$2)) ORDER BY starts_at DESC LIMIT 20`,[platform,uid]);
    res.json({items:result.rows.map(r=>{const a=announcementRow(r);return {id:a.id,title:a.title,message:a.message,type:a.type,internalLink:a.internalLink,startsAt:a.startsAt,expiresAt:a.expiresAt};})});
  }));

  read('/system',async(req,res)=>{
    const storage=deps.getStorageStats?await deps.getStorageStats().catch(()=>null):null;
    const cpu=process.cpuUsage();
    const counts={users:store.users.size,onlinePlayers:store.onlinePresence.size,matches:store.matches.size,
      gameReviews:store.gameReviews.size,analysisJobs:store.analysisJobs.size,
      failedReviewJobs:[...store.analysisJobs.values()].filter(j=>j.status==='FAILED').length,
      pendingReviewJobs:[...store.analysisJobs.values()].filter(j=>['PENDING','QUEUED','PAUSED','PROCESSING'].includes(j.status)).length,
      expiredChallenges:[...store.friendChallenges.values()].filter(c=>c.status==='pending'&&Date.parse(c.expiresAt??"")<Date.now()).length};
    res.json({health:deps.getHealthStatus?.()??null,uptimeSec:Math.round(process.uptime()),memoryBytes:process.memoryUsage(),
      cpu:{userMicroseconds:cpu.user,systemMicroseconds:cpu.system},storage,botEngine:deps.botEnginePool?.getMetrics()??null,counts,
      apiLatencyMs:deps.getRuntimeMetrics?.().apiLatencyMs??null,apiP95LatencyMs:deps.getRuntimeMetrics?.().apiP95LatencyMs??null,
      apiSampleCount:deps.getRuntimeMetrics?.().apiSampleCount??0,websocketConnections:deps.getRuntimeMetrics?.().websocketConnections??null,
      notices:['CPU time is cumulative; connections and sampled API latency are process-local when available.']});
  });
  read('/system/maintenance',(req,res)=>{
    const expired=[...store.friendChallenges.values()].filter(c=>c.status==='pending'&&Date.parse(c.expiresAt??"")<Date.now());
    const failed=[...store.analysisJobs.values()].filter(j=>j.status==='FAILED');
    res.json({expiredChallenges:expired.map(c=>({id:c.id,expiresAt:c.expiresAt})),failedReviewJobs:failed.map(j=>({id:j.id,matchId:j.matchId,attemptCount:j.attemptCount,status:j.status}))});
  });
  mutate('/system/maintenance',async(req,res)=>{
    const b=z.discriminatedUnion('action',[
      z.object({action:z.literal('expire_challenges'),confirmation:z.literal('CONFIRM'),reason}),
      z.object({action:z.literal('retry_failed_review'),confirmation:z.literal('CONFIRM'),reason,jobId:uuid}),
    ]).parse(req.body);
    const persist=mustPersist();
    if(b.action==='expire_challenges'){
      await admin.audit(req,{action:'expire_challenges_requested',reason:b.reason});
      const expired=store.expirePendingChallenges();
      await persist();await admin.audit(req,{action:'expire_challenges_applied',reason:b.reason,after:{count:expired.length}});
      res.json({count:expired.length});return;
    }
    const job=store.analysisJobs.get(b.jobId);
    if(!job||job.status!=='FAILED')throw new DomainError(409,'Only a failed review can be retried');
    if(job.attemptCount>=20)throw new DomainError(409,'Review exceeded the manual retry ceiling');
    if(!store.matches.has(job.matchId))throw new DomainError(409,'Match no longer exists');
    await admin.audit(req,{action:'retry_review_requested',reason:b.reason,reference:job.id});
    if(job.status!=='FAILED')throw new DomainError(409,'Review state changed');
    job.status='QUEUED';job.workerIdentity=null;job.leaseExpiresAt=null;job.retryAt=null;
    job.maxAttempts=Math.max(job.maxAttempts,job.attemptCount+1);job.updatedAt=new Date().toISOString();
    await persist();await admin.audit(req,{action:'retry_review_applied',reason:b.reason,reference:job.id,after:{status:job.status}});
    res.json({id:job.id,status:job.status});
  });
  return {publicRouter,ready};
}
