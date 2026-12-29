import { Chess } from 'chess.js';
import { apiRequest, getStoredToken } from './api';
import { StockfishWorkerClient, type SearchResult, type EngineLine } from '../engine/stockfishWorker';
import {
  classifyReviewedMove,
  detectOpeningFromSan,
  loadOpenings,
  type EngineScore,
  type MoveLabel,
} from '../chess/classifier';
import { accuracyCentipawns, displayRootCp, estimateRootWdl, ASCENDRA_ACCURACY_VERSION, ascendraMoveAccuracy, ascendraAggregate, validAccuracyInput, scoreInMoverPerspective, moverWinProbability, type AccuracyInput } from '../chess/ascendraAccuracy';
import { replayVariation } from '../chess/variation';
import { reviewLeaseDeadline } from './reviewLease';

export const REVIEW_PROFILES = {
  normal: { variant: 'lite', depth: 12, multipv: 2, hashMb: 16 },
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

const PIECE_VALUES: Record<string, number> = { p:100,n:320,b:335,r:500,q:900,k:0 };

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
export function isTrueMaterialSacrifice(fenBefore:string,fenAfter:string,_move:{from:string;to:string;piece:string;captured?:string}):boolean {
  const before=new Chess(fenBefore),after=new Chess(fenAfter),side=before.turn();
  const material=(game:Chess)=>game.board().flat().reduce((n,p)=>n+(p?(p.color===side?1:-1)*PIECE_VALUES[p.type]:0),0);
  const initial=material(before);
  let worst=material(after);
  for(const reply of after.moves({verbose:true}))if(reply.captured){
    const g=new Chess(fenAfter);g.move(reply);worst=Math.min(worst,material(g));
  }
  return initial-worst>=200;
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
    candidates.push({uci:pv[0].uci,san:pv[0].san,evalWhiteCp:displayRootCp(line.score),pvUci:pv.map(p=>p.uci),depth:line.depth,mateInWhite:line.score.type==='mate'?line.score.value:null});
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
  accuracyInput?: AccuracyInput;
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

/** Cached scores are usable only if the current formula and exact input
 * evidence reconstruct each row and both aggregates. Never backfill zeros. */
export function reconstructCachedReview(match: any, pref: any): FullReviewedPly[] | null {
  try {
    if (pref?.accuracyFormulaVersion !== ASCENDRA_ACCURACY_VERSION) return null;
    const pgn = new Chess();
    if ((!match.initialFen || !(match.moves?.length)) && match.pgn) pgn.loadPgn(match.pgn);
    const history = pgn.history({ verbose: true });
    const game = new Chess(match.initialFen || history[0]?.before || undefined);
    const moves: string[] = Array.isArray(match.moves) && match.moves.length
      ? match.moves.map((m: any) => String(m.uci))
      : history.map(m => m.lan);
    const positions = [...pref.positions].sort((a, b) => a.ply - b.ply);
    if (!moves.length || positions.length !== moves.length) return null;
    const rows: FullReviewedPly[] = moves.map((uci: string, i: number): FullReviewedPly => {
      const p = positions[i];
      if (p.ply !== i + 1 || (p.playedUci ?? p.uci) !== uci || !validAccuracyInput(p.accuracyInput) ||
          p.depth !== p.accuracyInput.depth || p.depth < 5 || !Number.isFinite(p.evalBeforeCp) ||
          !Number.isFinite(p.evalAfterCp)) throw new Error('Review evidence missing');
      const fenBefore = game.fen();
      const legalMoves = game.moves({verbose:true});
      const move = game.move({ from: uci.slice(0, 2), to: uci.slice(2, 4), promotion: uci[4] || undefined });
      const side = move.color;
      if (p.side !== side || !legalMoves.some(m=>m.lan===p.bestUci)) throw new Error('Review history mismatch');
      const accuracy = ascendraMoveAccuracy(p.accuracyInput);
      if (!Number.isFinite(p.accuracy) || Math.abs(p.accuracy-accuracy)>0.0001) throw new Error('Review accuracy mismatch');
      if ((p.bestUci===uci||legalMoves.length===1) && (p.accuracyInput.best.type!==p.accuracyInput.played.type||p.accuracyInput.best.value!==p.accuracyInput.played.value)) throw new Error('Contradictory best score');
      const evalBefore = scoreInMoverPerspective(p.accuracyInput.best,side);
      const evalAfter = scoreInMoverPerspective(p.accuracyInput.played,side);
      const label = (p.classification ?? p.label) as MoveLabel;
      if (!['brilliant','great','best','excellent','good','book','forced','inaccuracy','mistake','missed_win','blunder'].includes(label)) throw new Error('Missing classification');
      const wdl = p.wdl && [p.wdl.white,p.wdl.draw,p.wdl.black].every((n:unknown)=>typeof n==='number'&&Number.isFinite(n)&&n>=0&&n<=100)
        ? p.wdl : estimateRootWdl(evalAfter);
      return {
        ply: i + 1, moveNumber: Number(fenBefore.split(' ')[5]), side,
        uci, san: move.san, fenBefore, fenAfter: game.fen(),
        bestMoveUci: p.bestUci, bestMoveSan: legalMoves.find(m=>m.lan===p.bestUci)?.san ?? null,
        label, evalBefore, evalAfter, accuracyInput:p.accuracyInput,
        cpl: Math.max(0,accuracyCentipawns(p.accuracyInput.best)-accuracyCentipawns(p.accuracyInput.played)),
        depth: p.depth, selDepth: p.selDepth ?? null, nodes: p.nodes ?? null, timeMs: p.timeMs ?? null,
        accuracy, winProbBefore:moverWinProbability(p.accuracyInput.best), winProbAfter:moverWinProbability(p.accuracyInput.played),
        wdl, pvSan: p.pvSan ?? [], alternatives: decodeReviewAlternatives(fenBefore,p.bestUci,p.alternatives), commentary: p.commentary ?? '',
        isCritical: p.isCritical ?? ['blunder', 'mistake', 'missed_win', 'brilliant', 'great'].includes(label),
      };
    });
    if (ascendraAggregate(rows.filter(r=>r.side==='w').map(r=>r.accuracy)) !== pref.whiteAccuracy ||
        ascendraAggregate(rows.filter(r=>r.side==='b').map(r=>r.accuracy)) !== pref.blackAccuracy) return null;
    return rows;
  } catch { return null; }
}

export function reviewNodeBudget(depth:number,plies:number):number {
  return depth>12 ? 200000 : plies<=40 ? 40000 : plies<=100 ? 30000 : 24000;
}
function exactAtEveryDepth(fen:string,search:SearchResult):EngineLine[] {
  const lines=search.exactLinesByDepth ?? search.lines;
  return lines.filter(l=>!l.bound&&l.depth>=5&&l.multipv>=1&&l.multipv<=3&&
    l.score && ['cp','mate'].includes(l.score.type)&&Number.isInteger(l.score.value)&&(l.score.type!=='mate'||l.score.value!==0)&&
    l.pv?.length&&legalPrefix(fen,l.pv)[0]?.uci===l.pv[0]);
}

/** Scores best and played moves at exactly the same pre-move root and completed depth.
 * Preserve exact iteration history: node-capped searches can end mid-MultiPV. */
export async function evaluateComparableRoot(params:{
  worker:StockfishWorkerClient; fen:string; initialFen?:string; history?:readonly string[]; playedUci:string; targetDepth:number; multipv:number;
  nodes:number; terminal?:EngineScore; isCancelled?:()=>boolean;
}) {
  const {worker,fen,playedUci,targetDepth,nodes,terminal,isCancelled}=params;
  let totalNodes=0,totalDurationMs=0;
  const search=async (depth:number,multipv:number,searchmoves?:string[])=>{
    if(isCancelled?.()) throw new Error('CANCELLED');
    let timer:ReturnType<typeof setTimeout>|undefined;
    const result=await Promise.race([
      worker.analyze({fen,initialFen:params.initialFen,history:params.history,depth,multipv,nodes,searchmoves,resetHash:true}),
      new Promise<never>((_,reject)=>{timer=setTimeout(()=>{worker.dispose();reject(new Error('Stockfish search timed out'));},60000);}),
    ]).finally(()=>clearTimeout(timer));
    if(isCancelled?.())throw new Error('CANCELLED');
    totalNodes+=result.nodes??0;totalDurationMs+=result.durationMs??0;
    return result;
  };
  const bestSearch=await search(targetDepth,params.multipv);
  const rootLines=exactAtEveryDepth(fen,bestSearch);
  const choices=rootLines.filter(l=>l.multipv===1).sort((a,b)=>b.depth-a.depth);
  if(!choices.length)throw new Error('Stockfish returned no comparable best-move evaluation');
  let best=choices[0];
  const rootPlayed=(depth:number)=>rootLines.find(l=>l.depth===depth&&l.pv[0]===playedUci);
  let played=rootPlayed(best.depth);
  if(!played&&!terminal) {
    const restricted=await search(best.depth,1,[playedUci]);
    const restrictedLines=exactAtEveryDepth(fen,restricted).filter(l=>l.multipv===1&&l.pv[0]===playedUci);
    const common=choices.find(l=>rootPlayed(l.depth)||restrictedLines.some(r=>r.depth===l.depth));
    if(!common)throw new Error('Stockfish returned no same-depth played-move score');
    best=common;
    played=rootPlayed(best.depth)??restrictedLines.find(l=>l.depth===best.depth);
  }
  if(!played&&!terminal)throw new Error('Missing played-move score');
  const bestMove=best.pv[0],depth=best.depth;
  const sameMove=bestMove===playedUci;
  const bestScore=sameMove&&terminal?terminal:best.score;
  const playedScore=terminal??(sameMove?bestScore:played!.score);
  const primary={...best,score:bestScore};
  const candidates=[primary,...rootLines.filter(l=>l.depth===depth&&l.multipv!==1)];
  const {alternatives}=collectReviewAlternatives(fen,{...bestSearch,bestMove,lines:candidates});
  return {bestMove,bestScore,playedScore,depth,alternatives,secondBest:rootLines.find(l=>l.multipv===2&&l.depth===depth)?.score,bestSan:alternatives[0].san,
    pvSan:replayVariation(fen,alternatives[0].pvUci.slice(0,6)).map(p=>p.san),selDepth:best.seldepth??null,
    nodes:totalNodes,timeMs:totalDurationMs,wdl:terminal?
      (terminal.type==='mate'?(terminal.value>0?{white:100,draw:0,black:0}:{white:0,draw:0,black:100}):{white:0,draw:100,black:0})
      :estimateRootWdl(playedScore)};
}

export async function runPositionByPositionAnalysis(params: {
  initialFen?: string;
  terminationReason?:string|null;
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
  const parsed = new Chess();
  if (!params.uciOrPgnMoves.uciMoves?.length && params.uciOrPgnMoves.pgn) parsed.loadPgn(params.uciOrPgnMoves.pgn.trim());
  const pgnMoves = parsed.history({verbose:true});
  const startFen = params.initialFen?.trim() || pgnMoves[0]?.before || new Chess().fen();
  const game = new Chess(startFen);
  if (params.uciOrPgnMoves.uciMoves?.length) {
    for (const u of params.uciOrPgnMoves.uciMoves) game.move({from:u.slice(0,2),to:u.slice(2,4),promotion:u[4]||undefined});
  } else {
    for (const mv of pgnMoves) game.move(mv);
  }
  const moves = game.history({verbose:true});
  if(!moves.length)throw new Error('This game has no recorded moves to analyze.');
  const uciMoves = moves.map(m=>m.lan);
  const [openings] = await Promise.all([loadOpenings(),params.worker.init()]);
  const standardStart=startFen===new Chess().fen();
  const op = standardStart?detectOpeningFromSan(moves.map(m=>m.san),openings):null;
  const canonicalPrefixes=['e2e4 e7e5 g1f3 b8c6 f1b5','e2e4 e7e5 g1f3 b8c6 f1c4','d2d4 d7d5 c2c4','d2d4 g8f6 c2c4','e2e4 c7c5','e2e4 e7e6','e2e4 c7c6','e2e4 e7e5','d2d4','e2e4','c2c4','g1f3'];
  const joined=uciMoves.join(' ');
  const bookPlies=standardStart?(canonicalPrefixes.find(p=>joined===p||joined.startsWith(p+' '))?.split(' ').length??0):0;
  const replay=new Chess(startFen);
  const rows:FullReviewedPly[]=[];
  const positionKey=(f:string)=>f.split(' ').slice(0,4).join(' ');
  const reps=new Map([[positionKey(startFen),1]]);
  let occurrences=1;
  const automaticTerminal=(g:Chess,n:number)=>g.isCheckmate()||g.isStalemate()||g.isInsufficientMaterial()||n>=5||Number(g.fen().split(' ')[4])>=150;
  const nodes=reviewNodeBudget(params.targetDepth,moves.length);
  for(let i=0;i<moves.length;i++){
    if(params.isCancelled?.())throw new Error('CANCELLED');
    params.onProgress?.(`Analyzing position ${i+1} / ${moves.length} (d${params.targetDepth})`,Math.round(i/moves.length*100));
    if(automaticTerminal(replay,occurrences))throw new Error('Game has moves after a terminal position');
    const mv=moves[i],fenBefore=replay.fen(),legalMoveCount=replay.moves().length;
    replay.move(mv);
    const fenAfter=replay.fen();
    const key=positionKey(fenAfter); occurrences=(reps.get(key)??0)+1; reps.set(key,occurrences);
    const claim=i===moves.length-1&&((params.terminationReason==='threefold_repetition'&&occurrences>=3)||(params.terminationReason==='fifty_move_rule'&&Number(fenAfter.split(' ')[4])>=100));
    const terminal:EngineScore|undefined = replay.isCheckmate()?{type:'mate',value:mv.color==='w'?1:-1}:
      (automaticTerminal(replay,occurrences)||claim)?{type:'cp',value:0}:undefined;
    const root=await evaluateComparableRoot({worker:params.worker,fen:fenBefore,initialFen:startFen,history:uciMoves.slice(0,i),playedUci:uciMoves[i],targetDepth:params.targetDepth,
      multipv:params.multipv??2,nodes,terminal,isCancelled:params.isCancelled});
    const accuracyInput:AccuracyInput={best:scoreInMoverPerspective(root.bestScore,mv.color),played:scoreInMoverPerspective(root.playedScore,mv.color),depth:root.depth};
    const cls=classifyReviewedMove({san:mv.san,uci:uciMoves[i],bestMoveUci:root.bestMove,turn:mv.color,evalBefore:root.bestScore,evalAfter:root.playedScore,
      legalMoveCount,secondBest:root.secondBest,comparableDepth:root.depth,isBook:i<bookPlies,isSacrifice:isTrueMaterialSacrifice(fenBefore,fenAfter,mv),mode:params.mode});
    rows.push({ply:i+1,moveNumber:Number(fenBefore.split(' ')[5]),side:mv.color,san:mv.san,uci:uciMoves[i],fenBefore,fenAfter,
      evalBefore:root.bestScore,evalAfter:root.playedScore,bestMoveUci:root.bestMove,bestMoveSan:root.bestSan,pvSan:root.pvSan,alternatives:root.alternatives,
      label:cls.label,accuracyInput,accuracy:ascendraMoveAccuracy(accuracyInput),cpl:cls.cpl,winProbBefore:cls.winProbBefore,winProbAfter:cls.winProbAfter,
      commentary:cls.commentary,depth:root.depth,selDepth:root.selDepth,nodes:root.nodes,timeMs:root.timeMs,wdl:root.wdl,
      isCritical:Math.abs(cls.winProbBefore-cls.winProbAfter)>=12||['brilliant','great','blunder','missed_win'].includes(cls.label)});
  }
  const whiteAccuracy=ascendraAggregate(rows.filter(r=>r.side==='w').map(r=>r.accuracy));
  const blackAccuracy=ascendraAggregate(rows.filter(r=>r.side==='b').map(r=>r.accuracy));
  const depths=rows.map(r=>r.depth);
  const avgDepth=Math.round((depths.reduce((a,b)=>a+b,0)/depths.length)*10)/10;
  const totalNodes=rows.reduce((s,p)=>s+(p.nodes??0),0);
  const totalDurationMs=rows.reduce((s,p)=>s+(p.timeMs??0),0);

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
      accuracyFormulaVersion: ASCENDRA_ACCURACY_VERSION,
      classificationFormulaVersion: 'ascendra-web-v4',
      wdlModelVersion: 'stockfish_wdl_or_logistic_v1',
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
        evalBeforeCp: displayRootCp(r.evalBefore),
        evalAfterCp: displayRootCp(r.evalAfter),
        mateScore: r.evalAfter.type === 'mate' ? r.evalAfter.value : null,
        pvSan: r.pvSan,
        alternatives: r.alternatives,
        wdl: r.wdl,
        classification: r.label,
        accuracy: r.accuracy,
        accuracyInput: r.accuracyInput,
        isCritical: r.isCritical,
      })),
    },
  });
}

