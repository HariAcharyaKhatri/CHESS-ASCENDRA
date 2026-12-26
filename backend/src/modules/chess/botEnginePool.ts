import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Worker } from 'node:worker_threads';
import {
  evaluateWhiteCp,
  selectBotMoveDetailed,
  type BotMoveOptions,
  type BotMoveTelemetry,
} from './botEngine.js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

export interface EngineBusyError extends Error {
  code: 'ENGINE_BUSY';
}

interface QueuedTask {
  id: number;
  kind: 'move' | 'eval';
  fen: string;
  targetElo: number;
  options?: BotMoveOptions;
  enqueuedAt: number;
  resolve: (value: unknown) => void;
  reject: (err: unknown) => void;
  signal?: AbortSignal;
  abortHandler?: () => void;
}

interface WorkerSlot {
  worker: Worker;
  busy: boolean;
  currentTask: QueuedTask | null;
  timer: NodeJS.Timeout | null;
}

export interface BotEnginePoolMetrics {
  mode: 'worker_threads' | 'in_process_fallback';
  maxWorkers: number;
  maxQueue: number;
  activeSearches: number;
  queuedSearches: number;
  completedSearches: number;
  rejectedBusy: number;
  timeouts: number;
  workerRestarts: number;
  avgLatencyMs: number;
  p95LatencyMs: number;
  maxNodesSeen: number;
  lastDepth: number;
}

/**
 * Bounded worker-thread pool for server-authoritative campaign bot moves.
 * Keeps live human Socket.IO multiplayer responsive on constrained free hosting
 * by enforcing strict concurrency, queue caps (backpressure), and search timeouts.
 */
export class BotEnginePool {
  private readonly maxWorkers: number;
  private readonly maxQueue: number;
  private readonly hardTimeoutMs: number;
  private readonly workerScriptPath: string | null;
  private readonly slots: WorkerSlot[] = [];
  private readonly queue: QueuedTask[] = [];
  private nextId = 1;
  private closed = false;
  private inProcessActive = 0;

  // Bounded telemetry window (last 128 searches)
  private readonly latencies: number[] = [];
  private completedSearches = 0;
  private rejectedBusy = 0;
  private timeouts = 0;
  private workerRestarts = 0;
  private maxNodesSeen = 0;
  private lastDepth = 0;

  constructor(opts: {
    maxWorkers?: number;
    maxQueue?: number;
    hardTimeoutMs?: number;
    forceInProcess?: boolean;
  } = {}) {
    const envWorkers = Number.parseInt(process.env.BOT_ENGINE_WORKERS ?? '', 10);
    const defaultWorkers = os.cpus().length >= 4 ? 2 : 1;
    this.maxWorkers = Math.max(1, Math.min(4, opts.maxWorkers ?? (Number.isFinite(envWorkers) ? envWorkers : defaultWorkers)));
    this.maxQueue = Math.max(1, Math.min(128, opts.maxQueue ?? 24));
    this.hardTimeoutMs = Math.max(250, Math.min(5000, opts.hardTimeoutMs ?? 2500));

    const compiledPath = path.join(__dirname, 'botWorker.js');
    this.workerScriptPath = !opts.forceInProcess && fs.existsSync(compiledPath) ? compiledPath : null;
  }

  private ensureWorkerSlot(): WorkerSlot | null {
    if (!this.workerScriptPath || this.closed) return null;
    while (this.slots.length < this.maxWorkers) {
      this.slots.push(this.spawnSlot());
    }
    return this.slots.find((s) => !s.busy) ?? null;
  }

  private spawnSlot(): WorkerSlot {
    const worker = new Worker(this.workerScriptPath!);
    const slot: WorkerSlot = { worker, busy: false, currentTask: null, timer: null };

    worker.on('message', (msg: { id: number; ok: boolean; result?: unknown; error?: string }) => {
      const task = slot.currentTask;
      if (!task || task.id !== msg.id) return;
      this.finishSlot(slot, task, msg.ok ? { ok: true, result: msg.result } : { ok: false, error: msg.error ?? 'Worker error' });
    });

    worker.on('error', (err) => {
      this.retireSlot(slot, err.message);
    });

    worker.on('exit', (code) => {
      if (this.closed) return;
      this.retireSlot(slot, `Worker exited with code ${code}`);
    });

    worker.unref?.();
    return slot;
  }

  // Replace a failed worker BEFORE pumping queued work. Marking it idle first
  // allows a queued search to be posted to a terminating worker and lost.
  private retireSlot(dead: WorkerSlot, reason: string): void {
    const idx = this.slots.indexOf(dead);
    if (idx === -1 || this.closed) return;
    if (dead.timer) {
      clearTimeout(dead.timer);
      dead.timer = null;
    }
    const task = dead.currentTask;
    dead.currentTask = null;
    dead.busy = false;
    if (task?.signal && task.abortHandler) task.signal.removeEventListener('abort', task.abortHandler);
    this.workerRestarts += 1;
    this.slots[idx] = this.spawnSlot();
    void dead.worker.terminate();
    task?.reject(new Error(reason));
    this.pump();
  }

  private recordTelemetry(latencyMs: number, result?: unknown): void {
    this.completedSearches += 1;
    this.latencies.push(latencyMs);
    if (this.latencies.length > 128) this.latencies.shift();
    if (result && typeof result === 'object' && 'nodes' in result && 'depth' in result) {
      const t = result as BotMoveTelemetry;
      if (t.nodes > this.maxNodesSeen) this.maxNodesSeen = t.nodes;
      this.lastDepth = t.depth;
    }
  }

