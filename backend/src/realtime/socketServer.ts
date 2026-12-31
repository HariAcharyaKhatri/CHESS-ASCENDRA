import type { ShutdownDrain } from '../runtime/shutdownDrain.js';
import { adminPairConflict, assertFeature, assertPlayerAllowed, fallbackWaitSeconds, featureEnabled, playerRestricted } from '../admin/playerAccess.js';
import type { Server as HttpServer } from 'node:http';
import { Server, type Socket } from 'socket.io';
import { z } from 'zod';
import { verifyAccessToken } from '../auth/authService.js';
import type { AppConfig, TimeCategory } from '../config/index.js';
import type { RedisCoordinator } from '../database/redisCoordinator.js';
import { selectClosestAiOpponent, type AiIdentityRecord } from '../modules/ai/aiPopulation.js';
import { BotEnginePool } from '../modules/chess/botEnginePool.js';
import { BoundedRateLimiter, SocketEventLimiter } from '../security/rateLimiter.js';
import { DomainError, type AscendraStore } from '../store/inMemoryStore.js';
import type { MatchRecord } from '../store/types.js';
import { terminalPreview, persistOnlineSettlement } from '../modules/chess/terminalPreview.js';
import { canonicalTimeControlLabel, legacyTimeCategory } from '../modules/ratings/categoryRatings.js';

export const AI_FALLBACK_SECONDS: Record<TimeCategory, number> = {
  bullet: 5,
  blitz: 10,
  rapid: 15,
  classical: 30,
};

interface QueueTicket {
  userId: string;
  socketId: string;
  mode: 'ranked' | 'casual';
  timeCategory: TimeCategory;
  timeControlLabel: string;
  initialSeconds: number;
  incrementSeconds: number;
  rating: number;
  humanOnly: boolean;
  serverAi: boolean;
  fallbackEmitted: boolean;
  offer?: ReturnType<typeof makeAiOffer>;
  joinedAt: number;
}

export interface SocketServerDeps {
  redis?: RedisCoordinator;
  onPersist?: (immediate?: boolean, moveOnly?: boolean) => void;
  ensurePersisted?: () => Promise<void>;
  botEnginePool?: Pick<BotEnginePool, 'selectMove'>;
  shutdownSignal?: AbortSignal;
  drain?: ShutdownDrain;
}

type AckFn = (response: Record<string, unknown>) => void;

const emptySchema = z.unknown().optional();

const presenceQuerySchema = z
  .array(z.string().min(1).max(64))
  .max(100);

const matchmakingJoinSchema = z.object({
  mode: z.enum(['ranked', 'casual']),
  timeCategory: z.enum(['bullet', 'blitz', 'rapid', 'classical']).optional(),
  timeControlLabel: z.string().min(1).max(24).optional(),
  initialSeconds: z.number().int().min(30).max(7200),
  incrementSeconds: z.number().int().min(0).max(120).default(0),
  humanOnly: z.boolean().optional(),
  serverAi: z.boolean().default(false),
});

const acceptAiSchema = z.object({
  offerId: z.string().uuid(),
  aiIdentityId: z.string().uuid(),
});

function makeAiOffer(ticket: QueueTicket, ai: AiIdentityRecord, waitSec: number) {
  return {
    offerId: crypto.randomUUID(),
    // Clients predating the authoritative protocol can still play their
    // old local fallback as practice, but are never offered rated replay.
    mode: ticket.serverAi ? ticket.mode : 'casual',
    serverAi: ticket.serverAi,
    waitSeconds: Math.round(waitSec),
    searchRange: Math.round(150 + waitSec * 15),
    isAi: true,
    color: Math.random() < 0.5 ? 'white' : 'black',
    timeCategory: ticket.timeCategory,
    timeControlLabel: ticket.timeControlLabel,
    initialSeconds: ticket.initialSeconds,
    incrementSeconds: ticket.incrementSeconds,
    aiOpponent: {
      id: ai.id,
      displayName: ai.displayName,
      countryCode: ai.countryCode,
      countryFlag: ai.countryFlag,
      personality: ai.personality,
      calibratedStrengthElo: ai.calibratedStrengthElo,
      rating: ai.calibratedStrengthElo,
      engineConfig: ai.engineConfig,
      isAi: true,
    },
  };
}

const matchIdSchema = z.object({
  matchId: z.string().uuid(),
  revision: z.number().int().nonnegative().optional(),
});

const matchMoveSchema = z.object({
  matchId: z.string().uuid(),
  expectedPly: z.number().int().nonnegative().max(1000000).optional(),
  uci: z
    .string()
    .trim()
    .regex(/^[a-h][1-8][a-h][1-8][qrbn]?$/i, 'Invalid UCI move format'),
});

const MAX_RANKED_AI_RATING_DIFF = 350;

const isAuthoritativeAi = (m: MatchRecord): boolean =>
  Boolean(m.aiIdentityId && m.verificationLevel === 'server_authoritative' &&
    (m.mode === 'ranked_online' || m.mode === 'casual_online'));

const aiToMove = (m: MatchRecord): boolean =>
  isAuthoritativeAi(m) && m.status === 'active' &&
  ((m.currentFen.split(' ')[1] === 'w' && !m.whiteUserId) ||
   (m.currentFen.split(' ')[1] === 'b' && !m.blackUserId));

/** Intentional think time is bounded by the clock, not added to engine runtime. */
export function onlineAiThinkDelayMs(initialSeconds: number, remainingMs: number, ply: number, roll = Math.random()): number {
  if (ply === 0 || remainingMs <= 5000) return 0;
  const range = initialSeconds <= 120 ? [180, 650] : initialSeconds <= 300 ? [350, 1500] : initialSeconds <= 900 ? [650, 3000] : [1000, 5000];
  const target = range[0] + (range[1] - range[0]) * Math.max(0, Math.min(1, roll));
  return Math.floor(Math.max(0, Math.min(target, remainingMs * 0.08, remainingMs - 4500)));
}

function waitOrAbort(ms: number, signal: AbortSignal): Promise<void> {
  if (ms <= 0 || signal.aborted) return Promise.resolve();
  return new Promise(resolve => {
    const done = () => { clearTimeout(timer); signal.removeEventListener('abort', done); resolve(); };
    const timer = setTimeout(done, ms);
    signal.addEventListener('abort', done, { once: true });
  });
}
const MAX_SOCKET_BUFFER_BYTES = 64 * 1024; // 64 KB cap for chess JSON events

