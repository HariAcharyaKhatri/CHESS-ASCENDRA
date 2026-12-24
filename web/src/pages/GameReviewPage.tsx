import React, { useEffect, useMemo, useRef, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { Chess } from 'chess.js';
import { Play, RotateCw, Square as StopIcon, Upload } from 'lucide-react';
import { ChessBoard } from '../components/ChessBoard';
import { StockfishWorkerClient } from '../engine/stockfishWorker';
import { formatWhiteScore, LABEL_META } from '../chess/classifier';
import { estimatePerformanceRatingDetails, scoreToCentipawns } from '../chess/accuracyCore.mjs';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import {
  executePendingAnalysisJob,
  runPositionByPositionAnalysis,
  submitReviewToServer,
  type FullReviewedPly,
} from '../services/reviewSync';

export const GameReviewPage: React.FC = () => {
  const { user } = useAuth();
  const [params] = useSearchParams();
  const matchId = params.get('matchId');

  const [pgn, setPgn] = useState('1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 7. Bb3 O-O 8. c3 d5');
  const [mode, setMode] = useState<'standard' | 'balanced' | 'lichess'>('standard');
  const [targetDepth, setTargetDepth] = useState(10);
  const [running, setRunning] = useState(false);
  const [progress, setProgress] = useState('');
  const [progressPct, setProgressPct] = useState(0);
  const [err, setErr] = useState<string | null>(null);
  const [rows, setRows] = useState<FullReviewedPly[]>([]);
  const [selPly, setSelPly] = useState(0);
  const [flipped, setFlipped] = useState(false);
  const [whiteAcc, setWhiteAcc] = useState<number | null>(null);
  const [blackAcc, setBlackAcc] = useState<number | null>(null);
  const [whitePerf, setWhitePerf] = useState<number | null>(null);
  const [blackPerf, setBlackPerf] = useState<number | null>(null);
  const [openingInfo, setOpeningInfo] = useState<{ eco: string; name: string } | null>(null);
  const [engineMeta, setEngineMeta] = useState('');
  const [cacheNotice, setCacheNotice] = useState<string | null>(null);
  const [pendingJobs, setPendingJobs] = useState<any[]>([]);
  const [runningJobId, setRunningJobId] = useState<string | null>(null);

  // External imports (strictly isolated from Ascendra competitive ratings!)
  const [extSource, setExtSource] = useState<'lichess' | 'chesscom'>('lichess');
  const [extUser, setExtUser] = useState('');
  const [extGames, setExtGames] = useState<Array<{ title: string; pgn: string; source: string }>>([]);
  const [extBusy, setExtBusy] = useState(false);

  const sfRef = useRef<StockfishWorkerClient | null>(null);
  const cancelRef = useRef(false);

  const loadPendingJobs = () => {
    if (!user) return;
    apiRequest<{ jobs: any[] }>('/api/v1/reviews/jobs/pending?limit=10')
      .then((d) => setPendingJobs(d.jobs ?? []))
      .catch(() => {});
  };

  useEffect(() => {
    loadPendingJobs();
    if (matchId && user) {
      apiRequest(`/api/v1/matches/${matchId}`)
        .then((m) => {
          if (m.pgn) setPgn(m.pgn);
          return apiRequest(`/api/v1/matches/${matchId}/review`);
        })
        .then((rev) => {
          const pref = rev?.preferred;
          if (pref) {
            setWhiteAcc(pref.whiteAccuracy ?? null);
            setBlackAcc(pref.blackAccuracy ?? null);
            setOpeningInfo(pref.openingName ? { eco: pref.ecoCode ?? '', name: pref.openingName } : null);
            setCacheNotice(`Loaded cached ${pref.analysisLevel} review (avg d${pref.actualAvgDepth ?? '—'} · ${pref.provenance} / ${pref.verificationStatus}).`);
          }
        })
        .catch((e: any) => {
          if (e?.status === 409) setErr('Game Review is strictly locked while this match is active.');
        });
    }
    return () => {
      cancelRef.current = true;
      sfRef.current?.dispose();
    };
  }, [matchId, user]);

  const handleFile = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    if (file.size > 512 * 1024) { setErr('PGN file exceeds 512 KB safety limit.'); return; }
    file.text().then((t) => setPgn(t)).catch(() => setErr('Could not read PGN file.'));
  };

  const fetchExternal = async () => {
    const u = extUser.trim();
    if (!u) return;
    setExtBusy(true); setErr(null); setExtGames([]);
    try {
      if (extSource === 'lichess') {
        const res = await fetch(`https://lichess.org/api/games/user/${encodeURIComponent(u)}?max=8&pgnInJson=true`, {
          headers: { Accept: 'application/x-ndjson' },
        });
        if (!res.ok) throw new Error(`Lichess HTTP ${res.status}`);
        const text = await res.text();
        setExtGames(text.split('\n').filter(Boolean).slice(0, 8).map((line) => JSON.parse(line)).filter((g) => g.pgn).map((g) => ({
          title: `${g.players?.white?.user?.name ?? 'White'} vs ${g.players?.black?.user?.name ?? 'Black'} (${g.speed ?? 'game'})`,
          pgn: g.pgn as string,
          source: 'Lichess (external · unranked)',
        })));
      } else {
        const arch = await fetch(`https://api.chess.com/pub/player/${encodeURIComponent(u.toLowerCase())}/games/archives`);
        if (!arch.ok) throw new Error(`Chess.com HTTP ${arch.status}`);
        const { archives } = await arch.json();
        const latest = archives?.[archives.length - 1];
        if (!latest) return;
        const { games } = await (await fetch(latest)).json();
        setExtGames((games ?? []).slice(-8).reverse().filter((g: any) => g.pgn).map((g: any) => ({
          title: `${g.white?.username ?? 'White'} vs ${g.black?.username ?? 'Black'} (${g.time_class ?? 'game'})`,
          pgn: g.pgn as string,
          source: 'Chess.com (external · unranked)',
        })));
      }
    } catch (e: any) {
      setErr(`External import failed: ${e.message}`);
    } finally {
      setExtBusy(false);
    }
  };

  const runReview = async () => {
    setErr(null); setRows([]); setWhiteAcc(null); setBlackAcc(null); setCacheNotice(null);
    cancelRef.current = false;
    setRunning(true); setProgressPct(0);
    try {
      if (!sfRef.current) sfRef.current = new StockfishWorkerClient();
      const res = await runPositionByPositionAnalysis({
        uciOrPgnMoves: { pgn },
        targetDepth,
        multipv: targetDepth >= 16 ? 2 : 1,
        mode,
        worker: sfRef.current,
        onProgress: (msg, pct) => { setProgress(msg); setProgressPct(pct); },
        isCancelled: () => cancelRef.current,
      });
      setRows(res.rows);
      setWhiteAcc(res.whiteAccuracy);
      setBlackAcc(res.blackAccuracy);
      setOpeningInfo(res.opening);
      setEngineMeta(`${res.engineVersion} · avg d${res.avgDepth} (${res.minDepth}–${res.maxDepth}) · ${res.totalNodes.toLocaleString()} nodes`);
      const wCpl = res.rows.filter((r) => r.side === 'w').map((r) => r.cpl);
      const bCpl = res.rows.filter((r) => r.side === 'b').map((r) => r.cpl);
      const wAcpl = wCpl.length ? wCpl.reduce((a, b) => a + b, 0) / wCpl.length : null;
      const bAcpl = bCpl.length ? bCpl.reduce((a, b) => a + b, 0) / bCpl.length : null;
      setWhitePerf(estimatePerformanceRatingDetails({ accuracy: res.whiteAccuracy, acpl: wAcpl, evaluatedMoveCount: wCpl.length, accuracyMode: mode }).rating);
      setBlackPerf(estimatePerformanceRatingDetails({ accuracy: res.blackAccuracy, acpl: bAcpl, evaluatedMoveCount: bCpl.length, accuracyMode: mode }).rating);
      setSelPly(0);
      setProgress(`Complete · ${res.rows.length} ply analyzed.`);

      if (matchId && user) {
        try {
          const saved = await submitReviewToServer({
            matchId,
            analysisLevel: targetDepth >= 16 ? 'full' : 'normal',
            targetDepth,
            multipv: targetDepth >= 16 ? 2 : 1,
            mode,
            result: res,
          });
          setCacheNotice(saved.accepted ? 'Saved permanently to PostgreSQL shared review cache.' : saved.reason);
          loadPendingJobs();
        } catch (se: any) {
          setErr(`Analysis finished locally, but cache sync failed: ${se.message}`);
        }
      }
    } catch (e: any) {
      if (e?.message !== 'CANCELLED') setErr(e?.message || 'Review failed.');
    } finally {
      setRunning(false);
    }
  };

  const runPendingJob = async (job: any) => {
    setRunningJobId(job.id); setErr(null);
    const outcome = await executePendingAnalysisJob(job, (m) => setProgress(m));
    setRunningJobId(null);
    if (outcome.ok) { setCacheNotice(outcome.message); loadPendingJobs(); }
    else setErr(outcome.message);
  };

  const activeRow = selPly > 0 ? rows[selPly - 1] : null;
  const activeFen = activeRow ? activeRow.fenAfter : (rows[0]?.fenBefore ?? new Chess().fen());
  const activeArrow = activeRow && activeRow.bestMoveUci.length >= 4 && activeRow.label !== 'best' && activeRow.label !== 'brilliant'
    ? { from: activeRow.bestMoveUci.slice(0, 2), to: activeRow.bestMoveUci.slice(2, 4) } : null;
  const criticalMoments = rows.filter((r) => r.isCritical);

  const graphPoints = useMemo(() => {
    if (!rows.length) return '';
    return rows.map((r, idx) => {
      const x = (idx / Math.max(1, rows.length - 1)) * 100;
      const cp = Math.max(-1000, Math.min(1000, scoreToCentipawns(r.evalAfter)));
      const y = 50 - (cp / 1000) * 44;
      return `${x.toFixed(1)},${y.toFixed(1)}`;
    }).join(' ');
  }, [rows]);

  const wdl = activeRow?.wdl ?? { white: 33.3, draw: 33.4, black: 33.3 };

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Game Review (Web Stockfish WASM)</h1>
          <div className="page-sub">Reused MIT Chess-Review accuracy core · Independent estimates (not official Chess.com scores).</div>
        </div>
        <span className="badge badge-ai">FREE · Ads Disabled</span>
      </div>

      {err && <div className="notice notice-error" style={{ marginBottom: 12 }}>{err}</div>}
      {cacheNotice && <div className="notice notice-ok" style={{ marginBottom: 12 }}>{cacheNotice}</div>}

      {/* Controls */}
      <div className="card" style={{ marginBottom: 14 }}>
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, alignItems: 'center', marginBottom: 8 }}>
          <select className="select" style={{ width: 170 }} value={mode} onChange={(e) => setMode(e.target.value as any)}>
            <option value="standard">Standard Accuracy</option>
            <option value="balanced">Balanced Accuracy</option>
            <option value="lichess">Lichess-style</option>
          </select>
          <select className="select" style={{ width: 185 }} value={targetDepth} onChange={(e) => setTargetDepth(Number(e.target.value))}>
            <option value={8}>Fast Normal (d8)</option>
            <option value={10}>Normal (d10)</option>
            <option value={12}>Strong Normal (d12)</option>
            <option value={16}>Full Web (d16)</option>
          </select>
          <label className="btn btn-sm" style={{ cursor: 'pointer' }}>
            <Upload size={14} /> Upload .pgn <input type="file" accept=".pgn,.txt" onChange={handleFile} hidden />
          </label>
          {running ? (
            <button className="btn btn-danger btn-sm" onClick={() => { cancelRef.current = true; sfRef.current?.stop(); setRunning(false); }}>
              <StopIcon size={14} /> Stop
            </button>
          ) : (
            <button className="btn btn-primary btn-sm" onClick={runReview}><Play size={14} /> Analyze Game</button>
          )}
          <span className="tiny muted">{progress || engineMeta}</span>
        </div>
        {running && (
          <div style={{ height: 6, background: 'var(--sidebar)', borderRadius: 99, overflow: 'hidden', marginBottom: 8 }}>
            <div style={{ width: `${progressPct}%`, height: '100%', background: 'var(--accent)', transition: 'width 180ms' }} />
          </div>
        )}
        <textarea className="textarea" rows={3} value={pgn} onChange={(e) => setPgn(e.target.value)} placeholder="Paste PGN here…" />
      </div>

      {/* Analysis Workspace */}
      {rows.length > 0 && (
        <div className="play-layout" style={{ gridTemplateColumns: 'minmax(290px, min(68vh, 520px)) minmax(280px, 1fr)', marginBottom: 16 }}>
          <div className="board-col">
            <ChessBoard fen={activeFen} flipped={flipped} interactive={false} lastMove={activeRow ? { from: activeRow.uci.slice(0, 2), to: activeRow.uci.slice(2, 4) } : null} bestMoveArrow={activeArrow} />
            <div style={{ display: 'flex', gap: 6 }}>
              <button className="btn btn-sm" onClick={() => setSelPly(0)}>|&lt;</button>
              <button className="btn btn-sm" onClick={() => setSelPly(Math.max(0, selPly - 1))}>&lt;</button>
              <button className="btn btn-sm" onClick={() => setSelPly(Math.min(rows.length, selPly + 1))}>&gt;</button>
              <button className="btn btn-sm" onClick={() => setSelPly(rows.length)}>&gt;|</button>
              <button className="btn btn-sm btn-ghost" onClick={() => setFlipped(!flipped)}><RotateCw size={14} /></button>
            </div>
          </div>

          <div className="grid" style={{ gap: 12 }}>
            <div className="card card-tight">
              <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 10, marginBottom: 10 }}>
                <div className="card-elevated" style={{ padding: 10 }}>
                  <div className="tiny muted">White Accuracy</div>
                  <div style={{ fontSize: '1.4rem', fontWeight: 900 }}>{whiteAcc ?? '—'}%</div>
                  {whitePerf && <div className="tiny muted">Est. Perf: ~{whitePerf}</div>}
                </div>
                <div className="card-elevated" style={{ padding: 10 }}>
                  <div className="tiny muted">Black Accuracy</div>
                  <div style={{ fontSize: '1.4rem', fontWeight: 900 }}>{blackAcc ?? '—'}%</div>
                  {blackPerf && <div className="tiny muted">Est. Perf: ~{blackPerf}</div>}
                </div>
              </div>
              {openingInfo && <div className="tiny secondary" style={{ marginBottom: 8 }}>Opening: <strong>{openingInfo.eco}</strong> · {openingInfo.name}</div>}
              <div className="wdl-bar" title={`W ${wdl.white}% / D ${wdl.draw}% / B ${wdl.black}%`}>
                <div style={{ width: `${wdl.white}%`, background: '#E2E8F0' }} />
                <div style={{ width: `${wdl.draw}%`, background: '#7D8998' }} />
                <div style={{ width: `${wdl.black}%`, background: '#1A2027' }} />
              </div>
              <div className="tiny muted" style={{ display: 'flex', justifyContent: 'space-between', margin: '4px 0 10px' }}>
                <span>W {wdl.white}%</span><span>D {wdl.draw}%</span><span>B {wdl.black}%</span>
              </div>
              <svg viewBox="0 0 100 100" style={{ width: '100%', height: 92, background: 'var(--sidebar)', borderRadius: 6, border: '1px solid var(--border-subtle)' }} preserveAspectRatio="none">
                <line x1="0" y1="50" x2="100" y2="50" stroke="rgba(168,179,192,0.22)" strokeDasharray="2 2" />
                <polyline fill="none" stroke="#70B58B" strokeWidth="1.9" points={graphPoints} />
              </svg>
              {engineMeta && <div className="tiny muted" style={{ marginTop: 6 }}>{engineMeta}</div>}
            </div>

            {criticalMoments.length > 0 && (
              <div className="card card-tight">
                <div className="tiny muted" style={{ fontWeight: 700, marginBottom: 6 }}>CRITICAL MOMENTS ({criticalMoments.length})</div>
                <div className="chip-row">
                  {criticalMoments.slice(0, 10).map((cm) => (
                    <button key={cm.ply} className={`chip ${selPly === cm.ply ? 'active' : ''}`} style={{ padding: '3px 8px', fontSize: '0.75rem' }} onClick={() => setSelPly(cm.ply)}>
                      {cm.moveNumber}{cm.side === 'w' ? '.' : '...'} {cm.san} <span style={{ color: LABEL_META[cm.label].color }}>{LABEL_META[cm.label].short}</span>
                    </button>
                  ))}
                </div>
              </div>
            )}

            {activeRow && (
              <div className="card-elevated">
                <div style={{ display: 'flex', alignItems: 'center', gap: 8, marginBottom: 4, flexWrap: 'wrap' }}>
                  <span className="badge" style={{ borderColor: LABEL_META[activeRow.label].color, color: LABEL_META[activeRow.label].color }}>
                    {LABEL_META[activeRow.label].short} {LABEL_META[activeRow.label].name}
                  </span>
                  <strong>{activeRow.san}</strong>
                  <span className="tiny muted">Eval {formatWhiteScore(activeRow.evalAfter)} · CPL {activeRow.cpl} · d{activeRow.depth}</span>
                </div>
                <div className="small secondary">
                  {activeRow.commentary}
                  {activeRow.bestMoveSan && activeRow.label !== 'best' ? ` Best: ${activeRow.bestMoveSan}.` : ''}
                  {activeRow.pvSan.length > 1 ? ` Line: ${activeRow.pvSan.slice(0, 5).join(' ')}` : ''}
                </div>
              </div>
            )}

            <div className="card card-tight">
              <div className="move-strip" style={{ maxHeight: 220 }}>
                {Array.from({ length: Math.ceil(rows.length / 2) }).map((_, i) => {
                  const w = rows[i * 2];
                  const b = rows[i * 2 + 1];
                  return (
                    <React.Fragment key={i}>
                      <div className="muted">{i + 1}.</div>
                      <div className={`move-cell ${selPly === w.ply ? 'active' : ''}`} onClick={() => setSelPly(w.ply)}>
                        <span>{w.san}</span><span style={{ color: LABEL_META[w.label].color, fontWeight: 900 }}>{LABEL_META[w.label].short}</span>
                      </div>
                      {b ? (
                        <div className={`move-cell ${selPly === b.ply ? 'active' : ''}`} onClick={() => setSelPly(b.ply)}>
                          <span>{b.san}</span><span style={{ color: LABEL_META[b.label].color, fontWeight: 900 }}>{LABEL_META[b.label].short}</span>
                        </div>
                      ) : <div />}
                    </React.Fragment>
                  );
                })}
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Automatic Pending Normal Analysis Worker Queue */}
      {user && pendingJobs.length > 0 && (
        <div className="card" style={{ marginBottom: 14 }}>
          <h3 style={{ marginTop: 0, fontSize: '1rem' }}>Pending Automatic Analysis Jobs ({pendingJobs.length})</h3>
          <div className="tiny muted" style={{ marginBottom: 8 }}>
            Your browser can execute pending low-resource normal-analysis jobs (d10, MultiPV 1) and persist verified results to PostgreSQL.
          </div>
          {pendingJobs.map((j) => (
            <div key={j.id} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '7px 0', borderBottom: '1px solid var(--border-subtle)' }} className="small">
              <span>Match <code>{String(j.matchId).slice(0, 8)}</code> · {j.analysisLevel} · {j.status}</span>
              <button className="btn btn-primary btn-sm" disabled={Boolean(runningJobId)} onClick={() => runPendingJob(j)}>
                {runningJobId === j.id ? 'Analyzing…' : 'Process Now'}
              </button>
            </div>
          ))}
        </div>
      )}

      {/* External Imports */}
      <div className="card">
        <h3 style={{ marginTop: 0, fontSize: '1rem' }}>Import Public Games (Isolated from Ascendra Ratings)</h3>
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, marginBottom: 10 }}>
          <select className="select" style={{ width: 140 }} value={extSource} onChange={(e) => setExtSource(e.target.value as any)}>
            <option value="lichess">Lichess</option>
            <option value="chesscom">Chess.com</option>
          </select>
          <input className="input" style={{ width: 220 }} value={extUser} onChange={(e) => setExtUser(e.target.value)} placeholder="Public username" />
          <button className="btn btn-sm" disabled={extBusy} onClick={fetchExternal}>{extBusy ? 'Loading…' : 'Fetch Recent'}</button>
        </div>
        {extGames.map((g, i) => (
          <div key={i} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '7px 0', borderBottom: '1px solid var(--border-subtle)' }} className="small">
            <span><strong>{g.title}</strong> · <span className="muted">{g.source}</span></span>
            <button className="btn btn-sm" onClick={() => setPgn(g.pgn)}>Load PGN</button>
          </div>
        ))}
      </div>
    </div>
  );
};
