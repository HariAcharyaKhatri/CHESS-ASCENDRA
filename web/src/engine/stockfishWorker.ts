import type { EngineScore } from '../chess/classifier';
import { normalizeWdlFromPerMille, type WdlProbability } from '../chess/wdlUtils';

export type EngineVariant = 'lite' | 'full';
export type AnalysisMode = 'quick' | 'full' | 'maximum';

export const FULL_ENGINE_URLS = {
  js: 'https://unpkg.com/stockfish@18.0.5/bin/stockfish-18-single.js',
  wasm: 'https://unpkg.com/stockfish@18.0.5/bin/stockfish-18-single.wasm',
  cacheName: 'ascendra-stockfish-full-v18',
};

export interface EngineLine {
  multipv: number;
  depth: number;
  seldepth?: number;
  nodes?: number;
  score: EngineScore; // White-POV!
  wdl?: WdlProbability;
  pv: string[];
}

export interface SearchResult {
  bestMove: string;
  lines: EngineLine[];
  depth: number;
  nodes: number;
  durationMs: number;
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
  private readyPromise: Promise<void> | null = null;
  private variant: EngineVariant;
  private activeVariant: EngineVariant = 'lite';
  private version = 'Stockfish 18 Lite WASM';
  private nnueId = 'stockfish-18-lite-single-embedded';
  private pendingResolve: ((res: SearchResult) => void) | null = null;
  private linesByPv = new Map<number, EngineLine>();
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

    this.onLoadProgress?.('Downloading Stockfish 18 Full NNUE (cached after first load)…', 5);
    const cache = typeof caches !== 'undefined' ? await caches.open(FULL_ENGINE_URLS.cacheName).catch(() => null) : null;

