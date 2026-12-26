import http from 'node:http';
import { loadConfig } from './config/index.js';
import { AscendraStore } from './store/inMemoryStore.js';
import { createApp } from './app.js';
import { attachSocketServer } from './realtime/socketServer.js';
import { PostgresPersistence } from './database/postgresPersistence.js';
import { RedisCoordinator } from './database/redisCoordinator.js';
import { createRecoveryEmailSender } from './modules/auth/recoveryEmail.js';
import { BotEnginePool } from './modules/chess/botEnginePool.js';

async function bootstrap() {
  const config = loadConfig();
  const isProd = config.nodeEnv === 'production';

  // Fail fast in production: NEVER silently fall back to in-memory storage.
  if (isProd && !config.databaseUrl) {
    throw new Error('FATAL: DATABASE_URL is required in production (Neon PostgreSQL).');
  }
  if (isProd && !config.redisUrl) {
    throw new Error('FATAL: REDIS_URL is required in production (Upstash Redis rediss://).');
  }

  const store = new AscendraStore(config);
  const postgres = config.databaseUrl ? new PostgresPersistence(config.databaseUrl) : null;
  const redis = new RedisCoordinator(config.redisUrl);
  const botEnginePool = new BotEnginePool();

  if (postgres) {
    await postgres.initializeAndHydrate(store);
  }
  await redis.connect();

  if (isProd && (!postgres?.isConnected || !redis.isDistributed)) {
    throw new Error(
      `FATAL: Production dependencies not ready (postgres=${postgres?.healthStatus ?? 'missing'}, redis=${redis.healthStatus}).`,
    );
  }

  const onPersist = (immediate = false, moveOnly = false) => {
    postgres?.markDirty(store, immediate, moveOnly);
  };

  const app = createApp(store, config, {
    onMutate: onPersist,
    sendPasswordReset: createRecoveryEmailSender(process.env.RESEND_API_KEY, process.env.PASSWORD_RESET_FROM),
    ensurePersisted: postgres ? () => postgres.flushNow(store) : undefined,
    botEnginePool,
    redis,
    getHealthStatus: () => {
      const persistence = postgres ? postgres.healthStatus : 'in_memory_dev_mode';
      const realtime = redis.healthStatus;
      const healthy = isProd
        ? persistence === 'postgresql_connected' && realtime === 'redis_connected'
        : true;
      return { persistence, realtime, healthy };
    },
    getStorageStats: postgres ? () => postgres.getStorageStats() : undefined,
    avatarStorage: postgres ?? undefined,
  });

  const server = http.createServer(app);
  const realtimeShutdown = new AbortController();
  attachSocketServer(server, store, config, {
    redis, onPersist, botEnginePool, shutdownSignal: realtimeShutdown.signal,
    ensurePersisted: postgres ? () => postgres.flushNow(store) : undefined,
  });

  let shuttingDown = false;
  const shutdown = async () => {
    if (shuttingDown) return;
    shuttingDown = true;
    realtimeShutdown.abort();
    server.close();
    try {
      await botEnginePool.close();
      if (postgres) await postgres.close(store);
    } finally {
      await redis.close();
    }
    process.exit(0);
  };
  process.on('SIGINT', () => void shutdown());
  process.on('SIGTERM', () => void shutdown());

  server.listen(config.port, '0.0.0.0', () => {
    console.log(
      `Chess Ascendra backend listening on http://0.0.0.0:${config.port} (${config.registry.bots.length} bots loaded, db=${postgres ? postgres.healthStatus : 'in-memory-dev'}, redis=${redis.healthStatus})`,
    );
  });
}

bootstrap().catch((err) => {
  console.error('Fatal server startup error:', err instanceof Error ? err.message : err);
  process.exit(1);
});
