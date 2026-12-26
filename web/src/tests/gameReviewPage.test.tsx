import React from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { GameReviewPage } from '../pages/GameReviewPage';

const mockUser = {
  id: 'u-white',
  username: 'WhiteUser',
  profile: { displayName: 'WhiteUser', countryCode: 'IN', avatarVersion: 0 },
};

vi.mock('../services/authContext', () => ({
  useAuth: () => ({ user: mockUser }),
}));

const apiRequestMock = vi.fn();
const engineAnalyzeMock = vi.fn();
const runReviewMock = vi.fn();
vi.mock('../services/api', () => ({
  apiRequest: (...args: any[]) => apiRequestMock(...args),
}));

vi.mock('../components/ChessBoard', () => ({
  ChessBoard: (props: any) => (
    <div data-testid="review-board" data-fen={props.fen} data-badge={props.squareBadge?.symbol ?? ''} />
  ),
}));

vi.mock('../components/PlayerAvatar', () => ({
  PlayerAvatar: ({ displayName }: any) => <span>{displayName}</span>,
}));

vi.mock('../components/CountryFlag', () => ({
  CountryFlag: () => <span />,
}));

vi.mock('../engine/stockfishWorker', () => ({
  StockfishWorkerClient: class { analyze = engineAnalyzeMock; dispose() {} },
}));

vi.mock('../services/reviewSync', async () => {
  const actual = await vi.importActual<any>('../services/reviewSync');
  return {
    ...actual,
    beginForegroundReview: () => () => {},
    runPositionByPositionAnalysis: (...args: any[]) => runReviewMock(...args),
  };
});

