import React from 'react';
import { act, renderHook, waitFor, cleanup } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { AuthProvider, useAuth } from '../services/authContext';
import { setStoredToken } from '../services/api';

const me = { id: 'user-a', profile: { avatarVersion: 1 }, ratings: {} };
const response = (user: object) => new Response(JSON.stringify({user}), {status:200});
afterEach(() => { cleanup(); setStoredToken(null); vi.unstubAllGlobals(); });

describe('Confirmed avatar cache', () => {
  it('shows a confirmed photo immediately and rejects stale refresh responses/other sessions', async () => {
    setStoredToken('session-a');
    const fetchMock = vi.fn().mockResolvedValueOnce(response(me));
    vi.stubGlobal('fetch', fetchMock);
    const { result } = renderHook(() => useAuth(), {wrapper:AuthProvider});
    await waitFor(() => expect(result.current.user?.id).toBe('user-a'));
    let resolve!: (response: Response) => void;
    fetchMock.mockImplementationOnce(() => new Promise<Response>(r => { resolve=r; }));
    let stale!: Promise<void>;
    act(() => { stale=result.current.refreshUser(); });
    act(() => { expect(result.current.confirmAvatarVersion('user-a','session-a',1000001)).toBe(true); });
    expect(result.current.user?.profile.avatarVersion).toBe(1000001);
    await act(async () => { resolve(response(me)); await stale; });
    expect(result.current.user?.profile.avatarVersion).toBe(1000001);
    fetchMock.mockRejectedValueOnce(new Error('offline'));
    await act(async () => { await result.current.refreshUser(); });
    expect(result.current.user?.profile.avatarVersion).toBe(1000001);
    act(() => { result.current.setSession('session-b',{...me,id:'user-b'} as any); });
    expect(result.current.confirmAvatarVersion('user-a','session-a',0)).toBe(false);
    expect(result.current.user?.profile.avatarVersion).toBe(1);
    act(() => { expect(result.current.confirmAvatarVersion('user-b','session-b',0)).toBe(true); });
    expect(result.current.user?.profile.avatarVersion).toBe(0);
  });
});
