import React from 'react';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const mocks=vi.hoisted(()=>({apiRequest:vi.fn(),move:vi.fn()}));
vi.mock('../services/api',()=>({apiRequest:mocks.apiRequest}));
import { useGameControls } from '../utils/useGameControls';
import { GameSettingsMenu, VoiceChessStatus } from '../components/GameSettingsMenu';
import { hydrateGameplayPrefs, loadGameplayPrefs } from '../utils/gameplayPrefs';

class Recognition {
  static instance:Recognition|null=null;
  continuous=false;interimResults=false;lang='';onresult:any=null;onerror:any=null;onend:any=null;
  start=vi.fn();
  abort=vi.fn();
  stop=vi.fn();
  constructor(){Recognition.instance=this}
}
const fen='rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';
function Harness({keyId='g1',active=true,eligible=true}:{keyId?:string;active?:boolean;eligible?:boolean}){
 const controls=useGameControls({sessionKey:keyId,active,voiceEligible:eligible,canMove:true,fen,move:mocks.move});
 return <><GameSettingsMenu controls={controls}/><VoiceChessStatus controls={controls}/></>;
}
describe('Voice and gameplay preferences lifecycle',()=>{
 beforeEach(()=>{
  localStorage.clear();Recognition.instance=null;vi.clearAllMocks();
  mocks.apiRequest.mockResolvedValue({settings:{voiceChessEnabled:true}});
  Object.defineProperty(window,'SpeechRecognition',{configurable:true,value:Recognition});
 });
 afterEach(()=>{cleanup();vi.useRealTimers();delete (window as any).SpeechRecognition});
 it('never starts the mic automatically, executes only a legal transcript, and stops on rematch or reconnect',async()=>{
   const view=render(<Harness/>);
   await waitFor(()=>expect(mocks.apiRequest).toHaveBeenCalledWith('/api/v1/app-controls',{auth:false}));
   expect(Recognition.instance).toBeNull();
   fireEvent.click(screen.getByRole('button',{name:'Game settings'}));
   fireEvent.click(screen.getByRole('switch',{name:'Voice Chess'}));
   const first=Recognition.instance!;
   expect(first.start).toHaveBeenCalledTimes(1);
   act(()=>first.onresult({resultIndex:0,results:[{isFinal:true,0:{transcript:'Knight f3'}}]}));
   expect(mocks.move).toHaveBeenCalledWith('g1','f3',undefined);
   expect(screen.getByText('Heard: Knight f3')).toBeTruthy();
   view.rerender(<Harness keyId="g2"/>);
   expect(first.abort).toHaveBeenCalledTimes(1);
   expect(screen.getByRole('switch',{name:'Voice Chess'}).getAttribute('aria-checked')).toBe('false');
   fireEvent.click(screen.getByRole('switch',{name:'Voice Chess'}));
   const second=Recognition.instance!;
   view.rerender(<Harness keyId="g2" active={false}/>);
   expect(second.abort).toHaveBeenCalledTimes(1);
   view.rerender(<Harness keyId="g2" active/>);
   expect(Recognition.instance).toBe(second); // no new recognizer
   expect(screen.getByRole('switch',{name:'Voice Chess'}).getAttribute('aria-checked')).toBe('false');
 });
 it('when remote policy disables voice, stops a live listener and remains off on policy re-enable',async()=>{
   vi.useFakeTimers();
   render(<Harness/>);
   await act(async()=>{await Promise.resolve()});
   fireEvent.click(screen.getByRole('button',{name:'Game settings'}));
   fireEvent.click(screen.getByRole('switch',{name:'Voice Chess'}));
   const first=Recognition.instance!;
   mocks.apiRequest.mockResolvedValue({settings:{voiceChessEnabled:false}});
   await act(async()=>{await vi.advanceTimersByTimeAsync(30000)});
   expect(first.abort).toHaveBeenCalledTimes(1);
   expect((screen.getByRole('switch',{name:'Voice Chess'}) as HTMLButtonElement).disabled).toBe(true);
   expect(screen.getByText('Temporarily unavailable by server policy')).toBeTruthy();
   mocks.apiRequest.mockResolvedValue({settings:{voiceChessEnabled:true}});
   await act(async()=>{await vi.advanceTimersByTimeAsync(30000)});
   expect((screen.getByRole('switch',{name:'Voice Chess'}) as HTMLButtonElement).disabled).toBe(false);
   expect(Recognition.instance).toBe(first);
   expect(screen.getByRole('switch',{name:'Voice Chess'}).getAttribute('aria-checked')).toBe('false');
 });
 it('does not request microphone in a short game and typed saved settings hydrate correctly',()=>{
   hydrateGameplayPrefs({enablePremoves:false,premoveLimit:5,autoQueen:true,interactionMode:'drag',vibration:false,animateMoves:false});
   expect(loadGameplayPrefs()).toMatchObject({enablePremoves:false,premoveLimit:5,autoQueen:true,interactionMode:'drag',vibration:false,animateMoves:true});
   render(<Harness eligible={false}/>);
   fireEvent.click(screen.getByRole('button',{name:'Game settings'}));
   expect((screen.getByRole('switch',{name:'Voice Chess'}) as HTMLButtonElement).disabled).toBe(true);
   expect(Recognition.instance).toBeNull();expect(mocks.apiRequest).not.toHaveBeenCalled();
 });
});
