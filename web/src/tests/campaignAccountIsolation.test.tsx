import React from 'react';
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => ({
  user: null as any,
  request: vi.fn(),
  active: vi.fn(),
  start: vi.fn(),
  refresh: vi.fn(),
  panel: null as any,
}));
vi.mock('../services/authContext', () => ({ useAuth: () => ({ user: mocks.user, refreshUser: mocks.refresh }) }));
vi.mock('../services/api', () => ({ apiRequest: mocks.request, API_BASE_URL: '' }));
vi.mock('../services/campaignClient', () => ({
  listActiveCampaignMatches: mocks.active,
  startCampaignMatch: mocks.start,
}));
vi.mock('../components/CampaignPlayPanel', () => ({
  CampaignPlayPanel: (props: any) => {
    mocks.panel = props;
    return <div data-testid="campaign-board">{props.match.id}</div>;
  },
}));
vi.mock('../components/PlayerAvatar', () => ({ PlayerAvatar: () => null }));
import { CampaignPage } from '../pages/ProfilesAndHistoryPages';

function deferred<T>() {
  let resolve!: (value: T) => void;
  let reject!: (reason: Error) => void;
  const promise = new Promise<T>((ok, fail) => { resolve = ok; reject = fail; });
  return { promise, resolve, reject };
}
const user = (id: string) => ({
  id, username: id,
  profile: { displayName: id, highestDefeatedBotElo: 0 },
  ownedArmyIds: [],
  onlineProgression: { verifiedRankedGames: 0 },
});
const publicBot = { id: 'final', armyId: 'army', armyName: 'Army', kingName: 'King', targetElo: 3200, isFinalBoss: true };
const privateBot = { ...publicBot, progress: { unlocked: true, armyOwned: true, conquestWins: 2 } };
const match = (id: string) => ({ id, botId: 'final', status: 'active', mode: 'bot_campaign', moves: [] });
const view = () => <MemoryRouter><CampaignPage /></MemoryRouter>;
const flush = async (fn: () => void) => { await act(async () => { fn(); }); };

beforeEach(() => {
  vi.clearAllMocks();
  mocks.user = user('A');
  mocks.panel = null;
  mocks.request.mockResolvedValue({ bots: [publicBot] });
  mocks.active.mockResolvedValue({ matches: [] });
});
afterEach(cleanup);

describe('campaign account isolation', () => {
  it('discards delayed private bots and active matches after logout', async () => {
    const botsA = deferred<any>(); const matchesA = deferred<any>();
    mocks.request.mockImplementation((path: string) => path === '/api/v1/bots' ? botsA.promise : Promise.resolve({ bots: [publicBot] }));
    mocks.active.mockReturnValue(matchesA.promise);
    const { rerender } = render(view());
    mocks.user = null;
    rerender(view());
    await screen.findByText('King');
    await flush(() => { botsA.resolve({ bots: [privateBot] }); matchesA.resolve({ matches: [match('A-secret')] }); });
    expect(screen.queryByText('✓ Unlocked')).toBeNull();
    expect((screen.getByRole('progressbar', { name: 'Conquest wins' }) as HTMLProgressElement).value).toBe(0);
    expect(screen.queryByRole('button', { name: 'Resume Match' })).toBeNull();
    expect(screen.queryByTestId('campaign-board')).toBeNull();
  });

  it('does not carry an open board, old callbacks, draft, errors or late requests across accounts', async () => {
    mocks.request.mockResolvedValue({ bots: [privateBot] });
    mocks.active.mockResolvedValue({ matches: [match('A-secret')] });
    const { rerender } = render(view());
    await screen.findByRole('button', { name: 'Resume Match' });
    fireEvent.change(screen.getByPlaceholderText(/Optional custom FEN/), { target: { value: 'A-draft' } });
    fireEvent.click(screen.getByRole('button', { name: 'Resume Match' }));
    expect(screen.getByTestId('campaign-board').textContent).toBe('A-secret');
    const oldPanel = mocks.panel;
    mocks.user = { ...mocks.user, profile: { ...mocks.user.profile, displayName: 'A refreshed' } };
    rerender(view());
    expect(screen.getByTestId('campaign-board').textContent).toBe('A-secret');
    mocks.user = user('B');
    mocks.request.mockResolvedValue({ bots: [publicBot] });
    mocks.active.mockResolvedValue({ matches: [match('B-match')] });
    rerender(view());
    expect(screen.queryByTestId('campaign-board')).toBeNull();
    expect(screen.getByPlaceholderText(/Optional custom FEN/)).toHaveProperty('value', '');
    await screen.findByRole('button', { name: 'Resume Match' });
    await flush(() => { oldPanel.onMatchUpdated(match('A-secret')); oldPanel.onFinalized(); oldPanel.onClose(); });
    expect(mocks.refresh).not.toHaveBeenCalled();
    expect(screen.queryByTestId('campaign-board')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Resume Match' }));
    expect(screen.getByTestId('campaign-board').textContent).toBe('B-match');
  });

  it('discards delayed start and prior owner registry fallback results', async () => {
    const startA = deferred<any>();
    mocks.start.mockReturnValue(startA.promise);
    mocks.request.mockResolvedValue({ bots: [privateBot] });
    const { rerender } = render(view());
    fireEvent.click(await screen.findByRole('button', { name: 'Challenge' }));
    const botsB = deferred<any>();
    mocks.user = user('B');
    mocks.request.mockReturnValue(botsB.promise);
    rerender(view());
    await flush(() => { startA.resolve({ match: match('A-secret') }); botsB.resolve({ bots: [publicBot] }); });
    expect(screen.queryByTestId('campaign-board')).toBeNull();
    expect(screen.queryByText('✓ Unlocked')).toBeNull();
    expect(screen.queryByRole('button', { name: 'Resume Match' })).toBeNull();
  });

  it('ignores a delayed public fallback belonging to the previous signed-in owner', async () => {
    const fallbackA = deferred<any>();
    mocks.request.mockImplementation((path: string) => path === '/api/v1/bots' ? Promise.reject(new Error('Unavailable')) : fallbackA.promise);
    const { rerender } = render(view());
    await act(async () => {});
    expect(mocks.request).toHaveBeenCalledWith('/api/v1/config/registry', { auth: false });
    mocks.user = user('B');
    mocks.request.mockResolvedValue({ bots: [privateBot] });
    rerender(view());
    await screen.findByText('✓ Unlocked');
    await flush(() => fallbackA.resolve({ bots: [publicBot] }));
    expect(screen.getByText('✓ Unlocked')).toBeTruthy();
  });
});
