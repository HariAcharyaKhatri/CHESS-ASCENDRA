import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Chess } from 'chess.js';
import { Cpu, RotateCw } from 'lucide-react';
import { ChessBoard } from '../components/ChessBoard';
import { StockfishWorkerClient, type EngineLine } from '../engine/stockfishWorker';
import { detectOpeningFromSan, formatWhiteScore, loadOpenings } from '../chess/classifier';
import { estimateWdlFromCp } from '../chess/wdlUtils';
import { scoreToCentipawns } from '../chess/accuracyCore.mjs';

export const AnalysisPage: React.FC = () => {
  const [fenInput, setFenInput] = useState(new Chess().fen());
  const [pgnInput, setPgnInput] = useState('');
  const [historyFens, setHistoryFens] = useState<string[]>([new Chess().fen()]);
  const [historySans, setHistorySans] = useState<string[]>([]);
  const [plyIdx, setPlyIdx] = useState(0);
  const [flipped, setFlipped] = useState(false);
  const [multipv, setMultipv] = useState(3);
  const [depth, setDepth] = useState(14);
  const [engineOn, setEngineOn] = useState(false);
  const [engineErr, setEngineErr] = useState<string | null>(null);
  const [lines, setLines] = useState<EngineLine[]>([]);
  const [openings, setOpenings] = useState<Array<{ eco: string; name: string; norm: string }>>([]);
  const sfRef = useRef<StockfishWorkerClient | null>(null);

  const curFen = historyFens[plyIdx] ?? new Chess().fen();

  useEffect(() => {
    void loadOpenings().then(setOpenings);
    return () => sfRef.current?.dispose();
  }, []);

  useEffect(() => {
    if (!engineOn) { sfRef.current?.stop(); return; }
    let cancelled = false;
    setEngineErr(null);
    if (!sfRef.current) sfRef.current = new StockfishWorkerClient();
    sfRef.current
      .analyze({ fen: curFen, depth, multipv, onLine: (next) => { if (!cancelled) setLines(next); } })
      .then((res) => { if (!cancelled) setLines(res.lines); })
      .catch((e: any) => { if (!cancelled) setEngineErr(e.message); });
    return () => { cancelled = true; };
  }, [engineOn, curFen, depth, multipv]);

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

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Analysis Board</h1>
          <div className="page-sub">Interactive Stockfish 18 Lite WASM worker · Strictly separated from active competitive play.</div>
        </div>
        <button className={`btn ${engineOn ? 'btn-primary' : ''}`} onClick={() => setEngineOn(!engineOn)}>
          <Cpu size={16} /> {engineOn ? 'Stop Engine' : 'Start Stockfish'}
        </button>
      </div>

      {engineErr && <div className="notice notice-error" style={{ marginBottom: 12 }}>{engineErr}</div>}

      <div className="play-layout" style={{ gridTemplateColumns: 'minmax(290px, min(72vh, 560px)) minmax(280px, 1fr)' }}>
        <div className="board-col">
          <div className="board-shell">
            <div className="eval-bar" title={`Eval: ${formatWhiteScore(topLine?.score ?? null)}`}>
              <div style={{ height: `${100 - evalPct}%`, background: '#151A20', transition: 'height 200ms' }} />
              <div style={{ height: `${evalPct}%`, background: '#E2E8F0', transition: 'height 200ms' }} />
              <div className="eval-bar-label" style={{ bottom: 4, color: '#13171D' }}>{formatWhiteScore(topLine?.score ?? null)}</div>
            </div>
            <div style={{ flex: 1 }}>
              <ChessBoard fen={curFen} flipped={flipped} onMove={onMove} bestMoveArrow={engineOn ? bestArrow : null} />
            </div>
          </div>

          <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
            <button className="btn btn-sm" onClick={() => setPlyIdx(0)}>|&lt;</button>
            <button className="btn btn-sm" onClick={() => setPlyIdx(Math.max(0, plyIdx - 1))}>&lt;</button>
            <button className="btn btn-sm" onClick={() => setPlyIdx(Math.min(historyFens.length - 1, plyIdx + 1))}>&gt;</button>
            <button className="btn btn-sm" onClick={() => setPlyIdx(historyFens.length - 1)}>&gt;|</button>
            <button className="btn btn-sm btn-ghost" onClick={() => setFlipped(!flipped)}><RotateCw size={14} /></button>
            <button className="btn btn-sm" onClick={() => { const s = new Chess().fen(); setHistoryFens([s]); setHistorySans([]); setPlyIdx(0); setFenInput(s); }}>Reset</button>
          </div>
        </div>

        <div className="grid" style={{ gap: 12 }}>
          <div className="card card-tight">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
              <strong className="small">Engine Lines (MultiPV)</strong>
              <span className="tiny muted">{opening ? `${opening.eco} · ${opening.name}` : 'Start / Custom'}</span>
            </div>
            <div style={{ display: 'flex', gap: 10, marginBottom: 8 }}>
              <label className="tiny muted">Depth <input type="number" min={6} max={24} value={depth} onChange={(e) => setDepth(Number(e.target.value))} className="input" style={{ width: 64, display: 'inline-block', padding: '4px 6px' }} /></label>
              <label className="tiny muted">Lines <input type="number" min={1} max={4} value={multipv} onChange={(e) => setMultipv(Number(e.target.value))} className="input" style={{ width: 58, display: 'inline-block', padding: '4px 6px' }} /></label>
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
            ) : lines.map((ln) => (
              <div key={ln.multipv} className="card-elevated tiny" style={{ marginBottom: 5, padding: '7px 10px' }}>
                <strong style={{ color: 'var(--accent)' }}>{formatWhiteScore(ln.score)}</strong> <span className="muted">d{ln.depth}</span>{' '}
                <code>{ln.pv.slice(0, 8).join(' ')}</code>
              </div>
            ))}
          </div>

          <div className="card card-tight">
            <strong className="small">Moves</strong>
            <div className="move-strip" style={{ maxHeight: 150, marginTop: 6 }}>
              {Array.from({ length: Math.ceil(historySans.length / 2) }).map((_, i) => (
                <React.Fragment key={i}>
                  <div className="muted">{i + 1}.</div>
                  <div className={`move-cell ${plyIdx === i * 2 + 1 ? 'active' : ''}`} onClick={() => setPlyIdx(i * 2 + 1)}>{historySans[i * 2] ?? ''}</div>
                  <div className={`move-cell ${plyIdx === i * 2 + 2 ? 'active' : ''}`} onClick={() => setPlyIdx(i * 2 + 2)}>{historySans[i * 2 + 1] ?? ''}</div>
                </React.Fragment>
              ))}
            </div>
          </div>

          <div className="card card-tight">
            <label className="label">Load FEN</label>
            <div style={{ display: 'flex', gap: 6, marginBottom: 8 }}>
              <input className="input" value={fenInput} onChange={(e) => setFenInput(e.target.value)} />
              <button className="btn btn-sm" onClick={loadFen}>Load</button>
            </div>
            <label className="label">Import PGN</label>
            <textarea className="textarea" rows={2} value={pgnInput} onChange={(e) => setPgnInput(e.target.value)} placeholder="1. e4 e5 2. Nf3 Nc6…" />
            <button className="btn btn-sm" style={{ marginTop: 6 }} onClick={loadPgn}>Import PGN</button>
          </div>
        </div>
      </div>
    </div>
  );
};