export function attachSocketServer(
  httpServer: HttpServer,
  store: AscendraStore,
  config: AppConfig,
  deps: SocketServerDeps = {},
) {
  const isProd = config.nodeEnv === 'production';
  const allowedOrigins = new Set<string>([
    'https://hariacharyakhatri.github.io',
    'http://localhost:5173',
    'http://localhost:4173',
    'http://127.0.0.1:5173',
    ...(config.corsOrigin && config.corsOrigin !== '*'
      ? config.corsOrigin.split(',').map((o) => o.trim()).filter(Boolean)
      : []),
  ]);

  const io = new Server(httpServer, {
    maxHttpBufferSize: MAX_SOCKET_BUFFER_BYTES,
    cors: {
      origin: (origin, cb) => {
        if (!origin) return cb(null, true); // Native Android / CLI clients omit Origin
        if (allowedOrigins.has(origin)) return cb(null, true);
        if (!isProd && (origin.startsWith('http://localhost:') || origin.startsWith('http://127.0.0.1:'))) {
          return cb(null, true);
        }
        return cb(null, false);
      },
    },
    perMessageDeflate: false, // saves CPU & ~15KB RAM/socket on Render Free for tiny UCI messages
    pingInterval: 25_000,
    pingTimeout: 20_000,
  });

  const chatLimiter = new BoundedRateLimiter(6, 10_000);
  const eventLimiter = new SocketEventLimiter({
    maxPerSocket: 45,
    maxPerUser: 90,
    windowMs: 10_000,
    maxEntries: 10_000,
  });

  store.emitToUser = (targetUserId, event, payload) => {
    // The user room can contain a transport authenticated before password rotation.
    revokeInvalidSockets(targetUserId);
    io.to(`user:${targetUserId}`).emit(event, event === 'friend:challenge' && payload && typeof payload === 'object' ? {...payload,serverTimestampMs:Date.now()} : payload);
  };

  const queues = new Map<string, QueueTicket[]>();
  const userSockets = new Map<string, Set<string>>();
  function revokeInvalidSockets(userId?: string): void {
    const ids = userId ? [...(userSockets.get(userId) ?? [])] : [...io.sockets.sockets.keys()];
    for (const id of ids) {
      const socket = io.sockets.sockets.get(id);
      if (!socket || requireActiveUser(socket)) continue;
      socket.emit('auth:session_revoked', {reason:'Account security update'});
      socket.disconnect(true); // existing disconnect listener also removes queue tickets
    }
  }
  store.onCredentialVersionChanged = revokeInvalidSockets;
  const ownBotEngine = deps.botEnginePool ? null : new BotEnginePool({ forceInProcess: config.nodeEnv === 'test' });
  const botEngine = deps.botEnginePool ?? ownBotEngine!;
  const aiTurns = new Map<string, AbortController>();
  const pendingEnded = store.pendingOnlineSettlements;
  const ending = new Map<string, Promise<void>>();
  let closed = false;

  const emitAborted = (abortInfo: NonNullable<ReturnType<AscendraStore['abortOnlineMatch']>>) => {
    const payload = {
      matchId: abortInfo.matchId,
      status: 'aborted',
      outcome: 'aborted',
      terminationReason: abortInfo.reason,
      abortedByUserId: abortInfo.abortedByUserId,
      abortWarning: abortInfo.abortWarning,
      mode: abortInfo.mode,
      plyCount: abortInfo.plyCount,
      participants: abortInfo.participants,
    };
    io.to(`match:${abortInfo.matchId}`).emit('match:aborted', payload);
    if (abortInfo.whiteUserId) io.to(`user:${abortInfo.whiteUserId}`).emit('match:aborted', payload);
    if (abortInfo.blackUserId) io.to(`user:${abortInfo.blackUserId}`).emit('match:aborted', payload);
    deps.onPersist?.(true);
  };

  // Terminal rating changes must survive a durable flush before being
  // acknowledged to a client. A failed flush is retried in the sweep without
  // applying the rating again or publishing a false successful result.
  const persistTerminal = async (m: MatchRecord) => {
    deps.onPersist?.(true);
    await persistOnlineSettlement(store,m,deps.ensurePersisted);
  };
  const publishEnded = (m: MatchRecord, move?: ReturnType<AscendraStore['applyOnlineMove']>): Promise<void> => {
    const pending = ending.get(m.id);
    if (pending) return pending;
    const done = (async () => {
      try {
        // Render the terminal position immediately; final rewards remain fenced
        // behind the existing durable settlement. A union of rooms avoids
        // duplicate events for clients already joined to the match.
        if (!pendingEnded.has(m.id) && !closed) {
          const preview = terminalPreview(m);
          if (preview) {
            let recipients = io.to(`match:${m.id}`);
            if (m.whiteUserId) recipients = recipients.to(`user:${m.whiteUserId}`);
            if (m.blackUserId) recipients = recipients.to(`user:${m.blackUserId}`);
            recipients.emit('match:terminal_preview', preview);
          }
        }
        await persistTerminal(m);
        if (closed) return;
        const enriched = store.enrichMatchPayload(m);
        if (move) {
          io.to(`match:${m.id}`).emit('match:moved', { ...move, match: enriched, participants: enriched.participants });
        }
        io.to(`match:${m.id}`).emit('match:ended', enriched);
        pendingEnded.delete(m.id);
      } finally {
        ending.delete(m.id);
      }
    })();
    ending.set(m.id, done);
    deps.drain?.track(done);
    return done;
  };
  const publishEndedEventually = (m: MatchRecord) => {
    void publishEnded(m).catch(err => console.error('[Match] durable result pending:', err instanceof Error ? err.message : 'error'));
  };
  const applyMoveAndPublish = async (res: ReturnType<AscendraStore['applyOnlineMove']>) => {
    if ('aborted' in res && res.aborted && res.abortInfo) {
      emitAborted(res.abortInfo);
      return;
    }
    const m = res.match;
    if (m.status !== 'active') {
      // The final position is included in match:ended, even if a prior flush
      // failed. Avoid emitting a rated result before persistence.
      await publishEnded(m, res);
    } else {
      const enriched = store.enrichMatchPayload(m);
      io.to(`match:${m.id}`).emit('match:moved', { ...res, match: enriched, participants: enriched.participants });
      deps.onPersist?.(false, true);
    }
  };
  const scheduleAiTurn = (matchId: string) => {
    const original = store.matches.get(matchId);
    if (closed || !original || !aiToMove(original) || aiTurns.has(matchId)) return;
    const expectedPly = original.moves.length;
    const expectedFen = original.currentFen;
    const startedAt = original.lastMoveAtMs ?? Date.now();
    const remainingAtStart = expectedFen.split(' ')[1] === 'w' ? original.whiteTimeMs : original.blackTimeMs;
    const targetThinkMs = onlineAiThinkDelayMs(original.initialSeconds, remainingAtStart, expectedPly);
    const ai = original.aiIdentityId ? store.aiIdentities.get(original.aiIdentityId) : undefined;
    if (!ai?.active) {
      const aborted = store.abortOnlineMatch(matchId, 'ai_engine_unavailable', null);
      if (aborted) emitAborted(aborted);
      return;
    }
    const controller = new AbortController();
    aiTurns.set(matchId, controller);
    const stillSameTurn = () => {
      const current = store.matches.get(matchId);
      return current && aiToMove(current) && current.moves.length === expectedPly &&
        current.currentFen === expectedFen;
    };
    const aiTask = (async () => {
      try {
        // Keep the same server-authoritative position, strength, and clock.
        // A transient busy worker/timeout is not a reason to discard a game.
        for (let attempt = 0; attempt < 3; attempt++) {
          if (closed || controller.signal.aborted || !stillSameTurn()) return;
          try {
            const move = await botEngine.selectMove(expectedFen, ai.calibratedStrengthElo, undefined, controller.signal);
            if (closed || controller.signal.aborted || !stillSameTurn()) return;
            if (!move?.uci) throw new Error('AI engine returned no legal move');
            const elapsed = Math.max(0, Date.now() - startedAt);
            const remaining = remainingAtStart - elapsed;
            // The engine already consumed clock time. Wait only for the rest of
            // the target, never deliberately enter low time, including after restart.
            const pause = remaining <= 5000 ? 0 : Math.max(0, Math.min(targetThinkMs - elapsed, remaining - 5000));
            await waitOrAbort(pause, controller.signal);
            if (closed || controller.signal.aborted || !stillSameTurn()) return;
            const current = store.matches.get(matchId);
            if (current && settleExpiredMatch(current, Date.now())) return;
            const res = store.applyOnlineAiMove(matchId, expectedPly, move.uci.toLowerCase());
            await applyMoveAndPublish(res);
            return;
          } catch (err) {
            if (closed || controller.signal.aborted || !stillSameTurn()) return;
            console.warn('[AI move] attempt', attempt + 1, err instanceof Error ? err.message : 'error');
            if (attempt === 2) {
              // Persistent infrastructure failure remains unrated, never an
              // exploitable free win or a fabricated random bot move.
              const aborted = store.abortOnlineMatch(matchId, 'ai_engine_unavailable', null);
              if (aborted) emitAborted(aborted);
              return;
            }
            await waitOrAbort(250 * (attempt + 1), controller.signal);
          }
        }
      } finally {
        aiTurns.delete(matchId);
      }
    })();
    deps.drain?.track(aiTask);
    void aiTask.catch(err => console.error('[AI move] shutdown or processing failed:', err instanceof Error ? err.message : 'unknown'));
  };

  const graceSecondsFor = (m: MatchRecord) => store.onlineDisconnectGraceSeconds(m);
  const settleExpiredMatch = (m: MatchRecord, now: number): boolean => {
    const result = store.settleOnlineDeadline(m, now);
    if (!result) return false;
    if (result.abortInfo) emitAborted(result.abortInfo);
    else publishEndedEventually(result.match);
    return true;
  };
  const settleActionDeadline = async (m: MatchRecord, ack?: AckFn): Promise<boolean> => {
    if (!settleExpiredMatch(m, Date.now())) return false;
    if (m.status === 'completed' && pendingEnded.has(m.id)) await publishEnded(m);
    ack?.({ ok: true, status: store.matches.has(m.id) ? m.status : 'aborted' });
    return true;
  };
  // Single lightweight 1s tick handles clock timeouts, challenge expiry, readiness timeout,
  // disconnect grace expiry, and human-first AI fallback strictly in memory (ZERO Redis commands per tick!).
  const timeoutSweep = setInterval(() => {
    const now = Date.now();
    revokeInvalidSockets();
    store.expirePendingChallenges(now);

    for (const id of pendingEnded) {
      const m = store.matches.get(id);
      if (m && m.status === 'completed') publishEndedEventually(m);
      else pendingEnded.delete(id);
    }
    for (const [id, controller] of aiTurns) {
      const m = store.matches.get(id);
      if (!m || m.status !== 'active') controller.abort();
    }

    for (const m of [...store.matches.values()]) {
      if ((!m.whiteUserId || !m.blackUserId) && !isAuthoritativeAi(m)) continue;

      // Do not start the handshake timeout until a rematch is durably prepared.
      if (store.pendingOnlineCreations.has(m.id)) continue;
      // 15s readiness handshake timeout
      if (m.status === 'waiting_for_players' && m.readinessDeadlineMs && now >= m.readinessDeadlineMs) {
        const aborted = store.abortOnlineMatch(m.id, 'readiness_timeout', null);
        if (aborted) emitAborted(aborted);
        continue;
      }

      if (m.status !== 'active') continue;

      if (!settleExpiredMatch(m, now)) scheduleAiTurn(m.id);
    }
    for (const [key, list] of queues.entries()) {
      for (let i = list.length - 1; i >= 0; i--) {
        const ticket = list[i];
        const queuedSocket = io.sockets.sockets.get(ticket.socketId);
        if (!queuedSocket || requireActiveUser(queuedSocket) !== ticket.userId) {
          list.splice(i,1);
          if (!list.length) queues.delete(key);
          continue;
        }
        if (!featureEnabled(store,'matchmaking') || playerRestricted(store,ticket.userId,'account') ||
            (ticket.mode === 'ranked' && playerRestricted(store,ticket.userId,'ranked'))) {
          io.to(ticket.socketId).emit('error',{code:'FEATURE_UNAVAILABLE',message:'Matchmaking is temporarily unavailable.'});
          list.splice(i,1);
          if (!list.length) queues.delete(key);
          continue;
        }
        if (!featureEnabled(store,'ai') || ticket.humanOnly || ticket.fallbackEmitted) continue;
        const waitSec = (now - ticket.joinedAt) / 1000;
        const threshold = fallbackWaitSeconds(store,AI_FALLBACK_SECONDS[ticket.timeCategory] ?? 10);
        if (waitSec >= threshold) {
          // Explicit offer only: keep the human ticket available until a valid acceptance.
          if (!io.sockets.sockets.has(ticket.socketId) || store.users.get(ticket.userId)?.status !== 'active' ||
              store.hasPendingOnlineSettlement(ticket.userId) || store.getActiveCompetitiveMatchForUser(ticket.userId)) {
            list.splice(i, 1);
            if (list.length === 0) queues.delete(key);
            continue;
          }
          ticket.fallbackEmitted = true;

          const recentAiIds = new Set(
            [...store.matches.values()]
              .filter((m) => (m.whiteUserId === ticket.userId || m.blackUserId === ticket.userId) && m.aiIdentityId)
              .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
              .slice(0, 5)
              .map((m) => m.aiIdentityId as string),
          );
          const rating = store.getCategoryRating(ticket.userId, ticket.timeCategory).rating;
          const active = [...store.aiIdentities.values()].filter(a => a.active);
          const eligible = active.filter(a => !(ticket.serverAi && ticket.mode === 'ranked') ||
            Math.abs(a.calibratedStrengthElo - rating) <= MAX_RANKED_AI_RATING_DIFF);
          const candidates = eligible.filter(a => !recentAiIds.has(a.id));
          // An empty or out-of-rating roster leaves the player in the human
          // queue. In particular, a strong player cannot farm weak bots.
          const pool = candidates.length ? candidates :
            ticket.serverAi && ticket.mode === 'ranked' ? [] : eligible;
          if (!pool.length) continue;
          const ai = selectClosestAiOpponent(pool, rating, ticket.timeCategory);
          if (!ai) continue;
          ticket.offer = makeAiOffer(ticket, ai, waitSec);
          io.to(ticket.socketId).emit('matchmaking:fallback_ready', ticket.offer);
        }
      }
    }
  }, 1000);
  timeoutSweep.unref?.();
  const stopRealtime = () => {
    if (closed) return;
    closed = true;
    clearInterval(timeoutSweep);
    eventLimiter.close();
    chatLimiter.close();
    for (const controller of aiTurns.values()) controller.abort();
    aiTurns.clear();
    // If the pool belongs to the server, it will be closed by shutdown.
    // In-flight results must not abort a perfectly resumable match merely
    // because the process itself is shutting down.
    void ownBotEngine?.close();
  };
  httpServer.once('close', stopRealtime);
  deps.shutdownSignal?.addEventListener('abort', stopRealtime, { once: true });
  if (deps.shutdownSignal?.aborted) stopRealtime();

  io.use((socket, next) => {
    if (closed) return next(new Error('Server restarting. Please reconnect.'));
    const raw = socket.handshake.auth?.token;
    if (typeof raw !== 'string' || !raw.trim() || raw.length > 2048) {
      return next(new Error('Authentication token required'));
    }
    try {
      const payload = verifyAccessToken(raw, config.jwtSecret);
      const user = store.users.get(payload.sub);
      if (!user || user.status === 'deleted' || user.status === 'banned' || playerRestricted(store,user.id,'account')) {
        return next(new Error('Account unavailable or restricted'));
      }
      if ((payload.tv ?? 1) !== (user.tokenVersion ?? 1)) {
        return next(new Error('Session expired — please sign in again'));
      }
      socket.data.userId = payload.sub;
      socket.data.username = user.username;
      socket.data.tokenVersion = payload.tv ?? 1;
      return next();
    } catch {
      return next(new Error('Invalid authentication token'));
    }
  });

  function requireActiveUser(socket: Socket): string | null {
    const userId = socket.data?.userId;
    if (typeof userId !== 'string' || !userId) return null;
    const user = store.users.get(userId);
    if (!user || user.status === 'deleted' || user.status === 'banned' || playerRestricted(store,userId,'account')) return null;
    if ((socket.data.tokenVersion ?? 1) !== (user.tokenVersion ?? 1)) return null;
    return userId;
  }

  const requireParticipantMatch = (matchId: string, userId: string): MatchRecord => {
    const match = store.matches.get(matchId);
    if (!match) {
      throw new DomainError(404, 'Match not found', 'MATCH_NOT_FOUND');
    }
    if (match.whiteUserId !== userId && match.blackUserId !== userId) {
      throw new DomainError(403, 'Not a participant in this match', 'NOT_PARTICIPANT');
    }
    if (store.pendingOnlineCreations.has(matchId)) throw new DomainError(409, 'Match is still being prepared', 'MATCH_PREPARING');
    return match;
  };

  const emitSocketError = (socket: Socket, ack: AckFn | undefined, code: string, message: string) => {
    const payload = { ok: false, code, message };
    if (ack) ack(payload);
    socket.emit('error', { code, message });
  };

  /**
   * Centralized safe wrapper for every Socket.IO event:
   * - Separates optional trailing ack callback safely
   * - Verifies active authenticated session & tokenVersion
   * - Applies per-socket + per-user rate limiting
   * - Validates payload with Zod (never throws on null/undefined/primitive/oversized inputs)
   * - Catches synchronous throws AND rejected promises so malformed events never crash Node
   */
  const bindSafe = <T>(
    socket: Socket,
    event: string,
    schema: z.ZodType<T>,
    handler: (ctx: { userId: string; payload: T; ack?: AckFn }) => void | Promise<void>,
  ) => {
    socket.on(event, (...args: unknown[]) => {
      const maybeAck =
        args.length > 0 && typeof args[args.length - 1] === 'function'
          ? (args.pop() as AckFn)
          : undefined;
      const rawPayload = args.length > 0 ? args[0] : undefined;

      if (closed) {
        emitSocketError(socket, maybeAck, 'SERVER_RESTARTING', 'Server restarting. Please reconnect.');
        return;
      }
      const userId = requireActiveUser(socket);
      if (!userId) {
        emitSocketError(socket, maybeAck, 'UNAUTHORIZED', 'Session expired — please sign in again');
        socket.disconnect(true);
        return;
      }

      const limit = eventLimiter.allow(socket.id, userId, event);
      if (!limit.allowed) {
        emitSocketError(
          socket,
          maybeAck,
          'RATE_LIMITED',
          `Too many '${event}' requests. Retry in ${limit.retryAfterSeconds}s.`,
        );
        return;
      }

      const parsed = schema.safeParse(rawPayload);
      if (!parsed.success) {
        emitSocketError(socket, maybeAck, 'INVALID_PAYLOAD', `Invalid payload for '${event}'`);
        return;
      }

      try {
        const result = handler({ userId, payload: parsed.data, ack: maybeAck });
        if (result && typeof (result as Promise<void>).catch === 'function') {
          deps.drain?.track(result as Promise<void>);
          (result as Promise<void>).catch((err) => {
            if (err instanceof DomainError) {
              emitSocketError(socket, maybeAck, err.code ?? 'REQUEST_REJECTED', err.message);
            } else {
              console.error(`[Socket:${event}] async error:`, err instanceof Error ? err.message : 'unknown');
              emitSocketError(socket, maybeAck, 'INTERNAL_ERROR', 'Unable to process request');
            }
          });
        }
      } catch (err) {
        if (err instanceof DomainError) {
          emitSocketError(socket, maybeAck, err.code ?? 'REQUEST_REJECTED', err.message);
        } else {
          console.error(`[Socket:${event}] sync error:`, err instanceof Error ? err.message : 'unknown');
          emitSocketError(socket, maybeAck, 'INTERNAL_ERROR', 'Unable to process request');
        }
      }
    });
  };

  io.on('connection', (socket) => {
    if (closed) { socket.disconnect(true); return; }
    const userId: string = socket.data.userId;
    socket.join(`user:${userId}`);
    const existingSet = userSockets.get(userId) ?? new Set<string>();
    const wasOffline = existingSet.size === 0;
    existingSet.add(socket.id);
    userSockets.set(userId, existingSet);
    store.onlinePresence.add(userId);
    store.presenceHeartbeatMs.set(userId, Date.now());
    store.reconnectingPresence.delete(userId);
    store.lastSeenAtMs.set(userId, Date.now());
    if (wasOffline) {
      for (const m of store.matches.values()) {
        if (m.status !== 'active' && m.status !== 'waiting_for_players') continue;
        if ((m.whiteUserId === userId || m.blackUserId === userId) && settleExpiredMatch(m, Date.now())) continue;
        let cleared = false;
        if (m.whiteUserId === userId && m.disconnectedWhiteAtMs != null) {
          m.disconnectedWhiteAtMs = null;
          cleared = true;
        }
        if (m.blackUserId === userId && m.disconnectedBlackAtMs != null) {
          m.disconnectedBlackAtMs = null;
          cleared = true;
        }
        if (cleared) {
          m.revision = (m.revision ?? 1) + 1;
          deps.onPersist?.(false);
          io.to(`match:${m.id}`).emit('match:opponent_reconnected', { matchId: m.id, userId, revision: m.revision, plyCount: m.moves.length, serverTimestampMs: Date.now() });
        }
      }
      const p = store.getPresence(userId, null);
      void deps.redis?.refreshPresenceHeartbeat(userId, p.status).catch((err) => {
        console.error('[Redis] setOnline error:', err instanceof Error ? err.message : err);
      });
      io.emit('presence:update', { userId, online: p.online, status: p.status, lastSeenAt: p.lastSeenAt });
    }

    const removeFromAllQueues = (uid: string) => {
      for (const [qKey, qList] of queues.entries()) {
        const next = qList.filter((t) => t.userId !== uid);
        if (next.length === 0) queues.delete(qKey);
        else queues.set(qKey, next);
      }
    };

    bindSafe(socket, 'presence:heartbeat', emptySchema, ({ userId: uid, ack }) => {
      const now = Date.now();
      store.onlinePresence.add(uid);
      store.presenceHeartbeatMs.set(uid, now);
      store.lastSeenAtMs.set(uid, now);
      const p = store.getPresence(uid, null);
      void deps.redis?.refreshPresenceHeartbeat(uid, p.status).catch(() => {});
      const resp = {
        userId: uid,
        online: true,
        status: store.isUserInActiveMatch(uid) ? 'in_game' : 'online',
        lastSeenAt: new Date(now).toISOString(),
      };
      socket.emit('presence:ack', resp);
      ack?.({ ok: true, ...resp });
    });

    bindSafe(socket, 'presence:query', presenceQuerySchema, ({ userId: uid, payload: ids, ack }) => {
      const states: Record<string, { online: boolean; status: string; lastSeenAt: string | null }> = {};
      for (const id of ids) {
        states[id] = store.getPresence(id, uid);
      }
      socket.emit('presence:snapshot', { states });
      ack?.({ ok: true, states });
    });

    bindSafe(socket, 'auth:logout', emptySchema, ({ ack }) => {
      ack?.({ ok: true });
      socket.disconnect(true);
    });

    bindSafe(socket, 'matchmaking:join', matchmakingJoinSchema, async ({ userId: uid, payload, ack }) => {
      assertFeature(store,'matchmaking');
      assertPlayerAllowed(store,uid,'account');
      if (payload.mode === 'ranked') assertPlayerAllowed(store,uid,'ranked');
      if (store.users.get(uid)?.status !== 'active') {
        throw new DomainError(403, 'Account unavailable', 'ACCOUNT_UNAVAILABLE');
      }
      store.assertNoPendingOnlineSettlement(uid);
      if (store.getActiveCompetitiveMatchForUser(uid)) {
        throw new DomainError(409, 'Finish your active match before joining matchmaking.', 'ALREADY_IN_MATCH');
      }

      // Derive category from base + 40 increments. Accept the old base-only hint
      // for pre-Phase12 clients but never choose a rating pool from client input.
      const derivedCategory = store.timeCategoryForSeconds(payload.initialSeconds, payload.incrementSeconds);
      if (payload.timeCategory && payload.timeCategory !== derivedCategory &&
          payload.timeCategory !== legacyTimeCategory(payload.initialSeconds)) {
        // Silently reject mismatched classification to prevent rating-pool manipulation.
        throw new DomainError(
          400,
          `Time category '${payload.timeCategory}' does not match ${payload.initialSeconds}s (${derivedCategory}).`,
          'INVALID_TIME_CATEGORY',
        );
      }
      const label = canonicalTimeControlLabel(payload.initialSeconds, payload.incrementSeconds);

      // Atomic cleanup prevents duplicate queue entries across tabs/controls!
      removeFromAllQueues(uid);
      const key = `${payload.mode}:${derivedCategory}:${payload.initialSeconds}:${payload.incrementSeconds}`;
      const list = queues.get(key) ?? [];
      const rating = store.getCategoryRating(uid, derivedCategory).rating;

      const filtered = list.filter((t) => {
        const candidateSocket = io.sockets.sockets.get(t.socketId);
        return t.userId !== uid && candidateSocket && requireActiveUser(candidateSocket) === t.userId &&
        store.users.get(t.userId)?.status === 'active' && !playerRestricted(store,t.userId,'account') &&
        (t.mode !== 'ranked' || !playerRestricted(store,t.userId,'ranked')) && !store.hasPendingOnlineSettlement(t.userId) && !store.getActiveCompetitiveMatchForUser(t.userId);
      });
      let matchIdx = -1;
      let bestDiff = Number.POSITIVE_INFINITY;
      const now = Date.now();
      for (let i = 0; i < filtered.length; i++) {
        const candidate = filtered[i];
        if (store.areUsersBlocked(uid, candidate.userId)) continue;
        if (payload.mode === 'ranked' && adminPairConflict(store,uid,candidate.userId)) continue;
        const waitSec = (now - candidate.joinedAt) / 1000;
        const tolerance = 150 + waitSec * 15;
        const diff = Math.abs(store.getCategoryRating(candidate.userId, derivedCategory).rating - rating);
        if (diff <= tolerance && diff < bestDiff) {
          bestDiff = diff;
          matchIdx = i;
        }
      }

      if (matchIdx >= 0) {
        const opponent = filtered.splice(matchIdx, 1)[0];
        queues.set(key, filtered);
        removeFromAllQueues(opponent.userId);
        const swap = Math.random() < 0.5;
        const whiteUserId = swap ? uid : opponent.userId;
        const blackUserId = swap ? opponent.userId : uid;

        const match = store.createOnlineMatch({
          mode: payload.mode === 'ranked' ? 'ranked_online' : 'casual_online',
          timeCategory: derivedCategory,
          timeControlLabel: label,
          initialSeconds: payload.initialSeconds,
          incrementSeconds: payload.incrementSeconds,
          whiteUserId,
          blackUserId,
          requireReadiness: true,
        });

        store.pendingOnlineCreations.add(match.id);
        try {
          await deps.ensurePersisted?.();
          if (store.matches.get(match.id) !== match || match.status !== 'waiting_for_players') {
            throw new DomainError(409, 'Match expired while preparing. Please retry.', 'MATCH_PREPARING');
          }
          match.readinessDeadlineMs = Date.now() + 15_000;
        } catch (err) {
          if (store.matches.get(match.id) === match && match.status === 'waiting_for_players') {
            store.abortOnlineMatch(match.id, 'match_creation_failed', null);
            deps.onPersist?.(true);
          }
          const opponentSocket = io.sockets.sockets.get(opponent.socketId);
          if (opponentSocket) emitSocketError(opponentSocket, undefined, 'MATCH_PREPARING', 'Could not save match. Please search again.');
          throw err;
        } finally {
          store.pendingOnlineCreations.delete(match.id);
        }
        const roomName = `match:${match.id}`;
        socket.join(roomName);
        io.sockets.sockets.get(opponent.socketId)?.join(roomName);

        const enrichedMatch = store.enrichMatchPayload(match);
        io.to(socket.id).emit('matchmaking:matched', {
          matchId: match.id,
          color: whiteUserId === uid ? 'white' : 'black',
          whiteUserId: match.whiteUserId,
          blackUserId: match.blackUserId,
          timeControlLabel: match.timeControlLabel,
          initialSeconds: match.initialSeconds,
          incrementSeconds: match.incrementSeconds,
          initialFen: match.initialFen,
          isAi: false,
          participants: enrichedMatch.participants,
          match: enrichedMatch,
        });
        io.to(opponent.socketId).emit('matchmaking:matched', {
          matchId: match.id,
          color: whiteUserId === opponent.userId ? 'white' : 'black',
          whiteUserId: match.whiteUserId,
          blackUserId: match.blackUserId,
          timeControlLabel: match.timeControlLabel,
          initialSeconds: match.initialSeconds,
          incrementSeconds: match.incrementSeconds,
          initialFen: match.initialFen,
          isAi: false,
          participants: enrichedMatch.participants,
          match: enrichedMatch,
        });
        deps.onPersist?.(false);
        ack?.({ ok: true, matched: true, matchId: match.id });
      } else {
        filtered.push({
          userId: uid,
          socketId: socket.id,
          mode: payload.mode,
          timeCategory: derivedCategory,
          timeControlLabel: label,
          initialSeconds: payload.initialSeconds,
          incrementSeconds: payload.incrementSeconds,
          rating,
          humanOnly: Boolean(payload.humanOnly),
          serverAi: payload.serverAi,
          fallbackEmitted: false,
          joinedAt: now,
        });
        queues.set(key, filtered);
        const queued = {
          key,
          position: filtered.length,
          fallbackAfterSeconds: payload.humanOnly || !featureEnabled(store,'ai') ? null : fallbackWaitSeconds(store,AI_FALLBACK_SECONDS[derivedCategory] ?? 10),
          ratingRange: 150,
        };
        socket.emit('matchmaking:queued', queued);
        ack?.({ ok: true, matched: false, ...queued });
      }
    });

    const findOfferedTicket = (uid: string, payload: z.infer<typeof acceptAiSchema>) => {
      store.assertNoPendingOnlineSettlement(uid);
      if (store.users.get(uid)?.status !== 'active' || store.getActiveCompetitiveMatchForUser(uid)) {
        throw new DomainError(409, 'AI offer no longer available.', 'AI_OFFER_EXPIRED');
      }
      for (const [key, list] of queues.entries()) {
        const index = list.findIndex(t => t.userId === uid && t.socketId === socket.id);
        const ticket = list[index];
        if (!ticket) continue;
        if (!ticket.humanOnly && ticket.offer?.offerId === payload.offerId &&
            ticket.offer.aiOpponent.id === payload.aiIdentityId && store.aiIdentities.has(payload.aiIdentityId)) {
          return { key, list, index, ticket, offer: ticket.offer };
        }
        break;
      }
      throw new DomainError(409, 'AI offer no longer available. Continue searching for a human.', 'AI_OFFER_EXPIRED');
    };

    bindSafe(socket, 'matchmaking:accept_ai', acceptAiSchema, async ({ userId: uid, payload, ack }) => {
      assertFeature(store,'ai');
      const { key, list, index, ticket, offer } = findOfferedTicket(uid, payload);
      if(ticket.mode === 'ranked') assertPlayerAllowed(store,uid,'ranked');
      const ai = store.aiIdentities.get(payload.aiIdentityId);
      if (!ai?.active) throw new DomainError(409, 'AI opponent unavailable', 'AI_OFFER_EXPIRED');
      if (ticket.serverAi && ticket.mode === 'ranked' &&
          Math.abs(ai.calibratedStrengthElo - store.getCategoryRating(uid, ticket.timeCategory).rating) > MAX_RANKED_AI_RATING_DIFF) {
        throw new DomainError(409, 'AI opponent outside current rating range', 'AI_OFFER_EXPIRED');
      }
      if (!ticket.serverAi) {
        // Older clients may complete their local practice match; the legacy
        // replay endpoint is unrated. Never treat that payload as ranked.
        list.splice(index, 1);
        if (!list.length) queues.delete(key);
        socket.emit('matchmaking:ai_matched', offer);
        ack?.({ ok: true, ...offer });
        return;
      }
      // No await before creating the match and consuming the exact ticket:
      // a simultaneous human pairing or second acceptance cannot create a
      // parallel rated game.
      const match = store.createOnlineAiMatch({
        mode: ticket.mode === 'ranked' ? 'ranked_online' : 'casual_online',
        timeCategory: ticket.timeCategory,
        timeControlLabel: ticket.timeControlLabel,
        initialSeconds: ticket.initialSeconds,
        incrementSeconds: ticket.incrementSeconds,
        humanUserId: uid,
        aiIdentityId: ai.id,
        color: offer.color as 'white' | 'black',
        requireReadiness: true,
      });
      list.splice(index, 1);
      if (!list.length) queues.delete(key);
      removeFromAllQueues(uid);
      socket.join(`match:${match.id}`);
      deps.onPersist?.(true);
      await deps.ensurePersisted?.();
      const enriched = store.enrichMatchPayload(match);
      const matched = {
        ...offer,
        matchId: match.id,
        whiteUserId: match.whiteUserId,
        blackUserId: match.blackUserId,
        initialFen: match.initialFen,
        isAi: true,
        participants: enriched.participants,
        match: enriched,
      };
      socket.emit('matchmaking:matched', matched);
      ack?.({ ok: true, ...matched, matched: true });
    });

    bindSafe(socket, 'matchmaking:decline_ai', acceptAiSchema, ({ userId: uid, payload, ack }) => {
      const { ticket } = findOfferedTicket(uid, payload);
      ticket.offer = undefined;
      ack?.({ ok: true });
    });

    bindSafe(socket, 'matchmaking:leave', emptySchema, ({ userId: uid, ack }) => {
      removeFromAllQueues(uid);
      ack?.({ ok: true });
    });

    // Live-only chat: never persist messages or expose them to spectators.
    bindSafe(socket, 'match:chat', z.object({
      matchId: z.string().uuid(),
      text: z.string().trim().min(1).max(240).refine(t => !/[\u0000-\u001f\u007f]/.test(t)),
    }), ({ userId: uid, payload, ack }) => {
      const m = requireParticipantMatch(payload.matchId, uid);
      if (m.status !== 'active' || m.aiIdentityId || !m.whiteUserId || !m.blackUserId) {
        throw new DomainError(409, 'Chat is only available in active player matches.', 'CHAT_UNAVAILABLE');
      }
      assertPlayerAllowed(store, uid, 'chat');
      const opponent = m.whiteUserId === uid ? m.blackUserId : m.whiteUserId;
      const scope = store.profiles.get(opponent)?.privacySettings?.gameChatScope ?? 'everyone';
      if (store.blocks.get(uid)?.has(opponent) || store.blocks.get(opponent)?.has(uid) ||
          scope === 'nobody' || (scope === 'friends' && !store.friendships.get(opponent)?.has(uid))) {
        throw new DomainError(403, 'Game chat is unavailable for this opponent.', 'CHAT_UNAVAILABLE');
      }
      if (!chatLimiter.consume(uid).allowed) throw new DomainError(429, 'Please wait before sending another message.', 'CHAT_RATE_LIMITED');
      revokeInvalidSockets(uid);
      revokeInvalidSockets(opponent);
      const message = { matchId: m.id, senderId: uid, username: store.users.get(uid)?.username ?? 'Player',
        text: payload.text, sentAt: new Date().toISOString() };
      io.to(`user:${uid}`).to(`user:${opponent}`).emit('match:chat', message);
      ack?.({ ok: true });
    });

    bindSafe(socket, 'match:join', matchIdSchema, async ({ userId: uid, payload, ack }) => {
      // STRICT AUTHORIZATION BEFORE socket.join!
      const m = requireParticipantMatch(payload.matchId, uid);
      socket.join(`match:${payload.matchId}`);
      if (await settleActionDeadline(m, ack)) return;
      if (m.status === 'active') {
        const check = store.claimOnlineTimeout(payload.matchId);
        if (check.timedOut) {
          if (check.aborted && check.abortInfo) {
            emitAborted(check.abortInfo);
          } else {
            await publishEnded(check.match);
          }
          ack?.({ ok: true, status: check.aborted ? 'aborted' : 'completed' });
          return;
        }
        const enriched = store.enrichMatchPayload(check.match);
        socket.emit('match:state', enriched);
        ack?.({ ok: true, status: enriched.status });
      } else {
        if (pendingEnded.has(m.id)) {
          const preview = terminalPreview(m);
          if (preview) {
            socket.emit('match:terminal_preview',preview);
            ack?.({ok:true,status:'settling'});
            publishEndedEventually(m);
            return;
          }
        }
        const enriched = store.enrichMatchPayload(m);
        socket.emit('match:state', enriched);
        ack?.({ ok: true, status: enriched.status });
      }
      store.logLifecycle('match:join', {
        matchId: payload.matchId,
        userId: uid,
        socketId: socket.id,
        status: m.status,
        readiness: { white: Boolean(m.readyWhite), black: Boolean(m.readyBlack) },
        revision: m.revision ?? 1,
      });
    });

    bindSafe(socket, 'match:ready', matchIdSchema, async ({ userId: uid, payload, ack }) => {
      // P0 FIX: Validate participant membership BEFORE joining the private match room!
      requireParticipantMatch(payload.matchId, uid);
      const res = store.markMatchPlayerReady(payload.matchId, uid);
      socket.join(`match:${payload.matchId}`);
      const enriched = store.enrichMatchPayload(res.match);
      if (res.startedNow) {
        if (isAuthoritativeAi(res.match)) await deps.ensurePersisted?.();
        io.to(`match:${payload.matchId}`).emit('match:started', enriched);
        if (res.match.whiteUserId) io.to(`user:${res.match.whiteUserId}`).emit('match:started', enriched);
        if (res.match.blackUserId) io.to(`user:${res.match.blackUserId}`).emit('match:started', enriched);
        deps.onPersist?.(false);
      } else if (!res.noChange) {
        io.to(`match:${payload.matchId}`).emit('match:state', enriched);
      }
      ack?.({ ok: true, startedNow: res.startedNow, status: enriched.status });
      scheduleAiTurn(payload.matchId);
    });

    bindSafe(socket, 'match:claim_timeout', matchIdSchema, async ({ userId: uid, payload, ack }) => {
      const m = requireParticipantMatch(payload.matchId, uid);
      if (await settleActionDeadline(m, ack)) return;
      const check = store.claimOnlineTimeout(payload.matchId);
      if (!check.timedOut) {
        throw new DomainError(400, 'Opponent still has time on clock', 'NOT_TIMED_OUT');
      }
      if (check.aborted && check.abortInfo) {
        emitAborted(check.abortInfo);
        ack?.({ ok: true, status: 'aborted' });
      } else {
        await publishEnded(check.match);
        ack?.({ ok: true, status: 'completed' });
      }
    });

    bindSafe(socket, 'match:move', matchMoveSchema, async ({ userId: uid, payload, ack }) => {
      const current = requireParticipantMatch(payload.matchId, uid);
      if (settleExpiredMatch(current, Date.now())) {
        if (current.status === 'completed' && pendingEnded.has(current.id)) await publishEnded(current);
        ack?.({ ok: false, status: store.matches.has(current.id) ? current.status : 'aborted', code: 'MATCH_ENDED' });
        return;
      }
      const res = store.applyOnlineMove(payload.matchId, uid, payload.uci.toLowerCase(), payload.expectedPly);
      await applyMoveAndPublish(res);
      ack?.({ ok: true, status: res.match.status, ply: res.match.moves.length });
      scheduleAiTurn(payload.matchId);
    });

    bindSafe(socket, 'match:resign', matchIdSchema, async ({ userId: uid, payload, ack }) => {
      const existing = store.matches.get(payload.matchId);
      if (!existing) {
        throw new DomainError(404, 'Match not found', 'MATCH_NOT_FOUND');
      }
      if (existing.whiteUserId !== uid && existing.blackUserId !== uid) {
        throw new DomainError(403, 'Not a participant in this match', 'NOT_PARTICIPANT');
      }
      if (existing.status !== 'active' && existing.status !== 'waiting_for_players') {
        if (pendingEnded.has(existing.id)) await publishEnded(existing);
        socket.emit('match:ended', store.enrichMatchPayload(existing));
        ack?.({ ok: true, status: existing.status, idempotent: true });
        return;
      }
      if (await settleActionDeadline(existing, ack)) return;
      const match = store.resignOnlineMatch(payload.matchId, uid);
      if (match.status === 'aborted') {
        const abortPayload = {
          matchId: payload.matchId,
          status: 'aborted',
          outcome: 'aborted',
          terminationReason: match.terminationReason,
          mode: match.mode,
          plyCount: match.moves.length,
          abortedByUserId: uid,
          abortWarning: (match as { abortWarning?: string | null }).abortWarning ?? null,
          participants: store.getMatchParticipantsMeta(match),
        };
        io.to(`match:${payload.matchId}`).emit('match:aborted', abortPayload);
        if (match.whiteUserId) io.to(`user:${match.whiteUserId}`).emit('match:aborted', abortPayload);
        if (match.blackUserId) io.to(`user:${match.blackUserId}`).emit('match:aborted', abortPayload);
        deps.onPersist?.(true);
        ack?.({ ok: true, status: 'aborted' });
        return;
      }
      await publishEnded(match);
      ack?.({ ok: true, status: 'completed' });
    });

    bindSafe(socket, 'match:claim_draw', matchIdSchema, async ({ userId: uid, payload, ack }) => {
      const m = requireParticipantMatch(payload.matchId, uid);
      if (await settleActionDeadline(m, ack)) return;
      const result = store.claimOnlineDraw(payload.matchId, uid);
      if (result.aborted && result.abortInfo) {
        emitAborted(result.abortInfo);
        ack?.({ ok: true, status: 'aborted' });
        return;
      }
      await publishEnded(result.match);
      ack?.({ ok: true, status: 'completed' });
    });

    bindSafe(socket, 'match:offer_draw', matchIdSchema, async ({ userId: uid, payload, ack }) => {
      const m = requireParticipantMatch(payload.matchId, uid);
      if (m.status !== 'active') throw new DomainError(409, 'Match is not active');
      if (isAuthoritativeAi(m)) {
        // A client cannot negotiate a pre-arranged draw with a server bot.
        io.to(`match:${m.id}`).emit('match:draw_declined', { matchId: m.id, by: m.aiIdentityId, revision: m.revision ?? 1, plyCount: m.moves.length, drawOfferedBy: null });
        ack?.({ ok: true, status: 'draw_declined', revision: m.revision ?? 1, plyCount: m.moves.length, drawOfferedBy: null });
        return;
      }
      if (await settleActionDeadline(m, ack)) return;
      if (!m.drawOfferedBy) {
        m.drawOfferedBy = uid;
        m.revision = (m.revision ?? 1) + 1;
      }
      const enriched = store.enrichMatchPayload(m);
      if (m.drawOfferedBy === uid) io.to(`match:${payload.matchId}`).emit('match:draw_offered', { matchId: payload.matchId, by: uid, revision: m.revision ?? 1, plyCount: m.moves.length, drawOfferedBy: m.drawOfferedBy });
      io.to(`match:${payload.matchId}`).emit('match:state', enriched);
      deps.onPersist?.(false);
      ack?.({ ok: true, by: m.drawOfferedBy, status: 'draw_offered', revision: m.revision ?? 1, drawOfferedBy: m.drawOfferedBy, match: enriched });
    });

    bindSafe(socket, 'match:accept_draw', matchIdSchema, async ({ userId: uid, payload, ack }) => {
      const m = requireParticipantMatch(payload.matchId, uid);
      if (await settleActionDeadline(m, ack)) return;
      if (m.status !== 'active') throw new DomainError(409, 'Match is not active');
      if (isAuthoritativeAi(m) || !m.drawOfferedBy || m.drawOfferedBy === uid) {
        throw new DomainError(400, 'No draw offer to accept');
      }
      if (m.moves.length < 2) {
        const aborted = store.abortOnlineMatch(m.id, 'aborted_agreement', uid);
        if (aborted) emitAborted(aborted);
        ack?.({ ok: true, status: 'aborted' });
        return;
      }
      store.finalizeOnlineMatch(m, 'draw', 'agreement');
      await publishEnded(m);
      ack?.({ ok: true, status: 'completed' });
    });

    bindSafe(socket, 'match:decline_draw', matchIdSchema, ({ userId: uid, payload, ack }) => {
      const m = requireParticipantMatch(payload.matchId, uid);
      if (m.status !== 'active') throw new DomainError(409, 'Match is not active');
      if (!m.drawOfferedBy || m.drawOfferedBy === uid) {
        throw new DomainError(400, 'No opponent draw offer to decline');
      }
      m.drawOfferedBy = null;
      m.revision = (m.revision ?? 1) + 1;
      const enriched = store.enrichMatchPayload(m);
      io.to(`match:${payload.matchId}`).emit('match:draw_declined', { matchId: payload.matchId, by: uid, revision: m.revision, plyCount: m.moves.length, drawOfferedBy: null });
      io.to(`match:${payload.matchId}`).emit('match:state', enriched);
      deps.onPersist?.(false);
      ack?.({ ok: true, revision: m.revision, drawOfferedBy: null, match: enriched });
    });

    socket.on('disconnect', () => {
      for (const [key, list] of queues.entries()) {
        const next = list.filter((t) => t.socketId !== socket.id);
        if (next.length === 0) queues.delete(key);
        else queues.set(key, next);
      }
      const sockSet = userSockets.get(userId);
      sockSet?.delete(socket.id);
      if (sockSet && sockSet.size > 0) return;

      userSockets.delete(userId);
      store.onlinePresence.delete(userId);
      store.presenceHeartbeatMs.delete(userId);
      const discNow = Date.now();
      store.lastSeenAtMs.set(userId, discNow);
      // Planned transport shutdown is not an opponent abandonment. Preserve
      // the prior clocks/deadlines for normal recovery after restart.
      if (closed) return;
      let inActiveOrWaiting = false;
      for (const m of store.matches.values()) {
        if (m.status !== 'active' && m.status !== 'waiting_for_players') continue;
        const graceSeconds = graceSecondsFor(m);
        if (m.whiteUserId === userId) {
          inActiveOrWaiting = true;
          m.disconnectedWhiteAtMs = discNow;
          m.revision = (m.revision ?? 1) + 1;
          io.to(`match:${m.id}`).emit('match:opponent_disconnected', {
            matchId: m.id,
            userId,
            graceSeconds,
            deadlineMs: discNow + graceSeconds * 1000,
            revision: m.revision,
            plyCount: m.moves.length,
            serverTimestampMs: discNow,
          });
        } else if (m.blackUserId === userId) {
          inActiveOrWaiting = true;
          m.disconnectedBlackAtMs = discNow;
          m.revision = (m.revision ?? 1) + 1;
          io.to(`match:${m.id}`).emit('match:opponent_disconnected', {
            matchId: m.id,
            userId,
            graceSeconds,
            deadlineMs: discNow + graceSeconds * 1000,
            revision: m.revision,
            plyCount: m.moves.length,
            serverTimestampMs: discNow,
          });
        }
      }
      if (inActiveOrWaiting) {
        deps.onPersist?.(false);
        store.reconnectingPresence.set(userId, discNow);
      }
      void deps.redis?.clearPresenceHeartbeat(userId).catch((err) => {
        console.error('[Redis] setOffline error:', err instanceof Error ? err.message : err);
      });
      const p = store.getPresence(userId, null);
      io.emit('presence:update', { userId, online: p.online, status: p.status, lastSeenAt: p.lastSeenAt });
    });
  });

  return io;
}
