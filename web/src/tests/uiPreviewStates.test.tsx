import React from 'react';
import {act, cleanup, fireEvent, render, screen, waitFor} from '@testing-library/react';
import {Link, MemoryRouter, Route, Routes} from 'react-router-dom';
import {afterEach, beforeEach, describe, expect, it, vi} from 'vitest';

const mocks = vi.hoisted(() => ({
  apiRequest: vi.fn(), refreshChallenges: vi.fn(), refreshUser: vi.fn(),
  user: {id:'me',username:'me',profile:{displayName:'Me',countryCode:'UN',playerLevel:1,totalXp:0,apBalance:0,highestDefeatedBotElo:0},ratings:{},ownedArmyIds:[],onlineProgression:{verifiedRankedWins:0}},
  incomingChallenges:[],outgoingChallenges:[],connected:true,challengeStatus:'ready',
}));
vi.mock('../services/api',()=>({apiRequest:mocks.apiRequest,API_BASE_URL:'',ACTIVE_MATCH_KEY:'test-active'}));
vi.mock('../services/authContext',()=>({useAuth:()=>({user:mocks.user,refreshUser:mocks.refreshUser,loading:false})}));
vi.mock('../services/realtimeContext',()=>({useRealtime:()=>mocks}));
vi.mock('../components/PlayerAvatar',()=>({PlayerAvatar:()=>null}));
vi.mock('../components/CountryFlag',()=>({CountryFlag:()=>null}));
vi.mock('../components/ChessBoard',()=>({ChessBoard:()=>null}));
import {HomePage} from '../pages/HomePage';
import {FriendsPage} from '../pages/SocialAndRoomsPages';
import {AiProfilePage,GameHistoryPage,HumanProfilePage} from '../pages/ProfilesAndHistoryPages';

function deferred<T>() { let resolve!:(v:T)=>void; let reject!:(e:unknown)=>void;
  const promise = new Promise<T>((r,j)=>{resolve=r;reject=j;});return {promise,resolve,reject};}
beforeEach(()=>{vi.clearAllMocks();mocks.apiRequest.mockReset();mocks.apiRequest.mockResolvedValue({});mocks.challengeStatus='ready';});
afterEach(cleanup);

