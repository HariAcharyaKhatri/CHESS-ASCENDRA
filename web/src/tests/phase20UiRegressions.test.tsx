import React from 'react';
import { afterEach, describe, expect,it,vi } from 'vitest';
import { act,cleanup,fireEvent,render,screen,waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
const mocks=vi.hoisted(()=>({apiRequest:vi.fn()}));
vi.mock('../services/api',()=>({...mocks,API_BASE_URL:'https://example.invalid',getStoredToken:()=>null}));
vi.mock('../services/authContext',()=>({useAuth:()=>({user:{id:'test'}})}));
import { LeaderboardsPage } from '../pages/LeaderboardsPage';
import { PlayerAvatar } from '../components/PlayerAvatar';
import { localExpiry } from '../services/realtimeContext';
import { Reports } from '../admin/Operations';
import type { AdminRequest } from '../admin/types';
afterEach(()=>{cleanup();vi.useRealTimers();vi.clearAllMocks();});

describe('QA UI regressions',()=>{
 it('keeps challenge expiry valid when the device wall clock is ahead',()=>{
  const serverNow=Date.now()-60_000;
  expect(Date.parse(localExpiry({expiresAt:new Date(serverNow+30_000).toISOString(),serverTimestampMs:serverNow}))-Date.now()).toBeGreaterThan(29_000);
 });
 it('retries avatar after temporary failure',()=>{
  vi.useFakeTimers();
  render(<PlayerAvatar userId="test" avatarVersion={1} displayName="Photo" />);
  fireEvent.error(screen.getByAltText('Photo'));
  expect(screen.queryByAltText('Photo')).toBeNull();
  act(()=>vi.advanceTimersByTime(2000));
  expect(screen.getByAltText('Photo')).toBeTruthy();
 });
 it('distinguishes leaderboard error from true empty state; retries',async()=>{
  mocks.apiRequest.mockRejectedValueOnce(new Error('Fixture offline')).mockResolvedValue({total:0,entries:[]});
  render(<MemoryRouter><LeaderboardsPage/></MemoryRouter>);
  await screen.findByText('Fixture offline');
  expect(screen.queryByText(/No ranked entries/)).toBeNull();
  fireEvent.click(screen.getByRole('button',{name:'Retry'}));
  await screen.findByText(/No ranked entries/);
 });
 it('provides resolution actions for open investigations from paginated endpoint',async()=>{
  const request=vi.fn(async(path:string)=>path.startsWith('/investigations')?{items:[{id:'case1',status:'open',triggerReason:'fixture'}],total:1}:{items:[],total:0,appeals:[]});
  const openAction=vi.fn();
  render(<Reports request={request as unknown as AdminRequest} refresh={0} openAction={openAction} openPlayer={()=>{}} ownerId="owner"/>);
  fireEvent.click(await screen.findByRole('button',{name:'Resolve'}));
  expect(openAction.mock.calls[0][0].path).toBe('/investigations/case1/resolve');
 });
});
