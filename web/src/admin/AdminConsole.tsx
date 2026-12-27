import { useCallback, useEffect, useRef, useState } from 'react';
import { Activity, ArrowLeft, BarChart3, ChevronLeft, ChevronRight, Crown, Flag, LayoutDashboard, LifeBuoy, LockKeyhole, LogOut, Megaphone, Settings, Shield, ShieldCheck, Swords, Users, X } from 'lucide-react';
import { useNavigate } from 'react-router-dom';
import { ApiError } from '../services/api';
import { secureAdminRequest } from '../services/adminAccess';
import { ActionDialog, ErrorState, Panel } from './primitives';
import { Players } from './Players';
import { Announcements, Audit, Bots, Games, Overview, Ratings, Reports, Settings as RemoteSettings, Support, SystemMonitoring } from './Operations';
import { row, textOf, type Action, type AdminRequest, type PrivilegedSession } from './types';
import './admin.css';

const navGroups = [
  {title:'Workspace', links:[
    {id:'overview',label:'Overview',icon:LayoutDashboard},
    {id:'players',label:'Players',icon:Users},
    {id:'reports',label:'Reports & Fair Play',icon:Flag},
    {id:'support',label:'Support tickets',icon:LifeBuoy},
  ]},
  {title:'Competition',links:[
    {id:'games',label:'Games',icon:Swords},
    {id:'ratings',label:'Ratings',icon:BarChart3},
    {id:'bots',label:'Bots & Kingdoms',icon:Crown},
  ]},
  {title:'Operations',links:[
    {id:'announcements',label:'Announcements',icon:Megaphone},
    {id:'system',label:'System monitoring',icon:Activity},
    {id:'audit',label:'Security & Audit Logs',icon:ShieldCheck},
    {id:'settings',label:'Settings',icon:Settings},
  ]},
];
const sessionDead = (e:unknown) => e instanceof ApiError &&
  (e.code === 'ADMIN_SESSION_EXPIRED' || e.code === 'ADMIN_NOT_OWNER' || e.code === 'ADMIN_SESSION_REVOKED' || e.status === 401);

function LoginCard({configured,onVerify,leave,notice}:{configured:boolean;onVerify:(code:string)=>Promise<void>;leave:()=>void;notice:string|null}){
  const [code,setCode]=useState(''), [busy,setBusy]=useState(false), [error,setError]=useState<string|null>(null);
  return <main className="ac-lock-screen"><div className="ac-lock-card">
    <img src="./brand/logo-mark.png" alt="Chess Ascendra"/>
    <div className="ac-eyebrow">ASCENDRA • OWNER CONSOLE</div>
    <h1>Verify Admin Mode</h1><p>Use your authenticator code or an unused recovery code to open the private management workspace.</p>
    {notice&&<div className="ac-notice"><LockKeyhole size={17}/>{notice}</div>}
    {!configured?<div className="ac-alert" role="alert"><Shield size={20}/>Owner access is eligible, but additional authentication is not configured on the server. Contact your deployment administrator.</div>:
      <form onSubmit={async e=>{e.preventDefault();setBusy(true);setError(null);try{await onVerify(code.trim());}catch(err){setError(err instanceof Error?err.message:'Verification failed.');}finally{setCode('');setBusy(false);}}}>
        <label className="ac-field"><span>Authenticator or recovery code</span><input type="password" name="one-time-code" autoComplete="one-time-code" autoFocus value={code} required onChange={e=>setCode(e.currentTarget.value)} maxLength={128}/></label>
        {error&&<ErrorState error={error}/>}
        <button type="submit" className="ac-button primary" disabled={busy||!code.trim()}><ShieldCheck size={18}/>{busy?'Verifying…':'Open Admin Mode'}</button>
      </form>}
    <button className="ac-button" onClick={leave}><ArrowLeft size={15}/> Back to Player Mode</button>
    <small>Administration is restricted to the verified owner. Sessions expire and require additional authentication.</small>
  </div></main>;
}
function StepUp({onVerify,onCancel}:{onVerify:(code:string)=>Promise<void>;onCancel:()=>void}){
  const [code,setCode]=useState(''),[busy,setBusy]=useState(false),[error,setError]=useState<string|null>(null);
  return <div className="ac-overlay ac-stepup" onClick={e=>e.stopPropagation()}><div className="ac-dialog" role="dialog" aria-modal="true" aria-labelledby="ac-stepup-title">
    <header><div><div className="ac-eyebrow">Additional verification</div><h2 id="ac-stepup-title">Confirm Admin Mode</h2></div><button className="ac-icon-button" disabled={busy} aria-label="Cancel authentication" onClick={onCancel}><X size={20}/></button></header>
    <p>For this sensitive change, enter a fresh authenticator code (wait for the next 30-second code if you just used one) or unused recovery code. The operation will not be submitted until verification succeeds.</p>
    <form onSubmit={async e=>{e.preventDefault();setBusy(true);setError(null);try{await onVerify(code.trim());}catch(err){setError(err instanceof Error?err.message:'Verification failed');}finally{setCode('');setBusy(false);}}}>
      <label className="ac-field"><span>Fresh verification code</span><input type="password" name="step-up-code" autoComplete="one-time-code" autoFocus required value={code} onChange={e=>setCode(e.currentTarget.value)} maxLength={128}/></label>
      {error&&<ErrorState error={error}/>}
      <footer><button type="button" className="ac-button" disabled={busy} onClick={onCancel}>Cancel</button><button className="ac-button primary" disabled={!code.trim()||busy}>{busy?'Verifying…':'Verify'}</button></footer>
    </form>
  </div></div>;
}

