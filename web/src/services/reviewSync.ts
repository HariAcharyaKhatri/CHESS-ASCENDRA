import { Chess, type Square } from 'chess.js';
import { apiRequest } from './api';
import { StockfishWorkerClient } from '../engine/stockfishWorker';
import {
  classifyReviewedMove,
  detectOpeningFromSan,
  loadOpenings,
  type EngineScore,
  type MoveLabel,
} from '../chess/classifier';
import { aggregateMetricsByMode, scoreToCentipawns } from '../chess/accuracyCore.mjs';
import { estimateWdlFromCp } from '../chess/wdlUtils';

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
  const openings = await loadOpenings();
  const op = detectOpeningFromSan(moves.map((m) => m.san), openings);

  await params.worker.init();
  const replay = new Chess(startFen);
  const posMeta: Array<{
    fen: string;
    eval: EngineScore;
    bestMove: string;
    bestSan: string | null;
    pvSan: string[];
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
        fen, eval: sc, bestMove: '', bestSan: null, pvSan: [], depth: 0, selDepth: null,
        nodes: 0, timeMs: 0, wdl, legalCount,
      });
    } else {
      const res = await params.worker.analyze({
        fen, depth: params.targetDepth, multipv: params.multipv ?? 1,
      });
      const top = res.lines[0];
      const sc = top?.score ?? { type: 'cp', value: 0 };
      let bestSan: string | null = null;
      const pvSan: string[] = [];
      if (res.bestMove && res.bestMove.length >= 4) {
        const pvGame = new Chess(fen);
        for (const u of (top?.pv ?? [res.bestMove]).slice(0, 6)) {
          try {
            const pm = pvGame.move({ from: u.slice(0, 2), to: u.slice(2, 4), promotion: u[4] || undefined });
            if (pm) pvSan.push(pm.san);
          } catch { break; }
        }
        bestSan = pvSan[0] ?? null;
      }
      const wdlRaw = top?.wdl ?? estimateWdlFromCp(scoreToCentipawns(sc));
      posMeta.push({
        fen, eval: sc, bestMove: res.bestMove, bestSan, pvSan,
        depth: top?.depth ?? res.depth ?? params.targetDepth,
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
      moveNumber: Math.floor(i / 2) + 1,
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
}) {
  const { result } = params;
  const pgnHash = await computeCanonicalPgnHash(result.initialFen, result.uciMoves);
  const summaryCounts = result.rows.reduce<Record<string, number>>((acc, r) => {
    acc[r.label] = (acc[r.label] ?? 0) + 1;
    return acc;
  }, {});
  return apiRequest(`/api/v1/matches/${params.matchId}/review/submit`, {
    method: 'POST',
    body: {
      pgnHash,
      analysisLevel: params.analysisLevel,
      engineName: 'Stockfish WASM',
      engineVersion: result.engineVersion.slice(0, 64),
      nnueNetworkId: 'stockfish-18-lite-single-embedded',
      requestedTargetDepth: params.targetDepth,
      actualMinDepth: result.minDepth,
      actualMaxDepth: result.maxDepth,
      actualAvgDepth: result.avgDepth,
      totalNodes: result.totalNodes,
      totalDurationMs: result.totalDurationMs,
      threads: 1,
      multipv: params.multipv,
      accuracyFormulaVersion: `chess-review-v3.2-${params.mode}`,
      classificationFormulaVersion: 'ascendra-web-v2',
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
        wdl: r.wdl,
        classification: r.label,
        accuracy: r.accuracy,
        isCritical: r.isCritical,
      })),
    },
  });
}

/**
 * Authorized client worker that claims pending `normal` analysis jobs (never during
 * active competitive games!), executes Stockfish 18 Lite WASM at Depth 10 / MultiPV 1,
 * and saves real completed reviews permanently to PostgreSQL.
 */
export async function executePendingAnalysisJob(
  job: { id: string; matchId: string; analysisLevel: 'normal' | 'full'; match?: { initialFen?: string; uciMoves?: string[]; pgn?: string } | null },
  onProgress?: (msg: string) => void,
): Promise<{ ok: boolean; message: string }> {
  await apiRequest(`/api/v1/reviews/jobs/${job.id}/claim`, {
    method: 'POST',
    body: { workerIdentity: 'web_stockfish18_lite_single', leaseMs: 180_000 },
  });
  const worker = new StockfishWorkerClient();
  try {
    const uciMoves = job.match?.uciMoves ?? [];
    const depth = job.analysisLevel === 'full' ? 14 : 10;
    const analysis = await runPositionByPositionAnalysis({
      initialFen: job.match?.initialFen,
      uciOrPgnMoves: { uciMoves, pgn: job.match?.pgn },
      targetDepth: depth,
      multipv: 1,
      mode: 'standard',
      worker,
      onProgress: (msg) => onProgress?.(msg),
    });
    await submitReviewToServer({
      matchId: job.matchId,
      analysisLevel: job.analysisLevel,
      targetDepth: depth,
      multipv: 1,
      mode: 'standard',
      result: analysis,
    });
    return { ok: true, message: `Completed ${job.analysisLevel} review (avg depth ${analysis.avgDepth}).` };
  } catch (err: any) {
    await apiRequest(`/api/v1/reviews/jobs/${job.id}/fail`, {
      method: 'POST',
      body: { reason: err?.message || 'Worker interrupted' },
    }).catch(() => {});
    return { ok: false, message: err?.message || 'Failed to execute job.' };
  } finally {
    worker.dispose();
  }
}
