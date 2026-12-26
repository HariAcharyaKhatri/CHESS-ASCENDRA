import type { Server as HttpServer } from 'node:http';
import { Server, type Socket } from 'socket.io';
import { z } from 'zod';
import { verifyAccessToken } from '../auth/authService.js';
import type { AppConfig, TimeCategory } from '../config/index.js';
import type { RedisCoordinator } from '../database/redisCoordinator.js';
import { selectClosestAiOpponent } from '../modules/ai/aiPopulation.js';
import { SocketEventLimiter } from '../security/rateLimiter.js';
import { DomainError, type AscendraStore } from '../store/inMemoryStore.js';
import type { MatchRecord } from '../store/types.js';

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
  fallbackEmitted: boolean;
  offer?: ReturnType<typeof makeAiOffer>;
  joinedAt: number;
}

export interface SocketServerDeps {
  redis?: RedisCoordinator;
  onPersist?: (immediate?: boolean, moveOnly?: boolean) => void;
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
});

const acceptAiSchema = z.object({
  offerId: z.string().uuid(),
  aiIdentityId: z.string().uuid(),
});

function makeAiOffer(ticket: QueueTicket, ai: ReturnType<typeof selectClosestAiOpponent>, waitSec: number) {
  return {
    offerId: crypto.randomUUID(),
    mode: ticket.mode,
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
      rating: ai.ratings[ticket.timeCategory].rating,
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
  uci: z
    .string()
    .trim()
    .regex(/^[a-h][1-8][a-h][1-8][qrbn]?$/i, 'Invalid UCI move format'),
});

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

  const eventLimiter = new SocketEventLimiter({
    maxPerSocket: 45,
    maxPerUser: 90,
    windowMs: 10_000,
    maxEntries: 10_000,
  });

  store.emitToUser = (targetUserId, event, payload) => {
    io.to(`user:${targetUserId}`).emit(event, payload);
  };

  const queues = new Map<string, QueueTicket[]>();
  const userSockets = new Map<string, Set<string>>();

  const emitAborted = (abortInfo: NonNullable<ReturnType<AscendraStore['abortOnlineMatch']>>) => {
    const payload = {
      matchId: abortInfo.matchId,
      status: 'aborted',
      outcome: 'aborted',
      terminationReason: abortInfo.reason,
      abortedByUserId: abortInfo.abortedByUserId,
      abortWarning: abortInfo.abortWarning,
      participants: abortInfo.participants,
    };
    io.to(`match:${abortInfo.matchId}`).emit('match:aborted', payload);
    if (abortInfo.whiteUserId) io.to(`user:${abortInfo.whiteUserId}`).emit('match:aborted', payload);
    if (abortInfo.blackUserId) io.to(`user:${abortInfo.blackUserId}`).emit('match:aborted', payload);
    deps.onPersist?.(true);
  };

  // Single lightweight 1s tick handles clock timeouts, challenge expiry, readiness timeout,
  // disconnect grace expiry, and human-first AI fallback strictly in memory (ZERO Redis commands per tick!).
  const timeoutSweep = setInterval(() => {
    const now = Date.now();
    store.expirePendingChallenges(now);

    for (const m of [...store.matches.values()]) {
      if (!m.whiteUserId || !m.blackUserId) continue;

      // 15s readiness handshake timeout
      if (m.status === 'waiting_for_players' && m.readinessDeadlineMs && now >= m.readinessDeadlineMs) {
        const aborted = store.abortOnlineMatch(m.id, 'readiness_timeout', null);
        if (aborted) emitAborted(aborted);
        continue;
      }

      if (m.status !== 'active') continue;

      // Disconnect grace period expiry (multi-socket aware!)
      const graceMs = (m.disconnectGraceSeconds ?? 20) * 1000;
      const whiteDiscAt = m.disconnectedWhiteAtMs;
      const blackDiscAt = m.disconnectedBlackAtMs;
      const whiteExpired = whiteDiscAt != null && now - whiteDiscAt >= graceMs;
      const blackExpired = blackDiscAt != null && now - blackDiscAt >= graceMs;
      if (whiteExpired || blackExpired) {
        if (m.moves.length < 2) {
          const by =
            whiteExpired && !blackExpired ? m.whiteUserId : blackExpired && !whiteExpired ? m.blackUserId : null;
          const aborted = store.abortOnlineMatch(m.id, 'disconnect_abort', by);
          if (aborted) emitAborted(aborted);
        } else {
          const outcome = whiteExpired && blackExpired ? 'draw' : whiteExpired ? 'black_win' : 'white_win';
          store.finalizeOnlineMatch(m, outcome, 'disconnect_timeout');
          io.to(`match:${m.id}`).emit('match:ended', store.enrichMatchPayload(m));
          deps.onPersist?.(true);
        }
        continue;
      }

      if (m.initialSeconds <= 0) continue;
      const check = store.claimOnlineTimeout(m.id);
      if (check.timedOut) {
        if (check.aborted && check.abortInfo) {
          emitAborted(check.abortInfo);
        } else {
          io.to(`match:${m.id}`).emit('match:ended', store.enrichMatchPayload(check.match));
          deps.onPersist?.(true);
        }
      }
    }

    for (const [key, list] of queues.entries()) {
      for (let i = list.length - 1; i >= 0; i--) {
        const ticket = list[i];
        if (ticket.humanOnly || ticket.fallbackEmitted) continue;
        const waitSec = (now - ticket.joinedAt) / 1000;
        const threshold = AI_FALLBACK_SECONDS[ticket.timeCategory] ?? 10;
        if (waitSec >= threshold) {
          // Explicit offer only: keep the human ticket available until a valid acceptance.
          if (!io.sockets.sockets.has(ticket.socketId) || store.users.get(ticket.userId)?.status !== 'active' ||
              store.getActiveCompetitiveMatchForUser(ticket.userId)) {
            list.splice(i, 1);
            if (list.length === 0) queues.delete(key);
            continue;
          }
          ticket.fallbackEmitted = true;

          const recentAiIds = new Set(
            [...store.matches.values()]
              .filter((m) => (m.whiteUserId === ticket.userId || m.blackUserId === ticket.userId) && m.aiIdentityId)
              .slice(-5)
              .map((m) => m.aiIdentityId as string),
          );
          const candidates = [...store.aiIdentities.values()].filter((a) => !recentAiIds.has(a.id));
          const practiceRating = store.profiles.get(ticket.userId)?.aiPracticeRatings?.[ticket.timeCategory];
          const ai = selectClosestAiOpponent(
            candidates.length > 0 ? candidates : [...store.aiIdentities.values()],
            practiceRating && practiceRating.gamesPlayed > 0 ? practiceRating.rating : ticket.rating,
            ticket.timeCategory,
          );
          ticket.offer = makeAiOffer(ticket, ai, waitSec);
          io.to(ticket.socketId).emit('matchmaking:fallback_ready', ticket.offer);
        }
      }
    }
  }, 1000);
  timeoutSweep.unref?.();
  httpServer.once('close', () => {
    clearInterval(timeoutSweep);
    eventLimiter.close();
  });

  io.use((socket, next) => {
    const raw = socket.handshake.auth?.token;
    if (typeof raw !== 'string' || !raw.trim() || raw.length > 2048) {
      return next(new Error('Authentication token required'));
    }
    try {
      const payload = verifyAccessToken(raw, config.jwtSecret);
      const user = store.users.get(payload.sub);
      if (!user || user.status === 'deleted' || user.status === 'banned') {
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

  const requireActiveUser = (socket: Socket): string | null => {
    const userId = socket.data?.userId;
    if (typeof userId !== 'string' || !userId) return null;
    const user = store.users.get(userId);
    if (!user || user.status === 'deleted' || user.status === 'banned') return null;
    if ((socket.data.tokenVersion ?? 1) !== (user.tokenVersion ?? 1)) return null;
    return userId;
  };

  const requireParticipantMatch = (matchId: string, userId: string): MatchRecord => {
    const match = store.matches.get(matchId);
    if (!match) {
      throw new DomainError(404, 'Match not found', 'MATCH_NOT_FOUND');
    }
    if (match.whiteUserId !== userId && match.blackUserId !== userId) {
      throw new DomainError(403, 'Not a participant in this match', 'NOT_PARTICIPANT');
    }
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
          io.to(`match:${m.id}`).emit('match:opponent_reconnected', { matchId: m.id, userId });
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

    bindSafe(socket, 'matchmaking:join', matchmakingJoinSchema, ({ userId: uid, payload, ack }) => {
      if (store.users.get(uid)?.status !== 'active') {
        throw new DomainError(403, 'Account unavailable', 'ACCOUNT_UNAVAILABLE');
      }
      if (store.getActiveCompetitiveMatchForUser(uid)) {
        throw new DomainError(409, 'Finish your active match before joining matchmaking.', 'ALREADY_IN_MATCH');
      }

      // Always derive timeCategory authoritatively from initialSeconds — never trust client category!
      const derivedCategory = store.timeCategoryForSeconds(payload.initialSeconds);
      if (payload.timeCategory && payload.timeCategory !== derivedCategory) {
        // Silently reject mismatched classification to prevent rating-pool manipulation.
        throw new DomainError(
          400,
          `Time category '${payload.timeCategory}' does not match ${payload.initialSeconds}s (${derivedCategory}).`,
          'INVALID_TIME_CATEGORY',
        );
      }
      const label =
        payload.timeControlLabel?.trim() ||
        `${Math.floor(payload.initialSeconds / 60)}+${payload.incrementSeconds}`;

      // Atomic cleanup prevents duplicate queue entries across tabs/controls!
      removeFromAllQueues(uid);
      const key = `${payload.mode}:${derivedCategory}:${label}:${payload.initialSeconds}:${payload.incrementSeconds}`;
      const list = queues.get(key) ?? [];
      const rating = store.ratings.get(uid)?.[derivedCategory]?.rating ?? 1200;

      const filtered = list.filter((t) => t.userId !== uid && io.sockets.sockets.has(t.socketId) &&
        store.users.get(t.userId)?.status === 'active' && !store.getActiveCompetitiveMatchForUser(t.userId));
      let matchIdx = -1;
      let bestDiff = Number.POSITIVE_INFINITY;
      const now = Date.now();
      for (let i = 0; i < filtered.length; i++) {
        const candidate = filtered[i];
        if (store.areUsersBlocked(uid, candidate.userId)) continue;
        const waitSec = (now - candidate.joinedAt) / 1000;
        const tolerance = 150 + waitSec * 15;
        const diff = Math.abs(candidate.rating - rating);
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
          fallbackEmitted: false,
          joinedAt: now,
        });
        queues.set(key, filtered);
        const queued = {
          key,
          position: filtered.length,
          fallbackAfterSeconds: payload.humanOnly ? null : (AI_FALLBACK_SECONDS[derivedCategory] ?? 10),
          ratingRange: 150,
        };
        socket.emit('matchmaking:queued', queued);
        ack?.({ ok: true, matched: false, ...queued });
      }
    });

    const findOfferedTicket = (uid: string, payload: z.infer<typeof acceptAiSchema>) => {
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

    bindSafe(socket, 'matchmaking:accept_ai', acceptAiSchema, ({ userId: uid, payload, ack }) => {
      const { key, list, index, offer } = findOfferedTicket(uid, payload);
      // Socket handlers are synchronous. A human pairing that consumed the ticket
      // before this handler wins; no invalid retry can remove a waiting ticket.
      list.splice(index, 1);
      if (list.length === 0) queues.delete(key);
      socket.emit('matchmaking:ai_matched', offer);
      ack?.({ ok: true, ...offer });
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

    bindSafe(socket, 'match:join', matchIdSchema, ({ userId: uid, payload, ack }) => {
      // STRICT AUTHORIZATION BEFORE socket.join!
      const m = requireParticipantMatch(payload.matchId, uid);
      socket.join(`match:${payload.matchId}`);
      if (m.status === 'active') {
        const check = store.claimOnlineTimeout(payload.matchId);
        if (check.timedOut) {
          if (check.aborted && check.abortInfo) {
            emitAborted(check.abortInfo);
          } else {
            io.to(`match:${payload.matchId}`).emit('match:ended', store.enrichMatchPayload(check.match));
            deps.onPersist?.(true);
          }
          ack?.({ ok: true, status: check.aborted ? 'aborted' : 'completed' });
          return;
        }
        const enriched = store.enrichMatchPayload(check.match);
        socket.emit('match:state', enriched);
        ack?.({ ok: true, status: enriched.status });
      } else {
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

    bindSafe(socket, 'match:ready', matchIdSchema, ({ userId: uid, payload, ack }) => {
      // P0 FIX: Validate participant membership BEFORE joining the private match room!
      requireParticipantMatch(payload.matchId, uid);
      const res = store.markMatchPlayerReady(payload.matchId, uid);
      socket.join(`match:${payload.matchId}`);
      const enriched = store.enrichMatchPayload(res.match);
      if (res.startedNow) {
        io.to(`match:${payload.matchId}`).emit('match:started', enriched);
        if (res.match.whiteUserId) io.to(`user:${res.match.whiteUserId}`).emit('match:started', enriched);
        if (res.match.blackUserId) io.to(`user:${res.match.blackUserId}`).emit('match:started', enriched);
        deps.onPersist?.(false);
      } else if (!res.noChange) {
        io.to(`match:${payload.matchId}`).emit('match:state', enriched);
      }
      ack?.({ ok: true, startedNow: res.startedNow, status: enriched.status });
    });

    bindSafe(socket, 'match:claim_timeout', matchIdSchema, ({ userId: uid, payload, ack }) => {
      requireParticipantMatch(payload.matchId, uid);
      const check = store.claimOnlineTimeout(payload.matchId);
      if (!check.timedOut) {
        throw new DomainError(400, 'Opponent still has time on clock', 'NOT_TIMED_OUT');
      }
      if (check.aborted && check.abortInfo) {
        emitAborted(check.abortInfo);
        ack?.({ ok: true, status: 'aborted' });
      } else {
        io.to(`match:${payload.matchId}`).emit('match:ended', store.enrichMatchPayload(check.match));
        deps.onPersist?.(true);
        ack?.({ ok: true, status: 'completed' });
      }
    });

    bindSafe(socket, 'match:move', matchMoveSchema, ({ userId: uid, payload, ack }) => {
      requireParticipantMatch(payload.matchId, uid);
      const res = store.applyOnlineMove(payload.matchId, uid, payload.uci.toLowerCase());
      if ('aborted' in res && res.aborted && res.abortInfo) {
        emitAborted(res.abortInfo);
        ack?.({ ok: true, status: 'aborted' });
        return;
      }
      const enriched = store.enrichMatchPayload(res.match);
      io.to(`match:${payload.matchId}`).emit('match:moved', { ...res, match: enriched, participants: enriched.participants });
      if (res.match.status !== 'active') {
        io.to(`match:${payload.matchId}`).emit('match:ended', enriched);
        deps.onPersist?.(true);
      } else {
        deps.onPersist?.(false, true);
      }
      ack?.({ ok: true, status: enriched.status, ply: enriched.moves.length });
    });

    bindSafe(socket, 'match:resign', matchIdSchema, ({ userId: uid, payload, ack }) => {
      const existing = store.matches.get(payload.matchId);
      if (!existing) {
        throw new DomainError(404, 'Match not found', 'MATCH_NOT_FOUND');
      }
      if (existing.whiteUserId !== uid && existing.blackUserId !== uid) {
        throw new DomainError(403, 'Not a participant in this match', 'NOT_PARTICIPANT');
      }
      if (existing.status !== 'active' && existing.status !== 'waiting_for_players') {
        socket.emit('match:ended', store.enrichMatchPayload(existing));
        ack?.({ ok: true, status: existing.status, idempotent: true });
        return;
      }
      const match = store.resignOnlineMatch(payload.matchId, uid);
      if (match.status === 'aborted') {
        const abortPayload = {
          matchId: payload.matchId,
          status: 'aborted',
          outcome: 'aborted',
          terminationReason: match.terminationReason,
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
      io.to(`match:${payload.matchId}`).emit('match:ended', store.enrichMatchPayload(match));
      deps.onPersist?.(true);
      ack?.({ ok: true, status: 'completed' });
    });

    bindSafe(socket, 'match:offer_draw', matchIdSchema, ({ userId: uid, payload, ack }) => {
      const m = requireParticipantMatch(payload.matchId, uid);
      if (m.status !== 'active') throw new DomainError(409, 'Match is not active');
      m.drawOfferedBy = uid;
      io.to(`match:${payload.matchId}`).emit('match:draw_offered', { matchId: payload.matchId, by: uid });
      deps.onPersist?.(false);
      ack?.({ ok: true });
    });

    bindSafe(socket, 'match:accept_draw', matchIdSchema, ({ userId: uid, payload, ack }) => {
      const m = requireParticipantMatch(payload.matchId, uid);
      if (m.status !== 'active') throw new DomainError(409, 'Match is not active');
      if (!m.drawOfferedBy || m.drawOfferedBy === uid) {
        throw new DomainError(400, 'No draw offer to accept');
      }
      if (m.moves.length < 2) {
        const aborted = store.abortOnlineMatch(m.id, 'aborted_agreement', uid);
        if (aborted) emitAborted(aborted);
        ack?.({ ok: true, status: 'aborted' });
        return;
      }
      store.finalizeOnlineMatch(m, 'draw', 'agreement');
      io.to(`match:${payload.matchId}`).emit('match:ended', store.enrichMatchPayload(m));
      deps.onPersist?.(true);
      ack?.({ ok: true, status: 'completed' });
    });

    bindSafe(socket, 'match:decline_draw', matchIdSchema, ({ userId: uid, payload, ack }) => {
      const m = requireParticipantMatch(payload.matchId, uid);
      if (m.status !== 'active') throw new DomainError(409, 'Match is not active');
      if (!m.drawOfferedBy || m.drawOfferedBy === uid) {
        throw new DomainError(400, 'No opponent draw offer to decline');
      }
      m.drawOfferedBy = null;
      io.to(`match:${payload.matchId}`).emit('match:draw_declined', { matchId: payload.matchId, by: uid });
      deps.onPersist?.(false);
      ack?.({ ok: true });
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
      let inActiveOrWaiting = false;
      for (const m of store.matches.values()) {
        if (m.status !== 'active' && m.status !== 'waiting_for_players') continue;
        const graceSeconds = m.disconnectGraceSeconds ?? 20;
        if (m.whiteUserId === userId) {
          inActiveOrWaiting = true;
          m.disconnectedWhiteAtMs = discNow;
          io.to(`match:${m.id}`).emit('match:opponent_disconnected', {
            matchId: m.id,
            userId,
            graceSeconds,
            deadlineMs: discNow + graceSeconds * 1000,
          });
        } else if (m.blackUserId === userId) {
          inActiveOrWaiting = true;
          m.disconnectedBlackAtMs = discNow;
          io.to(`match:${m.id}`).emit('match:opponent_disconnected', {
            matchId: m.id,
            userId,
            graceSeconds,
            deadlineMs: discNow + graceSeconds * 1000,
          });
        }
      }
      if (inActiveOrWaiting) {
        store.reconnectingPresence.set(userId, discNow);
      }
      void deps.redis?.clearPresenceHeartbeat(userId).catch((err) => {
        console.error('[Redis] setOffline error:', err instanceof Error ? err.message : err);
      });
      const p = store.getPresence(userId, null);
      io.emit('presence:update', { userId, online: false, status: p.status, lastSeenAt: p.lastSeenAt });
    });
  });

  return io;
}
