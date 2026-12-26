import React from 'react';
import type { EngineLine } from '../engine/stockfishWorker';
import { formatWhiteScore } from '../chess/classifier';
import { replayVariation, type VariationPly } from '../chess/variation';

export type ExploredVariation = { rank: number; plies: VariationPly[]; index: number };
export function EngineLinesPanel({ fen, lines, onExplore }: {fen: string; lines: EngineLine[]; onExplore: (v: ExploredVariation) => void}) {
  return <div className="grid" style={{gap: 6}} aria-label="Ranked engine lines">
    {[...lines].sort((a,b)=>a.multipv-b.multipv).map(line => {
      const plies = replayVariation(fen, line.pv.slice(0,12));
      return <div key={line.multipv} className="card-elevated" style={{padding: '8px 10px'}}>
        <div className="chip-row" style={{gap: 8, marginBottom: 6}}>
          <span className="badge">#{line.multipv}</span>
          <strong style={{color: 'var(--accent)'}}>{formatWhiteScore(line.score)}</strong>
          <span className="tiny muted">d{line.depth}{line.nodes ? ` · ${line.nodes.toLocaleString()} nodes` : ''}</span>
        </div>
        <div style={{display:'flex', flexWrap:'wrap', gap: 3}}>
          {plies.map((m,i)=><button key={i} className="btn btn-sm btn-ghost" title={m.uci} aria-label={`Explore line ${line.multipv}: ${m.san}`} onClick={()=>onExplore({rank:line.multipv, plies, index:i})}>
            {m.side==='w' ? `${m.moveNumber}. ` : i===0 ? `${m.moveNumber}… ` : ''}{m.san}
          </button>)}
          {!plies.length && <span className="tiny muted">No legal continuation</span>}
        </div>
      </div>;
    })}
  </div>;
}
export function VariationControls({variation, onChange, onBack}: { variation: ExploredVariation; onChange: (v: ExploredVariation)=>void; onBack: ()=>void}) {
  return <div className="card card-tight" style={{display:'flex',alignItems:'center',gap:6,flexWrap:'wrap'}}>
    <span className="badge badge-gold">Line #{variation.rank}</span>
    <button className="btn btn-sm" disabled={variation.index<=-1} onClick={()=>onChange({...variation,index:variation.index-1})}>Previous</button>
    <span className="tiny muted">{variation.index+1}/{variation.plies.length}</span>
    <button className="btn btn-sm" disabled={variation.index>=variation.plies.length-1} onClick={()=>onChange({...variation,index:variation.index+1})}>Next</button>
    <button className="btn btn-primary btn-sm" onClick={onBack}>Back to main game</button>
  </div>;
}
