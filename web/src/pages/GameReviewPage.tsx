import React, { useEffect, useMemo, useRef, useState } from 'react';
import { useSearchParams } from 'react-router-dom';
import { Chess } from 'chess.js';
import { ChessBoard } from '../components/ChessBoard';
import { StockfishWorkerClient } from '../engine/stockfishWorker';
import {
  classifyReviewedMove,
  detectOpeningFromSan,
  formatWhiteScore,
  LABEL_META,
  loadOpenings,
  type EngineScore,
  type MoveLabel,
} from '../chess/classifier';
import { aggregateMetricsByMode, scoreToCentipawns } from '../chess/accuracyCore.mjs';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';

interface ReviewedPly {
  ply: number;
  san: string;
  uci: string;
  fenBefore: string;
  fenAfter: string;
  turn: 'w' | 'b';
  evalBefore: EngineScore;
  evalAfter: EngineScore;
  bestMoveUci: string;
  label: MoveLabel;
  accuracy: number;
  cpl: number;
  winProbBefore: number;
  winProbAfter: number;
  commentary: string;
  depth: number;
}

export const GameReviewPage: React.FC = () => {
  const { user } = useAuth();
  const [params] = useSearchParams();
  const matchId = params.get('matchId');

  const [pgn, setPgn] = useState('1. e4 e5 2. Nf3 Nc6 3. Bb5 a6 4. Ba4 Nf6 5. O-O Be7 6. Re1 b5 7. Bb3 O-O 8. c3 d5');
  const [mode, setMode] = useState<'standard' | 'balanced' | 'lichess'>('standard');
  const [targetDepth, setTargetDepth] = useState(10);
  const [running, setRunning] = useState(false);
  const [progress, setProgress] = useState('');
  const [err, setErr] = useState<string | null>(null);
  const [rows, setRows] = useState<ReviewedPly[]>([]);
  const [selPly, setSelPly] = useState(0);
  const [flipped, setFlipped] = useState(false);
  const [whiteAcc, setWhiteAcc] = useState<number | null>(null);
  const [blackAcc, setBlackAcc] = useState<number | null>(null);
  const [openingInfo, setOpeningInfo] = useState<{ eco: string; name: string } | null>(null);
  const [engineVersion, setEngineVersion] = useState('');
  const [cacheNotice, setCacheNotice] = useState<string | null>(null);

  // External game imports (strictly isolated from Ascendra competitive ratings/history!)
  const [extSource, setExtSource] = useState<'chesscom' | 'lichess'>('lichess');
  const [extUser, setExtUser] = useState('');
  const [extGames, setExtGames] = useState<Array<{ title: string; pgn: string; source: string }>>([]);
  const [extBusy, setExtBusy] = useState(false);

  const sfRef = useRef<StockfishWorkerClient | null>(null);
  const cancelRef = useRef(false);

  useEffect(() => {
    if (matchId && user) {
      apiRequest(`/api/v1/matches/${matchId}`)
        .then((m) => {
          if (m.pgn) setPgn(m.pgn);
          return apiRequest(`/api/v1/matches/${matchId}/review`);
        })
        .then((rev) => {
          const pref = rev?.preferredReview;
          if (pref) {
            setWhiteAcc(pref.whiteAccuracy);
            setBlackAcc(pref.blackAccuracy);
            setCacheNotice(`Cached ${pref.analysisLevel} review loaded (avg depth ${pref.actualAvgDepth ?? '—'}, ${pref.verificationStatus}).`);
          }
        })
        .catch(() => {});
    }
    return () => {
      cancelRef.current = true;
      sfRef.current?.dispose();
    };
  }, [matchId, user]);

  const handleFile = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (!file) return;
    file.text().then((t) => setPgn(t)).catch(() => setErr('Could not read PGN file.'));
  };

  const fetchExternal = async () => {
    const u = extUser.trim();
    if (!u) return;
    setExtBusy(true);
    setErr(null);
    setExtGames([]);
    try {
      if (extSource === 'lichess') {
        const res = await fetch(`https://lichess.org/api/games/user/${encodeURIComponent(u)}?max=8&pgnInJson=true`, {
          headers: { Accept: 'application/x-ndjson' },
        });
        if (!res.ok) throw new Error(`Lichess HTTP ${res.status}`);
        const text = await res.text();
        const items = text
          .split('\n')
          .filter(Boolean)
          .slice(0, 8)
          .map((line) => JSON.parse(line))
          .filter((g) => g.pgn)
          .map((g) => ({
            title: `${g.players?.white?.user?.name ?? 'White'} vs ${g.players?.black?.user?.name ?? 'Black'} (${g.speed ?? 'game'})`,
            pgn: g.pgn as string,
            source: 'Lichess (external — unranked in Ascendra)',
          }));
        setExtGames(items);
      } else {
        const arch = await fetch(`https://api.chess.com/pub/player/${encodeURIComponent(u.toLowerCase())}/games/archives`);
        if (!arch.ok) throw new Error(`Chess.com HTTP ${arch.status}`);
        const { archives } = await arch.json();
        const latest = archives?.[archives.length - 1];
        if (!latest) return;
        const gRes = await fetch(latest);
        const { games } = await gRes.json();
        const items = (games ?? [])
          .slice(-8)
          .reverse()
          .filter((g: any) => g.pgn)
          .map((g: any) => ({
            title: `${g.white?.username ?? 'White'} vs ${g.black?.username ?? 'Black'} (${g.time_class ?? 'game'})`,
            pgn: g.pgn as string,
            source: 'Chess.com (external — unranked in Ascendra)',
          }));
        setExtGames(items);
      }
    } catch (e: any) {
      setErr(`External import failed: ${e.message}`);
    } finally {
      setExtBusy(false);
    }
  };

  const runReview = async () => {
    setErr(null);
    setRows([]);
    setWhiteAcc(null);
    setBlackAcc(null);
    setCacheNotice(null);
    cancelRef.current = false;

    const loaded = new Chess();
    try {
      loaded.loadPgn(pgn.trim());
    } catch {
      setErr('Invalid PGN — check formatting and try again.');
      return;
    }
    const moves = loaded.history({ verbose: true });
    if (moves.length === 0) {
      setErr('No moves found in PGN.');
      return;
    }

    setRunning(true);
    try {
      if (!sfRef.current) sfRef.current = new StockfishWorkerClient();
      const sf = sfRef.current;
      await sf.init();
      setEngineVersion(sf.engineVersion);

      const openings = await loadOpenings();
      const sans = moves.map((m) => m.san);
      const op = detectOpeningFromSan(sans, openings);
      setOpeningInfo(op ? { eco: op.eco, name: op.name } : null);

      const positions: Array<{ fen: string; eval: EngineScore; bestMove: string; depth: number; legalCount: number }> = [];
      const replay = new Chess();
      for (let i = 0; i <= moves.length; i++) {
        if (cancelRef.current) break;
        setProgress(`Analyzing position ${i + 1} / ${moves.length + 1} (depth ${targetDepth})…`);
        const fen = replay.fen();
        const legalCount = replay.moves().length;
        if (replay.isGameOver()) {
          const score: EngineScore = replay.isCheckmate()
            ? { type: 'mate', value: replay.turn() === 'w' ? -0 : 0 }
            : { type: 'cp', value: 0 };
          positions.push({ fen, eval: score, bestMove: '', depth: 0, legalCount });
        } else {
          const res = await sf.analyze({ fen, depth: targetDepth, multipv: 1 });
          const sc = res.lines[0]?.score ?? { type: 'cp', value: 0 };
          positions.push({ fen, eval: sc, bestMove: res.bestMove, depth: res.depth || targetDepth, legalCount });
        }
        if (i < moves.length) replay.move(moves[i]);
      }

      if (cancelRef.current) return;

      const out: ReviewedPly[] = [];
      for (let i = 0; i < moves.length; i++) {
        const mv = moves[i];
        const before = positions[i];
        const after = positions[i + 1];
        const isBook = Boolean(op && i < op.bookPlies);
        const cls = classifyReviewedMove({
          san: mv.san,
          uci: `${mv.from}${mv.to}${mv.promotion ?? ''}`,
          bestMoveUci: before.bestMove,
          turn: mv.color,
          evalBefore: before.eval,
          evalAfter: after.eval,
          legalMoveCount: before.legalCount,
          isBook,
          isSacrifice: Boolean(mv.captured && ['q', 'r', 'b', 'n'].includes(mv.piece)),
          mode,
        });
        out.push({
          ply: i + 1,
          san: mv.san,
          uci: `${mv.from}${mv.to}${mv.promotion ?? ''}`,
          fenBefore: before.fen,
          fenAfter: after.fen,
          turn: mv.color,
          evalBefore: before.eval,
          evalAfter: after.eval,
          bestMoveUci: before.bestMove,
          label: cls.label,
          accuracy: cls.accuracy,
          cpl: cls.cpl,
          winProbBefore: cls.winProbBefore,
          winProbAfter: cls.winProbAfter,
          commentary: cls.commentary,
          depth: before.depth,
        });
      }

      const wRows = out.filter((r) => r.turn === 'w');
      const bRows = out.filter((r) => r.turn === 'b');
      const wAcc = aggregateMetricsByMode(mode, wRows.map((r) => r.accuracy), wRows.map((r) => r.cpl), wRows.map((r) => r.winProbBefore)).accuracy;
      const bAcc = aggregateMetricsByMode(mode, bRows.map((r) => r.accuracy), bRows.map((r) => r.cpl), bRows.map((r) => r.winProbBefore)).accuracy;
      setRows(out);
      setWhiteAcc(wAcc);
      setBlackAcc(bAcc);
      setSelPly(0);
      setProgress(`Complete · ${out.length} moves analyzed.`);

      // Sync to shared backend review cache if viewing an Ascendra match (never marks unverified client data as verified!)
      if (matchId && user) {
        const depths = out.map((r) => r.depth).filter((d) => d > 0);
        const avgDepth = depths.length ? depths.reduce((a, b) => a + b, 0) / depths.length : null;
        await apiRequest(`/api/v1/matches/${matchId}/review/submit`, {
          method: 'POST',
          body: {
            analysisLevel: targetDepth >= 16 ? 'full' : 'normal',
            engineName: 'Stockfish WASM',
            engineVersion: sf.engineVersion,
            requestedTargetDepth: targetDepth,
            actualMinDepth: depths.length ? Math.min(...depths) : null,
            actualMaxDepth: depths.length ? Math.max(...depths) : null,
            actualAvgDepth: avgDepth,
            accuracyFormulaVersion: `chess-review-v3.2-${mode}`,
            classificationFormulaVersion: 'ascendra-web-v1',
            wdlModelVersion: 'stockfish-wdl-v1',
            executionEnv: 'web_worker_single_thread',
            whiteAccuracy: wAcc,
            blackAccuracy: bAcc,
            whitePerformanceEstimate: wAcc !== null ? { accuracy: wAcc, note: 'independent platform calculation' } : null,
            blackPerformanceEstimate: bAcc !== null ? { accuracy: bAcc, note: 'independent platform calculation' } : null,
            openingName: op?.name ?? null,
            ecoCode: op?.eco ?? null,
            summaryCounts: out.reduce<Record<string, number>>((acc, r) => {
              acc[r.label] = (acc[r.label] ?? 0) + 1;
              return acc;
            }, {}),
            positions: out.map((r) => ({
              ply: r.ply,
              playedUci: r.uci,
              playedSan: r.san,
              bestUci: r.bestMoveUci || null,
              evalBeforeCp: scoreToCentipawns(r.evalBefore),
              evalAfterCp: scoreToCentipawns(r.evalAfter),
              depth: r.depth,
              classification: r.label,
            })),
          },
        }).then(() => setCacheNotice('Synced to shared review cache (provenance: web_worker / unverified).'))
          .catch(() => {});
      }
    } catch (e: any) {
      setErr(e.message || 'Review failed.');
    } finally {
      setRunning(false);
    }
  };

  const activeRow = selPly > 0 ? rows[selPly - 1] : null;
  const activeFen = activeRow ? activeRow.fenAfter : (rows[0]?.fenBefore ?? new Chess().fen());
  const activeArrow = activeRow && activeRow.bestMoveUci.length >= 4 && activeRow.label !== 'best'
    ? { from: activeRow.bestMoveUci.slice(0, 2), to: activeRow.bestMoveUci.slice(2, 4) }
    : null;

  const graphPoints = useMemo(() => {
    if (rows.length === 0) return '';
    return rows
      .map((r, idx) => {
        const x = (idx / Math.max(1, rows.length - 1)) * 100;
        const cp = Math.max(-1000, Math.min(1000, scoreToCentipawns(r.evalAfter)));
        const y = 50 - (cp / 1000) * 44;
        return `${x.toFixed(1)},${y.toFixed(1)}`;
      })
      .join(' ');
  }, [rows]);

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Game Review (Web-Only Advanced Analysis)</h1>
          <div className="muted small">
            Powered by Stockfish WASM Web Worker & reused MIT accuracy core (Chess-Review) · Independent calculations, not official Chess.com accuracy.
          </div>
        </div>
        <span className="badge badge-ai">FREE · Ads Disabled</span>
      </div>

      {err && <div className="notice notice-error" style={{ marginBottom: 12 }}>{err}</div>}
      {cacheNotice && <div className="notice notice-ok" style={{ marginBottom: 12 }}>{cacheNotice}</div>}

      <div className="card" style={{ marginBottom: 14 }}>
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 10, alignItems: 'center', marginBottom: 8 }}>
          <select className="select" style={{ width: 170 }} value={mode} onChange={(e) => setMode(e.target.value as any)}>
            <option value="standard">Standard Accuracy</option>
            <option value="balanced">Balanced Accuracy</option>
            <option value="lichess">Lichess-style Accuracy</option>
          </select>
          <select className="select" style={{ width: 185 }} value={targetDepth} onChange={(e) => setTargetDepth(Number(e.target.value))}>
            <option value={8}>Fast Normal (Depth 8)</option>
            <option value={10}>Normal (Depth 10)</option>
            <option value={12}>Strong Normal (Depth 12)</option>
            <option value={16}>Full Web (Depth 16)</option>
          </select>
          <label className="btn btn-sm" style={{ cursor: 'pointer' }}>
            Upload .pgn <input type="file" accept=".pgn,.txt" onChange={handleFile} hidden />
          </label>
          {running ? (
            <button className="btn btn-danger btn-sm" onClick={() => { cancelRef.current = true; sfRef.current?.stop(); setRunning(false); }}>Stop</button>
          ) : (
            <button className="btn btn-primary btn-sm" onClick={runReview}>Analyze Game</button>
          )}
          <span className="small muted">{progress || engineVersion}</span>
        </div>
        <textarea className="textarea" rows={3} value={pgn} onChange={(e) => setPgn(e.target.value)} placeholder="Paste PGN here…" />
      </div>

      {rows.length > 0 && (
        <div className="board-layout" style={{ marginBottom: 16 }}>
          <div className="board-col">
            <ChessBoard
              fen={activeFen}
              flipped={flipped}
              interactive={false}
              lastMove={activeRow ? { from: activeRow.uci.slice(0, 2), to: activeRow.uci.slice(2, 4) } : null}
              bestMoveArrow={activeArrow}
            />
            <div style={{ display: 'flex', gap: 6 }}>
              <button className="btn btn-sm" onClick={() => setSelPly(0)}>Start</button>
              <button className="btn btn-sm" onClick={() => setSelPly(Math.max(0, selPly - 1))}>&lt;</button>
              <button className="btn btn-sm" onClick={() => setSelPly(Math.min(rows.length, selPly + 1))}>&gt;</button>
              <button className="btn btn-sm" onClick={() => setSelPly(rows.length)}>End</button>
              <button className="btn btn-sm" onClick={() => setFlipped(!flipped)}>Flip</button>
            </div>
          </div>

          <div className="grid">
            <div className="card">
              <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: 10 }}>
                <div><div className="small muted">White Accuracy</div><div style={{ fontSize: '1.35rem', fontWeight: 900 }}>{whiteAcc ?? '—'}%</div></div>
                <div><div className="small muted">Black Accuracy</div><div style={{ fontSize: '1.35rem', fontWeight: 900 }}>{blackAcc ?? '—'}%</div></div>
              </div>
              {openingInfo && <div className="small muted" style={{ marginBottom: 8 }}>Opening: <strong>{openingInfo.eco}</strong> · {openingInfo.name}</div>}
              <svg viewBox="0 0 100 100" style={{ width: '100%', height: 96, background: '#171C19', borderRadius: 6, border: '1px solid var(--border)' }} preserveAspectRatio="none">
                <line x1="0" y1="50" x2="100" y2="50" stroke="rgba(255,255,255,0.18)" strokeDasharray="2 2" />
                <polyline fill="none" stroke="#7FA88A" strokeWidth="1.8" points={graphPoints} />
              </svg>
            </div>

            {activeRow && (
              <div className="card-elevated">
                <div style={{ display: 'flex', alignItems: 'center', gap: 8, marginBottom: 4 }}>
                  <span className="badge" style={{ borderColor: LABEL_META[activeRow.label].color, color: LABEL_META[activeRow.label].color }}>
                    {LABEL_META[activeRow.label].short} {LABEL_META[activeRow.label].name}
                  </span>
                  <strong>{activeRow.san}</strong>
                  <span className="small muted">Eval: {formatWhiteScore(activeRow.evalAfter)} · CPL: {activeRow.cpl}</span>
                </div>
                <div className="small muted">{activeRow.commentary}{activeRow.bestMoveUci ? ` Best line: ${activeRow.bestMoveUci}` : ''}</div>
              </div>
            )}

            <div className="card">
              <div className="move-strip">
                {Array.from({ length: Math.ceil(rows.length / 2) }).map((_, i) => {
                  const w = rows[i * 2];
                  const b = rows[i * 2 + 1];
                  return (
                    <React.Fragment key={i}>
                      <div className="muted">{i + 1}.</div>
                      <div className={`move-cell ${selPly === w.ply ? 'active' : ''}`} onClick={() => setSelPly(w.ply)}>
                        <span>{w.san}</span>
                        <span style={{ color: LABEL_META[w.label].color, fontWeight: 900 }}>{LABEL_META[w.label].short}</span>
                      </div>
                      {b ? (
                        <div className={`move-cell ${selPly === b.ply ? 'active' : ''}`} onClick={() => setSelPly(b.ply)}>
                          <span>{b.san}</span>
                          <span style={{ color: LABEL_META[b.label].color, fontWeight: 900 }}>{LABEL_META[b.label].short}</span>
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

      <div className="card">
        <h3 style={{ marginTop: 0 }}>External Public Game Imports (Isolated from Ascendra Ratings)</h3>
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, marginBottom: 10 }}>
          <select className="select" style={{ width: 140 }} value={extSource} onChange={(e) => setExtSource(e.target.value as any)}>
            <option value="lichess">Lichess</option>
            <option value="chesscom">Chess.com</option>
          </select>
          <input className="input" style={{ width: 220 }} value={extUser} onChange={(e) => setExtUser(e.target.value)} placeholder="Public username" />
          <button className="btn btn-sm" disabled={extBusy} onClick={fetchExternal}>{extBusy ? 'Loading…' : 'Fetch Recent Games'}</button>
        </div>
        {extGames.map((g, i) => (
          <div key={i} style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', padding: '7px 0', borderBottom: '1px solid var(--border)' }} className="small">
            <span><strong>{g.title}</strong> · <span className="muted">{g.source}</span></span>
            <button className="btn btn-sm" onClick={() => setPgn(g.pgn)}>Load PGN</button>
          </div>
        ))}
      </div>
    </div>
  );
};
