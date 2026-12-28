import '../styles/pgn-batch.css';
import React, { useEffect, useMemo, useRef, useState } from 'react';
import { useLocation } from 'react-router-dom';
import { useThemePrefs } from '../services/themeContext';
import { Chess } from 'chess.js';
import { Copy, Cpu, Download, RotateCw, Upload } from 'lucide-react';
import { ChessBoard } from '../components/ChessBoard';
import { MoveList } from '../components/MoveList';
import { EngineLinesPanel, VariationControls, type ExploredVariation } from '../components/EngineLinesPanel';
import { StockfishWorkerClient, type AnalysisMode, type EngineLine } from '../engine/stockfishWorker';
import { detectOpeningFromSan, formatWhiteScore, loadOpenings } from '../chess/classifier';
import { estimateWdlFromCp } from '../chess/wdlUtils';
import { scoreToCentipawns } from '../chess/accuracyCore.mjs';
import { beginForegroundReview, runPositionByPositionAnalysis } from '../services/reviewSync';
import { parsePgnBatch } from '../chess/pgnBatch';
import { PgnBatchPanel, type BatchGame } from '../components/PgnBatchPanel';
import { formatAccuracy } from '../chess/accuracyCore.mjs';

const ENGINE_CFG: Record<AnalysisMode, { label: string; variant: 'lite' | 'full'; depth: number; multipv: number; hashMb: number }> = {
  quick: { label: 'Quick (Lite)', variant: 'lite', depth: 12, multipv: 2, hashMb: 16 },
  full: { label: 'Full (NNUE)', variant: 'full', depth: 22, multipv: 3, hashMb: 64 },
  maximum: { label: 'Maximum (d30+)', variant: 'full', depth: 30, multipv: 3, hashMb: 96 },
};

