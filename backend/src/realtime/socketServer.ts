import type { Server as HttpServer } from 'node:http';
import { Server } from 'socket.io';
import { verifyAccessToken } from '../auth/authService.js';
import type { AppConfig, TimeCategory } from '../config/index.js';
import type { RedisCoordinator } from '../database/redisCoordinator.js';
import type { AscendraStore } from '../store/inMemoryStore.js';

interface QueueTicket {
  userId: string;
  socketId: string;
  mode: 'ranked' | 'casual';
  timeCategory: TimeCategory;
  timeControlLabel: string;
  initialSeconds: number;
  incrementSeconds: number;
  rating: number;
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

  // Proactively flag expired clocks strictly in-memory (ZERO Redis commands per tick!).
  const timeoutSweep = setInterval(() => {
    for (const m of store.matches.values()) {
      if (m.status !== 'active' || m.initialSeconds <= 0 || !m.whiteUserId || !m.blackUserId) continue;
      const check = store.claimOnlineTimeout(m.id);
      if (check.timedOut) {
        io.to(`match:${m.id}`).emit('match:ended', check.match);
        deps.onPersist?.(true);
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
      socket.data.userId = payload.sub;
      socket.data.username = payload.username;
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

    socket.on(
      'matchmaking:join',
      (payload: {
        mode: 'ranked' | 'casual';
        timeCategory: TimeCategory;
        timeControlLabel: string;
        initialSeconds: number;
        incrementSeconds: number;
      }) => {
        const key = `${payload.mode}:${payload.timeCategory}:${payload.timeControlLabel}:${payload.initialSeconds}:${payload.incrementSeconds}`;
        const list = queues.get(key) ?? [];
        const rating = store.ratings.get(userId)?.[payload.timeCategory]?.rating ?? 1200;

        // Avoid duplicate self-enqueue
        const filtered = list.filter((t) => t.userId !== userId);
        // Find closest-rated opponent within expanding tolerance window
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

          io.to(socket.id).emit('matchmaking:matched', {
            matchId: match.id,
            color: whiteUserId === userId ? 'white' : 'black',
            timeControlLabel: match.timeControlLabel,
            initialFen: match.initialFen,
            match,
          });
          io.to(opponent.socketId).emit('matchmaking:matched', {
            matchId: match.id,
            color: whiteUserId === opponent.userId ? 'white' : 'black',
            timeControlLabel: match.timeControlLabel,
            initialFen: match.initialFen,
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
            joinedAt: now,
          });
          queues.set(key, filtered);
          socket.emit('matchmaking:queued', { key, position: filtered.length });
        }
      },
    );

    socket.on('matchmaking:leave', () => {
      for (const [key, list] of queues.entries()) {
        queues.set(
          key,
          list.filter((t) => t.userId !== userId),
        );
      }
    });

    socket.on('match:join', ({ matchId }: { matchId: string }) => {
      const m = store.matches.get(matchId);
      if (!m) return socket.emit('error', { message: 'Match not found' });
      if (m.whiteUserId !== userId && m.blackUserId !== userId) {
        return socket.emit('error', { message: 'Not a participant in this match' });
      }
      socket.join(`match:${matchId}`);
      const check = store.claimOnlineTimeout(matchId);
      if (check.timedOut) {
        io.to(`match:${matchId}`).emit('match:ended', check.match);
        deps.onPersist?.(true);
      } else {
        socket.emit('match:state', check.match);
      }
    });

    socket.on('match:claim_timeout', ({ matchId }: { matchId: string }) => {
      try {
        const check = store.claimOnlineTimeout(matchId);
        if (check.timedOut) {
          io.to(`match:${matchId}`).emit('match:ended', check.match);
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
        io.to(`match:${matchId}`).emit('match:moved', res);
        if (res.match.status !== 'active') {
          io.to(`match:${matchId}`).emit('match:ended', res.match);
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
        const match = store.resignOnlineMatch(matchId, userId);
        io.to(`match:${matchId}`).emit('match:ended', match);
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
      io.to(`match:${matchId}`).emit('match:ended', m);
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