/** Request the server's independent canonical review. A pending job is shared
 * by both players; old/offline/busy backends fall back to private local review. */
export async function requestSharedReview(matchId:string, level:'normal'|'full', isCancelled:()=>boolean,
  progress?:(done:number,total:number)=>void):Promise<any|null>{
  const token=getStoredToken(), deadline=performance.now()+35000;
  const current=()=>!isCancelled()&&getStoredToken()===token&&performance.now()<deadline;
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
        r?.executionEnv==='server_stockfish_v1'&&r?.accuracyFormulaVersion===ASCENDRA_ACCURACY_VERSION&&r?.matchId===matchId&&r?.analysisLevel===level)return r;
      if(reply.status!=='processing'&&reply.status!=='queued')return null;
      if(Number.isInteger(reply.done)&&Number.isInteger(reply.total)&&reply.done>=0&&reply.done<=reply.total)progress?.(reply.done,reply.total);
      await new Promise(resolve=>setTimeout(resolve,1200));
    }
  }catch(e:any){if(e?.code==='MATCH_ACTIVE'||e?.status===409)throw e;/* local fallback */}
  return null;
}

/**
 * Authorized client worker that claims pending `normal` analysis jobs (never during
 * active competitive games!), executes Stockfish 18 Lite WASM at Depth 8 / MultiPV 2,
 * and saves real completed reviews permanently to PostgreSQL.
 */
