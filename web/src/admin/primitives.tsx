import { useEffect, useRef, useState, type ReactNode } from 'react';
import { AlertCircle, ArrowLeft, ArrowRight, CheckCircle2, ChevronRight, LoaderCircle, RefreshCw, Search, X } from 'lucide-react';
import { type AdminRequest, type Row, type Action, type Field, textOf, rows, row, numeric, titleCase } from './types';

export function useAdminData<T>(request: AdminRequest, path: string | null, refresh = 0) {
  const [tryAgain, setTryAgain] = useState(0);
  // A new query must not render a stale count before the fetching effect runs.
  const [settled, setSettled] = useState<{
    request: AdminRequest; path: string; refresh: number; attempt: number;
    data: T | null; error: string | null;
  } | null>(null);
  useEffect(() => {
    if (!path) return;
    const c = new AbortController();
    setSettled(null);
    const result = { request, path, refresh, attempt: tryAgain };
    void request<T>(path, { signal: c.signal }).then(data => {
      if (!c.signal.aborted) setSettled({ ...result, data, error: null });
    }).catch(err => {
      if (!c.signal.aborted) setSettled({ ...result, data: null, error: err instanceof Error ? err.message : 'Request failed' });
    });
    return () => c.abort();
  }, [request, path, refresh, tryAgain]);
  const current = path && settled?.request === request && settled.path === path &&
    settled.refresh === refresh && settled.attempt === tryAgain ? settled : null;
  return { data: current?.data ?? null, error: current?.error ?? null,
    loading: Boolean(path && !current), retry: () => setTryAgain(n => n + 1) };
}
export function SectionTitle({ title, subtitle, actions }: { title: string; subtitle?: string; actions?: ReactNode }) {
  return <header className="ac-section-title"><div><h1>{title}</h1>{subtitle && <p>{subtitle}</p>}</div>{actions && <div className="ac-title-actions">{actions}</div>}</header>;
}
export function Panel({ title, end, children, className = '' }: { title?: string; end?: ReactNode; children: ReactNode; className?: string }) {
  return <section className={`ac-panel ${className}`}>{title && <header className="ac-panel-head"><h2>{title}</h2>{end}</header>}{children}</section>;
}
export function Loading() { return <div className="ac-empty" role="status"><LoaderCircle className="ac-spin" size={20}/>Loading server data…</div>; }
export function ErrorState({ error, retry }: { error: string; retry?: () => void }) {
  return <div className="ac-alert" role="alert"><AlertCircle size={18}/><span>{error}</span>{retry && <button onClick={retry} className="ac-button small"><RefreshCw size={14}/> Retry</button>}</div>;
}
export function DataState<T>({ state, children }: { state: ReturnType<typeof useAdminData<T>>; children: (data: T) => ReactNode }) {
  return state.loading ? <Loading/> : state.error ? <ErrorState error={state.error} retry={state.retry}/> : state.data !== null ? <>{children(state.data)}</> : <div className="ac-empty">No data available.</div>;
}
export function Badge({ value, kind }: { value: unknown; kind?: string }) {
  const s = textOf(value);
  const style = kind || (/^(active|success|clear|resolved|completed|enabled|verified|yes)$/i.test(s) ? 'green' : /ban|fail|revok|rejected|suspend|denied/i.test(s) ? 'red' : /pending|open|warning|waiting|restricted|under.review/i.test(s) ? 'gold' : '');
  return <span className={`ac-badge ${style}`}>{titleCase(s)}</span>;
}
export function SearchBox({ value, onChange, placeholder = 'Search…' }: { value: string; onChange: (v: string) => void; placeholder?: string }) {
  return <label className="ac-search"><Search size={16}/><input aria-label={placeholder} placeholder={placeholder} value={value} onChange={e => onChange(e.currentTarget.value)}/></label>;
}
export type Column = { label: string; field?: string; render?: (r: Row) => ReactNode };
export function Table({ items, columns, empty = 'No records found', onSelect }: { items: Row[]; columns: Column[]; empty?: string; onSelect?: (r: Row) => void }) {
  return <div className="ac-table-wrap"><table className="ac-table"><thead><tr>{columns.map(c => <th key={c.label}>{c.label}</th>)}{onSelect && <th scope="col"><span className="ac-sr">Open</span></th>}</tr></thead><tbody>
    {items.length ? items.map((r, ix) => <tr key={String(r.id ?? ix)}>{columns.map(c => <td key={c.label}>{c.render ? c.render(r) : textOf(r[c.field || ''])}</td>)}{onSelect && <td><button aria-label={`Open ${textOf(r.displayName || r.username || r.title || r.id,'record')}`} className="ac-icon-button" onClick={() => onSelect(r)}><ChevronRight size={17}/></button></td>}</tr>) : <tr><td colSpan={columns.length+(onSelect?1:0)} className="ac-empty">{empty}</td></tr>}
  </tbody></table></div>;
}
export function Pagination({ total, page, limit, onPage }: { total: number; page: number; limit: number; onPage: (v: number) => void }) {
  if (total <= limit && page <= 1) return null;
  return <nav className="ac-pagination" aria-label="Pagination"><span>{Math.min((page-1)*limit+1,total)}–{Math.min(page*limit,total)} of {total}</span><button className="ac-icon-button" aria-label="Previous page" disabled={page<=1} onClick={() => onPage(page-1)}><ArrowLeft size={17}/></button><button className="ac-icon-button" aria-label="Next page" disabled={page*limit>=total} onClick={() => onPage(page+1)}><ArrowRight size={17}/></button></nav>;
}
export function KeyValues({ fields }: { fields: { label: string; value: ReactNode }[] }) {
  return <dl className="ac-key-values">{fields.map(f => <div key={f.label}><dt>{f.label}</dt><dd>{f.value ?? '—'}</dd></div>)}</dl>;
}
export function MetricGrid({ values, compact=false }: { compact?:boolean; values: { label: string; value: unknown; contextual?: string }[] }) {
  return <div className={`ac-metric-grid ${compact?'compact':''}`}>{values.map(m => <article key={m.label} className="ac-metric"><span>{m.label}</span><strong>{typeof m.value === 'string' ? m.value : numeric(m.value)}</strong>{m.contextual && <small>{m.contextual}</small>}</article>)}</div>;
}
export function TrendChart({ points, label, keyName }: { points: Row[]; label: string; keyName: string }) {
  const series = points.filter(r => typeof r[keyName] === 'number' && Number.isFinite(r[keyName]));
  if (!series.length) return <div className="ac-empty">{label} is not available.</div>;
  const max = Math.max(1, ...series.map(r => Number(r[keyName])));
  return <div className="ac-chart"><header><span>{label}</span><strong>{numeric(series[series.length-1][keyName])}</strong></header><div className="ac-chart-bars">{series.map((r,i) => <div className="ac-bar-wrap" key={i} title={`${textOf(r.date)} • ${numeric(r[keyName])}`}><div className="ac-bar" style={{height: `${Number(r[keyName])===0?0:Math.max(2, Number(r[keyName])/max * 100)}%`}}/></div>)}</div><footer><span>{textOf(series[0].date)}</span><span>{textOf(series[series.length-1].date)}</span></footer></div>;
}
export function ActionRow({ icon, title, subtitle, onClick, kind }: { icon: ReactNode; title: string; subtitle: string; onClick: () => void; kind?: string }) {
  return <button type="button" className="ac-action-row" onClick={onClick}><span className={`ac-action-icon ${kind??''}`}>{icon}</span><span><strong>{title}</strong><small>{subtitle}</small></span><ChevronRight size={18}/></button>;
}
export function ActionDialog({ action, close, execute }: { action: Action; close: () => void; execute: (action: Action, payload: Record<string, unknown>) => Promise<void> }) {
  const dialogRef=useRef<HTMLDivElement>(null);
  const stableIdempotency=useRef(crypto.randomUUID());
  const fields = [...(action.fields??[]), ...(action.reason === false ? [] : [{key:'reason',label:'Reason / support ticket',type:'textarea',required:true} as Field])];
  const [values, setValues] = useState<Record<string, string | string[]>>(() => Object.fromEntries(fields.map(f => [f.key, f.type==='multi'?[]:(f.initial ?? '')])));
  const [confirmed, setConfirmed] = useState(false);
  const [catalogFilter,setCatalogFilter]=useState<Record<string,string>>({});
  const [busy, setBusy] = useState(false);
  const [error,setError] = useState<string|null>(null);
  useEffect(() => {
    const prior=document.activeElement as HTMLElement|null;
    const dialog=dialogRef.current;
    if(dialog && !dialog.contains(document.activeElement)) dialog.querySelector<HTMLElement>('input,select,textarea,button')?.focus();
    const handle = (e: KeyboardEvent) => {
      if(document.querySelector('.ac-stepup'))return;
      if(e.key==='Escape' && !busy){e.preventDefault();close();}
      if(e.key==='Tab' && dialog){
        const elements=[...dialog.querySelectorAll<HTMLElement>('button:not(:disabled),input:not(:disabled),select:not(:disabled),textarea:not(:disabled),a[href]')];
        if(!elements.length)return;
        if(e.shiftKey && document.activeElement===elements[0]){e.preventDefault();elements.at(-1)?.focus();}
        else if(!e.shiftKey && document.activeElement===elements.at(-1)){e.preventDefault();elements[0].focus();}
      }
    };
    window.addEventListener('keydown',handle);
    return ()=>{window.removeEventListener('keydown',handle);if(prior?.isConnected)prior.focus();};
  },[close,busy]);
  const update=(key:string,value:string|string[])=>setValues(v=>({...v,[key]:value}));
  return <div className="ac-overlay" onClick={() => !busy && close()}><div ref={dialogRef} role="dialog" aria-modal="true" aria-labelledby="ac-action-dialog-title" className="ac-dialog" onClick={e=>e.stopPropagation()}>
    <header><div><div className="ac-eyebrow">{action.danger?'Sensitive operation':'Administrative action'}</div><h2 id="ac-action-dialog-title">{action.title}</h2></div><button aria-label="Close dialog" className="ac-icon-button" disabled={busy} onClick={close}><X size={20}/></button></header>
    <p>{action.explanation??'This change will be recorded in the administrative audit history.'}</p>
    <form onSubmit={async e=>{
      e.preventDefault();
      if (busy) return;
      if ((action.danger || action.confirmation) && !confirmed) { setError('Confirm the scope before continuing.'); return; }
      if (fields.some(f => f.required && (Array.isArray(values[f.key]) ? !(values[f.key] as string[]).length : !String(values[f.key]??'').trim()))) { setError('Complete all required fields.'); return; }
      setBusy(true); setError(null);
      try {
        const plain=Object.fromEntries(Object.entries(values).filter(([k,v])=>k==='reason'||(Array.isArray(v)?v.length:String(v).trim())));
        const payload={...action.payload,...(action.transform ? action.transform(plain):plain)};
        if(plain.reason!==undefined) payload.reason=String(plain.reason).trim();
        if(payload.idempotencyKey!==undefined)payload.idempotencyKey=stableIdempotency.current;
        await execute(action,payload);
      } catch(err){setError(err instanceof Error?err.message:'Action failed');} finally {setBusy(false);}
    }}>
      <div className="ac-field-grid">{fields.map(f=> <label key={f.key} className={`ac-field ${f.type==='textarea'||f.type==='multi'?'wide':''}`}><span>{f.label}{f.required?' *':''}</span>
        {f.type==='select' ? <select value={String(values[f.key]??'')} required={f.required} onChange={e=>update(f.key,e.currentTarget.value)}><option value="">Select…</option>{f.choices?.map(c=><option key={c.value} value={c.value}>{c.label}</option>)}</select>
        : f.type==='multi' ? <div className="ac-checkbox-list">{f.choices?.length? <><div className="ac-choose-all"><button className="ac-button small" type="button" onClick={()=>update(f.key,(f.choices??[]).map(c=>c.value))}>Select all {f.choices.length}</button><button className="ac-button small" type="button" onClick={()=>update(f.key,[])}>Clear</button><span className="ac-muted small">{(values[f.key] as string[]).length} selected</span></div><div className="ac-choose-all"><input aria-label={`Search ${f.label.toLowerCase()}`} placeholder="Filter catalogue items" value={catalogFilter[f.key]??''} onChange={e=>{const value=e.currentTarget.value;setCatalogFilter(p=>({...p,[f.key]:value}));}}/></div>{f.choices.filter(c=>c.label.toLowerCase().includes((catalogFilter[f.key]??'').toLowerCase())).map(c=><label key={c.value}><input type="checkbox" checked={(values[f.key] as string[]).includes(c.value)} onChange={e=>{const current=values[f.key] as string[];update(f.key,e.currentTarget.checked?[...current,c.value]:current.filter(v=>v!==c.value));}}/>{c.image&&<img src={c.image} alt=""/>}{c.color&&/^#[0-9a-fA-F]{6}$/.test(c.color)&&<span className="ac-relic-swatch" style={{color:c.color}}>◆</span>}{c.label}</label>)}</>:<span className="ac-muted">No eligible items returned by server.</span>}</div>
        : f.type==='textarea' ? <textarea rows={3} placeholder={f.placeholder} required={f.required} value={String(values[f.key]??'')} onChange={e=>update(f.key,e.currentTarget.value)}/>
        : <input type={f.type??'text'} autoComplete="off" placeholder={f.placeholder} min={f.min} max={f.max} required={f.required} value={String(values[f.key]??'')} onChange={e=>update(f.key,e.currentTarget.value)}/>}
      </label>)}</div>
      {(action.danger||action.confirmation) && <label className="ac-confirm"><input type="checkbox" checked={confirmed} onChange={e=>setConfirmed(e.currentTarget.checked)}/>{action.confirmation??'I confirm the selected target and consequences of this operation.'}</label>}
      {error && <ErrorState error={error}/>}
      <footer><button type="button" className="ac-button" disabled={busy} onClick={close}>Cancel</button><button type="submit" className={`ac-button ${action.danger?'danger':'primary'}`} disabled={busy}>{busy?<LoaderCircle size={17} className="ac-spin"/>:<CheckCircle2 size={16}/>}Confirm {action.danger?'action':'change'}</button></footer>
    </form>
  </div></div>;
}
