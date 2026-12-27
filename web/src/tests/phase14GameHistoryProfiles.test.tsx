import React from 'react';
import {cleanup, fireEvent, render, screen, within} from '@testing-library/react';
import {MemoryRouter, Route, Routes, useParams} from 'react-router-dom';
import {afterEach, describe, expect, it, vi} from 'vitest';
vi.mock('../components/PlayerAvatar',()=>({PlayerAvatar:()=>null}));
vi.mock('../components/CountryFlag',()=>({CountryFlag:()=>null}));
import { GameHistoryTable, type HistoryMatchRow } from '../components/GameHistoryTable';

const matches:HistoryMatchRow[]=[
  {id:'human-game',status:'completed',whiteUserId:'white-stable',blackUserId:'black-stable',
    participants:{white:{displayName:'Shared name',id:'white-stable'},black:{displayName:'Shared name',id:'black-stable'}}},
  {id:'ai-game',status:'completed',whiteUserId:null,blackUserId:'human-b',
    participants:{white:{displayName:'Aarav',id:'ai-stable',isAi:true},black:{displayName:'Hari'}}},
  {id:'campaign-game',status:'completed',whiteUserId:'human-c',blackUserId:null,
    participants:{white:{displayName:'Hari'},black:{displayName:'Fang',isAi:true,id:null}}},
];
afterEach(cleanup);
const Human=()=> <h1>Human profile {useParams().id}</h1>;
const AI=()=> <h1>AI profile {useParams().id}</h1>;
const page=()=> <MemoryRouter><Routes>
  <Route path="/" element={<GameHistoryTable matches={matches}/>}/>
  <Route path="/profile/:id" element={<Human/>}/>
  <Route path="/ai/:id" element={<AI/>}/>
  <Route path="/review" element={<h1>Review</h1>}/>
</Routes></MemoryRouter>;
describe('History player profiles',()=>{
  it('links both colors using stable IDs despite identical names; review action is separate',()=>{
    render(page());
    const names=screen.getAllByRole('link',{name:'Shared name'});
    expect(names.map(n=>n.getAttribute('href'))).toEqual(['/profile/white-stable','/profile/black-stable']);
    fireEvent.click(names[1]);
    expect(screen.getByRole('heading',{name:'Human profile black-stable'})).toBeTruthy();
  });
  it('routes persistent AI to AI profile and leaves local/campaign names unlinked',()=>{
    render(page());
    expect(screen.queryByRole('link',{name:'Fang'})).toBeNull();
    expect(screen.getByText('Fang')).toBeTruthy();
    expect(screen.getByRole('link',{name:'Aarav'}).getAttribute('href')).toBe('/ai/ai-stable');
    expect(screen.getAllByRole('link',{name:'Hari'})[0].getAttribute('href')).toBe('/profile/human-b');
    fireEvent.click(screen.getByRole('link',{name:'Aarav'}));
    expect(screen.getByRole('heading',{name:'AI profile ai-stable'})).toBeTruthy();
  });
  it('keeps each game review link separately clickable including compact lists',()=>{
    const {unmount}=render(page());
    const table=screen.getAllByRole('link',{name:'Review'});
    expect(table.map(e=>e.getAttribute('href'))).toEqual(['/review?matchId=human-game','/review?matchId=ai-game','/review?matchId=campaign-game']);
    fireEvent.click(table[2]);
    expect(screen.getByRole('heading',{name:'Review'})).toBeTruthy();
    unmount();
    render(<MemoryRouter><GameHistoryTable matches={matches} compact/></MemoryRouter>);
    expect(screen.getAllByRole('link',{name:'Shared name'})).toHaveLength(2);
  });
  it('keeps both long participant names, result and full move/date metadata in responsive markup',()=>{
    const white='Maximilian Alexander Longname', black='FriendLongDisplayNameWithoutSpaces';
    const entry:HistoryMatchRow={id:'long',whiteUserId:'w',blackUserId:'b',status:'completed',outcome:'white_win',totalPlies:54,createdAt:'2026-12-27T00:00:00Z',participants:{white:{id:'w',displayName:white},black:{id:'b',displayName:black}}};
    render(<MemoryRouter><GameHistoryTable matches={[entry]}/></MemoryRouter>);
    expect(screen.getByRole('link',{name:white})).toBeTruthy();
    expect(screen.getByRole('link',{name:black})).toBeTruthy();
    expect(screen.getByText('Moves:')).toBeTruthy();
    expect(screen.getByText('Date:')).toBeTruthy();
    expect(screen.getByRole('link',{name:'Review'}).getAttribute('href')).toBe('/review?matchId=long');
  });
});
