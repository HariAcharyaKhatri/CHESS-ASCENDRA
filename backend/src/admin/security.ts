import { trackRequestWork } from '../runtime/shutdownDrain.js';
import crypto from 'node:crypto';
import express, { type Request, type RequestHandler, type Response } from 'express';
import pg from 'pg';
import { buildPgPoolConfig } from '../database/postgresConfig.js';
import { verifyAccessToken } from '../auth/authService.js';
import type { AppConfig } from '../config/index.js';
import { AscendraStore, DomainError } from '../store/inMemoryStore.js';
import { registerAdminCore } from './adminCore.js';

const IDLE_MS = 15 * 60_000;
const SESSION_MS = 8 * 60 * 60_000;
const STEP_UP_MS = 5 * 60_000;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const BEARER = /^Bearer ([\w.\-]+)$/;
const SESSION_TOKEN = /^[A-Za-z0-9_-]{43}$/;
const MFA_WINDOW_MS = 5 * 60_000;
const MFA_LIMIT = 5;

export const RESTRICTION_TYPES = ['account','chat','ranked','friend','social','profile','username','avatar','leaderboard'] as const;
export type RestrictionType = (typeof RESTRICTION_TYPES)[number];
export interface RestrictionRecord {
  id: string;
  targetUserId: string;
  issuedBy: string;
  type: RestrictionType;
  reasonCategory: string;
  reason: string;
  message: string | null;
  evidence: string | null;
  createdAt: string;
  expiresAt: string | null;
  revokedAt: string | null;
  revokedBy: string | null;
  revocationReason: string | null;
}

export interface AdminOptions {
  store: AscendraStore;
  config: AppConfig;
  pool?: pg.Pool | null;
  ensurePersisted?: () => Promise<void>;
  onAccountRevoked?: (userId: string) => void;
  /** Injectable only for local tests; production uses protected env variables. */
  env?: NodeJS.ProcessEnv;
  now?: () => number;
}

export interface AuditEvent {
  action: string;
  reason: string;
  targetUserId?: string | null;
  before?: unknown;
  after?: unknown;
  reference?: string | null;
  success?: boolean;
}

export interface AdminActor {
  userId: string;
  sessionId: string;
}
interface SessionState extends AdminActor {
  createdAt: string;
  lastActiveAt: string;
  expiresAt: string;
  stepUpExpiresAt: string;
  idleTimeoutSeconds: number;
}
type Queryable = Pick<pg.PoolClient, 'query'>;

const hash = (s: string) => crypto.createHash('sha256').update(s).digest('hex');
const timingSafeHex = (a: string,b: string) => a.length === b.length &&
  crypto.timingSafeEqual(Buffer.from(a,'ascii'),Buffer.from(b,'ascii'));
const toIso = (v: unknown) => new Date(v as string | Date).toISOString();
const bounded = (v: unknown, n = 1000) => typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g,' ').trim().slice(0,n) : '';

/** RFC 4648 unpadded Base32; reject ambiguous/malformed characters. */
export function decodeAdminTotpSecret(raw: string | undefined): Buffer | null {
  if (!raw) return null;
  const clean = raw.trim().toUpperCase();
  if (!/^[A-Z2-7]+={0,6}$/.test(clean)) return null;
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const out: number[] = [];
  let value=0,bits=0;
  for (const c of clean.replace(/=+$/,'')) {
    value = (value << 5) | alphabet.indexOf(c);
    bits += 5;
    if (bits >= 8) { out.push((value >>> (bits-8)) & 255); bits -= 8; }
  }
  // Minimum 160 bits, RFC 4226 recommended. Reject nonzero trailing pad bits.
  if (out.length < 20 || out.length > 128 || (bits && (value & ((1<<bits)-1)) !== 0)) return null;
  return Buffer.from(out);
}

export function totpAt(secret: Buffer, step: number): string {
  const counter = Buffer.alloc(8); counter.writeBigUInt64BE(BigInt(step));
  const hmac = crypto.createHmac('sha1',secret).update(counter).digest();
  const off = hmac[19] & 15;
  return String((hmac.readUInt32BE(off) & 0x7fffffff) % 1_000_000).padStart(6,'0');
}

