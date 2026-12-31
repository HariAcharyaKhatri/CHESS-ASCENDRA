import React from 'react';
import {act, cleanup, fireEvent, render, screen, waitFor} from '@testing-library/react';
import {MemoryRouter, Routes, Route} from 'react-router-dom';
import {afterEach, beforeEach, describe, expect, it, vi} from 'vitest';
import {LoginPage, RegisterPage} from '../pages/AuthPages';
import {apiRequest, setStoredToken} from '../services/api';
const fakeAuth=vi.hoisted(()=>({user:null as any, token:null as string|null,setSession:vi.fn()}));
vi.mock('../services/authContext',()=>({useAuth:()=>fakeAuth}));
vi.mock('../services/api',async original=>({...await original<typeof import('../services/api')>(),apiRequest:vi.fn()}));
const documents=[
  {docType:'terms_of_service',version:'1',contentHash:'a'.repeat(64),publicationStatus:'draft'},
  {docType:'privacy_policy',version:'1',contentHash:'b'.repeat(64),publicationStatus:'draft'},
];
const result={token:'new-session',user:{id:'new-user'}};
function deferred(){
  let resolve!:(v:unknown)=>void;
  const promise=new Promise(r=>{resolve=r;});
  return {resolve,promise};
}
function page(signup:boolean){
  return <MemoryRouter initialEntries={[signup?'/register':'/login']}><Routes>
    <Route path="/register" element={<RegisterPage/>}/>
    <Route path="/login" element={<LoginPage/>}/>
    <Route path="/" element={<div>Home</div>}/>
    <Route path="/support" element={<div>Support</div>}/>
  </Routes></MemoryRouter>;
}
function credentials(container:HTMLElement) {
  fireEvent.change(container.querySelector('input[type=email]')!,{target:{value:'fixture@example.test'}});
  fireEvent.change(container.querySelector('input[type=password]')!,{target:{value:'fixture-password'}});
}
async function signup(container:HTMLElement){
  credentials(container);
  fireEvent.change(screen.getByPlaceholderText('e.g. Hari_99'),{target:{value:'fixtureUser'}});
  await waitFor(()=>expect((screen.getByRole('checkbox') as HTMLInputElement).disabled).toBe(false));
  fireEvent.click(screen.getByRole('checkbox'));
  fireEvent.click(screen.getByRole('button',{name:/Beginner/}));
  fireEvent.submit(container.querySelector('form')!);
}
beforeEach(()=>{
  vi.resetAllMocks();fakeAuth.user=null;fakeAuth.token=null;setStoredToken(null);
  fakeAuth.setSession.mockImplementation((token:string)=>setStoredToken(token));
  vi.mocked(apiRequest).mockImplementation(async url=>url.includes('/legal/documents')?{documents}:url.includes('/username-availability')?{available:true}:result);
});
afterEach(()=>{cleanup();setStoredToken(null);});
describe('auth response isolation and registration consent',()=>{
  it('does not overwrite a newer session after a delayed login',async()=>{
    const pending=deferred();
    vi.mocked(apiRequest).mockImplementation(()=>pending.promise);
    const view=render(page(false));credentials(view.container);
    fireEvent.submit(view.container.querySelector('form')!);
    fireEvent.submit(view.container.querySelector('form')!);
    expect(apiRequest).toHaveBeenCalledTimes(1);
    setStoredToken('other-account');
    await act(async()=>{pending.resolve(result);});
    expect(fakeAuth.setSession).not.toHaveBeenCalled();
    expect(screen.queryByText('Home')).toBeNull();
  });
  it('does not navigate or sign in after leaving the login form',async()=>{
    const pending=deferred();
    vi.mocked(apiRequest).mockImplementation(()=>pending.promise);
    const view=render(page(false));credentials(view.container);
    fireEvent.submit(view.container.querySelector('form')!);
    fireEvent.click(screen.getByText('Need help or appeal an account restriction?'));
    await screen.findByText('Support');
    await act(async()=>{pending.resolve(result);});
    expect(fakeAuth.setSession).not.toHaveBeenCalled();
    expect(screen.queryByText('Home')).toBeNull();
  });
  it('registers consent atomically in the create request, rather than posting it under whichever token is current later',async()=>{
    const view=render(page(true));
    await signup(view.container);
    await screen.findByText('Home');
    const call=vi.mocked(apiRequest).mock.calls.find(([url])=>url==='/api/v1/auth/register');
    expect(call?.[1]?.body).toMatchObject({legalAcceptances:documents.map(({docType,version,contentHash})=>({docType,version,contentHash,clientPlatform:'web'}))});
    expect(vi.mocked(apiRequest).mock.calls.some(([url])=>url==='/api/v1/legal/acceptances')).toBe(false);
    expect(fakeAuth.setSession).toHaveBeenCalledTimes(1);
  });
  it('ignores a late registration result after account replacement',async()=>{
    const pending=deferred();
    vi.mocked(apiRequest).mockImplementation(async url=>url.includes('/legal/documents')?{documents}:url.includes('/username-availability')?{available:true}:pending.promise);
    const view=render(page(true));await signup(view.container);
    setStoredToken('replacement-account');
    await act(async()=>{pending.resolve(result);});
    expect(fakeAuth.setSession).not.toHaveBeenCalled();
    expect(vi.mocked(apiRequest).mock.calls.some(([url])=>url==='/api/v1/legal/acceptances')).toBe(false);
  });
  it('blocks consent and registration until current documents are available',async()=>{
    vi.mocked(apiRequest).mockImplementation(async()=>{throw new Error('offline');});
    const view=render(page(true));
    await screen.findByText('Could not load current terms.');
    expect((screen.getByRole('checkbox') as HTMLInputElement).disabled).toBe(true);
    fireEvent.submit(view.container.querySelector('form')!);
    expect(vi.mocked(apiRequest).mock.calls.some(([url])=>url==='/api/v1/auth/register')).toBe(false);
  });
});
