import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Chess } from 'chess.js';
import {
  ArrowLeft,
  ChevronFirst,
  ChevronLast,
  ChevronLeft,
  ChevronRight,
  Compass,
  Cpu,
  Lightbulb,
  RotateCw,
  SkipBack,
  SkipForward,
} from 'lucide-react';
import { ChessBoard } from '../components/ChessBoard';
import { CountryFlag } from '../components/CountryFlag';
import { MoveList } from '../components/MoveList';
import { MoveBadgeGlyph } from '../components/MoveBadge';
import { type ExploredVariation } from '../components/EngineLinesPanel';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { StockfishWorkerClient } from '../engine/stockfishWorker';
import { replayVariation, type VariationPly } from '../chess/variation';
import { formatWhiteScore, LABEL_META, type EngineScore, type MoveLabel } from '../chess/classifier';
import { ASCENDRA_ACCURACY_VERSION } from '../chess/ascendraAccuracy';
import { estimatePerformanceRatingDetails, scoreToCentipawns, formatAccuracy } from '../chess/accuracyCore.mjs';
import { useThemePrefs } from '../services/themeContext';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { localBotHistoryMatch } from '../utils/localBotGames';
import {
  clearReviewBookmark,
  findTurningPoint,
  formatMoveNotation,
  loadReviewBookmark,
  saveReviewBookmark,
  type ReviewBookmark,
} from '../chess/reviewInsights';
import {
  runPositionByPositionAnalysis,
  submitReviewToServer,
  type FullReviewedPly,
  reconstructCachedReview,
  REVIEW_PROFILES,
  beginForegroundReview,
  decodeReviewAlternatives,
  requestSharedReview,
} from '../services/reviewSync';

const CLASS_ORDER: MoveLabel[] = [
  'brilliant',
  'great',
  'best',
  'excellent',
  'good',
  'book',
  'inaccuracy',
  'mistake',
  'missed_win',
  'blunder',
  'forced',
];

function fullMoveCountText(halfMoves: number): string {
  const count = Math.ceil(halfMoves / 2);
  return `${count} ${count === 1 ? 'move' : 'moves'}`;
}


export type TerminalReviewResult = { result: '1-0' | '0-1' | '½-½'; reason: string; whitePercent: number };
/** Derive terminal outcome from the actually displayed board, never a clipped centipawn sentinel.
 * A recorded draw claim is only applicable to the recorded final position (not a branch). */
export function terminalReviewPosition(fen: string, recordedDrawReason?: string, priorFens: string[] = []): TerminalReviewResult | null {
  try {
    const chess = new Chess(fen);
    if (chess.isCheckmate()) {
      return chess.turn() === 'b' ? { result: '1-0', reason: 'Checkmate', whitePercent: 100 }
        : { result: '0-1', reason: 'Checkmate', whitePercent: 0 };
    }
    const positionKey = (value: string) => value.split(' ').slice(0,4).join(' ');
    const repeated = priorFens.filter(value => positionKey(value) === positionKey(fen)).length >= 4;
    const drawReason = chess.isStalemate() ? 'Stalemate' : chess.isInsufficientMaterial() ? 'Insufficient material'
      : repeated ? 'Fivefold repetition' : Number(fen.split(' ')[4]) >= 150 ? '75-move rule'
      : ({ threefold_repetition: 'Threefold repetition', fivefold_repetition: 'Fivefold repetition',
        fifty_move_rule: '50-move rule', seventy_five_move_rule: '75-move rule',
        draw_agreement: 'Draw by agreement', agreement: 'Draw by agreement', timeout: 'Draw on time', draw: 'Draw' } as Record<string,string>)[recordedDrawReason ?? ''];
    return drawReason ? { result: '½-½', reason: drawReason, whitePercent: 50 } : null;
  } catch { return null; }
}

function computeEvalPercentWhite(score: EngineScore | null): number {
  if (!score) return 50;
  if (score.type === 'mate') {
    if (score.value === 0) return 50;
    return score.value > 0 ? 97 : 3;
  }
  const cp = Math.max(-1000, Math.min(1000, score.value));
  return Math.max(4, Math.min(96, 50 + 50 * Math.tanh(cp / 420)));
}

function formatCompactEval(score: EngineScore | null): string {
  if (!score) return '—';
  if (score.type === 'mate') {
    if (score.value === 0) return 'M0';
    return score.value > 0 ? `M${score.value}` : `-M${Math.abs(score.value)}`;
  }
  const val = score.value / 100;
  return `${val > 0 ? '+' : ''}${Math.abs(val) >= 10 ? val.toFixed(0) : val.toFixed(1)}`;
}

/** Saved review PV is SAN. Replay only the genuine legal prefix from the pre-move FEN.
 * Older clients sometimes saved a played line instead of the recorded best line.
 * Do not mislabel it as an engine recommendation: fall back to the one verified best move. */
export function savedReviewVariation(row: FullReviewedPly | null): VariationPly[] {
  if (!row?.bestMoveUci || row.bestMoveUci.length < 4) return [];
  try {
    const best = replayVariation(row.fenBefore, [row.bestMoveUci]);
    if (!best.length) return [];
    const g = new Chess(row.fenBefore);
    const ucis: string[] = [];
    for (const san of row.pvSan.slice(0,12)) {
      try { const move = g.move(san); ucis.push(`${move.from}${move.to}${move.promotion ?? ''}`); }
      catch { break; }
    }
    if (ucis[0] !== row.bestMoveUci) return best;
    return replayVariation(row.fenBefore, ucis);
  } catch { return []; }
}

export function savedReviewLines(row: FullReviewedPly | null): {rank:number; plies:VariationPly[]; score:EngineScore; depth:number|null}[] {
  if (!row) return [];
  const alternatives = decodeReviewAlternatives(row.fenBefore,row.bestMoveUci,row.alternatives);
  if (alternatives.length) return alternatives.map((a,i)=>({
    rank:i+1, plies:replayVariation(row.fenBefore,a.pvUci),
    score:a.mateInWhite != null ? {type:'mate',value:a.mateInWhite} : {type:'cp',value:a.evalWhiteCp},
    depth:a.depth ?? null,
  }));
  const legacy = savedReviewVariation(row);
  return legacy.length ? [{rank:1,plies:legacy,score:row.evalBefore,depth:row.depth || null}] : [];
}

/**
 * Chess.com-style two-mode Game Review UI:
 * - Summary mode (default on open):
 *   - Desktop ("Game Review - Chess Terms"): large board + vertical eval bar beside
 *     filled evaluation graph, White/Black accuracy boxes, symmetric [W | badge+label | B]
 *     move-classification table, and prominent green Start Review button.
 *   - Mobile ("Game Review Now On Mobile Apps"): header, full-width board, player accuracy
 *     boxes, symmetric classification counts, evaluation graph, and Start Review CTA.
 * - Move-by-move Review mode ("Game Review Now With New Features"):
 *   - Coach feedback speech bubble (below board on mobile, top of panel on desktop),
 *     board with floating classification badge & best-move arrow, horizontal/vertical eval bar,
 *     Moves and inline saved continuations, and sticky bottom controls with prominent green Next button.
 * Uses strictly real review/engine data — never invents evaluations or classifications.
 */