export function matchingTotpStep(secret: Buffer, code: string, now: number): number | null {
  if (!/^\d{6}$/.test(code)) return null;
  const step = Math.floor(now/30_000);
  for (const n of [step,step-1,step+1]) {
    if (n >= 0 && crypto.timingSafeEqual(Buffer.from(totpAt(secret,n)),Buffer.from(code))) return n;
  }
  return null;
}

function cleanAuditText(v: string): string {
  return bounded(v, 3000)
    .replace(/Bearer\s+[A-Za-z0-9._-]+/gi,'[redacted]')
    .replace(/\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b/g,'[redacted]')
    .replace(/\b(?:postgres(?:ql)?|rediss?):\/\/[^\s]+/gi,'[redacted]')
    .replace(/\b(?:password|reset[ _-]?token|jwt|api[ _-]?key|authorization|secret|mfa[ _-]?code|recovery[ _-]?code)\s*[:=]\s*[^\s]+/gi,'[redacted]');
}

/** Never send/store secrets even if an ops module accidentally supplies a raw row. */
export function sanitizeAuditValue(value: unknown, depth=0): unknown {
  if (depth>5) return '[truncated]';
  if (value == null || typeof value === 'boolean' || typeof value === 'number') return value ?? null;
  if (typeof value === 'string') return cleanAuditText(value);
  if (value instanceof Date) return value.toISOString();
  if (Array.isArray(value)) return value.slice(0,100).map(v=>sanitizeAuditValue(v,depth+1));
  if (typeof value !== 'object') return null;
  const out: Record<string,unknown> = Object.create(null);
  for (const [k,v] of Object.entries(value).slice(0,100)) {
    if (/password|token|secret|credential|authorization|cookie|mfa|totp|recovery.?code|session.?hash|code.?hash|device.?fingerprint/i.test(k)) continue;
    // Prevent prototype pollution and exclude arbitrary oversized values.
    if (k==='__proto__'||k==='constructor'||k==='prototype') continue;
    out[k.slice(0,100)] = sanitizeAuditValue(v,depth+1);
  }
  return out;
}

function deviceLabel(req: Request): string {
  const ua = req.get('user-agent') ?? '';
  const os = /Windows/i.test(ua) ? 'Windows' : /Mac OS/i.test(ua) ? 'macOS' : /Android/i.test(ua) ? 'Android' : /Linux/i.test(ua) ? 'Linux' : 'Unknown OS';
  const browser = /Edg\//i.test(ua) ? 'Edge' : /Firefox\//i.test(ua) ? 'Firefox' : /Chrome\//i.test(ua) ? 'Chrome' : /Safari\//i.test(ua) ? 'Safari' : 'Unknown browser';
  return `${browser} · ${os}`;
}

export function restrictionFromRow(r: Record<string,unknown>): RestrictionRecord {
  return { id:String(r.id),targetUserId:String(r.target_user_id),issuedBy:String(r.issued_by),
    type:r.restriction_type as RestrictionType,reasonCategory:String(r.reason_category),reason:String(r.reason),
    message:r.player_message == null ? null : String(r.player_message),evidence:r.evidence_ref == null ? null : String(r.evidence_ref),
    createdAt:toIso(r.created_at),expiresAt:r.expires_at == null ? null : toIso(r.expires_at),
    revokedAt:r.revoked_at == null ? null : toIso(r.revoked_at),revokedBy:r.revoked_by == null ? null : String(r.revoked_by),
    revocationReason:r.revocation_reason == null ? null : String(r.revocation_reason) };
}
export const restrictionStatus=(r:RestrictionRecord, now=Date.now()) =>
  r.revokedAt ? 'revoked' : r.expiresAt && Date.parse(r.expiresAt)<=now ? 'expired' : 'active';

