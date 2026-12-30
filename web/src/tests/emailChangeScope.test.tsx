import React from 'react';
import {act, cleanup, fireEvent, render, screen} from '@testing-library/react';
import {MemoryRouter, Route, Routes} from 'react-router-dom';
import {afterEach, beforeEach, describe, expect, it, vi} from 'vitest';

const mocks=vi.hoisted(()=>({
  user:{id:'a',isGuest:false},token:'token-a',stored:'token-a',
  apiRequest:vi.fn(),logout:vi.fn(),
}));
vi.mock('../services/api',()=>({apiRequest:mocks.apiRequest,getStoredToken:()=>mocks.stored}));
vi.mock('../services/authContext',()=>({useAuth:()=>({user:mocks.user,token:mocks.token,logout:mocks.logout})}));
import {EmailChangePanel} from '../components/EmailChangePanel';

const caseRow=(id:string)=>({id,newEmail:id+'@example.test',status:'approved',expiresAt:null});
const page=()=> <MemoryRouter><Routes>
  <Route path="/" element={<EmailChangePanel/>}/>
  <Route path="/login" element={<div>Sign in again</div>}/>
</Routes></MemoryRouter>;
function deferred(){
  let resolve!:(v:unknown)=>void;
  const promise=new Promise(r=>{resolve=r;});
  return {resolve,promise};
}
async function choose(id:string){
  fireEvent.click(await screen.findByRole('button',{name:new RegExp(id+'@example.test')}));
}
function submitCode(){
  fireEvent.change(screen.getByLabelText('New email verification code'),{target:{value:'123456'}});
  fireEvent.click(screen.getByRole('button',{name:'Verify and change email'}));
}
beforeEach(()=>{
  vi.clearAllMocks();
  mocks.user={id:'a',isGuest:false};mocks.token='token-a';mocks.stored='token-a';
  mocks.apiRequest.mockResolvedValue({available:true,items:[caseRow('a'),caseRow('other')]});
});
afterEach(cleanup);
describe('email recovery session isolation',()=>{
  it('ignores late completion from a previous account even before the auth context changes',async()=>{
    const held=deferred();
    mocks.apiRequest.mockImplementation((url:string)=>url.endsWith('/confirm')?held.promise:Promise.resolve({available:true,items:[caseRow('a')]}));
    const view=render(page());
    await choose('a');
    submitCode();
    mocks.stored='token-b';
    await act(async()=>{held.resolve({status:'completed'});});
    expect(mocks.logout).not.toHaveBeenCalled();
    expect(screen.queryByText('Sign in again')).toBeNull();
    mocks.user={id:'b',isGuest:false};mocks.token='token-b';
    mocks.apiRequest.mockResolvedValue({available:true,items:[caseRow('b')]});
    view.rerender(page());
    await screen.findByRole('button',{name:/b@example.test/});
    expect(screen.queryByRole('button',{name:/a@example.test/})).toBeNull();
  });
  it('does not launch an authorize request after the stored session changes',async()=>{
    render(page());
    await choose('a');
    fireEvent.change(screen.getByLabelText('Confirm current password'),{target:{value:'fixture-password'}});
    mocks.stored='token-b';
    fireEvent.click(screen.getByRole('button',{name:'Send verification to new email'}));
    expect(mocks.apiRequest.mock.calls.some(([url])=>url.endsWith('/authorize'))).toBe(false);
  });
  it('keeps an in-flight verification attached to its original case',async()=>{
    const held=deferred();
    mocks.apiRequest.mockImplementation((url:string)=>url.endsWith('/authorize')?held.promise:Promise.resolve({available:true,items:[caseRow('a'),caseRow('other')]}));
    render(page());
    await choose('a');
    fireEvent.change(screen.getByLabelText('Confirm current password'),{target:{value:'fixture-password'}});
    const submit=screen.getByRole('button',{name:'Send verification to new email'});
    fireEvent.click(submit);fireEvent.click(submit);
    const other=screen.getByRole('button',{name:/other@example.test/}) as HTMLButtonElement;
    expect(other.disabled).toBe(true);
    expect(mocks.apiRequest.mock.calls.filter(([url])=>url.endsWith('/authorize'))).toHaveLength(1);
    await act(async()=>{held.resolve({});});
    expect(other.disabled).toBe(false);
  });
  it('still signs out the confirmed current account',async()=>{
    mocks.apiRequest.mockImplementation((url:string)=>Promise.resolve(url.endsWith('/confirm')?{status:'completed',previousNoticeStatus:'provider_accepted'}:{available:true,items:[caseRow('a')]}));
    render(page());await choose('a');submitCode();
    await screen.findByText('Sign in again');
    expect(mocks.logout).toHaveBeenCalledTimes(1);
  });
});
