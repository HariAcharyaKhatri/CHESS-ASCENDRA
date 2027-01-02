import type { EngineScore } from '../chess/classifier';
import { normalizeWdlFromPerMille, type WdlProbability } from '../chess/wdlUtils';

export type EngineVariant = 'lite' | 'full';
export type AnalysisMode = 'quick' | 'full' | 'maximum';

export const FULL_ENGINE_URLS = {
  js: 'https://unpkg.com/stockfish@18.0.5/bin/stockfish-18-single.js',
  wasm: 'https://unpkg.com/stockfish@18.0.5/bin/stockfish-18-single.wasm',
  cacheName: 'ascendra-stockfish-full-v18',
};

// Share concurrent full-engine downloads in this tab. CacheStorage persists across
// visits; no permanent JS ArrayBuffers retain the 108 MiB binary after boot.
const fullAssetLoads = new Map<string, Promise<Blob>>();
const cacheReads = new Map<string, Promise<{ cache: Cache; hit: Blob | null } | null>>();
const cacheWrites = new Map<string, Promise<void>>();
const CACHE_READ_TIMEOUT_MS = 2_000;

function readCachedAsset(url: string): Promise<{ cache: Cache; hit: Blob | null } | null> {
  if (typeof caches === 'undefined') return Promise.resolve(null);
  const existing = cacheReads.get(url);
  if (existing) return existing;
  const read = (async () => {
    try {
      const cache = await caches.open(FULL_ENGINE_URLS.cacheName);
      const response = await cache.match(url);
      return { cache, hit: response ? await response.blob() : null };
    } catch {
      return null;
    }
  })().finally(() => cacheReads.delete(url));
  // CacheStorage has no abort signal. Keep one underlying operation per URL,
  // even after a caller's deadline, to avoid piling up stuck requests.
  cacheReads.set(url, read);
  return read;
}

