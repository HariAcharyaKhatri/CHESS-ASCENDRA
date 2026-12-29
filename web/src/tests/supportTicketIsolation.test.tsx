import React from 'react';
import {act, cleanup, fireEvent, render, screen, waitFor} from '@testing-library/react';
import {MemoryRouter} from 'react-router-dom';
import {afterEach, beforeEach, describe, expect, it, vi} from 'vitest';

const mocks=vi.hoisted(()=>({apiRequest:vi.fn()}));
vi.mock('../services/api',()=>({apiRequest:mocks.apiRequest}));
vi.mock('../services/authContext',()=>({useAuth:()=>({user:{id:'tester'},loading:false})}));
vi.mock('../components/EmailChangePanel',()=>({EmailChangePanel:()=>null}));
import {HelpSupportPage} from '../pages/HelpSupportPage';

const ticket=(id:string)=>({id,userId:'tester',subject:'Ticket '+id,category:'other',priority:'normal',
  status:'open',matchId:null,createdAt:'2026-12-29T12:00:00Z',updatedAt:'2026-12-29T12:00:00Z',messages:[] as Array<{id:string;actorId:string;body:string;createdAt:string}>});
const A=ticket('A'),B=ticket('B'),C=ticket('C');
const list={items:[A,B],total:2};
function deferred<T>() {
  let resolve!:(value:T)=>void;
  const promise=new Promise<T>(done=>{resolve=done});
  return {promise,resolve};
}
const renderSupport=()=>render(<MemoryRouter><HelpSupportPage/></MemoryRouter>);
async function select(id:string){
  fireEvent.click(await screen.findByRole('button',{name:new RegExp('Ticket '+id)}));
  await screen.findByRole('heading',{name:'Ticket '+id});
}
const draft=()=>screen.getByRole('textbox',{name:'Reply'}) as HTMLTextAreaElement;
const send=()=>screen.getByRole('button',{name:'Send reply'});
describe('support ticket view and draft isolation',()=>{
  beforeEach(()=>{ mocks.apiRequest.mockReset(); });
  afterEach(cleanup);

  it('preserves independent drafts when switching tickets', async()=>{
    mocks.apiRequest.mockImplementation(async(url:string)=>url.includes('?page=')?list:url.endsWith('/A')?A:B);
    renderSupport();
    await select('A');
    fireEvent.change(draft(),{target:{value:'Draft for A'}});
    await select('B');
    expect(draft().value).toBe('');
    fireEvent.change(draft(),{target:{value:'Draft for B'}});
    await select('A');
    expect(draft().value).toBe('Draft for A');
    await select('B');
    expect(draft().value).toBe('Draft for B');
  });

  it('does not reopen A or clear B when an A reply finishes late',async()=>{
    const post=deferred<unknown>();
    mocks.apiRequest.mockImplementation(async(url:string,opts?:{method?:string})=>{
      if(url.includes('?page='))return list;
      if(opts?.method==='POST')return post.promise;
      return url.endsWith('/A')?A:B;
    });
    renderSupport();
    await select('A');
    fireEvent.change(draft(),{target:{value:'Send only to A'}});
    fireEvent.click(send());
    await select('B');
    fireEvent.change(draft(),{target:{value:'B remains unsent'}});
    await act(async()=>{post.resolve({});await post.promise;});
    await waitFor(()=>expect(screen.getByRole('heading',{name:'Ticket B'})).toBeTruthy());
    expect(draft().value).toBe('B remains unsent');
    expect(mocks.apiRequest).toHaveBeenCalledWith('/api/v1/support/tickets/A/replies',{method:'POST',body:{message:'Send only to A'}});
    await select('A');
    expect(draft().value).toBe('');
  });

  it('ignores a delayed A thread reload after normal reply success and switching to B',async()=>{
    const refresh=deferred<typeof A>();
    let getsA=0;
    mocks.apiRequest.mockImplementation(async(url:string,opts?:{method?:string})=>{
      if(url.includes('?page='))return list;
      if(opts?.method==='POST')return {};
      if(url.endsWith('/A'))return ++getsA===1?A:refresh.promise;
      return B;
    });
    renderSupport();
    await select('A');
    fireEvent.change(draft(),{target:{value:'Reply A'}});
    fireEvent.click(send());
    await waitFor(()=>expect(getsA).toBe(2));
    await select('B');
    fireEvent.change(draft(),{target:{value:'Draft B'}});
    await act(async()=>{refresh.resolve(A);await refresh.promise;});
    expect(screen.getByRole('heading',{name:'Ticket B'})).toBeTruthy();
    expect(draft().value).toBe('Draft B');
  });

  it('keeps newly selected ticket after an earlier creation completes',async()=>{
    const post=deferred<typeof C>();
    mocks.apiRequest.mockImplementation(async(url:string,opts?:{method?:string})=>{
      if(url.includes('?page='))return list;
      if(opts?.method==='POST')return post.promise;
      return url.endsWith('/A')?A:B;
    });
    renderSupport();
    await screen.findByRole('button',{name:/Ticket A/});
    fireEvent.click(screen.getByRole('button',{name:'New ticket'}));
    fireEvent.change(screen.getByRole('textbox',{name:'Subject'}),{target:{value:'New support case'}});
    fireEvent.change(screen.getByRole('textbox',{name:'What happened?'}),{target:{value:'Something went wrong.'}});
    fireEvent.click(screen.getByRole('button',{name:'Submit ticket'}));
    await select('B');
    await act(async()=>{post.resolve(C);await post.promise;});
    expect(screen.getByRole('heading',{name:'Ticket B'})).toBeTruthy();
  });

  it('refreshes same-thread reply without losing newer typed draft or duplicating POST',async()=>{
    const post=deferred<unknown>();
    const received={...A,messages:[{id:'m1',actorId:'tester',body:'Sent message',createdAt:A.createdAt}]};
    let getsA=0;
    mocks.apiRequest.mockImplementation(async(url:string,opts?:{method?:string})=>{
      if(url.includes('?page='))return list;
      if(opts?.method==='POST')return post.promise;
      return ++getsA===1?A:received;
    });
    renderSupport();
    await select('A');
    fireEvent.change(draft(),{target:{value:'Sent message'}});
    const button=send();
    fireEvent.click(button);fireEvent.click(button);
    fireEvent.change(draft(),{target:{value:'Next message'}});
    await act(async()=>{post.resolve({});await post.promise;});
    await screen.findByText('Sent message');
    expect(draft().value).toBe('Next message');
    expect(mocks.apiRequest.mock.calls.filter(([url])=>url.endsWith('/replies'))).toHaveLength(1);
  });
});
