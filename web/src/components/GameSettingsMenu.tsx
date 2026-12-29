import '../styles/gameplay-phase12.css';
import React, { useEffect, useRef, useState } from 'react';
import { MoreHorizontal, X, Volume2, FastForward, Mic, Crown, Vibrate } from 'lucide-react';
import type { GameControls } from '../utils/useGameControls';

interface Props { controls: GameControls; premovesSupported?: boolean; }
export const GameSettingsMenu: React.FC<Props> = ({controls:c,premovesSupported=true}) => {
  const [open,setOpen]=useState(false);
  const ref=useRef<HTMLDivElement>(null);
  useEffect(()=>{
    if(!open)return;
    const outside=(e:PointerEvent)=>{if(ref.current&&!ref.current.contains(e.target as Node))setOpen(false)};
    const key=(e:KeyboardEvent)=>{if(e.key==='Escape')setOpen(false)};
    document.addEventListener('pointerdown',outside);document.addEventListener('keydown',key);
    return()=>{document.removeEventListener('pointerdown',outside);document.removeEventListener('keydown',key)};
  },[open]);
  const row=(name:string,icon:React.ReactNode,on:boolean,action:()=>void,disabled=false,note?:string)=>
    <button type="button" className="game-setting-row" role="switch" aria-label={name} aria-checked={on} disabled={disabled} onClick={action}>
      {icon}<span><strong>{name}</strong>{note&&<small>{note}</small>}</span><i className={`game-switch ${on?'on':''}`} aria-hidden="true"/>
    </button>;
  return <div className="game-settings-menu" ref={ref}>
    <button className="btn btn-sm btn-ghost btn-icon" type="button" aria-label="Game settings" aria-expanded={open} onClick={()=>setOpen(x=>!x)}><MoreHorizontal size={21}/></button>
    {open&&<div className="game-settings-popover" role="dialog" aria-label="Gameplay settings">
      <header><strong>Game settings</strong><button className="btn btn-sm btn-ghost btn-icon" type="button" aria-label="Close game settings" onClick={()=>setOpen(false)}><X size={17}/></button></header>
      {row('Sound',<Volume2 size={17}/>,c.soundOn,c.toggleSound)}
      {row('Premove',<FastForward size={17}/>,c.prefs.enablePremoves,()=>c.updatePrefs({enablePremoves:!c.prefs.enablePremoves}),!premovesSupported,!premovesSupported?'Unavailable in this mode':undefined)}
      {premovesSupported && <label className="game-setting-queue">
        <span>Multiple premoves</span>
        <select aria-label="Premove queue size" className="select" value={c.prefs.premoveLimit} disabled={!c.prefs.enablePremoves}
          onChange={e=>c.updatePrefs({premoveLimit:e.target.value==='5'?5:1})}>
          <option value={1}>Single move</option>
          <option value={5}>Multiple moves</option>
        </select>
        <small>One queued move executes per turn, if still legal.</small>
      </label>}
      {row('Voice Chess',<Mic size={17}/>,c.voiceOn,c.toggleVoice,!c.voiceAvailable,!c.remoteVoiceEnabled?'Temporarily unavailable by server policy':!c.voiceSupported?'Browser does not support speech recognition':!c.voiceAvailable?'Available in games with 10+ minute base time':undefined)}
      {row('Auto Queen',<Crown size={17}/>,c.prefs.autoQueen,()=>c.updatePrefs({autoQueen:!c.prefs.autoQueen}))}
      {c.vibrationSupported&&row('Vibration',<Vibrate size={17}/>,c.prefs.vibration,()=>c.updatePrefs({vibration:!c.prefs.vibration}))}
    </div>}
  </div>;
};
export const VoiceChessStatus: React.FC<{controls:GameControls}> = ({controls:c}) =>
  c.voiceOn || c.transcript || c.voiceMessage ? <div className="voice-game-status" role="status">
    <span>{c.voiceOn?'Microphone on':'Microphone off'}</span>
    {c.transcript&&<strong>Heard: {c.transcript}</strong>}
    {c.voiceMessage&&<small>{c.voiceMessage}</small>}
  </div> : null;