export class AdminSecurity {
  readonly router = express.Router();
  readonly pool: pg.Pool | null;
  readonly ownerId: string | null;
  readonly store: AscendraStore;
  readonly config: AppConfig;
  readonly now: () => number;
  readonly ensurePersisted?: () => Promise<void>;
  onAccountRevoked?: (userId: string) => void;
  private readonly secret: Buffer | null;
  private readonly recoveryHashes: string[];
  private readonly ownsPool: boolean;
  private readonly contexts = new WeakMap<Request,SessionState>();
  private readonly restrictions = new Map<string,Map<string,RestrictionRecord>>();
  private readonly tokenFloors = new Map<string,number>();
  /** Serializes sensitive player mutations against owner-target ranked pairing. */
  private readonly targetedMutations = new Map<string,number>();
  private readonly sessionRefreshes = new Map<string,Promise<void>>();
  private initialized = false;

  constructor(options: AdminOptions) {
    const env=options.env ?? process.env;
    this.store=options.store; this.config=options.config; this.now=options.now ?? Date.now;
    this.ensurePersisted=options.ensurePersisted;this.onAccountRevoked=options.onAccountRevoked;
    const owner=(env.ADMIN_OWNER_USER_ID ?? '').trim();
    this.ownerId=UUID.test(owner)?owner.toLowerCase():null;
    this.secret=decodeAdminTotpSecret(env.ADMIN_TOTP_SECRET_BASE32);
    this.recoveryHashes=(env.ADMIN_RECOVERY_CODE_HASHES ?? '').split(',').map(x=>x.trim().toLowerCase()).filter(x=>/^[0-9a-f]{64}$/.test(x)).slice(0,20);
    this.ownsPool=options.pool === undefined && Boolean(options.config.databaseUrl);
    this.pool=options.pool!==undefined?options.pool:options.config.databaseUrl?
      new pg.Pool({...buildPgPoolConfig(options.config.databaseUrl),max:2}):null;
    this.router.use((_req,res,next)=>{res.setHeader('Cache-Control','no-store');res.setHeader('Pragma','no-cache');next();});
    this.registerRoutes();
    registerAdminCore(this);
  }

  get configured(): boolean { return Boolean(this.ownerId && this.secret && this.pool && this.initialized); }
  /** Restrictions remain enforced even if admin owner/MFA config is removed later. */
  async initialize(): Promise<void> {
    if (this.pool) {
      const [r,f]=await Promise.all([
        this.pool.query('SELECT * FROM admin_restrictions WHERE revoked_at IS NULL AND (expires_at IS NULL OR expires_at > $1)',[new Date(this.now())]),
        this.pool.query('SELECT * FROM admin_account_session_floor'),
      ]);
      this.restrictions.clear();this.tokenFloors.clear();
      for(const row of r.rows)this.cacheRestriction(restrictionFromRow(row));
      for(const row of f.rows) this.applyTokenFloor(String(row.target_user_id),Number(row.min_token_version));
    }
    this.initialized=true;
  }
  async close() { if(this.ownsPool) await this.pool?.end(); }

  private login(req:Request) {
    const m=BEARER.exec(req.get('authorization')??'');
    if(!m || m[1].length>4096) return null;
    try {
      const auth=verifyAccessToken(m[1],this.config.jwtSecret);
      const u=this.store.users.get(auth.sub);
      if(!u || u.status!=='active' || u.isGuest || auth.isGuest || (u.tokenVersion??1)!==(auth.tv??1) ||
        this.hasRestriction(u.id,'account'))return null;
      return {user:u,loginHash:hash(m[1]),tokenVersion:auth.tv??1};
    }catch{return null;}
  }

