import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { Chess } from 'chess.js';
import { ChevronFirst, ChevronLast, ChevronLeft, ChevronRight, Play, RotateCw, SkipBack, SkipForward } from 'lucide-react';
import { ChessBoard } from '../components/ChessBoard';
import { CountryFlag } from '../components/CountryFlag';
import { MoveList } from '../components/MoveList';
import { EngineLinesPanel, VariationControls, type ExploredVariation } from '../components/EngineLinesPanel';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { StockfishWorkerClient, type EngineLine } from '../engine/stockfishWorker';
import { formatWhiteScore, LABEL_META, type MoveLabel } from '../chess/classifier';
import { estimatePerformanceRatingDetails, scoreToCentipawns, formatAccuracy } from '../chess/accuracyCore.mjs';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import {
  runPositionByPositionAnalysis,
  submitReviewToServer,
  type FullReviewedPly,
  reconstructCachedReview,
  REVIEW_PROFILES,
  beginForegroundReview,
} from '../services/reviewSync';

const CLASS_ORDER: MoveLabel[] = ['brilliant', 'great', 'best', 'excellent', 'good', 'book', 'forced', 'inaccuracy', 'mistake', 'missed_win', 'blunder'];

/**
 * Clean, Chess.com-caliber automatic Game Review.
 * Excludes manual PGN editors, engine depth/line selectors, accuracy pickers, and job queues.
 * All manual PGN/FEN/engine controls live strictly on `/analysis`.
 */
