import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Chess } from 'chess.js';
import { Copy, Cpu, Download, RotateCw, Upload } from 'lucide-react';
import { ChessBoard } from '../components/ChessBoard';
import { MoveList } from '../components/MoveList';
import { EngineLinesPanel, VariationControls, type ExploredVariation } from '../components/EngineLinesPanel';
import { StockfishWorkerClient, type AnalysisMode, type EngineLine } from '../engine/stockfishWorker';
import { detectOpeningFromSan, formatWhiteScore, loadOpenings } from '../chess/classifier';
import { estimateWdlFromCp } from '../chess/wdlUtils';
import { scoreToCentipawns } from '../chess/accuracyCore.mjs';
import { beginForegroundReview } from '../services/reviewSync';

const ENGINE_CFG: Record<AnalysisMode, { label: string; variant: 'lite' | 'full'; depth: number; multipv: number; hashMb: number }> = {
  quick: { label: 'Quick (Lite)', variant: 'lite', depth: 10, multipv: 2, hashMb: 16 },
  full: { label: 'Full (NNUE)', variant: 'full', depth: 22, multipv: 3, hashMb: 64 },
  maximum: { label: 'Maximum (d30+)', variant: 'full', depth: 30, multipv: 3, hashMb: 96 },
};

export const AnalysisPage: React.FC = () => {
  const [fenInput, setFenInput] = useState(new Chess().fen());
  const [pgnInput, setPgnInput] = useState('');
  const [historyFens, setHistoryFens] = useState<string[]>([new Chess().fen()]);
  const [historySans, setHistorySans] = useState<string[]>([]);
  const [plyIdx, setPlyIdx] = useState(0);
  const [flipped, setFlipped] = useState(false);
  const [mode, setMode] = useState<AnalysisMode>('quick');
  const [multipv, setMultipv] = useState(2);
  const [depth, setDepth] = useState(10);
  const [engineOn, setEngineOn] = useState(false);
  const [engineStatus, setEngineStatus] = useState('');
  const [engineErr, setEngineErr] = useState<string | null>(null);
  const [variation, setVariation] = useState<ExploredVariation | null>(null);
  const [lines, setLines] = useState<EngineLine[]>([]);
  const [openings, setOpenings] = useState<Array<{ eco: string; name: string; norm: string }>>([]);
  const sfRef = useRef<StockfishWorkerClient | null>(null);
  const sfVariantRef = useRef<'lite' | 'full' | null>(null);

  const curFen = historyFens[plyIdx] ?? new Chess().fen();
  const displayedFen = variation?.plies[variation.index]?.fen ?? curFen;
  useEffect(() => setVariation(null), [curFen]);

  useEffect(() => {
    void loadOpenings().then(setOpenings);
    return () => { sfRef.current?.dispose(); sfRef.current = null; };
  }, []);

  useEffect(() => {
    if (!engineOn) { sfRef.current?.stop(); setLines([]); return; }
    let cancelled = false;
    const endForeground = beginForegroundReview();
    setEngineErr(null);
    setLines([]);
    const cfg = ENGINE_CFG[mode];
    if (!sfRef.current || sfVariantRef.current !== cfg.variant) {
      sfRef.current?.dispose();
      sfRef.current = new StockfishWorkerClient(cfg.variant, {
        hashMb: cfg.hashMb,
        onLoadProgress: (m) => { if (!cancelled) setEngineStatus(m); },
      });
      sfVariantRef.current = cfg.variant;
    }
    sfRef.current
      .analyze({ fen: curFen, depth, multipv, onLine: (next) => { if (!cancelled) setLines(next); } })
      .then((res) => { if (!cancelled) setLines(res.lines); })
      .catch((e: any) => { if (!cancelled) setEngineErr(e.message); })
      .finally(endForeground);
    return () => { cancelled = true; endForeground(); };
  }, [engineOn, curFen, depth, multipv, mode]);

  const opening = useMemo(() => detectOpeningFromSan(historySans.slice(0, plyIdx), openings), [historySans, plyIdx, openings]);
  const topLine = lines[0];
  const whiteCp = topLine ? scoreToCentipawns(topLine.score) : 0;
  const evalPct = Math.max(4, Math.min(96, 50 + (whiteCp / 1000) * 45));
  const wdl = topLine?.wdl ?? estimateWdlFromCp(whiteCp);
  const bestArrow = topLine?.pv?.[0]?.length >= 4 ? { from: topLine.pv[0].slice(0, 2), to: topLine.pv[0].slice(2, 4) } : null;

  const onMove = (from: string, to: string, promotion?: string) => {
    const g = new Chess(curFen);
    const mv = g.move({ from, to, promotion: promotion ?? 'q' });
    if (!mv) return;
    const nextFens = [...historyFens.slice(0, plyIdx + 1), g.fen()];
    const nextSans = [...historySans.slice(0, plyIdx), mv.san];
    setHistoryFens(nextFens); setHistorySans(nextSans);
    setPlyIdx(nextFens.length - 1); setFenInput(g.fen());
  };

  const loadFen = () => {
    try {
      const g = new Chess(fenInput.trim());
      setHistoryFens([g.fen()]); setHistorySans([]); setPlyIdx(0); setEngineErr(null);
    } catch { setEngineErr('Invalid FEN string.'); }
  };

  const loadPgn = () => {
    try {
      const g = new Chess(); g.loadPgn(pgnInput.trim());
      const replay = new Chess();
      const fens = [replay.fen()];
      const sans: string[] = [];
      for (const mv of g.history({ verbose: true })) { replay.move(mv); fens.push(replay.fen()); sans.push(mv.san); }
      setHistoryFens(fens); setHistorySans(sans); setPlyIdx(fens.length - 1); setFenInput(fens[fens.length - 1]); setEngineErr(null);
    } catch { setEngineErr('Could not parse PGN.'); }
  };

  const handleFile = (e: React.ChangeEvent<HTMLInputElement>) => {
    const f = e.target.files?.[0];
    if (!f) return;
    if (f.size > 512 * 1024) { setEngineErr('PGN file exceeds 512 KB.'); return; }
    f.text().then((t) => setPgnInput(t)).catch(() => setEngineErr('Could not read file.'));
  };

  const buildPgn = () => {
    const g = new Chess();
    for (const s of historySans) { try { g.move(s); } catch { break; } }
    return g.pgn();
  };

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Analysis Board</h1>
          <div className="page-sub">PGN &amp; FEN position analysis · Strictly separated from active competitive play.</div>
        </div>
        <button className={`btn ${engineOn ? 'btn-primary' : ''}`} onClick={() => setEngineOn(!engineOn)}>
          <Cpu size={16} /> {engineOn ? 'Stop Engine' : 'Start Stockfish'}
        </button>
      </div>

      {engineErr && <div className="notice notice-error" style={{ marginBottom: 12 }}>{engineErr}</div>}

      <div className="play-layout play-layout-wide">
        <div className="board-col">
          <div className="board-shell">
            <div className="eval-bar" title={`Eval: ${formatWhiteScore(topLine?.score ?? null)}`}>
              <div style={{ height: `${100 - evalPct}%`, background: '#151A20', transition: 'height 200ms' }} />
              <div style={{ height: `${evalPct}%`, background: '#E2E8F0', transition: 'height 200ms' }} />
              <div className="eval-bar-label" style={{ bottom: 4, color: '#13171D' }}>{formatWhiteScore(topLine?.score ?? null)}</div>
            </div>
            <div style={{ flex: 1 }}>
              <ChessBoard fen={displayedFen} flipped={flipped} interactive={!variation} onMove={onMove} bestMoveArrow={engineOn && !variation ? bestArrow : null} />
            </div>
          </div>

          {variation && <VariationControls variation={variation} onChange={setVariation} onBack={() => setVariation(null)} />}
          <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
            <button className="btn btn-sm" onClick={() => setPlyIdx(0)}>|&lt;</button>
            <button className="btn btn-sm" onClick={() => setPlyIdx(Math.max(0, plyIdx - 1))}>&lt;</button>
            <button className="btn btn-sm" onClick={() => setPlyIdx(Math.min(historyFens.length - 1, plyIdx + 1))}>&gt;</button>
            <button className="btn btn-sm" onClick={() => setPlyIdx(historyFens.length - 1)}>&gt;|</button>
            <button className="btn btn-sm btn-ghost" onClick={() => setFlipped(!flipped)}><RotateCw size={14} /></button>
            <button className="btn btn-sm" onClick={() => navigator.clipboard?.writeText(displayedFen)}><Copy size={13} /> Copy FEN</button>
            <button className="btn btn-sm" onClick={() => {
              const b = new Blob([buildPgn()], { type: 'text/plain' });
              const a = document.createElement('a'); a.href = URL.createObjectURL(b); a.download = 'analysis.pgn'; a.click(); URL.revokeObjectURL(a.href);
            }}><Download size={13} /> PGN</button>
            <button className="btn btn-sm" onClick={() => { const s = new Chess().fen(); setHistoryFens([s]); setHistorySans([]); setPlyIdx(0); setFenInput(s); }}>Reset</button>
          </div>
        </div>

        <div className="grid" style={{ gap: 12 }}>
          <div className="card card-tight">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8, gap: 6, flexWrap: 'wrap' }}>
              <div className="tabs">
                {(['quick', 'full', 'maximum'] as const).map((m) => (
                  <button key={m} className={`tab ${mode === m ? 'active' : ''}`} style={{ padding: '4px 10px', fontSize: '0.78rem' }} onClick={() => { setMode(m); setDepth(ENGINE_CFG[m].depth); setMultipv(ENGINE_CFG[m].multipv); }}>
                    {ENGINE_CFG[m].label}
                  </button>
                ))}
              </div>
              <span className="tiny muted">{opening ? `${opening.eco} · ${opening.name}` : 'Start / Custom'}</span>
            </div>
            <div style={{ display: 'flex', gap: 10, marginBottom: 8, alignItems: 'center', flexWrap: 'wrap' }}>
              <label className="tiny muted">Depth <input type="number" min={6} max={36} value={depth} onChange={(e) => setDepth(Math.max(6, Math.min(36, Number(e.target.value))))} className="input" style={{ width: 64, display: 'inline-block', padding: '4px 6px' }} /></label>
              <label className="tiny muted">Lines <input type="number" min={1} max={4} value={multipv} onChange={(e) => setMultipv(Math.max(1, Math.min(4, Number(e.target.value))))} className="input" style={{ width: 58, display: 'inline-block', padding: '4px 6px' }} /></label>
              {engineStatus && <span className="tiny muted">{engineStatus}</span>}
            </div>
            <div className="wdl-bar" style={{ marginBottom: 4 }}>
              <div style={{ width: `${wdl.white}%`, background: '#E2E8F0' }} />
              <div style={{ width: `${wdl.draw}%`, background: '#7D8998' }} />
              <div style={{ width: `${wdl.black}%`, background: '#151A20' }} />
            </div>
            <div className="tiny muted" style={{ marginBottom: 8 }}>
              WDL: W <strong>{wdl.white}%</strong> · D <strong>{wdl.draw}%</strong> · B <strong>{wdl.black}%</strong> ({wdl.source})
            </div>
            {lines.length === 0 ? (
              <div className="muted tiny">{engineOn ? 'Calculating…' : 'Press Start Stockfish for live evaluation & best-move arrows.'}</div>
            ) : <EngineLinesPanel fen={curFen} lines={lines} onExplore={setVariation} />}
          </div>

          <div className="card card-tight">
            <strong className="small" style={{ display: 'block', marginBottom: 6 }}>Moves</strong>
            <MoveList
              moves={historySans.map((san, idx) => ({ ply: idx + 1, san }))}
              selectedPly={plyIdx}
              onSelectPly={setPlyIdx}
              autoFollowLatest={false}
              height={160}
            />
          </div>

          <div className="card card-tight">
            <label className="label">Load FEN</label>
            <div style={{ display: 'flex', gap: 6, marginBottom: 8 }}>
              <input className="input" value={fenInput} onChange={(e) => setFenInput(e.target.value)} />
              <button className="btn btn-sm" onClick={loadFen}>Load</button>
            </div>
            <label className="label">Load PGN</label>
            <textarea className="textarea" rows={2} value={pgnInput} onChange={(e) => setPgnInput(e.target.value)} placeholder="1. e4 e5 2. Nf3 Nc6…" />
            <div style={{ display: 'flex', gap: 6, marginTop: 6 }}>
              <button className="btn btn-sm" onClick={loadPgn}>Load PGN</button>
              <label className="btn btn-sm" style={{ cursor: 'pointer' }}>
                <Upload size={13} /> Upload .pgn <input type="file" accept=".pgn,.txt" onChange={handleFile} hidden />
              </label>
            </div>
          </div>
        </div>
      </div>
    </div>
  );
};
