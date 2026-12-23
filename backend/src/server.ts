import http from 'node:http';
import { loadConfig } from './config/index.js';
import { AscendraStore } from './store/inMemoryStore.js';
import { createApp } from './app.js';
import { attachSocketServer } from './realtime/socketServer.js';
import { PostgresPersistence } from './database/postgresPersistence.js';
import { RedisCoordinator } from './database/redisCoordinator.js';

async function bootstrap() {
  const config = loadConfig();
  const store = new AscendraStore(config);

  const postgres = config.databaseUrl ? new PostgresPersistence(config.databaseUrl) : null;
  const redis = new RedisCoordinator(config.redisUrl);

  if (postgres) {
    await postgres.initializeAndHydrate(store);
  }
  await redis.connect();

  const app = createApp(store, config);
  // Mark persistence dirty on mutating API calls for durable write-through
  if (postgres) {
    app.use((req, res, next) => {
      res.on('finish', () => {
        if (req.method !== 'GET' && res.statusCode < 400) {
          postgres.markDirty();
        }
      });
      next();
    });
  }

  const server = http.createServer(app);
  attachSocketServer(server, store, config);

  const shutdown = async () => {
    server.close();
    if (postgres) await postgres.close(store);
    await redis.close();
    process.exit(0);
  };
  process.on('SIGINT', () => void shutdown());
  process.on('SIGTERM', () => void shutdown());

  server.listen(config.port, () => {
    console.log(
      `Chess Ascendra backend listening on http://localhost:${config.port} (${config.registry.bots.length} bots loaded, db=${postgres ? 'postgresql' : 'in-memory-dev'}, redis=${redis.isDistributed ? 'redis' : 'in-memory-dev'})`,
    );
  });
}

bootstrap().catch((err) => {
  console.error('Fatal server startup error:', err);
  process.exit(1);
});
