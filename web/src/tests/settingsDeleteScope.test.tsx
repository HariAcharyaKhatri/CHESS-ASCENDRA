import React from 'react';
import {act, cleanup, fireEvent, render, screen, within} from '@testing-library/react';
import {MemoryRouter, Route, Routes} from 'react-router-dom';
import {afterEach, beforeEach, describe, expect, it, vi} from 'vitest';
import {DEFAULT_UI_PREFS} from '../utils/themeSystem';

const mocks = vi.hoisted(() => ({
  user: {id:'a',profile:{displayName:'A',countryCode:'IN'},ratings:{}},
  token:'token-a', apiRequest:vi.fn(), logout:vi.fn(), refreshUser:vi.fn(), setSession:vi.fn(),
}));
vi.mock('../services/api', () => ({apiRequest:mocks.apiRequest, getStoredToken:()=>mocks.token, API_BASE_URL:''}));
vi.mock('../services/authContext', () => ({useAuth:()=>({...mocks,confirmAvatarVersion:vi.fn()})}));
vi.mock('../services/themeContext', () => ({useThemePrefs:()=>({
  prefs:DEFAULT_UI_PREFS, activePrefs:DEFAULT_UI_PREFS, draftPrefs:null,
  setDraftPatch:vi.fn(), applyDraft:vi.fn(), cancelDraft:vi.fn(), updateImmediate:vi.fn(), resetToDefault:vi.fn(),
})}));
vi.mock('../components/ChessBoard',()=>({ChessBoard:()=>null}));
vi.mock('../components/PlayerAvatar',()=>({PlayerAvatar:()=>null}));
vi.mock('../components/CountryFlag',()=>({CountryFlag:()=>null}));
vi.mock('../components/AvatarUploadModal',()=>({AvatarUploadModal:()=>null}));
import {SettingsPage} from '../pages/SettingsPage';

const page = () => <MemoryRouter initialEntries={['/settings']}><Routes><Route path="/settings" element={<SettingsPage/>}/><Route path="/" element={<div>Home</div>}/></Routes></MemoryRouter>;
function deferred() {let resolve!:(v:unknown)=>void;let reject!:(err:unknown)=>void;const promise=new Promise((r,j)=>{resolve=r;reject=j;});return {promise,resolve,reject};}
function enterDelete() {
  fireEvent.click(screen.getByRole('button',{name:'Account'}));
  fireEvent.click(screen.getByRole('button',{name:'Delete My Account…'}));
  const section=screen.getByText('Delete Account',{exact:true}).closest('.card-elevated') as HTMLElement;
  fireEvent.change(within(section).getByPlaceholderText('Current password'),{target:{value:'fixture-password'}});
  fireEvent.change(within(section).getByPlaceholderText('Type DELETE to confirm'),{target:{value:'DELETE'}});
  return within(section).getByRole('button',{name:'Permanently Delete'});
}
beforeEach(()=>{vi.clearAllMocks();mocks.user={id:'a',profile:{displayName:'A',countryCode:'IN'},ratings:{}};mocks.token='token-a';mocks.apiRequest.mockResolvedValue({});});
afterEach(cleanup);
describe('deletion account scope',()=>{
  it.each(['success','error'])('does not act on a replacement account after a late %s',async (outcome)=>{
    const pending=deferred();
    mocks.apiRequest.mockImplementation((path:string)=>path==='/api/v1/account'?pending.promise:Promise.resolve({}));
    const view=render(page());
    const submit=enterDelete();
    fireEvent.click(submit);fireEvent.click(submit);
    expect(mocks.apiRequest.mock.calls.filter(([path])=>path==='/api/v1/account')).toHaveLength(1);
    mocks.user={id:'b',profile:{displayName:'B',countryCode:'UN'},ratings:{}};
    mocks.token='token-b';view.rerender(page());
    expect(screen.queryByPlaceholderText('Type DELETE to confirm')).toBeNull();
    await act(async()=>{if(outcome==='success')pending.resolve({});else pending.reject(new Error('Old account error'));});
    expect(mocks.logout).not.toHaveBeenCalled();
    expect(screen.queryByText('Old account error')).toBeNull();
    expect(screen.queryByText('Home',{exact:true})).toBeNull();
  });
  it('logs out the same account upon confirmed deletion',async()=>{
    render(page());
    fireEvent.click(enterDelete());
    await screen.findByText('Home',{exact:true});
    expect(mocks.logout).toHaveBeenCalledTimes(1);
  });
});
