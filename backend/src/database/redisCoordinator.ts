import { Redis } from 'ioredis';

/**
 * Redis-backed presence and distributed lock coordinator using `ioredis`.
 * - Supports native TLS (`rediss://`, e.g., Upstash Redis) and plain TCP (`redis://`)
 * - Free-tier friendly: zero background polling, zero per-second clock writes,
 *   and zero PINGs inside health check probes (only reads connection status).
 * - In development/test (when `REDIS_URL` is unset), falls back to in-memory maps.
 * - In production, callers enforce `REDIS_URL` and fail fast if `connect()` fails.
 */
export class RedisCoordinator {
  private redis: Redis | null = null;
  private localPresence = new Set<string>();
  private localLocks = new Map<string, number>();
  private ready = false;

  constructor(private readonly redisUrl: string | null) {}

  public async connect(): Promise<void> {
    if (!this.redisUrl) return;
    const useTls = this.redisUrl.startsWith('rediss://');
    const client = new Redis(this.redisUrl, {
      lazyConnect: true,
      connectTimeout: 10_000,
      keepAlive: 30_000,
      maxRetriesPerRequest: 2,
      enableOfflineQueue: false,
      tls: useTls ? {} : undefined,
      retryStrategy: (times) => Math.min(times * 500, 10_000),
    });

    // Attach listeners before connecting so transient network/TLS errors never crash Node.
    client.on('ready', () => {
      this.ready = true;
    });
    client.on('close', () => {
      this.ready = false;
    });
    client.on('end', () => {
      this.ready = false;
    });
    client.on('error', (err) => {
      this.ready = false;
      console.error('[RedisCoordinator] connection error:', err.message);
    });

    this.redis = client;
    try {
      await client.connect();
      await new Promise<void>((resolve, reject) => {
        if (client.status === 'ready') return resolve();
        const timer = setTimeout(() => {
          reject(new Error('Redis ready timeout after 10000ms'));
        }, 10_000);
        client.once('ready', () => {
          clearTimeout(timer);
          resolve();
        });
        client.once('error', (err) => {
          clearTimeout(timer);
          reject(err);
        });
      });
      await client.ping();
      this.ready = true;
    } catch (err) {
      this.ready = false;
      this.redis = null;
      client.disconnect();
      throw err;
    }
  }

  public get isConfigured(): boolean {
    return Boolean(this.redisUrl);
  }

  public get isDistributed(): boolean {
    return this.redis !== null && this.ready && this.redis.status === 'ready';
  }

  public get healthStatus(): 'redis_connected' | 'redis_disconnected' | 'in_memory_dev_mode' {
    if (!this.redisUrl) return 'in_memory_dev_mode';
    return this.isDistributed ? 'redis_connected' : 'redis_disconnected';
  }

  /** Explicit connectivity probe (for tests/CLI checks only — never call in hot loops). */
  public async ping(): Promise<boolean> {
    if (!this.redis) return false;
    return (await this.redis.ping()) === 'PONG';
  }

  public async setOnline(userId: string): Promise<void> {
    if (this.redis && this.ready) {
      await this.redis.sadd('ascendra:presence:online', userId);
    } else {
      this.localPresence.add(userId);
    }
  }

  public async setOffline(userId: string): Promise<void> {
    if (this.redis && this.ready) {
      await this.redis.srem('ascendra:presence:online', userId);
    } else {
      this.localPresence.delete(userId);
    }
  }

  /**
   * Low-frequency TTL presence heartbeat (called on connect and ~30s foreground heartbeat).
   * Prevents ghost "online" records if a container restarts without graceful disconnect.
   */
  public async refreshPresenceHeartbeat(userId: string, status: string, ttlSeconds = 95): Promise<void> {
    const key = `ascendra:presence:hb:${userId}`;
    if (this.redis && this.ready) {
      await this.redis.set(key, status, 'EX', ttlSeconds);
      await this.redis.sadd('ascendra:presence:online', userId);
    } else {
      this.localPresence.add(userId);
    }
  }

  public async clearPresenceHeartbeat(userId: string): Promise<void> {
    const key = `ascendra:presence:hb:${userId}`;
    if (this.redis && this.ready) {
      await this.redis.del(key);
      await this.redis.srem('ascendra:presence:online', userId);
    } else {
      this.localPresence.delete(userId);
    }
  }

  public async isOnline(userId: string): Promise<boolean> {
    if (this.redis && this.ready) {
      const hb = await this.redis.get(`ascendra:presence:hb:${userId}`);
      if (hb !== null) return true;
      return (await this.redis.sismember('ascendra:presence:online', userId)) === 1;
    }
    return this.localPresence.has(userId);
  }

  public async acquireLock(key: string, ttlMs = 5000): Promise<boolean> {
    const namespaced = `ascendra:lock:${key}`;
    if (this.redis && this.ready) {
      const ok = await this.redis.set(namespaced, '1', 'PX', ttlMs, 'NX');
      return ok === 'OK';
    }
    const now = Date.now();
    const existing = this.localLocks.get(namespaced) ?? 0;
    if (existing > now) return false;
    this.localLocks.set(namespaced, now + ttlMs);
    return true;
  }

  public async releaseLock(key: string): Promise<void> {
    const namespaced = `ascendra:lock:${key}`;
    if (this.redis && this.ready) {
      await this.redis.del(namespaced);
    } else {
      this.localLocks.delete(namespaced);
    }
  }

  /**
   * Low-overhead distributed fixed-window counter used strictly on auth/abuse endpoints
   * (never called per chess move or per health probe).
   */
  public async incrementRateLimit(
    key: string,
    maxRequests: number,
    windowMs: number,
  ): Promise<{ allowed: boolean; retryAfterSeconds: number; remaining: number } | null> {
    if (!this.redis || !this.ready) return null;
    const namespaced = `ascendra:rl:${key}`;
    const pipeline = this.redis.multi();
    pipeline.incr(namespaced);
    pipeline.pttl(namespaced);
    const res = await pipeline.exec();
    const count = Number(res?.[0]?.[1] ?? 0);
    let ttlMs = Number(res?.[1]?.[1] ?? -1);
    if (count === 1 || ttlMs <= 0) {
      await this.redis.pexpire(namespaced, windowMs);
      ttlMs = windowMs;
    }
    const allowed = count <= maxRequests;
    return {
      allowed,
      retryAfterSeconds: allowed ? 0 : Math.max(1, Math.ceil(ttlMs / 1000)),
      remaining: Math.max(0, maxRequests - count),
    };
  }

  public async close(): Promise<void> {
    this.ready = false;
    if (this.redis) {
      const client = this.redis;
      this.redis = null;
      try {
        await client.quit();
      } catch {
        client.disconnect();
      }
    }
  }
}
