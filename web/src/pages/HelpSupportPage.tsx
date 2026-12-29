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
  const [replyDrafts,setReplyDrafts]=useState<Record<string,string>>({});
  const [replyErrors,setReplyErrors]=useState<Record<string,string>>({});
  const [pendingReplies,setPendingReplies]=useState<Set<string>>(new Set());
  const pendingReplyIds=useRef(new Set<string>());
  const [createBusy,setCreateBusy]=useState(false);
  const createPending=useRef(false);
  const reply=detail ? replyDrafts[detail.id] ?? '' : '';
  const replyBusy=detail ? pendingReplies.has(detail.id) : false;
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState<string|null>(null);
  const [loaded,setLoaded]=useState(false);
  const [listError,setListError]=useState<string|null>(null);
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
  const active=useRef(true);
  const ticketGeneration=useRef(0);
  const selectedTicket=useRef<string|null>(null);
  useEffect(()=>{
    active.current=true;
    return()=>{active.current=false; ticketGeneration.current++;};
  },[]);
  useEffect(()=>{
    let cancelled=false;
    setLoaded(false);setListError(null);setItems([]);
    if(!user?.id)return;
    apiRequest<{items:Ticket[];total:number}>(`/api/v1/support/tickets?page=${page}&limit=20`).then(data=>{
      if(!cancelled){setItems(data.items??[]);setTotal(data.total??0);setLoaded(true);}
    }).catch(e=>{if(!cancelled){setListError(errorText(e));setLoaded(true);}});
    return()=>{cancelled=true;};
  },[user?.id,page,reload]);

  function ownsView(generation:number, id:string|null) {
    return active.current && generation===ticketGeneration.current && selectedTicket.current===id;
  }
  function startCreating() {
    ticketGeneration.current++;
    selectedTicket.current=null;
    setCreating(true);setDetail(null);setBusy(false);setError(null);
  }
  async function openTicket(id:string) {
    const generation=++ticketGeneration.current;
    selectedTicket.current=id;
    // Hide the old reply form while the new ticket loads.
    setCreating(false);setDetail(null);setBusy(true);setError(null);
    try {
      const ticket=await apiRequest<TicketDetail>(`/api/v1/support/tickets/${encodeURIComponent(id)}`);
      if(ownsView(generation,id))setDetail(ticket);
    }catch(e){if(ownsView(generation,id))setError(errorText(e));}
    finally{if(ownsView(generation,id))setBusy(false);}
  }
  function refreshTickets() {
    setReload(v=>v+1);
    const id=selectedTicket.current;
    if(id)void openTicket(id);
  }
  async function createTicket(e:React.FormEvent) {
    e.preventDefault();
    if(createPending.current)return;
    const generation=ticketGeneration.current;
    createPending.current=true;setCreateBusy(true);setError(null);
    const submitted={subject,category,message,matchId};
    try {
      const data=await apiRequest<Ticket>('/api/v1/support/tickets',{method:'POST',body:{subject:submitted.subject.trim(),category:submitted.category,message:submitted.message.trim(),...(submitted.matchId.trim()?{matchId:submitted.matchId.trim()}:{})}});
      if(!active.current)return;
      // A delayed creation must not replace the user's newly opened view.
      setReload(v=>v+1);
      setSubject(v=>v===submitted.subject?'':v);
      setMessage(v=>v===submitted.message?'':v);
      setMatchId(v=>v===submitted.matchId?'':v);
      if(ownsView(generation,null)){
        setPage(1);
        await openTicket(data.id);
      }
    }catch(e){if(ownsView(generation,null))setError(errorText(e));}
    finally{
      createPending.current=false;
      if(active.current)setCreateBusy(false);
    }
  }
  function updateReply(id:string, value:string) {
    setReplyDrafts(previous=>({...previous,[id]:value}));
  }
  async function sendReply(e:React.FormEvent) {
    e.preventDefault();
    if(!detail || !reply.trim() || selectedTicket.current!==detail.id)return;
    const id=detail.id;
    if(pendingReplyIds.current.has(id))return;
    const submitted=reply;
    pendingReplyIds.current.add(id);
    setPendingReplies(new Set(pendingReplyIds.current));
    setReplyErrors(previous=>({...previous,[id]:''}));
    let posted=false;
    try {
      await apiRequest(`/api/v1/support/tickets/${encodeURIComponent(id)}/replies`,{method:'POST',body:{message:submitted.trim()}});
      posted=true;
      if(!active.current)return;
      // Preserve any new draft typed after sending; never clear another ticket.
      setReplyDrafts(previous=>previous[id]===submitted ? {...previous,[id]:''} : previous);
      setReload(v=>v+1);
      if(selectedTicket.current!==id)return;
      // Also supersede a GET started when the user returned to this ticket.
      const generation=++ticketGeneration.current;
      try {
        const updated=await apiRequest<TicketDetail>(`/api/v1/support/tickets/${encodeURIComponent(id)}`);
        if(ownsView(generation,id))setDetail(updated);
      }catch(e){
        if(ownsView(generation,id))setError('Reply sent. Refresh the ticket to view it.');
        throw e;
      }finally{
        if(ownsView(generation,id))setBusy(false);
      }
    }catch(e){
      if(active.current)setReplyErrors(previous=>({...previous,[id]:posted?'Reply sent. Refresh the ticket to view it.':errorText(e)}));
    }finally{
      pendingReplyIds.current.delete(id);
      if(active.current)setPendingReplies(new Set(pendingReplyIds.current));
    }
  }
  return <section className="phase12-support">
    <header><div><span className="support-overline"><LifeBuoy size={16}/> PLAYER SUPPORT</span><h1>Help &amp; Support</h1><p>Get help with your account, games, rewards or technical issues.</p></div>
      {user && <button className="support-primary" onClick={startCreating}><Plus size={18}/> New ticket</button>}
    </header>
    {loading ? <div className="support-card">Loading account…</div> : !user ? <div className="support-card"><div className="support-empty"><LifeBuoy size={32}/><h2>Sign in to contact support</h2><p>Tickets are private and linked to your account.</p><Link className="support-primary" to="/login">Sign in</Link><button type="button" className="support-icon" onClick={()=>setAppealOpen(v=>!v)} aria-expanded={appealOpen}>Can't sign in because of a restriction? Appeal it.</button><Link to="/help">Read help and policies</Link></div>{appealOpen&&<form className="support-form" onSubmit={sendAppeal} style={{maxWidth:560,margin:'0 auto 18px'}}>
      <h2>Appeal an account restriction</h2><p className="support-muted">Authenticate your own account to submit an appeal. Your password is verified only and is not saved in the ticket. Do not put credentials in the explanation.</p>
      {appealResult&&<div role="status" className="support-message">{appealResult}</div>}{error&&<div className="support-error" role="alert">{error}</div>}
      <label>Account email<input required type="email" autoComplete="username" value={appealEmail} onChange={e=>setAppealEmail(e.target.value)}/></label>
      <label>Account password<input required type="password" autoComplete="current-password" value={appealPassword} onChange={e=>setAppealPassword(e.target.value)}/></label>
      <label>Explain why the restriction should be reviewed<textarea required minLength={10} maxLength={4000} rows={5} value={appealStatement} onChange={e=>setAppealStatement(e.target.value)}/></label>
      <button type="submit" className="support-primary" disabled={busy}>Submit appeal</button></form>}</div> :
      <div className="support-grid">
        <aside className="support-card"><div className="support-card-heading"><h2>Your tickets</h2><button className="support-icon" onClick={refreshTickets} aria-label="Refresh tickets"><RefreshCw size={16}/></button></div>
          {!loaded && <p role="status">Loading tickets…</p>}
          {listError && <div className="support-error" role="alert">{listError}</div>}
          {loaded&&!items.length&&!listError && <div className="support-empty"><MessageSquare size={26}/><p>No tickets yet.</p></div>}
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
            <button className="support-primary" disabled={createBusy} type="submit"><Send size={16}/>{createBusy?'Submitting…':'Submit ticket'}</button>
          </form>:detail?<div className="support-detail"><div className="support-card-heading"><div><h2>{detail.subject}</h2><p className="support-muted">Ticket {detail.id.slice(0,8).toUpperCase()} · {categories[detail.category]??pretty(detail.category)}</p></div><span className="support-status">{detail.status==='resolved'&&<CheckCircle2 size={14}/>} {pretty(detail.status)}</span></div>
            <div className="support-thread">{detail.messages.map(m=><div key={m.id} className={'support-message '+(m.actorId===user.id?'mine':'')}><small>{m.actorId===user.id?'You':'Ascendra Support'} · {date(m.createdAt)}</small><p>{m.body}</p></div>)}</div>
            {replyErrors[detail.id]&&<div className="support-error" role="alert">{replyErrors[detail.id]}</div>}
            {detail.status!=='closed'&&<form className="support-form" onSubmit={sendReply}><label>Reply<textarea required rows={4} maxLength={4000} value={reply} onChange={e=>updateReply(detail.id,e.target.value)}/></label><button disabled={replyBusy||!reply.trim()} className="support-primary"><Send size={16}/> {replyBusy?'Sending…':'Send reply'}</button></form>}
          </div>:busy?<p role="status">Loading ticket…</p>:<div className="support-empty"><MessageSquare size={34}/><h2>How can we help?</h2><p>Select an existing ticket or create a new one.</p><button className="support-primary" onClick={startCreating}><Plus size={16}/> Create ticket</button></div>}
        </main>
      </div>}
    <EmailChangePanel />
    <p className="support-muted"><Link to="/help">General help</Link> · <Link to="/legal/privacy_policy">Privacy policy</Link></p>
  </section>;
}
