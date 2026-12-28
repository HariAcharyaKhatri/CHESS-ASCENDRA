import http from 'node:http';
import { ShutdownDrain, closeHttp, withinShutdownDeadline } from './runtime/shutdownDrain.js';
import { loadConfig } from './config/index.js';
import { AscendraStore } from './store/inMemoryStore.js';
import { createApp } from './app.js';
import { attachSocketServer } from './realtime/socketServer.js';
import { PostgresPersistence } from './database/postgresPersistence.js';
import { RedisCoordinator } from './database/redisCoordinator.js';
import { createRecoveryEmailSender } from './modules/auth/recoveryEmail.js';
import { BotEnginePool } from './modules/chess/botEnginePool.js';
import { createAdminSecurity } from './admin/security.js';
import { registerAdminOperations } from './admin/operations.js';
import { bindAdminAccess } from './admin/playerAccess.js';
import { RuntimeMetrics } from './admin/runtimeMetrics.js';
import { createEmailRecoveryMailer } from './admin/emailRecovery.js';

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

  const drain = new ShutdownDrain();
  const ensurePersisted = postgres ? () => drain.track(postgres.flushNow(store)) : undefined;
  const sendPasswordReset = createRecoveryEmailSender(process.env.RESEND_API_KEY, process.env.PASSWORD_RESET_FROM);
  const getHealthStatus = () => {
    const persistence = postgres ? postgres.healthStatus : 'in_memory_dev_mode';
    const realtime = redis.healthStatus;
    const healthy = isProd ? persistence === 'postgresql_connected' && realtime === 'redis_connected' : true;
    return { persistence, realtime, healthy };
  };
  const getStorageStats = postgres ? () => postgres.getStorageStats() : undefined;
  const runtimeMetrics = new RuntimeMetrics();
  let websocketConnections:()=>number|null=()=>null;
  const admin = createAdminSecurity({store,config,pool:postgres?.adminPool ?? null,ensurePersisted});
  await admin.initialize();
  bindAdminAccess(store,admin);
  const adminOps = registerAdminOperations(admin,store,{ensurePersisted,sendPasswordReset,emailRecoveryMailer:createEmailRecoveryMailer(process.env.RESEND_API_KEY,process.env.PASSWORD_RESET_FROM),getHealthStatus,getStorageStats,botEnginePool,redis,avatarStorage:postgres??undefined,getRuntimeMetrics:()=>runtimeMetrics.snapshot(websocketConnections())});
  await adminOps.ready;
  const app = createApp(store, config, {
    onMutate: onPersist, sendPasswordReset, ensurePersisted, botEnginePool, redis,
    getHealthStatus, getStorageStats, avatarStorage: postgres ?? undefined,
    admin, adminPublicRouter:adminOps.publicRouter, runtimeMetrics,
  });
  const server = http.createServer(drain.http(app));
  const realtimeShutdown = new AbortController();
  const io = attachSocketServer(server, store, config, {
    redis, onPersist, botEnginePool, shutdownSignal: realtimeShutdown.signal, ensurePersisted, drain,
  });
  websocketConnections = () => io.sockets.sockets.size;
  admin.onAccountRevoked = userId => store.onCredentialVersionChanged?.(userId);

  let shuttingDown = false;
  const shutdown = async () => {
    if (shuttingDown) return;
    shuttingDown = true;
    drain.begin();
    realtimeShutdown.abort();
    const httpClosed = closeHttp(server);
    // Close the underlying transports, not a namespace-level server
    // disconnect (which suppresses automatic client reconnect).
    io.engine.close();
    try {
      await withinShutdownDeadline((async () => {
        await httpClosed;
        await drain.wait();
        // Any accepted request or realtime action has finished, including
        // asynchronous work whose client disconnected before its response.
        await botEnginePool.close();
        await admin.close();
        if (postgres) await postgres.close(store);
        await redis.close();
      })(), 25_000);
      process.exit(0);
    } catch (err) {
      console.error('[Shutdown] Graceful drain failed:', err instanceof Error ? err.message : 'unknown');
      server.closeAllConnections();
      // A deadline/failure is NOT a successful final save. Do not close a
      // database under still-running handlers or promise durability.
      process.exit(1);
    }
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