export const GameReviewPage: React.FC = () => {
  const { user } = useAuth();
  const { prefs } = useThemePrefs();
  const [params] = useSearchParams();
  const matchId = params.get('matchId');

  const [completedMatches, setCompletedMatches] = useState<any[]>([]);
  const [loadingList, setLoadingList] = useState(true);
  const [listOwner,setListOwner]=useState<string|null>(null);
  const [listError,setListError]=useState<string|null>(null);
  const [listRetry,setListRetry]=useState(0);

  const [match, setMatch] = useState<any | null>(null);
  const [stage, setStage] = useState<'loading' | 'preparing' | 'ready' | 'error' | 'idle'>('loading');
  const [stageMsg, setStageMsg] = useState('Loading game…');
  const [doneCount, setDoneCount] = useState(0);
  const [totalCount, setTotalCount] = useState(0);
  const [engineLabel, setEngineLabel] = useState('');
  const [actualDepthLabel, setActualDepthLabel] = useState('');
  const [fullMatchId, setFullMatchId] = useState<string | null>(null);
  const requestedReview = matchId && fullMatchId === matchId ? 'full' : 'normal';
  const [reviewAttempt, retryReview] = useState(0);
  const manualReviewId = useRef<string|null>(null);
  const [completedLevel, setCompletedLevel] = useState<'normal' | 'full'>('normal');
  const [err, setErr] = useState<string | null>(null);

  const [rows, setRows] = useState<FullReviewedPly[]>([]);
  const [wdlAvailablePlies, setWdlAvailablePlies] = useState<Set<number> | null>(null);
  const [whiteAcc, setWhiteAcc] = useState<number | null>(null);
  const [blackAcc, setBlackAcc] = useState<number | null>(null);
  const [accuracyModel, setAccuracyModel] = useState(ASCENDRA_ACCURACY_VERSION);
  const [whitePerf, setWhitePerf] = useState<number | null>(null);
  const [blackPerf, setBlackPerf] = useState<number | null>(null);
  const [openingInfo, setOpeningInfo] = useState<{ eco: string; name: string } | null>(null);

  // Two distinct modes matching Chess.com references:
  // 'summary' = board + graph + accuracy + classifications + Start Review
  // 'review'  = coach speech bubble + move-by-move navigation + prominent Next button
  const [viewMode, setViewMode] = useState<'summary' | 'review'>('summary');
  const [panelTab, setPanelTab] = useState<'coach' | 'moves'>('coach');
  const [selPly, setSelPly] = useState(0);
  const [variation, setVariation] = useState<ExploredVariation | null>(null);
  const [classFilter, setClassFilter] = useState<{ side: 'w' | 'b'; label: MoveLabel } | null>(null);
  const [resumeBookmark, setResumeBookmark] = useState<ReviewBookmark | null>(null);
  const boardRef = useRef<HTMLDivElement | null>(null);
  const scrollOnOpen = useRef(false);
  const [showBest, setShowBest] = useState(false);
  const [flipped, setFlipped] = useState(false);
  const [compactLayout, setCompactLayout] = useState(() => typeof window !== 'undefined' && window.innerWidth <= 980);
  useEffect(() => {
    const onResize = () => setCompactLayout(window.innerWidth <= 980);
    window.addEventListener('resize',onResize);
    return () => window.removeEventListener('resize',onResize);
  },[]);

  const sfRef = useRef<StockfishWorkerClient | null>(null);

  // A manual analysis request belongs to this visit and viewer, not future games.
  useEffect(() => { manualReviewId.current = null; }, [matchId, user?.id]);

  useEffect(() => {
    setCompletedMatches([]);setListError(null);setListOwner(user?.id??null);
    if (matchId || !user) return;
    let cancelled=false;
    setLoadingList(true);
    void (async()=>{
      try {
        const all:any[]=[];
        for(let page=1;!cancelled;page++){
          const d=await apiRequest<{matches?:any[];total?:number}>(`/api/v1/matches?status=completed&page=${page}&limit=50`);
          const items=d.matches??[];
          all.push(...items);
          if(items.length<50 || d.total==null || all.length>=d.total)break;
        }
        if(!cancelled)setCompletedMatches(all.filter(m=>m.status==='completed' && (m.moves?.length??0)>=2));
      } catch(e:any){if(!cancelled)setListError(e?.message||'Unable to load games.');}
      finally{if(!cancelled)setLoadingList(false);}
    })();
    return()=>{cancelled=true;};
  },[matchId,user?.id,listRetry]);

  useEffect(() => {
    if (!matchId) return;
    const localRecord = matchId.startsWith('local-game-')
      ? localBotHistoryMatch(user?.id ?? 'guest', matchId) : undefined;
    if (!user && !localRecord) {
      setStage('error');
      setErr('Sign in to view your game review.');
      return;
    }

    let cancelled = false;
    const endForeground = beginForegroundReview();
    setErr(null);
    setStage('loading');
    setStageMsg('Loading game…');
    setDoneCount(0);
    setTotalCount(0);
    setMatch(null);
    setRows([]);
    setWdlAvailablePlies(null);
    setWhitePerf(null);
    setBlackPerf(null);
    setWhiteAcc(null);
    setBlackAcc(null);
    setViewMode('summary');
    setClassFilter(null);
    setPanelTab('coach');
    setSelPly(0);

    const hydrateAndAnalyze = async () => {
      try {
        const m = matchId.startsWith('local-game-')
          ? localRecord ?? (() => { throw new Error('Local game not found on this device.'); })()
          : await apiRequest<any>(`/api/v1/matches/${encodeURIComponent(matchId)}`);
        if (cancelled) return;
        if(m.status!=='completed')throw new Error('Game Review is unavailable until the match is complete.');
        setMatch(m);
        setFlipped(localRecord ? !localRecord.participants?.black?.isAi
          : Boolean(user && (m.blackUserId ?? m.participants?.black?.id) === user.id));

        const revData = localRecord ? null : await apiRequest<any>(`/api/v1/matches/${encodeURIComponent(matchId)}/review`).catch((e:any) => {if(e?.code==='MATCH_ACTIVE'||e?.status===409)throw e;return null;});
        if (cancelled) return;
        // Disable automatic computation, not access to already completed reviews.
        const mayAnalyze = prefs.reviewAutoStart || manualReviewId.current === matchId;
        const profile = REVIEW_PROFILES[requestedReview];
        let pref = requestedReview === 'full' ? revData?.full : (revData?.preferred ?? revData?.normal);
        // Real shared normal analysis avoids downloading/starting a second engine.
        // Website's explicit Full NNUE still remains available client-side.
        if(!localRecord && mayAnalyze && requestedReview==='normal'&&(pref?.executionEnv!=='server_stockfish_v1'||pref?.accuracyFormulaVersion!==ASCENDRA_ACCURACY_VERSION||pref?.verificationStatus!=='verified'||pref?.provenance!=='server_worker')) {
          setStageMsg('Preparing shared server review…');
          const shared=await requestSharedReview(matchId,'normal',()=>cancelled,(done,total)=>{
            if(!cancelled){setDoneCount(done);setTotalCount(total);setStageMsg('Analyzing game…');}
          });
          if(cancelled)return;
          if(shared)pref=shared;
        }
        const hasStrongCached =
          pref && pref.accuracyFormulaVersion===ASCENDRA_ACCURACY_VERSION &&
          (pref.executionEnv!=='server_stockfish_v1'||(pref.verificationStatus==='verified'&&pref.provenance==='server_worker')) &&
          Array.isArray(pref.positions) &&
          pref.positions.length > 0 &&
          (pref.analysisLevel === 'full' || (requestedReview === 'normal' && (pref.executionEnv === 'server_stockfish_v1' || Number(pref.requestedTargetDepth ?? 0) >= profile.depth && Number(pref.actualMinDepth ?? 0) >= 5)));

        const cachedRows = hasStrongCached ? reconstructCachedReview(m, pref) : null;
        if (cachedRows) {
          setRows(cachedRows);
          setWdlAvailablePlies(new Set<number>(pref.positions.filter((p: any) => Number.isFinite(p.evalAfterCp) || (p.wdl && [p.wdl.white,p.wdl.draw,p.wdl.black].every(Number.isFinite))).map((p: any) => p.ply)));
          setSelPly(cachedRows.length); // Summary shows final position cleanly.
          setCompletedLevel(pref.analysisLevel === 'full' ? 'full' : 'normal');
          setAccuracyModel(pref.accuracyFormulaVersion ?? 'unknown');
          setWhiteAcc(pref.whiteAccuracy ?? null);
          setBlackAcc(pref.blackAccuracy ?? null);
          const wCpl = cachedRows.filter((r) => r.side === 'w').map((r) => r.cpl);
          const bCpl = cachedRows.filter((r) => r.side === 'b').map((r) => r.cpl);
          const wAcpl = wCpl.length ? wCpl.reduce((a, b) => a + b, 0) / wCpl.length : null;
          const bAcpl = bCpl.length ? bCpl.reduce((a, b) => a + b, 0) / bCpl.length : null;
          if (pref.whiteAccuracy != null) {
            setWhitePerf(
              estimatePerformanceRatingDetails({
                accuracy: pref.whiteAccuracy,
                acpl: wAcpl,
                evaluatedMoveCount: wCpl.length,
                accuracyMode: 'standard',
              }).rating,
            );
          }
          if (pref.blackAccuracy != null) {
            setBlackPerf(
              estimatePerformanceRatingDetails({
                accuracy: pref.blackAccuracy,
                acpl: bAcpl,
                evaluatedMoveCount: bCpl.length,
                accuracyMode: 'standard',
              }).rating,
            );
          }
          setOpeningInfo(pref.openingName ? { eco: pref.ecoCode ?? '', name: pref.openingName } : null);
          setEngineLabel(pref.executionEnv==='server_stockfish_v1' ? 'Verified shared Stockfish 18 Lite' : `Private local · ${pref.engineVersion || 'Stockfish 18'}`);
          setActualDepthLabel(`avg depth ${pref.actualAvgDepth ?? '—'} · d${pref.actualMinDepth ?? '—'}–${pref.actualMaxDepth ?? '—'}`);
          setStage('ready');
          return;
        }

        if (!mayAnalyze) { setStage('idle'); return; }

        const pgnText = String(m.pgn || '');
        if (!pgnText && (!Array.isArray(m.moves) || m.moves.length === 0)) {
          setStage('error');
          setErr('This game has no recorded moves to review.');
          return;
        }
        setTotalCount(Array.isArray(m.moves) && m.moves.length ? m.moves.length + 1 : 0);
        setDoneCount(0);
        setStage('preparing');
        setStageMsg(`Initializing Stockfish ${profile.variant === 'full' ? 'Full NNUE' : 'Lite'}…`);

        sfRef.current?.dispose();
        const client = new StockfishWorkerClient(profile.variant, {
          hashMb: profile.hashMb,
          onLoadProgress: (msg) => {
            if (!cancelled) setStageMsg(msg);
          },
        });
        sfRef.current = client;

        const targetDepth = profile.depth;
        const result = await runPositionByPositionAnalysis({
          initialFen: m.initialFen,
          terminationReason: m.terminationReason,
          uciOrPgnMoves: Array.isArray(m.moves) && m.moves.length ? { uciMoves: m.moves.map((x: any) => x.uci) } : { pgn: pgnText },
          targetDepth,
          multipv: profile.multipv,
          mode: 'standard',
          worker: client,
          onProgress: (msg, pct) => {
            if (cancelled) return;
            setStageMsg(msg);
            const hit = msg.match(/(\d+)\s*\/\s*(\d+)/);
            if (hit) {
              setDoneCount(Math.max(0, Number(hit[1]) - 1));
              setTotalCount(Number(hit[2]));
            } else if (pct > 0 && Array.isArray(m.moves)) {
              setDoneCount(Math.round((pct / 100) * m.moves.length));
            }
          },
          isCancelled: () => cancelled,
        });
        if (cancelled) return;

        setRows(result.rows);
        setSelPly(result.rows.length);
        setCompletedLevel(client.engineVariant === 'full' ? 'full' : 'normal');
        setAccuracyModel(ASCENDRA_ACCURACY_VERSION);
        setWhiteAcc(result.whiteAccuracy);
        setBlackAcc(result.blackAccuracy);
        setOpeningInfo(result.opening);
        const wCpl = result.rows.filter((r) => r.side === 'w').map((r) => r.cpl);
        const bCpl = result.rows.filter((r) => r.side === 'b').map((r) => r.cpl);
        const wAcpl = wCpl.length ? wCpl.reduce((a, b) => a + b, 0) / wCpl.length : null;
        const bAcpl = bCpl.length ? bCpl.reduce((a, b) => a + b, 0) / bCpl.length : null;
        setWhitePerf(
          estimatePerformanceRatingDetails({
            accuracy: result.whiteAccuracy,
            acpl: wAcpl,
            evaluatedMoveCount: wCpl.length,
            accuracyMode: 'standard',
          }).rating,
        );
        setBlackPerf(
          estimatePerformanceRatingDetails({
            accuracy: result.blackAccuracy,
            acpl: bAcpl,
            evaluatedMoveCount: bCpl.length,
            accuracyMode: 'standard',
          }).rating,
        );
        setEngineLabel(`Private local · ${result.engineVersion} (${client.engineVariant === 'full' ? 'Full NNUE' : requestedReview === 'full' ? 'Lite fallback' : 'Lite'})`);
        setActualDepthLabel(`avg depth ${result.avgDepth} · d${result.minDepth}–${result.maxDepth}`);
        setStage('ready');

        if (!localRecord) await submitReviewToServer({
          matchId,
          analysisLevel: client.engineVariant === 'full' ? 'full' : 'normal',
          targetDepth,
          multipv: profile.multipv,
          mode: 'standard',
          result,
          isCancelled:()=>cancelled,
        }).catch(() => {});
      } catch (e: any) {
        if (cancelled || e?.message === 'CANCELLED') return;
        setStage('error');
        setErr(
          e?.status === 409
            ? 'Game Review is locked while this match is still active.'
            : (e?.message || 'Unable to prepare Game Review.'),
        );
      }
    };

    void hydrateAndAnalyze().finally(endForeground);
    return () => {
      endForeground();
      cancelled = true;
      sfRef.current?.dispose();
    };
  }, [matchId, user?.id, requestedReview, reviewAttempt, prefs.reviewAutoStart]);

  useEffect(() => {
    if (stage !== 'ready' || !rows.length) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.target instanceof HTMLInputElement || e.target instanceof HTMLTextAreaElement) return;
      if (variation) {
        if (e.key === 'ArrowRight') { e.preventDefault(); setVariation(v => v && !terminalReviewPosition(v.plies[v.index]?.fen ?? '') ? {...v,index:Math.min(v.index+1,v.plies.length-1)} : v); }
        else if (e.key === 'ArrowLeft') { e.preventDefault(); setVariation(v => v ? {...v,index:Math.max(v.index-1,-1)} : v); }
        else if (e.key === 'Escape') setVariation(null);
        return;
      }
      if (e.key === 'ArrowRight') {
        e.preventDefault();
        setViewMode('review');
        setSelPly((p) => Math.min(rows.length, p + 1));
      } else if (e.key === 'ArrowLeft') {
        e.preventDefault();
        setViewMode('review');
        setSelPly((p) => Math.max(0, p - 1));
      } else if (e.key === 'Home') {
        setViewMode('review');
        setSelPly(0);
      } else if (e.key === 'End') {
        setSelPly(rows.length);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [stage, rows.length, variation]);

  const activeRow = selPly > 0 ? rows[selPly - 1] : null;
  useEffect(() => setShowBest(false), [selPly, matchId]);
  const lineFen = activeRow?.fenBefore ?? rows[0]?.fenBefore ?? new Chess().fen();
  useEffect(() => { setVariation(null); }, [lineFen, matchId, selPly]);
  useEffect(() => {
    if (viewMode !== 'review' || !scrollOnOpen.current) return;
    scrollOnOpen.current = false;
    const frame = requestAnimationFrame(() => {
      if (window.innerWidth <= 980) window.scrollTo({top:0,behavior:'instant'});
    });
    return () => cancelAnimationFrame(frame);
  }, [viewMode, selPly]);
  const beforeVariationFens = useMemo(() => activeRow ? [rows[0]?.fenBefore, ...rows.slice(0,activeRow.ply-1).map(row=>row.fenAfter)].filter((fen):fen is string=>Boolean(fen)) : [], [activeRow,rows]);
  const savedLines = useMemo(() => savedReviewLines(activeRow).map(line=>{
    const terminalIndex = line.plies.findIndex((ply,index)=>terminalReviewPosition(ply.fen,undefined,[...beforeVariationFens,...line.plies.slice(0,index).map(previous=>previous.fen)]));
    return terminalIndex >= 0 ? {...line,plies:line.plies.slice(0,terminalIndex+1)} : line;
  }), [activeRow,beforeVariationFens]);

  const canShowBest = useMemo(() => {
    if (!activeRow?.bestMoveUci || activeRow.bestMoveUci.length < 4) return false;
    const u = activeRow.bestMoveUci;
    try { return Boolean(new Chess(activeRow.fenBefore).move({from:u.slice(0,2),to:u.slice(2,4),promotion:u[4] || undefined})); } catch { return false; }
  }, [activeRow]);
  const activeFen = activeRow
    ? (showBest ? activeRow.fenBefore : activeRow.fenAfter)
    : (rows[0]?.fenBefore ?? new Chess().fen());
  const displayedFen = variation ? variation.plies[variation.index]?.fen ?? lineFen : activeFen;
  const recordedDrawReason = !variation && !showBest && selPly === rows.length && match?.outcome === 'draw' ? match.terminationReason ?? 'draw' : undefined;
  const terminal = useMemo(() => terminalReviewPosition(displayedFen, recordedDrawReason, variation ? variation.index < 0 ? beforeVariationFens.slice(0,-1) : [...beforeVariationFens,...variation.plies.slice(0,variation.index).map(p=>p.fen)] : showBest ? beforeVariationFens.slice(0,-1) : beforeVariationFens), [displayedFen, recordedDrawReason, variation, showBest, beforeVariationFens]);
  const activeArrow =
    viewMode === 'review' &&
    showBest &&
    activeRow &&
    canShowBest
      ? { from: activeRow.bestMoveUci.slice(0, 2), to: activeRow.bestMoveUci.slice(2, 4) }
      : null;
  const squareBadge =
    viewMode === 'review' &&
    !variation &&
    !showBest &&
    activeRow &&
    activeRow.uci.length >= 4 &&
    LABEL_META[activeRow.label]
      ? {
          square: activeRow.uci.slice(2, 4),
          symbol: LABEL_META[activeRow.label].short,
          icon: <MoveBadgeGlyph label={activeRow.label} size={12} color="#0b1117" />,
          color: LABEL_META[activeRow.label].color,
          title: `${activeRow.san} — ${LABEL_META[activeRow.label].name}`,
        }
      : null;
  const criticalMoments = useMemo(() => rows.filter((r) => r.isCritical), [rows]);
  const displayedEval: EngineScore | null = terminal || (variation && variation.index >= 0) ? null :
    (variation || showBest) && activeRow ? activeRow.evalBefore : activeRow?.evalAfter ?? rows[0]?.evalBefore ?? null;
  const whiteBarPct = terminal?.whitePercent ?? computeEvalPercentWhite(displayedEval);
  const whiteWinning = whiteBarPct >= 50;
  const evalShortText = terminal?.result ?? formatCompactEval(displayedEval);
  const evalLabel = terminal ? `${terminal.result} · ${terminal.reason}` : formatWhiteScore(displayedEval);
  const candidateWdl = !terminal && !showBest && !variation && activeRow && (wdlAvailablePlies == null || wdlAvailablePlies.has(activeRow.ply)) ? activeRow.wdl : null;
  const exactWdl = terminal ? {white: terminal.whitePercent === 100 ? 100 : 0, draw: terminal.whitePercent === 50 ? 100 : 0, black: terminal.whitePercent === 0 ? 100 : 0} : null;
  const displayedWdl = exactWdl ?? (candidateWdl && Object.values(candidateWdl).every(v => Number.isFinite(v) && v >= 0 && v <= 100) &&
    Math.abs(candidateWdl.white + candidateWdl.draw + candidateWdl.black - 100) <= 1.5 ? candidateWdl : null);


  const countsBySide = useMemo(() => {
    const w: Partial<Record<MoveLabel, number>> = {};
    const b: Partial<Record<MoveLabel, number>> = {};
    let totalWhite = 0, totalBlack = 0, unknownWhite = 0, unknownBlack = 0;
    for (const r of rows) {
      const white = r.side === 'w';
      if (white) totalWhite++; else totalBlack++;
      if (!Object.hasOwn(LABEL_META, r.label)) { if (white) unknownWhite++; else unknownBlack++; continue; }
      const counts = white ? w : b;
      counts[r.label] = (counts[r.label] ?? 0) + 1;
    }
    return { w, b, totalWhite, totalBlack, unknownWhite, unknownBlack };
  }, [rows]);

  const areaPathWhite = useMemo(() => {
    if (!rows.length) return '';
    const pts = [rows[0].evalBefore, ...rows.map(r=>r.evalAfter)].map((score, idx) => {
      const x = (idx / rows.length) * 100;
      const end = idx === rows.length ? terminalReviewPosition(rows[rows.length-1].fenAfter, match?.outcome === 'draw' ? match.terminationReason : undefined) : null;
      const cp = end ? (end.whitePercent - 50) * 20 : Math.max(-1000, Math.min(1000, scoreToCentipawns(score)));
      const y = 50 - (cp / 1000) * 46;
      return `${x.toFixed(1)},${y.toFixed(1)}`;
    });
    return `M 0,100 L ${pts.join(' L ')} L 100,100 Z`;
  }, [rows, match?.outcome, match?.terminationReason]);

  const matchingPlies = useMemo(() => classFilter ? rows.filter(r => r.side === classFilter.side && r.label === classFilter.label).map(r=>r.ply) : [], [classFilter,rows]);
  const jumpFiltered = (dir: -1 | 1) => {
    const target = dir === 1 ? matchingPlies.find(p=>p>selPly) : [...matchingPlies].reverse().find(p=>p<selPly);
    if (target != null) { setVariation(null); setShowBest(false); setSelPly(target); }
  };
  const openClassification = (side: 'w' | 'b', label: MoveLabel) => {
    const first = rows.find(r=>r.side===side && r.label===label);
    if (!first) return;
    startGuidedReview('coach', first.ply);
    setClassFilter({side,label});
  };

  const returnToSummary = (finished = false) => {
    if (finished && user?.id && matchId) {
      clearReviewBookmark(user.id, matchId);
      setResumeBookmark(null);
    }
    setViewMode('summary'); setSelPly(rows.length); setPanelTab('coach');
    setVariation(null); setShowBest(false); setClassFilter(null);
  };

  const preferredSide = user && (match?.blackUserId ?? match?.participants?.black?.id) === user.id ? 'b' : 'w';
  const turningPoint = useMemo(() => findTurningPoint(rows, preferredSide), [rows, preferredSide]);

  // Load any compatible saved main-line bookmark when a report becomes ready.
  useEffect(() => {
    if (stage !== 'ready' || !user?.id || !matchId || !rows.length) {
      setResumeBookmark(null);
      return;
    }
    const bm = loadReviewBookmark(user.id, matchId, {
      totalPlies: rows.length,
      accuracyVersion: accuracyModel,
      reportLevel: completedLevel,
      rows,
    });
    setResumeBookmark(bm);
  }, [stage, user?.id, matchId, rows, accuracyModel, completedLevel]);

  // Persist last main-line ply & orientation when stepping mid-way in review mode (never variations, live jobs, or final ply).
  useEffect(() => {
    if (stage !== 'ready' || viewMode !== 'review' || variation || !user?.id || !matchId || !rows.length) return;
    if (selPly <= 0) return;
    if (selPly >= rows.length) {
      clearReviewBookmark(user.id, matchId);
      setResumeBookmark(null);
      return;
    }
    const row = rows[selPly - 1];
    if (!row) return;
    const bm: ReviewBookmark = {
      userId: user.id,
      matchId,
      ply: selPly,
      moveLabel: formatMoveNotation(row.moveNumber, row.side, row.san),
      flipped,
      totalPlies: rows.length,
      accuracyVersion: accuracyModel,
      reportLevel: completedLevel,
      updatedAt: Date.now(),
    };
    saveReviewBookmark(bm);
    setResumeBookmark(bm);
  }, [stage, viewMode, variation, user?.id, matchId, rows, selPly, flipped, accuracyModel, completedLevel]);

  const firstOwnPly = rows.find(row=>row.side===preferredSide)?.ply ?? rows[0]?.ply ?? 0;
  const startGuidedReview = (tab: 'coach' | 'moves' = 'coach', ply = firstOwnPly, opts?: { restart?: boolean; orientationFlipped?: boolean; showBest?: boolean }) => {
    setViewMode('review');
    setPanelTab(tab);
    if (viewMode === 'summary') scrollOnOpen.current = true;
    setVariation(null);
    setShowBest(Boolean(opts?.showBest));
    setClassFilter(null);
    if (opts?.orientationFlipped !== undefined) setFlipped(opts.orientationFlipped);
    if (opts?.restart && user?.id && matchId) {
      clearReviewBookmark(user.id, matchId);
      setResumeBookmark(null);
    }
    setSelPly(rows.length ? Math.max(0, Math.min(rows.length, ply)) : 0);
  };

  if (!matchId) {
    if (!user) {
      return (
        <div className="card" style={{ maxWidth: 460, margin: '24px auto', textAlign: 'center' }}>
          <h2 style={{ marginTop: 0 }}>Game Review</h2>
          <p className="secondary small">Sign in to review your completed matches automatically.</p>
          <Link to="/login" className="btn btn-primary">Sign In</Link>
        </div>
      );
    }
    return (
      <div style={{ maxWidth: 760, margin: '0 auto' }}>
        <div className="page-header">
          <div>
            <h1>Game Review</h1>
            <div className="page-sub">Select a completed match for automatic move-by-move accuracy review.</div>
          </div>
          <Link to="/analysis" className="btn btn-sm">Analysis Board</Link>
        </div>
        <div className="card" style={{ padding: 0 }}>
          {loadingList || listOwner!==user.id ? (
            <div style={{ padding: 20 }}>
              <div className="skeleton" style={{ width: '60%', marginBottom: 8 }} />
              <div className="skeleton" style={{ width: '40%' }} />
            </div>
          ) : listError ? (<div role="alert" style={{padding:20}}>{listError} <button className="btn btn-sm" onClick={()=>setListRetry(n=>n+1)}>Retry</button></div>) : completedMatches.length === 0 ? (
            <div style={{ padding: 24, textAlign: 'center' }}>
              <p className="secondary small" style={{ marginTop: 0 }}>
                No completed games yet. Finish a game to unlock automatic Game Review.
              </p>
              <Link to="/play" className="btn btn-primary btn-sm">Play Online</Link>
            </div>
          ) : (
            completedMatches.map((m, idx) => {
              const w = m.participants?.white ?? { displayName: 'White', countryCode: 'UN', avatarVersion: 0 };
              const b = m.participants?.black ?? { displayName: 'Black', countryCode: 'UN', avatarVersion: 0 };
              return (
                <Link key={m.id} to={`/review?matchId=${encodeURIComponent(m.id)}`} className="review-list-row">
                  <div style={{ display: 'flex', alignItems: 'center', gap: 10, minWidth: 0 }}>
                    <PlayerAvatar userId={w.id} avatarVersion={w.avatarVersion} displayName={w.displayName} isAi={Boolean(w.isAi)} size={32} />
                    <div style={{ minWidth: 0 }}>
                      <div style={{ fontWeight: 700, fontSize: '0.92rem', display: 'flex', alignItems: 'center', gap: 5, flexWrap: 'wrap' }}>
                        <CountryFlag code={w.countryCode} width={15} height={11} />
                        <span>{w.displayName}</span>
                        <span className="muted tiny">vs</span>
                        <CountryFlag code={b.countryCode} width={15} height={11} />
                        <span>{b.displayName}</span>
                      </div>
                      <div className="tiny muted">
                        {m.timeControlLabel} · {fullMoveCountText(m.moves?.length ?? 0)} · {m.outcome?.replace('_', ' ') ?? m.status}
                      </div>
                    </div>
                  </div>
                  <span className={`badge ${idx === 0 ? 'badge-gold' : ''}`}>
                    {idx === 0 ? 'Latest' : 'Review'}
                  </span>
                </Link>
              );
            })
          )}
        </div>
      </div>
    );
  }

  const pWhite = match?.participants?.white ?? { displayName: 'White', countryCode: 'UN', rating: null, avatarVersion: 0 };
  const pBlack = match?.participants?.black ?? { displayName: 'Black', countryCode: 'UN', rating: null, avatarVersion: 0 };
  const topPlayer = flipped ? pWhite : pBlack;
  const bottomPlayer = flipped ? pBlack : pWhite;
  const topIsWhite = flipped;
  const bottomIsWhite = !flipped;

  if (stage === 'loading' || stage === 'preparing') {
    const pct = totalCount > 0 ? Math.min(100, Math.round((doneCount / totalCount) * 100)) : 0;
    return (
      <div className="gr-shell">
        <div className="gr-header">
          <div className="gr-header-title">
            <Link to="/review" className="btn btn-sm btn-ghost btn-icon" aria-label="Back to games">
              <ArrowLeft size={18} />
            </Link>
            <h1>Game Review</h1>
          </div>
        </div>
        <section className="card gr-preparing-card" role="status" aria-live="polite">
          <div className="gr-preparing-icon"><Cpu size={26} /></div>
          <span className="badge badge-gold">{requestedReview === 'full' ? 'Full review' : 'Normal review'}</span>
          <h2>{stage === 'loading' ? 'Preparing your Game Review' : 'Analyzing your game'}</h2>
          {match && <div className="gr-preparing-match">
            <span>{pWhite.displayName}</span><span className="tiny muted">vs</span><span>{pBlack.displayName}</span>
          </div>}
          <p className="secondary small">Preparing your move analysis, accuracy and key moments.</p>
          <div className="gr-preparing-progress">
            <div className="gr-preparing-progress-label">
              <span>{totalCount > 0 ? `${doneCount} of ${totalCount} positions evaluated` : 'Preparing engine'}</span>
              {totalCount > 0 && <strong>{pct}%</strong>}
            </div>
            <progress aria-label="Review progress" max={totalCount || 1} {...(totalCount > 0 ? { value: doneCount } : {})} />
          </div>
          <p className="tiny muted gr-preparing-status">{stageMsg}</p>
          <Link to="/review" className="btn btn-sm btn-ghost">Back to games</Link>
        </section>
      </div>
    );
  }

  if(stage==='idle')return <div className="card"><h2>Game Review</h2><p>Automatic review is disabled.</p><button className="btn btn-primary" onClick={()=>{manualReviewId.current=matchId;retryReview(n=>n+1);}}>Start analysis</button> <Link to="/review">Back to games</Link></div>;

  if (stage === 'error') {
    return (
      <div className="gr-shell">
        <div className="gr-header">
          <div className="gr-header-title">
            <Link to="/review" className="btn btn-sm btn-ghost btn-icon" aria-label="Back to games">
              <ArrowLeft size={18} />
            </Link>
            <h1>Game Review</h1>
          </div>
        </div>
        <div className="card" style={{ maxWidth: 500, width: '100%', margin: '28px auto', textAlign: 'center', padding: 26 }}>
          <div className="notice notice-error" style={{ marginBottom: 14 }}>{err}</div>
          <div style={{ display: 'flex', justifyContent: 'center', gap: 8, flexWrap: 'wrap' }}>
            <button type="button" className="btn btn-primary btn-sm" onClick={() => retryReview((n) => n + 1)}>
              Retry Review
            </button>
            <Link to="/review" className="btn btn-sm">Back to Games</Link>
          </div>
        </div>
      </div>
    );
  }

  const moveItems = rows.map((r) => ({ ply: r.ply, san: r.san, label: Object.hasOwn(LABEL_META, r.label) ? r.label : undefined }));
  const resultLabel = match?.outcome === 'white_win' ? '1 – 0' : match?.outcome === 'black_win' ? '0 – 1' : '½ – ½';

  const jumpCritical = (dir: -1 | 1) => {
    const targets =
      dir === 1
        ? criticalMoments.filter((c) => c.ply > selPly)
        : [...criticalMoments].reverse().filter((c) => c.ply < selPly);
    if (targets[0]) {
      setViewMode('review');
      setSelPly(targets[0].ply);
    }
  };

  const handleGraphClick = (e: React.MouseEvent<SVGSVGElement>) => {
    if (!rows.length) return;
    const rect = e.currentTarget.getBoundingClientRect();
    const ratio = Math.max(0, Math.min(1, (e.clientX - rect.left) / Math.max(1, rect.width)));
    startGuidedReview('coach', Math.min(rows.length, Math.max(0, Math.round(ratio * rows.length))));
  };

  const handleNext = () => {
    if (variation) {
      if (terminal) return;
      setVariation({
        ...variation,
        index: Math.min(variation.plies.length - 1, variation.index + 1),
      });
      return;
    }
    if (selPly < rows.length) setSelPly((p) => p + 1); else returnToSummary(true);
  };

  const handlePrev = () => {
    if (variation) {
      setVariation({ ...variation, index: Math.max(-1, variation.index - 1) });
      return;
    }
    if (selPly > 0) setSelPly((p) => p - 1);
  };

  const renderEvalGraph = () => (
    <div className="gr-graph-section"><div className="gr-section-caption"><span>Evaluation</span><span>White perspective</span></div><div className="gr-graph-area-wrap">
      <svg
        viewBox="0 0 100 100"
        className="gr-graph-box"
        preserveAspectRatio="none"
        onClick={handleGraphClick}
        role="img"
        aria-label="Evaluation graph — click to jump to a move"
        tabIndex={0}
        onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); startGuidedReview('coach'); } }}
      >
        <path d={areaPathWhite} fill="#eef1f5" />
        <line x1="0" y1="50" x2="100" y2="50" stroke="rgba(110,120,132,0.5)" strokeWidth="1" />
        {rows.length > 0 && selPly > 0 && viewMode === 'review' && (
          <line
            x1={(selPly / rows.length) * 100}
            y1="0"
            x2={(selPly / rows.length) * 100}
            y2="100"
            stroke="#5d9948"
            strokeWidth="1.6"
          />
        )}
      </svg>
    </div></div>
  );

  const renderWdl = () => displayedWdl ? (
    <div className="gr-wdl" aria-label="Win draw loss probabilities">
      <div className="gr-wdl-title tiny muted">{terminal ? 'W / D / L · final result' : 'W / D / L · model estimate for displayed position'}</div>
      <div className="gr-wdl-bar" aria-hidden="true">
        <span style={{ flex: displayedWdl.white, background: '#eef1f5' }} />
        <span style={{ flex: displayedWdl.draw, background: '#8995a2' }} />
        <span style={{ flex: displayedWdl.black, background: '#252c35' }} />
      </div>
      <div className="gr-wdl-values tiny">
        <span>White {displayedWdl.white.toFixed(1)}%</span>
        <span>Draw {displayedWdl.draw.toFixed(1)}%</span>
        <span>Black {displayedWdl.black.toFixed(1)}%</span>
      </div>
    </div>
  ) : null;

  const classCount = (side: 'w' | 'b', label: MoveLabel) => {
    const count = countsBySide[side][label] ?? 0;
    return count ? <button type="button" className="gr-class-count gr-class-link" aria-label={`${side === 'w' ? 'White' : 'Black'} ${LABEL_META[label].name} (${count})`} onClick={()=>openClassification(side,label)}>{count}</button> :
      <span className="gr-class-count" aria-label={`${side === 'w' ? 'White' : 'Black'} ${LABEL_META[label].name} (0)`}>0</span>;
  };
  const renderClassTable = () => (
    <div>
      <div className="gr-class-table gr-class-head">
        <div className="gr-class-head-group"><span>W<span className="gr-side-full">hite</span></span><span>Classification</span><span>B<span className="gr-side-full">lack</span></span></div>
        <div className="gr-class-head-group gr-class-head-mobile" aria-hidden="true"><span>W</span><span>Move quality</span><span>B</span></div>
      </div>
      <div className="gr-class-table gr-class-rows">
        {CLASS_ORDER.filter((k) => {
          // Always show the core Chess.com tiers cleanly in Summary mode, hide empty rare rows.
          if (k === 'brilliant' || k === 'great' || k === 'best' || k === 'excellent' || k === 'good' || k === 'book' || k === 'inaccuracy' || k === 'mistake' || k === 'missed_win' || k === 'blunder') {
            return true;
          }
          return (countsBySide.w[k] ?? 0) > 0 || (countsBySide.b[k] ?? 0) > 0;
        }).map((k) => (
          <div className="gr-class-entry" key={k}>
            {classCount('w', k)}
            <span className="gr-class-row-center">
              <span className="gr-class-pill" style={{ background: LABEL_META[k].color }}>
                <MoveBadgeGlyph label={k} size={12} color="#0b1117" />
              </span>
              <span style={{ color: LABEL_META[k].color }}>{LABEL_META[k].name}</span>
            </span>
            {classCount('b', k)}
          </div>
        ))}
        {(countsBySide.unknownWhite > 0 || countsBySide.unknownBlack > 0) && <div className="gr-class-entry">
          <span className="gr-class-count">{countsBySide.unknownWhite}</span>
          <span className="gr-class-row-center muted">Other / unclassified</span>
          <span className="gr-class-count">{countsBySide.unknownBlack}</span>
        </div>}
        <div className="gr-class-entry gr-class-total-entry"><span className="gr-class-count gr-class-total" aria-label="White moves">{countsBySide.totalWhite}</span>
        <span className="gr-class-row-center gr-class-total">Total moves</span>
        <span className="gr-class-count gr-class-total" aria-label="Black moves">{countsBySide.totalBlack}</span></div>
      </div>
    </div>
  );

  const renderCoachCard = (className: string) => {
    const meta = activeRow ? LABEL_META[activeRow.label] : null;
    return (
      <div className={`gr-coach-card ${className}`} data-testid={`coach-card-${className}`}>
        <div className="gr-coach-avatar" aria-hidden="true">
          <Compass size={22} />
        </div>
        <div className="gr-coach-bubble">
          {terminal ? (
            <>
              <div className="gr-coach-headline">
                {!variation && activeRow && meta && <span className="gr-coach-badge" style={{ background: meta.color }}><MoveBadgeGlyph label={activeRow.label} size={11} color="#0b1117" /><span>{meta.name}</span></span>}
                {!variation && activeRow && <span>{activeRow.moveNumber}{activeRow.side==='w'?'.':'...'} {activeRow.san}</span>}
                {variation && variation.plies[variation.index] && <span>{variation.plies[variation.index].san}</span>}
                <span className="gr-terminal-result">{terminal.result}</span><span>{terminal.reason}</span>
              </div>
              <div className="gr-coach-text">{terminal.whitePercent === 100 ? 'White won.' : terminal.whitePercent === 0 ? 'Black won.' : 'Drawn position.'} {variation ? 'Return to the main game to continue reviewing.' : 'This is the final position; no further moves.'}</div>
            </>
          ) : variation ? (
            <>
              <div className="gr-coach-headline">Alternative line #{variation.rank}</div>
              <div className="gr-coach-text">{variation.index >= 0 ? 'Exploring a suggested continuation. This new position has not been evaluated.' : 'Position before the played move.'} Return to the main game to continue review.</div>
            </>
          ) : showBest && activeRow && canShowBest ? (
            <>
              <div className="gr-coach-headline">Best continuation · {activeRow.bestMoveSan || activeRow.bestMoveUci}</div>
              <div className="gr-coach-text">Position before {activeRow.san}. Engine evaluation {formatWhiteScore(activeRow.evalBefore)} at depth {activeRow.depth}. The arrow shows the engine's recommended move.</div>
            </>
          ) : activeRow && meta ? (
            <>
              <div className="gr-coach-headline">
                <span className="gr-coach-badge" style={{ background: meta.color }}>
                  <MoveBadgeGlyph label={activeRow.label} size={11} color="#0b1117" />
                  <span>{meta.name}</span>
                </span>
                <span>
                  {activeRow.moveNumber}
                  {activeRow.side === 'w' ? '.' : '...'} {activeRow.san}
                </span>
                <span className="tiny muted" style={{ marginLeft: 'auto', fontVariantNumeric: 'tabular-nums' }}>
                  {formatWhiteScore(activeRow.evalAfter)}
                </span>
              </div>
              <div className="gr-coach-text">
                {activeRow.commentary || 'Engine-evaluated position.'}
                {activeRow.bestMoveSan && activeRow.label !== 'best' && activeRow.label !== 'brilliant'
                  ? ` Best move: ${activeRow.bestMoveSan}.`
                  : ''}
              </div>
            </>
          ) : (
            <>
              <div className="gr-coach-headline">
                <span>Game Review · {resultLabel}</span>
              </div>
              <div className="gr-coach-text">
                {openingInfo ? `${openingInfo.eco} ${openingInfo.name}. ` : ''}
                White {formatAccuracy(whiteAcc, '—')} vs Black {formatAccuracy(blackAcc, '—')}. Tap Next to walk through each move.
              </div>
            </>
          )}
        </div>
      </div>
    );
  };

  const renderSavedLines = () => terminal ? (variation ? <button type="button" className="btn btn-sm btn-ghost" onClick={()=>setVariation(null)}>Back to main game</button> : null) : (viewMode === 'review' && activeRow && <div className="gr-saved-line" aria-label="Saved engine continuation"><div className="gr-section-caption"><span>Engine continuations</span><span>White POV</span></div>
            {savedLines.length ? savedLines.map(line => <div className={`gr-saved-line-option ${variation?.rank===line.rank ? 'selected' : ''}`} key={line.rank}>
              <div className="gr-saved-line-head"><strong>{line.rank === 1 ? 'Best line' : `Alternative ${line.rank}`}</strong><span>{formatWhiteScore(line.score)} · d{line.depth || '—'}</span></div>
              <div className="gr-saved-line-moves">
                {line.plies.map((move,index)=><button key={`${move.uci}-${index}`} type="button" className={`btn btn-sm btn-ghost ${variation?.rank===line.rank && variation.index===index ? 'active' : ''}`} aria-label={`Explore ${line.rank===1?'saved line':`alternative ${line.rank}`}: ${move.san}`} aria-pressed={Boolean(variation?.rank===line.rank && variation.index===index)} onClick={()=>{ setShowBest(false); setVariation({rank:line.rank,plies:line.plies,index}); }}>
                  {move.side==='w' ? `${move.moveNumber}. ` : index===0 ? `${move.moveNumber}… ` : ''}{move.san}
                </button>)}
              </div>
            </div>) : <span className="tiny muted">No saved legal continuation for this move.</span>}
            {variation && <button type="button" className="btn btn-sm btn-ghost" onClick={()=>setVariation(null)}>Back to main game</button>}
          </div> );

  const renderNavBar = (extraClass: string) => (
    <div className={`gr-nav-bar ${extraClass}`}>
      {classFilter && <div className="gr-class-filter" aria-label="Classification filter">
        <span>{classFilter.side === 'w' ? 'White' : 'Black'} {LABEL_META[classFilter.label].name} · {matchingPlies.includes(selPly) ? matchingPlies.indexOf(selPly)+1 : '—'}/{matchingPlies.length}</span>
        <button type="button" className="btn btn-sm btn-icon" aria-label="Previous matching move" disabled={!matchingPlies.some(p=>p<selPly)} onClick={()=>jumpFiltered(-1)}><ChevronLeft size={16}/></button>
        <button type="button" className="btn btn-sm btn-icon" aria-label="Next matching move" disabled={!matchingPlies.some(p=>p>selPly)} onClick={()=>jumpFiltered(1)}><ChevronRight size={16}/></button>
        <button type="button" className="btn btn-sm btn-ghost" onClick={()=>setClassFilter(null)}>All moves</button>
      </div>}
      <div className="gr-nav-tools">
        <div style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
          <button type="button" className="btn btn-sm" onClick={() => returnToSummary(false)}>
            Summary
          </button>
          <button type="button" className="btn btn-sm btn-icon" title="Previous critical moment" aria-label="Previous critical moment" onClick={() => jumpCritical(-1)}>
            <SkipBack size={15} />
          </button>
          <button type="button" className="btn btn-sm btn-icon" title="Next critical moment" aria-label="Next critical moment" onClick={() => jumpCritical(1)}>
            <SkipForward size={15} />
          </button>
          <span className="tiny muted" style={{ fontVariantNumeric: 'tabular-nums', paddingLeft: 2 }}>
            {variation ? `Line ${variation.index + 1}/${variation.plies.length}` : `Move ${Math.ceil(selPly / 2)}/${Math.ceil(rows.length / 2)}${activeRow ? activeRow.side === 'w' ? ' · W' : ' · B' : ''}`}
          </span>
        </div>
        <div style={{ display: 'flex', alignItems: 'center', gap: 5 }}>
          {activeRow && canShowBest && !variation && (
            <button
              type="button"
              className="btn btn-sm"
              aria-pressed={showBest}
              aria-label={showBest ? 'Show played move' : 'Show best move'}
              onClick={() => { setVariation(null); setShowBest((v) => !v); }}
            >
              <Lightbulb size={14} /> {showBest ? 'Played' : 'Best'}
            </button>
          )}
          <button type="button" className="btn btn-sm btn-ghost btn-icon" onClick={() => setFlipped((f) => !f)} title="Flip board" aria-label="Flip board">
            <RotateCw size={15} />
          </button>
        </div>
      </div>
      <div className="gr-nav-primary">
                  <button
                    type="button"
                    className="btn btn-sm btn-icon"
                    style={{ minHeight: 44 }}
                    title="First move"
                    aria-label="First move"
                    onClick={() => {
                      setSelPly(0);
                      if (user?.id && matchId) {
                        clearReviewBookmark(user.id, matchId);
                        setResumeBookmark(null);
                      }
                    }}
                    disabled={Boolean(variation) || selPly === 0}
                  >
                    <ChevronFirst size={18} />
                  </button>
        <button type="button" className="btn btn-sm btn-icon" style={{ minHeight: 44 }} title="Previous move" aria-label="Previous move" onClick={handlePrev} disabled={variation ? variation.index <= -1 : selPly === 0}>
          <ChevronLeft size={18} />
        </button>
        <button
          type="button"
          className="gr-next-btn"
          onClick={handleNext}
          disabled={variation ? Boolean(terminal) || variation.index >= variation.plies.length - 1 : false}
        >
          <span>{variation ? 'Next Line Move' : selPly === 0 ? 'Start Review' : selPly >= rows.length ? 'Finish Review' : 'Next'}</span>
          <ChevronRight size={18} />
        </button>
        <button type="button" className="btn btn-sm btn-icon" style={{ minHeight: 44 }} title="Last move" aria-label="Last move" onClick={() => setSelPly(rows.length)} disabled={Boolean(variation) || selPly >= rows.length}>
          <ChevronLast size={18} />
        </button>
      </div>
    </div>
  );

  return (
    <div className="gr-shell" data-view-mode={viewMode}>
      <div className="gr-header">
        <div className="gr-header-title">
          <Link to="/review" className="btn btn-sm btn-ghost btn-icon" aria-label="All games" title="All games">
            <ArrowLeft size={18} />
          </Link>
          <div style={{ minWidth: 0 }}>
            <h1>{viewMode === 'summary' ? 'Game Review' : 'Move Review'}</h1>
            <div className="gr-header-sub">
              {openingInfo ? `${openingInfo.eco} · ${openingInfo.name} · ` : ''}
              {match?.timeControlLabel} · {fullMoveCountText(rows.length)} · {completedLevel === 'full' ? 'Full' : 'Normal'} · {engineLabel} ({actualDepthLabel})
            </div>
          </div>
        </div>
        <div className="gr-header-actions">
          {completedLevel === 'normal' && viewMode === 'summary' && (
            <button
              type="button"
              className="btn btn-sm"
              title="Optional first-time download: 108 MiB; deeper analysis"
              onClick={() => {
                manualReviewId.current = matchId;
                setFullMatchId(matchId);
                retryReview((n) => n + 1);
              }}
            >
              Full Review
            </button>
          )}

        </div>
      </div>

      <div className="gr-workspace">
        <div className="gr-board-col" ref={boardRef}>
          {viewMode === 'summary' && <div className="gr-final-caption"><span>Final position</span><span>{terminal ? `${terminal.result} · ${terminal.reason}` : resultLabel}</span></div>}

          {prefs.reviewShowEvalBar && (viewMode === 'review' || viewMode === 'summary') && (
            <div className={`gr-eval-horiz ${terminal ? 'gr-eval-terminal' : displayedEval ? '' : 'gr-eval-unknown'}`} aria-hidden="true">
              <div className="gr-eval-horiz-fill" style={{ width: `${whiteBarPct.toFixed(1)}%` }} />
              <span className={`gr-eval-horiz-label ${terminal?.whitePercent === 100 ? 'gr-terminal-white' : ''}`}>{evalLabel}</span>
            </div>
          )}

          <div className="gr-player-strip gr-board-aligned">
            <div className="gr-player-left">
              <PlayerAvatar userId={topPlayer.id} avatarVersion={topPlayer.avatarVersion} displayName={topPlayer.displayName} isAi={Boolean(topPlayer.isAi)} size={28} />
              <div className="gr-player-name">
                <span className={`gr-side-dot ${topIsWhite ? 'white' : 'black'}`} aria-hidden="true" />
                <CountryFlag code={topPlayer.countryCode} width={15} height={11} />
                <span className="name-text">{topPlayer.displayName}</span>
                {topPlayer.rating ? <span className="tiny muted">({topPlayer.rating})</span> : null}
              </div>
            </div>
            <span className={`gr-acc-pill ${topIsWhite ? 'white' : 'black'}`}>
              {formatAccuracy(topIsWhite ? whiteAcc : blackAcc, '—')}
            </span>
          </div>

          <div className="gr-board-with-eval" style={!prefs.reviewShowEvalBar?{gridTemplateColumns:"minmax(0,1fr)"}:undefined}>
            {prefs.reviewShowEvalBar && <div className="gr-eval-wrap" aria-label={`Evaluation ${evalLabel}`}>
              <div className={`gr-eval-bar ${terminal ? 'gr-eval-terminal' : displayedEval ? '' : 'gr-eval-unknown'}`}>
                <div
                  className={`gr-eval-fill ${flipped ? 'top' : 'bottom'}`}
                  style={{ height: `${whiteBarPct.toFixed(1)}%` }}
                />
                <span
                  className={`gr-eval-label ${
                    flipped
                      ? (whiteWinning ? 'flipped-white' : 'flipped-black')
                      : (whiteWinning ? 'light-side' : 'dark-side')
                  }`}
                >
                  {evalShortText}
                </span>
              </div>
            </div>}

            <div className="gr-board-square">
              <ChessBoard
                fen={displayedFen}
                flipped={flipped}
                interactive={false}
                lastMove={
                  !variation && !showBest && activeRow && activeRow.uci.length >= 4
                    ? { from: activeRow.uci.slice(0, 2), to: activeRow.uci.slice(2, 4) }
                    : null
                }
                bestMoveArrow={!prefs.reviewShowBestArrow || variation ? null : activeArrow}
                squareBadge={squareBadge}
              />
            </div>
          </div>

          <div className="gr-player-strip gr-board-aligned">
            <div className="gr-player-left">
              <PlayerAvatar userId={bottomPlayer.id} avatarVersion={bottomPlayer.avatarVersion} displayName={bottomPlayer.displayName} isAi={Boolean(bottomPlayer.isAi)} size={28} />
              <div className="gr-player-name">
                <span className={`gr-side-dot ${bottomIsWhite ? 'white' : 'black'}`} aria-hidden="true" />
                <CountryFlag code={bottomPlayer.countryCode} width={15} height={11} />
                <span className="name-text">{bottomPlayer.displayName}</span>
                {bottomPlayer.rating ? <span className="tiny muted">({bottomPlayer.rating})</span> : null}
              </div>
            </div>
            <span className={`gr-acc-pill ${bottomIsWhite ? 'white' : 'black'}`}>
              {formatAccuracy(bottomIsWhite ? whiteAcc : blackAcc, '—')}
            </span>
          </div>

          {viewMode === 'review' && activeRow && <div className="gr-current-pair" aria-label="Current move pair">
            <span>{activeRow.moveNumber}.</span>{(['w','b'] as const).map(side => {
              const entry = rows.find(r=>r.moveNumber===activeRow.moveNumber && r.side===side);
              return entry ? <button type="button" key={side} aria-pressed={entry.ply===selPly} onClick={()=>{setVariation(null);setShowBest(false);setSelPly(entry.ply);}}><span className={`gr-side-dot ${side==='w'?'white':'black'}`}/><span>{entry.san}</span><MoveBadgeGlyph label={entry.label} size={13} color={LABEL_META[entry.label]?.color}/></button> : <span key={side}>—</span>;
            })}
          </div>}
          {viewMode === 'review' && renderCoachCard('gr-coach-mobile')}
          {compactLayout && renderSavedLines()}
          {viewMode === 'review' && renderNavBar('gr-nav-mobile card-elevated')}
        </div>

        {/* Right Panel (Desktop) / Below Board (Mobile) */}
        <aside className="gr-panel" aria-label="Game Review panel">
          {viewMode === 'summary' ? (
            <>
              <div className="gr-panel-scroll">
                {/* Summary Mode — matches Chess.com "Game Review - Chess Terms" & mobile summary */}
                <div className="gr-section-caption"><span>Match accuracy</span><span>Engine estimate</span></div>
                <div className="gr-summary-players">
                  <div className="gr-summary-player">
                    <PlayerAvatar userId={pWhite.id} avatarVersion={pWhite.avatarVersion} displayName={pWhite.displayName} isAi={Boolean(pWhite.isAi)} size={34} />
                    <span className="gr-summary-name">
                      <span className="gr-side-dot white" style={{ display: 'inline-block', marginRight: 5, verticalAlign: 'middle' }} aria-hidden="true" />
                      {pWhite.displayName}
                    </span>
                    <div className="gr-summary-score white" aria-label="White Accuracy">
                      {formatAccuracy(whiteAcc, '—')}
                    </div>
                    {whitePerf && <span className="tiny muted">Est. ~{whitePerf}</span>}
                  </div>
                  <div className="gr-summary-vs">
                    <span className="gr-summary-result">{resultLabel}</span>
                    <span className="tiny muted">{match?.terminationReason?.replace('_', ' ') ?? 'Completed'}</span>
                  </div>
                  <div className="gr-summary-player">
                    <PlayerAvatar userId={pBlack.id} avatarVersion={pBlack.avatarVersion} displayName={pBlack.displayName} isAi={Boolean(pBlack.isAi)} size={34} />
                    <span className="gr-summary-name">
                      <span className="gr-side-dot black" style={{ display: 'inline-block', marginRight: 5, verticalAlign: 'middle' }} aria-hidden="true" />
                      {pBlack.displayName}
                    </span>
                    <div className="gr-summary-score black" aria-label="Black Accuracy">
                      {formatAccuracy(blackAcc, '—')}
                    </div>
                    {blackPerf && <span className="tiny muted">Est. ~{blackPerf}</span>}
                  </div>
                </div>

                {turningPoint && (
                  <button
                    type="button"
                    className="gr-turning-point"
                    onClick={() => startGuidedReview('coach', turningPoint.ply, { showBest: true })}
                  >
                    <span>Turning point · {turningPoint.moveLabel}</span>
                    <span className="tiny muted">−{turningPoint.winLossPct} pp</span>
                  </button>
                )}

                {renderEvalGraph()}
                {renderWdl()}
                {renderClassTable()}

                <div className="tiny muted" style={{ textAlign: 'center' }} title="Accuracy is Ascendra's engine-based estimate; engine depth and evaluations may differ.">
                  Ascendra accuracy · {accuracyModel === 'unknown' ? 'saved model unknown' : accuracyModel}
                </div>

                <div className="gr-mobile-summary-cta">
                  <div className="gr-resume-row">
                    {resumeBookmark ? (
                      <>
                        <button
                          type="button"
                          className="gr-next-btn gr-start-btn"
                          onClick={() => startGuidedReview('coach', resumeBookmark.ply, { orientationFlipped: resumeBookmark.flipped })}
                        >
                          <span>Continue review · {resumeBookmark.moveLabel}</span>
                          <ChevronRight size={20} />
                        </button>
                        <button
                          type="button"
                          className="btn btn-sm"
                          onClick={() => startGuidedReview('coach', firstOwnPly, { restart: true })}
                        >
                          Start from beginning
                        </button>
                      </>
                    ) : (
                      <button
                        type="button"
                        className="gr-next-btn gr-start-btn"
                        onClick={() => startGuidedReview('coach')}
                      >
                        <span>Start Review</span>
                        <ChevronRight size={20} />
                      </button>
                    )}
                  </div>
                  <div className="gr-summary-links">
                    <button type="button" className="gr-summary-link" onClick={() => startGuidedReview('moves')}>
                      Moves ({Math.ceil(rows.length / 2)})
                    </button>
                  </div>
                </div>
              </div>

              <div className="gr-summary-footer gr-summary-footer-desktop">
                <div className="gr-resume-row">
                  {resumeBookmark ? (
                    <>
                      <button
                        type="button"
                        className="gr-next-btn gr-start-btn"
                        onClick={() => startGuidedReview('coach', resumeBookmark.ply, { orientationFlipped: resumeBookmark.flipped })}
                      >
                        <span>Continue review · {resumeBookmark.moveLabel}</span>
                        <ChevronRight size={20} />
                      </button>
                      <button
                        type="button"
                        className="btn btn-sm"
                        onClick={() => startGuidedReview('coach', firstOwnPly, { restart: true })}
                      >
                        Start from beginning
                      </button>
                    </>
                  ) : (
                    <button
                      type="button"
                      className="gr-next-btn gr-start-btn"
                      onClick={() => startGuidedReview('coach')}
                    >
                      <span>Start Review</span>
                      <ChevronRight size={20} />
                    </button>
                  )}
                </div>
                <div className="gr-summary-links">
                  <button type="button" className="gr-summary-link" onClick={() => startGuidedReview('moves')}>
                    Moves ({Math.ceil(rows.length / 2)})
                  </button>
                </div>
              </div>
            </>
          ) : (
            <>
              <div className="gr-panel-tabs" role="tablist">
                <button
                  type="button"
                  role="tab"
                  aria-selected={panelTab === 'coach'}
                  className={`gr-panel-tab ${panelTab === 'coach' ? 'active' : ''}`}
                  onClick={() => setPanelTab('coach')}
                >
                  Coach
                </button>
                <button
                  type="button"
                  role="tab"
                  aria-selected={panelTab === 'moves'}
                  className={`gr-panel-tab ${panelTab === 'moves' ? 'active' : ''}`}
                  onClick={() => setPanelTab('moves')}
                >
                  Moves ({Math.ceil(rows.length / 2)})
                </button>
              </div>

              <div className="gr-panel-scroll">
                {panelTab === 'coach' && (
                  <>
                    {renderCoachCard('gr-coach-desktop')}
                    {!compactLayout && renderSavedLines()}
                    {renderEvalGraph()}
                    {renderWdl()}
                    <div className="gr-acc-grid">
                      <div className="gr-acc-box white-box">
                        <div className="tiny muted">White Accuracy</div>
                        <div className="gr-acc-num">{formatAccuracy(whiteAcc, '—')}</div>
                      </div>
                      <div className="gr-acc-box">
                        <div className="tiny muted">Black Accuracy</div>
                        <div className="gr-acc-num">{formatAccuracy(blackAcc, '—')}</div>
                      </div>
                    </div>
                  </>
                )}

                {panelTab === 'moves' && (
                  <MoveList
                    moves={moveItems}
                    selectedPly={selPly}
                    onSelectPly={(ply) => setSelPly(ply)}
                    autoFollowLatest={false}
                    height={360}
                  />
                )}


              </div>

              {renderNavBar('gr-nav-desktop')}
            </>
          )}
        </aside>
      </div>
    </div>
  );
};
