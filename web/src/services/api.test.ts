import {afterEach, describe,expect,it,vi} from 'vitest';
import {apiRequest} from './api';
afterEach(()=>{vi.useRealTimers();vi.unstubAllGlobals();});
describe('API deadline',()=>{
  it.each([false,true])('bounds a stalled request (headers received=%s) without retry',async(headers)=>{
    vi.useFakeTimers();
    const fetch = vi.fn((_url: string, _options: RequestInit)=>headers ? Promise.resolve({ok:true,text:()=>new Promise(()=>{})}) : new Promise(()=>{}));
    vi.stubGlobal('fetch',fetch);
    const p=apiRequest('/fixture',{method:'POST',body:{test:true},timeoutMs:100}).catch(err=>err);
    await vi.advanceTimersByTimeAsync(100);
    expect(await p).toMatchObject({status:408,code:'REQUEST_TIMEOUT'});
    expect(fetch).toHaveBeenCalledTimes(1);
    expect(fetch.mock.calls[0][1].signal?.aborted).toBe(true);
  });
});
