import React from 'react';
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { formatPlayButtonLabel, loadPlayPref, savePlayPref } from '../utils/playPrefs';
import {
  clearReviewBookmark,
  findTurningPoint,
  loadLatestReviewBookmark,
  loadReviewBookmark,
  saveReviewBookmark,
} from '../chess/reviewInsights';
import type { FullReviewedPly } from '../services/reviewSync';

const mocks = vi.hoisted(() => ({
  apiRequest: vi.fn(),
  refreshUser: vi.fn(),
  user: {
    id: 'u1',
    username: 'player1',
    profile: { displayName: 'Player 1', countryCode: 'UN', playerLevel: 1, totalXp: 0, apBalance: 0, highestDefeatedBotElo: 0 },
    ratings: {},
    ownedArmyIds: [],
    onlineProgression: { verifiedRankedWins: 0 },
  },
  incomingChallenges: [],
  connected: true,
}));
vi.mock('../services/api', () => ({ apiRequest: mocks.apiRequest, API_BASE_URL: '', ACTIVE_MATCH_KEY: 'test-active' }));
vi.mock('../services/authContext', () => ({ useAuth: () => ({ user: mocks.user, refreshUser: mocks.refreshUser, loading: false }) }));
vi.mock('../services/realtimeContext', () => ({ useRealtime: () => mocks }));
vi.mock('../components/PlayerAvatar', () => ({ PlayerAvatar: () => null }));
vi.mock('../components/CountryFlag', () => ({ CountryFlag: () => null }));
vi.mock('../components/ChessBoard', () => ({ ChessBoard: () => null }));
import { HomePage } from '../pages/HomePage';

function deferred<T>() {
  let resolve!: (v: T) => void;
  let reject!: (e: unknown) => void;
  const promise = new Promise<T>((r, j) => { resolve = r; reject = j; });
  return { promise, resolve, reject };
}

function makePly(overrides: Partial<FullReviewedPly>): FullReviewedPly {
  return {
    ply: 1,
    moveNumber: 1,
    side: 'w',
    san: 'e4',
    uci: 'e2e4',
    fenBefore: 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
    fenAfter: 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
    evalBefore: { type: 'cp', value: 20 },
    evalAfter: { type: 'cp', value: 20 },
    winProbBefore: 52,
    winProbAfter: 52,
    accuracy: 95,
    cpl: 0,
    label: 'best',
    depth: 12,
    selDepth: null,
    nodes: null,
    timeMs: null,
    wdl: { white: 52, draw: 30, black: 18 },
    bestMoveUci: 'e2e4',
    bestMoveSan: 'e4',
    pvSan: ['e4'],
    commentary: '',
    isCritical: false,
    ...overrides,
  };
}

beforeEach(() => {
  localStorage.clear();
  vi.clearAllMocks();
  mocks.apiRequest.mockReset();
  Object.defineProperty(navigator, 'onLine', { configurable: true, value: true });
});
afterEach(cleanup);

