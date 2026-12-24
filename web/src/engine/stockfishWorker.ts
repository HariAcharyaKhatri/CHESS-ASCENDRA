import type { EngineScore } from '../chess/classifier';
import { normalizeWdlFromPerMille, type WdlProbability } from '../chess/wdlUtils';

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
 * Single-thread Stockfish WASM Web Worker wrapper.
 * Runs universally on GitHub Pages without COOP/COEP (`SharedArrayBuffer` not required).
 * NEVER instantiated or queried during active competitive online games!
 */
export class StockfishWorkerClient {
  private worker: Worker | null = null;
  private readyPromise: Promise<void> | null = null;
  private version = 'Stockfish WASM (single-thread)';
  private pendingResolve: ((res: SearchResult) => void) | null = null;
  private linesByPv = new Map<number, EngineLine>();
  private currentTurn: 'w' | 'b' = 'w';
  private searchStart = 0;
  private onLineCallback?: (lines: EngineLine[]) => void;

  get engineVersion(): string {
    return this.version;
  }

  async init(): Promise<void> {
    if (this.readyPromise) return this.readyPromise;
    this.readyPromise = new Promise<void>((resolve, reject) => {
      try {
        const w = new Worker('./engines/stockfish.js');
        this.worker = w;
        let readySeen = false;
        const timeout = setTimeout(() => {
          if (!readySeen) reject(new Error('Stockfish WASM initialization timed out.'));
        }, 18000);

        w.onmessage = (ev: MessageEvent) => {
          const line = typeof ev.data === 'string' ? ev.data : String(ev.data ?? '');
          if (line.startsWith('id name ')) {
            this.version = line.slice(8).trim();
          }
          if (line === 'uciok') {
            w.postMessage('setoption name UCI_ShowWDL value true');
            w.postMessage('isready');
          } else if (line === 'readyok' && !readySeen) {
            readySeen = true;
            clearTimeout(timeout);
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
          if (!readySeen) reject(new Error(e.message || 'Stockfish worker error'));
        };
        w.postMessage('uci');
      } catch (err) {
        reject(err);
      }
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
          // Convert side-to-move UCI score into fixed White-POV score!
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
      if (params.movetimeMs) {
        w.postMessage(`go movetime ${params.movetimeMs}`);
      } else {
        w.postMessage(`go depth ${params.depth ?? 10}`);
      }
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
    this.readyPromise = null;
  }
}
