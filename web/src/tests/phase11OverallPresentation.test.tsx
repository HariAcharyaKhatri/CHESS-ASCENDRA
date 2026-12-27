import React from 'react';
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { PostGameResultModal, type PostGameResultProps } from '../components/PostGameResultModal';

const mocks = vi.hoisted(() => ({
  apiRequest: vi.fn(),
  user: { id: 'human', username: 'QA', profile: { displayName: 'QA', countryCode: 'IN' }, ratings: { blitz: { rating: 1256 }, rapid: {rating:1480} } },
}));
vi.mock('../services/api', () => ({ apiRequest: mocks.apiRequest, API_BASE_URL: '' }));
vi.mock('../services/authContext', () => ({ useAuth: () => ({ user: mocks.user, refreshUser: vi.fn(), loading: false }) }));
vi.mock('../components/PlayerAvatar', () => ({ PlayerAvatar: () => null }));
vi.mock('../components/CountryFlag', () => ({ CountryFlag: () => null }));
import { LeaderboardsPage } from '../pages/LeaderboardsPage';
import { HumanProfilePage } from '../pages/ProfilesAndHistoryPages';

const props: PostGameResultProps = {
  open: true, title: 'Victory!', outcomeKind: 'victory', outcome: 'white_win',
  terminationReason: 'checkmate', myColor: 'white', onClose: vi.fn(), scoreLabel: '1 – 0',
  whiteName: 'Hari', blackName: 'Aarav', moveCount: 10, pgn: '', reviewHref: '/review?matchId=test',
};

describe('Category Elo presentation', () => {
  beforeEach(() => vi.clearAllMocks());
  afterEach(cleanup);
  it('uses four distinct category leaderboards with no separate AI category', async () => {
    mocks.apiRequest.mockResolvedValue({ total: 1, currentUserRank: { rank: 1, rating: 1256 }, entries: [
      { id: 'human', rank: 1, rating: 1256, displayName: 'QA', handle: 'qa', countryCode: 'IN', gamesPlayed: 5, wins: 4, losses: 1, draws: 0, isAi: false, provisional: false },
    ] });
    render(<MemoryRouter><LeaderboardsPage /></MemoryRouter>);
    await waitFor(() => expect(screen.getByText('QA')).toBeTruthy());
    expect(mocks.apiRequest.mock.calls[0][0]).toContain('/api/v1/leaderboards/rapid?category=humans');
    for(const category of ['Bullet','Blitz','Rapid','Classical']) expect(screen.getByRole('button',{name:category})).toBeTruthy();
    fireEvent.click(screen.getByRole('button',{name:'Blitz'}));
    await waitFor(()=>expect(mocks.apiRequest.mock.calls.some(call=>String(call[0]).includes('/api/v1/leaderboards/blitz?'))).toBe(true));
    expect(screen.queryByText('AI Competitive')).toBeNull();
    await waitFor(()=>expect(screen.getByText('1256')).toBeTruthy());
  });
  it('keeps cosmetic admin-granted relics separate from earned and equipped relics', async () => {
    const grant = { id: 'relic_celestial', name: 'Celestial Relic', colorHex:'#E2B94D', provenance:'admin_granted' };
    const profile = {
      displayName:'Example Player', username:'example', userId:'example',
      onlineProgression:{verifiedRankedWins:0}, competitiveStats:{wins:20},
      equippedRelic:{name:'Unranked'}, ratings:{}, canViewRecentGames:false,
      grantedRelics:[grant,grant,{ id:'bad', name:'Invalid award',provenance:'earned' }],
    };
    mocks.apiRequest.mockImplementation((url:string)=> Promise.resolve(url.endsWith('/profiles/example')?profile:{}));
    const page = () => <MemoryRouter initialEntries={['/profile/example']}><Routes><Route path="/profile/:userId" element={<HumanProfilePage/>}/></Routes></MemoryRouter>;
    const first = render(page());
    await screen.findByText('Example Player');
    fireEvent.click(screen.getByRole('button',{name:'Awards'}));
    const granted = screen.getByRole('region',{name:'Admin-granted relics'});
    expect(within(granted).getAllByText('Celestial Relic')).toHaveLength(1);
    expect(within(granted).getAllByText('Admin-granted')).toHaveLength(1);
    expect(within(granted).queryByText('✓ Earned')).toBeNull();
    expect(screen.queryByText('Invalid award')).toBeNull();
    expect(within(screen.getByRole('region',{name:'Earned relic tiers'})).getByText('10 wins remaining')).toBeTruthy();
    expect(within(screen.getByRole('heading',{level:1})).getByText('Unranked')).toBeTruthy();
    first.unmount();
    delete (profile as any).grantedRelics;
    render(page());
    await screen.findByText('Example Player');
    fireEvent.click(screen.getByRole('button',{name:'Awards'}));
    expect(screen.queryByRole('region',{name:'Admin-granted relics'})).toBeNull();
  });
  it('shows the actual category transition on a ranked AI victory with no fake rewards', () => {
    render(<MemoryRouter><PostGameResultModal {...props} ratingDelta={16} ratingBefore={1240} ratingAfter={1256}
      ratingScopeLabel="Ranked · Blitz" ratingCategory="blitz" xpAwarded={0} apAwarded={0} blackMeta={{ displayName: 'Aarav', isAi: true, fixedRating: true, rating: 1250 }}/></MemoryRouter>);
    expect(screen.getByText('BLITZ ELO')).toBeTruthy();
    expect(screen.getByText('1,240')).toBeTruthy();
    expect(screen.getByText('1,256')).toBeTruthy();
    expect(screen.getByText('+16')).toBeTruthy();
    expect(screen.getByText('AI')).toBeTruthy();
    expect(screen.queryByText('Fixed')).toBeNull();
    expect(screen.queryByText('XP')).toBeNull();
    expect(screen.queryByText('AP')).toBeNull();
  });
  it('shows real campaign unlock and rewards without rating change, next opponent explicit', () => {
    const next = vi.fn();
    render(<MemoryRouter><PostGameResultModal {...props} ratingDelta={0} ratingBefore={1240} ratingAfter={1240} ratingScopeLabel="Kingdom campaign · Unrated" xpAwarded={80}
      apAwarded={30} kingdomUnlock={{ armyName: 'Sprout Slimes', nextBotName: 'Gobbo', nextBotElo: 400, onNextOpponent: next, onKingdomMap: vi.fn() }}/></MemoryRouter>);
    expect(screen.queryByText('BLITZ ELO')).toBeNull();
    expect(screen.getByText('+80')).toBeTruthy();
    expect(screen.getByText('+30')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Continue' }));
    expect(screen.getByText('Sprout Slimes')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Next opponent' }));
    expect(next).toHaveBeenCalledTimes(1);
  });
  it('does not show rating on a friend/casual game even if stale payload contains a delta', () => {
    render(<MemoryRouter><PostGameResultModal {...props} ratingScopeLabel="Unrated" ratingDelta={42} ratingBefore={1240} ratingAfter={1282}/></MemoryRouter>);
    expect(screen.queryByText('BLITZ ELO')).toBeNull();
    expect(screen.queryByText('+42')).toBeNull();
  });
});
