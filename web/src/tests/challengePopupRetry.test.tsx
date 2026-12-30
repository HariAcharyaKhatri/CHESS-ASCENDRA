import React from 'react';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { MemoryRouter } from 'react-router-dom';

const mock = vi.hoisted(() => ({
  activePopup: null as any,
  challengeBadgeCount: 1,
  isInActiveGame: false,
  lastNotice: null as string | null,
  dismissPopup: vi.fn(),
  respondChallenge: vi.fn(),
  clearLastNotice: vi.fn(),
}));
vi.mock('../services/realtimeContext', () => ({ useRealtime: () => mock }));
vi.mock('../components/PlayerAvatar', () => ({ PlayerAvatar: () => null }));
vi.mock('../components/CountryFlag', () => ({ CountryFlag: () => null }));
import { ChallengePopup } from '../components/ChallengePopup';

const challenge = (id: string) => ({
  id, challengerId: id, challengerDisplayName: id, challengerRating: 1200,
  timeControlLabel: '5+0', mode: 'ranked',
  expiresAt: new Date(Date.now() + 30000).toISOString(),
});
const view = () => <MemoryRouter><ChallengePopup /></MemoryRouter>;
const deferred = () => {
  let resolve!: () => void;
  const promise = new Promise<void>(r => { resolve = r; });
  return { promise, resolve };
};
afterEach(() => { cleanup(); vi.resetAllMocks(); mock.activePopup = null; mock.lastNotice = null; });

describe('Challenge popup response retry', () => {
  it('shows a failed response notice and permits a retry before expiry', async () => {
    mock.activePopup = challenge('one');
    const request = deferred();
    mock.respondChallenge.mockImplementationOnce(() => request.promise).mockResolvedValue(undefined);
    const { rerender } = render(view());
    const accept = screen.getByRole('button', { name: 'Accept Ranked' }) as HTMLButtonElement;
    fireEvent.click(accept);
    expect(accept.disabled).toBe(true);
    fireEvent.click(accept);
    expect(mock.respondChallenge).toHaveBeenCalledTimes(1);
    await act(async () => {
      mock.lastNotice = 'Network temporarily unavailable';
      request.resolve();
    });
    rerender(view());
    expect(screen.getByRole('status').textContent).toContain('Network temporarily unavailable');
    expect(accept.disabled).toBe(false);
    fireEvent.click(accept);
    await waitFor(() => expect(mock.respondChallenge).toHaveBeenCalledTimes(2));
    expect(mock.respondChallenge).toHaveBeenLastCalledWith('one', true, 'ranked');
  });
  it('does not unlock another popup while its response is pending', async () => {
    mock.activePopup = challenge('one');
    const first = deferred(), second = deferred();
    mock.respondChallenge.mockImplementationOnce(() => first.promise).mockImplementationOnce(() => second.promise);
    const { rerender } = render(view());
    fireEvent.click(screen.getByRole('button', { name: 'Accept Ranked' }));
    mock.activePopup = challenge('two');
    rerender(view());
    const decline = screen.getByRole('button', { name: 'Decline' }) as HTMLButtonElement;
    expect(decline.disabled).toBe(false);
    fireEvent.click(decline);
    expect(decline.disabled).toBe(true);
    await act(async () => first.resolve());
    expect(decline.disabled).toBe(true);
    await act(async () => second.resolve());
    expect(decline.disabled).toBe(false);
  });
});