async function cacheLookup(url: string): Promise<{ cache: Cache; hit: Blob | null } | null> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      readCachedAsset(url),
      new Promise<null>(resolve => { timer = setTimeout(() => resolve(null), CACHE_READ_TIMEOUT_MS); }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

function saveCachedAsset(cache: Cache, url: string, blob: Blob): void {
  if (cacheWrites.has(url)) return;
  // Caching downloaded bytes is optional: a blocked storage write must never
  // delay worker creation or accumulate another large response on every retry.
  const write = (async () => {
    try {
      await cache.put(url, new Response(blob, { headers: { 'Content-Type': blob.type } }));
    } catch {
      // Quota, private browsing and other storage failures are non-fatal.
    }
  })().finally(() => cacheWrites.delete(url));
  cacheWrites.set(url, write);
}

export function loadFullEngineAsset(url: string): Promise<Blob> {
  const existing = fullAssetLoads.get(url);
  if (existing) return existing;
  const promise = (async () => {
    const cached = await cacheLookup(url);
    if (cached?.hit) return cached.hit;
    const res = await fetch(url, { mode: 'cors', signal: AbortSignal.timeout(120_000) });
    if (!res.ok) throw new Error(`Engine asset HTTP ${res.status}`);
    const blob = await res.blob();
    if (cached) saveCachedAsset(cached.cache, url, blob);
    return blob;
  })().finally(() => fullAssetLoads.delete(url));
  fullAssetLoads.set(url, promise);
  return promise;
}

export interface EngineLine {
  multipv: number;
  depth: number;
  seldepth?: number;
  nodes?: number;
  score: EngineScore; // White-POV!
  bound?: 'lower' | 'upper'; // UCI aspiration bound is not an exact score
  wdl?: WdlProbability;
  pv: string[];
}

export interface SearchResult {
  bestMove: string;
  lines: EngineLine[];
  depth: number;
  nodes: number;
  durationMs: number;
  /** Exact PV snapshots retained by completed iteration for comparable reviews. */
  exactLinesByDepth?: EngineLine[];
}

/**
 * Dual-variant Stockfish 18 WASM Web Worker wrapper.
 * - `lite`: Local bundled Stockfish 18 Lite single-thread (7.29 MB, instant, zero external download).
 * - `full`: Lazy-loaded Stockfish 18 Full NNUE (~113 MB via CORS-enabled unpkg CDN + CacheStorage),
 *   gracefully falls back to `lite` if unavailable/offline/blocked/OOM.
 * NEVER downloaded on homepage load and NEVER used during active competitive games.
 */
export class StockfishWorkerClient {
  private worker: Worker | null = null;
  private blobUrl: string | null = null;
  private wasmBlobUrl: string | null = null;
  private disposed = false;
  private readyPromise: Promise<void> | null = null;
  private initReject: ((err: Error) => void) | null = null;
  private pendingReject: ((err: Error) => void) | null = null;
  private stopPromise: Promise<void> | null = null;
  private stopped: (() => void) | null = null;
  private searchGeneration = 0;
  private variant: EngineVariant;
  private activeVariant: EngineVariant = 'lite';
  private version = 'Stockfish 18 Lite WASM';
  private nnueId = 'stockfish-18-lite-single-embedded';
  private pendingResolve: ((res: SearchResult) => void) | null = null;
  private linesByPv = new Map<number, EngineLine>();
  private exactLinesByDepth = new Map<string, EngineLine>();
  private resetReady: (() => void) | null = null;
  private resetReject: ((e: Error) => void) | null = null;
  private searchTimer: ReturnType<typeof setTimeout> | null = null;
  private initTimer: ReturnType<typeof setTimeout> | null = null;
  private currentTurn: 'w' | 'b' = 'w';
  private searchStart = 0;
  private onLineCallback?: (lines: EngineLine[]) => void;
  private onLoadProgress?: (msg: string, pct: number | null) => void;
  private hashMb = 16;

  constructor(variant: EngineVariant = 'lite', opts?: { hashMb?: number; onLoadProgress?: (msg: string, pct: number | null) => void }) {
    this.variant = variant;
    this.hashMb = opts?.hashMb ?? (variant === 'full' ? 64 : 16);
    this.onLoadProgress = opts?.onLoadProgress;
  }

  get engineVersion(): string { return this.version; }
  get engineVariant(): EngineVariant { return this.activeVariant; }
  get nnueNetworkId(): string { return this.nnueId; }

  private async spawnWorker(useFull: boolean): Promise<Worker> {
    if (!useFull) {
      this.activeVariant = 'lite';
      this.nnueId = 'stockfish-18-lite-single-embedded';
      return new Worker('./engines/stockfish.js');
    }

    this.onLoadProgress?.('Loading Full NNUE (108 MiB on first download; cached afterward)…', null);
    const [jsBlob, wasmBlob] = await Promise.all([
      loadFullEngineAsset(FULL_ENGINE_URLS.js),
      loadFullEngineAsset(FULL_ENGINE_URLS.wasm),
    ]);
    if (this.disposed) throw new Error('CANCELLED');
    this.blobUrl = URL.createObjectURL(jsBlob);
    this.wasmBlobUrl = URL.createObjectURL(new Blob([wasmBlob], { type: 'application/wasm' }));
    this.activeVariant = 'full';
    this.nnueId = 'stockfish-18-full-nnue-single';
    this.onLoadProgress?.('Initializing Stockfish 18 Full NNUE…', 98);
    // The packaged Stockfish.js 18 worker resolves WASM via location.hash.
    // A Module.locateFile override is ignored by its private bootstrap.
    return new Worker(`${this.blobUrl}#${encodeURIComponent(this.wasmBlobUrl)}`);
  }

  private releaseBlobUrls(): void {
    if (this.blobUrl) { URL.revokeObjectURL(this.blobUrl); this.blobUrl = null; }
    if (this.wasmBlobUrl) { URL.revokeObjectURL(this.wasmBlobUrl); this.wasmBlobUrl = null; }
  }

  /** A silent or crashed worker must never be reused: outstanding UCI
   * messages could otherwise satisfy a new search. */
  private invalidateWorker(error: Error): void {
    if (this.initTimer) clearTimeout(this.initTimer);
    this.initTimer = null;
    if (this.searchTimer) clearTimeout(this.searchTimer);
    this.searchTimer = null;
    this.worker?.terminate();
    this.worker = null;
    this.releaseBlobUrls();
    this.readyPromise = null;
    this.initReject?.(error);
    this.initReject = null;
    this.resetReject?.(error);
    this.pendingReject?.(error);
    this.pendingResolve = null;
    this.pendingReject = null;
    this.stopped?.();
  }

  async init(): Promise<void> {
    if (this.disposed) throw new Error('CANCELLED');
    if (this.readyPromise) return this.readyPromise;
    this.readyPromise = new Promise<void>((resolve, reject) => {
      this.initReject = reject;
      const boot = async (tryFull: boolean) => {
        let w: Worker;
        try {
          w = await this.spawnWorker(tryFull);
        } catch (err) {
          if (tryFull && !this.disposed) {
            this.releaseBlobUrls();
            this.onLoadProgress?.('Full NNUE unavailable — falling back to Stockfish 18 Lite.', null);
            return boot(false);
          }
          return reject(err);
        }
        if (this.disposed) { w.terminate(); this.releaseBlobUrls(); return reject(new Error('CANCELLED')); }
        this.worker = w;
        let readySeen = false;
        const timeout = this.initTimer = setTimeout(() => {
          if (!readySeen && !this.disposed && this.worker === w) {
            if (tryFull) { this.worker = null; w.terminate(); this.releaseBlobUrls(); this.onLoadProgress?.('Full NNUE timed out — falling back to Lite.', null); void boot(false).catch(reject); }
            else this.invalidateWorker(new Error('Stockfish WASM initialization timed out.'));
          }
        }, tryFull ? 35000 : 18000);

        w.onmessage = (ev: MessageEvent) => {
          if (this.disposed || this.worker !== w) return;
          const line = typeof ev.data === 'string' ? ev.data : String(ev.data ?? '');
          if (line.startsWith('id name ')) {
            this.version = line.slice(8).trim();
          }
          if (line === 'uciok') {
            try {
              w.postMessage(`setoption name Hash value ${this.hashMb}`);
              w.postMessage('setoption name UCI_ShowWDL value true');
              w.postMessage('isready');
            } catch (err) { this.invalidateWorker(new Error(String(err))); }
          } else if (line === 'readyok' && !readySeen) {
            readySeen = true;
            clearTimeout(timeout);
            this.initTimer = null;
            this.onLoadProgress?.(`${this.version} ready (${this.activeVariant === 'full' ? 'Full NNUE' : 'Lite'})`, 100);
            this.initReject = null;
            resolve();
          } else if (line === 'readyok' && this.resetReady) {
            this.resetReady();
          } else if (line.startsWith('info ')) {
            if (this.pendingResolve) this.handleInfo(line);
          } else if (line.startsWith('bestmove ')) {
            if (this.stopped) { this.stopped(); return; }
            const parts = line.split(/\s+/);
            const bestMove = parts[1] ?? '';
            if (this.searchTimer) clearTimeout(this.searchTimer);
            this.searchTimer = null;
            const res = this.pendingResolve;
            this.pendingResolve = null;
            this.pendingReject = null;
            if (res) {
              const sorted = [...this.linesByPv.values()].sort((a, b) => a.multipv - b.multipv);
              res({
                bestMove,
                lines: sorted,
                depth: sorted[0]?.depth ?? 0,
                nodes: sorted[0]?.nodes ?? 0,
                durationMs: Date.now() - this.searchStart,
                exactLinesByDepth: [...this.exactLinesByDepth.values()],
              });
            }
          }
        };
        w.onerror = (e) => {
          clearTimeout(timeout);
          if (!readySeen && !this.disposed && this.worker === w) {
            if (tryFull) { this.worker = null; w.terminate(); this.releaseBlobUrls(); this.onLoadProgress?.('Full NNUE worker error — falling back to Lite.', null); void boot(false).catch(reject); }
            else this.invalidateWorker(new Error(e.message || 'Stockfish worker error'));
          } else if (!this.disposed && this.worker === w) {
            this.invalidateWorker(new Error(e.message || 'Stockfish worker error'));
          }
        };
        w.postMessage('uci');
      };
      void boot(this.variant === 'full').catch(err => reject(err));
    }).catch(err => {
      this.invalidateWorker(err instanceof Error ? err : new Error(String(err)));
      throw err;
    });
    return this.readyPromise;
  }

  private handleInfo(line: string): void {
    const tokens = line.split(/\s+/);
    let depth = 0;
    let seldepth: number | undefined;
    let multipv = 1;
    let nodes: number | undefined;
    let score: EngineScore | null = null;
    let rawWdl: [number, number, number] | null = null;
    const pv: string[] = [];

    for (let i = 1; i < tokens.length; i++) {
      const t = tokens[i];
      if (t === 'depth') depth = parseInt(tokens[++i], 10) || 0;
      else if (t === 'seldepth') seldepth = parseInt(tokens[++i], 10) || undefined;
      else if (t === 'multipv') multipv = parseInt(tokens[++i], 10) || 1;
      else if (t === 'nodes') nodes = parseInt(tokens[++i], 10) || undefined;
      else if (t === 'score') {
        const type = tokens[++i];
        const val = parseInt(tokens[++i], 10);
        if ((type === 'cp' || type === 'mate') && Number.isFinite(val)) {
          const povVal = this.currentTurn === 'w' ? val : -val;
          score = { type, value: povVal };
        }
      } else if (t === 'wdl') {
        const w = parseInt(tokens[++i], 10);
        const d = parseInt(tokens[++i], 10);
        const l = parseInt(tokens[++i], 10);
        if (Number.isFinite(w) && Number.isFinite(d) && Number.isFinite(l)) rawWdl = [w, d, l];
      } else if (t === 'pv') {
        for (let j = i + 1; j < tokens.length; j++) pv.push(tokens[j]);
        break;
      }
    }

    if (!score || depth === 0) return;
    const entry: EngineLine = {
      multipv,
      bound: tokens.includes('lowerbound') ? 'lower' : tokens.includes('upperbound') ? 'upper' : undefined,
      depth,
      seldepth,
      nodes,
      score,
      wdl: rawWdl ? normalizeWdlFromPerMille(rawWdl, this.currentTurn) : undefined,
      pv,
    };
    this.linesByPv.set(multipv, entry);
    if (!entry.bound && entry.pv.length) this.exactLinesByDepth.set(`${depth}:${multipv}`, entry);
    this.onLineCallback?.([...this.linesByPv.values()].sort((a, b) => a.multipv - b.multipv));
  }

  async analyze(params: {
    fen: string;
    /** Full replay lets Stockfish detect repetition and preserve root history. */
    initialFen?: string;
    history?: readonly string[];
    depth?: number;
    movetimeMs?: number;
    multipv?: number;
    skillLevel?: number;
    limitElo?: number;
    nodes?: number;
    searchmoves?: string[];
    resetHash?: boolean;
    onLine?: (lines: EngineLine[]) => void;
  }): Promise<SearchResult> {
    const generation = ++this.searchGeneration;
    await this.init();
    if (generation !== this.searchGeneration || this.disposed) throw new Error('CANCELLED');
    await this.cancelSearch();
    if (generation !== this.searchGeneration || this.disposed) throw new Error('CANCELLED');
    if (this.resetReady) this.invalidateWorker(new Error('CANCELLED'));
    await this.init();
    if (generation !== this.searchGeneration || this.disposed) throw new Error('CANCELLED');
    const w = this.worker!;
    this.currentTurn = params.fen.split(' ')[1] === 'b' ? 'b' : 'w';
    this.linesByPv.clear();
    this.exactLinesByDepth.clear();
    this.onLineCallback = params.onLine;
    this.searchStart = Date.now();

    try {
      if (params.resetHash) w.postMessage('ucinewgame');
      w.postMessage(`setoption name MultiPV value ${params.multipv ?? 1}`);
      w.postMessage(`setoption name Skill Level value ${Math.max(0, Math.min(20,params.skillLevel ?? 20))}`);
      w.postMessage(`setoption name UCI_LimitStrength value ${params.limitElo == null ? 'false' : 'true'}`);
      if (params.limitElo != null) w.postMessage(`setoption name UCI_Elo value ${Math.max(1320, Math.min(3190, params.limitElo))}`);
    } catch (err) { this.invalidateWorker(new Error(String(err))); throw err; }
    if (params.resetHash) {
      await new Promise<void>((resolve, reject) => {
        const timer = setTimeout(() => this.invalidateWorker(new Error('Stockfish readiness timed out.')), 10_000);
        const clear = () => { clearTimeout(timer); this.resetReady = null; this.resetReject = null; };
        this.resetReady = () => { clear(); resolve(); };
        this.resetReject = err => { clear(); reject(err); };
        try { w.postMessage('isready'); } catch (err) { this.invalidateWorker(new Error(String(err))); }
      });
      if (generation !== this.searchGeneration || this.disposed) throw new Error('CANCELLED');
    }
    return new Promise<SearchResult>((resolve, reject) => {
      this.pendingResolve = resolve;
      this.pendingReject = reject;
      this.searchTimer = setTimeout(() => this.invalidateWorker(new Error('Stockfish search timed out.')),
        params.movetimeMs ? Math.max(15_000, params.movetimeMs + 10_000) : 120_000);
      try {
      w.postMessage(`position fen ${params.initialFen ?? params.fen}${params.history?.length ? ` moves ${params.history.join(' ')}` : ''}`);
      if (params.movetimeMs) w.postMessage(`go movetime ${params.movetimeMs}${params.depth ? ` depth ${params.depth}` : ''}`);
      else w.postMessage(`go depth ${params.depth ?? 10}${params.nodes ? ` nodes ${Math.floor(params.nodes)}` : ''}${params.searchmoves?.length ? ` searchmoves ${params.searchmoves.join(' ')}` : ''}`);
      } catch (err) { this.invalidateWorker(new Error(String(err))); }
    });
  }

  private cancelSearch(): Promise<void> {
    if (this.stopPromise) return this.stopPromise;
    if (!this.worker || !this.pendingResolve) return Promise.resolve();
    const worker = this.worker;
    if (this.searchTimer) clearTimeout(this.searchTimer);
    this.searchTimer = null;
    this.pendingResolve = null;
    this.pendingReject?.(new Error('CANCELLED'));
    this.pendingReject = null;
    // UCI emits bestmove after stop. Wait for that message so an older search
    // cannot satisfy the next promise or put obsolete PVs on the board.
    this.stopPromise = new Promise<void>(resolve => {
      const timer = setTimeout(() => this.invalidateWorker(new Error('Stockfish stop timed out.')), 5_000);
      this.stopped = () => {
        clearTimeout(timer);
        this.stopped = null;
        this.stopPromise = null;
        resolve();
      };
      try { worker.postMessage('stop'); } catch (err) { queueMicrotask(() => this.invalidateWorker(new Error(String(err)))); }
    });
    return this.stopPromise;
  }

  stop(): void {
    this.searchGeneration++;
    if (this.resetReady) this.invalidateWorker(new Error('CANCELLED'));
    void this.cancelSearch();
  }

  dispose(): void {
    this.disposed = true;
    this.searchGeneration++;
    this.invalidateWorker(new Error('CANCELLED'));
  }
}
