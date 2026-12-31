import { PLACEMENT_PUZZLES, placementRating } from './modules/ratings/placement.js';
import { trackRequestWork } from './runtime/shutdownDrain.js';
import { terminalPreview, persistOnlineSettlement } from './modules/chess/terminalPreview.js';
import { ACCURACY_V4 } from './modules/reviews/accuracyV4.js';
import { SharedReviewQueue } from './modules/reviews/sharedReviewQueue.js';
import { effectiveArmyOwned, kingdomEnabled, kingdomArmyAvailable } from './admin/adminOpsState.js';
import crypto from 'node:crypto';
import type { Router } from 'express';
import type { AdminSecurity } from './admin/security.js';
import type { RuntimeMetrics } from './admin/runtimeMetrics.js';
import { assertFeature, assertNotOwner, assertPlayerAllowed, assertRequestRestrictions, bindAdminAccess, playerRestricted, restrictionResponse } from './admin/playerAccess.js';
import express, { type NextFunction, type Request, type Response } from 'express';
import cors from 'cors';
import helmet from 'helmet';
import { z } from 'zod';
import { type AppConfig, type TimeCategory } from './config/index.js';
import {
  hashPasswordAsync,
  MAX_PASSWORD_LENGTH,
  signAccessToken,
  USERNAME_RULES,
  validateUsername,
  verifyAccessToken,
  verifyPasswordAsync,
  type AuthTokenPayload,
} from './auth/authService.js';
import type { RedisCoordinator } from './database/redisCoordinator.js';
import { createExpressRateLimiter } from './security/rateLimiter.js';
import { AscendraStore, DomainError } from './store/inMemoryStore.js';
import type { MatchRecord } from './store/types.js';
import { BotEnginePool, type BotEnginePoolMetrics } from './modules/chess/botEnginePool.js';
import { SUPPORTED_COUNTRIES, isValidCountryCode } from './modules/ai/countryCatalog.js';
import {
  DEFAULT_REVIEW_ACCESS_POLICY,
  evaluateReviewAccessPolicy,
  submitReviewSchema,
} from './modules/reviews/reviewService.js';
import { loadLegalCatalog, PILOT_AI_HANDLES } from './modules/legal/legalService.js';
import {
  AVATAR_MAX_INPUT_BYTES,
  MemoryAvatarStorage,
  processAvatarUpload,
  type AvatarStorageProvider,
} from './modules/avatars/avatarService.js';

interface AuthedRequest extends Request {
  auth?: AuthTokenPayload;
}

export interface AppDependencies {
  admin?: AdminSecurity;
  sharedReviewQueue?: SharedReviewQueue;
  adminPublicRouter?: Router;
  runtimeMetrics?: RuntimeMetrics;
  onMutate?: (immediate?: boolean, moveOnly?: boolean) => void;
  sendPasswordReset?: (email: string, token: string) => Promise<void>;
  ensurePersisted?: () => Promise<void>;
  botEnginePool?: BotEnginePool;
  redis?: RedisCoordinator;
  getHealthStatus?: () => {
    persistence: string;
    realtime: string;
    healthy: boolean;
  };
  getStorageStats?: () => Promise<{ totalBytes: number; tables: Array<{ tableName: string; totalBytes: number; rowEstimate: number }> }>;
  avatarStorage?: AvatarStorageProvider;
}

