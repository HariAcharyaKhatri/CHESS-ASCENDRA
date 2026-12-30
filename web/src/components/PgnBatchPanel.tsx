import React from 'react';
import type { ImportedPgnGame } from '../chess/pgnBatch';
import type { runPositionByPositionAnalysis } from '../services/reviewSync';
import { formatAccuracy } from '../chess/accuracyCore.mjs';

export type BatchReviewResult=Awaited<ReturnType<typeof runPositionByPositionAnalysis>>;
export type BatchStatus='ready'|'invalid'|'duplicate'|'queued'|'analyzing'|'complete'|'failed'|'cancelled';
export interface BatchGame extends ImportedPgnGame {
  status:BatchStatus;
  checked:boolean;
  progress:number;
  progressText?:string;
  analysis?:BatchReviewResult;
  failure?:string;
}
const STATUS:Record<BatchStatus,string>={ready:'Ready',invalid:'Needs correction',duplicate:'Duplicate',queued:'Queued',analyzing:'Analyzing',complete:'Analyzed',failed:'Failed',cancelled:'Cancelled'};
const eligible=(g:BatchGame)=>!g.error;
export const PgnBatchPanel:React.FC<{
  games:BatchGame[];activeId:string|null;running:boolean;importing?:boolean;onOpen:(id:string)=>void;
  onChecked:(id:string,checked:boolean)=>void;onSelectAll:(checked:boolean)=>void;
  onAnalyze:()=>void;onCancel:()=>void;batchProgress:string;
}> = ({games,activeId,running,importing=false,onOpen,onChecked,onSelectAll,onAnalyze,onCancel,batchProgress})=>{
  if(!games.length)return null;
  const valid=games.filter(g=>!g.error);
  const selected=games.filter(g=>g.checked&&eligible(g));
  const done=games.filter(g=>g.status==='complete').length;
  return <section className="card card-tight pgn-batch" aria-label="Imported games">
    <div className="pgn-batch-header">
      <div><h3>Imported games</h3><p className="tiny muted">{games.length} found · {valid.length} analyzable · {games.length-valid.length} need attention · {done} analyzed</p></div>
      <label className="tiny"><input type="checkbox" checked={valid.filter(eligible).length>0&&valid.filter(eligible).every(g=>g.checked)} disabled={running||importing||!valid.some(eligible)} onChange={e=>onSelectAll(e.target.checked)}/> Select all games / reanalyze</label>
    </div>
    <div className="pgn-batch-actions">
      <button className="btn btn-primary btn-sm" disabled={running||importing||selected.length===0} onClick={onAnalyze}>Analyze selected ({selected.length})</button>
      {running&&<button className="btn btn-sm" onClick={onCancel}>Cancel batch</button>}
    </div>
    {batchProgress&&<div className="tiny muted pgn-batch-progress" role="status" aria-live="polite">{batchProgress}</div>}
    <div className="pgn-batch-list" role="list" aria-label="PGN games">
      {games.map(g=><article key={g.id} role="listitem" className={`pgn-batch-game ${activeId===g.id?'active':''}`} aria-label={`Game ${g.index}`}>
        <div className="pgn-batch-game-top">
          <input aria-label={`Select game ${g.index}`} type="checkbox" checked={g.checked&&!g.error} disabled={running||importing||!eligible(g)} onChange={e=>onChecked(g.id,e.target.checked)}/>
          <button type="button" className="pgn-batch-open" disabled={Boolean(g.error)||running||importing} onClick={()=>onOpen(g.id)} aria-current={activeId===g.id?'true':undefined}>
            <strong>{g.headers.Round?`Round ${g.headers.Round}`:`Game ${g.index}`} · {g.headers.White??'White'} – {g.headers.Black??'Black'}</strong>
            <span className="tiny muted">{g.headers.Result??'*'} · {g.error?'Not analyzed':`${Math.ceil(g.ucis.length/2)} ${Math.ceil(g.ucis.length/2)===1?'move':'moves'}`}{g.headers.Event?` · ${g.headers.Event}`:''}</span>
          </button>
          <span className={`badge ${g.status==='complete'?'badge-ok':g.error||g.failure?'badge-gold':''}`}>{STATUS[g.status]}</span>
        </div>
        {g.error&&<p className="tiny pgn-batch-warning">{g.error}</p>}
        {!g.error&&g.warnings.map(w=><p className="tiny pgn-batch-warning" key={w}>{w}</p>)}
        {g.failure&&<p className="tiny pgn-batch-warning">{g.failure}</p>}
        {g.status==='analyzing'&&<><progress max={100} value={g.progress}/><span className="tiny muted">{g.progressText}</span></>}
        {g.analysis&&<p className="pgn-batch-score tiny"><strong>White {formatAccuracy(g.analysis.whiteAccuracy)}</strong><strong>Black {formatAccuracy(g.analysis.blackAccuracy)}</strong><span className="muted">Avg depth {g.analysis.avgDepth}</span></p>}
      </article>)}
    </div>
    <p className="tiny muted" style={{margin:'8px 0 0'}}>Analysis runs one game at a time on this device. Open analyzed games on the board; results stay in this session.</p>
  </section>;
};
