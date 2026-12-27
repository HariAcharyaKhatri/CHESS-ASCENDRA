import { Chess, type Square } from 'chess.js';
import { apiRequest, getStoredToken } from './api';
import { StockfishWorkerClient, type SearchResult } from '../engine/stockfishWorker';
import {
  classifyReviewedMove,
  detectOpeningFromSan,
  loadOpenings,
  type EngineScore,
  type MoveLabel,
} from '../chess/classifier';
import { aggregateMetricsByMode, scoreToCentipawns } from '../chess/accuracyCore.mjs';
import { replayVariation } from '../chess/variation';
import { estimateWdlFromCp } from '../chess/wdlUtils';

export const REVIEW_PROFILES = {
  normal: { variant: 'lite', depth: 8, multipv: 2, hashMb: 16 },
  full: { variant: 'full', depth: 20, multipv: 2, hashMb: 64 },
} as const;

// Keep foreground review and opportunistic background work from competing for CPU.
let foregroundReviews = 0;
export function beginForegroundReview(): () => void {
  foregroundReviews++;
  let ended = false;
  return () => { if (!ended) { ended = true; foregroundReviews = Math.max(0, foregroundReviews - 1); } };
}
export function hasForegroundReview(): boolean { return foregroundReviews > 0; }

const PIECE_VALUES: Record<string, number> = { p: 1, n: 3, b: 3, r: 5, q: 9, k: 0 };

/**
 * Matches backend `computeCanonicalPgnHash(initialFen, uciMoves)` byte-for-byte!
 * (`sha256("${initialFen.trim()}|${uciMoves.join(' ').toLowerCase()}")`)
 */