describe('GameReviewPage Summary + Move-by-Move Chess.com flow', () => {
  beforeEach(() => {
    apiRequestMock.mockReset();
    engineAnalyzeMock.mockReset();
    runReviewMock.mockReset();
  });
  afterEach(() => {
    cleanup();
  });

  it('shows empty state cleanly when no completed games exist', async () => {
    apiRequestMock.mockResolvedValueOnce({ matches: [] });
    render(
      <MemoryRouter initialEntries={['/review']}>
        <Routes>
          <Route path="/review" element={<GameReviewPage />} />
        </Routes>
      </MemoryRouter>,
    );
    await waitFor(() =>
      expect(screen.getByText(/No completed games yet/i)).toBeTruthy(),
    );
  });

  it('opens in Summary mode (board, eval graph, accuracy boxes, symmetric classifications, Start Review), then transitions cleanly into Coach move-by-move Review', async () => {
    const match = {
      id: 'm-cached',
      whiteUserId: 'u-white',
      blackUserId: 'u-black',
      timeControlLabel: '5+0',
      outcome: 'white_win',
      terminationReason: 'checkmate',
      initialFen: 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
      pgn: '1. e4 e5',
      moves: [
        { ply: 1, uci: 'e2e4', san: 'e4' },
        { ply: 2, uci: 'e7e5', san: 'e5' },
      ],
      participants: {
        white: { id: 'u-white', displayName: 'WhiteUser', countryCode: 'IN', rating: 1200, avatarVersion: 0 },
        black: { id: 'u-black', displayName: 'BlackUser', countryCode: 'US', rating: 1210, avatarVersion: 0 },
      },
    };
    const cached = {
      analysisLevel: 'full',
      engineVersion: 'Stockfish 18',
      accuracyFormulaVersion: 'chess-review-v3.2-standard',
      actualAvgDepth: 20,
      whiteAccuracy: 94.2,
      blackAccuracy: 88.5,
      openingName: 'Open Game',
      ecoCode: 'C20',
      positions: [
        {
          ply: 1,
          moveNumber: 1,
          side: 'w',
          playedUci: 'e2e4',
          playedSan: 'e4',
          bestUci: 'e2e4',
          bestSan: 'e4',
          evalBeforeCp: 20,
          evalAfterCp: 28,
          pvSan: ['e4', 'e5'],
          wdl: { white: 55, draw: 25, black: 20 },
          classification: 'best',
          depth: 20,
          isCritical: false,
        },
        {
          ply: 2,
          moveNumber: 1,
          side: 'b',
          playedUci: 'e7e5',
          playedSan: 'e5',
          bestUci: 'c7c5',
          bestSan: 'c5',
          evalBeforeCp: 28,
          evalAfterCp: 105,
          pvSan: ['e5', 'Nf3'],
          wdl: { white: 62, draw: 22, black: 16 },
          classification: 'inaccuracy',
          depth: 20,
          isCritical: true,
        },
      ],
    };
    apiRequestMock.mockImplementation(async (path: string) => {
      if (path === '/api/v1/matches/m-cached') return match;
      if (path === '/api/v1/matches/m-cached/review') return { full: cached, preferred: cached };
      return {};
    });

    render(
      <MemoryRouter initialEntries={['/review?matchId=m-cached']}>
        <Routes>
          <Route path="/review" element={<GameReviewPage />} />
        </Routes>
      </MemoryRouter>,
    );

    // Summary mode appears first (matches "Game Review - Chess Terms" & mobile summary).
    await waitFor(() => expect(screen.getByLabelText('White Accuracy')).toBeTruthy());
    expect(screen.getByLabelText('Black Accuracy')).toBeTruthy();
    expect(screen.getByText('Classification')).toBeTruthy();
    expect(screen.getByLabelText('White moves').textContent).toBe('1');
    expect(screen.getByLabelText('Black moves').textContent).toBe('1');
    expect(screen.getByLabelText('Win draw loss probabilities').textContent).toContain('White 62.0%');
    expect(screen.getByRole('img', { name: /Evaluation graph/i })).toBeTruthy();
    expect(screen.queryByTestId('coach-card-gr-coach-mobile')).toBeNull();

    // Tap Start Review -> switches to move-by-move Review mode with coach bubble & Next.
    fireEvent.click(screen.getAllByRole('button', { name: /Start Review/i })[0]);
    await waitFor(() => expect(screen.getByTestId('coach-card-gr-coach-mobile')).toBeTruthy());
    expect(screen.getByTestId('coach-card-gr-coach-desktop')).toBeTruthy();
    expect(screen.getByTestId('review-board').getAttribute('data-badge')).toBe('★');

    fireEvent.click(screen.getAllByRole('button', { name: /^Next$/i })[0]);
    await waitFor(() => expect(screen.getByTestId('review-board').getAttribute('data-badge')).toBe('?!'));

    // Best preview is the board and evaluation BEFORE the played move.
    const playedFen = screen.getByTestId('review-board').getAttribute('data-fen');
    expect(screen.getByLabelText('Evaluation +1.05')).toBeTruthy();
    fireEvent.click(screen.getAllByRole('button', {name:'Show best move'})[0]);
    await waitFor(()=>expect(screen.getByLabelText('Evaluation +0.28')).toBeTruthy());
    expect(screen.queryByLabelText('Win draw loss probabilities')).toBeNull();
    expect(screen.getByTestId('review-board').getAttribute('data-fen')).not.toBe(playedFen);
    fireEvent.click(screen.getAllByRole('button',{name:'Show played move'})[0]);
    expect(screen.getByTestId('review-board').getAttribute('data-fen')).toBe(playedFen);
    // Lines are optional, target only this position, and don't rerun game analysis.
    engineAnalyzeMock.mockResolvedValueOnce({lines:[{multipv:1,depth:10,score:{type:'cp',value:28},pv:['c7c5','g1f3']}]});
    fireEvent.click(screen.getByRole('tab',{name:'Lines'}));
    expect(engineAnalyzeMock).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole('button',{name:'More lines'}));
    await waitFor(()=>expect(screen.getByRole('button',{name:'Explore line 1: Nf3'})).toBeTruthy());
    fireEvent.click(screen.getByRole('button',{name:'Explore line 1: Nf3'}));
    expect(screen.getByLabelText('Evaluation —')).toBeTruthy();
    fireEvent.click(screen.getByRole('button',{name:'Back to main game'}));
    expect(screen.getByTestId('review-board').getAttribute('data-fen')).toBe(playedFen);
    expect(runReviewMock).not.toHaveBeenCalled();
    // Moves tab shows real notation.
    fireEvent.click(screen.getByRole('tab', { name: /Moves \(2\)/i }));
    await waitFor(() => expect(screen.getByTestId('move-list')).toBeTruthy());
    expect(screen.getByText('e4')).toBeTruthy();
    expect(screen.getByText('e5')).toBeTruthy();

    // Return to Summary cleanly.
    fireEvent.click(screen.getAllByRole('button', { name: /^Summary$/i })[0]);
    await waitFor(() => expect(screen.getByText('Classification')).toBeTruthy());
    expect(screen.getByTestId('review-board').getAttribute('data-fen')).toBe(playedFen);
  });

  it('does not claim 100% completion while final position is still being analyzed', async () => {
    const match = {id:'m-wait',whiteUserId:'u-white',blackUserId:'u-black',moves:[{uci:'e2e4'},{uci:'e7e5'}],
      initialFen:'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1'};
    apiRequestMock.mockImplementation(async (path:string) => path.endsWith('/review') ? {} : match);
    runReviewMock.mockImplementation(async ({onProgress}:any) => {
      onProgress('Analyzing position 3 / 3 (d8)',100);
      return new Promise(()=>{});
    });
    render(<MemoryRouter initialEntries={['/review?matchId=m-wait']}><Routes><Route path="/review" element={<GameReviewPage/>}/></Routes></MemoryRouter>);
    await waitFor(()=>expect(screen.getByText('2 of 3 positions evaluated')).toBeTruthy());
    expect(screen.getByText('67%')).toBeTruthy();
    expect(screen.queryByText('100%')).toBeNull();
  });

  it('shows error state with Retry button when match load fails', async () => {
    apiRequestMock.mockRejectedValueOnce(new Error('Network down'));
    render(
      <MemoryRouter initialEntries={['/review?matchId=m-err']}>
        <Routes>
          <Route path="/review" element={<GameReviewPage />} />
        </Routes>
      </MemoryRouter>,
    );
    await waitFor(() => expect(screen.getByText('Network down')).toBeTruthy());
    expect(screen.getByRole('button', { name: /Retry Review/i })).toBeTruthy();
  });
});
