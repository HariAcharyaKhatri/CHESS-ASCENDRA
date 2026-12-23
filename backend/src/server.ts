import http from 'node:http';
import { loadConfig } from './config/index.js';
import { AscendraStore } from './store/inMemoryStore.js';
import { createApp } from './app.js';
import { attachSocketServer } from './realtime/socketServer.js';

const config = loadConfig();
const store = new AscendraStore(config);
const app = createApp(store, config);
const server = http.createServer(app);
attachSocketServer(server, store, config);

server.listen(config.port, () => {
  console.log(
    `Chess Ascendra backend listening on http://localhost:${config.port} (${config.registry.bots.length} bots loaded, mode=${config.databaseUrl ? 'postgres' : 'in-memory-dev'})`,
  );
});
