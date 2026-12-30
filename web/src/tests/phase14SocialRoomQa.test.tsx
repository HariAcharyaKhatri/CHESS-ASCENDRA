import React from 'react';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => ({
  apiRequest: vi.fn(), refreshChallenges: vi.fn(),
  user: { id: 'me', username: 'me' },
  incomingChallenges: [], outgoingChallenges: [],
  socket: undefined as { on: (event: string, callback: () => void) => void; off: (event: string, callback: () => void) => void } | undefined,
}));
vi.mock('../services/api', () => ({ apiRequest: mocks.apiRequest, API_BASE_URL: '' }));
vi.mock('../services/authContext', () => ({ useAuth: () => ({ user: mocks.user }) }));
vi.mock('../services/realtimeContext', () => ({ useRealtime: () => mocks }));
vi.mock('../components/PlayerAvatar', () => ({ PlayerAvatar: () => null }));
vi.mock('../components/CountryFlag', () => ({ CountryFlag: () => null }));
import { FriendsPage, PrivateRoomsPage } from '../pages/SocialAndRoomsPages';

function deferred<T>() {
  let resolve!: (value: T) => void;
  const promise = new Promise<T>(r => { resolve = r; });
  return { promise, resolve };
}
const room = { roomCode: 'ABC123', timeControlLabel: '5+0', mode: 'casual', status: 'open' };
beforeEach(() => {
  vi.clearAllMocks();
  mocks.socket = undefined;
  mocks.apiRequest.mockReset();
  mocks.apiRequest.mockImplementation(async () => ({}));
});
afterEach(() => { cleanup(); vi.unstubAllGlobals(); vi.useRealTimers(); });

