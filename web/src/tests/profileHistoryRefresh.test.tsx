import React from 'react';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { afterEach, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => ({ api: vi.fn() }));
vi.mock('../services/api', () => ({ apiRequest: mocks.api, API_BASE_URL: '' }));
vi.mock('../services/authContext', () => ({
  useAuth: () => ({ user: { id: 'u', profile: { privacySettings: {} } } }),
}));
vi.mock('../components/PlayerAvatar', () => ({ PlayerAvatar: () => null }));
vi.mock('../components/CountryFlag', () => ({ CountryFlag: () => null }));
vi.mock('../components/AvatarUploadModal', () => ({ AvatarUploadModal: () => null }));
import { HumanProfilePage } from '../pages/ProfilesAndHistoryPages';

afterEach(() => { cleanup(); mocks.api.mockReset(); });

it('restores expanded game history after returning to the profile tab', async () => {
  mocks.api.mockImplementation(async (url: string) => {
    if (url.includes('/matches?page=1')) return { matches: Array.from({ length: 25 }, (_, i) => ({ id: String(i), status: 'completed' })), total: 26 };
    if (url.includes('/matches?page=2')) return { matches: [{ id: 'last', status: 'completed', participants: { white: { displayName: 'Last player' } } }], total: 26 };
    if (url.includes('/rating-history')) return { series: {} };
    if (url.includes('/friends')) return { friends: [] };
    return { userId: 'u', username: 'user', displayName: 'Test player', canViewRecentGames: true, onlineStats: {} };
  });
  render(<MemoryRouter initialEntries={['/profile/u']}><Routes><Route path="/profile/:userId" element={<HumanProfilePage />} /></Routes></MemoryRouter>);
  await screen.findByRole('heading', { name: /Test player/ });
  fireEvent.click(screen.getByRole('button', { name: /Games/ }));
  fireEvent.click(await screen.findByRole('button', { name: 'Load more games' }));
  await screen.findByText('Last player');
  await act(async () => { window.dispatchEvent(new Event('focus')); });
  await waitFor(() => expect(screen.getByText('Last player')).toBeTruthy());
  expect(mocks.api.mock.calls.filter(([url]) => String(url).includes('/matches?page=2')).length).toBe(2);
});