  private ownerLogin(req:Request) {
    const auth=this.login(req);
    return this.ownerId && auth?.user.id.toLowerCase()===this.ownerId?auth:null;
  }
  isOwner(userId:string|null|undefined):boolean {
    return Boolean(this.ownerId && userId?.toLowerCase()===this.ownerId);
  }
  assertTargetNotOwner(targetId:string) {
    if(this.isOwner(targetId))throw new DomainError(403,'The owner account is protected','ADMIN_OWNER_PROTECTED');
  }
  assertNoCompetitiveConflict(targetId:string):void {
    if(!this.ownerId || this.isOwner(targetId))return;
    const match=[...this.store.matches.values()].find(m=>m.mode==='ranked_online' &&
      ['active','waiting_for_players','waiting'].includes(m.status) &&
      ((this.isOwner(m.whiteUserId) && m.blackUserId===targetId) ||
       (this.isOwner(m.blackUserId) && m.whiteUserId===targetId)));
    if(match)throw new DomainError(409,'Cannot administer your current ranked opponent. Finish the competitive match first.','ADMIN_COMPETITIVE_CONFLICT');
  }
  /**
   * Hold the target lease across awaited persistence/recovery operations. A
   * new owner-target ranked match cannot start in the gap after authorization
   * but before a ban/logout/rating correction commits.
   */
  async withTargetMutation<T>(targetId:string,fn:()=>Promise<T>|T):Promise<T> {
    this.assertNoCompetitiveConflict(targetId);
    this.targetedMutations.set(targetId,(this.targetedMutations.get(targetId)??0)+1);
    try{return await fn();}
    finally{
      const n=(this.targetedMutations.get(targetId)??1)-1;
      if(n>0)this.targetedMutations.set(targetId,n);else this.targetedMutations.delete(targetId);
    }
  }
  withPlayerMutation<T>(req:Request,fn:()=>Promise<T>|T):Promise<T>|T {
    const target=typeof req.params.id==='string'?req.params.id:null;
    if(target && UUID.test(target) && /(?:^|\/)players\//.test(req.path) && req.method!=='GET' && req.method!=='HEAD')
      return this.withTargetMutation(target,fn);
    return fn();
  }
  adminPairConflict(a:string,b:string):boolean {
    const target=this.isOwner(a)?b:this.isOwner(b)?a:null;
    return Boolean(target && (this.targetedMutations.get(target)??0)>0);
  }
  assertNoAdminPairConflict(a:string,b:string):void {
    if(this.adminPairConflict(a,b))
      throw new DomainError(409,'A player security correction is pending. Retry ranked matchmaking shortly.','ADMIN_COMPETITIVE_CONFLICT');
  }
  actor(req:Request):AdminActor {
    const s=this.contexts.get(req);
    if(!s)throw new DomainError(401,'Privileged session required','ADMIN_SESSION_EXPIRED');
    return {userId:s.userId,sessionId:s.sessionId};
  }
  requireDb(): pg.Pool {
    if(!this.configured || !this.pool)throw new DomainError(503,'Admin console is not configured','ADMIN_UNAVAILABLE');
    return this.pool;
  }

  cacheRestriction(row:RestrictionRecord):void {
    const bucket=this.restrictions.get(row.targetUserId)??new Map<string,RestrictionRecord>();
    if(restrictionStatus(row,this.now())==='active') bucket.set(row.id,row);
    else bucket.delete(row.id);
    if(bucket.size)this.restrictions.set(row.targetUserId,bucket);
    else this.restrictions.delete(row.targetUserId);
  }
  activeRestrictions(userId:string):RestrictionRecord[] {
    const rows=this.restrictions.get(userId);
    if(!rows)return [];
    const out:RestrictionRecord[]=[];
    for(const [id,row] of rows) {
      if(restrictionStatus(row,this.now())==='active')out.push({...row});else rows.delete(id);
    }
    if(!rows.size)this.restrictions.delete(userId);
    return out;
  }
  hasRestriction(userId:string,type:RestrictionType):boolean {
    // Immutable configured owner cannot be locked out by an administrator's
    // stale restriction. Account status, token version and MFA remain enforced.
    if(this.isOwner(userId))return false;
    return this.activeRestrictions(userId).some(r=>r.type===type || r.type==='account');
  }
  assertAllowed(userId:string,type:RestrictionType):void {
    if(this.isOwner(userId))return;
    const row=this.activeRestrictions(userId).find(r=>r.type==='account'||r.type===type);
    if(row)throw new DomainError(403,row.message || `Your ${row.type} access is restricted. Open Help & Support to appeal.`,'ACCOUNT_RESTRICTION');
  }

  applyTokenFloor(userId:string,version:number): void {
    if(!Number.isInteger(version) || version<1)return;
    const max=Math.max(this.tokenFloors.get(userId)??1,version);
    this.tokenFloors.set(userId,max);
    const u=this.store.users.get(userId);
    if(u){
      u.tokenVersion=Math.max(u.tokenVersion??1,max);
      this.store.onCredentialVersionChanged?.(userId);
    }
  }

  async revokePlayerSessions(client:Queryable,userId:string):Promise<number> {
    this.assertTargetNotOwner(userId);
    const u=this.store.users.get(userId);
    if(!u)throw new DomainError(404,'Player not found');
    this.assertNoCompetitiveConflict(userId);
    const next=Math.max(u.tokenVersion??1,this.tokenFloors.get(userId)??1)+1;
    const row=await client.query(`INSERT INTO admin_account_session_floor(target_user_id,min_token_version)
      VALUES ($1,$2) ON CONFLICT(target_user_id) DO UPDATE SET min_token_version=
      GREATEST(admin_account_session_floor.min_token_version+1,EXCLUDED.min_token_version)
      RETURNING min_token_version`,[userId,next]);
    return Number(row.rows[0].min_token_version);
  }
  notifySessionRevocation(userId:string,version:number) {
    this.applyTokenFloor(userId,version);
    try { this.store.emitToUser?.(userId,'auth:session_revoked',{reason:'Account security update'}); } catch {/* floor is durable */}
    try { this.onAccountRevoked?.(userId); } catch {/* event guards still enforce revoked token versions */}
  }

  readonly requireSession:RequestHandler = (req,_res,next)=>{
    void trackRequestWork(this.authorize(req,false).then(()=>next(),next));
  };
  readonly requireStepUp:RequestHandler = (req,_res,next)=>{
    void trackRequestWork(this.authorize(req,true).then(()=>next(),next));
  };
  private async serializeSessionRefresh<T>(key:string,fn:()=>Promise<T>):Promise<T>{
    const prior=this.sessionRefreshes.get(key)??Promise.resolve();
    let release!:()=>void;
    const done=new Promise<void>(resolve=>{release=resolve;});
    const current=prior.then(()=>done);
    this.sessionRefreshes.set(key,current);
    await prior;
    try{return await fn();}
    finally{
      release();
      if(this.sessionRefreshes.get(key)===current)this.sessionRefreshes.delete(key);
    }
  }
  private async authorize(req:Request,stepUp:boolean):Promise<void>{
    const login=this.ownerLogin(req);
    if(!login)throw new DomainError(403,'Owner account required','ADMIN_NOT_OWNER');
    const db=this.requireDb();
    const token=req.get('x-ascendra-admin-session')??'';
    if(!SESSION_TOKEN.test(token))throw new DomainError(401,'Privileged session expired','ADMIN_SESSION_EXPIRED');
    const digest=hash(token);
    await this.serializeSessionRefresh(digest,async()=>{
      // Recheck the ordinary account session immediately before and after
      // the durable guarded refresh, including password-change token floor.
      const sameLogin=()=>{
        const current=this.ownerLogin(req);
        return current&&current.user.id===login.user.id&&current.loginHash===login.loginHash&&current.tokenVersion===login.tokenVersion;
      };
      if(!sameLogin())throw new DomainError(403,'Owner account required','ADMIN_NOT_OWNER');
      let r:Record<string,unknown>|undefined;
      let now=new Date(this.now());
      for(let i=0;i<2;i++){
        now=new Date(this.now());
        const data=await db.query(`UPDATE admin_privileged_sessions SET last_active_at=GREATEST(last_active_at,$4::timestamptz)
          WHERE owner_user_id=$1 AND secret_hash=$2 AND login_hash=$3 AND token_version=$6
            AND revoked_at IS NULL AND expires_at>$4 AND last_active_at>$5
          RETURNING id,owner_user_id,secret_hash,login_hash,token_version,created_at,last_active_at,expires_at,step_up_until`,
          [login.user.id,digest,login.loginHash,now,new Date(now.getTime()-IDLE_MS),login.tokenVersion]);
        if(!sameLogin())throw new DomainError(403,'Owner account required','ADMIN_NOT_OWNER');
        const row=data.rows[0];
        // Retry one identical deny-by-default refresh on a missing result.
        // This accommodates transient local PG-wire pool contention but never
        // accepts an expired/revoked session or mismatched returned identity.
        if(row && row.owner_user_id===login.user.id && row.secret_hash===digest &&
          row.login_hash===login.loginHash && Number(row.token_version)===login.tokenVersion && UUID.test(String(row.id))){
          r=row;break;
        }
      }
      if(!r)throw new DomainError(401,'Privileged session expired','ADMIN_SESSION_EXPIRED');
      if(stepUp && Date.parse(toIso(r.step_up_until))<=now.getTime())throw new DomainError(403,'Additional verification required','ADMIN_STEP_UP_REQUIRED');
      this.contexts.set(req,{userId:login.user.id,sessionId:String(r.id),createdAt:toIso(r.created_at),
        lastActiveAt:toIso(r.last_active_at),expiresAt:toIso(r.expires_at),stepUpExpiresAt:toIso(r.step_up_until),idleTimeoutSeconds:IDLE_MS/1000});
    });
  }

  async audit(req:Request,event:AuditEvent,db?:Queryable):Promise<void> {
    const actor=this.actor(req);
    await this.insertAudit(db??this.requireDb(),actor.userId,event);
  }
  /** For validated player-authorized recovery steps. Records the real player
   * actor rather than impersonating the Super Admin who opened the case. */
  async auditPlayerRecovery(userId:string,event:AuditEvent,db?:Queryable):Promise<void>{
    if(!this.store.users.has(userId) || !event.action.startsWith('email_change_') || event.targetUserId!==userId)
      throw new DomainError(403,'Invalid recovery audit actor');
    await this.insertAudit(db??this.requireDb(),userId,event);
  }
  private async insertAudit(db:Queryable,actorId:string,event:AuditEvent) {
    const reason=cleanAuditText(event.reason).slice(0,1000);
    await db.query(`INSERT INTO admin_console_audit(id,actor_id,target_user_id,action,reason,before_json,after_json,reference,success,created_at)
      VALUES($1,$2,$3,$4,$5,$6::jsonb,$7::jsonb,$8,$9,$10)`,
      [crypto.randomUUID(),actorId,event.targetUserId??null,bounded(event.action,120),
      reason,JSON.stringify(sanitizeAuditValue(event.before)),JSON.stringify(sanitizeAuditValue(event.after)),
      event.reference?cleanAuditText(event.reference).slice(0,120):null,event.success!==false,new Date(this.now())]);
  }

  private async verifyMfa(login:NonNullable<ReturnType<AdminSecurity['ownerLogin']>>,raw:unknown):Promise<void>{
    const db=this.requireDb(); const now=this.now();
    const window=new Date(Math.floor(now/MFA_WINDOW_MS)*MFA_WINDOW_MS);
    const attempt=await db.query(`INSERT INTO admin_mfa_attempt_windows(owner_user_id,window_started_at,attempts)
      VALUES ($1,$2,1) ON CONFLICT(owner_user_id) DO UPDATE
      SET attempts=CASE WHEN admin_mfa_attempt_windows.window_started_at=EXCLUDED.window_started_at THEN admin_mfa_attempt_windows.attempts+1 ELSE 1 END,
      window_started_at=EXCLUDED.window_started_at RETURNING attempts`,[login.user.id,window]);
    const count=Number(attempt.rows[0].attempts);
    if(count>MFA_LIMIT)throw new DomainError(429,'Too many verification attempts. Wait five minutes.','ADMIN_MFA_RATE_LIMIT');
    const code=typeof raw==='string' && raw.length<=128 ? raw.trim():'';
    let consumed=false;
    const step=this.secret?matchingTotpStep(this.secret,code,now):null;
    if(step!==null) {
      const v=await db.query(`INSERT INTO admin_mfa_used_steps(owner_user_id,timestep,used_at)
        VALUES($1,$2,$3) ON CONFLICT DO NOTHING RETURNING timestep`,[login.user.id,step,new Date(now)]);
      consumed=Boolean(v.rowCount);
    } else if(code.length>=20){
      const digest=hash(code);
      const found=this.recoveryHashes.some(x=>timingSafeHex(x,digest));
      if(found){
        const v=await db.query(`INSERT INTO admin_recovery_used_codes(owner_user_id,code_hash,used_at)
          VALUES($1,$2,$3) ON CONFLICT DO NOTHING RETURNING owner_user_id`,[login.user.id,digest,new Date(now)]);
        consumed=Boolean(v.rowCount);
      }
    }
    if(!consumed){
      await this.insertAudit(db,login.user.id,{action:'admin_mfa_failed',reason:'Failed or replayed privileged verification',success:false});
      if(count===MFA_LIMIT){
        this.store.pushNotification(login.user.id,'security','Admin security alert','Several Admin Console verification attempts failed. Review your account security.');
        void this.ensurePersisted?.().catch(()=>undefined);
      }
      throw new DomainError(401,'Incorrect or previously used verification code','ADMIN_MFA_INVALID');
    }
    // Success removes attempt window. Never delete consumed TOTP/recovery records
    // until safely beyond their acceptance interval.
    await db.query('DELETE FROM admin_mfa_attempt_windows WHERE owner_user_id=$1',[login.user.id]);
    await db.query('DELETE FROM admin_mfa_used_steps WHERE owner_user_id=$1 AND timestep<$2',[login.user.id,Math.floor(now/30_000)-5]);
  }

  private registerRoutes() {
    const route=(fn:(req:Request,res:Response)=>Promise<unknown>):RequestHandler=>(req,res,next)=>{if(!res.destroyed)void trackRequestWork(fn(req,res)).catch(next);};
    this.router.get('/access',(req,res)=>{
      const eligible=Boolean(this.ownerLogin(req));res.json({eligible,configured:eligible && this.configured});
    });

    this.router.post('/session',route(async(req,res)=>{
      const login=this.ownerLogin(req);
      if(!login)throw new DomainError(403,'Owner account required','ADMIN_NOT_OWNER');
      const db=this.requireDb();await this.verifyMfa(login,req.body?.code);
      const secret=crypto.randomBytes(32).toString('base64url'), id=crypto.randomUUID();
      const now=new Date(this.now()), expiresAt=new Date(now.getTime()+SESSION_MS), stepUpUntil=now;
      const device=deviceLabel(req);
      // A keyed digest permits recognizing a new device without storing raw IP/UA.
      const fingerprint=crypto.createHmac('sha256',this.config.jwtSecret)
        .update((req.get('user-agent')??'').slice(0,1000)+'\n'+(req.ip??'')).digest('hex');
      const prev=await db.query('SELECT 1 FROM admin_privileged_sessions WHERE owner_user_id=$1 AND device_fingerprint=$2 LIMIT 1',[login.user.id,fingerprint]);
      const client=await db.connect();
      try {
        await client.query('BEGIN');
        await client.query(`INSERT INTO admin_privileged_sessions(id,owner_user_id,secret_hash,login_hash,token_version,device_label,device_fingerprint,created_at,last_active_at,expires_at,step_up_until)
          VALUES($1,$2,$3,$4,$5,$6,$7,$8,$8,$9,$10)`,[id,login.user.id,hash(secret),login.loginHash,login.tokenVersion,device,fingerprint,now,expiresAt,stepUpUntil]);
        await this.insertAudit(client,login.user.id,{action:'admin_session_created',reason:prev.rowCount?'Owner verified':'Owner verified from a new device',after:{id,device}});
        await client.query('COMMIT');
      }catch(e){await client.query('ROLLBACK');throw e;}finally{client.release();}
      if(!prev.rowCount){this.store.pushNotification(login.user.id,'security','New Admin Console session',`Owner console opened from ${device}.`);void this.ensurePersisted?.().catch(()=>undefined);}
      res.status(201).json({sessionToken:secret,expiresAt:expiresAt.toISOString(),idleTimeoutSeconds:IDLE_MS/1000,stepUpExpiresAt:stepUpUntil.toISOString()});
    }));
    this.router.get('/session',this.requireSession,(req,res)=>{res.json(this.contexts.get(req));});
    this.router.post('/session/step-up',this.requireSession,route(async(req,res)=>{
      const login=this.ownerLogin(req);
      if(!login)throw new DomainError(403,'Owner account required','ADMIN_NOT_OWNER');
      await this.verifyMfa(login,req.body?.code);
      const expires=new Date(this.now()+STEP_UP_MS);
      const state=this.actor(req);
      const c=await this.requireDb().connect();
      try{
        await c.query('BEGIN');
        const update=await c.query('UPDATE admin_privileged_sessions SET step_up_until=$2 WHERE id=$1 AND revoked_at IS NULL RETURNING id',[state.sessionId,expires]);
        if(!update.rowCount)throw new DomainError(401,'Privileged session expired','ADMIN_SESSION_EXPIRED');
        await this.audit(req,{action:'admin_step_up',reason:'Owner completed additional verification'},c);
        await c.query('COMMIT');
      }catch(e){await c.query('ROLLBACK');throw e;}finally{c.release();}
      res.json({stepUpExpiresAt:expires.toISOString()});
    }));
    this.router.delete('/session',this.requireSession,route(async(req,res)=>{
      const a=this.actor(req);
      const c=await this.requireDb().connect();
      try{
        await c.query('BEGIN');
        await c.query('UPDATE admin_privileged_sessions SET revoked_at=$2 WHERE id=$1 AND revoked_at IS NULL',[a.sessionId,new Date(this.now())]);
        await this.audit(req,{action:'admin_session_closed',reason:'Owner exited Admin Mode',reference:a.sessionId},c);
        await c.query('COMMIT');
      }catch(e){await c.query('ROLLBACK');throw e;}finally{c.release();}
      res.status(204).end();
    }));
    this.router.get('/sessions',this.requireSession,route(async(req,res)=>{
      const a=this.actor(req);
      const rows=await this.requireDb().query(`SELECT id,device_label,created_at,last_active_at,expires_at,revoked_at FROM admin_privileged_sessions
        WHERE owner_user_id=$1 ORDER BY created_at DESC LIMIT 100`,[a.userId]);
      res.json({items:rows.rows.map(r=>({id:r.id,deviceLabel:r.device_label,createdAt:toIso(r.created_at),lastActiveAt:toIso(r.last_active_at),expiresAt:toIso(r.expires_at),
        revokedAt:r.revoked_at?toIso(r.revoked_at):null,current:r.id===a.sessionId,
        active:!r.revoked_at && Date.parse(toIso(r.expires_at))>this.now()&&Date.parse(toIso(r.last_active_at))>this.now()-IDLE_MS}))});
    }));
    this.router.delete('/sessions/:id',this.requireStepUp,route(async(req,res)=>{
      const a=this.actor(req),id=String(req.params.id);
      const reason=bounded(req.body?.reason,1000);
      if(!UUID.test(id)||!reason)throw new DomainError(400,'Session ID and reason required');
      const c=await this.requireDb().connect();
      try{
        await c.query('BEGIN');
        const result=await c.query('UPDATE admin_privileged_sessions SET revoked_at=$3 WHERE id=$1 AND owner_user_id=$2 AND revoked_at IS NULL RETURNING id',[id,a.userId,new Date(this.now())]);
        if(!result.rowCount)throw new DomainError(404,'Active session not found');
        await this.audit(req,{action:'admin_session_revoked',reason,reference:id},c);
        await c.query('COMMIT');
      }catch(e){await c.query('ROLLBACK');throw e;}finally{c.release();}
      res.status(204).end();
    }));
  }
}

export const createAdminSecurity = (options:AdminOptions)=>new AdminSecurity(options);