export const AnalysisPage: React.FC = () => {
  const { prefs }=useThemePrefs();
  const location=useLocation();
  const [fenInput, setFenInput] = useState(new Chess().fen());
  const [pgnInput, setPgnInput] = useState('');
  const [historyFens, setHistoryFens] = useState<string[]>([new Chess().fen()]);
  const [historySans, setHistorySans] = useState<string[]>([]);
  const [plyIdx, setPlyIdx] = useState(0);
  const [flipped, setFlipped] = useState(false);
  const [mode, setMode] = useState<AnalysisMode>('quick');
  const [multipv, setMultipv] = useState(2);
  const [depth, setDepth] = useState(ENGINE_CFG.quick.depth);
  const [engineOn, setEngineOn] = useState(false);
  const [engineStatus, setEngineStatus] = useState('');
  const [engineErr, setEngineErr] = useState<string | null>(null);
  const [variation, setVariation] = useState<ExploredVariation | null>(null);
  const [lines, setLines] = useState<EngineLine[]>([]);
  const [openings, setOpenings] = useState<Array<{ eco: string; name: string; norm: string }>>([]);
  const [batchGames,setBatchGames]=useState<BatchGame[]>([]);
  const [activeGameId,setActiveGameId]=useState<string|null>(null);
  const [importing,setImporting]=useState(false);
  const [batchRunning,setBatchRunning]=useState(false);
  const [batchProgress,setBatchProgress]=useState('');
  const [importError,setImportError]=useState<string|null>(null);
  const importGeneration=useRef(0);
  const batchGeneration=useRef(0);
  const batchWorker=useRef<StockfishWorkerClient|null>(null);
  const batchRelease=useRef<(()=>void)|null>(null);
  const sfRef = useRef<StockfishWorkerClient | null>(null);
  const sfVariantRef = useRef<'lite' | 'full' | null>(null);

  const curFen = historyFens[plyIdx] ?? new Chess().fen();
  const displayedFen = variation?.plies[variation.index]?.fen ?? curFen;
  // A FEN by itself cannot tell Stockfish whether the position has repeated.
  // Preserve the exact replay prefix for the live engine as well as batch review.
  const engineHistory = useMemo(() => {
    try {
      const game = new Chess(historyFens[0]);
      const moves = historySans.slice(0, plyIdx).map(san => game.move(san).lan);
      if (game.fen() === curFen) return { initialFen: historyFens[0], history: moves };
    } catch { /* manual custom board remains independently analyzable */ }
    return { initialFen: curFen, history: [] as string[] };
  }, [historyFens, historySans, plyIdx, curFen]);
  useEffect(() => setVariation(null), [curFen]);

  useEffect(() => {
    void loadOpenings().then(setOpenings);
    return () => { sfRef.current?.dispose(); sfRef.current = null; importGeneration.current++; batchGeneration.current++; batchWorker.current?.dispose(); batchRelease.current?.(); };
  }, []);

  useEffect(() => {
    if (!engineOn || batchRunning) { sfRef.current?.stop(); setLines([]); return; }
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
      .analyze({ fen: curFen, ...engineHistory, depth, multipv, onLine: (next) => { if (!cancelled) setLines(next); } })
      .then((res) => { if (!cancelled) setLines(res.lines); })
      .catch((e: any) => { if (!cancelled) setEngineErr(e.message); })
      .finally(endForeground);
    return () => { cancelled = true; endForeground(); };
  }, [engineOn, curFen, engineHistory, depth, multipv, mode, batchRunning]);

  const opening = useMemo(() => historyFens[0]===new Chess().fen()?detectOpeningFromSan(historySans.slice(0, plyIdx), openings):null, [historyFens, historySans, plyIdx, openings]);
  const activeGame=batchGames.find(g=>g.id===activeGameId);
  const reviewedRow=activeGame?.analysis?.rows[Math.max(0,plyIdx-1)];
  const topLine = lines.find(l=>l.multipv===1&&!l.bound);
  const position = useMemo(()=>new Chess(displayedFen),[displayedFen]);
  const fenKey=curFen.split(' ').slice(0,4).join(' ');
  const fivefold=!variation && historyFens.slice(0,plyIdx+1).filter(f=>f.split(' ').slice(0,4).join(' ')===fenKey).length>=5;
  const terminal=position.isCheckmate()?(position.turn()==='b'?'1-0':'0-1'):
    position.isStalemate()||position.isInsufficientMaterial()||fivefold||Number(displayedFen.split(' ')[4])>=150?'½-½':null;
  const savedScore=reviewedRow?(plyIdx===0?reviewedRow.evalBefore:reviewedRow.evalAfter):null;
  const displayScore=variation?null:topLine?.score??(!engineOn?savedScore:null);
  const whiteCp=displayScore?scoreToCentipawns(displayScore):null;
  const evalPct=terminal==='1-0'?100:terminal==='0-1'?0:terminal==='½-½'||whiteCp===null?50:Math.max(4,Math.min(96,50+(whiteCp/1000)*45));
  const wdl=terminal?(terminal==='1-0'?{white:100,draw:0,black:0,source:'terminal'}:terminal==='0-1'?{white:0,draw:0,black:100,source:'terminal'}:{white:0,draw:100,black:0,source:'terminal'}):
    (variation?null:topLine?.wdl)??(whiteCp===null?null:estimateWdlFromCp(whiteCp));
  const evaluationText=terminal??formatWhiteScore(displayScore);
  const bestArrow = topLine && (topLine.pv?.[0]?.length??0)>=4 ? { from: topLine.pv[0].slice(0, 2), to: topLine.pv[0].slice(2, 4) } : null;

  const onMove = (from: string, to: string, promotion?: string) => {
    setActiveGameId(null);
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
      setActiveGameId(null);
      setHistoryFens([g.fen()]); setHistorySans([]); setPlyIdx(0); setEngineErr(null);
    } catch { setEngineErr('Invalid FEN string.'); }
  };

  const openImportedGame=(game:BatchGame)=>{
    if(game.error||!game.fens.length)return;
    setActiveGameId(game.id);
    setHistoryFens(game.fens);setHistorySans(game.sans);
    setPlyIdx(game.fens.length-1);setFenInput(game.fens[game.fens.length-1]);
    setVariation(null);setEngineErr(null);setLines([]);
  };

  const loadPgn=async(text=pgnInput)=>{
    if(batchRunning)return;
    const generation=++importGeneration.current;
    setImporting(true);setImportError(null);setBatchProgress('');

    try{
      const parsed=await parsePgnBatch(text,{isCancelled:()=>generation!==importGeneration.current,
        onProgress:(done,total)=>{if(generation===importGeneration.current)setBatchProgress(`Reading games ${done}/${total}…`);}});
      if(generation!==importGeneration.current)return;
      const games:BatchGame[]=parsed.map(g=>({...g,status:g.duplicateOf?'duplicate':g.error?'invalid':'ready',checked:!g.error,progress:0}));
      setBatchProgress('');
      const first=games.find(g=>!g.error);if(first){setBatchGames(games);openImportedGame(first);}else if(!batchGames.length)setBatchGames(games);
      if(!games.length)setImportError('Paste or upload a PGN containing recorded moves.');
      else if(!first)setImportError('No analyzable games. Check each import message below.');
    }catch(e:any){
      if(generation===importGeneration.current)setImportError(e?.message??'Could not read PGN.');
    }finally{if(generation===importGeneration.current)setImporting(false);}
  };

  useEffect(()=>{const pgn=location.state?.pgn;if(typeof pgn==='string'&&pgn.trim()){setPgnInput(pgn);void loadPgn(pgn);}},[location.key]);

  const handleFile=async(e:React.ChangeEvent<HTMLInputElement>)=>{
    const files=Array.from(e.target.files??[]);e.target.value='';
    if(!files.length||batchRunning)return;
    const generation=++importGeneration.current;
    setImporting(true);setImportError(null);
    try{
      const text=(await Promise.all(files.map(f=>f.text()))).join('\n\n');
      if(generation!==importGeneration.current)return;
      setPgnInput(text);await loadPgn(text);
    }catch{if(generation===importGeneration.current){setImportError('Could not read selected PGN files.');setImporting(false);}}
  };

  const cancelBatch=()=>{
    batchGeneration.current++;
    batchWorker.current?.dispose();batchWorker.current=null;
    batchRelease.current?.();batchRelease.current=null;
    setBatchRunning(false);setBatchProgress('Batch cancelled. Completed results are retained.');
    setBatchGames(prev=>prev.map(g=>g.status==='queued'||g.status==='analyzing'?{...g,status:'cancelled',progress:0}:g));
  };

  const runBatch=async()=>{
    const selected=batchGames.filter(g=>g.checked&&!g.error);
    if(batchRunning||batchRelease.current||!selected.length)return;
    const generation=++batchGeneration.current;
    const current=()=>generation===batchGeneration.current;
    const update=(id:string,patch:Partial<BatchGame>)=>{
      if(current())setBatchGames(prev=>prev.map(g=>g.id===id?{...g,...patch}:g));
    };
    setEngineOn(false);sfRef.current?.dispose();sfRef.current=null;setLines([]);
    const cfg=ENGINE_CFG[mode],targetDepth=depth,targetMultipv=multipv;
    setBatchRunning(true);
    setBatchGames(prev=>prev.map(g=>selected.some(s=>s.id===g.id)?{...g,status:'queued',progress:0,failure:undefined}:g));
    const release=beginForegroundReview();batchRelease.current=release;
    let completed=0,failed=0;
    try{
      for(const [i,game] of selected.entries()){
        if(!current())break;
        setBatchProgress(`Game ${i+1} of ${selected.length} · ${completed} complete · ${failed} failed`);
        openImportedGame(game);
        update(game.id,{status:'analyzing',progress:0,progressText:'Initializing Stockfish…'});
        let worker:StockfishWorkerClient|null=null;
        try{
          worker=new StockfishWorkerClient(cfg.variant,{hashMb:cfg.hashMb,onLoadProgress:(msg)=>update(game.id,{progressText:msg})});
          batchWorker.current=worker;
          const result=await runPositionByPositionAnalysis({initialFen:game.initialFen,uciOrPgnMoves:{uciMoves:game.ucis},targetDepth,multipv:targetMultipv,mode:'standard',worker,
            isCancelled:()=>!current(),onProgress:(msg,pct)=>update(game.id,{progress:pct,progressText:msg})});
          if(!current())break;
          if(result.rows.length!==game.ucis.length||result.rows.some((r,j)=>r.uci!==game.ucis[j]))throw new Error('Incomplete or mismatched game analysis.');
          completed++;update(game.id,{status:'complete',analysis:result,progress:100,checked:false,progressText:'Complete'});
        }catch(e:any){
          if(!current())break;
          failed++;update(game.id,{status:'failed',failure:e?.message??'Analysis failed.',progress:0});
        }finally{
          worker?.dispose();if(batchWorker.current===worker)batchWorker.current=null;
        }
      }
    }finally{
      release();
      if(current()){
        batchRelease.current=null;setBatchRunning(false);
        setBatchProgress(`Batch finished: ${completed} analyzed, ${failed} failed of ${selected.length} selected.`);
      }
    }
  };

  const buildPgn=()=>{
    if(activeGame&&!activeGame.error&&historySans.join(' ' )===activeGame.sans.join(' '))return activeGame.original;
    const g=new Chess(historyFens[0]);
    for(const san of historySans){try{g.move(san);}catch{break;}}
    return g.pgn();
  };

  return (
    <div>
      <div className="page-header">
        <div>
          <h1>Analysis Board</h1>
          <div className="page-sub">PGN &amp; FEN position analysis · Strictly separated from active competitive play.</div>
        </div>
        <button className={`btn ${engineOn ? 'btn-primary' : ''}`} disabled={batchRunning} onClick={() => setEngineOn(!engineOn)}>
          <Cpu size={16} /> {engineOn ? 'Stop Engine' : 'Start Stockfish'}
        </button>
      </div>

      {importError && <div className="notice notice-error" role="alert" style={{marginBottom:12}}>{importError}</div>}
      {engineErr && <div className="notice notice-error" style={{ marginBottom: 12 }}>{engineErr}</div>}

      <div className="play-layout play-layout-wide pgn-analysis-layout">
        <div className="board-col">
          <div className="board-shell">
            {prefs.reviewShowEvalBar && <div className="eval-bar" title={`Eval: ${evaluationText}`}>
              <div style={{ height: `${100 - evalPct}%`, background: '#151A20', transition: 'height 200ms' }} />
              <div style={{ height: `${evalPct}%`, background: '#E2E8F0', transition: 'height 200ms' }} />
              <div className="eval-bar-label" style={{ bottom: 4, color: '#13171D' }}>{evaluationText}</div>
            </div>}
            <div style={{ flex: 1 }}>
              <ChessBoard fen={displayedFen} flipped={flipped} interactive={!variation&&!batchRunning} onMove={onMove} bestMoveArrow={prefs.reviewShowBestArrow && engineOn && !variation && !terminal ? bestArrow : null} />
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
            <button className="btn btn-sm" disabled={batchRunning} onClick={() => { setActiveGameId(null); const s = new Chess().fen(); setHistoryFens([s]); setHistorySans([]); setPlyIdx(0); setFenInput(s); }}>Reset</button>
          </div>
        </div>

        <div className="grid" style={{ gap: 12 }}>
          <div className="card card-tight">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8, gap: 6, flexWrap: 'wrap' }}>
              <div className="tabs">
                {(['quick', 'full', 'maximum'] as const).map((m) => (
                  <button key={m} disabled={batchRunning} className={`tab ${mode === m ? 'active' : ''}`} style={{ padding: '4px 10px', fontSize: '0.78rem' }} onClick={() => { setMode(m); setDepth(ENGINE_CFG[m].depth); setMultipv(ENGINE_CFG[m].multipv); }}>
                    {ENGINE_CFG[m].label}
                  </button>
                ))}
              </div>
              <span className="tiny muted">{opening ? `${opening.eco} · ${opening.name}` : 'Start / Custom'}</span>
            </div>
            <div style={{ display: 'flex', gap: 10, marginBottom: 8, alignItems: 'center', flexWrap: 'wrap' }}>
              <label className="tiny muted">Depth <input type="number" disabled={batchRunning} min={6} max={36} value={depth} onChange={(e) => setDepth(Math.max(6, Math.min(36, Number(e.target.value))))} className="input" style={{ width: 64, display: 'inline-block', padding: '4px 6px' }} /></label>
              <label className="tiny muted">Lines <input type="number" disabled={batchRunning} min={1} max={4} value={multipv} onChange={(e) => setMultipv(Math.max(1, Math.min(4, Number(e.target.value))))} className="input" style={{ width: 58, display: 'inline-block', padding: '4px 6px' }} /></label>
              {engineStatus && <span className="tiny muted">{engineStatus}</span>}
            </div>
            {wdl ? <>
              <div className="wdl-bar" style={{marginBottom:4}}>
                <div style={{width:`${wdl.white}%`,background:'#E2E8F0'}}/>
                <div style={{width:`${wdl.draw}%`,background:'#7D8998'}}/>
                <div style={{width:`${wdl.black}%`,background:'#151A20'}}/>
              </div>
              <div className="tiny muted" style={{marginBottom:8}}>WDL: W <strong>{wdl.white}%</strong> · D <strong>{wdl.draw}%</strong> · B <strong>{wdl.black}%</strong> ({wdl.source})</div>
            </> : <div className="tiny muted">Evaluation and WDL unavailable until analyzed.</div>}
            {activeGame?.analysis && !engineOn && <div className="notice" style={{marginBottom:8}}>
              <strong>Batch game analysis (this session)</strong><div className="tiny">White {formatAccuracy(activeGame.analysis.whiteAccuracy)} · Black {formatAccuracy(activeGame.analysis.blackAccuracy)} · avg depth {activeGame.analysis.avgDepth}</div>
              {reviewedRow&&plyIdx>0&&<div className="tiny">{reviewedRow.san} · {reviewedRow.label} · {reviewedRow.commentary}{reviewedRow.bestMoveSan?` · Best: ${reviewedRow.bestMoveSan}`:''}</div>}
            </div>}
            {lines.length === 0 ? (
              <div className="muted tiny">{engineOn ? 'Calculating…' : 'Press Start Stockfish for live evaluation & best-move arrows.'}</div>
            ) : <EngineLinesPanel fen={curFen} lines={lines} onExplore={setVariation} />}
          </div>

          <div className="card card-tight">
            <strong className="small" style={{ display: 'block', marginBottom: 6 }}>Moves</strong>
            <MoveList
              moves={historySans.map((san, idx) => ({ ply: idx + 1, san, label:activeGame?.analysis?.rows[idx]?.label }))}
              initialMoveNumber={Number(historyFens[0].split(' ')[5])||1}
              initialTurn={historyFens[0].split(' ')[1]==='b'?'b':'w'}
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
              <button className="btn btn-sm" disabled={batchRunning} onClick={loadFen}>Load</button>
            </div>
            <label className="label">Load PGN</label>
            <textarea aria-label="PGN games" className="textarea" rows={4} value={pgnInput} disabled={importing||batchRunning} onChange={(e)=>setPgnInput(e.target.value)} placeholder="Paste one game or a collection of PGNs…" />
            <div style={{ display: 'flex', gap: 6, marginTop: 6 }}>
              <button className="btn btn-sm" disabled={importing||batchRunning} onClick={()=>void loadPgn()}>{importing?"Reading PGNs…":"Load PGN"}</button>
              <label className="btn btn-sm" style={{ cursor: 'pointer' }}>
                <Upload size={13} /> Upload .pgn files <input type="file" aria-label="Upload PGN files" accept=".pgn,.txt,.md" multiple disabled={importing||batchRunning} onChange={handleFile} hidden />
              </label>
            </div>
          </div>
          {importing&&<div className="tiny muted" role="status">{batchProgress||'Reading PGN files…'} <button type="button" className="btn btn-sm" onClick={()=>{importGeneration.current++;setImporting(false);setBatchProgress('Import cancelled.');}}>Cancel import</button></div>}
          <PgnBatchPanel games={batchGames} activeId={activeGameId} running={batchRunning} batchProgress={batchProgress}
            onOpen={id=>{const game=batchGames.find(g=>g.id===id);if(game)openImportedGame(game);}}
            onChecked={(id,checked)=>setBatchGames(prev=>prev.map(g=>g.id===id?{...g,checked}:g))}
            onSelectAll={checked=>setBatchGames(prev=>prev.map(g=>!g.error?{...g,checked}:g))}
            onAnalyze={()=>void runBatch()} onCancel={cancelBatch}/>
        </div>
      </div>
    </div>
  );
};