export const GameReviewPage: React.FC = () => {
  const { user } = useAuth();
  const [params] = useSearchParams();
  const matchId = params.get('matchId');

  const [completedMatches, setCompletedMatches] = useState<any[]>([]);
  const [loadingList, setLoadingList] = useState(false);

  const [match, setMatch] = useState<any | null>(null);
  const [stage, setStage] = useState<'loading' | 'preparing' | 'ready' | 'error'>('loading');
  const [stageMsg, setStageMsg] = useState('Loading game…');
  const [doneCount, setDoneCount] = useState(0);
  const [totalCount, setTotalCount] = useState(0);
  const [engineLabel, setEngineLabel] = useState('');
  const [actualDepthLabel, setActualDepthLabel] = useState('');
  const [fullMatchId, setFullMatchId] = useState<string | null>(null);
  const requestedReview = matchId && fullMatchId === matchId ? 'full' : 'normal';
  const [reviewAttempt, retryReview] = useState(0);
  const [completedLevel, setCompletedLevel] = useState<'normal' | 'full'>('normal');
  const [err, setErr] = useState<string | null>(null);

  const [rows, setRows] = useState<FullReviewedPly[]>([]);
  const [whiteAcc, setWhiteAcc] = useState<number | null>(null);
  const [blackAcc, setBlackAcc] = useState<number | null>(null);
  const [accuracyModel, setAccuracyModel] = useState('chess-review-v3.2-standard');
  const [whitePerf, setWhitePerf] = useState<number | null>(null);
  const [blackPerf, setBlackPerf] = useState<number | null>(null);
  const [openingInfo, setOpeningInfo] = useState<{ eco: string; name: string } | null>(null);
  const [selPly, setSelPly] = useState(0);
  const [variation, setVariation] = useState<ExploredVariation | null>(null);
  const [positionLines, setPositionLines] = useState<EngineLine[]>([]);
  const [wantLines, setWantLines] = useState(false);
  const [lineStatus, setLineStatus] = useState('');
  const [showBest, setShowBest] = useState(false);
  const [flipped, setFlipped] = useState(false);
  const [guidedOpen, setGuidedOpen] = useState(false);

  const sfRef = useRef<StockfishWorkerClient | null>(null);
  const cancelRef = useRef(false);

  // Clean list of completed games when no matchId is selected (NEVER loads a demo PGN!)
  useEffect(() => {
    if (matchId || !user) return;
    setLoadingList(true);
    apiRequest<{ matches?: any[] }>('/api/v1/matches')
      .then((d) => {
        const eligible = (d.matches ?? []).filter((m) => m.status === 'completed' && (m.moves?.length ?? 0) >= 2);
        setCompletedMatches(eligible);
      })
      .catch(() => {})
      .finally(() => setLoadingList(false));
  }, [matchId, user]);

  // Automatic load + cache check + strongest practical Stockfish analysis (no user button!)
  useEffect(() => {
    if (!matchId) return;
    if (!user) { setStage('error'); setErr('Sign in to view your game review.'); return; }

    cancelRef.current = false;
    let cancelled = false;
    const endForeground = beginForegroundReview();
    setErr(null);
    setStage('loading');
    setStageMsg('Loading game…');
    setRows([]);
    setWhitePerf(null);
    setBlackPerf(null);
    setGuidedOpen(false);
    setSelPly(0);

    const hydrateAndAnalyze = async () => {
      try {
        const m = await apiRequest<any>(`/api/v1/matches/${encodeURIComponent(matchId)}`);
        if (cancelled) return;
        setMatch(m);
        setFlipped(m.blackUserId === user.id);

        // Check existing persisted review first
        const revData = await apiRequest<any>(`/api/v1/matches/${encodeURIComponent(matchId)}/review`).catch(() => null);
        if (cancelled) return;
        const profile = REVIEW_PROFILES[requestedReview];
        const pref = requestedReview === 'full' ? revData?.full : (revData?.preferred ?? revData?.normal);
        const hasStrongCached =
          pref &&
          Array.isArray(pref.positions) &&
          pref.positions.length > 0 &&
          (pref.analysisLevel === 'full' || (requestedReview === 'normal' && Number(pref.actualAvgDepth ?? 0) >= profile.depth));

        const cachedRows = hasStrongCached ? reconstructCachedReview(m, pref) : null;
        if (cachedRows) {
          setRows(cachedRows);
          setCompletedLevel(pref.analysisLevel === 'full' ? 'full' : 'normal');
          setAccuracyModel(pref.accuracyFormulaVersion ?? 'unknown');
          setWhiteAcc(pref.whiteAccuracy ?? null);
          setBlackAcc(pref.blackAccuracy ?? null);
          setOpeningInfo(pref.openingName ? { eco: pref.ecoCode ?? '', name: pref.openingName } : null);
          setEngineLabel(`${pref.engineVersion || 'Stockfish 18'}`);
          setActualDepthLabel(`avg depth ${pref.actualAvgDepth ?? '—'}`);
          setStage('ready');
          return;
        }

        // Normal reviews use bundled Lite; the large Full NNUE download is opt-in.
        const pgnText = String(m.pgn || '');
        if (!pgnText && (!Array.isArray(m.moves) || m.moves.length === 0)) {
          setStage('error');
          setErr('This game has no recorded moves to review.');
          return;
        }
        setTotalCount(Array.isArray(m.moves) ? m.moves.length : 0);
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
              setDoneCount(Number(hit[1]));
              setTotalCount(Number(hit[2]));
            } else if (pct > 0 && Array.isArray(m.moves)) {
              setDoneCount(Math.round((pct / 100) * m.moves.length));
            }
          },
          isCancelled: () => cancelled,
        });
        if (cancelled) return;

        setRows(result.rows);
        setCompletedLevel(client.engineVariant === 'full' ? 'full' : 'normal');
        setAccuracyModel('chess-review-v3.2-standard');
        setWhiteAcc(result.whiteAccuracy);
        setBlackAcc(result.blackAccuracy);
        setOpeningInfo(result.opening);
        const wCpl = result.rows.filter((r) => r.side === 'w').map((r) => r.cpl);
        const bCpl = result.rows.filter((r) => r.side === 'b').map((r) => r.cpl);
        const wAcpl = wCpl.length ? wCpl.reduce((a, b) => a + b, 0) / wCpl.length : null;
        const bAcpl = bCpl.length ? bCpl.reduce((a, b) => a + b, 0) / bCpl.length : null;
        setWhitePerf(estimatePerformanceRatingDetails({ accuracy: result.whiteAccuracy, acpl: wAcpl, evaluatedMoveCount: wCpl.length, accuracyMode: 'standard' }).rating);
        setBlackPerf(estimatePerformanceRatingDetails({ accuracy: result.blackAccuracy, acpl: bAcpl, evaluatedMoveCount: bCpl.length, accuracyMode: 'standard' }).rating);
        setEngineLabel(`${result.engineVersion} (${client.engineVariant === 'full' ? 'Full NNUE' : requestedReview === 'full' ? 'Lite fallback' : 'Lite'})`);
        setActualDepthLabel(`avg depth ${result.avgDepth}`);
        setStage('ready');

        await submitReviewToServer({
          matchId,
          analysisLevel: client.engineVariant === 'full' ? 'full' : 'normal',
          targetDepth,
          multipv: profile.multipv,
          mode: 'standard',
          result,
        }).catch(() => {});
      } catch (e: any) {
        if (cancelled || e?.message === 'CANCELLED') return;
        setStage('error');
        setErr(e?.status === 409 ? 'Game Review is locked while this match is still active.' : (e?.message || 'Unable to prepare Game Review.'));
      }
    };

    void hydrateAndAnalyze().finally(endForeground);
    return () => {
      endForeground();
      cancelRef.current = true;
      cancelled = true;
      sfRef.current?.dispose();
    };
  }, [matchId, user?.id, requestedReview, reviewAttempt]);

  // Keyboard navigation during guided move-by-move review
  useEffect(() => {
    if (stage !== 'ready' || !rows.length) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'ArrowRight') setSelPly((p) => Math.min(rows.length, p + 1));
      else if (e.key === 'ArrowLeft') setSelPly((p) => Math.max(0, p - 1));
      else if (e.key === 'Home') setSelPly(0);
      else if (e.key === 'End') setSelPly(rows.length);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [stage, rows.length]);

  const activeRow = selPly > 0 ? rows[selPly - 1] : null;
  useEffect(() => setShowBest(false), [selPly]);
  const lineFen = activeRow?.fenBefore ?? rows[0]?.fenBefore ?? new Chess().fen();
  useEffect(() => { setVariation(null); setPositionLines([]); setWantLines(false); }, [lineFen, matchId]);
  useEffect(() => {
    if (!wantLines || stage !== 'ready') return;
    let cancelled = false;
    const endForeground = beginForegroundReview();
    const worker = new StockfishWorkerClient('lite');
    setLineStatus('Calculating three variations…');
    void worker.analyze({fen: lineFen, depth: 10, multipv: 3})
      .then(res => { if (!cancelled) { setPositionLines(res.lines); setLineStatus(''); } })
      .catch(() => { if (!cancelled) setLineStatus('Unable to calculate lines. Turn off and retry.'); })
      .finally(() => { worker.dispose(); endForeground(); });
    return () => { cancelled = true; worker.dispose(); endForeground(); };
  }, [wantLines, stage, lineFen]);
  const activeFen = activeRow ? (showBest ? activeRow.fenBefore : activeRow.fenAfter) : (rows[0]?.fenBefore ?? new Chess().fen());
  const activeArrow =
    showBest && activeRow && activeRow.bestMoveUci.length >= 4 && activeRow.label !== 'best' && activeRow.label !== 'brilliant'
      ? { from: activeRow.bestMoveUci.slice(0, 2), to: activeRow.bestMoveUci.slice(2, 4) }
      : null;
  const criticalMoments = useMemo(() => rows.filter((r) => r.isCritical), [rows]);
  const wdl = activeRow?.wdl ?? { white: 33.3, draw: 33.4, black: 33.3 };

  const countsBySide = useMemo(() => {
    const w: Partial<Record<MoveLabel, number>> = {};
    const b: Partial<Record<MoveLabel, number>> = {};
    for (const r of rows) {
      if (r.side === 'w') w[r.label] = (w[r.label] ?? 0) + 1;
      else b[r.label] = (b[r.label] ?? 0) + 1;
    }
    return { w, b };
  }, [rows]);

  const graphPoints = useMemo(() => {
    if (!rows.length) return '';
    return rows.map((r, idx) => {
      const x = (idx / Math.max(1, rows.length - 1)) * 100;
      const cp = Math.max(-1000, Math.min(1000, scoreToCentipawns(r.evalAfter)));
      const y = 50 - (cp / 1000) * 44;
      return `${x.toFixed(1)},${y.toFixed(1)}`;
    }).join(' ');
  }, [rows]);

  // Empty selection screen: show completed games cleanly (zero demo PGN, zero dev controls)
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
      <div style={{ maxWidth: 760 }}>
        <div className="page-header">
          <div>
            <h1>Game Review</h1>
            <div className="page-sub">Select a completed match for automatic move-by-move accuracy review.</div>
          </div>
          <Link to="/analysis" className="btn btn-sm">Analysis Board</Link>
        </div>
        <div className="card" style={{ padding: 0 }}>
          {loadingList ? (
            <div style={{ padding: 20 }}><div className="skeleton" style={{ width: '60%' }} /></div>
          ) : completedMatches.length === 0 ? (
            <div style={{ padding: 24, textAlign: 'center' }}>
              <p className="secondary small" style={{ marginTop: 0 }}>No completed games yet. Finish a game to unlock automatic Game Review.</p>
              <Link to="/play" className="btn btn-primary btn-sm">Play Online</Link>
            </div>
          ) : completedMatches.map((m, idx) => {
            const w = m.participants?.white ?? { displayName: 'White', countryCode: 'UN', avatarVersion: 0 };
            const b = m.participants?.black ?? { displayName: 'Black', countryCode: 'UN', avatarVersion: 0 };
            return (
              <Link key={m.id} to={`/review?matchId=${encodeURIComponent(m.id)}`} className="review-list-row">
                <div style={{ display: 'flex', alignItems: 'center', gap: 10, minWidth: 0 }}>
                  <PlayerAvatar userId={w.id} avatarVersion={w.avatarVersion} displayName={w.displayName} size={32} />
                  <div style={{ minWidth: 0 }}>
                    <div style={{ fontWeight: 700, fontSize: '0.92rem', display: 'flex', alignItems: 'center', gap: 5, flexWrap: 'wrap' }}>
                      <CountryFlag code={w.countryCode} width={15} height={11} />
                      <span>{w.displayName}</span>
                      <span className="muted tiny">vs</span>
                      <CountryFlag code={b.countryCode} width={15} height={11} />
                      <span>{b.displayName}</span>
                    </div>
                    <div className="tiny muted">
                      {m.timeControlLabel} · {m.moves?.length ?? 0} plies · {m.outcome?.replace('_', ' ') ?? m.status}
                    </div>
                  </div>
                </div>
                <span className={`badge ${idx === 0 ? 'badge-gold' : ''}`}>
                  {idx === 0 ? 'Latest' : 'Review'}
                </span>
              </Link>
            );
          })}
        </div>
      </div>
    );
  }

  const pWhite = match?.participants?.white ?? { displayName: 'White', countryCode: 'UN', rating: null, avatarVersion: 0 };
  const pBlack = match?.participants?.black ?? { displayName: 'Black', countryCode: 'UN', rating: null, avatarVersion: 0 };

  if (stage === 'loading' || stage === 'preparing') {
    const pct = totalCount > 0 ? Math.min(100, Math.round((doneCount / totalCount) * 100)) : 0;
    return (
      <div className="card" style={{ maxWidth: 520, margin: '40px auto', textAlign: 'center', padding: 28 }}>
        <h2 style={{ marginTop: 0 }}>Preparing your Game Review</h2>
        <p className="secondary small" style={{ marginBottom: 14 }}>
          Analyzing opening, middlegame and endgame…
        </p>
        <div style={{ height: 7, background: 'var(--sidebar)', borderRadius: 99, overflow: 'hidden', marginBottom: 10 }}>
          <div style={{ width: `${Math.max(6, pct)}%`, height: '100%', background: 'var(--accent)', transition: 'width 200ms' }} />
        </div>
        <div className="tiny muted">
          {totalCount > 0 && doneCount > 0 ? `Move ${doneCount} / ${totalCount} · ` : ''}
          {stageMsg}
        </div>
      </div>
    );
  }

  if (stage === 'error') {
    return (
      <div className="card" style={{ maxWidth: 500, margin: '40px auto', textAlign: 'center', padding: 26 }}>
        <div className="notice notice-error" style={{ marginBottom: 14 }}>{err}</div>
        <Link to="/review" className="btn btn-primary btn-sm">Back to Games</Link>
      </div>
    );
  }

  const moveItems = rows.map((r) => ({ ply: r.ply, san: r.san, label: r.label }));
  const jumpCritical = (dir: -1 | 1) => {
    const targets = dir === 1
      ? criticalMoments.filter((c) => c.ply > selPly)
      : [...criticalMoments].reverse().filter((c) => c.ply < selPly);
    if (targets[0]) setSelPly(targets[0].ply);
  };

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Game Review</h1>
          <div className="page-sub">
            {openingInfo ? `${openingInfo.eco} · ${openingInfo.name} · ` : ''}
            {match?.timeControlLabel} · {rows.length} plies · {completedLevel === 'full' ? 'Full' : 'Normal'} · {engineLabel} ({actualDepthLabel})
          </div>
        </div>
        <div style={{ display: 'flex', gap: 6 }}>
          <Link to="/review" className="btn btn-sm">All Games</Link>
          {completedLevel === 'normal' && <button className="btn btn-sm" title="Optional first-time download: 108 MiB; deeper analysis" onClick={() => { setFullMatchId(matchId); retryReview(n => n+1); }}>Full Review</button>}
          <button className="btn btn-primary btn-sm" onClick={() => { setGuidedOpen(true); if (selPly === 0 && rows.length) setSelPly(1); }}>
            <Play size={14} /> Start Review
          </button>
        </div>
      </div>

      {/* Match Result Header */}
      <div className="card card-tight" style={{ marginBottom: 14 }}>
        <div style={{ display: 'grid', gridTemplateColumns: '1fr auto 1fr', alignItems: 'center', gap: 12 }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: 10, minWidth: 0 }}>
            <PlayerAvatar userId={pWhite.id} avatarVersion={pWhite.avatarVersion} displayName={pWhite.displayName} size={42} />
            <div style={{ minWidth: 0 }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: 5, fontWeight: 800 }}>
                <CountryFlag code={pWhite.countryCode} width={16} height={12} />
                <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{pWhite.displayName}</span>
              </div>
              <div className="tiny muted">White{pWhite.rating ? ` · ${pWhite.rating}` : ''}</div>
            </div>
          </div>
          <div style={{ textAlign: 'center' }}>
            <div style={{ fontSize: '1.25rem', fontWeight: 900 }}>
              {match?.outcome === 'white_win' ? '1 – 0' : match?.outcome === 'black_win' ? '0 – 1' : '½ – ½'}
            </div>
            <div className="tiny muted">{match?.terminationReason?.replace('_', ' ') ?? 'Completed'}</div>
          </div>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'flex-end', gap: 10, minWidth: 0, textAlign: 'right' }}>
            <div style={{ minWidth: 0 }}>
              <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'flex-end', gap: 5, fontWeight: 800 }}>
                <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{pBlack.displayName}</span>
                <CountryFlag code={pBlack.countryCode} width={16} height={12} />
              </div>
              <div className="tiny muted">Black{pBlack.rating ? ` · ${pBlack.rating}` : ''}</div>
            </div>
            <PlayerAvatar userId={pBlack.id} avatarVersion={pBlack.avatarVersion} displayName={pBlack.displayName} size={42} />
          </div>
        </div>
      </div>

      <div className="play-layout play-layout-wide">
        <div className="board-col">
          <ChessBoard
            fen={variation ? variation.plies[variation.index]?.fen ?? lineFen : activeFen}
            flipped={flipped}
            interactive={false}
            lastMove={!variation && !showBest && activeRow && activeRow.uci.length >= 4 ? { from: activeRow.uci.slice(0, 2), to: activeRow.uci.slice(2, 4) } : null}
            bestMoveArrow={variation ? null : activeArrow}
          />
          {variation && <VariationControls variation={variation} onChange={setVariation} onBack={() => setVariation(null)} />}
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 6, flexWrap: 'wrap' }}>
            <div style={{ display: 'flex', gap: 4 }}>
              <button className="btn btn-sm btn-icon" title="First move" onClick={() => setSelPly(0)}><ChevronFirst size={16} /></button>
              <button className="btn btn-sm btn-icon" title="Previous critical" onClick={() => jumpCritical(-1)}><SkipBack size={15} /></button>
              <button className="btn btn-sm btn-icon" title="Previous move" onClick={() => setSelPly((p) => Math.max(0, p - 1))}><ChevronLeft size={16} /></button>
              <button className="btn btn-sm btn-icon" title="Next move" onClick={() => setSelPly((p) => Math.min(rows.length, p + 1))}><ChevronRight size={16} /></button>
              <button className="btn btn-sm btn-icon" title="Next critical" onClick={() => jumpCritical(1)}><SkipForward size={15} /></button>
              <button className="btn btn-sm btn-icon" title="Last move" onClick={() => setSelPly(rows.length)}><ChevronLast size={16} /></button>
            </div>
            {activeRow && activeRow.bestMoveUci && <button className="btn btn-sm" aria-pressed={showBest} onClick={() => setShowBest((v) => !v)}>{showBest ? 'Played move' : 'Show best move'}</button>}
            <button className="btn btn-sm btn-ghost" onClick={() => setFlipped(!flipped)} title="Flip board"><RotateCw size={15} /></button>
          </div>
        </div>

        <div className="grid" style={{ gap: 12 }}>
          <div className="card card-tight">
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10, marginBottom: 10 }}>
              <div className="card-elevated" style={{ padding: 10, textAlign: 'center' }}>
                <div className="tiny muted">White Accuracy</div>
                <div style={{ fontSize: '1.55rem', fontWeight: 900 }}>{formatAccuracy(whiteAcc, '—')}</div>
                {whitePerf && <div className="tiny muted">Est. Perf: ~{whitePerf}</div>}
              </div>
              <div className="card-elevated" style={{ padding: 10, textAlign: 'center' }}>
                <div className="tiny muted">Black Accuracy</div>
                <div style={{ fontSize: '1.55rem', fontWeight: 900 }}>{formatAccuracy(blackAcc, '—')}</div>
                {blackPerf && <div className="tiny muted">Est. Perf: ~{blackPerf}</div>}
              </div>
            </div>
            <div className="tiny muted" style={{ marginBottom: 8 }} title="Accuracy is Ascendra's engine-based estimate, not Chess.com CAPS2; engine depth and evaluations may differ.">Ascendra accuracy · {accuracyModel === 'unknown' ? 'saved model unknown' : accuracyModel}</div>
            <div className="wdl-bar" title={`W ${wdl.white}% / D ${wdl.draw}% / B ${wdl.black}%`}>
              <div style={{ width: `${wdl.white}%`, background: '#E2E8F0' }} />
              <div style={{ width: `${wdl.draw}%`, background: '#7D8998' }} />
              <div style={{ width: `${wdl.black}%`, background: '#1A2027' }} />
            </div>
            <div className="tiny muted" style={{ display: 'flex', justifyContent: 'space-between', margin: '4px 0 8px' }}>
              <span>Win {wdl.white}%</span><span>Draw {wdl.draw}%</span><span>Black {wdl.black}%</span>
            </div>
            <svg viewBox="0 0 100 100" style={{ width: '100%', height: 84, background: 'var(--sidebar)', borderRadius: 6, border: '1px solid var(--border-subtle)' }} preserveAspectRatio="none">
              <line x1="0" y1="50" x2="100" y2="50" stroke="rgba(168,179,192,0.22)" strokeDasharray="2 2" />
              <polyline fill="none" stroke="#70B58B" strokeWidth="1.9" points={graphPoints} />
            </svg>
          </div>

          {activeRow ? (
            <div className="card-elevated">
              <div style={{ display: 'flex', alignItems: 'center', gap: 8, marginBottom: 4, flexWrap: 'wrap' }}>
                <span className="badge" style={{ borderColor: LABEL_META[activeRow.label].color, color: LABEL_META[activeRow.label].color }}>
                  {LABEL_META[activeRow.label].short} {LABEL_META[activeRow.label].name}
                </span>
                <strong>{activeRow.moveNumber}{activeRow.side === 'w' ? '.' : '...'} {activeRow.san}</strong>
                <span className="tiny muted">Eval {formatWhiteScore(activeRow.evalAfter)} · d{activeRow.depth}</span>
              </div>
              <div className="small secondary">
                {activeRow.commentary || 'Engine-evaluated position.'}
                {activeRow.bestMoveSan && activeRow.label !== 'best' ? ` Best move: ${activeRow.bestMoveSan}.` : ''}
                {activeRow.pvSan.length > 1 ? ` Line: ${activeRow.pvSan.slice(0, 5).join(' ')}` : ''}
              </div>
            </div>
          ) : guidedOpen ? (
            <div className="card-elevated small muted">Starting position — press Next Move (→) to step through the game.</div>
          ) : null}

          <div className="card card-tight">
            <div className="chip-row" style={{justifyContent:'space-between'}}>
              <strong className="small">Engine variations</strong>
              <button className="btn btn-sm" aria-pressed={wantLines} onClick={() => { setVariation(null); setPositionLines([]); setWantLines(v=>!v); }}>{wantLines ? 'Close lines' : 'Analyze position (3 lines)'}</button>
            </div>
            {wantLines && <><p className="tiny muted">{lineStatus || 'Explore any legal move in a line; main game is preserved.'}</p><EngineLinesPanel fen={lineFen} lines={positionLines} onExplore={setVariation} /></>}
          </div>
          <div className="card card-tight">
            <div className="tiny muted" style={{ fontWeight: 700, marginBottom: 6 }}>CLASSIFICATIONS</div>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr auto auto', gap: '3px 12px', fontSize: '0.8rem' }}>
              {CLASS_ORDER.filter((k) => (countsBySide.w[k] ?? 0) > 0 || (countsBySide.b[k] ?? 0) > 0).map((k) => (
                <React.Fragment key={k}>
                  <span style={{ color: LABEL_META[k].color, fontWeight: 700 }}>{LABEL_META[k].short} {LABEL_META[k].name}</span>
                  <span>{countsBySide.w[k] ?? 0}</span>
                  <span>{countsBySide.b[k] ?? 0}</span>
                </React.Fragment>
              ))}
            </div>
          </div>

          <div className="card card-tight">
            <MoveList moves={moveItems} selectedPly={selPly} onSelectPly={setSelPly} autoFollowLatest={false} height={210} />
          </div>
        </div>
      </div>
    </div>
  );
};
