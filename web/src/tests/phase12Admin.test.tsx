import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, renderHook, screen, waitFor } from '@testing-library/react';
import { isAdminDesktop, secureAdminRequest, useAdminAccess } from '../services/adminAccess';
import { ActionDialog } from '../admin/primitives';
import { restrictionAction } from '../admin/Players';

const auth=vi.hoisted(()=>({user:{id:'owner',isGuest:false} as any,token:'ordinary-access-token' as string|null,loading:false}));
vi.mock('../services/authContext',()=>({useAuth:()=>auth}));
const desktopMedia=(matches:boolean)=>vi.stubGlobal('matchMedia',vi.fn(()=>({matches,addEventListener:vi.fn(),removeEventListener:vi.fn()})));
beforeEach(()=>{auth.user={id:'owner',isGuest:false};auth.token='ordinary-access-token';auth.loading=false;desktopMedia(true);localStorage.clear();});
afterEach(()=>{cleanup();vi.unstubAllGlobals();vi.restoreAllMocks();});
describe('Phase 12 desktop admin presentation and request isolation',()=>{
  it('does not query admin entitlement for mobile or guest users',()=>{
    const request=vi.fn();vi.stubGlobal('fetch',request);
    desktopMedia(false);
    const mobile=renderHook(()=>useAdminAccess());
    expect(mobile.result.current.eligible).toBe(false);
    expect(request).not.toHaveBeenCalled();
    mobile.unmount();desktopMedia(true);auth.user={id:'guest',isGuest:true};
    const guest=renderHook(()=>useAdminAccess());
    expect(guest.result.current.eligible).toBe(false);
    expect(request).not.toHaveBeenCalled();
  });
  it('denies ordinary accounts and never trusts a local storage flag',async()=>{
    localStorage.setItem('admin','true');
    const request=vi.fn().mockResolvedValue({ok:true,json:async()=>({eligible:false,configured:false})});
    vi.stubGlobal('fetch',request);
    const {result}=renderHook(()=>useAdminAccess());
    await waitFor(()=>expect(result.current.checking).toBe(false));
    expect(result.current.eligible).toBe(false);
    expect(request).toHaveBeenCalledTimes(1);
  });
  it('uses the regular bearer and ephemeral admin header together and never stores privileged token',async()=>{
    const request=vi.fn().mockResolvedValue({ok:true,json:async()=>({items:[]})});
    vi.stubGlobal('fetch',request);
    await secureAdminRequest('regular-bearer','/players',{adminSession:'private-session'});
    const [,options]=request.mock.calls[0];
    expect(options.headers.Authorization).toBe('Bearer regular-bearer');
    expect(options.headers['X-Ascendra-Admin-Session']).toBe('private-session');
    expect(options.cache).toBe('no-store');
    expect(localStorage.length).toBe(0);
  });
  it('requires deliberate confirmation of a permanent chat restriction and never turns it into an account ban',async()=>{
    const execute=vi.fn(async()=>{});
    render(<ActionDialog action={restrictionAction('fixture-player','chat','Fixture Player')} close={()=>{}} execute={execute}/>);
    fireEvent.change(screen.getByLabelText(/Restriction duration/),{target:{value:'permanent'}});
    fireEvent.change(screen.getByLabelText(/Reason category/),{target:{value:'abusive_language'}});
    fireEvent.change(screen.getByLabelText(/Reason \/ support ticket/),{target:{value:'Fixture-only moderation case'}});
    fireEvent.click(screen.getByRole('button',{name:'Confirm change'}));
    expect(execute).not.toHaveBeenCalled();
    fireEvent.click(screen.getByLabelText(/I confirm this player/));
    fireEvent.click(screen.getByRole('button',{name:'Confirm change'}));
    await waitFor(()=>expect(execute).toHaveBeenCalledTimes(1));
    const payload=(execute.mock.calls as any[])[0][1];
    expect(payload).toMatchObject({durationSeconds:null,type:'chat',reasonCategory:'abusive_language',reason:'Fixture-only moderation case'});
  });
});