export async function computeCanonicalPgnHash(initialFen: string, uciMoves: string[]): Promise<string> {
  const canonical = `${initialFen.trim()}|${uciMoves.map((m) => m.trim().toLowerCase()).join(' ')}`;
  const data = new TextEncoder().encode(canonical);
  const digest = await crypto.subtle.digest('SHA-256', data);
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

/**
 * Real tactical sacrifice detector (replaces old bug that tagged every piece capture as Brilliant!).
 * True sacrifice requires offering net material >= 2 points (e.g. knight/bishop/rook/queen left
 * attacked by a cheaper piece or sacrificed on a square defended by a lower-value piece).
 */
export function isTrueMaterialSacrifice(fenBefore: string, fenAfter: string, move: { from: string; to: string; piece: string; captured?: string }): boolean {
  const movedVal = PIECE_VALUES[move.piece] ?? 0;
  if (movedVal < 3) return false; // Pawns/kings aren't piece sacrifices here.
  const capVal = move.captured ? (PIECE_VALUES[move.captured] ?? 0) : 0;
  const gAfter = new Chess(fenAfter);
  const targetSq = move.to as Square;

  // Check if opponent can capture our moved piece with a piece of lower value (or undefended piece left hanging).
  const oppCaptures = gAfter.moves({ verbose: true }).filter((m) => m.to === targetSq);
  if (oppCaptures.length === 0) return false;

  const cheapestAttackerVal = Math.min(...oppCaptures.map((m) => PIECE_VALUES[m.piece] ?? 9));
  const netOffer = movedVal - capVal;
  if (netOffer >= 2 && cheapestAttackerVal < movedVal) return true;
  if (netOffer >= 3 && oppCaptures.length >= 1) return true;
  return false;
}

export interface MoveAlternative {
  uci: string;
  san: string;
  evalWhiteCp: number;
  pvUci: string[];
  depth?: number | null;
  mateInWhite?: number | null;
}

const UCI = /^[a-h][1-8][a-h][1-8][qrbn]?$/;
const legalPrefix = (fen: string, raw: unknown) => {
  if (!Array.isArray(raw)) return [];
  const ucis: string[] = [];
  for (const uci of raw.slice(0,16)) {
    if (typeof uci !== 'string' || !UCI.test(uci)) break;
    ucis.push(uci);
  }
  return replayVariation(fen, ucis);
};

/** Decode only legal, scored roots in the stored order; never promote an orphan alternate to PV1. */
export function decodeReviewAlternatives(fen: string, bestUci: string, raw: unknown): MoveAlternative[] {
  if (!Array.isArray(raw)) return [];
  const out: MoveAlternative[] = [];
  const seen = new Set<string>();
  for (const item of raw.slice(0,3)) {
    if (!item || typeof item.uci !== 'string' || !UCI.test(item.uci) ||
      !Number.isInteger(item.evalWhiteCp) || Math.abs(item.evalWhiteCp) > 30000 ||
      (item.depth != null && (!Number.isInteger(item.depth) || item.depth < 1 || item.depth > 80)) ||
      (item.mateInWhite != null && (!Number.isInteger(item.mateInWhite) || Math.abs(item.mateInWhite) > 200))) continue;
    const pv = legalPrefix(fen, Array.isArray(item.pvUci) && item.pvUci.length ? item.pvUci : [item.uci]);
    if (!pv.length || pv[0].uci !== item.uci || seen.has(item.uci)) continue;
    if (!out.length && item.uci !== bestUci) return [];
    seen.add(item.uci);
    out.push({uci:item.uci,san:pv[0].san,evalWhiteCp:item.evalWhiteCp,pvUci:pv.map(p=>p.uci),depth:item.depth ?? null,mateInWhite:item.mateInWhite ?? null});
  }
  return out;
}

/** Only a legal, unbounded scored PV1 matching reported bestmove can support review accuracy.
 * Alternate ranks must come from that same completed depth, not stale search iterations. */
export function collectReviewAlternatives(fen: string, result: SearchResult) {
  const primary = result.lines.find(l=>l.multipv===1);
  const exact = (l: typeof primary) => Boolean(l && !l.bound && l.depth > 0 && l.score &&
    (l.score.type === 'cp' || l.score.type === 'mate') && Number.isFinite(l.score.value));
  if (!primary || !exact(primary) || primary.pv?.[0] !== result.bestMove ||
      legalPrefix(fen, primary.pv)[0]?.uci !== result.bestMove) {
    throw new Error('Stockfish returned no completed best-move evaluation');
  }
  const candidates = [];
  for (const line of [primary, ...result.lines.filter(l=>l.multipv!==1).sort((a,b)=>a.multipv-b.multipv)]) {
    if (!exact(line) || line.depth !== primary.depth || line.multipv < 1 || line.multipv > 3) continue;
    const pv = legalPrefix(fen,line.pv);
    if (!pv.length) continue;
    candidates.push({uci:pv[0].uci,san:pv[0].san,evalWhiteCp:Math.round(Math.max(-30000,Math.min(30000,scoreToCentipawns(line.score)))),pvUci:pv.map(p=>p.uci),depth:line.depth,mateInWhite:line.score.type==='mate'?line.score.value:null});
  }
  return {primary, alternatives:decodeReviewAlternatives(fen,result.bestMove,candidates)};
}

export interface FullReviewedPly {
  ply: number;
  moveNumber: number;
  side: 'w' | 'b';
  san: string;
  uci: string;
  fenBefore: string;
  fenAfter: string;
  evalBefore: EngineScore;
  evalAfter: EngineScore;
  bestMoveUci: string;
  bestMoveSan: string | null;
  pvSan: string[];
  alternatives?: MoveAlternative[];
  label: MoveLabel;
  accuracy: number;
  cpl: number;
  winProbBefore: number;
  winProbAfter: number;
  commentary: string;
  depth: number;
  selDepth: number | null;
  nodes: number | null;
  timeMs: number | null;
  wdl: { white: number; draw: number; black: number };
  isCritical: boolean;
}

/** Replay canonical moves, never trust absent/stale FEN fields in a compact server review. */
export function reconstructCachedReview(match: any, pref: any): FullReviewedPly[] | null {
  try {
    const game = new Chess(match.initialFen || undefined);
    const moves = Array.isArray(match.moves) && match.moves.length
      ? match.moves.map((m: any) => String(m.uci))
      : (() => { const pgn = new Chess(); pgn.loadPgn(match.pgn); return pgn.history({ verbose: true }).map(m => m.lan); })();
    const positions = [...pref.positions].sort((a, b) => a.ply - b.ply);
    if (positions.length !== moves.length) return null;
    return moves.map((uci: string, i: number) => {
      const p = positions[i];
      if (p.ply !== i + 1 || (p.playedUci ?? p.uci) !== uci) throw new Error('Review history mismatch');
      const fenBefore = game.fen();
      const move = game.move({ from: uci.slice(0, 2), to: uci.slice(2, 4), promotion: uci[4] || undefined });
      if (!Number.isFinite(p.evalBeforeCp) || !Number.isFinite(p.evalAfterCp)) throw new Error('Missing cached evaluation');
      const evalBeforeCp = p.evalBeforeCp, evalAfterCp = p.evalAfterCp;
      const side = move.color;
      const label = (p.classification ?? p.label ?? 'good') as MoveLabel;
      return {
        ply: i + 1, moveNumber: Number(fenBefore.split(' ')[5]), side,
        uci, san: move.san, fenBefore, fenAfter: game.fen(),
        bestMoveUci: p.bestUci ?? p.bestMoveUci ?? '',
        bestMoveSan: p.bestSan ?? p.bestMoveSan ?? null,
        label, evalBefore: { type: 'cp', value: evalBeforeCp }, evalAfter: { type: 'cp', value: evalAfterCp },
        cpl: p.cpl ?? Math.max(0, (side === 'w' ? 1 : -1) * (evalBeforeCp - evalAfterCp)),
        depth: p.depth ?? pref.actualAvgDepth ?? 0, selDepth: p.selDepth ?? null, nodes: p.nodes ?? null, timeMs: p.timeMs ?? null,
        accuracy: p.accuracy ?? 0, winProbBefore: 0, winProbAfter: 0,
        wdl: p.wdl ?? estimateWdlFromCp(evalAfterCp), pvSan: p.pvSan ?? [], alternatives: decodeReviewAlternatives(fenBefore,p.bestUci ?? p.bestMoveUci ?? '',p.alternatives), commentary: p.commentary ?? '',
        isCritical: p.isCritical ?? ['blunder', 'mistake', 'missed_win', 'brilliant', 'great'].includes(label),
      };
    });
  } catch { return null; }
}

export async function runPositionByPositionAnalysis(params: {
  initialFen?: string;
  uciOrPgnMoves: { pgn?: string; uciMoves?: string[] };
  targetDepth: number;
  multipv?: number;
  mode: 'standard' | 'balanced' | 'lichess';
  worker: StockfishWorkerClient;
  onProgress?: (msg: string, pct: number) => void;
  isCancelled?: () => boolean;
}): Promise<{
  initialFen: string;
  rows: FullReviewedPly[];
  whiteAccuracy: number | null;
  blackAccuracy: number | null;
  opening: { eco: string; name: string } | null;
  engineVersion: string;
  engineVariant: 'lite' | 'full';
  nnueNetworkId: string;
  avgDepth: number;
  minDepth: number;
  maxDepth: number;
  totalNodes: number;
  totalDurationMs: number;
  uciMoves: string[];
}> {
  const startFen = params.initialFen?.trim() || new Chess().fen();
  const game = new Chess(startFen);
  if (params.uciOrPgnMoves.uciMoves && params.uciOrPgnMoves.uciMoves.length > 0) {
    for (const u of params.uciOrPgnMoves.uciMoves) {
      game.move({ from: u.slice(0, 2), to: u.slice(2, 4), promotion: u[4] || undefined });
    }
  } else if (params.uciOrPgnMoves.pgn) {
    const tmp = new Chess();
    tmp.loadPgn(params.uciOrPgnMoves.pgn.trim());
    for (const mv of tmp.history({ verbose: true })) game.move(mv);
  }
  const moves = game.history({ verbose: true });
  const uciMoves = moves.map((m) => `${m.from}${m.to}${m.promotion ?? ''}`);
  const [openings] = await Promise.all([loadOpenings(), params.worker.init()]);
  const op = detectOpeningFromSan(moves.map((m) => m.san), openings);
  const replay = new Chess(startFen);
  const posMeta: Array<{
    fen: string;
    eval: EngineScore;
    bestMove: string;
    bestSan: string | null;
    pvSan: string[];
    alternatives: MoveAlternative[];
    depth: number;
    selDepth: number | null;
    nodes: number | null;
    timeMs: number | null;
    wdl: { white: number; draw: number; black: number };
    legalCount: number;
  }> = [];

  for (let i = 0; i <= moves.length; i++) {
    if (params.isCancelled?.()) throw new Error('CANCELLED');
    const pct = Math.round(((i + 1) / (moves.length + 1)) * 100);
    params.onProgress?.(`Analyzing position ${i + 1} / ${moves.length + 1} (d${params.targetDepth})`, pct);
    const fen = replay.fen();
    const legalCount = replay.moves().length;
    if (replay.isGameOver()) {
      const sc: EngineScore = replay.isCheckmate()
        ? { type: 'mate', value: replay.turn() === 'w' ? -0 : 0 }
        : { type: 'cp', value: 0 };
      const wdl = replay.isCheckmate()
        ? (replay.turn() === 'w' ? { white: 0, draw: 0, black: 100 } : { white: 100, draw: 0, black: 0 })
        : { white: 0, draw: 100, black: 0 };
      posMeta.push({
        fen, eval: sc, bestMove: '', bestSan: null, pvSan: [], alternatives: [], depth: 0, selDepth: null,
        nodes: 0, timeMs: 0, wdl, legalCount,
      });
    } else {
      const res = await params.worker.analyze({
        fen, depth: params.targetDepth, multipv: params.multipv ?? 1,
      });
      const {primary: top, alternatives} = collectReviewAlternatives(fen,res);
      const sc = top.score;
      const pvSan = replayVariation(fen, alternatives[0].pvUci.slice(0,6)).map(p=>p.san);
      const bestSan = alternatives[0].san;
      const wdlRaw = top?.wdl ?? estimateWdlFromCp(scoreToCentipawns(sc));
      posMeta.push({
        fen, eval: sc, bestMove: res.bestMove, bestSan, pvSan, alternatives,
        depth: top?.depth ?? res.depth ?? 0,
        selDepth: top?.seldepth ?? null,
        nodes: res.nodes ?? top?.nodes ?? null,
        timeMs: res.durationMs ?? null,
        wdl: { white: wdlRaw.white, draw: wdlRaw.draw, black: wdlRaw.black },
        legalCount,
      });
    }
    if (i < moves.length) replay.move(moves[i]);
  }

  const rows: FullReviewedPly[] = [];
  for (let i = 0; i < moves.length; i++) {
    const mv = moves[i];
    const before = posMeta[i];
    const after = posMeta[i + 1];
    const isBook = Boolean(op && i < op.bookPlies);
    const sacrifice = isTrueMaterialSacrifice(before.fen, after.fen, mv);
    const cls = classifyReviewedMove({
      san: mv.san,
      uci: uciMoves[i],
      bestMoveUci: before.bestMove,
      turn: mv.color,
      evalBefore: before.eval,
      evalAfter: after.eval,
      legalMoveCount: before.legalCount,
      isBook,
      isSacrifice: sacrifice,
      mode: params.mode,
    });
    const isCritical =
      Math.abs(cls.winProbBefore - cls.winProbAfter) >= 12 ||
      cls.label === 'brilliant' ||
      cls.label === 'great' ||
      cls.label === 'blunder' ||
      cls.label === 'missed_win';

    rows.push({
      ply: i + 1,
      moveNumber: Number(before.fen.split(' ')[5]),
      side: mv.color,
      san: mv.san,
      uci: uciMoves[i],
      fenBefore: before.fen,
      fenAfter: after.fen,
      evalBefore: before.eval,
      evalAfter: after.eval,
      bestMoveUci: before.bestMove,
      bestMoveSan: before.bestSan,
      pvSan: before.pvSan,
      alternatives: before.alternatives,
      label: cls.label,
      accuracy: cls.accuracy,
      cpl: cls.cpl,
      winProbBefore: cls.winProbBefore,
      winProbAfter: cls.winProbAfter,
      commentary: cls.commentary,
      depth: before.depth,
      selDepth: before.selDepth,
      nodes: before.nodes,
      timeMs: before.timeMs,
      wdl: after.wdl,
      isCritical,
    });
  }

  const wRows = rows.filter((r) => r.side === 'w');
  const bRows = rows.filter((r) => r.side === 'b');
  const whiteAccuracy = aggregateMetricsByMode(
    params.mode, wRows.map((r) => r.accuracy), wRows.map((r) => r.cpl), wRows.map((r) => r.winProbBefore),
  ).accuracy;
  const blackAccuracy = aggregateMetricsByMode(
    params.mode, bRows.map((r) => r.accuracy), bRows.map((r) => r.cpl), bRows.map((r) => r.winProbBefore),
  ).accuracy;
  const depths = posMeta.map((p) => p.depth).filter((d) => d > 0);
  const avgDepth = depths.length ? Number((depths.reduce((a, b) => a + b, 0) / depths.length).toFixed(2)) : 0;
  const totalNodes = posMeta.reduce((s, p) => s + (p.nodes ?? 0), 0);
  const totalDurationMs = posMeta.reduce((s, p) => s + (p.timeMs ?? 0), 0);

  return {
    initialFen: startFen,
    rows,
    whiteAccuracy,
    blackAccuracy,
    opening: op ? { eco: op.eco, name: op.name } : null,
    engineVersion: params.worker.engineVersion,
    engineVariant: params.worker.engineVariant,
    nnueNetworkId: params.worker.nnueNetworkId,
    avgDepth,
    minDepth: depths.length ? Math.min(...depths) : 0,
    maxDepth: depths.length ? Math.max(...depths) : 0,
    totalNodes,
    totalDurationMs,
    uciMoves,
  };
}

export async function submitReviewToServer(params: {
  matchId: string;
  analysisLevel: 'normal' | 'full';
  targetDepth: number;
  multipv: number;
  mode: 'standard' | 'balanced' | 'lichess';
  result: Awaited<ReturnType<typeof runPositionByPositionAnalysis>>;
  isCancelled?: () => boolean;
}) {
  const { result } = params;
  const pgnHash = await computeCanonicalPgnHash(result.initialFen, result.uciMoves);
  if (params.isCancelled?.()) throw new Error('CANCELLED');
  const summaryCounts = result.rows.reduce<Record<string, number>>((acc, r) => {
    acc[r.label] = (acc[r.label] ?? 0) + 1;
    return acc;
  }, {});
  return apiRequest(`/api/v1/matches/${params.matchId}/review/submit`, {
    method: 'POST',
    body: {
      pgnHash,
      analysisLevel: params.analysisLevel === 'full' && result.engineVariant === 'full' ? 'full' : 'normal',
      engineName: 'Stockfish WASM',
      engineVersion: result.engineVersion.slice(0, 64),
      nnueNetworkId: result.nnueNetworkId,
      requestedTargetDepth: params.targetDepth,
      actualMinDepth: result.minDepth,
      actualMaxDepth: result.maxDepth,
      actualAvgDepth: result.avgDepth,
      totalNodes: result.totalNodes,
      totalDurationMs: result.totalDurationMs,
      threads: 1,
      multipv: params.multipv,
      accuracyFormulaVersion: `chess-review-v3.2-${params.mode}`,
      classificationFormulaVersion: 'ascendra-web-v3',
      wdlModelVersion: 'stockfish-wdl-or-logistic-v1',
      executionEnv: 'web_worker_single_thread',
      whiteAccuracy: result.whiteAccuracy,
      blackAccuracy: result.blackAccuracy,
      whitePerformanceEstimate: result.whiteAccuracy !== null ? { accuracy: result.whiteAccuracy, isEstimate: true } : null,
      blackPerformanceEstimate: result.blackAccuracy !== null ? { accuracy: result.blackAccuracy, isEstimate: true } : null,
      openingName: result.opening?.name ?? null,
      ecoCode: result.opening?.eco ?? null,
      summaryCounts,
      positions: result.rows.map((r) => ({
        ply: r.ply,
        moveNumber: r.moveNumber,
        side: r.side,
        playedUci: r.uci,
        playedSan: r.san,
        bestUci: r.bestMoveUci || null,
        bestSan: r.bestMoveSan,
        depth: r.depth,
        selDepth: r.selDepth,
        nodes: r.nodes,
        timeMs: r.timeMs,
        evalBeforeCp: Math.max(-30000, Math.min(30000, scoreToCentipawns(r.evalBefore))),
        evalAfterCp: Math.max(-30000, Math.min(30000, scoreToCentipawns(r.evalAfter))),
        mateScore: r.evalAfter.type === 'mate' ? r.evalAfter.value : null,
        pvSan: r.pvSan,
        alternatives: r.alternatives,
        wdl: r.wdl,
        classification: r.label,
        accuracy: r.accuracy,
        isCritical: r.isCritical,
      })),
    },
  });
}

/** Request the server's independent canonical review. A pending job is shared
 * by both players; old/offline/busy backends fall back to private local review. */
export async function requestSharedReview(matchId:string, level:'normal'|'full', isCancelled:()=>boolean,
  progress?:(done:number,total:number)=>void):Promise<any|null>{
  const token=getStoredToken(), deadline=Date.now()+35000;
  const current=()=>!isCancelled()&&getStoredToken()===token&&Date.now()<deadline;
  if(!token)return null;
  try{
    while(current()){
      let timer:ReturnType<typeof setTimeout>|undefined;
      const reply=await Promise.race([
        apiRequest<any>(`/api/v1/matches/${encodeURIComponent(matchId)}/review/shared`,{method:'POST',body:{analysisLevel:level}}),
        new Promise<null>(resolve=>{timer=setTimeout(()=>resolve(null),5000);}),
      ]).finally(()=>{if(timer)clearTimeout(timer);});
      if(!current()||!reply)return null;
      const r=reply.review;
      if(reply.status==='ready'&&r?.verificationStatus==='verified'&&r?.provenance==='server_worker'&&
        r?.executionEnv==='server_stockfish_v1'&&r?.matchId===matchId&&r?.analysisLevel===level)return r;
      if(reply.status!=='processing'&&reply.status!=='queued')return null;
      if(Number.isInteger(reply.done)&&Number.isInteger(reply.total)&&reply.done>=0&&reply.done<=reply.total)progress?.(reply.done,reply.total);
      await new Promise(resolve=>setTimeout(resolve,1200));
    }
  }catch{/* local fallback */}
  return null;
}

/**
 * Authorized client worker that claims pending `normal` analysis jobs (never during
 * active competitive games!), executes Stockfish 18 Lite WASM at Depth 8 / MultiPV 2,
 * and saves real completed reviews permanently to PostgreSQL.
 */
export async function executePendingAnalysisJob(
  job: { id: string; matchId: string; analysisLevel: 'normal' | 'full'; match?: { initialFen?: string; uciMoves?: string[]; pgn?: string } | null },
  onProgress?: (msg: string) => void,
  isCancelled?: () => boolean,
): Promise<{ ok: boolean; message: string }> {
  const token = getStoredToken();
  let leaseDeadline = Infinity;
  const cancelled = () => Boolean(isCancelled?.()) || getStoredToken() !== token ||
    Date.now() + 10_000 >= leaseDeadline;
  if (!token || cancelled()) return { ok: false, message: 'CANCELLED' };
  const shared=await requestSharedReview(job.matchId,job.analysisLevel,cancelled,(done,total)=>onProgress?.(`${done}/${total}`));
  if(cancelled())return {ok:false,message:'CANCELLED'};
  if(shared)return {ok:true,message:'Shared verified review completed.'};
  const workerIdentity = `web_bg_${crypto.randomUUID()}`;
  const claim = await apiRequest<{ job?: { status: string; workerIdentity: string | null; leaseExpiresAt?: string | null } }>(`/api/v1/reviews/jobs/${job.id}/claim`, {
    method: 'POST',
    body: { workerIdentity, leaseMs: 180_000 },
  });
  if (claim.job?.status === 'COMPLETED') return { ok: true, message: 'Review already complete.' };
  if (claim.job?.status !== 'PROCESSING' || claim.job.workerIdentity !== workerIdentity) {
    return { ok: false, message: 'Review lease unavailable.' };
  }
  leaseDeadline = Date.parse(claim.job.leaseExpiresAt ?? '');
  if (!Number.isFinite(leaseDeadline)) return { ok: false, message: 'Review lease expiry unavailable.' };
  const profile = REVIEW_PROFILES[job.analysisLevel];
  const worker = new StockfishWorkerClient(profile.variant, {hashMb: profile.hashMb});
  // Interrupt the active WASM search, not just the next position, when a new
  // game/foreground review begins or the idle session loses its lease.
  const cancelWatch = setInterval(() => { if (cancelled()) worker.dispose(); }, 150);
  try {
    if (cancelled()) throw new Error('CANCELLED');
    const uciMoves = job.match?.uciMoves ?? [];
    const depth = profile.depth;
    const analysis = await runPositionByPositionAnalysis({
      initialFen: job.match?.initialFen,
      uciOrPgnMoves: { uciMoves, pgn: job.match?.pgn },
      targetDepth: depth,
      multipv: profile.multipv,
      mode: 'standard',
      worker,
      onProgress: (msg) => onProgress?.(msg),
      isCancelled: cancelled,
    });
    if (cancelled()) throw new Error('CANCELLED');
    await submitReviewToServer({
      matchId: job.matchId,
      analysisLevel: job.analysisLevel,
      targetDepth: depth,
      multipv: profile.multipv,
      mode: 'standard',
      result: analysis,
      isCancelled: cancelled,
    });
    return { ok: true, message: `Completed ${worker.engineVariant === 'full' ? 'full' : 'normal'} review (avg depth ${analysis.avgDepth}).` };
  } catch (err: any) {
    // Do not make another account's request if sign-in changed mid-analysis.
    if (getStoredToken() === token) await apiRequest(`/api/v1/reviews/jobs/${job.id}/fail`, {
      method: 'POST',
      body: { reason: (err?.message || 'Worker interrupted').slice(0, 300), workerIdentity,
        cancelled: cancelled() || err?.message === 'CANCELLED' },
    }).catch(() => {});
    return { ok: false, message: err?.message || 'Failed to execute job.' };
  } finally {
    clearInterval(cancelWatch);
    worker.dispose();
  }
}