export async function executePendingAnalysisJob(
  job: { id: string; matchId: string; analysisLevel: 'normal' | 'full'; match?: { initialFen?: string; uciMoves?: string[]; pgn?: string; terminationReason?:string } | null },
  onProgress?: (msg: string) => void,
  isCancelled?: () => boolean,
): Promise<{ ok: boolean; message: string }> {
  const token = getStoredToken();
  let leaseDeadline = Infinity;
  const cancelled = () => Boolean(isCancelled?.()) || getStoredToken() !== token ||
    performance.now() + 10_000 >= leaseDeadline;
  if (!token || cancelled()) return { ok: false, message: 'CANCELLED' };
  const shared=await requestSharedReview(job.matchId,job.analysisLevel,cancelled,(done,total)=>onProgress?.(`${done}/${total}`));
  if(cancelled())return {ok:false,message:'CANCELLED'};
  if(shared)return {ok:true,message:'Shared verified review completed.'};
  const workerIdentity = `web_bg_${crypto.randomUUID()}`;
  const requestedLeaseMs = 180_000;
  const claimStarted = performance.now();
  const claim = await apiRequest<{ serverTimestampMs?: number; job?: { status: string; workerIdentity: string | null; leaseExpiresAt?: string | null } }>(`/api/v1/reviews/jobs/${job.id}/claim`, {
    method: 'POST',
    body: { workerIdentity, leaseMs: requestedLeaseMs },
  });
  if (claim.job?.status === 'COMPLETED') return { ok: true, message: 'Review already complete.' };
  if (claim.job?.status !== 'PROCESSING' || claim.job.workerIdentity !== workerIdentity) {
    return { ok: false, message: 'Review lease unavailable.' };
  }
  // The server's UTC clock is unrelated to a user's wall clock. Anchor the
  // conservative budget to the request start, subtracting the whole RTT.
  leaseDeadline = reviewLeaseDeadline(claimStarted, requestedLeaseMs, claim.serverTimestampMs, claim.job.leaseExpiresAt);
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
      terminationReason:job.match?.terminationReason,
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