  private finishSlot(
    slot: WorkerSlot,
    task: QueuedTask,
    outcome: { ok: true; result: unknown } | { ok: false; error: string },
  ): void {
    if (slot.timer) {
      clearTimeout(slot.timer);
      slot.timer = null;
    }
    if (task.signal && task.abortHandler) {
      task.signal.removeEventListener('abort', task.abortHandler);
    }
    slot.busy = false;
    slot.currentTask = null;
    if (outcome.ok) {
      this.recordTelemetry(Date.now() - task.enqueuedAt, outcome.result);
      task.resolve(outcome.result);
    } else {
      task.reject(new Error(outcome.error));
    }
    this.pump();
  }

  private pump(): void {
    if (this.closed) return;
    while (this.queue.length > 0) {
      if (this.workerScriptPath) {
        const slot = this.ensureWorkerSlot();
        if (!slot) return;
        const task = this.queue.shift()!;
        if (task.signal?.aborted) {
          task.reject(new Error('Search cancelled'));
          continue;
        }
        slot.busy = true;
        slot.currentTask = task;
        slot.timer = setTimeout(() => {
          this.timeouts += 1;
          if (!slot.currentTask) return;
          this.retireSlot(slot, 'Bot search timed out');
        }, this.hardTimeoutMs);
        slot.timer.unref?.();
        slot.worker.postMessage(
          task.kind === 'move'
            ? { id: task.id, kind: 'move', fen: task.fen, targetElo: task.targetElo, options: task.options }
            : { id: task.id, kind: 'eval', fen: task.fen, maxTimeMs: task.options?.maxTimeMs ?? 100 },
        );
      } else {
        if (this.inProcessActive >= this.maxWorkers) return;
        const task = this.queue.shift()!;
        if (task.signal?.aborted) {
          task.reject(new Error('Search cancelled'));
          continue;
        }
        this.inProcessActive += 1;
        setImmediate(() => {
          try {
            if (task.signal?.aborted) {
              task.reject(new Error('Search cancelled'));
              return;
            }
            const result =
              task.kind === 'move'
                ? selectBotMoveDetailed(task.fen, task.targetElo, task.options)
                : evaluateWhiteCp(task.fen, task.options?.maxTimeMs ?? 100);
            this.recordTelemetry(Date.now() - task.enqueuedAt, result);
            task.resolve(result);
          } catch (err) {
            task.reject(err);
          } finally {
            if (task.signal && task.abortHandler) {
              task.signal.removeEventListener('abort', task.abortHandler);
            }
            this.inProcessActive -= 1;
            this.pump();
          }
        });
      }
    }
  }

  private enqueue<T>(
    kind: 'move' | 'eval',
    fen: string,
    targetElo: number,
    options?: BotMoveOptions,
    signal?: AbortSignal,
  ): Promise<T> {
    if (this.closed) {
      return Promise.reject(new Error('Bot engine pool is shut down'));
    }
    if (this.queue.length >= this.maxQueue) {
      this.rejectedBusy += 1;
      const err = new Error('Bot engine is busy; please retry your move shortly.') as EngineBusyError;
      err.code = 'ENGINE_BUSY';
      return Promise.reject(err);
    }
    return new Promise<T>((resolve, reject) => {
      const task: QueuedTask = {
        id: this.nextId++,
        kind,
        fen,
        targetElo,
        options,
        enqueuedAt: Date.now(),
        resolve: resolve as (v: unknown) => void,
        reject,
        signal,
      };
      if (signal) {
        if (signal.aborted) {
          reject(new Error('Search cancelled'));
          return;
        }
        task.abortHandler = () => {
          const qi = this.queue.indexOf(task);
          if (qi !== -1) {
            this.queue.splice(qi, 1);
            reject(new Error('Search cancelled'));
          }
        };
        signal.addEventListener('abort', task.abortHandler, { once: true });
      }
      this.queue.push(task);
      this.pump();
    });
  }

  public async selectMove(
    fen: string,
    targetElo: number,
    options?: BotMoveOptions,
    signal?: AbortSignal,
  ): Promise<BotMoveTelemetry | null> {
    return this.enqueue<BotMoveTelemetry | null>('move', fen, targetElo, options, signal);
  }

  public async evaluateWhiteCp(fen: string, maxTimeMs = 100, signal?: AbortSignal): Promise<number> {
    return this.enqueue<number>('eval', fen, 1600, { maxTimeMs }, signal);
  }

  public getMetrics(): BotEnginePoolMetrics {
    const active = this.workerScriptPath
      ? this.slots.filter((s) => s.busy).length
      : this.inProcessActive;
    const sorted = [...this.latencies].sort((a, b) => a - b);
    const avg = sorted.length ? Math.round(sorted.reduce((a, b) => a + b, 0) / sorted.length) : 0;
    const p95 = sorted.length ? sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * 0.95))] : 0;
    return {
      mode: this.workerScriptPath ? 'worker_threads' : 'in_process_fallback',
      maxWorkers: this.maxWorkers,
      maxQueue: this.maxQueue,
      activeSearches: active,
      queuedSearches: this.queue.length,
      completedSearches: this.completedSearches,
      rejectedBusy: this.rejectedBusy,
      timeouts: this.timeouts,
      workerRestarts: this.workerRestarts,
      avgLatencyMs: avg,
      p95LatencyMs: p95,
      maxNodesSeen: this.maxNodesSeen,
      lastDepth: this.lastDepth,
    };
  }

  public async close(): Promise<void> {
    this.closed = true;
    while (this.queue.length > 0) {
      const t = this.queue.shift()!;
      t.reject(new Error('Bot engine pool closing'));
    }
    const workers = this.slots.splice(0, this.slots.length);
    await Promise.all(
      workers.map(async (s) => {
        if (s.timer) clearTimeout(s.timer);
        await s.worker.terminate();
      }),
    );
  }
}
