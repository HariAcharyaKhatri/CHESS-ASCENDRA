import { parentPort } from 'node:worker_threads';
import { evaluateWhiteCp, selectBotMoveDetailed, type BotMoveOptions } from './botEngine.js';

type WorkerRequest =
  | { id: number; kind: 'move'; fen: string; targetElo: number; options?: BotMoveOptions }
  | { id: number; kind: 'eval'; fen: string; maxTimeMs?: number };

if (parentPort) {
  parentPort.on('message', (msg: WorkerRequest) => {
    try {
      if (msg.kind === 'move') {
        const result = selectBotMoveDetailed(msg.fen, msg.targetElo, msg.options);
        parentPort!.postMessage({ id: msg.id, ok: true, result });
      } else {
        const result = evaluateWhiteCp(msg.fen, msg.maxTimeMs);
        parentPort!.postMessage({ id: msg.id, ok: true, result });
      }
    } catch (err) {
      parentPort!.postMessage({
        id: msg.id,
        ok: false,
        error: err instanceof Error ? err.message : String(err),
      });
    }
  });
}