export function createApp(store: AscendraStore, config: AppConfig, deps: AppDependencies = {}) {
  const app = express();
  if (deps.admin) bindAdminAccess(store, deps.admin);
  const isProd = config.nodeEnv === 'production';
  const botEnginePool = deps.botEnginePool ?? new BotEnginePool({ forceInProcess: config.nodeEnv === 'test' });
  const isAuthoritativeAi = (m: MatchRecord) => Boolean(m.aiIdentityId && m.verificationLevel === 'server_authoritative' &&
    (m.mode === 'ranked_online' || m.mode === 'casual_online'));
  // Prepared human matches reserve both players but cannot be joined or announced until flushed.
  const persistPreparedHumanMatch = async (match: MatchRecord, rollback: () => void) => {
    try {
      await deps.ensurePersisted?.();
      if (store.matches.get(match.id) !== match || match.status !== 'waiting_for_players') {
        throw new DomainError(409, 'Match expired while preparing. Please retry.', 'MATCH_PREPARING');
      }
      match.readinessDeadlineMs = Date.now() + 15_000;
      deps.onMutate?.(false);
    } catch (err) {
      if (store.matches.get(match.id) === match && match.status === 'waiting_for_players') {
        rollback();
        store.abortOnlineMatch(match.id, 'match_creation_failed', null);
        deps.onMutate?.(true);
      }
      throw err;
    } finally {
      store.pendingOnlineCreations.delete(match.id);
    }
  };
  const sharedReviews = deps.sharedReviewQueue ?? new SharedReviewQueue(store, async () => {
    deps.onMutate?.(true);
    await deps.ensurePersisted?.();
  }, undefined, process.env.SHARED_REVIEW_ENABLED !== 'false', undefined, () => {
    const m = botEnginePool.getMetrics();
    return m.activeSearches > 0 || m.queuedSearches > 0;
  });
  const sharedReviewLimiter = createExpressRateLimiter({name:'shared_review',maxRequests:120,
    windowMs:60_000,redis:deps.redis,keyFn:req=>(req as AuthedRequest).auth?.sub??req.ip??'unknown',
    message:'Too many review requests. Please retry shortly.'});
  const botMatchLocks = new Set<string>();
  const withBotMatchLock = async <T>(matchId: string, fn: () => Promise<T>): Promise<T> => {
    if (botMatchLocks.has(matchId)) {
      throw new DomainError(409, 'Another action on this match is already in progress. Please retry.', 'MATCH_MOVE_IN_PROGRESS');
    }
    botMatchLocks.add(matchId);
    try {
      return await fn();
    } finally {
      botMatchLocks.delete(matchId);
    }
  };
  app.set('trust proxy', 1);
  if (deps.runtimeMetrics) app.use(deps.runtimeMetrics.observe);
  app.use(helmet());
  const allowedOrigins = new Set<string>([
    'https://hariacharyakhatri.github.io',
    ...(isProd ? [] : ['http://localhost:5173', 'http://localhost:4173', 'http://127.0.0.1:5173']),
    ...(config.corsOrigin && config.corsOrigin !== '*'
      ? config.corsOrigin.split(',').map((o) => o.trim()).filter(Boolean)
      : []),
  ]);
  app.use(
    cors({
      origin: config.corsOrigin === '*'
        ? (origin, cb) => {
            if (
              !origin ||
              allowedOrigins.has(origin) ||
              (!isProd && (origin.startsWith('http://localhost:') || origin.startsWith('http://127.0.0.1:')))
            ) {
              cb(null, true);
            } else {
              cb(null, false);
            }
          }
        : [...allowedOrigins],
    }),
  );
  app.use(express.json({ limit: '512kb' }));
  app.use(createExpressRateLimiter({ name: 'global', maxRequests: 240, windowMs: 60_000, redis: deps.redis }));

  const ipKey = (req: Request) => req.ip ?? req.socket.remoteAddress ?? 'local';
  const emailKey = (req: Request) => {
    const raw = typeof req.body?.email === 'string' ? req.body.email.trim().toLowerCase() : '';
    return raw && raw.length <= 254 ? raw : null;
  };

  const usernameCheckLimiter = createExpressRateLimiter({
    name: 'auth_username',
    maxRequests: 60,
    windowMs: 60_000,
    redis: deps.redis,
    keyFn: ipKey,
  });
  const registerLimiter = createExpressRateLimiter({
    name: 'auth_register_ip',
    maxRequests: 10,
    windowMs: 60 * 60_000,
    redis: deps.redis,
    keyFn: ipKey,
    message: 'Too many registration attempts from this network. Please try again later.',
  });
  const guestLimiter = createExpressRateLimiter({
    name: 'auth_guest_ip',
    maxRequests: 15,
    windowMs: 60 * 60_000,
    redis: deps.redis,
    keyFn: ipKey,
    message: 'Too many guest sessions created from this network. Please try again later.',
  });
  const loginIpLimiter = createExpressRateLimiter({
    name: 'auth_login_ip',
    maxRequests: 20,
    windowMs: 15 * 60_000,
    redis: deps.redis,
    keyFn: ipKey,
    message: 'Too many sign-in attempts. Please wait before trying again.',
  });
  const loginAccountLimiter = createExpressRateLimiter({
    name: 'auth_login_acct',
    maxRequests: 10,
    windowMs: 15 * 60_000,
    redis: deps.redis,
    keyFn: emailKey,
    message: 'Temporarily paused sign-in attempts for this account. Please try again shortly.',
  });

  // Register persistence dirty tracking BEFORE routes so mutations are actually flushed!
  if (deps.onMutate) {
    app.use((req, res, next) => {
      res.on('finish', () => {
        if (req.method !== 'GET' && req.method !== 'HEAD' && req.method !== 'OPTIONS' && res.statusCode < 400 && !req.path.endsWith('/review/shared')) {
          const moveMatch = req.path.match(/^\/api\/v1\/(?:bots\/[^/]+\/)?matches\/([^/]+)\/move$/);
          const moveOnly = Boolean(moveMatch && store.matches.get(moveMatch[1])?.status === 'active');
          const immediate =
            req.path.includes('/auth/') ||
            req.path.includes('/armies/') ||
            req.path.includes('/resign') ||
            req.path.includes('/draw') ||
            req.path.includes('/claim-draw') ||
            req.path.includes('/offer-draw') ||
            req.path.includes('/complete');
          deps.onMutate?.(immediate || Boolean(moveMatch && !moveOnly), moveOnly);
        }
      });
      next();
    });
  }

  // Optional/public routes must apply the same session validity rules as protected routes.
  // An invalid bearer is anonymous on public routes, never a privileged viewer.
  const authenticateHeader = (header: string | undefined):
    { payload: ReturnType<typeof verifyAccessToken>; error?: never } | { payload?: never; error: string } => {
    if (!header?.startsWith('Bearer ')) return { error: 'Authentication required' };
    try {
      const payload = verifyAccessToken(header.slice('Bearer '.length).trim(), config.jwtSecret);
      const user = store.users.get(payload.sub);
      if (!user) return { error: 'Account no longer exists' };
      if (user.status === 'deleted' || user.status === 'banned' || playerRestricted(store,user.id,'account')) {
        return { error: 'Account unavailable or restricted' };
      }
      if ((payload.tv ?? 1) !== (user.tokenVersion ?? 1)) {
        return { error: 'Session expired after password change. Please sign in again.' };
      }
      return { payload };
    } catch {
      return { error: 'Invalid or expired token' };
    }
  };

  const optionalViewerId = (req: AuthedRequest): string | null =>
    authenticateHeader(req.headers.authorization).payload?.sub ?? null;

  const requireAuth = (req: AuthedRequest, res: Response, next: NextFunction) => {
    const auth = authenticateHeader(req.headers.authorization);
    if (!auth.payload) return res.status(401).json({ error: auth.error });
    req.auth = auth.payload;
    try { assertRequestRestrictions(store, auth.payload.sub, req); } catch (err) { return next(err); }
    return next();
  };

  const requireModerator = (req: AuthedRequest, res: Response, next: NextFunction) => {
    // Runtime always supplies the owner security module; legacy moderators in
    // isolated development tests are not an alternative production admin path.
    if (deps.admin) return req.method === 'GET'
      ? deps.admin.requireSession(req,res,next) : deps.admin.requireStepUp(req,res,next);
    if (!req.auth || (req.auth.role !== 'moderator' && req.auth.role !== 'admin')) {
      return res.status(403).json({ error: 'Moderator permissions required' });
    }
    return next();
  };

  const asyncWrap =
    (fn: (req: AuthedRequest, res: Response) => unknown | Promise<unknown>) =>
    async (req: AuthedRequest, res: Response, next: NextFunction) => {
      try {
        if (res.destroyed) return;
        await trackRequestWork(Promise.resolve(fn(req, res)));
      } catch (err) {
        next(err);
      }
    };

  // Admin and support routes share existing CORS/JSON/error handling. Owner
  // authorization is server-side and deny-by-default, not a viewport check.
  if (deps.admin) app.use('/api/v1/admin', deps.admin.router);
  if (deps.adminPublicRouter) app.use('/api/v1', deps.adminPublicRouter);

  // Health & versioned config (zero Redis PINGs per probe to protect free-tier quota)
  app.get('/api/v1/health', (_req, res) => {
    const status = deps.getHealthStatus
      ? deps.getHealthStatus()
      : {
          persistence: config.databaseUrl ? 'postgresql_configured' : 'in_memory_dev_mode',
          realtime: config.redisUrl ? 'redis_configured' : 'in_memory_dev_mode',
          healthy: true,
        };
    const botEngine: BotEnginePoolMetrics = botEnginePool.getMetrics();
    res.status(status.healthy ? 200 : 503).json({
      status: status.healthy ? 'ok' : 'degraded',
      service: 'chess-ascendra-backend',
      version: '0.1.0',
      persistence: status.persistence,
      realtime: status.realtime,
      botsCount: config.registry.bots.length,
      botEngine,
      uptimeSec: Math.round(process.uptime()),
    });
  });

  app.get('/api/v1/config/registry', (_req, res) => res.json({...store.config.registry,bots:store.config.registry.bots.map(bot=>({...bot,enabled:kingdomEnabled(store,bot.id),armyAvailable:kingdomArmyAvailable(store,bot.id)}))}));
  app.get('/api/v1/config/economy', (_req, res) => res.json(config.economy));
  app.get('/api/v1/config/progression-gates', (_req, res) => res.json(config.gates));

  // Auth
  app.get('/api/v1/auth/username-availability', usernameCheckLimiter, (req, res) => {
    const raw = String(req.query.username ?? '');
    const result = store.checkUsernameAvailability(raw);
    res.json({
      ...result,
      rules: {
        minLength: USERNAME_RULES.minLength,
        maxLength: USERNAME_RULES.maxLength,
        allowedCharacters: 'Letters (A-Z, a-z), numbers (0-9), and underscores (_)',
        spacesAllowed: false,
        caseSensitive: false,
      },
    });
  });

  const registerSchema = z.object({
    username: z.string().min(USERNAME_RULES.minLength).max(USERNAME_RULES.maxLength).regex(USERNAME_RULES.pattern),
    email: z.string().email().max(254),
    password: z.string().min(8).max(MAX_PASSWORD_LENGTH),
    countryCode: z.string().trim().toUpperCase().length(2).refine(isValidCountryCode, 'Unsupported country code').optional(),
    placement: z.object({ level: z.enum(['beginner', 'novice', 'intermediate', 'advanced', 'master']), answers: z.array(z.string().max(5)).max(3).optional() }).optional(),
    // New clients submit the two explicitly accepted versions with registration.
    // Keep this optional for older installed APKs during the rolling upgrade.
    legalAcceptances: z.array(z.object({
      docType: z.enum(['terms_of_service', 'privacy_policy']),
      version: z.string().min(1).max(32), contentHash: z.string().length(64),
      clientPlatform: z.enum(['android', 'web', 'api']), appVersion: z.string().max(32).optional(),
    })).length(2).optional(),
  });

  app.get('/api/v1/auth/placement-puzzles', (_req, res) => {
    res.json({ puzzles: PLACEMENT_PUZZLES.map((fen, i) => ({ id: i + 1, fen })) });
  });

  app.post(
    '/api/v1/auth/register',
    registerLimiter,
    asyncWrap(async (req, res) => {
      assertFeature(store,'registration');
      const body = registerSchema.parse(req.body);
      const initialRating = body.placement ? placementRating(body.placement.level, body.placement.answers) : 1200;
      if (initialRating === null) throw new DomainError(400, 'Solve at least two puzzles or choose another level.', 'PLACEMENT_NOT_PASSED');
      const check = validateUsername(body.username);
      if (!check.valid) {
        throw new DomainError(400, check.error ?? 'Invalid username', 'INVALID_USERNAME');
      }
      const passwordHash = await hashPasswordAsync(body.password);
      if (body.legalAcceptances) {
        const choices = new Set(body.legalAcceptances.map(a => a.docType));
        const catalog = loadLegalCatalog();
        if (choices.size !== 2 || body.legalAcceptances.some(a => !catalog.documents.some(d =>
          d.docType === a.docType && d.version === a.version && d.contentHash === a.contentHash))) {
          throw new DomainError(409, 'Legal documents changed. Reload the current terms and privacy policy.', 'LEGAL_HASH_MISMATCH');
        }
      }
      // Revalidate after asynchronous hashing: another request may have upgraded
      // or revoked the same guest token while hashing was in progress.
      const authorization = req.headers.authorization;
      const guestAuth = authorization ? authenticateHeader(authorization) : null;
      if (guestAuth && !guestAuth.payload) throw new DomainError(401, guestAuth.error, 'INVALID_GUEST_SESSION');
      const user = guestAuth?.payload
        ? store.upgradeGuest(guestAuth.payload.sub, { username: check.normalized, email: body.email, passwordHash, countryCode: body.countryCode })
        : store.createUser({ username: check.normalized, email: body.email, passwordHashOverride: passwordHash, countryCode: body.countryCode, initialRating });
      // A guest with prior games or rating changes keeps their progress.
      if (guestAuth?.payload && body.placement) {
        const ratings = store.ratings.get(user.id);
        const hasGames = [...store.matches.values()].some(m => m.whiteUserId === user.id || m.blackUserId === user.id);
        if (ratings && !hasGames && Object.values(ratings).every(r => r.gamesPlayed === 0 && r.rating === 1200)) {
          for (const rating of Object.values(ratings)) rating.rating = initialRating;
        }
      }
      for (const acceptance of body.legalAcceptances ?? []) store.recordLegalAcceptance(user.id, acceptance);
      // Phase 10: guarantee account rows exist durably in PostgreSQL before returning 201
      // so immediate post-registration avatar uploads never hit FK 500 errors.
      await deps.ensurePersisted?.();
      const token = signAccessToken(
        { sub: user.id, username: user.username, role: user.role, isGuest: false, tv: user.tokenVersion ?? 1 },
        config.jwtSecret,
      );
      res.status(201).json({ token, user: store.getUserSummary(user.id) });
    }),
  );

  const loginSchema = z.object({
    email: z.string().email().max(254),
    password: z.string().min(1).max(MAX_PASSWORD_LENGTH),
  });

  // A failed or delayed credential write must not result in a new JWT that
  // becomes invalid on restart. Keep the changed version fenced until a
  // durable flush succeeds; a subsequent login with the new password can retry.
  const pendingCredentialVersions = new Map<string, number>();
  const persistCredentialVersion = async (userId: string, version: number) => {
    try {
      await deps.ensurePersisted?.();
    } catch {
      throw new DomainError(503, 'Password update is awaiting storage. Try signing in with the new password again shortly.', 'CREDENTIAL_SAVE_PENDING');
    }
    if (pendingCredentialVersions.get(userId) === version) pendingCredentialVersions.delete(userId);
  };

  app.post(
    '/api/v1/auth/login',
    loginIpLimiter,
    loginAccountLimiter,
    asyncWrap(async (req, res) => {
      const body = loginSchema.parse(req.body);
      const user = [...store.users.values()].find(
        (u) => u.status !== 'deleted' && u.email?.toLowerCase() === body.email.toLowerCase(),
      );
      const credentialHash = user?.passwordHash;
      const credentialVersion = user?.tokenVersion ?? 1;
      const valid = credentialHash ? await verifyPasswordAsync(body.password, credentialHash) : false;
      if (!user || !valid || store.users.get(user.id) !== user || user.status === 'deleted' ||
          user.passwordHash !== credentialHash || (user.tokenVersion ?? 1) !== credentialVersion ||
          user.email?.toLowerCase() !== body.email.toLowerCase()) {
        throw new DomainError(401, 'Invalid email or password', 'INVALID_CREDENTIALS');
      }
      const pendingVersion = pendingCredentialVersions.get(user.id);
      if (pendingVersion !== undefined) {
        await persistCredentialVersion(user.id, pendingVersion);
        if (store.users.get(user.id) !== user || user.passwordHash !== credentialHash ||
            (user.tokenVersion ?? 1) !== credentialVersion || user.email?.toLowerCase() !== body.email.toLowerCase() ||
            store.users.get(user.id)?.status === 'deleted') throw new DomainError(401, 'Session changed. Sign in again.', 'INVALID_CREDENTIALS');
      }
      if (deps.admin && playerRestricted(store,user.id,'account')) return restrictionResponse(deps.admin,user.id,res);
      if (user.status === 'banned') throw new DomainError(403,'Account access is restricted. Contact Help & Support to appeal.','ACCOUNT_RESTRICTION');
      const token = signAccessToken(
        { sub: user.id, username: user.username, role: user.role, isGuest: user.isGuest, tv: user.tokenVersion ?? 1 },
        config.jwtSecret,
      );
      res.json({ token, user: store.getUserSummary(user.id) });
    }),
  );

  const changePasswordLimiter = createExpressRateLimiter({
    name: 'auth_chg_pw',
    maxRequests: 10,
    windowMs: 15 * 60_000,
    redis: deps.redis,
    keyFn: (req) => (req as AuthedRequest).auth?.sub ?? ipKey(req),
  });
  app.post(
    '/api/v1/auth/change-password',
    requireAuth,
    changePasswordLimiter,
    asyncWrap(async (req, res) => {
      const schema = z.object({
        currentPassword: z.string().min(1).max(MAX_PASSWORD_LENGTH),
        newPassword: z.string().min(8).max(MAX_PASSWORD_LENGTH),
      });
      const body = schema.parse(req.body);
      const existing = store.users.get(req.auth!.sub);
      if (!existing || !existing.passwordHash) {
        throw new DomainError(400, 'Password change is only available for email/password accounts.');
      }
      const credentialHash = existing.passwordHash;
      const credentialVersion = existing.tokenVersion ?? 1;
      const ok = await verifyPasswordAsync(body.currentPassword, credentialHash);
      if (!ok) {
        throw new DomainError(401, 'Current password is incorrect.', 'INVALID_CREDENTIALS');
      }
      const newHash = await hashPasswordAsync(body.newPassword);
      if (store.users.get(existing.id) !== existing || existing.passwordHash !== credentialHash ||
          (existing.tokenVersion ?? 1) !== credentialVersion || !authenticateHeader(req.headers.authorization).payload) {
        throw new DomainError(401, 'Session or password changed. Sign in again.', 'INVALID_CREDENTIALS');
      }
      const user = store.changePassword(req.auth!.sub, body.currentPassword, body.newPassword, {
        skipSyncVerify: true,
        newPasswordHashOverride: newHash,
      });
      const committedVersion = user.tokenVersion ?? 1;
      pendingCredentialVersions.set(user.id, committedVersion);
      await persistCredentialVersion(user.id, committedVersion);
      if (store.users.get(user.id) !== user || user.passwordHash !== newHash ||
          (user.tokenVersion ?? 1) !== committedVersion || user.status !== 'active' ||
          (deps.admin && playerRestricted(store,user.id,'account'))) {
        throw new DomainError(401, 'Session changed. Sign in again.', 'INVALID_CREDENTIALS');
      }
      const token = signAccessToken(
        { sub: user.id, username: user.username, role: user.role, isGuest: user.isGuest, tv: user.tokenVersion ?? 1 },
        config.jwtSecret,
      );
      res.json({ updated: true, token, user: store.getUserSummary(user.id) });
    }),
  );

  const recoveryIpLimiter = createExpressRateLimiter({
    name: 'auth_recovery_ip',
    maxRequests: 6,
    windowMs: 15 * 60_000,
    redis: deps.redis,
    keyFn: ipKey,
  });
  const recoveryAccountLimiter = createExpressRateLimiter({
    name: 'auth_recovery_acct',
    maxRequests: 4,
    windowMs: 15 * 60_000,
    redis: deps.redis,
    keyFn: emailKey,
  });
  app.post(
    '/api/v1/auth/forgot-password',
    recoveryIpLimiter,
    recoveryAccountLimiter,
    asyncWrap(async (req, res) => {
      const schema = z.object({ email: z.string().email().max(254) });
      const body = schema.parse(req.body);
      const configured = Boolean(deps.sendPasswordReset);
      if (configured) {
        const issued = store.createPasswordResetRequest(body.email);
        if (issued.rawToken) {
          // Persist before delivering the one-time secret. Never log or return it.
          // Keep the outward response independent of account existence or delivery failure.
          void trackRequestWork((async () => {
            try {
              await deps.ensurePersisted?.();
              await deps.sendPasswordReset!(body.email.trim().toLowerCase(), issued.rawToken!);
            } catch {
              console.warn('[PasswordRecovery] delivery or persistence failed');
            }
          })());
        }
      }
      res.json({
        accepted: true,
        emailDeliveryConfigured: configured,
        message: configured
          ? 'If an account exists, a recovery token will be emailed. Check your spam folder.'
          : 'Automated email delivery is not currently configured. Recovery requires email provider setup.',
      });
    }),
  );

  app.post(
    '/api/v1/auth/reset-password',
    recoveryIpLimiter,
    asyncWrap(async (req, res) => {
      const schema = z.object({
        token: z.string().min(20).max(256),
        newPassword: z.string().min(8).max(MAX_PASSWORD_LENGTH),
      });
      const body = schema.parse(req.body);
      const newHash = await hashPasswordAsync(body.newPassword);
      const user = store.resetPasswordWithToken(body.token, body.newPassword, newHash);
      const committedVersion = user.tokenVersion ?? 1;
      pendingCredentialVersions.set(user.id, committedVersion);
      await persistCredentialVersion(user.id, committedVersion);
      if (store.users.get(user.id) !== user || user.passwordHash !== newHash ||
          (user.tokenVersion ?? 1) !== committedVersion || user.status === 'deleted') {
        throw new DomainError(409, 'Credentials changed again. Sign in with your current password.', 'CREDENTIAL_CHANGED');
      }
      res.json({
        reset: true,
        message: 'Password updated and previous sessions invalidated. Please sign in with your new password.',
      });
    }),
  );

  app.post(
    '/api/v1/auth/guest',
    guestLimiter,
    asyncWrap(async (_req, res) => {
      assertFeature(store,'registration');
      const suffix = crypto.randomBytes(3).toString('hex').toUpperCase();
      const user = store.createUser({ username: `Guest_${suffix}`, isGuest: true });
      await deps.ensurePersisted?.();
      const token = signAccessToken(
        { sub: user.id, username: user.username, role: user.role, isGuest: true },
        config.jwtSecret,
      );
      res.status(201).json({ token, user: store.getUserSummary(user.id) });
    }),
  );

  app.get(
    '/api/v1/auth/me',
    requireAuth,
    asyncWrap((req, res) => {
      store.assertNoPendingOnlineSettlement(req.auth!.sub);
      res.json(store.getUserSummary(req.auth!.sub));
    }),
  );

  // Users
  app.get(
    '/api/v1/users/search',
    requireAuth,
    asyncWrap((req, res) => {
      const q = String(req.query.q ?? '').trim().toLowerCase();
      if (q.length < 2) return res.json({ users: [] });
      const results = [...store.users.values()]
        .filter(
          (u) =>
            u.id !== req.auth!.sub &&
            u.status !== 'banned' &&
            u.status !== 'deleted' &&
            (u.username.toLowerCase().includes(q) || u.playerCode.toLowerCase().includes(q)),
        )
        .slice(0, 20)
        .map((u) => {
          const p = store.profiles.get(u.id);
          const av = p?.avatarVersion ?? 0;
          const presence = store.getPresence(u.id, req.auth!.sub);
          return {
            id: u.id,
            username: u.username,
            displayName: p?.displayName ?? u.username,
            playerCode: u.playerCode,
            countryCode: p?.privacySettings?.showCountry === false ? 'UN' : (p?.countryCode ?? 'UN'),
            avatarVersion: av,
            avatarUrl: av > 0 ? `/api/v1/profiles/${u.id}/avatar?size=thumb&v=${av}` : null,
            rating: Math.round(store.getCategoryRating(u.id, 'rapid').rating),
            online: presence.online,
            presenceStatus: presence.status,
            lastSeenAt: presence.lastSeenAt,
          };
        });
      return res.json({ users: results });
    }),
  );

  // P0 FIX: Return private account DTO ONLY to the authenticated owner; all other viewers receive strict public allowlist DTO.
  app.get(
    '/api/v1/users/:id',
    requireAuth,
    asyncWrap((req, res) => {
      const targetId = String(req.params.id);
      store.assertNoPendingOnlineSettlement(targetId);
      if (targetId === req.auth!.sub) {
        return res.json(store.getUserSummary(targetId));
      }
      return res.json(store.getPublicHumanProfile(targetId, req.auth!.sub));
    }),
  );

  // Bots & Campaign
  app.get(
    '/api/v1/bots',
    requireAuth,
    asyncWrap((req, res) => {
      res.json({ bots: store.listBotsForUser(req.auth!.sub) });
    }),
  );

  app.get(
    '/api/v1/bots/matches/active',
    requireAuth,
    asyncWrap((req, res) => {
      const botId = typeof req.query.botId === 'string' && req.query.botId.trim() ? req.query.botId.trim() : undefined;
      const matches = store.listActiveBotMatches(req.auth!.sub, botId).map(m => store.enrichMatchPayload(m));
      res.json({ matches });
    }),
  );

  app.get(
    '/api/v1/bots/:botId',
    requireAuth,
    asyncWrap((req, res) => {
      const found = store.listBotsForUser(req.auth!.sub).find((b) => b.id === String(req.params.botId));
      if (!found) throw new DomainError(404, 'Bot not found');
      res.json(found);
    }),
  );

  const startBotMatchSchema = z.object({
    mode: z.enum(['campaign', 'practice']).default('campaign'),
    playerColor: z.enum(['white', 'black']).default('white'),
    initialFen: z.string().optional(),
  });

  app.post(
    '/api/v1/bots/:botId/matches',
    requireAuth,
    asyncWrap(async (req, res) => {
      const body = startBotMatchSchema.parse(req.body ?? {});
      const botId = String(req.params.botId);
      const result = store.startBotMatch(
        req.auth!.sub,
        botId,
        body.mode,
        body.playerColor,
        body.initialFen,
        { skipOpeningMove: true },
      );
      const sideToMove = result.match.currentFen.split(' ')[1];
      const botTurn = body.playerColor === 'black' ? 'w' : 'b';
      if (sideToMove === botTurn && result.match.status === 'active') {
        const bot = store.getBotById(botId)!;
        try {
          const opening = await botEnginePool.selectMove(result.match.currentFen, bot.targetElo);
          if (opening) {
            result.openingBotMove = store.applyOpeningBotMove(result.match.id, opening);
            result.ply = result.match.moves.length;
          }
        } catch (err) {
          // Avoid leaving an unstarted Black match orphaned if the worker pool is saturated.
          store.matches.delete(result.match.id);
          if ((err as { code?: string })?.code === 'ENGINE_BUSY') {
            throw new DomainError(503, 'Bot engine is busy; please retry starting your match.', 'ENGINE_BUSY');
          }
          throw err;
        }
      }
      await deps.ensurePersisted?.();
      res.status(201).json({ ...result, match: store.enrichMatchPayload(result.match) });
    }),
  );

  app.get(
    '/api/v1/bots/:botId/matches/:matchId',
    requireAuth,
    asyncWrap((req, res) => {
      const snapshot = store.getBotMatchSnapshot(
        req.auth!.sub,
        String(req.params.botId),
        String(req.params.matchId),
      );
      res.json({ ...snapshot, match: store.enrichMatchPayload(snapshot.match) });
    }),
  );

  const completeBotMatchSchema = z.object({
    uciMoves: z.array(z.string().min(4).max(5)).max(600),
    declaredResult: z.enum(['win', 'draw', 'loss']).optional(),
    terminationReason: z.enum([
      'checkmate',
      'stalemate',
      'resignation',
      'insufficient_material',
      'threefold_repetition',
      'fivefold_repetition',
      'fifty_move_rule',
      'seventy_five_move_rule',
      'timeout',
    ]),
    idempotencyKey: z.string().min(8).max(128),
    moveElapsedMs: z.array(z.number().int().nonnegative()).max(600).optional(),
  });

  app.post(
    '/api/v1/bots/:botId/matches/:matchId/move',
    requireAuth,
    asyncWrap(async (req, res) => {
      const schema = z.object({
        uci: z.string().trim().regex(/^[a-h][1-8][a-h][1-8][qrbn]?$/i),
        expectedPly: z.number().int().nonnegative().max(1000).optional(),
        idempotencyKey: z.string().trim().min(4).max(128).optional(),
      });
      const body = schema.parse(req.body ?? {});
      const botId = String(req.params.botId);
      const matchId = String(req.params.matchId);
      const userId = req.auth!.sub;

      const out = await withBotMatchLock(matchId, async () => {
        const prep = store.prepareBotCampaignMove(userId, botId, matchId, body.uci.toLowerCase(), {
          expectedPly: body.expectedPly,
          idempotencyKey: body.idempotencyKey,
        });
        if (prep.duplicate) return prep.cachedResponse;
        if (prep.playerApplied.isGameOver) {
          return store.commitBotCampaignMove(userId, prep, null);
        }
        let botPick;
        try {
          botPick = await botEnginePool.selectMove(prep.playerApplied.fenAfter, prep.bot.targetElo);
        } catch (err) {
          if ((err as { code?: string })?.code === 'ENGINE_BUSY') {
            throw new DomainError(503, 'Bot engine is busy; please retry your move shortly.', 'ENGINE_BUSY');
          }
          throw err;
        }
        return store.commitBotCampaignMove(userId, prep, botPick);
      });

      if (out.completion) {
        await deps.ensurePersisted?.();
      }
      res.json({ ...out, ...(out.match ? { match: store.enrichMatchPayload(out.match as MatchRecord) } : {}) });
    }),
  );

  app.post(
    '/api/v1/bots/:botId/matches/:matchId/resign',
    requireAuth,
    asyncWrap(async (req, res) => {
      const matchId = String(req.params.matchId);
      const out = await withBotMatchLock(matchId, async () =>
        store.resignBotMatch(req.auth!.sub, String(req.params.botId), matchId),
      );
      await deps.ensurePersisted?.();
      res.json({ ...out, match: store.enrichMatchPayload(out.match) });
    }),
  );

  app.post(
    '/api/v1/bots/:botId/matches/:matchId/claim-draw',
    requireAuth,
    asyncWrap(async (req, res) => {
      const matchId = String(req.params.matchId);
      const out = await withBotMatchLock(matchId, async () =>
        store.claimBotMatchDraw(req.auth!.sub, String(req.params.botId), matchId),
      );
      await deps.ensurePersisted?.();
      res.json({ ...out, match: store.enrichMatchPayload(out.match) });
    }),
  );

  app.post(
    '/api/v1/bots/:botId/matches/:matchId/offer-draw',
    requireAuth,
    asyncWrap(async (req, res) => {
      const botId = String(req.params.botId);
      const matchId = String(req.params.matchId);
      const out = await withBotMatchLock(matchId, async () => {
        const snap = store.getBotMatchSnapshot(req.auth!.sub, botId, matchId);
        if (snap.match.status !== 'active') {
          throw new DomainError(409, 'Match is not active', 'MATCH_NOT_ACTIVE');
        }
        const evalCp = await botEnginePool.evaluateWhiteCp(snap.match.currentFen, 100);
        return store.decideBotDrawOffer(req.auth!.sub, botId, matchId, evalCp);
      });
      if (out.accepted) {
        await deps.ensurePersisted?.();
      }
      res.json({ ...out, match: store.enrichMatchPayload(out.match) });
    }),
  );

  app.post(
    '/api/v1/bots/:botId/matches/:matchId/complete',
    requireAuth,
    asyncWrap(async (req, res) => {
      const body = completeBotMatchSchema.parse(req.body);
      const matchId = String(req.params.matchId);
      const result = await withBotMatchLock(matchId, async () =>
        store.completeBotMatch(req.auth!.sub, matchId, body),
      );
      await deps.ensurePersisted?.();
      res.json({ ...result, ...(result.match ? { match: store.enrichMatchPayload(result.match) } : {}) });
    }),
  );

  // Armies & Collection
  app.get(
    '/api/v1/armies',
    requireAuth,
    asyncWrap((req, res) => {
      res.json({ armies: store.listArmiesForUser(req.auth!.sub) });
    }),
  );

  app.post(
    '/api/v1/armies/:armyId/unlock/currency',
    requireAuth,
    asyncWrap((req, res) => {
      const idempotencyKey =
        typeof req.body?.idempotencyKey === 'string' ? req.body.idempotencyKey : undefined;
      res.json(store.unlockArmyByCurrency(req.auth!.sub, String(req.params.armyId), idempotencyKey));
    }),
  );

  app.post(
    '/api/v1/armies/:armyId/unlock/veteran',
    requireAuth,
    asyncWrap((req, res) => {
      res.json(store.unlockArmyByVeteran(req.auth!.sub, String(req.params.armyId)));
    }),
  );

  app.put(
    '/api/v1/armies/:armyId/equip',
    requireAuth,
    asyncWrap((req, res) => {
      const armyId = String(req.params.armyId);
      const profile = store.profiles.get(req.auth!.sub)!;
      if (armyId !== 'standard') {
        const ownership = store.armyOwnership.get(req.auth!.sub)!.get(armyId);
        if ((!ownership || ownership.revoked) && !effectiveArmyOwned(store, req.auth!.sub, armyId)) {
          throw new DomainError(403, 'You do not own this army', 'ARMY_NOT_OWNED');
        }
      }
      profile.equippedArmyId = armyId;
      res.json({ equippedArmyId: armyId });
    }),
  );

  app.put(
    '/api/v1/armies/:armyId/favorite',
    requireAuth,
    asyncWrap((req, res) => {
      const armyId = String(req.params.armyId);
      if (!store.getBotByArmyId(armyId)) throw new DomainError(404, 'Army not found');
      const favs = store.profiles.get(req.auth!.sub)!.favoriteArmyIds;
      if (favs.has(armyId)) favs.delete(armyId);
      else favs.add(armyId);
      res.json({ favorite: favs.has(armyId), favorites: [...favs] });
    }),
  );

  // Matches
  app.get(
    '/api/v1/matches',
    requireAuth,
    asyncWrap((req, res) => {
      const userId = req.auth!.sub;
      const {page, limit, status} = z.object({
        page: z.coerce.number().int().min(1).default(1),
        limit: z.coerce.number().int().min(1).max(100).default(50),
        status: z.enum(['completed', 'active', 'waiting_for_players', 'aborted', 'invalidated']).optional(),
      }).parse(req.query);
      const matches = [...store.matches.values()]
        .filter((m) => !store.pendingOnlineCreations.has(m.id) && !store.pendingOnlineSettlements.has(m.id) && (m.whiteUserId === userId || m.blackUserId === userId) && (!status || m.status === status))
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
      const pageMatches = matches.slice((page-1)*limit, page*limit);
      const reviewMetadata = store.getHistoryReviewMetadata(pageMatches, userId);
      const list = pageMatches.map((m) => ({
          ...store.enrichMatchPayload(m),
          totalPlies: m.moves.length,
          ...reviewMetadata.get(m.id),
        }));
      res.json({ matches: list, total: matches.length, page, limit });
    }),
  );

  app.get(
    '/api/v1/matches/:matchId',
    requireAuth,
    asyncWrap((req, res) => {
      const m = store.matches.get(String(req.params.matchId));
      if (!m) throw new DomainError(404, 'Match not found');
      const isParticipant = m.whiteUserId === req.auth!.sub || m.blackUserId === req.auth!.sub;
      const isStaff = !deps.admin && (req.auth!.role === 'moderator' || req.auth!.role === 'admin');
      if (store.pendingOnlineCreations.has(m.id)) throw new DomainError(409, 'Match is still being prepared', 'MATCH_PREPARING');
      if (store.pendingOnlineSettlements.has(m.id)) {
        const preview = terminalPreview(m);
        if (isParticipant && preview) return res.json(preview);
        throw new DomainError(409, 'Match result is still being saved', 'MATCH_SETTLING');
      }
      if (!isParticipant && !isStaff) {
        if (m.status !== 'completed') {
          throw new DomainError(403, 'Not authorized to view this private match');
        }
        const whitePrivate = m.whiteUserId && store.profiles.get(m.whiteUserId)?.privacySettings?.showRecentGames === false;
        const blackPrivate = m.blackUserId && store.profiles.get(m.blackUserId)?.privacySettings?.showRecentGames === false;
        if (whitePrivate || blackPrivate) {
          throw new DomainError(403, 'Match history is private');
        }
      }
      res.json(store.enrichMatchPayload(m));
    }),
  );

  app.post(
    '/api/v1/matches/:matchId/ready',
    requireAuth,
    asyncWrap(async (req, res) => {
      const out = store.markMatchPlayerReady(String(req.params.matchId), req.auth!.sub);
      if (out.startedNow && isAuthoritativeAi(out.match)) await deps.ensurePersisted?.();
      const enriched = store.enrichMatchPayload(out.match);
      if (out.startedNow) {
        if (out.match.whiteUserId) store.emitToUser?.(out.match.whiteUserId, 'match:started', enriched);
        if (out.match.blackUserId) store.emitToUser?.(out.match.blackUserId, 'match:started', enriched);
      }
      res.json({ startedNow: out.startedNow, match: enriched });
    }),
  );

  const persistRestTerminal = async (match: MatchRecord) => {
    if (match.status === 'completed') {
      if (!store.pendingOnlineSettlements.has(match.id)) {
        const preview = terminalPreview(match);
        if (preview) {
          if (match.whiteUserId) store.emitToUser?.(match.whiteUserId,'match:terminal_preview',preview);
          if (match.blackUserId) store.emitToUser?.(match.blackUserId,'match:terminal_preview',preview);
        }
      }
      deps.onMutate?.(true);
      await persistOnlineSettlement(store,match,deps.ensurePersisted);
    } else await deps.ensurePersisted?.();
  };
  const settleRestDeadline = async (matchId: string, userId: string) => {
    const match = store.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.whiteUserId !== userId && match.blackUserId !== userId) throw new DomainError(403, 'Not a participant');
    if (store.pendingOnlineCreations.has(matchId)) throw new DomainError(409, 'Match is still being prepared', 'MATCH_PREPARING');
    const result = store.settleOnlineDeadline(match);
    if (!result) return null;
    deps.onMutate?.(true);
    await persistRestTerminal(result.match);
    const a = result.abortInfo;
    const payload = a ? {
      matchId: a.matchId, status: 'aborted', outcome: 'aborted', terminationReason: a.reason,
      mode: a.mode, plyCount: a.plyCount, abortedByUserId: a.abortedByUserId,
      abortWarning: a.abortWarning, participants: a.participants,
    } : store.enrichMatchPayload(result.match);
    const event = a ? 'match:aborted' : 'match:ended';
    if (match.whiteUserId) store.emitToUser?.(match.whiteUserId,event,payload);
    if (match.blackUserId) store.emitToUser?.(match.blackUserId,event,payload);
    return payload;
  };
  app.post(
    '/api/v1/matches/:matchId/move',
    requireAuth,
    asyncWrap(async (req, res) => {
      const schema = z.object({ uci: z.string().min(4).max(5), expectedPly:z.number().int().nonnegative().max(1000000).optional() });
      const body = schema.parse(req.body);
      const expired = await settleRestDeadline(String(req.params.matchId), req.auth!.sub);
      if (expired) return res.json(expired);
      const result = store.applyOnlineMove(String(req.params.matchId), req.auth!.sub, body.uci,body.expectedPly);
      if ('aborted' in result && result.aborted && result.abortInfo) {
        const payload = {
          matchId: result.abortInfo.matchId,
          status: 'aborted',
          outcome: 'aborted',
          terminationReason: result.abortInfo.reason,
          mode: result.abortInfo.mode,
          plyCount: result.abortInfo.plyCount,
          abortedByUserId: result.abortInfo.abortedByUserId,
          abortWarning: result.abortInfo.abortWarning,
          participants: result.abortInfo.participants,
        };
        if (result.abortInfo.whiteUserId) store.emitToUser?.(result.abortInfo.whiteUserId, 'match:aborted', payload);
        if (result.abortInfo.blackUserId) store.emitToUser?.(result.abortInfo.blackUserId, 'match:aborted', payload);
        return res.json(payload);
      }
      if (result.match.status !== 'active') await persistRestTerminal(result.match);
      const enriched = store.enrichMatchPayload(result.match);
      const movePayload = { ...result, match: enriched, participants: enriched.participants };
      if (result.match.whiteUserId) store.emitToUser?.(result.match.whiteUserId, 'match:moved', movePayload);
      if (result.match.blackUserId) store.emitToUser?.(result.match.blackUserId, 'match:moved', movePayload);
      if (result.match.status !== 'active') {
        if (result.match.whiteUserId) store.emitToUser?.(result.match.whiteUserId, 'match:ended', enriched);
        if (result.match.blackUserId) store.emitToUser?.(result.match.blackUserId, 'match:ended', enriched);
      }
      res.json(movePayload);
    }),
  );

  app.post(
    '/api/v1/matches/:matchId/rematch',
    requireAuth,
    asyncWrap(async (req, res) => {
      const {mode} = z.object({mode:z.enum(['ranked','casual'])}).strict().parse(req.body);
      const result = store.requestOnlineRematch(String(req.params.matchId), req.auth!.sub, mode);
      if (result.kind === 'matched') {
        const created = store.matches.get(result.matchId)!;
        store.pendingOnlineCreations.add(created.id);
        try {
          await deps.ensurePersisted?.();
          if (store.matches.get(created.id) !== created || created.status !== 'waiting_for_players') {
            throw new DomainError(409, 'Rematch expired while preparing. Please retry.', 'REMATCH_UNAVAILABLE');
          }
          // Start the readiness window when the durable creation is available.
          created.readinessDeadlineMs = Date.now() + 15_000;
          deps.onMutate?.(false);
          const match = store.enrichMatchPayload(created);
          return res.status(201).json({...result, match, participants: match.participants});
        } catch (error) {
          // No gameplay began: remove the failed creation so retry is possible.
          if (store.matches.get(created.id) === created && created.status === 'waiting_for_players') {
            store.abortOnlineMatch(created.id, 'rematch_creation_failed', null);
            deps.onMutate?.(true);
          }
          throw error;
        } finally {
          store.pendingOnlineCreations.delete(created.id);
        }
      }
      res.status(201).json(result);
    }),
  );

  app.post(
    '/api/v1/matches/:matchId/resign',
    requireAuth,
    asyncWrap(async (req, res) => {
      const expired = await settleRestDeadline(String(req.params.matchId), req.auth!.sub);
      if (expired) return res.json(expired);
      const match = store.resignOnlineMatch(String(req.params.matchId), req.auth!.sub);
      await persistRestTerminal(match);
      const enriched = store.enrichMatchPayload(match);
      const ev = match.status === 'aborted' ? 'match:aborted' : 'match:ended';
      if (match.whiteUserId) store.emitToUser?.(match.whiteUserId, ev, enriched);
      if (match.blackUserId) store.emitToUser?.(match.blackUserId, ev, enriched);
      res.json(enriched);
    }),
  );

  app.post(
    '/api/v1/matches/:matchId/draw',
    requireAuth,
    asyncWrap(async (req, res) => {
      const schema = z.object({ action: z.enum(['offer', 'accept', 'decline', 'claim_timeout', 'claim_draw']) });
      const body = schema.parse(req.body);
      const match = store.matches.get(String(req.params.matchId));
      if (!match) throw new DomainError(404, 'Match not found');
      if (match.status !== 'active') throw new DomainError(409, 'Match not active');
      const userId = req.auth!.sub;
      if (match.whiteUserId !== userId && match.blackUserId !== userId) {
        throw new DomainError(403, 'Not a participant');
      }
      const expired = await settleRestDeadline(match.id, userId);
      if (expired) return res.json({status: expired.status, match: expired});
      if (body.action === 'offer') {
        if (isAuthoritativeAi(match)) {
          store.emitToUser?.(userId, 'match:draw_declined', { matchId: match.id, by: match.aiIdentityId, revision: match.revision ?? 1, plyCount: match.moves.length, drawOfferedBy: null });
          return res.json({ status: 'draw_declined', revision: match.revision ?? 1, plyCount: match.moves.length, drawOfferedBy: null });
        }
        // Preserve an outstanding offer until a move, acceptance or decline.
        if (!match.drawOfferedBy) {
          match.drawOfferedBy = userId;
          match.revision = (match.revision ?? 1) + 1;
        }
        const otherId = match.whiteUserId === userId ? match.blackUserId : match.whiteUserId;
        if (otherId && match.drawOfferedBy === userId) store.emitToUser?.(otherId, 'match:draw_offered', { matchId: match.id, by: userId, revision: match.revision ?? 1, plyCount: match.moves.length, drawOfferedBy: match.drawOfferedBy });
        const enriched = store.enrichMatchPayload(match);
        for (const uid of [match.whiteUserId, match.blackUserId]) {
          if (uid) store.emitToUser?.(uid, 'match:state', enriched);
        }
        return res.json({ status: 'draw_offered', by: match.drawOfferedBy, revision: match.revision ?? 1, drawOfferedBy: match.drawOfferedBy, match: enriched });
      }
      if (body.action === 'accept' && !isAuthoritativeAi(match) && match.drawOfferedBy && match.drawOfferedBy !== userId) {
        if (match.moves.length < 2) {
          const aborted = store.abortOnlineMatch(match.id, 'aborted_agreement', userId);
          if (aborted) {
            const payload = {
              matchId: aborted.matchId,
              status: 'aborted',
              outcome: 'aborted',
              terminationReason: aborted.reason,
              mode: aborted.mode,
              plyCount: aborted.plyCount,
              abortedByUserId: userId,
              participants: aborted.participants,
            };
            if (aborted.whiteUserId) store.emitToUser?.(aborted.whiteUserId, 'match:aborted', payload);
            if (aborted.blackUserId) store.emitToUser?.(aborted.blackUserId, 'match:aborted', payload);
            return res.json({ status: 'aborted', match: payload });
          }
        }
        store.finalizeOnlineMatch(match, 'draw', 'agreement');
        await persistRestTerminal(match);
        const enriched = store.enrichMatchPayload(match);
        if (match.whiteUserId) store.emitToUser?.(match.whiteUserId, 'match:ended', enriched);
        if (match.blackUserId) store.emitToUser?.(match.blackUserId, 'match:ended', enriched);
        return res.json({ status: 'draw_accepted', match: enriched });
      }
      if (body.action === 'decline') {
        if (!match.drawOfferedBy || match.drawOfferedBy === userId) {
          throw new DomainError(400, 'No opponent draw offer to decline');
        }
        match.drawOfferedBy = null;
        match.revision = (match.revision ?? 1) + 1;
        const otherId = match.whiteUserId === userId ? match.blackUserId : match.whiteUserId;
        if (otherId) store.emitToUser?.(otherId, 'match:draw_declined', { matchId: match.id, by: userId, revision: match.revision, plyCount: match.moves.length, drawOfferedBy: null });
        const enriched = store.enrichMatchPayload(match);
        for (const uid of [match.whiteUserId, match.blackUserId]) {
          if (uid) store.emitToUser?.(uid, 'match:state', enriched);
        }
        return res.json({ status: 'draw_declined', revision: match.revision, plyCount: match.moves.length, drawOfferedBy: null, match: enriched });
      }
      if (body.action === 'claim_timeout' || body.action === 'claim_draw') {
        const check = body.action === 'claim_draw' ? store.claimOnlineDraw(match.id, userId) : store.claimOnlineTimeout(match.id);
        if (body.action === 'claim_timeout' && !check.timedOut) {
          throw new DomainError(400, 'Opponent still has time on clock');
        }
        if (check.aborted && check.abortInfo) {
          const payload = {
            matchId: check.abortInfo.matchId,
            status: 'aborted',
            outcome: 'aborted',
            terminationReason: check.abortInfo.reason,
            mode: check.abortInfo.mode,
            plyCount: check.abortInfo.plyCount,
            abortedByUserId: check.abortInfo.abortedByUserId,
            participants: check.abortInfo.participants,
          };
          if (check.abortInfo.whiteUserId) store.emitToUser?.(check.abortInfo.whiteUserId, 'match:aborted', payload);
          if (check.abortInfo.blackUserId) store.emitToUser?.(check.abortInfo.blackUserId, 'match:aborted', payload);
          return res.json({ status: 'aborted', match: payload });
        }
        await persistRestTerminal(check.match);
        const enriched = store.enrichMatchPayload(check.match);
        if (check.match.whiteUserId) store.emitToUser?.(check.match.whiteUserId, 'match:ended', enriched);
        if (check.match.blackUserId) store.emitToUser?.(check.match.blackUserId, 'match:ended', enriched);
        return res.json({ match: enriched });
      }
      throw new DomainError(400, 'Invalid draw action state');
    }),
  );

  // Presence batch lookup (respects privacy settings!)
  app.get(
    '/api/v1/presence',
    asyncWrap((req, res) => {
      const viewerId = optionalViewerId(req);
      const rawIds = String(req.query.ids ?? '').trim();
      const ids = rawIds
        ? rawIds.split(',').map((s) => s.trim()).filter(Boolean).slice(0, 100)
        : [];
      const states: Record<string, { online: boolean; status: string; lastSeenAt: string | null }> = {};
      for (const id of ids) {
        states[id] = store.getPresence(id, viewerId);
      }
      res.json({ states });
    }),
  );

  // Friends & Rooms
  app.get(
    '/api/v1/friends',
    requireAuth,
    asyncWrap((req, res) => {
      const friendIds = store.friendships.get(req.auth!.sub)!;
      const friends = [...friendIds]
        .map((id) => store.users.get(id))
        .filter((u): u is NonNullable<typeof u> => Boolean(u && u.status !== 'deleted'))
        .map((u) => {
          const p = store.profiles.get(u.id);
          const av = p?.avatarVersion ?? 0;
          const presence = store.getPresence(u.id, req.auth!.sub);
          return {
            id: u.id,
            username: u.username,
            displayName: p?.displayName ?? u.username,
            playerCode: u.playerCode,
            countryCode: p?.privacySettings?.showCountry === false ? 'UN' : (p?.countryCode ?? 'UN'),
            avatarVersion: av,
            avatarUrl: av > 0 ? `/api/v1/profiles/${u.id}/avatar?size=thumb&v=${av}` : null,
            rating: Math.round(store.getCategoryRating(u.id, 'rapid').rating),
            online: presence.online,
            presenceStatus: presence.status,
            lastSeenAt: presence.lastSeenAt,
          };
        });
      res.json({ friends });
    }),
  );

  app.get(
    '/api/v1/friends/requests',
    requireAuth,
    asyncWrap((req, res) => {
      res.json(store.listFriendRequests(req.auth!.sub));
    }),
  );

  app.post(
    '/api/v1/friends/requests',
    requireAuth,
    asyncWrap((req, res) => {
      const schema = z.object({ receiverId: z.string().uuid() });
      const { receiverId } = schema.parse(req.body);
      if (playerRestricted(store,receiverId,'social')) throw new DomainError(403,'This player is not accepting requests.');
      if (receiverId === req.auth!.sub) throw new DomainError(400, 'Cannot add yourself');
      const receiver = store.users.get(receiverId);
      if (!receiver || receiver.status !== 'active' || store.users.get(req.auth!.sub)?.status !== 'active') {
        throw new DomainError(404, 'User not found');
      }
      if (store.friendships.get(req.auth!.sub)?.has(receiverId)) {
        throw new DomainError(409, 'Already friends');
      }
      for (const existing of store.friendRequests.values()) {
        if (
          existing.status === 'pending' &&
          ((existing.senderId === req.auth!.sub && existing.receiverId === receiverId) ||
            (existing.senderId === receiverId && existing.receiverId === req.auth!.sub))
        ) {
          throw new DomainError(409, 'Friend request already pending');
        }
      }
      if (store.areUsersBlocked(receiverId, req.auth!.sub)) {
        throw new DomainError(403, 'Cannot send friend request');
      }
      if (store.profiles.get(receiverId)?.privacySettings?.allowFriendRequests === false) {
        throw new DomainError(403, 'This player is not accepting friend requests.');
      }
      const rejectedSince = Date.now() - 24 * 60 * 60 * 1000;
      for (const existing of store.friendRequests.values()) {
        // Legacy rejected records lack response time. Fall back to creation time.
        if (existing.status === 'rejected' && existing.senderId === req.auth!.sub &&
            existing.receiverId === receiverId &&
            Date.parse(existing.respondedAt ?? existing.createdAt) > rejectedSince) {
          throw new DomainError(429, 'This player declined your request. Wait 24 hours before retrying.', 'FRIEND_REQUEST_COOLDOWN');
        }
      }
      const id = crypto.randomUUID();
      const record = {
        id,
        senderId: req.auth!.sub,
        receiverId,
        status: 'pending' as const,
        createdAt: new Date().toISOString(),
      };
      store.friendRequests.set(id, record);
      store.pushNotification(
        receiverId,
        'friend_request',
        'New Friend Request',
        `${req.auth!.username} sent you a friend request.`,
      );
      store.emitToUser?.(receiverId, 'friend:request', {
        ...record,
        username: req.auth!.username,
      });
      res.status(201).json(record);
    }),
  );

  app.post(
    '/api/v1/friends/requests/:requestId/respond',
    requireAuth,
    asyncWrap((req, res) => {
      const schema = z.object({
        accept: z.boolean().optional(),
        action: z.enum(['accept', 'reject', 'decline']).optional(),
      });
      const parsed = schema.parse(req.body ?? {});
      const accept = typeof parsed.accept === 'boolean' ? parsed.accept : parsed.action === 'accept';
      const fr = store.friendRequests.get(String(req.params.requestId));
      if (!fr || fr.receiverId !== req.auth!.sub) throw new DomainError(404, 'Request not found');
      if (fr.status !== 'pending') throw new DomainError(409, 'Already responded');
      if (accept && (playerRestricted(store,fr.senderId,'social') || store.areUsersBlocked(fr.senderId, fr.receiverId) ||
          store.users.get(fr.senderId)?.status !== 'active' || store.users.get(fr.receiverId)?.status !== 'active')) {
        fr.status = 'cancelled';
        fr.respondedAt = new Date().toISOString();
        throw new DomainError(403, 'Friend request is no longer available', 'FRIEND_REQUEST_UNAVAILABLE');
      }
      fr.status = accept ? 'accepted' : 'rejected';
      fr.respondedAt = new Date().toISOString();
      if (accept) {
        store.friendships.get(fr.senderId)!.add(fr.receiverId);
        store.friendships.get(fr.receiverId)!.add(fr.senderId);
      }
      if (accept) {
        for (const uid of [fr.senderId, fr.receiverId]) {
          store.emitToUser?.(uid, 'friend:accepted', {requestId: fr.id, status: fr.status});
        }
      } else {
        store.emitToUser?.(fr.senderId, 'friend:request', {requestId:fr.id,status:fr.status});
      }
      res.json(fr);
    }),
  );

  app.delete(
    '/api/v1/friends/:userId',
    requireAuth,
    asyncWrap((req, res) => {
      const target = String(req.params.userId);
      const owner = req.auth!.sub;
      const removedByOwner = store.friendships.get(owner)!.delete(target);
      const removedByTarget = store.friendships.get(target)?.delete(owner);
      store.invalidatePendingChallengesBetween(owner, target, 'cancelled');
      if (removedByOwner || removedByTarget) {
        for (const uid of [owner, target]) store.emitToUser?.(uid, 'friend:changed', {});
      }
      res.json({ removed: true });
    }),
  );

  app.post(
    '/api/v1/users/:userId/block',
    requireAuth,
    asyncWrap((req, res) => {
      const target = String(req.params.userId);
      if (target === req.auth!.sub) throw new DomainError(400, 'Cannot block yourself');
      if (!store.users.has(target)) throw new DomainError(404, 'User not found');
      const owner = req.auth!.sub;
      store.blocks.get(owner)!.add(target);
      let cancelledRequest = false;
      for (const fr of store.friendRequests.values()) {
        if (fr.status === 'pending' && (
          (fr.senderId === owner && fr.receiverId === target) ||
          (fr.receiverId === owner && fr.senderId === target)
        )) {
          fr.status = 'cancelled';
          fr.respondedAt = new Date().toISOString();
          cancelledRequest = true;
        }
      }
      const removedByOwner = store.friendships.get(owner)!.delete(target);
      const removedByTarget = store.friendships.get(target)?.delete(owner);
      store.invalidatePendingChallengesBetween(owner, target, 'cancelled');
      if (cancelledRequest || removedByOwner || removedByTarget) {
        // Invalidate social lists without disclosing who blocked whom.
        for (const uid of [owner, target]) store.emitToUser?.(uid, 'friend:changed', {});
      }
      res.json({ blocked: true });
    }),
  );

  app.get(
    '/api/v1/users/me/blocked',
    requireAuth,
    asyncWrap((req, res) => {
      const users = [...(store.blocks.get(req.auth!.sub) ?? [])].flatMap(id => {
        const user = store.users.get(id);
        const profile = store.profiles.get(id);
        return user && user.status !== 'deleted'
          ? [{ id: user.id, username: user.username, displayName: profile?.displayName ?? user.username }]
          : [];
      });
      res.json({ users });
    }),
  );

  app.delete(
    '/api/v1/users/:userId/block',
    requireAuth,
    asyncWrap((req, res) => {
      store.blocks.get(req.auth!.sub)?.delete(String(req.params.userId));
      res.json({ blocked: false });
    }),
  );

  app.post(
    '/api/v1/rooms',
    requireAuth,
    asyncWrap((req, res) => {
      const schema = z.object({
        timeControlLabel: z.string().default('5+0'),
        initialSeconds: z.number().int().min(30).max(7200).default(300),
        incrementSeconds: z.number().int().min(0).max(120).default(0),
        mode: z.enum(['ranked', 'casual']).default('casual'),
      });
      const body = schema.parse(req.body ?? {});
      const room = store.createPrivateRoom(
        req.auth!.sub,
        body.timeControlLabel,
        body.initialSeconds,
        body.incrementSeconds,
        body.mode,
      );
      res.status(201).json(room);
    }),
  );

  app.get(
    '/api/v1/friends/challenges',
    requireAuth,
    asyncWrap((req, res) => {
      res.json({...store.listFriendChallenges(req.auth!.sub),serverTimestampMs:Date.now()});
    }),
  );

  app.post(
    '/api/v1/friends/:friendId/challenge',
    requireAuth,
    asyncWrap((req, res) => {
      const schema = z.object({
        timeControlLabel: z.string().min(1).max(16).default('5+0'),
        initialSeconds: z.number().int().min(30).max(7200).default(300),
        incrementSeconds: z.number().int().min(0).max(120).default(0),
        mode: z.enum(['ranked', 'casual']).default('ranked'),
      });
      const body = schema.parse(req.body ?? {});
      const challenge = store.createFriendChallenge(
        req.auth!.sub,
        String(req.params.friendId),
        body.timeControlLabel,
        body.initialSeconds,
        body.incrementSeconds,
        body.mode,
      );
      res.status(201).json(challenge);
    }),
  );

  app.post(
    '/api/v1/friends/challenges/:challengeId/respond',
    requireAuth,
    asyncWrap(async (req, res) => {
      const schema = z.object({
        accept: z.boolean().optional(),
        action: z.enum(['accept', 'decline', 'cancel']).optional(),
        mode: z.enum(['ranked', 'casual']).default('casual'),
      });
      const parsed = schema.parse(req.body ?? {});
      const accept = typeof parsed.accept === 'boolean' ? parsed.accept : parsed.action === 'accept';
      const result = store.respondToFriendChallenge(String(req.params.challengeId), req.auth!.sub, accept, parsed.mode, true);
      if (!result.match || !store.pendingOnlineCreations.has(result.match.id)) return res.json(result);
      const created = store.matches.get(result.match.id)!;
      const ch = result.challenge;
      await persistPreparedHumanMatch(created, () => {
        if (store.friendChallenges.get(ch.id) === ch && ch.matchId === created.id) {
          ch.status = 'pending';
          ch.matchId = null;
          ch.respondedAt = null;
        }
      });
      return res.json(store.announceAcceptedChallenge(ch, created));
    }),
  );

  app.get(
    '/api/v1/rooms/:code',
    requireAuth,
    asyncWrap((req, res) => {
      const room = store.getPrivateRoom(String(req.params.code));
      if (!room) throw new DomainError(404, 'Room not found');
      if (room.matchId && store.pendingOnlineCreations.has(room.matchId)) throw new DomainError(409, 'Match is still being prepared', 'MATCH_PREPARING');
      const isParticipant = room.hostUserId === req.auth!.sub || room.guestUserId === req.auth!.sub;
      if (!isParticipant) {
        return res.json({
          room: {
            roomCode: room.roomCode,
            timeControlLabel: room.timeControlLabel,
            initialSeconds: room.initialSeconds,
            incrementSeconds: room.incrementSeconds,
            mode: room.mode ?? 'casual',
            status: room.status,
          },
          match: null,
        });
      }
      const match = room.matchId ? store.matches.get(room.matchId) ?? null : null;
      return res.json({ room, match: match ? store.enrichMatchPayload(match) : null });
    }),
  );

  app.delete(
    '/api/v1/rooms/:code',
    requireAuth,
    asyncWrap((req, res) => {
      const cancelled = store.cancelPrivateRoom(String(req.params.code), req.auth!.sub);
      res.json({ cancelled });
    }),
  );

  app.post(
    '/api/v1/rooms/:code/join',
    requireAuth,
    asyncWrap(async (req, res) => {
      const body = z.object({mode:z.enum(['ranked','casual']).default('casual')}).parse(req.body ?? {});
      const roomCode = String(req.params.code);
      const existing = store.getPrivateRoom(roomCode);
      // The guest may have lost the original successful response. Return the
      // same durable, ongoing match without creating or announcing another one.
      if (existing?.status === 'started' && existing.guestUserId === req.auth!.sub && existing.matchId) {
        const match = store.matches.get(existing.matchId);
        if (match && (match.status === 'waiting_for_players' || match.status === 'active') &&
            match.blackUserId === req.auth!.sub && match.whiteUserId === existing.hostUserId) {
          if ((existing.mode ?? 'casual') !== body.mode) {
            throw new DomainError(409, 'Confirm the room mode before joining', 'RANKED_CONFIRMATION_REQUIRED');
          }
          if (store.pendingOnlineCreations.has(match.id)) {
            throw new DomainError(409, 'Match is still being prepared', 'MATCH_PREPARING');
          }
          return res.json({ room: existing, match: store.projectMatchCountryPrivacy(match), participants: store.getMatchParticipantsMeta(match) });
        }
      }
      const result = store.joinPrivateRoom(roomCode, req.auth!.sub, body.mode, true);
      const created = store.matches.get(result.match.id)!;
      const room = result.room;
      await persistPreparedHumanMatch(created, () => {
        if (store.privateRooms.get(room.roomCode) === room && room.matchId === created.id) {
          room.guestUserId = null;
          room.matchId = null;
          room.status = 'open';
        }
      });
      res.json(store.announceJoinedRoom(room, created));
    }),
  );

  // Leaderboards, Notifications & Tournaments
  app.get(
    '/api/v1/leaderboards/:timeCategory',
    asyncWrap((req, res) => {
      const cat = String(req.params.timeCategory) as TimeCategory | 'overall';
      if (!['overall', 'bullet', 'blitz', 'rapid', 'classical'].includes(cat)) {
        throw new DomainError(400, 'Invalid time category');
      }
      const rawType = String(req.query.category ?? 'humans').toLowerCase();
      const category: 'humans' | 'ai_competitive' | 'ai' | 'all' =
        rawType === 'ai_competitive' || rawType === 'ai' || rawType === 'all' ? rawType : 'humans';
      const scope: 'all' | 'pilot' =
        String(req.query.scope ?? 'all').toLowerCase() === 'pilot' ? 'pilot' : 'all';
      const country = typeof req.query.country === 'string' ? req.query.country : undefined;
      const search = typeof req.query.q === 'string' ? req.query.q : undefined;
      const page = Number(req.query.page ?? 1) || 1;
      const limit = Number(req.query.limit ?? 50) || 50;
      const viewerUserId = optionalViewerId(req);
      res.json(
        store.queryLeaderboard({
          timeCategory: cat,
          category,
          scope,
          country,
          search,
          page,
          limit,
          viewerUserId,
        }),
      );
    }),
  );

  app.get(
    '/api/v1/notifications',
    requireAuth,
    asyncWrap((req, res) => {
      res.json({ notifications: (store.notifications.get(req.auth!.sub) ?? []).slice(0, 100) });
    }),
  );

  app.get(
    '/api/v1/tournaments',
    asyncWrap((_req, res) => {
      res.json({ tournaments: [...store.tournaments.values()] });
    }),
  );

  app.post(
    '/api/v1/tournaments/:id/join',
    requireAuth,
    asyncWrap((req, res) => {
      const t = store.tournaments.get(String(req.params.id));
      if (!t) throw new DomainError(404, 'Tournament not found');
      if (t.participants.some((p) => p.userId === req.auth!.sub)) {
        return res.json({ joined: true, tournament: t });
      }
      if (t.status !== 'upcoming' && t.status !== 'active') {
        throw new DomainError(409, 'Tournament is no longer accepting players');
      }
      if (t.participants.length >= t.maxPlayers) {
        throw new DomainError(409, 'Tournament is full');
      }
      t.participants.push({ userId: req.auth!.sub, score: 0, wins: 0, draws: 0, losses: 0 });
      return res.json({ joined: true, tournament: t });
    }),
  );

  // Fair Play, Reports & Appeals
  app.post(
    '/api/v1/fair-play/reports',
    requireAuth,
    asyncWrap((req, res) => {
      const schema = z.object({
        reportedUserId: z.string().uuid(),
        matchId: z.string().uuid().optional().nullable(),
        category: z.enum(['engine_assistance', 'collusion', 'sandbagging', 'abuse', 'harassment', 'spam', 'inappropriate_username', 'inappropriate_avatar', 'rating_farming', 'technical_match_problem', 'other']),
        details: z.string().max(1000).default(''),
      });
      const body = schema.parse(req.body);
      if (body.reportedUserId === req.auth!.sub) {
        throw new DomainError(400, 'Cannot report yourself');
      }
      const reportedUser = store.users.get(body.reportedUserId);
      if (!reportedUser || reportedUser.status === 'deleted') {
        throw new DomainError(404, 'Reported user not found');
      }
      if (body.matchId) {
        const match=store.matches.get(body.matchId);
        const participants=[match?.whiteUserId,match?.blackUserId];
        if(!match||!participants.includes(req.auth!.sub)||!participants.includes(body.reportedUserId))throw new DomainError(400,'Report match must include both players');
      }
      const id = crypto.randomUUID();
      const report = {
        id,
        reporterId: req.auth!.sub,
        reportedUserId: body.reportedUserId,
        matchId: body.matchId ?? null,
        category: body.category,
        details: body.details,
        status: 'open' as const,
        createdAt: new Date().toISOString(),
      };
      store.reports.set(id, report);
      res.status(201).json(report);
    }),
  );

  app.get(
    '/api/v1/fair-play/investigations',
    requireAuth,
    requireModerator,
    asyncWrap((_req, res) => {
      res.json({ investigations: [...store.investigations.values()] });
    }),
  );

  app.post(
    '/api/v1/fair-play/investigations/:id/resolve',
    requireAuth,
    requireModerator,
    asyncWrap(async (req, res) => {
      const schema = z.object({
        decision: z.enum(['cleared', 'sanctioned']),
        notes: z.string().min(3).max(1000),
      });
      const body = schema.parse(req.body);
      const investigation = store.investigations.get(String(req.params.id));
      if (investigation) {
        assertNotOwner(store,investigation.userId);
        const associated = investigation.matchId ? store.matches.get(investigation.matchId) : undefined;
        if (deps.admin?.isOwner(associated?.whiteUserId) || deps.admin?.isOwner(associated?.blackUserId)) {
          throw new DomainError(403,'Cannot manage an investigation involving your own match.','ADMIN_CONFLICT');
        }
      }
      const resolveAction = async () => {
        const before = investigation ? { ...investigation } : null;
        const result=store.resolveInvestigation(req.auth!.sub, String(req.params.id), body.decision, body.notes);
        const sanctioned=body.decision==='sanctioned'&&investigation&&before?.status!=='sanctioned'
          ?store.users.get(investigation.userId):undefined;
        if(sanctioned){
          sanctioned.tokenVersion=(sanctioned.tokenVersion??1)+1;
          store.onCredentialVersionChanged?.(sanctioned.id);
        }
        await deps.ensurePersisted?.();
        if(sanctioned)deps.admin?.notifySessionRevocation(sanctioned.id,sanctioned.tokenVersion??1);
        if(deps.admin)await deps.admin.audit(req,{action:'investigation_resolved',targetUserId:investigation?.userId,reason:body.notes,before,after:result,reference:String(req.params.id)});
        return result;
      };
      res.json(deps.admin&&investigation
        ?await deps.admin.withTargetMutation(investigation.userId,resolveAction)
        :await resolveAction());
    }),
  );

  app.post(
    '/api/v1/fair-play/appeals',
    requireAuth,
    asyncWrap((req, res) => {
      const schema = z.object({
        sanctionId: z.string().uuid(),
        statement: z.string().min(10).max(2000),
      });
      const body = schema.parse(req.body);
      const sanction = store.sanctions.get(body.sanctionId);
      if (!sanction || sanction.userId !== req.auth!.sub) {
        throw new DomainError(404, 'Sanction not found');
      }
      const id = crypto.randomUUID();
      const appeal = {
        id,
        userId: req.auth!.sub,
        sanctionId: body.sanctionId,
        statement: body.statement,
        status: 'submitted' as const,
        reviewerNotes: null,
        createdAt: new Date().toISOString(),
      };
      store.appeals.set(id, appeal);
      res.status(201).json(appeal);
    }),
  );

  app.get(
    '/api/v1/fair-play/appeals/me',
    requireAuth,
    asyncWrap((req, res) => {
      const mine = [...store.appeals.values()].filter((a) => a.userId === req.auth!.sub);
      res.json({ appeals: mine });
    }),
  );

  // ---- Countries & Human/AI Profiles ----
  app.get('/api/v1/countries', (_req, res) => {
    res.json({ countries: SUPPORTED_COUNTRIES });
  });

  app.put(
    '/api/v1/profiles/me',
    requireAuth,
    asyncWrap(async (req, res) => {
      const schema = z.object({
        username: z.string().min(3).max(24).optional(),
        displayName: z.string().min(2).max(32).optional(),
        firstName: z.string().max(40).optional(),
        lastName: z.string().max(40).optional(),
        location: z.string().max(80).optional(),
        countryCode: z.string().length(2).refine(isValidCountryCode, 'Unsupported country code').optional(),
        favoriteOpening: z.string().max(80).optional(),
        preferredTheme: z.string().max(48).optional(),
        bio: z.string().max(240).optional(),
        privacySettings: z
          .object({
            showCountry: z.boolean().optional(),
            showRecentGames: z.boolean().optional(),
            allowChallenges: z.boolean().optional(),
            showOnlineStatus: z.boolean().optional(),
            allowFriendRequests: z.boolean().optional(),
            friendsListVisibility: z.enum(['everyone', 'friends', 'nobody']).optional(),
            gameChatScope: z.enum(['everyone', 'friends', 'nobody']).optional(),
          })
          .optional(),
      });
      const patch = schema.parse(req.body ?? {});
      const user = store.updateUserProfile(req.auth!.sub, patch);
      await deps.ensurePersisted?.();
      res.json({ user });
    }),
  );

  app.get(
    '/api/v1/profiles/:userId',
    asyncWrap((req, res) => {
      const viewerId = optionalViewerId(req);
      store.assertNoPendingOnlineSettlement(String(req.params.userId));
      res.json(store.getPublicHumanProfile(String(req.params.userId), viewerId));
    }),
  );

  app.get(
    '/api/v1/profiles/me/preferences',
    requireAuth,
    asyncWrap((req, res) => {
      const profile = store.profiles.get(req.auth!.sub);
      if (!profile) throw new DomainError(404, 'Profile not found');
      res.json({
        preferences: profile.preferences ?? {},
        preferredTheme: profile.preferredTheme ?? 'obsidian_emerald',
      });
    }),
  );

  app.put(
    '/api/v1/profiles/me/preferences',
    requireAuth,
    asyncWrap(async (req, res) => {
      const prefsSchema = z.object({
        appTheme: z
          .enum(['obsidian_emerald', 'classic_olive', 'midnight_blue', 'royal_gold', 'graphite', 'ivory_light'])
          .optional(),
        boardTheme: z.string().min(1).max(48).optional(),
        pieceSet: z.string().min(1).max(48).optional(),
        opponentPieceSet: z.string().min(1).max(48).optional(),
        soundPack: z.string().min(1).max(48).optional(),
        showCoordinates: z.boolean().optional(),
        showLegalHighlights: z.boolean().optional(),
        animateMoves: z.boolean().optional(),
        animationSpeed: z.number().min(0.5).max(2.0).optional(),
        interactionMode: z.enum(['both', 'tap', 'drag']).optional(),
        enablePremoves: z.boolean().optional(),
        premoveLimit: z.union([z.literal(1),z.literal(5)]).optional(),
        vibration: z.boolean().optional(),
        autoQueen: z.boolean().optional(),
        showPlayerRatings: z.boolean().optional(),
        showRelicBadges: z.boolean().optional(),
        notifyChallenges: z.boolean().optional(),
        notifyFriendRequests: z.boolean().optional(),
        notifyGameOver: z.boolean().optional(),
        notifyLowTime: z.boolean().optional(),
        directMessagesScope: z.enum(['everyone', 'friends', 'nobody']).optional(),
        gameChatScope: z.enum(['everyone', 'friends', 'nobody']).optional(),
        reviewAutoStart: z.boolean().optional(),
        reviewShowEvalBar: z.boolean().optional(),
        reviewShowBestArrow: z.boolean().optional(),
        highContrast: z.boolean().optional(),
        reducedMotion: z.boolean().optional(),
      });
      const patch = prefsSchema.parse(req.body ?? {});
      const out = store.updateUserPreferences(req.auth!.sub, patch);
      await deps.ensurePersisted?.();
      res.json(out);
    }),
  );

  app.get(
    '/api/v1/profiles/:userId/rating-history',
    asyncWrap((req, res) => {
      store.assertNoPendingOnlineSettlement(String(req.params.userId));
      res.setHeader('Cache-Control', 'private, no-store');
      res.json(store.getRatingHistoryForUser(String(req.params.userId), optionalViewerId(req)));
    }),
  );

  app.get(
    '/api/v1/profiles/:userId/friends',
    asyncWrap((req, res) => {
      const targetId = String(req.params.userId);
      if (!store.users.has(targetId)) throw new DomainError(404, 'User not found');
      const viewerId = optionalViewerId(req);
      const targetProf = store.profiles.get(targetId);
      const vis = targetProf?.privacySettings?.friendsListVisibility ?? 'everyone';
      const isSelf = viewerId === targetId;
      const isFriend = Boolean(viewerId && store.friendships.get(targetId)?.has(viewerId));
      if (!isSelf && (vis === 'nobody' || (vis === 'friends' && !isFriend))) {
        return res.json({ friends: [], total: 0, private: true });
      }
      const ids = store.friendships.get(targetId) ?? new Set<string>();
      const friends = [...ids]
        .map((id) => {
          const u = store.users.get(id);
          const p = store.profiles.get(id);
          if (!u || !p || u.status === 'deleted') return null;
          const av = p.avatarVersion ?? 0;
          const presence = store.getPresence(u.id, viewerId);
          return {
            id: u.id,
            username: u.username,
            displayName: p.displayName,
            countryCode: p.privacySettings?.showCountry === false ? 'UN' : (p.countryCode ?? 'UN'),
            avatarVersion: av,
            avatarUrl: av > 0 ? `/api/v1/profiles/${u.id}/avatar?size=thumb&v=${av}` : null,
            rating: Math.round(store.getCategoryRating(u.id, 'rapid').rating),
            online: presence.online,
            presenceStatus: presence.status,
            lastSeenAt: presence.lastSeenAt,
          };
        })
        .filter((f): f is NonNullable<typeof f> => Boolean(f))
        .slice(0, 50);
      res.json({ friends, total: ids.size });
    }),
  );

  app.get(
    '/api/v1/profiles/:userId/matches',
    requireAuth,
    asyncWrap((req, res) => {
      const targetId = String(req.params.userId);
      const profile = store.getPublicHumanProfile(targetId, req.auth!.sub);
      if (!profile.canViewRecentGames) {
        throw new DomainError(403, 'This player keeps recent games private');
      }
      const page = Number(req.query.page ?? 1) || 1;
      const limit = Number(req.query.limit ?? 20) || 20;
      const oppRaw = String(req.query.opponentType ?? '').toLowerCase();
      const opponentType = oppRaw === 'human' || oppRaw === 'ai' ? oppRaw : undefined;
      const timeCategory = typeof req.query.timeCategory === 'string' && req.query.timeCategory !== 'all'
        ? req.query.timeCategory
        : undefined;
      const ratedRaw = String(req.query.rated ?? '').toLowerCase();
      const rated = ratedRaw === 'true' ? true : ratedRaw === 'false' ? false : undefined;
      const resRaw = String(req.query.result ?? '').toLowerCase();
      const result = resRaw === 'win' || resRaw === 'loss' || resRaw === 'draw' ? resRaw : undefined;
      res.json(
        store.getPaginatedMatchesForUser(targetId, page, limit, {
          opponentType,
          timeCategory,
          rated,
          result,
          historyOnly: req.query.historyOnly === 'true',
        }, req.auth!.sub),
      );
    }),
  );

  // ---- Persistent AI Opponent Population & Legacy Unrated AI Replays ----
  app.get(
    '/api/v1/ai/opponents',
    asyncWrap((req, res) => {
      const search = typeof req.query.q === 'string' ? req.query.q : undefined;
      const catRaw = typeof req.query.timeCategory === 'string' ? req.query.timeCategory : 'blitz';
      const timeCategory: TimeCategory = ['bullet', 'blitz', 'rapid', 'classical'].includes(catRaw)
        ? (catRaw as TimeCategory)
        : 'blitz';
      const scope: 'all' | 'pilot' = String(req.query.scope ?? 'all').toLowerCase() === 'pilot' ? 'pilot' : 'all';
      const sort = req.query.sort === 'rating_asc' ? 'rating_asc' : 'rating_desc';
      const page = Number(req.query.page ?? 1) || 1;
      const limit = Number(req.query.limit ?? 50) || 50;
      res.json({
        pilotHandles: PILOT_AI_HANDLES,
        ...store.listAiOpponents({ search, timeCategory, scope, sort, page, limit }),
      });
    }),
  );

  app.get(
    '/api/v1/ai/opponents/:aiId',
    asyncWrap((req, res) => {
      res.json(store.getAiOpponentProfile(String(req.params.aiId)));
    }),
  );

  app.post(
    '/api/v1/ai/matches/complete',
    requireAuth,
    asyncWrap(async (req, res) => {
      const schema = z.object({
        aiIdentityId: z.string().uuid(),
        matchClassification: z.enum(['HUMAN_VS_AI_FALLBACK', 'HUMAN_VS_AI_PRACTICE']).default('HUMAN_VS_AI_FALLBACK'),
        timeCategory: z.enum(['bullet', 'blitz', 'rapid', 'classical', 'untimed']),
        timeControlLabel: z.string().min(1).max(16),
        initialSeconds: z.number().int().min(0).max(7200),
        incrementSeconds: z.number().int().min(0).max(120),
        playerColor: z.enum(['white', 'black']),
        uciMoves: z.array(z.string().min(4).max(5)).max(600),
        terminationReason: z.string().min(1).max(64),
        declaredResult: z.enum(['win', 'loss', 'draw']),
        idempotencyKey: z.string().min(8).max(128),
        openingName: z.string().max(120).nullable().optional(),
        ecoCode: z.string().max(12).nullable().optional(),
        durationSeconds: z.number().int().min(0).max(86400).nullable().optional(),
        initialFen: z.string().optional(),
      }).refine(body => body.timeCategory === 'untimed'
        ? body.matchClassification === 'HUMAN_VS_AI_PRACTICE' && body.initialSeconds === 0 && body.incrementSeconds === 0
        : body.initialSeconds >= 30, { message: 'Untimed games must be practice with zero clock and increment.' });
      const body = schema.parse(req.body);
      // Legacy offline replay is archival/practice only. Ranked AI results
      // are created by the authenticated server matchmaking/clock protocol.
      const result = store.completeAiFallbackMatch(req.auth!.sub, body);
      await deps.ensurePersisted?.();
      res.status(201).json({ ...result, match: result.match ? store.projectMatchCountryPrivacy(result.match) : null });
    }),
  );

  // ---- Permanent Depth-Aware Game Reviews, Jobs & Future Ad Policy (Ads OFF!) ----
  app.get('/api/v1/reviews/policy', (_req, res) => {
    res.json(DEFAULT_REVIEW_ACCESS_POLICY);
  });

  app.get(
    '/api/v1/reviews/jobs/pending',
    requireAuth,
    asyncWrap((req, res) => {
      const limit = Number(req.query.limit ?? 10) || 10;
      const analysisLevel = z.enum(['normal', 'full']).optional().parse(req.query.analysisLevel);
      // Idle workers can skip their own newly failed or already-seen jobs
      // before the page is sliced. Bound the query even for older clients.
      const skip = z.string().max(7000).optional().parse(req.query.exclude);
      const excludedIds = new Set((skip ?? '').split(',').filter(id => id.length > 0 && id.length <= 64).slice(0, 100));
      const jobs = store.getPendingAnalysisJobsForUser(req.auth!.sub, Math.max(1,Math.min(100,Math.trunc(limit))), req.query.formulaVersion===ACCURACY_V4, analysisLevel, excludedIds).map((job) => {
        const m = store.matches.get(job.matchId);
        return {
          ...job,
          match: m
            ? {
                id: m.id,
                initialFen: m.initialFen,
                pgn: store.getDisplayPgn(m),
                uciMoves: m.moves.map((mv) => mv.uci),
                sanMoves: m.moves.map((mv) => mv.san),
                timeControlLabel: m.timeControlLabel,
                status: m.status,
              }
            : null,
        };
      });
      res.json({ jobs });
    }),
  );

  app.post(
    '/api/v1/reviews/jobs/:jobId/claim',
    requireAuth,
    asyncWrap((req, res) => {
      const schema = z.object({
        workerIdentity: z.string().min(2).max(64).default('on_device_worker'),
        leaseMs: z.number().int().min(15000).max(600000).optional(),
      });
      const body = schema.parse(req.body ?? {});
      const job = store.claimAnalysisJob(String(req.params.jobId), req.auth!.sub, body.workerIdentity, body.leaseMs);
      res.json({ job, serverTimestampMs: Date.now() });
    }),
  );

  app.post(
    '/api/v1/reviews/jobs/:jobId/fail',
    requireAuth,
    asyncWrap((req, res) => {
      const schema = z.object({
        reason: z.string().min(1).max(300).default('Interrupted'),
        workerIdentity: z.string().min(2).max(64).optional(),
        cancelled: z.boolean().optional(),
      });
      const body = schema.parse(req.body ?? {});
      const job = store.failAnalysisJob(String(req.params.jobId), req.auth!.sub, body.reason, body.workerIdentity, body.cancelled);
      res.json({ job });
    }),
  );

  app.get(
    '/api/v1/matches/:matchId/review',
    requireAuth,
    asyncWrap((req, res) => {
      const matchId = String(req.params.matchId);
      const match = store.matches.get(matchId);
      if (!match) throw new DomainError(404, 'Match not found');
      if (store.pendingOnlineSettlements.has(match.id)) throw new DomainError(409, 'Match result is still being saved', 'MATCH_SETTLING');
      if (match.status !== 'completed' || store.getActiveCompetitiveMatchForUser(req.auth!.sub)) {
        throw new DomainError(409, 'Game Review is strictly unavailable while a match is active.', 'MATCH_ACTIVE');
      }
      const isParticipant = match.whiteUserId === req.auth!.sub || match.blackUserId === req.auth!.sub;
      if (!isParticipant && (deps.admin || (req.auth!.role !== 'moderator' && req.auth!.role !== 'admin'))) {
        throw new DomainError(403, 'Not authorized to access this match review');
      }
      const policy = evaluateReviewAccessPolicy({
        level: 'full',
        alreadyEntitled: true,
      });
      res.json({
        policy,
        ...store.getReviewsForMatch(matchId, req.auth!.sub),
      });
    }),
  );

  app.post(
    '/api/v1/matches/:matchId/review/shared',
    requireAuth, sharedReviewLimiter,
    asyncWrap((req, res) => {
      assertFeature(store, 'review');
      const match=store.matches.get(String(req.params.matchId));
      if(!match)throw new DomainError(404,'Match not found');
      const userId=req.auth!.sub;
      if(match.whiteUserId!==userId&&match.blackUserId!==userId)throw new DomainError(403,'Not a match participant');
      if(store.pendingOnlineSettlements.has(match.id))throw new DomainError(409,'Match result is still being saved','MATCH_SETTLING');
      if(match.status!=='completed')throw new DomainError(409,'Review unavailable during active game','MATCH_ACTIVE');
      if(store.getActiveCompetitiveMatchForUser(userId))throw new DomainError(409,'Review unavailable while playing','MATCH_ACTIVE');
      const {analysisLevel}=z.object({analysisLevel:z.enum(['normal','full']).default('normal')}).strict().parse(req.body??{});
      const result=sharedReviews.request(match,userId,analysisLevel);
      res.status(result.status==='ready'?200:result.status==='unavailable'?503:202).json(result);
    }),
  );

  app.post(
    '/api/v1/matches/:matchId/review/jobs',
    requireAuth,
    asyncWrap((req, res) => {
      const schema = z.object({ analysisLevel: z.enum(['normal', 'full']).default('full') });
      const { analysisLevel } = schema.parse(req.body ?? {});
      const matchId = String(req.params.matchId);
      const match = store.matches.get(matchId);
      if (!match) throw new DomainError(404, 'Match not found');
      if (match.status !== 'completed') {
        throw new DomainError(409, 'Analysis jobs can only be created for completed matches.', 'MATCH_ACTIVE');
      }
      const isParticipant = match.whiteUserId === req.auth!.sub || match.blackUserId === req.auth!.sub;
      if (!isParticipant && (deps.admin || (req.auth!.role !== 'moderator' && req.auth!.role !== 'admin'))) {
        throw new DomainError(403, 'Not authorized to schedule review for this match');
      }
      const access = evaluateReviewAccessPolicy({
        level: analysisLevel,
        alreadyEntitled: store.reviewEntitlements.has(`${req.auth!.sub}:${matchId}:${analysisLevel}`),
      });
      if (!access.allowed) {
        return res.status(402).json({ error: access.reason, access });
      }
      const job = store.ensureAnalysisJob(match, analysisLevel, analysisLevel === 'full' ? 2 : 3, req.auth!.sub);
      return res.status(201).json({ job, access });
    }),
  );

  app.post(
    '/api/v1/matches/:matchId/review/submit',
    requireAuth,
    asyncWrap((req, res) => {
      const matchId = String(req.params.matchId);
      const match = store.matches.get(matchId);
      if (!match) throw new DomainError(404, 'Match not found');
      if (match.status !== 'completed') {
        throw new DomainError(409, 'Reviews cannot be submitted for active matches.', 'MATCH_ACTIVE');
      }
      const isParticipant = match.whiteUserId === req.auth!.sub || match.blackUserId === req.auth!.sub;
      const isStaff = !deps.admin && (req.auth!.role === 'moderator' || req.auth!.role === 'admin');
      if (!isParticipant && !isStaff) {
        throw new DomainError(403, 'Not authorized to submit review for this match');
      }
      const body = submitReviewSchema.parse(req.body);
      const saved = store.saveGameReview(matchId, req.auth!.sub, {
        ...body,
        nnueNetworkId: body.nnueNetworkId ?? null,
        requestedTargetDepth: body.requestedTargetDepth ?? null,
        actualMinDepth: body.actualMinDepth ?? null,
        actualMaxDepth: body.actualMaxDepth ?? null,
        actualAvgDepth: body.actualAvgDepth ?? null,
        actualMedianDepth: body.actualMedianDepth ?? null,
        totalNodes: body.totalNodes ?? null,
        totalDurationMs: body.totalDurationMs ?? null,
        threads: body.threads ?? null,
        hashMb: body.hashMb ?? null,
        multipv: body.multipv ?? null,
        whiteAccuracy: body.whiteAccuracy ?? null,
        blackAccuracy: body.blackAccuracy ?? null,
        whitePerformanceEstimate: body.whitePerformanceEstimate ?? null,
        blackPerformanceEstimate: body.blackPerformanceEstimate ?? null,
        openingName: body.openingName ?? null,
        ecoCode: body.ecoCode ?? null,
        provenance: 'on_device',
        // All HTTP submissions, including staff, are unverified. Only the independent server engine can verify.
        verificationStatus: 'unverified',
        completionStatus: 'completed',
      });
      res.status(saved.accepted ? 201 : 200).json(saved);
    }),
  );

  // ---- Versioned Legal Documents, User Acceptances & Account Deletion ----
  app.get('/api/v1/legal/documents', (_req, res) => {
    const catalog = loadLegalCatalog();
    res.json({
      documentsVersion: catalog.documentsVersion,
      language: catalog.language,
      pendingOwnerConfirmations: catalog.pendingOwnerConfirmations,
      documents: catalog.documents,
    });
  });

  app.get('/api/v1/legal/documents/:docType', (req, res) => {
    const catalog = loadLegalCatalog();
    const doc = catalog.documents.find((d) => d.docType === String(req.params.docType));
    if (!doc) throw new DomainError(404, 'Legal document not found');
    res.json(doc);
  });

  app.get(
    '/api/v1/legal/status',
    requireAuth,
    asyncWrap((req, res) => {
      res.json(store.getLegalStatusForUser(req.auth!.sub));
    }),
  );

  app.post(
    '/api/v1/legal/acceptances',
    requireAuth,
    asyncWrap((req, res) => {
      const schema = z.object({
        docType: z.string().min(2).max(64),
        version: z.string().min(1).max(32),
        contentHash: z.string().length(64),
        clientPlatform: z.enum(['android', 'web', 'api']).default('api'),
        appVersion: z.string().max(32).optional().nullable(),
      });
      const body = schema.parse(req.body);
      const record = store.recordLegalAcceptance(req.auth!.sub, body);
      res.status(201).json({ acceptance: record });
    }),
  );

  const avatarStore: AvatarStorageProvider = deps.avatarStorage ?? new MemoryAvatarStorage();
  const avatarLocks = new Set<string>();
  const withAvatarLock = async <T>(userId: string, work: () => Promise<T>): Promise<T> => {
    if (avatarLocks.has(userId)) throw new DomainError(409, 'Another photo change is in progress. Please retry.', 'AVATAR_BUSY');
    avatarLocks.add(userId);
    try { return await work(); } finally { avatarLocks.delete(userId); }
  };
  const avatarUploadLimiter = createExpressRateLimiter({
    name: 'avatar_upload',
    maxRequests: 8,
    windowMs: 10 * 60_000,
    redis: deps.redis,
    keyFn: (req) => (req as AuthedRequest).auth?.sub ?? ipKey(req),
  });

  app.put(
    '/api/v1/profiles/me/avatar',
    requireAuth,
    avatarUploadLimiter,
    express.raw({ type: ['image/*', 'application/octet-stream'], limit: AVATAR_MAX_INPUT_BYTES }),
    asyncWrap(async (req, res) => {
      const userId = req.auth!.sub;
      const profile = store.profiles.get(userId);
      if (!profile) throw new DomainError(404, 'Profile not found');
      const rawBuf = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
      const response = await withAvatarLock(userId, async () => {
        // A delete followed by upload must not reuse the old immutable image URL.
        // Versions are opaque positive int32 cache tokens, not counters.
        let nextVersion: number;
        do { nextVersion = crypto.randomInt(1_000_000, 2_147_483_647); } while (nextVersion === profile.avatarVersion);
        const processed = await processAvatarUpload(rawBuf, userId, nextVersion);
        if (!authenticateHeader(req.headers.authorization).payload) throw new DomainError(401, 'Session changed');
        await deps.ensurePersisted?.(); // guarantee the user/profile FK exists
        if (!authenticateHeader(req.headers.authorization).payload) throw new DomainError(401, 'Session changed');
        await avatarStore.put(processed);
        profile.avatarVersion = nextVersion;
        await deps.ensurePersisted?.(); // acknowledge only after durable snapshot reflects the photo
        return {
          avatarVersion: nextVersion,
          mimeType: processed.mimeType,
          width: processed.width,
          height: processed.height,
          masterSizeBytes: processed.masterSizeBytes,
          thumbSizeBytes: processed.thumbSizeBytes,
        };
      });
      res.json(response);
    }),
  );

  app.delete(
    '/api/v1/profiles/me/avatar',
    requireAuth,
    asyncWrap(async (req, res) => {
      const userId = req.auth!.sub;
      const profile = store.profiles.get(userId);
      await withAvatarLock(userId, async () => {
        await avatarStore.delete(userId);
        if (profile) profile.avatarVersion = 0;
        await deps.ensurePersisted?.();
      });
      res.json({ removed: true, avatarVersion: 0 });
    }),
  );

  app.get(
    '/api/v1/profiles/:userId/avatar',
    asyncWrap(async (req, res) => {
      const userId = String(req.params.userId ?? '');
      const user = store.users.get(userId);
      if (!user || user.status === 'deleted') return res.setHeader('Cache-Control', 'no-store').status(404).end();
      const avatar = await avatarStore.get(userId);
      if (!avatar) return res.setHeader('Cache-Control', 'no-store').status(404).end();
      const wantThumb = req.query.size === 'thumb';
      const bytes = wantThumb ? avatar.thumbBytes : avatar.masterBytes;
      res.setHeader('Content-Type', avatar.mimeType);
      res.setHeader('Cross-Origin-Resource-Policy', 'cross-origin');
      res.setHeader('X-Content-Type-Options', 'nosniff');
      // A versioned link can outlive removal/replacement. Never cache a stale photo for a year.
      res.setHeader('Cache-Control', 'public, max-age=300, must-revalidate');
      return res.send(bytes);
    }),
  );

  const handleAccountDelete = asyncWrap(async (req, res) => {
    const schema = z.object({
      password: z.string().max(MAX_PASSWORD_LENGTH).optional(),
      confirmText: z.string().max(16),
      reason: z.string().max(300).optional().nullable(),
    });
    const body = schema.parse(req.body ?? {});
    const user = store.users.get(req.auth!.sub);
    if (!user) throw new DomainError(404, 'User not found');
    assertNotOwner(store,user.id);
    if (body.confirmText !== 'DELETE') {
      throw new DomainError(400, 'Please type DELETE to confirm account deletion', 'CONFIRM_REQUIRED');
    }
    const credentialHash = user.passwordHash;
    const credentialVersion = user.tokenVersion ?? 1;
    if (!user.isGuest && credentialHash) {
      const ok = body.password ? await verifyPasswordAsync(body.password, credentialHash) : false;
      if (!ok) {
        throw new DomainError(401, 'Current password is required to delete this account', 'INVALID_PASSWORD');
      }
    }
    const receipt = await withAvatarLock(user.id, async () => {
      if (store.users.get(user.id) !== user || user.passwordHash !== credentialHash ||
          (user.tokenVersion ?? 1) !== credentialVersion || !authenticateHeader(req.headers.authorization).payload) {
        throw new DomainError(401, 'Session or password changed. Sign in again.', 'INVALID_CREDENTIALS');
      }
      // Commit the credential-checked account transition synchronously before
      // awaiting storage. Upload and deletion share this lock, so no later upload
      // can resurrect an avatar; passwords cannot rotate between authorization and mutation.
      const receipt = store.deleteAndAnonymizeAccount(user.id, body, { skipSyncPasswordVerify: true });
      try { await avatarStore.delete(user.id); }
      finally { await deps.ensurePersisted?.(); }
      return receipt;
    });
    res.json({ deleted: true, receipt });
  });
  app.delete('/api/v1/account', requireAuth, handleAccountDelete);
  app.post('/api/v1/account/delete', requireAuth, handleAccountDelete);

  app.get(
    '/api/v1/admin/storage-stats',
    requireAuth,
    requireModerator,
    asyncWrap(async (_req, res) => {
      const dbStats = deps.getStorageStats ? await deps.getStorageStats() : null;
      res.json({
        memory: process.memoryUsage(),
        counts: {
          users: store.users.size,
          aiIdentities: store.aiIdentities.size,
          matches: store.matches.size,
          gameReviews: store.gameReviews.size,
          analysisJobs: store.analysisJobs.size,
        },
        postgres: dbStats,
      });
    }),
  );

  // Error handler
  app.use((err: unknown, _req: Request, res: Response, _next: NextFunction) => {
    if (err instanceof DomainError) {
      return res.status(err.statusCode).json({ error: err.message, code: err.code });
    }
    if (err instanceof z.ZodError) {
      return res.status(400).json({ error: 'Invalid request payload', issues: err.issues });
    }
    if (err instanceof Error && err.message === 'AUTH_BUSY') {
      return res.status(503).json({ error: 'Authentication service is busy. Please retry shortly.' });
    }
    console.error('[API Error]', err instanceof Error ? err.message : 'unknown');
    return res.status(500).json({ error: 'Internal server error' });
  });

  return app;
}
