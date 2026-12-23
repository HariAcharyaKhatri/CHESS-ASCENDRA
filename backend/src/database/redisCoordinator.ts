import { Redis } from 'ioredis';

/**
 * Redis-backed presence, matchmaking queue, and distributed lock coordinator.
 * Falls back cleanly to an in-memory coordinator when `REDIS_URL` is not configured.
 */
export class RedisCoordinator {
  private redis: Redis | null = null;
  private localPresence = new Set<string>();
  private localLocks = new Map<string, number>();

  constructor(private readonly redisUrl: string | null) {}

  public async connect(): Promise<void> {
    if (!this.redisUrl) return;
    this.redis = new Redis(this.redisUrl, {
      maxRetriesPerRequest: 3,
      enableOfflineQueue: false,
    });
    await this.redis.ping();
  }

  public get isDistributed(): boolean {
    return this.redis !== null && this.redis.status === 'ready';
  }

  public async setOnline(userId: string): Promise<void> {
    if (this.redis) {
      await this.redis.sadd('ascendra:presence:online', userId);
    } else {
      this.localPresence.add(userId);
    }
  }

  public async setOffline(userId: string): Promise<void> {
    if (this.redis) {
      await this.redis.srem('ascendra:presence:online', userId);
    } else {
      this.localPresence.delete(userId);
    }
  }

  public async isOnline(userId: string): Promise<boolean> {
    if (this.redis) {
      return (await this.redis.sismember('ascendra:presence:online', userId)) === 1;
    }
    return this.localPresence.has(userId);
  }

  public async acquireLock(key: string, ttlMs = 5000): Promise<boolean> {
    const namespaced = `ascendra:lock:${key}`;
    if (this.redis) {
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
    if (this.redis) {
      await this.redis.del(namespaced);
    } else {
      this.localLocks.delete(namespaced);
    }
  }

  public async close(): Promise<void> {
    if (this.redis) {
      await this.redis.quit();
      this.redis = null;
    }
  }
}