describe('Social and private room regressions', () => {
  it('refreshes a visible friend list when another session removes a friend', async () => {
    const listeners = new Map<string, () => void>();
    mocks.socket = {
      on: (event, callback) => { listeners.set(event, callback); },
      off: (event, callback) => { if (listeners.get(event) === callback) listeners.delete(event); },
    };
    let friends = [{ id: 'pal', username: 'Friend Pal' }];
    mocks.apiRequest.mockImplementation(async (url: string) =>
      url === '/api/v1/friends' ? { friends } : {});
    const { unmount } = render(<MemoryRouter><FriendsPage /></MemoryRouter>);
    await screen.findByText('Friend Pal');
    friends = [];
    expect(listeners.has('friend:changed')).toBe(true);
    await act(async () => listeners.get('friend:changed')?.());
    await waitFor(() => expect(screen.queryByText('Friend Pal')).toBeNull());
    await screen.findByText(/No friends added/);
    unmount();
    expect(listeners.has('friend:changed')).toBe(false);
  });

  it('does not overwrite a newer search with a slower earlier search', async () => {
    const old = deferred<any>();
    mocks.apiRequest.mockImplementation(async (url: string) => {
      if (url.includes('?q=old')) return old.promise;
      if (url.includes('?q=new')) return { users: [{ id: 'new', username: 'New result' }] };
      return {};
    });
    render(<MemoryRouter><FriendsPage /></MemoryRouter>);
    const input = screen.getByPlaceholderText('Search username…');
    fireEvent.change(input, { target: { value: 'old' } });
    fireEvent.click(screen.getByRole('button', { name: 'Search' }));
    fireEvent.change(input, { target: { value: 'new' } });
    fireEvent.click(screen.getByRole('button', { name: 'Search' }));
    await screen.findByText('New result');
    await act(async () => old.resolve({ users: [{ id: 'old', username: 'Old result' }] }));
    expect(screen.queryByText('Old result')).toBeNull();
    expect(screen.queryByText('New result')).not.toBeNull();
  });

  it('does not display an inspected room after its input changes', async () => {
    const inspect = deferred<any>();
    mocks.apiRequest.mockReturnValue(inspect.promise);
    render(<MemoryRouter><PrivateRoomsPage /></MemoryRouter>);
    const input = screen.getByPlaceholderText('e.g. A1B2C3');
    fireEvent.change(input, { target: { value: 'ABC123' } });
    fireEvent.click(screen.getByRole('button', { name: 'Inspect Room' }));
    fireEvent.change(input, { target: { value: 'XYZ456' } });
    await act(async () => inspect.resolve({ room }));
    expect(screen.queryByRole('button', { name: 'Join Casual Match' })).toBeNull();
  });

  it('allows the authenticated guest to resume an ongoing room after a lost join response', async () => {
    const startedRoom = { ...room, status: 'started', guestUserId: 'me', matchId: 'existing-match' };
    mocks.apiRequest.mockImplementation(async (_url: string, opts?: any) =>
      opts?.method === 'POST' ? {match: {id: 'existing-match'}} :
        {room: startedRoom, match: {id: 'existing-match', status: 'waiting_for_players'}});
    render(<MemoryRouter initialEntries={['/rooms']}><Routes><Route path="/rooms" element={<PrivateRoomsPage/>}/><Route path="/play" element={<div>Match recovered</div>}/></Routes></MemoryRouter>);
    fireEvent.change(screen.getByPlaceholderText('e.g. A1B2C3'), {target:{value:'ABC123'}});
    fireEvent.click(screen.getByRole('button',{name:'Inspect Room'}));
    fireEvent.click(await screen.findByRole('button',{name:'Resume Match'}));
    await screen.findByText('Match recovered');
    expect(mocks.apiRequest.mock.calls.filter(c => c[1]?.method === 'POST')).toHaveLength(1);
  });

  it('does not overlap slow private-room polls and retries after completion', async () => {
    vi.useFakeTimers();
    const slow = deferred<any>();
    let polls = 0;
    mocks.apiRequest.mockImplementation(async (url: string, opts?: any) => {
      if (opts?.method === 'POST') return room;
      if (url.endsWith('ABC123')) { polls++; return polls === 1 ? slow.promise : {room}; }
      return {};
    });
    const {unmount}=render(<MemoryRouter><PrivateRoomsPage /></MemoryRouter>);
    await act(async () => { fireEvent.click(screen.getByRole('button',{name:'Create Private Room'})); });
    expect(polls).toBe(1);
    await act(async () => vi.advanceTimersByTimeAsync(9000));
    expect(polls).toBe(1);
    await act(async () => slow.resolve({room}));
    await act(async () => vi.advanceTimersByTimeAsync(3000));
    expect(polls).toBe(2);
    unmount();
    await act(async () => vi.advanceTimersByTimeAsync(9000));
    expect(polls).toBe(2);
  });

  it('preserves the old room when cancelling failed, rather than create a second room', async () => {
    mocks.apiRequest.mockImplementation(async (url: string, opts?: any) => {
      if (opts?.method === 'DELETE') throw new Error('Network unavailable');
      if (opts?.method === 'POST') return room;
      if (url.endsWith('ABC123')) return { room };
      return {};
    });
    render(<MemoryRouter><PrivateRoomsPage /></MemoryRouter>);
    fireEvent.click(screen.getByRole('button', { name: 'Create Private Room' }));
    await screen.findByText('ABC123');
    fireEvent.click(screen.getByRole('button', { name: 'Generate New Room ID' }));
    await screen.findByText('Network unavailable');
    expect(screen.queryByText('ABC123')).not.toBeNull();
    expect(mocks.apiRequest.mock.calls.filter(c => c[1]?.method === 'POST')).toHaveLength(1);
  });

  it('joins the match when the other player accepted during room replacement', async () => {
    let cancellationAttempted = false;
    mocks.apiRequest.mockImplementation(async (_url: string, opts?: any) => {
      if (opts?.method === 'DELETE') { cancellationAttempted = true; return { cancelled: false }; }
      if (opts?.method === 'POST') return room;
      return cancellationAttempted ? { room, match: { id: 'started-match' } } : { room };
    });
    render(<MemoryRouter initialEntries={['/rooms']}><Routes><Route path="/rooms" element={<PrivateRoomsPage/>}/><Route path="/play" element={<div>Match started</div>}/></Routes></MemoryRouter>);
    fireEvent.click(screen.getByRole('button', { name: 'Create Private Room' }));
    await screen.findByText('ABC123');
    fireEvent.click(screen.getByRole('button', { name: 'Generate New Room ID' }));
    await screen.findByText('Match started');
    expect(mocks.apiRequest.mock.calls.filter(c => c[1]?.method === 'POST')).toHaveLength(1);
  });

  it('allows replacing a room that was confirmed expired', async () => {
    let cancelled = false;
    mocks.apiRequest.mockImplementation(async (_url: string, opts?: any) => {
      if (opts?.method === 'DELETE') { cancelled = true; return { cancelled: false }; }
      if (opts?.method === 'POST') return cancelled ? { ...room, roomCode: 'NEW123' } : room;
      if (cancelled && _url.endsWith('ABC123')) throw Object.assign(new Error('Room not found'), {status: 404});
      return { room };
    });
    render(<MemoryRouter><PrivateRoomsPage /></MemoryRouter>);
    fireEvent.click(screen.getByRole('button', { name: 'Create Private Room' }));
    await screen.findByText('ABC123');
    fireEvent.click(screen.getByRole('button', { name: 'Generate New Room ID' }));
    await screen.findByText('NEW123');
    expect(mocks.apiRequest.mock.calls.filter(c => c[1]?.method === 'POST')).toHaveLength(2);
    expect(screen.queryByText('ABC123')).toBeNull();
  });

  it('does not claim copied when clipboard permission is missing', async () => {
    vi.stubGlobal('navigator', Object.create(navigator, { clipboard: { value: undefined } }));
    mocks.apiRequest.mockImplementation(async (_url: string, opts?: any) => opts?.method === 'POST' ? room : { room });
    render(<MemoryRouter><PrivateRoomsPage /></MemoryRouter>);
    fireEvent.click(screen.getByRole('button', { name: 'Create Private Room' }));
    await screen.findByText('ABC123');
    fireEvent.click(screen.getByRole('button', { name: 'Copy Code' }));
    await waitFor(() => expect(screen.queryByRole('button', { name: 'Copied!' })).toBeNull());
    expect(screen.queryByText(/copy.*manually/i)).not.toBeNull();
  });
});