describe('UI loading and privacy regressions',()=>{
  it('Home renders loading, a retryable error and then genuinely empty history',async()=>{
    const games=deferred<any>();
    let fail=true;
    mocks.apiRequest.mockImplementation((url:string)=>url==='/api/v1/matches' && fail ? games.promise : Promise.resolve({matches:[],friends:[]}));
    render(<MemoryRouter><HomePage/></MemoryRouter>);
    expect(screen.getByText(/Loading recent games/)).toBeTruthy();
    expect(screen.queryByText(/Play your first online/)).toBeNull();
    await act(async()=>games.reject(new Error('Network unavailable')));
    expect(screen.getByText(/Could not load recent games: Network unavailable/)).toBeTruthy();
    expect(screen.queryByText(/Play your first online/)).toBeNull();
    fail=false;
    fireEvent.click(screen.getByRole('button',{name:'Retry recent games'}));
    await screen.findByText(/Play your first online/);
  });
  it('Social does not misrepresent failed lists as empty and retries explicit search errors',async()=>{
    const first=deferred<any>();
    let requestsFail=true, searchFail=true;
    mocks.apiRequest.mockImplementation((url:string)=>{
      if(url==='/api/v1/friends')return first.promise;
      if(url==='/api/v1/friends/requests'&&requestsFail)return Promise.reject(new Error('requests failed'));
      if(url.includes('/search?')&&searchFail)return Promise.reject(new Error('search failed'));
      return Promise.resolve({friends:[],incoming:[],outgoing:[],users:[]});
    });
    render(<MemoryRouter><FriendsPage/></MemoryRouter>);
    expect(screen.getByText(/Loading friends/)).toBeTruthy();
    expect(screen.queryByText('No friends added yet.')).toBeNull();
    await act(async()=>first.resolve({friends:[]}));
    await screen.findByText('No friends added yet.');
    fireEvent.click(screen.getByRole('button',{name:'Requests'}));
    expect(screen.queryByText('No pending incoming requests.')).toBeNull();
    expect(await screen.findByText(/Friend requests unavailable/)).toBeTruthy();
    requestsFail=false;
    fireEvent.click(screen.getByRole('button',{name:'Retry social data'}));
    await screen.findByText('No pending incoming requests.');
    fireEvent.click(screen.getByRole('button',{name:'Friends'}));
    fireEvent.change(screen.getByRole('textbox',{name:'Search username'}),{target:{value:'Pal'}});
    fireEvent.click(screen.getByRole('button',{name:'Search'}));
    await screen.findByText('search failed');
    expect(screen.queryByText(/No players matched/)).toBeNull();
    searchFail=false;
    fireEvent.click(screen.getByRole('button',{name:'Retry search'}));
    await screen.findByText(/No players matched/);
  });
  it('Social displays successful friends even if notification request is stalled',async()=>{
    const pending=deferred<any>();
    mocks.apiRequest.mockImplementation((url:string)=>url.endsWith('/notifications')?pending.promise:Promise.resolve({friends:[]}));
    render(<MemoryRouter><FriendsPage/></MemoryRouter>);
    await screen.findByText('No friends added yet.');
  });
  it('AI profiles discard old route data, recover with retry, and show online stats',async()=>{
    const old=deferred<any>(); let failed=true;
    mocks.apiRequest.mockImplementation((url:string)=>url.endsWith('/old')?old.promise:failed?Promise.reject(new Error('offline')):Promise.resolve({displayName:'New AI',onlineStats:{games:2,wins:0,losses:2,draws:0},totalGames:1,calibratedStrengthElo:1200}));
    render(<MemoryRouter initialEntries={['/ai/old']}><Link to="/ai/new">Other AI</Link><Routes><Route path="/ai/:aiId" element={<AiProfilePage/>}/></Routes></MemoryRouter>);
    fireEvent.click(screen.getByRole('link',{name:'Other AI'}));
    await screen.findByText('offline');
    failed=false;
    fireEvent.click(screen.getByRole('button',{name:'Retry'}));
    await screen.findByText('New AI');
    expect(screen.getByText(/Rated Games: 1/)).toBeTruthy();
    await act(async()=>old.resolve({displayName:'Old AI'}));
    expect(screen.queryByText('Old AI')).toBeNull();
  });
  it('Profile hides private friend/game counts, including returned stale rows, and rejects older route responses',async()=>{
    const old=deferred<any>();
    mocks.apiRequest.mockImplementation((url:string)=>{
      if(url==='/api/v1/profiles/old')return old.promise;
      if(url==='/api/v1/profiles/new')return Promise.resolve({displayName:'New Player',username:'new',ratings:{},canViewRecentGames:false});
      if(url.endsWith('/friends'))return Promise.resolve({private:true,friends:[{id:'hidden',displayName:'Hidden Friend'}]});
      return Promise.resolve({series:{}});
    });
    render(<MemoryRouter initialEntries={['/profile/old']}><Link to="/profile/new">Other user</Link><Routes><Route path="/profile/:userId" element={<HumanProfilePage/>}/></Routes></MemoryRouter>);
    expect(screen.getByText(/Loading profile/)).toBeTruthy();
    fireEvent.click(screen.getByRole('link',{name:'Other user'}));
    await screen.findByText('New Player');
    await act(async()=>old.resolve({displayName:'Old Player',username:'old',ratings:{},canViewRecentGames:true}));
    expect(screen.queryByText('Old Player')).toBeNull();
    expect(screen.queryByRole('button',{name:'Games (0)'})).toBeNull();
    fireEvent.click(screen.getByRole('button',{name:'Friends'}));
    await screen.findByText('This friends list is private.');
    expect(screen.queryByText('Hidden Friend')).toBeNull();
  });
  it('Game history failure never labels the result zero games and provides retry',async()=>{
    mocks.apiRequest.mockRejectedValue(new Error('History unavailable'));
    render(<MemoryRouter><GameHistoryPage/></MemoryRouter>);
    expect(screen.queryByText('No games match those filters.')).toBeNull();
    await screen.findByRole('alert');
    expect(screen.queryByText(/0 matching games/)).toBeNull();
    expect(screen.getByRole('button',{name:'Retry'})).toBeTruthy();
    expect(screen.queryByText('No games match those filters.')).toBeNull();
  });
  it('preserves a full long friend username in Home and Social without slicing it',async()=>{
    const username='friendlongname1234567890';
    mocks.apiRequest.mockImplementation((url:string)=>Promise.resolve(url==='/api/v1/friends'?{friends:[{id:'friend',username,displayName:'A Long Friend Name',online:true}]}:{matches:[],friends:[]}));
    const home=render(<MemoryRouter><HomePage/></MemoryRouter>);
    expect(await screen.findByText(username)).toBeTruthy();
    expect(screen.queryByText(username.slice(0,8))).toBeNull();
    home.unmount();
    render(<MemoryRouter><FriendsPage/></MemoryRouter>);
    expect(await screen.findByText(username)).toBeTruthy();
    expect(screen.getByRole('button',{name:new RegExp(username)})).toBeTruthy();
  });
  it('associates editable profile fields with complete visible labels',async()=>{
    mocks.apiRequest.mockImplementation((url:string)=>Promise.resolve(url==='/api/v1/profiles/me'?{id:'me',userId:'me',displayName:'Long Profile Display Name',username:'long_username_1234567890',ratings:{},canViewRecentGames:false}:{}));
    render(<MemoryRouter initialEntries={['/profile/me']}><Routes><Route path="/profile/:userId" element={<HumanProfilePage/>}/></Routes></MemoryRouter>);
    await screen.findByText('Long Profile Display Name');
    fireEvent.click(screen.getByRole('button',{name:'Edit Profile'}));
    expect(screen.getByRole('dialog',{name:'Edit Profile'})).toBeTruthy();
    expect((screen.getByRole('textbox',{name:'Display Name'}) as HTMLInputElement).value).toBe('Long Profile Display Name');
    expect(screen.getByRole('textbox',{name:'Biography (optional)'})).toBeTruthy();
    expect(screen.getByRole('combobox',{name:'Country / Region'})).toBeTruthy();
  });
});
