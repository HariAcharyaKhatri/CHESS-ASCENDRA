import React, { useEffect, useRef, useState } from 'react';
import { Link } from 'react-router-dom';
import { AlertCircle, CheckCircle2, ChevronRight, LifeBuoy, MessageSquare, Plus, RefreshCw, Send } from 'lucide-react';
import { useAuth } from '../services/authContext';
import { apiRequest } from '../services/api';
import { EmailChangePanel } from '../components/EmailChangePanel';
import './support.css';

const categories = {
  account_recovery:'Account recovery', lost_progression:'Lost Kingdom progression', missing_rewards:'Missing rewards',
  incorrect_rating:'Incorrect rating change', game_crash:'Game crash', matchmaking:'Matchmaking', voice_chess:'Voice Chess',
  player_report:'Player report', ban_appeal:'Restriction appeal', other:'Other',
};
type Category = keyof typeof categories;
interface Ticket {
  id:string;userId:string;subject:string;category:Category;priority:string;status:string;matchId:string|null;createdAt:string;updatedAt:string;
}
interface TicketDetail extends Ticket {messages:Array<{id:string;actorId:string;body:string;createdAt:string}>}
const pretty=(v:string)=>v.replaceAll('_',' ').replace(/^./,m=>m.toUpperCase());
const date=(v:string)=>new Date(v).toLocaleString(undefined,{dateStyle:'medium',timeStyle:'short'});
const errorText=(e:unknown)=>e instanceof Error?e.message:'Unable to complete the request. Please retry.';

