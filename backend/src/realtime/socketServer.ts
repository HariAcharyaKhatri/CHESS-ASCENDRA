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
          const by = whiteExpired && !blackExpired ? m.whiteUserId : blackExpired && !whiteExpired ? m.blackUserId : null;
          const aborted = store.abortOnlineMatch(m.id, 'disconnect_abort', by);
          if (aborted) emitAborted(aborted);
        } else {
          const outcome = whiteExpired && blackExpired
            ? 'draw'
            : whiteExpired
              ? 'black_win'
              : 'white_win';
          store.finalizeOnlineMatch(m, outcome, 'disconnect_timeout');
          io.to(`match:${m.id}`).emit('match:ended', {
            ...m,
            participants: store.getMatchParticipantsMeta(m),
          });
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
          io.to(`match:${m.id}`).emit('match:ended', {
            ...check.match,
            participants: store.getMatchParticipantsMeta(check.match),
          });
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
    const existingSet = userSockets.get(userId) ?? new Set<string>();
    const wasOffline = existingSet.size === 0;
    existingSet.add(socket.id);
    userSockets.set(userId, existingSet);
    store.onlinePresence.add(userId);
    store.presenceHeartbeatMs.set(userId, Date.now());
    store.reconnectingPresence.delete(userId);
    store.lastSeenAtMs.set(userId, Date.now());
    if (wasOffline) {
      // Clear active disconnect markers on any ongoing match for this user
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
      // Low-frequency presence write: 1 Redis SET EX + SADD per user online session (multi-socket aware!).
      void deps.redis?.refreshPresenceHeartbeat(userId, p.status).catch((err) => {
        console.error('[Redis] setOnline error:', err instanceof Error ? err.message : err);
      });
      io.emit('presence:update', { userId, online: p.online, status: p.status, lastSeenAt: p.lastSeenAt });
    }

    socket.on('presence:heartbeat', () => {
      const now = Date.now();
      store.onlinePresence.add(userId);
      store.presenceHeartbeatMs.set(userId, now);
      store.lastSeenAtMs.set(userId, now);
      const p = store.getPresence(userId, null);
      void deps.redis?.refreshPresenceHeartbeat(userId, p.status).catch(() => {});
      socket.emit('presence:ack', { userId, online: true, status: store.isUserInActiveMatch(userId) ? 'in_game' : 'online', lastSeenAt: new Date(now).toISOString() });
    });

    socket.on('presence:query', (idsRaw: unknown) => {
      const ids = Array.isArray(idsRaw) ? idsRaw.map((x) => String(x)).slice(0, 100) : [];
      const states: Record<string, { online: boolean; status: string; lastSeenAt: string | null }> = {};
      for (const id of ids) {
        states[id] = store.getPresence(id, userId);
      }
      socket.emit('presence:snapshot', { states });
    });

    socket.on('auth:logout', () => {
      socket.disconnect(true);
    });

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
            requireReadiness: true,
          });

          const roomName = `match:${match.id}`;
          socket.join(roomName);
          io.sockets.sockets.get(opponent.socketId)?.join(roomName);

          const enrichedMatch = store.enrichMatchPayload(match);
          io.to(socket.id).emit('matchmaking:matched', {
            matchId: match.id,
            color: whiteUserId === userId ? 'white' : 'black',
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
      if (!m) return socket.emit('error', { message: 'Match not found', code: 'MATCH_NOT_FOUND' });
      if (m.whiteUserId !== userId && m.blackUserId !== userId) {
        return socket.emit('error', { message: 'Not a participant in this match' });
      }
      socket.join(`match:${matchId}`);
      if (m.status === 'active') {
        const check = store.claimOnlineTimeout(matchId);
        if (check.timedOut) {
          if (check.aborted && check.abortInfo) {
            emitAborted(check.abortInfo);
          } else {
            io.to(`match:${matchId}`).emit('match:ended', store.enrichMatchPayload(check.match));
            deps.onPersist?.(true);
          }
          return;
        }
        socket.emit('match:state', store.enrichMatchPayload(check.match));
      } else {
        socket.emit('match:state', store.enrichMatchPayload(m));
      }
      store.logLifecycle('match:join', {
        matchId,
        userId,
        socketId: socket.id,
        status: m.status,
        readiness: { white: Boolean(m.readyWhite), black: Boolean(m.readyBlack) },
        revision: m.revision ?? 1,
      });
    });

    socket.on('match:ready', ({ matchId }: { matchId: string; revision?: number }) => {
      try {
        socket.join(`match:${matchId}`);
        const res = store.markMatchPlayerReady(matchId, userId);
        const enriched = store.enrichMatchPayload(res.match);
        if (res.startedNow) {
          io.to(`match:${matchId}`).emit('match:started', enriched);
          if (res.match.whiteUserId) io.to(`user:${res.match.whiteUserId}`).emit('match:started', enriched);
          if (res.match.blackUserId) io.to(`user:${res.match.blackUserId}`).emit('match:started', enriched);
          deps.onPersist?.(false);
        } else if (!res.noChange) {
          io.to(`match:${matchId}`).emit('match:state', enriched);
        }
      } catch (err) {
        socket.emit('error', { message: err instanceof Error ? err.message : 'Ready failed' });
      }
    });

    socket.on('match:claim_timeout', ({ matchId }: { matchId: string }) => {
      try {
        const check = store.claimOnlineTimeout(matchId);
        if (check.timedOut) {
          if (check.aborted && check.abortInfo) {
            emitAborted(check.abortInfo);
          } else {
            io.to(`match:${matchId}`).emit('match:ended', {
              ...check.match,
              participants: store.getMatchParticipantsMeta(check.match),
            });
            deps.onPersist?.(true);
          }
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
        if ('aborted' in res && res.aborted && res.abortInfo) {
          emitAborted(res.abortInfo);
          return;
        }
        const enriched = store.enrichMatchPayload(res.match);
        io.to(`match:${matchId}`).emit('match:moved', { ...res, match: enriched, participants: enriched.participants });
        if (res.match.status !== 'active') {
          io.to(`match:${matchId}`).emit('match:ended', enriched);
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
        if (!existing) {
          socket.emit('match:aborted', { matchId, status: 'aborted', outcome: 'aborted', terminationReason: 'already_aborted' });
          return;
        }
        if (existing.status !== 'active' && existing.status !== 'waiting_for_players') {
          // Idempotent: re-emit ended state so client can never stay stuck in active state!
          socket.emit('match:ended', {
            ...existing,
            participants: store.getMatchParticipantsMeta(existing),
          });
          return;
        }
        const match = store.resignOnlineMatch(matchId, userId);
        if (match.status === 'aborted') {
          io.to(`match:${matchId}`).emit('match:aborted', {
            matchId,
            status: 'aborted',
            outcome: 'aborted',
            terminationReason: match.terminationReason,
            abortedByUserId: userId,
            abortWarning: (match as any).abortWarning ?? null,
            participants: store.getMatchParticipantsMeta(match),
          });
          if (match.whiteUserId) io.to(`user:${match.whiteUserId}`).emit('match:aborted', { matchId, status: 'aborted', outcome: 'aborted', terminationReason: match.terminationReason, abortedByUserId: userId });
          if (match.blackUserId) io.to(`user:${match.blackUserId}`).emit('match:aborted', { matchId, status: 'aborted', outcome: 'aborted', terminationReason: match.terminationReason, abortedByUserId: userId });
          deps.onPersist?.(true);
          return;
        }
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
      if (m.moves.length < 2) {
        const aborted = store.abortOnlineMatch(m.id, 'aborted_agreement', userId);
        if (aborted) emitAborted(aborted);
        return;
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
      for (const [key, list] of queues.entries()) {
        queues.set(
          key,
          list.filter((t) => t.socketId !== socket.id),
        );
      }
      const sockSet = userSockets.get(userId);
      sockSet?.delete(socket.id);
      if (sockSet && sockSet.size > 0) {
        // User still has another open tab/device — do NOT falsely mark offline!
        return;
      }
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
      // Low-frequency presence cleanup: 1 Redis DEL + SREM when last socket disconnects.
      void deps.redis?.clearPresenceHeartbeat(userId).catch((err) => {
        console.error('[Redis] setOffline error:', err instanceof Error ? err.message : err);
      });
      const p = store.getPresence(userId, null);
      io.emit('presence:update', { userId, online: false, status: p.status, lastSeenAt: p.lastSeenAt });
    });
  });

  return io;
}
