import React from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { cleanup, render, fireEvent, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { RegisterPage } from '../pages/AuthPages';
import { countryFromLocaleTag, suggestCountryFromLocale } from '../utils/countrySuggest';
import { apiRequest, setStoredToken } from '../services/api';
const fakeAuth=vi.hoisted(()=>({ user:null as any, token:null as string|null, setSession:vi.fn() }));
vi.mock('../services/authContext',()=>({useAuth:()=>fakeAuth}));
vi.mock('../services/api',async original=>({...await original<typeof import('../services/api')>(),apiRequest:vi.fn()}));

describe('country region suggestion and signup choice',()=>{
  beforeEach(()=>{
    vi.resetAllMocks();
    fakeAuth.user=null; fakeAuth.token=null; setStoredToken(null);
    vi.spyOn(navigator,'language','get').mockReturnValue('en-IN');
    vi.mocked(apiRequest).mockImplementation(async(path)=>path.includes('/auth/register')?{token:'fixture',user:{id:'local'}}:{documents:[
      {docType:'terms_of_service',version:'1',contentHash:'a'.repeat(64),publicationStatus:'draft'},
      {docType:'privacy_policy',version:'1',contentHash:'b'.repeat(64),publicationStatus:'draft'},
    ],available:true});
  });
  afterEach(()=>{cleanup();setStoredToken(null);vi.restoreAllMocks();});
  it('extracts only explicit locale region; no language, extension, or unsupported region guesses',()=>{
    expect(countryFromLocaleTag('en-IN')?.code).toBe('IN');
    expect(countryFromLocaleTag('zh-Hant-TW')?.code).toBe('TW');
    expect(countryFromLocaleTag('hi_IN')?.code).toBe('IN');
    for(const tag of ['en','hi','zh-Hant','en-u-ca-gregory','en-001','en-ZZ','en-UN','bad locale']) expect(countryFromLocaleTag(tag)).toBeNull();
    expect(suggestCountryFromLocale()?.code).toBe('IN');
  });
  function renderSignup(){return render(<MemoryRouter><RegisterPage/></MemoryRouter>);}
  async function submit(container:HTMLElement){
    fireEvent.change(screen.getByPlaceholderText('e.g. Hari_99'),{target:{value:'FixtureCountry'}});
    fireEvent.change(container.querySelector('input[type=email]')!,{target:{value:'fixture@example.test'}});
    fireEvent.change(container.querySelector('input[type=password]')!,{target:{value:'fixturePass123'}});
    await waitFor(()=>expect((screen.getByRole('checkbox') as HTMLInputElement).disabled).toBe(false));
    fireEvent.click(screen.getByRole('checkbox'));
    fireEvent.click(screen.getByRole('button',{name:/Beginner/}));
  fireEvent.submit(container.querySelector('form')!);
    await waitFor(()=>expect(apiRequest).toHaveBeenCalledWith('/api/v1/auth/register',expect.any(Object)));
    return vi.mocked(apiRequest).mock.calls.find(([path])=>path==='/api/v1/auth/register')?.[1]?.body;
  }
  it('prefills an editable locale region and submits that region',async()=>{
    const {container}=renderSignup();
    expect((screen.getByLabelText('Country / Region (optional)') as HTMLSelectElement).value).toBe('IN');
    expect(await submit(container)).toMatchObject({countryCode:'IN'});
  });
  it('respects explicit replacement and Unspecified instead of inferred locale',async()=>{
    const {container}=renderSignup();
    const select=screen.getByLabelText('Country / Region (optional)');
    fireEvent.change(select,{target:{value:'NP'}});
    fireEvent.change(select,{target:{value:'UN'}});
    expect(await submit(container)).toMatchObject({countryCode:'UN'});
  });
  it('preserves existing guest choice rather than replacing it with locale',async()=>{
    fakeAuth.user={id:'guest',isGuest:true,profile:{countryCode:'NP'}};fakeAuth.token='guest-fixture';setStoredToken('guest-fixture');
    const {container}=renderSignup();
    expect((screen.getByLabelText('Country / Region (optional)') as HTMLSelectElement).value).toBe('NP');
    expect(await submit(container)).toMatchObject({countryCode:undefined});
  });
});