export default function AdminConsole({bearer,ownerName,ownerId,configured}: {bearer:string;ownerName:string;ownerId:string;configured:boolean}) {
  const navigate=useNavigate();
  const [session,setSession]=useState<PrivilegedSession|null>(null);
  const sessionRef=useRef<PrivilegedSession|null>(null);
  const requests=useRef<Promise<void>>(Promise.resolve());
  const lastActivity=useRef(Date.now());
  const stepProof=useRef<{resolve:()=>void;reject:(e:Error)=>void}|null>(null);
  const [stepUp,setStepUp]=useState(false);
  const [notice,setNotice]=useState<string|null>(null);
  const [action,setAction]=useState<Action|null>(null);
  const [screen,setScreen]=useState('overview');
  const [playerId,setPlayerId]=useState<string|null>(null);
  const [refresh,setRefresh]=useState(0);
  const [collapsed,setCollapsed]=useState(false);
  const [toast,setToast]=useState<{message:string;detail?:string}|null>(null);
  const mounted=useRef(true);
  const assignSession=(next:PrivilegedSession|null)=>{
    sessionRef.current=next;setSession(next);
  };
  const clearSensitive=useCallback((why?:string)=>{
    const current=sessionRef.current;
    sessionRef.current=null;setSession(null);setAction(null);setToast(null);
    if(why)setNotice(why);
    setScreen('overview');setPlayerId(null);setStepUp(false);
    stepProof.current?.reject(new Error('Administration has been locked.'));stepProof.current=null;
    if(current) void secureAdminRequest(bearer,'/session',{method:'DELETE',adminSession:current.sessionToken}).catch(()=>{});
  },[bearer]);
  const leave=()=>{clearSensitive();navigate('/',{replace:true});};
  useEffect(()=>{
    mounted.current=true;
    return()=>{
      mounted.current=false;
      const current=sessionRef.current;
      sessionRef.current=null;
      if(current) void secureAdminRequest(bearer,'/session',{method:'DELETE',adminSession:current.sessionToken}).catch(()=>{});
      stepProof.current?.reject(new Error('Admin Mode closed.'));stepProof.current=null;
    };
  },[bearer]);
  useEffect(()=>{
    if (!session) return;
    const mark=()=>{lastActivity.current=Date.now();};
    const events=['keydown','pointerdown','wheel'] as const;
    for(const event of events) window.addEventListener(event,mark,{passive:true});
    const i=setInterval(()=>{
      const current=sessionRef.current;
      if(!current)return;
      if(Date.now()-lastActivity.current>=Math.min(900,current.idleTimeoutSeconds||900)*1000||Date.now()>=Date.parse(current.expiresAt)){
        clearSensitive('Admin Mode locked after inactivity or session expiry. Verify again to continue.');
      }
    },1000);
    return ()=>{clearInterval(i);for(const event of events)window.removeEventListener(event,mark);};
  },[!!session,clearSensitive]);
  useEffect(()=>{if(!toast)return;const t=setTimeout(()=>setToast(null),9000);return()=>clearTimeout(t);},[toast]);
  const verify=async(code:string)=>{
    const result=await secureAdminRequest<PrivilegedSession>(bearer,'/session',{method:'POST',body:{code}});
    if (!result.sessionToken||!Number.isFinite(Date.parse(result.expiresAt))||!Number.isFinite(Date.parse(result.stepUpExpiresAt))) throw new Error('The server returned an incomplete privileged session.');
    if(!mounted.current){void secureAdminRequest(bearer,'/session',{method:'DELETE',adminSession:result.sessionToken}).catch(()=>{});return;}
    assignSession(result);lastActivity.current=Date.now();setNotice(null);setRefresh(v=>v+1);
  };
  const request=useCallback<AdminRequest>(async(path,opts={})=>{
    // A small sequential request queue avoids concurrent last-activity updates
    // for one privileged session and protects constrained database capacity.
    // Revocation remains authoritative; never retry a rejected auth request.
    const expected=sessionRef.current?.sessionToken;
    const run=async()=>{
      if(opts.signal?.aborted)throw new DOMException('Aborted','AbortError');
      const current=sessionRef.current;
      if(!current || current.sessionToken!==expected)throw new Error('Admin Mode is locked.');
      try {
        const result=await secureAdminRequest<any>(bearer,path,{...opts,adminSession:current.sessionToken});
        if(sessionRef.current?.sessionToken!==current.sessionToken)throw new Error('The session was locked before this request completed.');
        return result;
      }catch(e){if(sessionDead(e))clearSensitive('Your administrative session has expired or been revoked. Verify again.');throw e;}
    };
    const result=requests.current.then(run);
    requests.current=result.then(()=>undefined,()=>undefined);
    return result;
  },[bearer,clearSensitive]);
  const requireStepUp=()=>{
    if(stepProof.current)return Promise.reject(new Error('Verification is already pending.'));
    setStepUp(true);
    return new Promise<void>((resolve,reject)=>{stepProof.current={resolve,reject};});
  };
  const verifyStep=async(code:string)=>{
    await requests.current;
    const current=sessionRef.current;
    if(!current)throw new Error('Your administrative session has expired.');
    try {
      const result=await secureAdminRequest<{stepUpExpiresAt:string}>(bearer,'/session/step-up',{method:'POST',body:{code},adminSession:current.sessionToken});
      if(!result.stepUpExpiresAt||Date.parse(result.stepUpExpiresAt)<=Date.now())throw new Error('Server did not confirm fresh authentication.');
      if(sessionRef.current?.sessionToken!==current.sessionToken)throw new Error('Session closed during verification.');
      assignSession({...current,stepUpExpiresAt:result.stepUpExpiresAt});
      setStepUp(false);stepProof.current?.resolve();stepProof.current=null;
    }catch(err){
      if(err instanceof ApiError && (err.code==='ADMIN_SESSION_EXPIRED'||err.code==='ADMIN_NOT_OWNER')) clearSensitive('Your privileged session is no longer valid.');
      throw err;
    }
  };
  const cancelStep=()=>{setStepUp(false);stepProof.current?.reject(new Error('Verification cancelled. No change submitted.'));stepProof.current=null;};
  async function execute(a:Action,payload:Record<string,unknown>){
    if(!sessionRef.current)throw new Error('Administration is locked.');
    if(Date.parse(sessionRef.current.stepUpExpiresAt)<Date.now()+1500)await requireStepUp();
    let result:unknown;
    const submit=()=>request(a.path,{method:a.method??'POST',body:payload});
    try {result=await submit();}catch(err){
      // The server rejected the request before performing the sensitive operation.
      if(err instanceof ApiError && err.code==='ADMIN_STEP_UP_REQUIRED'){
        await requireStepUp();result=await submit();
      } else throw err;
    }
    if(!sessionRef.current) throw new Error('Session closed. Verify the audit log to check the result.');
    const response=row(result);
    if(response.success===false||response.ok===false) throw new Error(textOf(response.error,'The server could not perform this action.'));
    if(a.path.includes('password-reset')){
      const accepted=response.status==='provider_accepted';
      setToast({message:accepted?'Email provider accepted the reset message.':'Password reset request processed; delivery not confirmed.',detail:accepted?'Mailbox receipt is not verified.':'Check delivery configuration and recovery history; do not assume a link was sent.'});
    } else if(a.path.endsWith('/recovery')){
      setToast({message:'Recovery case submitted.',detail:'The email address was not directly changed.'});
    } else if(a.path==='/system/maintenance'&&payload.preview===true){
      setToast({message:'Cleanup preview returned; no records deleted.',detail:typeof response.count==='number'?`${response.count} eligible records`:typeof response.expiredCount==='number'?`${response.expiredCount} expired challenges`:'See server metrics for available counts.'});
    } else setToast({message:'Server confirmed the administrative action.'});
    setAction(null);setRefresh(v=>v+1);a.onSuccess?.(result);
  }
  const openPlayer=(id:string)=>{if(!id)return;setPlayerId(id);setScreen('players');};
  const props={request,refresh,openAction:(next:Action)=>{setToast(null);setAction(next);},openPlayer,ownerId};
  const selected=navGroups.flatMap(g=>g.links).find(l=>l.id===screen);
  if(!session)return <div className="ac-shell ac-locked"><LoginCard configured={configured} onVerify={verify} leave={leave} notice={notice}/></div>;
  return <div className={`ac-shell ${collapsed?'ac-collapsed':''}`}>
    <aside className="ac-sidebar" aria-label="Owner console navigation">
      <div className="ac-brand"><img src="./brand/logo-mark.png" alt=""/><div><strong>ASCENDRA</strong><small>Owner console</small></div></div>
      <nav>{navGroups.map(g=><div key={g.title}><div className="ac-nav-group">{g.title}</div>{g.links.map(link=><button className={`ac-nav-link ${screen===link.id?'active':''}`} aria-current={screen===link.id?'page':undefined} title={link.label} key={link.id} onClick={()=>{setScreen(link.id);if(link.id!=='players')setPlayerId(null);}}><link.icon size={19}/><span>{link.label}</span></button>)}</div>)}</nav>
      <div className="ac-sidebar-bottom">
        <button className="ac-nav-link" onClick={leave} title="Switch to Player Mode"><LogOut size={19}/><span>Player Mode</span></button>
        <div className="ac-owner"><span className="ac-avatar av-2">{ownerName.slice(0,2).toUpperCase()}</span><div><strong>{ownerName}</strong><small>Owner</small></div></div>
      </div>
    </aside>
    <main className="ac-main">
      <header className="ac-topbar"><div className="ac-breadcrumb"><button className="ac-icon-button" aria-label={collapsed?'Expand sidebar':'Collapse sidebar'} onClick={()=>setCollapsed(v=>!v)}>{collapsed?<ChevronRight size={18}/>:<ChevronLeft size={18}/>}</button><span>Admin console</span><span>/</span><strong>{selected?.label}</strong></div><div className="ac-flex"><span className="ac-session-pill"><i/>Verified session</span><button className="ac-button small" onClick={()=>clearSensitive('Admin Mode locked.')}><LockKeyhole size={16}/> Lock</button><button className="ac-button small" onClick={leave}><LogOut size={16}/> Player Mode</button></div></header>
      <div className="ac-content">
        {screen==='overview'?<Overview {...props}/>:screen==='players'?<Players {...props} initialPlayer={playerId}/>:screen==='games'?<Games {...props}/>:screen==='ratings'?<Ratings {...props}/>:screen==='bots'?<Bots {...props}/>:screen==='reports'?<Reports {...props}/>:screen==='support'?<Support {...props}/>:screen==='announcements'?<Announcements {...props}/>:screen==='system'?<SystemMonitoring {...props}/>:screen==='audit'?<Audit {...props}/>:<RemoteSettings {...props}/>}
      </div>
      <footer className="ac-footer">Owner console · Administrative changes are audited. Access is protected by server authorization and additional verification.</footer>
    </main>
    {action&&<ActionDialog key={action.title+'|'+action.path} action={action} close={()=>setAction(null)} execute={execute}/>}
    {stepUp&&<StepUp onVerify={verifyStep} onCancel={cancelStep}/>}
    {toast&&<div className="ac-toast" role="status"><ShieldCheck size={21}/><div><strong>{toast.message}</strong>{toast.detail&&<small>{toast.detail}</small>}</div><button className="ac-icon-button" aria-label="Dismiss status" onClick={()=>setToast(null)}><X size={18}/></button></div>}
  </div>;
}
