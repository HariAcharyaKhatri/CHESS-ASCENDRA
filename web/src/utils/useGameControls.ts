import { useCallback, useEffect, useRef, useState } from 'react';
import { loadGameplayPrefs, saveGameplayPrefs, GAMEPLAY_PREFS_EVENT, type GameplayPrefs } from './gameplayPrefs';
import { soundService } from '../services/soundService';
import { apiRequest } from '../services/api';
import { resolveVoiceMove } from '../chess/voiceMoves';

interface RecognitionEvent {
  resultIndex: number;
  results: ArrayLike<{ isFinal: boolean; 0: { transcript: string } }>;
}
interface Recognition {
  continuous: boolean; interimResults: boolean; lang: string;
  onresult: ((event: RecognitionEvent) => void) | null;
  onerror: ((event: { error?: string }) => void) | null;
  onend: (() => void) | null;
  start(): void; stop(): void; abort(): void;
}
type RecognitionConstructor = new() => Recognition;

const voiceConstructor = () => {
  if (typeof window === 'undefined') return null;
  const w = window as unknown as {SpeechRecognition?: RecognitionConstructor; webkitSpeechRecognition?: RecognitionConstructor};
  return w.SpeechRecognition ?? w.webkitSpeechRecognition ?? null;
};
export const vibrationSupported = () => typeof navigator !== 'undefined' && typeof navigator.vibrate === 'function' &&
  (navigator.maxTouchPoints > 0 || Boolean(window.matchMedia?.('(pointer: coarse)').matches));

