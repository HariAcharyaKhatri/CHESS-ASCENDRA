import React from 'react';
import { act, renderHook, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { AuthProvider, useAuth, type UserSummary } from './authContext';
import { ApiError, apiRequest, setStoredToken, getStoredToken } from './api';

vi.mock('./api', async (importOriginal) => ({
  ...await importOriginal<typeof import('./api')>(),
  apiRequest: vi.fn(),
}));
const user = (id: string) => ({ id, profile: {displayName: id}, ratings: {} }) as UserSummary;
const wrapper = ({children}: React.PropsWithChildren) => <AuthProvider>{children}</AuthProvider>;
describe('session recovery', () => {
  beforeEach(() => { vi.resetAllMocks(); localStorage.clear(); });
  it('keeps token when initial refresh fails, permits retry', async () => {
    setStoredToken('qa-token');
    vi.mocked(apiRequest).mockRejectedValueOnce(new TypeError('Failed to fetch')).mockResolvedValueOnce(user('a'));
    const {result} = renderHook(useAuth,{wrapper});
    await waitFor(()=>expect(result.current.loading).toBe(false));
    expect(getStoredToken()).toBe('qa-token');
    expect(result.current.sessionError).toBeTruthy();
    expect(result.current.user).toBeNull();
    await act(async()=>result.current.refreshUser());
    expect(result.current.user?.id).toBe('a');
    expect(result.current.sessionError).toBeNull();
  });
  it('keeps known user on 503 and signs out on definitive 401', async () => {
    setStoredToken('qa-token');
    vi.mocked(apiRequest).mockResolvedValueOnce(user('a')).mockRejectedValueOnce(new ApiError(503,'Down')).mockRejectedValueOnce(new ApiError(401,'Expired'));
    const {result} = renderHook(useAuth,{wrapper});
    await waitFor(()=>expect(result.current.user?.id).toBe('a'));
    await act(async()=>result.current.refreshUser());
    expect(result.current.user?.id).toBe('a');
    expect(getStoredToken()).toBe('qa-token');
    expect(result.current.sessionError).toBeTruthy();
    await act(async()=>result.current.refreshUser());
    expect(result.current.user).toBeNull();
    expect(result.current.loading).toBe(false);
    expect(getStoredToken()).toBeNull();
  });
  it('late 401 from prior account cannot clear new login', async () => {
    setStoredToken('qa-old');
    let reject!: (e: unknown)=>void;
    vi.mocked(apiRequest).mockReturnValueOnce(new Promise((_,r)=>{reject=r;}));
    const {result} = renderHook(useAuth,{wrapper});
    act(()=>result.current.setSession('qa-new',user('b')));
    await act(async()=>reject(new ApiError(401,'Expired')));
    expect(result.current.user?.id).toBe('b');
    expect(getStoredToken()).toBe('qa-new');
  });
  it('late success cannot restore logged-out account', async () => {
    setStoredToken('qa-old');
    let resolve!: (u: UserSummary)=>void;
    vi.mocked(apiRequest).mockReturnValueOnce(new Promise(r=>{resolve=r;}));
    const {result} = renderHook(useAuth,{wrapper});
    act(()=>result.current.logout());
    await act(async()=>resolve(user('a')));
    expect(result.current.user).toBeNull();
    expect(getStoredToken()).toBeNull();
    expect(result.current.loading).toBe(false);
  });
});
