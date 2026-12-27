import React,{useEffect,useState} from 'react';
import { KeyRound, MailCheck, ShieldCheck } from 'lucide-react';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';
import { useNavigate } from 'react-router-dom';

interface CaseRow { id:string;newEmail:string|null;status:string;expiresAt:string|null;providerStatus?:string|null;previousNoticeStatus?:string|null }
const terminal=new Set(['completed','cancelled','expired','closed','rejected']);
export function EmailChangePanel() {
  const {user,logout}=useAuth();
  const nav=useNavigate();
  const [items,setItems]=useState<CaseRow[]>([]);
  const [available,setAvailable]=useState(false);
  const [caseId,setCaseId]=useState<string|null>(null);
  const [password,setPassword]=useState('');
  const [token,setToken]=useState('');
  const [busy,setBusy]=useState(false);
  const [message,setMessage]=useState<string|null>(null);
  const [error,setError]=useState<string|null>(null);
  const [authorized,setAuthorized]=useState(false);
  async function refresh() {
    const data=await apiRequest<{available:boolean;items:CaseRow[]}>('/api/v1/account/email-change');
    setItems(data.items??[]);setAvailable(data.available);
  }
  useEffect(()=>{
    let cancelled=false;setItems([]);setCaseId(null);setPassword('');setToken('');setAuthorized(false);setError(null);setMessage(null);
    if(!user?.id||user.isGuest)return;
    apiRequest<{available:boolean;items:CaseRow[]}>('/api/v1/account/email-change').then(data=>{
      if(!cancelled){setItems(data.items??[]);setAvailable(data.available);}
    }).catch(()=>{/* on older backend no recovery UI; never invent cases */});
    return()=>{cancelled=true;};
  },[user?.id,user?.isGuest]);
  if(!user||user.isGuest)return null;
  const active=items.filter(c=>!terminal.has(c.status));
  if(!active.length&&!message)return null;
  const selected=active.find(c=>c.id===caseId);
  const authorize=async(e:React.FormEvent)=>{
    e.preventDefault();if(!selected?.newEmail)return;
    setBusy(true);setError(null);setMessage(null);
    try{
      await apiRequest(`/api/v1/account/email-change/${selected.id}/authorize`,{method:'POST',body:{currentPassword:password,newEmail:selected.newEmail}});
      setAuthorized(true);setMessage('The verification email was accepted by the delivery provider. Check the new mailbox and enter the code.');await refresh();
    }catch(e){setError(e instanceof Error?e.message:'Could not send verification.');}
    finally{setPassword('');setBusy(false);}
  };
  const confirm=async(e:React.FormEvent)=>{
    e.preventDefault();if(!selected)return;
    setBusy(true);setError(null);setMessage(null);
    try{
      const out=await apiRequest<{status:string;previousNoticeStatus?:string}>(
        `/api/v1/account/email-change/${selected.id}/confirm`,{method:'POST',body:{token:token.trim()}});
      if(out.status!=='completed')throw new Error('The change has not completed.');
      logout();
      nav('/login?emailChanged=1'+(out.previousNoticeStatus!=='provider_accepted'?'&noticeUnavailable=1':''),{replace:true});
    }catch(e){setError(e instanceof Error?e.message:'Could not verify the email.');}
    finally{setToken('');setBusy(false);}
  };
  return <section className="support-card" style={{marginTop:18}} aria-label="Verified email recovery">
    <div className="support-card-heading"><div><h2 style={{display:'flex',gap:9,alignItems:'center'}}><ShieldCheck size={20}/> Verified email recovery</h2>
      <p className="support-muted">Only you can prove account control and confirm the new mailbox.</p></div></div>
    {!available&&<div className="support-error">Email delivery is not configured. Your address will not change until verification is available.</div>}
    {active.map(c=><button className={'support-ticket '+(c.id===caseId?'active':'')} key={c.id} onClick={()=>{setCaseId(c.id);setAuthorized(false);setPassword('');setToken('');setMessage(null);setError(null);}}>
      <div><strong>{c.newEmail??'New address not yet specified'}</strong><small>{c.status.replaceAll('_',' ')}</small></div><KeyRound size={16}/></button>)}
    {message&&<p role="status" className="support-message">{message}</p>}{error&&<div role="alert" className="support-error">{error}</div>}
    {selected&&!selected.newEmail&&<p className="support-muted">This recovery case is waiting for identity review. No address has been changed.</p>}
    {selected?.newEmail&&available&&<div style={{display:'grid',gap:18,marginTop:14}}>
      <form className="support-form" onSubmit={authorize}><label>Confirm current password<input type="password" autoComplete="current-password" required value={password} onChange={e=>setPassword(e.target.value)}/></label>
        <button className="support-primary" type="submit" disabled={busy}><MailCheck size={16}/>{authorized?'Send a fresh verification email':'Send verification to new email'}</button></form>
      <form className="support-form" onSubmit={confirm}><label>New email verification code<input type="text" autoComplete="one-time-code" required value={token} onChange={e=>setToken(e.target.value)}/></label>
        <p className="support-muted">This changes your sign-in email only after the code is verified and invalidates existing sessions.</p>
        <button className="support-primary" type="submit" disabled={busy||!token.trim()}>Verify and change email</button></form>
    </div>}
  </section>;
}
