import type { NextFunction, Request, Response } from 'express';
import type { RedisCoordinator } from '../database/redisCoordinator.js';

export interface RateLimitResult {
  allowed: boolean;
  retryAfterSeconds: number;
  remaining: number;
}

interface Bucket {
  count: number;
  resetAt: number;
}

/**
 * Memory-bounded fixed-window rate limiter with TTL expiry, periodic unref'd cleanup,
 * and oldest-entry eviction so attacker IP/key spray can never exhaust Node heap.
 */
export class BoundedRateLimiter {
  private readonly buckets = new Map<string, Bucket>();
  private readonly sweepTimer: NodeJS.Timeout;

  constructor(
    public readonly maxRequests: number,
    public readonly windowMs: number,
    private readonly maxEntries = 10_000,
  ) {
    const intervalMs = Math.max(30_000, Math.min(windowMs, 5 * 60_000));
    this.sweepTimer = setInterval(() => this.prune(), intervalMs);
    this.sweepTimer.unref?.();
  }

  public get size(): number {
    return this.buckets.size;
  }

  public prune(now = Date.now()): number {
    let removed = 0;
    for (const [k, b] of this.buckets.entries()) {
      if (now >= b.resetAt) {
        this.buckets.delete(k);
        removed++;
      }
    }
    return removed;
  }

  public consume(key: string, now = Date.now()): RateLimitResult {
    const existing = this.buckets.get(key);
    if (!existing || now >= existing.resetAt) {
      if (!existing && this.buckets.size >= this.maxEntries) {
        this.prune(now);
        if (this.buckets.size >= this.maxEntries) {
          const oldest = this.buckets.keys().next().value;
          if (oldest !== undefined) this.buckets.delete(oldest);
        }
      }
      this.buckets.set(key, { count: 1, resetAt: now + this.windowMs });
      return {
        allowed: true,
        retryAfterSeconds: 0,
        remaining: Math.max(0, this.maxRequests - 1),
      };
    }

    existing.count += 1;
    // Refresh insertion order for FIFO/approximate LRU eviction
    this.buckets.delete(key);
    this.buckets.set(key, existing);

    if (existing.count > this.maxRequests) {
      const retryAfterSeconds = Math.max(1, Math.ceil((existing.resetAt - now) / 1000));
      return { allowed: false, retryAfterSeconds, remaining: 0 };
    }
    return {
      allowed: true,
      retryAfterSeconds: 0,
      remaining: Math.max(0, this.maxRequests - existing.count),
    };
  }

  public close(): void {
    clearInterval(this.sweepTimer);
    this.buckets.clear();
  }
}

export function createExpressRateLimiter(options: {
  name: string;
  maxRequests: number;
  windowMs: number;
  maxEntries?: number;
  redis?: RedisCoordinator;
  keyFn?: (req: Request) => string | null;
  message?: string;
}) {
  const local = new BoundedRateLimiter(options.maxRequests, options.windowMs, options.maxEntries ?? 10_000);
  const msg = options.message ?? 'Too many requests. Please slow down and try again shortly.';

  const middleware = async (req: Request, res: Response, next: NextFunction) => {
    const rawKey = options.keyFn
      ? options.keyFn(req)
      : (req.ip ?? req.socket.remoteAddress ?? 'local');
    if (!rawKey) return next();

    const scopedKey = `${options.name}:${rawKey}`;
    let result: RateLimitResult | null = null;
    if (options.redis?.isDistributed) {
      try {
        result = await options.redis.incrementRateLimit(scopedKey, options.maxRequests, options.windowMs);
      } catch {
        result = null;
      }
    }
    result ??= local.consume(scopedKey);

    if (!result.allowed) {
      res.setHeader('Retry-After', String(result.retryAfterSeconds));
      return res.status(429).json({
        error: msg,
        code: 'RATE_LIMITED',
        retryAfterSeconds: result.retryAfterSeconds,
      });
    }
    return next();
  };

  return Object.assign(middleware, {
    limiter: local,
    close: () => local.close(),
  });
}

/**
 * Per-socket and per-user bounded event limiter for Socket.IO flood protection.
 */
export class SocketEventLimiter {
  private readonly socketLimiter: BoundedRateLimiter;
  private readonly userLimiter: BoundedRateLimiter;

  constructor(options: { maxPerSocket?: number; maxPerUser?: number; windowMs?: number; maxEntries?: number } = {}) {
    const windowMs = options.windowMs ?? 10_000;
    this.socketLimiter = new BoundedRateLimiter(options.maxPerSocket ?? 40, windowMs, options.maxEntries ?? 10_000);
    this.userLimiter = new BoundedRateLimiter(options.maxPerUser ?? 80, windowMs, options.maxEntries ?? 10_000);
  }

  public allow(socketId: string, userId: string, event: string): RateLimitResult {
    const sRes = this.socketLimiter.consume(`${socketId}:${event}`);
    if (!sRes.allowed) return sRes;
    return this.userLimiter.consume(`${userId}:${event}`);
  }

  public close(): void {
    this.socketLimiter.close();
    this.userLimiter.close();
  }
}
