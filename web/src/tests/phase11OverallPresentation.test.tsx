import React from 'react';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { PostGameResultModal, type PostGameResultProps } from '../components/PostGameResultModal';

const mocks = vi.hoisted(() => ({
  apiRequest: vi.fn(),
  user: { id: 'human', username: 'QA', profile: { displayName: 'QA', countryCode: 'IN' }, ratings: { overall: { rating: 1256 } } },
}));
vi.mock('../services/api', () => ({ apiRequest: mocks.apiRequest, API_BASE_URL: '' }));
vi.mock('../services/authContext', () => ({ useAuth: () => ({ user: mocks.user, refreshUser: vi.fn(), loading: false }) }));
vi.mock('../components/PlayerAvatar', () => ({ PlayerAvatar: () => null }));
vi.mock('../components/CountryFlag', () => ({ CountryFlag: () => null }));
import { LeaderboardsPage } from '../pages/LeaderboardsPage';

const props: PostGameResultProps = {
  open: true, title: 'Victory!', outcomeKind: 'victory', outcome: 'white_win',
  terminationReason: 'checkmate', myColor: 'white', onClose: vi.fn(), scoreLabel: '1 – 0',
  whiteName: 'Hari', blackName: 'Aarav', moveCount: 10, pgn: '', reviewHref: '/review?matchId=test',
};

describe('Overall Elo presentation', () => {
  beforeEach(() => vi.clearAllMocks());
  afterEach(cleanup);
  it('uses one unified leaderboard endpoint and no five rating tabs', async () => {
    mocks.apiRequest.mockResolvedValue({ total: 1, currentUserRank: { rank: 1, rating: 1256 }, entries: [
      { id: 'human', rank: 1, rating: 1256, displayName: 'QA', handle: 'qa', countryCode: 'IN', gamesPlayed: 5, wins: 4, losses: 1, draws: 0, isAi: false, provisional: false },
    ] });
    render(<MemoryRouter><LeaderboardsPage /></MemoryRouter>);
    await waitFor(() => expect(screen.getByText('QA')).toBeTruthy());
    expect(mocks.apiRequest.mock.calls[0][0]).toContain('/api/v1/leaderboards/overall?category=humans');
    expect(screen.queryByText('AI Competitive')).toBeNull();
    expect(screen.queryByRole('button', { name: 'Rapid' })).toBeNull();
    expect(screen.getByText('1256')).toBeTruthy();
  });
  it('shows the actual overall transition on a ranked AI victory with no fake rewards', () => {
    render(<MemoryRouter><PostGameResultModal {...props} ratingDelta={16} ratingBefore={1240} ratingAfter={1256}
      ratingScopeLabel="Ranked" xpAwarded={0} apAwarded={0} blackMeta={{ displayName: 'Aarav', isAi: true, fixedRating: true, rating: 1250 }}/></MemoryRouter>);
    expect(screen.getByText('OVERALL ELO')).toBeTruthy();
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
    expect(screen.queryByText('OVERALL ELO')).toBeNull();
    expect(screen.getByText('+80')).toBeTruthy();
    expect(screen.getByText('+30')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Continue' }));
    expect(screen.getByText('Sprout Slimes')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Next opponent' }));
    expect(next).toHaveBeenCalledTimes(1);
  });
  it('does not show rating on a friend/casual game even if stale payload contains a delta', () => {
    render(<MemoryRouter><PostGameResultModal {...props} ratingScopeLabel="Unrated" ratingDelta={42} ratingBefore={1240} ratingAfter={1282}/></MemoryRouter>);
    expect(screen.queryByText('OVERALL ELO')).toBeNull();
    expect(screen.queryByText('+42')).toBeNull();
  });
});