export function useGameControls(opts: {
  sessionKey: string | number | null; active: boolean; voiceEligible: boolean;
  canMove: boolean; fen: string; move: (from:string,to:string,promotion?:string) => boolean|void;
}) {
  const [prefs, setPrefs] = useState<GameplayPrefs>(loadGameplayPrefs);
  const readSound = () => !soundService.isMuted?.() && soundService.getPack?.() !== 'silent';
  const [soundOn, setSoundOn] = useState(readSound);
  const [remoteVoiceEnabled,setRemoteVoiceEnabled]=useState(true);
  const remoteVoiceRef=useRef(true);
  const [voiceOn, setVoiceOn] = useState(false);
  const [transcript, setTranscript] = useState('');
  const [voiceMessage, setVoiceMessage] = useState('');
  const rec = useRef<Recognition | null>(null);
  const latest = useRef(opts);
  latest.current = opts;
  useEffect(()=>{
    const reload=()=>setPrefs(loadGameplayPrefs());
    const sound=()=>setSoundOn(readSound());
    window.addEventListener(GAMEPLAY_PREFS_EVENT,reload);
    window.addEventListener('ascendra:sound-preference',sound);
    return()=>{window.removeEventListener(GAMEPLAY_PREFS_EVENT,reload);window.removeEventListener('ascendra:sound-preference',sound)};
  },[]);
  const updatePrefs = useCallback((patch: Partial<GameplayPrefs>) => {
    const next = {...loadGameplayPrefs(),...patch,animateMoves:true};
    saveGameplayPrefs(next); setPrefs(next);
    // Sync ordinary player preferences only when a real stored session exists.
    try { if(localStorage.getItem('ascendra_jwt'))void apiRequest('/api/v1/profiles/me/preferences',{method:'PUT',body:patch}).catch(()=>{}); } catch {}
  }, []);
  const toggleSound = useCallback(() => {
    const next=!readSound();
    soundService.setMuted?.(!next);
    if(next&&soundService.getPack?.()==='silent') {
      soundService.setPack?.('classic');
      try{if(localStorage.getItem('ascendra_jwt'))void apiRequest('/api/v1/profiles/me/preferences',{method:'PUT',body:{soundPack:'classic'}}).catch(()=>{});}catch{}
    }
    setSoundOn(next);
  }, []);
  const stopVoice = useCallback(() => {
    const current = rec.current;
    rec.current = null;
    if (current) {
      current.onresult = current.onerror = current.onend = null;
      try { current.abort(); } catch {}
    }
    setVoiceOn(false);
  }, []);
  useEffect(()=>{
    // Do not poll controls in short/untimed games. On temporary failure retain
    // last verified policy, with safe explicit-opt-in default before any read.
    if(!opts.active||!opts.voiceEligible)return;
    let cancelled=false;
    const refresh=async()=>{
      try {
        const res=await apiRequest<{settings?:{voiceChessEnabled?:boolean}}>('/api/v1/app-controls',{auth:false});
        const flag=res?.settings?.voiceChessEnabled;
        if(!cancelled&&typeof flag==='boolean'){remoteVoiceRef.current=flag;setRemoteVoiceEnabled(flag);if(!flag)stopVoice();}
      } catch {}
    };
    void refresh();
    const timer=setInterval(()=>{if(!document.hidden)void refresh()},30000);
    const visible=()=>{if(!document.hidden)void refresh()};
    document.addEventListener('visibilitychange',visible);
    return()=>{cancelled=true;clearInterval(timer);document.removeEventListener('visibilitychange',visible)};
  },[opts.active,opts.voiceEligible,stopVoice]);
  const voiceAvailable = Boolean(voiceConstructor()) && opts.active && opts.voiceEligible && remoteVoiceEnabled;
  const toggleVoice = useCallback(() => {
    if (rec.current) { stopVoice(); return; }
    const Ctor = voiceConstructor();
    if (!Ctor || !remoteVoiceRef.current || !latest.current.active || !latest.current.voiceEligible || document.hidden) return;
    const session = latest.current.sessionKey;
    const r = new Ctor();
    rec.current = r;
    r.lang = 'en-IN'; r.continuous = true; r.interimResults = false;
    setTranscript(''); setVoiceMessage('');
    r.onresult = e => {
      if (rec.current !== r || !remoteVoiceRef.current || latest.current.sessionKey !== session || !latest.current.active || document.hidden) return;
      for (let i=e.resultIndex;i<e.results.length;i++) {
        const result = e.results[i];
        if (!result?.isFinal) continue;
        const said = result[0]?.transcript ?? '';
        setTranscript(said);
        if (!latest.current.canMove) { setVoiceMessage('Wait for your turn.'); continue; }
        const candidates = resolveVoiceMove(latest.current.fen, said);
        if (candidates.length === 1) {
          const m = candidates[0];
          const accepted = latest.current.move(m.from,m.to,m.promotion);
          setVoiceMessage(accepted === false ? 'Move not accepted. Try again.' : m.san);
          return; // never submit multiple results against one confirmed position
        }
        setVoiceMessage(candidates.length ? `Which move? ${candidates.map(m=>m.san).join(', ')}. Say the complete move or a new legal move.` : 'No legal move matched. Try again.');
      }
    };
    r.onerror = e => {
      if (rec.current !== r) return;
      setVoiceMessage(e.error === 'not-allowed' ? 'Microphone permission denied.' : 'Microphone stopped. Tap Voice Chess to restart.');
      stopVoice();
    };
    r.onend = () => {
      if (rec.current === r) { rec.current = null; setVoiceOn(false); }
    };
    try { r.start(); setVoiceOn(true); } catch { stopVoice(); setVoiceMessage('Could not start microphone.'); }
  }, [stopVoice]);

  // Never auto-start on game change, reconnect or resume. Explicit toggle required.
  useEffect(() => { stopVoice(); setTranscript(''); setVoiceMessage(''); }, [opts.sessionKey, opts.active, opts.voiceEligible, stopVoice]);
  useEffect(() => {
    const hidden = () => { if (document.hidden) stopVoice(); };
    document.addEventListener('visibilitychange', hidden);
    window.addEventListener('pagehide', stopVoice);
    return () => { document.removeEventListener('visibilitychange', hidden); window.removeEventListener('pagehide', stopVoice); stopVoice(); };
  }, [stopVoice]);

  // Screen wake lock if the browser/device supports it. A release is harmless.
  useEffect(() => {
    if (!opts.active) return;
    let lock: { release: () => Promise<void>; released?: boolean } | null = null;
    let cancelled = false;
    const request = async () => {
      if (document.hidden || (lock && !lock.released)) return;
      try {
        const result = await navigator.wakeLock?.request('screen');
        if (!result) return;
        if (cancelled) await result.release(); else lock = result;
      } catch {}
    };
    void request();
    document.addEventListener('visibilitychange',request);
    return () => { cancelled = true; document.removeEventListener('visibilitychange',request); void lock?.release().catch(()=>{}); };
  }, [opts.active,opts.sessionKey]);

  return { prefs, updatePrefs, soundOn, toggleSound, voiceOn, voiceAvailable, voiceSupported:Boolean(voiceConstructor()), remoteVoiceEnabled,
    toggleVoice, transcript, voiceMessage, vibrationSupported: vibrationSupported() };
}

export type GameControls = ReturnType<typeof useGameControls>;
export function vibrateMove(enabled: boolean) {
  if (enabled && vibrationSupported()) try { navigator.vibrate(18); } catch {}
}