describe('Phase 41 helpers', () => {
  it('persists only play preset & mode preference and formats button label', () => {
    expect(loadPlayPref().label).toBe('10+0');
    savePlayPref({ label: '3+2', initialSeconds: 180, incrementSeconds: 2, mode: 'casual' });
    const pref = loadPlayPref();
    expect(pref).toEqual({
      label: '3+2',
      category: 'blitz',
      initialSeconds: 180,
      incrementSeconds: 2,
      mode: 'casual',
    });
    expect(formatPlayButtonLabel(pref)).toBe('Play 3+2 Blitz');
    localStorage.setItem('ascendra_last_play_pref_v1', '{bad json');
    expect(loadPlayPref().label).toBe('10+0');
  });

  it('scopes review bookmarks to player, game, compatible report, and exact move without storing PGN or chat', () => {
    const rows = [
      makePly({ ply: 1, moveNumber: 1, side: 'w', san: 'e4' }),
      makePly({ ply: 2, moveNumber: 1, side: 'b', san: 'Nf6' }),
    ];
    saveReviewBookmark({
      userId: 'u1',
      matchId: 'm1',
      ply: 2,
      moveLabel: '1…Nf6',
      flipped: true,
      totalPlies: 2,
      accuracyVersion: 'v4',
      reportLevel: 'normal',
      updatedAt: 1000,
    });
    const rawStored = localStorage.getItem('ascendra_review_bookmark_v1:u1:m1') ?? '';
    expect(rawStored).not.toMatch(/pgn|chat/i);
    expect(loadLatestReviewBookmark('u1')?.moveLabel).toBe('1…Nf6');
    expect(loadReviewBookmark('u2', 'm1')).toBeNull();
    expect(loadReviewBookmark('u1', 'm1', { totalPlies: 2, accuracyVersion: 'v4', reportLevel: 'normal', rows })?.ply).toBe(2);
    expect(loadReviewBookmark('u1', 'm1', { totalPlies: 3, accuracyVersion: 'v4', reportLevel: 'normal', rows })).toBeNull();
    expect(loadReviewBookmark('u1', 'm1', { totalPlies: 2, accuracyVersion: 'v3', reportLevel: 'normal', rows })).toBeNull();
    expect(loadReviewBookmark('u1', 'm1', { totalPlies: 2, accuracyVersion: 'v4', reportLevel: 'full', rows })).toBeNull();
    expect(loadReviewBookmark('u1', 'm1', {
      totalPlies: 2,
      accuracyVersion: 'v4',
      reportLevel: 'normal',
      rows: [rows[0], makePly({ ply: 2, moveNumber: 1, side: 'b', san: 'e5' })],
    })).toBeNull();
    clearReviewBookmark('u1', 'm1');
    expect(loadLatestReviewBookmark('u1')).toBeNull();
  });

  it('finds the largest verified turning point, skipping forced/book moves and clean games', () => {
    const clean = [
      makePly({ ply: 1, evalBefore: { type: 'cp', value: 20 }, evalAfter: { type: 'cp', value: 15 } }),
    ];
    expect(findTurningPoint(clean, 'w')).toBeNull();

    const rows = [
      makePly({ ply: 1, moveNumber: 1, side: 'w', san: 'e4', label: 'book', evalBefore: { type: 'cp', value: 500 }, evalAfter: { type: 'cp', value: -500 } }),
      makePly({ ply: 2, moveNumber: 1, side: 'b', san: 'e5', label: 'forced', evalBefore: { type: 'cp', value: -500 }, evalAfter: { type: 'cp', value: 500 } }),
      makePly({ ply: 3, moveNumber: 2, side: 'w', san: 'Qh5', label: 'blunder', evalBefore: { type: 'cp', value: 300 }, evalAfter: { type: 'cp', value: -200 }, bestMoveSan: 'Nf3' }),
      makePly({ ply: 4, moveNumber: 2, side: 'b', san: 'g6', label: 'mistake', evalBefore: { type: 'cp', value: -200 }, evalAfter: { type: 'cp', value: 0 }, bestMoveSan: 'Nc6' }),
    ];
    const tpWhite = findTurningPoint(rows, 'w');
    expect(tpWhite?.ply).toBe(3);
    expect(tpWhite?.moveLabel).toBe('2.Qh5');
    expect(tpWhite?.winLossPct).toBeGreaterThan(30);
    expect(tpWhite?.bestMoveSan).toBe('Nf3');
  });
});

describe('Home play entry', () => {
  it('opens setup rather than starting a match, even while offline', () => {
    mocks.apiRequest.mockResolvedValue({ bots: [], matches: [], friends: [] });
    Object.defineProperty(navigator, 'onLine', { configurable: true, value: false });
    render(<MemoryRouter><HomePage /></MemoryRouter>);
    expect(screen.getByRole('link', { name: 'Start Game' }).getAttribute('href')).toContain('/play?tc=');
    expect(screen.queryByRole('button', { name: 'Ranked' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Casual' })).toBeNull();
  });

  it('keeps active game recovery separate from the new play entry', async () => {
    mocks.apiRequest.mockImplementation((url: string) => {
      if (url === '/api/v1/matches') return Promise.resolve({ matches: [{
        id: 'live-1', status: 'active', initialSeconds: 600, timeControlLabel: '10+0',
        whiteUserId: 'u1', whiteTimeMs: 590000, blackTimeMs: 590000,
        participants: { black: { id: 'opp', displayName: 'Rival', countryCode: 'US', avatarVersion: 0 } },
      }] });
      return Promise.resolve({ friends: [], bots: [] });
    });
    render(<MemoryRouter><HomePage /></MemoryRouter>);
    await screen.findByRole('link', { name: /Enter Game/i });
    expect(screen.getByRole('link', { name: 'Start Game' }).getAttribute('href')).toContain('/play?tc=');
  });
});
