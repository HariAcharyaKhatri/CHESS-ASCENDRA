import React from 'react';
import {cleanup, fireEvent, render, screen, within} from '@testing-library/react';
import {MemoryRouter, Route, Routes} from 'react-router-dom';
import {afterEach, describe, expect, it, vi} from 'vitest';
const mocks=vi.hoisted(()=>({apiRequest:vi.fn()}));
vi.mock('../services/api',()=>({apiRequest:mocks.apiRequest,API_BASE_URL:''}));
vi.mock('../services/authContext',()=>({useAuth:()=>({user:{id:'test-user'},refreshUser:vi.fn()})}));
vi.mock('../components/PlayerAvatar',()=>({PlayerAvatar:()=>null}));
vi.mock('../components/CountryFlag',()=>({CountryFlag:()=>null}));
import {HumanProfilePage} from '../pages/ProfilesAndHistoryPages';

describe('phase13 profile sync',()=>{
  afterEach(cleanup);
  it('statistics count completed online games, not just the ranked subtotal',async()=>{
    const profile={displayName:'Tester',username:'tester',userId:'test-user',createdAt:'2026-12-24T12:00:00Z',
      onlineProgression:{verifiedRankedWins:1},competitiveStats:{games:2,wins:1,draws:0,losses:1},
      onlineStats:{games:8,wins:5,draws:1,losses:2},
      onlineStatsByCategory:{bullet:{games:8,wins:5,draws:1,losses:2}},
      sideStats:{white:{games:4,wins:3,draws:1,losses:0},black:{games:4,wins:2,draws:0,losses:2}},
      ratings:{bullet:{rating:1100},blitz:{rating:1250},rapid:{rating:1500},classical:{rating:1400}},
      canViewRecentGames:false};
    mocks.apiRequest.mockImplementation((url:string)=>Promise.resolve(url.endsWith('/profiles/test-user')?profile:{}));
    render(<MemoryRouter initialEntries={['/profile/test-user']}><Routes><Route path="/profile/:userId" element={<HumanProfilePage/>}/></Routes></MemoryRouter>);
    await screen.findByText('Tester');
    const localized = new Date(profile.createdAt).toLocaleDateString(undefined,{month:'short',day:'numeric',year:'numeric'});
    expect(screen.getByText(text=>text.includes('Joined '+localized))).toBeTruthy();
    for(const cat of ['Bullet','Blitz','Rapid','Classical']) expect(screen.getByRole('region',{name:cat+' rating'})).toBeTruthy();
    fireEvent.click(screen.getByRole('button',{name:'Statistics'}));
    const total=screen.getByText('Total Online Games').parentElement!;
    expect(within(total).getByText('8')).toBeTruthy();
    expect(screen.getByText('62.5%')).toBeTruthy();
    expect(screen.getByText('5W · 1D · 2L')).toBeTruthy();
    expect(screen.getByText('3W · 1D · 0L')).toBeTruthy();
  });
});
