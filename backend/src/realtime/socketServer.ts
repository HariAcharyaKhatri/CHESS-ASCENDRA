import type { Server as HttpServer } from 'node:http';
import { Server } from 'socket.io';
import { verifyAccessToken } from '../auth/authService.js';
import type { AppConfig, TimeCategory } from '../config/index.js';
import type { RedisCoordinator } from '../database/redisCoordinator.js';
import { selectClosestAiOpponent } from '../modules/ai/aiPopulation.js';
import type { AscendraStore } from '../store/inMemoryStore.js';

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
  joinedAt: number;
}

export interface SocketServerDeps {
  redis?: RedisCoordinator;
  onPersist?: (immediate?: boolean) => void;
}

export function attachSocketServer(
  httpServer: HttpServer,
  store: AscendraStore,
  config: AppConfig,
  deps: SocketServerDeps = {},
) {
  const io = new Server(httpServer, {
    cors: { origin: config.corsOrigin },
    perMessageDeflate: false, // saves CPU & ~15KB RAM/socket on Render Free for tiny UCI messages
    pingInterval: 25_000,
    pingTimeout: 20_000,
  });

  store.emitToUser = (targetUserId, event, payload) => {
    io.to(`user:${targetUserId}`).emit(event, payload);
  };

  const queues = new Map<string, QueueTicket[]>();

  // Single lightweight 1s tick handles BOTH clock timeout flagging AND human-first AI fallback offers
  // strictly in memory (ZERO Redis commands per tick!).
  const timeoutSweep = setInterval(() => {
    const now = Date.now();
    for (const m of store.matches.values()) {
      if (m.status !== 'active' || m.initialSeconds <= 0 || !m.whiteUserId || !m.blackUserId) continue;
      const check = store.claimOnlineTimeout(m.id);
      if (check.timedOut) {
        io.to(`match:${m.id}`).emit('match:ended', {
          ...check.match,
          participants: store.getMatchParticipantsMeta(check.match),
        });
        deps.onPersist?.(true);
      }
    }

    for (const [key, list] of queues.entries()) {
      for (let i = list.length - 1; i >= 0; i--) {
        const ticket = list[i];
        if (ticket.humanOnly || ticket.fallbackEmitted) continue;
        const waitSec = (now - ticket.joinedAt) / 1000;
        const threshold = AI_FALLBACK_SECONDS[ticket.timeCategory] ?? 10;
        if (waitSec >= threshold) {
          // Atomic human-first transition: remove from human queue BEFORE emitting AI match
          // so no race can ever create simultaneous human and AI games!
          list.splice(i, 1);
          ticket.fallbackEmitted = true;
          if (list.length === 0) queues.delete(key);

          const recentAiIds = new Set(
            [...store.matches.values()]
              .filter((m) => (m.whiteUserId === ticket.userId || m.blackUserId === ticket.userId) && m.aiIdentityId)
              .slice(-5)
              .map((m) => m.aiIdentityId as string),
          );
          const candidates = [...store.aiIdentities.values()].filter((a) => !recentAiIds.has(a.id));
          const ai = selectClosestAiOpponent(
            candidates.length > 0 ? candidates : [...store.aiIdentities.values()],
            ticket.rating,
            ticket.timeCategory,
          );
          const color = Math.random() < 0.5 ? 'white' : 'black';
          const aiPayload = {
            autoFallback: true,
            waitSeconds: Math.round(waitSec),
            searchRange: Math.round(150 + waitSec * 15),
            isAi: true,
            color,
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
          io.to(ticket.socketId).emit('matchmaking:ai_matched', aiPayload);
        }
      }
    }
  }, 1000);
  timeoutSweep.unref?.();
  httpServer.once('close', () => clearInterval(timeoutSweep));

  io.use((socket, next) => {
    const raw = socket.handshake.auth?.token;
    if (typeof raw !== 'string' || !raw.trim()) {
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
      return next();
    } catch {
      return next(new Error('Invalid authentication token'));
    }
  });

  io.on('connection', (socket) => {
    const userId: string = socket.data.userId;
    socket.join(`user:${userId}`);
    store.onlinePresence.add(userId);
    // Low-frequency presence write: 1 Redis SADD per connection session (never polled).
    void deps.redis?.setOnline(userId).catch((err) => {
      console.error('[Redis] setOnline error:', err instanceof Error ? err.message : err);
    });
    io.emit('presence:update', { userId, online: true });

    const removeFromAllQueues = (uid: string) => {
      for (const [qKey, qList] of queues.entries()) {
        const next = qList.filter((t) => t.userId !== uid);
        if (next.length === 0) queues.delete(qKey);
        else queues.set(qKey, next);
      }
    };

    socket.on(
      'matchmaking:join',
      (payload: {
        mode: 'ranked' | 'casual';
        timeCategory: TimeCategory;
        timeControlLabel: string;
        initialSeconds: number;
        incrementSeconds: number;
        humanOnly?: boolean;
      }) => {
        // Atomic cleanup prevents duplicate queue entries across tabs/controls!
        removeFromAllQueues(userId);
        const key = `${payload.mode}:${payload.timeCategory}:${payload.timeControlLabel}:${payload.initialSeconds}:${payload.incrementSeconds}`;
        const list = queues.get(key) ?? [];
        const rating = store.ratings.get(userId)?.[payload.timeCategory]?.rating ?? 1200;

        const filtered = list.filter((t) => t.userId !== userId && io.sockets.sockets.has(t.socketId));
        let matchIdx = -1;
        let bestDiff = Number.POSITIVE_INFINITY;
        const now = Date.now();
        for (let i = 0; i < filtered.length; i++) {
          const candidate = filtered[i];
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
          const whiteUserId = swap ? userId : opponent.userId;
          const blackUserId = swap ? opponent.userId : userId;

          const match = store.createOnlineMatch({
            mode: payload.mode === 'ranked' ? 'ranked_online' : 'casual_online',
            timeCategory: payload.timeCategory,
            timeControlLabel: payload.timeControlLabel,
            initialSeconds: payload.initialSeconds,
            incrementSeconds: payload.incrementSeconds,
            whiteUserId,
            blackUserId,
          });

          const roomName = `match:${match.id}`;
          socket.join(roomName);
          io.sockets.sockets.get(opponent.socketId)?.join(roomName);

          const participants = store.getMatchParticipantsMeta(match);
          io.to(socket.id).emit('matchmaking:matched', {
            matchId: match.id,
            color: whiteUserId === userId ? 'white' : 'black',
            timeControlLabel: match.timeControlLabel,
            initialFen: match.initialFen,
            isAi: false,
            participants,
            match,
          });
          io.to(opponent.socketId).emit('matchmaking:matched', {
            matchId: match.id,
            color: whiteUserId === opponent.userId ? 'white' : 'black',
            timeControlLabel: match.timeControlLabel,
            initialFen: match.initialFen,
            isAi: false,
            participants,
            match,
          });
          deps.onPersist?.(false);
        } else {
          filtered.push({
            userId,
            socketId: socket.id,
            mode: payload.mode,
            timeCategory: payload.timeCategory,
            timeControlLabel: payload.timeControlLabel,
            initialSeconds: payload.initialSeconds,
            incrementSeconds: payload.incrementSeconds,
            rating,
            humanOnly: Boolean(payload.humanOnly),
            fallbackEmitted: false,
            joinedAt: now,
          });
          queues.set(key, filtered);
          socket.emit('matchmaking:queued', {
            key,
            position: filtered.length,
            fallbackAfterSeconds: payload.humanOnly ? null : (AI_FALLBACK_SECONDS[payload.timeCategory] ?? 10),
            ratingRange: 150,
          });
        }
      },
    );

    socket.on('matchmaking:accept_ai', ({ aiIdentityId }: { aiIdentityId?: string } = {}) => {
      // Remove from human queue atomically BEFORE emitting AI match so no race creates dual games.
      let ticket: QueueTicket | null = null;
      for (const [key, list] of queues.entries()) {
        const idx = list.findIndex((t) => t.userId === userId);
        if (idx >= 0) {
          ticket = list.splice(idx, 1)[0];
          if (list.length === 0) queues.delete(key);
          else queues.set(key, list);
          break;
        }
      }
      if (!ticket) return socket.emit('error', { message: 'No active matchmaking ticket found' });
      const ai =
        (aiIdentityId ? store.aiIdentities.get(aiIdentityId) : null) ??
        selectClosestAiOpponent([...store.aiIdentities.values()], ticket.rating, ticket.timeCategory);
      const color = Math.random() < 0.5 ? 'white' : 'black';
      socket.emit('matchmaking:ai_matched', {
        isAi: true,
        color,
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
      });
    });

    socket.on('matchmaking:leave', () => {
      removeFromAllQueues(userId);
    });

    socket.on('match:join', ({ matchId }: { matchId: string }) => {
      const m = store.matches.get(matchId);
      if (!m) return socket.emit('error', { message: 'Match not found' });
      if (m.whiteUserId !== userId && m.blackUserId !== userId) {
        return socket.emit('error', { message: 'Not a participant in this match' });
      }
      socket.join(`match:${matchId}`);
      const check = store.claimOnlineTimeout(matchId);
      const enriched = {
        ...check.match,
        participants: store.getMatchParticipantsMeta(check.match),
      };
      if (check.timedOut) {
        io.to(`match:${matchId}`).emit('match:ended', enriched);
        deps.onPersist?.(true);
      } else {
        socket.emit('match:state', enriched);
      }
    });

    socket.on('match:claim_timeout', ({ matchId }: { matchId: string }) => {
      try {
        const check = store.claimOnlineTimeout(matchId);
        if (check.timedOut) {
          io.to(`match:${matchId}`).emit('match:ended', {
            ...check.match,
            participants: store.getMatchParticipantsMeta(check.match),
          });
          deps.onPersist?.(true);
        } else {
          socket.emit('error', { message: 'Opponent still has time on clock' });
        }
      } catch (err) {
        socket.emit('error', { message: err instanceof Error ? err.message : 'Timeout claim failed' });
      }
    });

    socket.on('match:move', ({ matchId, uci }: { matchId: string; uci: string }) => {
      try {
        const res = store.applyOnlineMove(matchId, userId, uci);
        const participants = store.getMatchParticipantsMeta(res.match);
        io.to(`match:${matchId}`).emit('match:moved', { ...res, participants });
        if (res.match.status !== 'active') {
          io.to(`match:${matchId}`).emit('match:ended', { ...res.match, participants });
          deps.onPersist?.(true);
        } else {
          deps.onPersist?.(false);
        }
      } catch (err) {
        socket.emit('error', { message: err instanceof Error ? err.message : 'Move rejected' });
      }
    });

    socket.on('match:resign', ({ matchId }: { matchId: string }) => {
      try {
        const existing = store.matches.get(matchId);
        if (existing && existing.status !== 'active') {
          // Idempotent: re-emit ended state so client can never stay stuck in active state!
          socket.emit('match:ended', {
            ...existing,
            participants: store.getMatchParticipantsMeta(existing),
          });
          return;
        }
        const match = store.resignOnlineMatch(matchId, userId);
        io.to(`match:${matchId}`).emit('match:ended', {
          ...match,
          participants: store.getMatchParticipantsMeta(match),
        });
        deps.onPersist?.(true);
      } catch (err) {
        socket.emit('error', { message: err instanceof Error ? err.message : 'Resign failed' });
      }
    });

    socket.on('match:offer_draw', ({ matchId }: { matchId: string }) => {
      const m = store.matches.get(matchId);
      if (!m || m.status !== 'active') return socket.emit('error', { message: 'Match is not active' });
      if (m.whiteUserId !== userId && m.blackUserId !== userId) {
        return socket.emit('error', { message: 'Not a participant' });
      }
      m.drawOfferedBy = userId;
      io.to(`match:${matchId}`).emit('match:draw_offered', { matchId, by: userId });
      deps.onPersist?.(false);
    });

    socket.on('match:accept_draw', ({ matchId }: { matchId: string }) => {
      const m = store.matches.get(matchId);
      if (!m || m.status !== 'active') return socket.emit('error', { message: 'Match is not active' });
      if (m.whiteUserId !== userId && m.blackUserId !== userId) {
        return socket.emit('error', { message: 'Not a participant' });
      }
      if (!m.drawOfferedBy || m.drawOfferedBy === userId) {
        return socket.emit('error', { message: 'No draw offer to accept' });
      }
      store.finalizeOnlineMatch(m, 'draw', 'agreement');
      io.to(`match:${matchId}`).emit('match:ended', {
        ...m,
        participants: store.getMatchParticipantsMeta(m),
      });
      deps.onPersist?.(true);
    });

    socket.on('match:decline_draw', ({ matchId }: { matchId: string }) => {
      const m = store.matches.get(matchId);
      if (!m || m.status !== 'active') return socket.emit('error', { message: 'Match is not active' });
      if (m.whiteUserId !== userId && m.blackUserId !== userId) {
        return socket.emit('error', { message: 'Not a participant' });
      }
      m.drawOfferedBy = null;
      io.to(`match:${matchId}`).emit('match:draw_declined', { matchId, by: userId });
      deps.onPersist?.(false);
    });

    socket.on('disconnect', () => {
      store.onlinePresence.delete(userId);
      // Low-frequency presence cleanup: 1 Redis SREM per disconnect.
      void deps.redis?.setOffline(userId).catch((err) => {
        console.error('[Redis] setOffline error:', err instanceof Error ? err.message : err);
      });
      for (const [key, list] of queues.entries()) {
        queues.set(
          key,
          list.filter((t) => t.socketId !== socket.id),
        );
      }
      io.emit('presence:update', { userId, online: false });
    });
  });

  return io;
}
