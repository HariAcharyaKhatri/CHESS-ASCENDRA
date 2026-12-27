import React, { useEffect, useState } from 'react';
import { Link, useLocation } from 'react-router-dom';
import { Info, X } from 'lucide-react';
import { apiRequest } from '../services/api';
import { useAuth } from '../services/authContext';

interface Notice {id:string;title:string;message:string;type:string;internalLink:string|null}
interface Settings {maintenanceMode?:boolean;optionalUpdateNotice?:string|null}
export function Phase12Notice() {
  const {user}=useAuth();const {pathname}=useLocation();
  const [notices,setNotices]=useState<Notice[]>([]);const [settings,setSettings]=useState<Settings>({});
  const [dismissed,setDismissed]=useState<Set<string>>(()=>new Set());
  useEffect(()=>{setDismissed(new Set());},[user?.id]);
  useEffect(()=>{
    let cancelled=false;
    const refresh=async()=>{
      const results=await Promise.allSettled([apiRequest<{items:Notice[]}>('/api/v1/announcements?platform=web'),
        apiRequest<{settings:Settings}>('/api/v1/app-controls',{auth:false})]);
      if(cancelled)return;
      if(results[0].status==='fulfilled')setNotices(results[0].value.items??[]);
      if(results[1].status==='fulfilled')setSettings(results[1].value.settings??{});
    };
    void refresh();const timer=setInterval(()=>{if(document.visibilityState==='visible')void refresh();},120000);
    return()=>{cancelled=true;clearInterval(timer);};
  },[user?.id]);
  // Never displace the board or game controls during active gameplay.
  if(!['/','/settings','/support','/help','/download'].includes(pathname))return null;
  const visible=notices.filter(n=>!dismissed.has(n.id)).slice(0,3);
  const noticeStyle:React.CSSProperties={display:'flex',gap:12,alignItems:'flex-start',padding:'13px 16px',margin:'8px 0',border:'1px solid rgba(90,208,171,.32)',borderRadius:10,background:'rgba(44,160,125,.1)'};
  return <>
    {settings.maintenanceMode&&<div role="status" style={noticeStyle}><Info size={20}/><div><strong>Maintenance mode</strong><div>New online games are temporarily unavailable. Existing games can finish normally.</div></div></div>}
    {settings.optionalUpdateNotice&&<div role="status" style={noticeStyle}><Info size={20}/><div><strong>Update notice</strong><div>{settings.optionalUpdateNotice}</div></div></div>}
    {visible.map(n=><div key={n.id} role="status" style={noticeStyle}><Info size={20}/><div style={{flex:1}}><strong>{n.title}</strong><div style={{whiteSpace:'pre-wrap'}}>{n.message}</div>{n.internalLink&&/^\/(?!\/)/.test(n.internalLink)&&!n.internalLink.startsWith('/admin')&&<Link to={n.internalLink}>View details</Link>}</div><button aria-label="Dismiss announcement" onClick={()=>setDismissed(prev=>new Set(prev).add(n.id))} style={{background:'transparent',border:0,color:'inherit',cursor:'pointer'}}><X size={18}/></button></div>)}
  </>;
}