export function HelpSupportPage() {
  const {user}=useAuth();
  return <HelpSupportContent key={user?.id ?? 'guest'}/>;
}
function HelpSupportContent() {
  const {user,loading}=useAuth();
  const [items,setItems]=useState<Ticket[]>([]);
  const [total,setTotal]=useState(0);
  const [page,setPage]=useState(1);
  const [detail,setDetail]=useState<TicketDetail|null>(null);
  const [creating,setCreating]=useState(false);
  const [subject,setSubject]=useState('');
  const [category,setCategory]=useState<Category>('other');
  const [message,setMessage]=useState('');
  const [matchId,setMatchId]=useState('');
  const [reply,setReply]=useState('');
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState<string|null>(null);
  const [loaded,setLoaded]=useState(false);
  const [reload,setReload]=useState(0);
  const [appealOpen,setAppealOpen]=useState(false);
  const [appealEmail,setAppealEmail]=useState('');
  const [appealPassword,setAppealPassword]=useState('');
  const [appealStatement,setAppealStatement]=useState('');
  const [appealResult,setAppealResult]=useState<string|null>(null);
  async function sendAppeal(e:React.FormEvent) {
    e.preventDefault();setBusy(true);setError(null);setAppealResult(null);
    try {
      const result=await apiRequest<{message:string}>('/api/v1/support/appeal',{method:'POST',auth:false,
        body:{email:appealEmail.trim(),password:appealPassword,statement:appealStatement.trim()}});
      setAppealResult(result.message);setAppealStatement('');
    }catch(e){setError(errorText(e));}
    finally{setBusy(false);setAppealPassword('');}
  }
  useEffect(()=>{
    let cancelled=false;
    setLoaded(false);setError(null);setItems([]);setDetail(null);
    if(!user?.id)return;
    apiRequest<{items:Ticket[];total:number}>(`/api/v1/support/tickets?page=${page}&limit=20`).then(data=>{
      if(!cancelled){setItems(data.items??[]);setTotal(data.total??0);setLoaded(true);}
    }).catch(e=>{if(!cancelled){setError(errorText(e));setLoaded(true);}});
    return()=>{cancelled=true;};
  },[user?.id,page,reload]);
  const ticketGeneration=useRef(0);
  async function openTicket(id:string) {
    const generation=++ticketGeneration.current;
    setCreating(false);setBusy(true);setError(null);
    try{const ticket=await apiRequest<TicketDetail>(`/api/v1/support/tickets/${encodeURIComponent(id)}`);if(generation===ticketGeneration.current)setDetail(ticket);}
    catch(e){if(generation===ticketGeneration.current)setError(errorText(e));}
    finally{if(generation===ticketGeneration.current)setBusy(false);}
  }
  async function createTicket(e:React.FormEvent) {
    e.preventDefault();setBusy(true);setError(null);
    try {
      const data=await apiRequest<Ticket>('/api/v1/support/tickets',{method:'POST',body:{subject:subject.trim(),category,message:message.trim(),...(matchId.trim()?{matchId:matchId.trim()}:{})}});
      setCreating(false);setSubject('');setMessage('');setMatchId('');
      const list=await apiRequest<{items:Ticket[];total:number}>('/api/v1/support/tickets?page=1&limit=20');
      setPage(1);setItems(list.items);setTotal(list.total);setLoaded(true);
      setDetail(await apiRequest<TicketDetail>(`/api/v1/support/tickets/${data.id}`));
    } catch(e){setError(errorText(e));} finally{setBusy(false);}
  }
  async function sendReply(e:React.FormEvent) {
    e.preventDefault();
    if(!detail || !reply.trim())return;
    setBusy(true);setError(null);
    try {
      await apiRequest(`/api/v1/support/tickets/${detail.id}/replies`,{method:'POST',body:{message:reply.trim()}});
      setReply('');
      setDetail(await apiRequest<TicketDetail>(`/api/v1/support/tickets/${detail.id}`));
    }catch(e){setError(errorText(e));}finally{setBusy(false);}
  }
  return <section className="phase12-support">
    <header><div><span className="support-overline"><LifeBuoy size={16}/> PLAYER SUPPORT</span><h1>Help &amp; Support</h1><p>Get help with your account, games, rewards or technical issues.</p></div>
      {user && <button className="support-primary" onClick={()=>{setCreating(true);setDetail(null);setError(null);}}><Plus size={18}/> New ticket</button>}
    </header>
    {loading ? <div className="support-card">Loading account…</div> : !user ? <div className="support-card"><div className="support-empty"><LifeBuoy size={32}/><h2>Sign in to contact support</h2><p>Tickets are private and linked to your account.</p><Link className="support-primary" to="/login">Sign in</Link><button type="button" className="support-icon" onClick={()=>setAppealOpen(v=>!v)} aria-expanded={appealOpen}>Can't sign in because of a restriction? Appeal it.</button><Link to="/help">Read help and policies</Link></div>{appealOpen&&<form className="support-form" onSubmit={sendAppeal} style={{maxWidth:560,margin:'0 auto 18px'}}>
      <h2>Appeal an account restriction</h2><p className="support-muted">Authenticate your own account to submit an appeal. Your password is verified only and is not saved in the ticket. Do not put credentials in the explanation.</p>
      {appealResult&&<div role="status" className="support-message">{appealResult}</div>}{error&&<div className="support-error" role="alert">{error}</div>}
      <label>Account email<input required type="email" autoComplete="username" value={appealEmail} onChange={e=>setAppealEmail(e.target.value)}/></label>
      <label>Account password<input required type="password" autoComplete="current-password" value={appealPassword} onChange={e=>setAppealPassword(e.target.value)}/></label>
      <label>Explain why the restriction should be reviewed<textarea required minLength={10} maxLength={4000} rows={5} value={appealStatement} onChange={e=>setAppealStatement(e.target.value)}/></label>
      <button type="submit" className="support-primary" disabled={busy}>Submit appeal</button></form>}</div> :
      <div className="support-grid">
        <aside className="support-card"><div className="support-card-heading"><h2>Your tickets</h2><button className="support-icon" onClick={()=>setReload(v=>v+1)} aria-label="Refresh tickets"><RefreshCw size={16}/></button></div>
          {!loaded&&!error && <p>Loading tickets…</p>}
          {loaded&&!items.length&&!error && <div className="support-empty"><MessageSquare size={26}/><p>No tickets yet.</p></div>}
          {items.map(t=><button key={t.id} className={'support-ticket '+(detail?.id===t.id?'active':'')} onClick={()=>void openTicket(t.id)}><div><strong>{t.subject}</strong><small>{pretty(t.status)} · {categories[t.category]??pretty(t.category)}</small></div><ChevronRight size={16}/></button>)}
          {total>20&&<div className="support-pagination"><button disabled={page===1} onClick={()=>setPage(p=>p-1)}>Previous</button><span>{page} / {Math.ceil(total/20)}</span><button disabled={page*20>=total} onClick={()=>setPage(p=>p+1)}>Next</button></div>}
        </aside>
        <main className="support-card">
          {error&&<div className="support-error" role="alert"><AlertCircle size={18}/>{error}</div>}
          {creating?<form onSubmit={createTicket} className="support-form"><h2>Create support ticket</h2>
            <label>Category<select value={category} onChange={e=>setCategory(e.target.value as Category)}>{Object.entries(categories).map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></label>
            <label>Subject<input required minLength={3} maxLength={140} value={subject} onChange={e=>setSubject(e.target.value)}/></label>
            <label>Match ID (optional)<input value={matchId} onChange={e=>setMatchId(e.target.value)} placeholder="Match UUID, if relevant"/></label>
            <label>What happened?<textarea required minLength={5} maxLength={4000} rows={6} value={message} onChange={e=>setMessage(e.target.value)} placeholder="Describe the problem and how to reproduce it."/></label>
            <p className="support-muted">Never include passwords, security codes, tokens or unrelated personal information.</p>
            <button className="support-primary" disabled={busy} type="submit"><Send size={16}/>{busy?'Submitting…':'Submit ticket'}</button>
          </form>:detail?<div className="support-detail"><div className="support-card-heading"><div><h2>{detail.subject}</h2><p className="support-muted">Ticket {detail.id.slice(0,8).toUpperCase()} · {categories[detail.category]??pretty(detail.category)}</p></div><span className="support-status">{detail.status==='resolved'&&<CheckCircle2 size={14}/>} {pretty(detail.status)}</span></div>
            <div className="support-thread">{detail.messages.map(m=><div key={m.id} className={'support-message '+(m.actorId===user.id?'mine':'')}><small>{m.actorId===user.id?'You':'Ascendra Support'} · {date(m.createdAt)}</small><p>{m.body}</p></div>)}</div>
            {detail.status!=='closed'&&<form className="support-form" onSubmit={sendReply}><label>Reply<textarea required rows={4} maxLength={4000} value={reply} onChange={e=>setReply(e.target.value)}/></label><button disabled={busy||!reply.trim()} className="support-primary"><Send size={16}/> {busy?'Sending…':'Send reply'}</button></form>}
          </div>:<div className="support-empty"><MessageSquare size={34}/><h2>How can we help?</h2><p>Select an existing ticket or create a new one.</p><button className="support-primary" onClick={()=>setCreating(true)}><Plus size={16}/> Create ticket</button></div>}
        </main>
      </div>}
    <EmailChangePanel />
    <p className="support-muted"><Link to="/help">General help</Link> · <Link to="/legal/privacy_policy">Privacy policy</Link></p>
  </section>;
}