    const loadBytes = async (url: string, label: string): Promise<ArrayBuffer> => {
      if (cache) {
        const hit = await cache.match(url);
        if (hit) {
          this.onLoadProgress?.(`Loaded cached ${label}`, 50);
          return hit.arrayBuffer();
        }
      }
      const res = await fetch(url, { mode: 'cors' });
      if (!res.ok) throw new Error(`${label} HTTP ${res.status}`);
      const total = Number(res.headers.get('content-length') || 0);
      if (!res.body || total <= 0) {
        const reader = res.body?.getReader();
        if (!reader) {
          const buf = await res.arrayBuffer();
          if (cache) await cache.put(url, new Response(buf.slice(0), { headers: { 'Content-Type': res.headers.get('content-type') || 'application/octet-stream' } })).catch(() => {});
          return buf;
        }
        const chunks: Uint8Array[] = [];
        let received = 0;
        let lastEmit = 0;
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          if (value) {
            chunks.push(value);
            received += value.byteLength;
            if (Date.now() - lastEmit > 600) {
              lastEmit = Date.now();
              this.onLoadProgress?.(`Downloading ${label}: ${(received / 1048576).toFixed(1)} MB downloaded…`, null);
            }
          }
        }
        const out = new Uint8Array(received);
        let offset = 0;
        for (const c of chunks) { out.set(c, offset); offset += c.byteLength; }
        const buf = out.buffer;
        if (cache) await cache.put(url, new Response(buf.slice(0), { headers: { 'Content-Type': res.headers.get('content-type') || 'application/octet-stream' } })).catch(() => {});
        return buf;
      }
      const reader = res.body.getReader();
      const chunks: Uint8Array[] = [];
      let received = 0;
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        if (value) {
          chunks.push(value);
          received += value.byteLength;
          this.onLoadProgress?.(`Downloading ${label}: ${(received / 1048576).toFixed(1)} MB`, Math.min(95, Math.round((received / total) * 90)));
        }
      }
      const merged = new Uint8Array(received);
      let off = 0;
      for (const c of chunks) { merged.set(c, off); off += c.byteLength; }
      if (cache) {
        await cache.put(url, new Response(merged.buffer.slice(0), { headers: { 'Content-Type': res.headers.get('content-type') || 'application/octet-stream' } })).catch(() => {});
      }
      return merged.buffer;
    };

    const [jsBuf, wasmBuf] = await Promise.all([
      loadBytes(FULL_ENGINE_URLS.js, 'engine script'),
      loadBytes(FULL_ENGINE_URLS.wasm, 'Full NNUE WASM'),
    ]);
    const jsText = new TextDecoder().decode(jsBuf);
    const wasmBlobUrl = URL.createObjectURL(new Blob([wasmBuf], { type: 'application/wasm' }));
    // Override locateFile cleanly inside a same-origin Blob worker so cross-origin unpkg WASM boots offline from memory.
    const bootstrap = `self.Module = Object.assign(self.Module || {}, { locateFile: function(p){ if (p.endsWith('.wasm')) return '${wasmBlobUrl}'; return p; } });\n${jsText}`;
    const workerBlobUrl = URL.createObjectURL(new Blob([bootstrap], { type: 'application/javascript' }));
    this.blobUrl = workerBlobUrl;
    this.activeVariant = 'full';
    this.nnueId = 'stockfish-18-full-nnue-single';
    this.onLoadProgress?.('Initializing Stockfish 18 Full NNUE…', 98);
    return new Worker(workerBlobUrl);
  }

  async init(): Promise<void> {
    if (this.readyPromise) return this.readyPromise;
    this.readyPromise = new Promise<void>((resolve, reject) => {
      const boot = async (tryFull: boolean) => {
        let w: Worker;
        try {
          w = await this.spawnWorker(tryFull);
        } catch (err) {
          if (tryFull) {
            this.onLoadProgress?.('Full NNUE unavailable — falling back to Stockfish 18 Lite.', null);
            return boot(false);
          }
          return reject(err);
        }
        this.worker = w;
        let readySeen = false;
        const timeout = setTimeout(() => {
          if (!readySeen) {
            if (tryFull) { w.terminate(); this.onLoadProgress?.('Full NNUE timed out — falling back to Lite.', null); void boot(false); }
            else reject(new Error('Stockfish WASM initialization timed out.'));
          }
        }, tryFull ? 35000 : 18000);

        w.onmessage = (ev: MessageEvent) => {
          const line = typeof ev.data === 'string' ? ev.data : String(ev.data ?? '');
          if (line.startsWith('id name ')) {
            this.version = line.slice(8).trim();
          }
          if (line === 'uciok') {
            w.postMessage(`setoption name Hash value ${this.hashMb}`);
            w.postMessage('setoption name UCI_ShowWDL value true');
            w.postMessage('isready');
          } else if (line === 'readyok' && !readySeen) {
            readySeen = true;
            clearTimeout(timeout);
            this.onLoadProgress?.(`${this.version} ready (${this.activeVariant === 'full' ? 'Full NNUE' : 'Lite'})`, 100);
            resolve();
          } else if (line.startsWith('info ')) {
            this.handleInfo(line);
          } else if (line.startsWith('bestmove ')) {
            const parts = line.split(/\s+/);
            const bestMove = parts[1] ?? '';
            const res = this.pendingResolve;
            this.pendingResolve = null;
            if (res) {
              const sorted = [...this.linesByPv.values()].sort((a, b) => a.multipv - b.multipv);
              res({
                bestMove,
                lines: sorted,
                depth: sorted[0]?.depth ?? 0,
                nodes: sorted[0]?.nodes ?? 0,
                durationMs: Date.now() - this.searchStart,
              });
            }
          }
        };
        w.onerror = (e) => {
          clearTimeout(timeout);
          if (!readySeen) {
            if (tryFull) { w.terminate(); this.onLoadProgress?.('Full NNUE worker error — falling back to Lite.', null); void boot(false); }
            else reject(new Error(e.message || 'Stockfish worker error'));
          }
        };
        w.postMessage('uci');
      };
      void boot(this.variant === 'full');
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
      depth,
      seldepth,
      nodes,
      score,
      wdl: rawWdl ? normalizeWdlFromPerMille(rawWdl, this.currentTurn) : undefined,
      pv,
    };
    this.linesByPv.set(multipv, entry);
    this.onLineCallback?.([...this.linesByPv.values()].sort((a, b) => a.multipv - b.multipv));
  }

  async analyze(params: {
    fen: string;
    depth?: number;
    movetimeMs?: number;
    multipv?: number;
    skillLevel?: number;
    onLine?: (lines: EngineLine[]) => void;
  }): Promise<SearchResult> {
    await this.init();
    this.stop();
    const w = this.worker!;
    this.currentTurn = params.fen.split(' ')[1] === 'b' ? 'b' : 'w';
    this.linesByPv.clear();
    this.onLineCallback = params.onLine;
    this.searchStart = Date.now();

    return new Promise<SearchResult>((resolve) => {
      this.pendingResolve = resolve;
      w.postMessage(`setoption name MultiPV value ${params.multipv ?? 1}`);
      if (params.skillLevel !== undefined) {
        w.postMessage(`setoption name Skill Level value ${Math.max(0, Math.min(20, params.skillLevel))}`);
      } else {
        w.postMessage('setoption name Skill Level value 20');
      }
      w.postMessage(`position fen ${params.fen}`);
      if (params.movetimeMs) w.postMessage(`go movetime ${params.movetimeMs}`);
      else w.postMessage(`go depth ${params.depth ?? 10}`);
    });
  }

  stop(): void {
    if (this.worker && this.pendingResolve) {
      this.worker.postMessage('stop');
      this.pendingResolve = null;
    }
  }

  dispose(): void {
    this.stop();
    this.worker?.terminate();
    this.worker = null;
    if (this.blobUrl) { URL.revokeObjectURL(this.blobUrl); this.blobUrl = null; }
    this.readyPromise = null;
  }
}
