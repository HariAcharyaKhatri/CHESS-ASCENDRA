import React from 'react';
import {cleanup, fireEvent, render, screen, waitFor} from '@testing-library/react';
import {MemoryRouter, Route, Routes} from 'react-router-dom';
import {afterEach, beforeEach, describe, expect, it, vi} from 'vitest';

const mocks = vi.hoisted(() => ({
  apiRequest: vi.fn(), refreshChallenges: vi.fn(),
  user: {id:'me', profile:{},username:'me'},
  incomingChallenges: [] as any[],
  outgoingChallenges: [] as any[],
  respondChallenge: vi.fn(),
}));
vi.mock('../services/api', () => ({apiRequest:mocks.apiRequest, API_BASE_URL:''}));
vi.mock('../services/authContext', () => ({useAuth:()=>({user:mocks.user,refreshUser:vi.fn()})}));
vi.mock('../services/realtimeContext', () => ({useRealtime:()=>mocks}));
vi.mock('../components/PlayerAvatar', () => ({PlayerAvatar:()=>null}));
vi.mock('../components/CountryFlag', () => ({CountryFlag:()=>null}));
import { FriendsPage } from '../pages/SocialAndRoomsPages';
import { HumanProfilePage } from '../pages/ProfilesAndHistoryPages';

beforeEach(()=>{
  vi.clearAllMocks();
  mocks.incomingChallenges = [];
  mocks.outgoingChallenges = [];
  mocks.apiRequest.mockImplementation(async(url:string, options?:any)=>{
    if (url.endsWith('/challenge')) return {mode:options.body.mode,timeControlLabel:options.body.timeControlLabel};
    if (url==='/api/v1/friends') return {friends:[{id:'pal',username:'Pal'}]};
    if (url==='/api/v1/profiles/pal') return {username:'Pal',displayName:'Pal',id:'pal',isFriend:true,ratings:{}};
    return {};
  });
});
afterEach(cleanup);

describe('Rated-by-default friend challenge',()=>{
  it('sends rated by default from Social and allows selecting casual instead',async()=>{
    render(<MemoryRouter><FriendsPage/></MemoryRouter>);
    const selector = screen.getByRole('combobox',{name:'Challenge mode'}) as HTMLSelectElement;
    expect(selector.value).toBe('ranked');
    const send = await screen.findByRole('button',{name:'Challenge Pal to a rated 5+0 game'});
    fireEvent.click(send);
    await waitFor(()=>expect(mocks.apiRequest).toHaveBeenCalledWith('/api/v1/friends/pal/challenge',{
      method:'POST',body:{timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,mode:'ranked'},
    }));
    await waitFor(()=>expect((send as HTMLButtonElement).disabled).toBe(false));
    fireEvent.change(selector,{target:{value:'casual'}});
    fireEvent.click(screen.getByRole('button',{name:'Challenge Pal to a casual 5+0 game'}));
    await waitFor(()=>expect(mocks.apiRequest).toHaveBeenCalledWith('/api/v1/friends/pal/challenge',{
      method:'POST',body:{timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,mode:'casual'},
    }));
  });
  it('defaults profile challenge to rated and shows actual pending mode returned by server',async()=>{
    mocks.apiRequest.mockImplementation(async(url:string)=>{
      if(url.endsWith('/challenge'))return {mode:'casual',timeControlLabel:'10+0'};
      if(url==='/api/v1/profiles/pal')return {username:'Pal',displayName:'Pal',id:'pal',isFriend:true,ratings:{}};
      return {};
    });
    render(<MemoryRouter initialEntries={['/profile/pal']}><Routes><Route path="/profile/:userId" element={<HumanProfilePage/>}/></Routes></MemoryRouter>);
    expect((await screen.findByRole('combobox',{name:'Profile challenge mode'}) as HTMLSelectElement).value).toBe('ranked');
    fireEvent.click(screen.getByRole('button',{name:'Send Challenge'}));
    await screen.findByText('Casual challenge pending for Pal (10+0).');
    expect(mocks.apiRequest).toHaveBeenCalledWith('/api/v1/friends/pal/challenge',{
      method:'POST',body:{timeControlLabel:'5+0',initialSeconds:300,incrementSeconds:0,mode:'ranked'},
    });
  });
  it('explicitly accepts ranked and keeps old mode-less challenges casual',async()=>{
    const common = {timeControlLabel:'5+0',challengerRating:1200,expiresAt:new Date(Date.now()+30_000).toISOString()};
    mocks.incomingChallenges=[{...common,id:'old',challengerDisplayName:'Legacy',challengerId:'legacy'},{...common,id:'new',mode:'ranked',challengerDisplayName:'New',challengerId:'new'}];
    render(<MemoryRouter><FriendsPage/></MemoryRouter>);
    await screen.findByRole('button',{name:'Challenge Pal to a rated 5+0 game'});
    fireEvent.click(screen.getByRole('button',{name:/Challenges/}));
    fireEvent.click(screen.getByRole('button',{name:'Accept Ranked'}));
    expect(mocks.respondChallenge).toHaveBeenCalledWith('new',true,'ranked');
    fireEvent.click(screen.getByRole('button',{name:'Accept'}));
    expect(mocks.respondChallenge).toHaveBeenCalledWith('old',true,'casual');
  });
});
