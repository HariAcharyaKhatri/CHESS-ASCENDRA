import React from 'react';
import {act, cleanup, fireEvent, render, screen} from '@testing-library/react';
import {MemoryRouter, Route, Routes} from 'react-router-dom';
import {afterEach, describe, expect, it, vi} from 'vitest';

const mocks = vi.hoisted(() => ({
  apiRequest: vi.fn(),
  refreshUser: vi.fn(async () => {}),
}));
vi.mock('../services/api', () => ({apiRequest: mocks.apiRequest, API_BASE_URL: ''}));
vi.mock('../services/authContext', () => ({
  useAuth: () => ({
    user: {id: 'u', profile: {privacySettings: {showCountry: true, showRecentGames: true, allowChallenges: true}}},
    refreshUser: mocks.refreshUser,
  }),
}));
vi.mock('../components/PlayerAvatar', () => ({PlayerAvatar: () => null}));
vi.mock('../components/CountryFlag', () => ({CountryFlag: () => null}));
vi.mock('../components/AvatarUploadModal', () => ({AvatarUploadModal: () => null}));
import {HumanProfilePage} from '../pages/ProfilesAndHistoryPages';

const saved = {userId: 'u', displayName: 'Saved name', username: 'user', bio: 'Saved bio', countryCode: 'IN', canViewRecentGames: false};
const changed = {...saved, displayName: 'New server name', bio: 'New server bio', countryCode: 'US'};
const form = () => ({
  name: screen.getByLabelText('Display Name') as HTMLInputElement,
  bio: screen.getByLabelText('Biography (optional)') as HTMLTextAreaElement,
  country: screen.getByLabelText('Country / Region') as HTMLSelectElement,
});
const open = () => fireEvent.click(screen.getByRole('button', {name: 'Edit Profile'}));
const focus = async () => {
  await act(async () => {window.dispatchEvent(new Event('focus'));});
};
const mount = () => render(<MemoryRouter initialEntries={['/profile/u']}><Routes><Route path="/profile/:userId" element={<HumanProfilePage/>}/></Routes></MemoryRouter>);
afterEach(() => {cleanup(); vi.restoreAllMocks(); mocks.apiRequest.mockReset();});

describe('profile edit draft isolation', () => {
  it('keeps typed values during focus refresh, and reopening starts from latest server data', async () => {
    let data = saved;
    mocks.apiRequest.mockImplementation(async (url: string) => url.endsWith('/profiles/u') ? data : {});
    vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible');
    mount();
    await screen.findByRole('heading', {name: /Saved name/});
    open();
    fireEvent.change(form().name, {target: {value: 'Draft name'}});
    fireEvent.change(form().bio, {target: {value: 'Draft bio'}});
    fireEvent.change(form().country, {target: {value: 'JP'}});
    data = changed;
    await focus();
    await screen.findByRole('heading', {name: /New server name/});
    expect([form().name.value, form().bio.value, form().country.value]).toEqual(['Draft name', 'Draft bio', 'JP']);
    fireEvent.click(screen.getByRole('button', {name: 'Cancel'}));
    open();
    expect([form().name.value, form().bio.value, form().country.value]).toEqual(['New server name', 'New server bio', 'US']);
  });

  it('retains the open draft if a focus refresh fails', async () => {
    let fail = false;
    mocks.apiRequest.mockImplementation(async (url: string) => {
      if (!url.endsWith('/profiles/u')) return {};
      if (fail) throw new Error('Offline');
      return saved;
    });
    vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible');
    mount();
    await screen.findByRole('heading', {name: /Saved name/});
    open();
    fireEvent.change(form().name, {target: {value: 'My draft'}});
    fail = true;
    await focus();
    expect(form().name.value).toBe('My draft');
    expect(screen.getByRole('dialog', {name: 'Edit Profile'})).toBeTruthy();
    expect(screen.getAllByText('Offline').length).toBeGreaterThan(0);
  });
});
