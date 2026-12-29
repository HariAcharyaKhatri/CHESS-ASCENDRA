import React from 'react';
import { act, cleanup, render, screen } from '@testing-library/react';
import { MemoryRouter, useLocation } from 'react-router-dom';
import { afterEach, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => ({
  prefs: {notifyChallenges:true, reviewAutoStart:false},
  user: {id:'me'}, handlers:new Map<string,(payload:any)=>void>(),
  request:vi.fn(),
}));
vi.mock('./authContext',()=>({useAuth:()=>({user:mocks.user,token:'token'})}));
vi.mock('./themeContext',()=>({useThemePrefs:()=>({prefs:mocks.prefs})}));
vi.mock('./api',()=>({ACTIVE_MATCH_KEY:'active',API_BASE_URL:'',getStoredToken:()=> 'token',apiRequest:mocks.request}));
vi.mock('./backgroundReviewWorker',()=>({runSilentBackgroundReviewPass:vi.fn()}));
vi.mock('../components/PostGameResultModal',()=>({formatTerminationReason:()=>''}));
vi.mock('socket.io-client',()=>({io:()=>({
  on:(event:string,fn:(payload:any)=>void)=>mocks.handlers.set(event,fn),
  off:(event:string)=>mocks.handlers.delete(event),disconnect:()=>{},
})}));
import { RealtimeProvider, useRealtime } from './realtimeContext';

function Probe(){
  const r=useRealtime();const loc=useLocation();
  return <><span data-testid="count">{r.challengeBadgeCount}</span><span data-testid="popup">{r.activePopup?.id??'none'}</span><span data-testid="route">{loc.pathname+loc.search}</span><button onClick={()=>void r.refreshChallenges()}>refresh</button></>;
}
const wrap=()=> <MemoryRouter><RealtimeProvider><Probe/></RealtimeProvider></MemoryRouter>;
const challenge=(id:string,sender:string)=>({id,challengerId:sender,expiresAt:new Date(Date.now()+30_000).toISOString()});
afterEach(()=>{cleanup();mocks.handlers.clear();mocks.prefs.notifyChallenges=true;vi.clearAllMocks();});
it('suppresses popup immediately and during both socket and snapshot while keeping badge and accepted navigation',async()=>{
  const {rerender}=render(wrap());
  act(()=>mocks.handlers.get('friend:challenge')?.(challenge('first','one')));
  expect(screen.getByTestId('popup').textContent).toBe('first');
  mocks.prefs.notifyChallenges=false;
  rerender(wrap());
  expect(screen.getByTestId('popup').textContent).toBe('none');
  act(()=>mocks.handlers.get('friend:challenge')?.(challenge('second','two')));
  mocks.request.mockResolvedValue({incoming:[challenge('first','one'),challenge('second','two'),challenge('third','three')]});
  await act(async()=>{screen.getByText('refresh').click();});
  expect(screen.getByTestId('count').textContent).toBe('3');
  expect(screen.getByTestId('popup').textContent).toBe('none');
  mocks.prefs.notifyChallenges=true;
  rerender(wrap());
  expect(screen.getByTestId('popup').textContent).toBe('none');
  act(()=>mocks.handlers.get('friend:challenge')?.(challenge('fourth','four')));
  expect(screen.getByTestId('popup').textContent).toBe('fourth');
  mocks.prefs.notifyChallenges=false;
  rerender(wrap());
  act(()=>mocks.handlers.get('friend:challenge_accepted')?.({challengeId:'fourth',matchId:'new'}));
  expect(screen.getByTestId('route').textContent).toBe('/play?matchId=new');
});
