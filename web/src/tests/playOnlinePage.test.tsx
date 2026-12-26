import React from 'react';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => {
  const handlers = new Map<string, (value: any) => void>();
  const emitter = vi.fn();
  const socket: any = {
    connected: true,
    on: (event: string, handler: (value: any) => void) => handlers.set(event, handler),
    off: (event: string) => handlers.delete(event),
    emit: emitter,
  };
  return {
    socket, handlers, emitter,
    analyze: vi.fn(),
    apiRequest: vi.fn(),
    refreshUser: vi.fn(),
    setIsInActiveGame: vi.fn(),
    user: { id: 'human', username: 'QA', profile: { displayName: 'QA', countryCode: 'UN' }, ratings: {} },
  };
});
vi.mock('../services/authContext', () => ({ useAuth: () => ({ user: mocks.user, refreshUser: mocks.refreshUser, loading: false }) }));
vi.mock('../services/realtimeContext', () => ({ useRealtime: () => ({ socket: mocks.socket, connected: true, setIsInActiveGame: mocks.setIsInActiveGame }) }));
vi.mock('../services/api', () => ({ apiRequest: mocks.apiRequest, ACTIVE_MATCH_KEY: 'test' }));
vi.mock('../engine/stockfishWorker', () => ({ StockfishWorkerClient: class { analyze = mocks.analyze; dispose() {} } }));
vi.mock('../services/soundService', () => ({ soundService: { playMove() {}, playCapture() {}, playCheck() {}, playGameEnd() {}, playCastle() {} } }));
vi.mock('../components/PlayerAvatar', () => ({ PlayerAvatar: () => null }));
vi.mock('../components/CountryFlag', () => ({ CountryFlag: () => null }));
vi.mock('../components/MoveList', () => ({ MoveList: () => null }));
vi.mock('../components/PostGameResultModal', () => ({
  PostGameResultModal: (props: any) => props.open ? <div data-testid="result">{props.title}<span>{props.terminationReason}</span><span>{props.subtitle}</span><pre data-testid="result-pgn">{props.pgn}</pre>{props.onRematch && <button onClick={props.onRematch}>Rematch</button>}{props.onClose && <button onClick={props.onClose}>Close Result</button>}{props.reviewHref && <a href={props.reviewHref}>Review</a>}</div> : null,
}));
vi.mock('../components/ChessBoard', () => ({
  ChessBoard: (props: any) => <div>
    <div data-testid="fen">{props.fen}</div>
    {['e2e4', 'e7e5', 'g1f3', 'f1b5', 'f3g1'].map(u => <button key={u} disabled={!props.interactive} onClick={() => props.onMove(u.slice(0, 2), u.slice(2, 4))}>{u}</button>)}
  </div>,
  computeCapturedMaterial: () => ({ whiteCaptured: [], blackCaptured: [], whiteAdv: 0, blackAdv: 0 }),
  pieceUrl: () => '',
}));

import { PlayComputerPage } from '../pages/PlayComputerPage';
import { LocalPlayPage } from '../pages/LocalPlayPage';
import { PlayOnlinePage } from '../pages/PlayOnlinePage';
const initialFen = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';

function setup() {
  render(<MemoryRouter initialEntries={['/play']}><PlayOnlinePage /></MemoryRouter>);
}
function emit(event: string, data: any) { act(() => { mocks.handlers.get(event)?.(data); }); }

describe('PlayOnlinePage regressions', () => {
  beforeEach(() => { vi.clearAllMocks(); mocks.handlers.clear(); localStorage.clear(); });
  afterEach(() => { cleanup(); vi.useRealTimers(); vi.restoreAllMocks(); });
  it('finalizes only once if a pending Stockfish reply arrives after resignation, and opens the saved review', async () => {
    let finishReply!: (r: any) => void;
    const reply = new Promise(resolve => { finishReply = resolve; });
    mocks.analyze.mockResolvedValueOnce({ bestMove: 'e7e5', lines: [] }).mockResolvedValueOnce({ bestMove: 'b8c6', lines: [] }).mockReturnValueOnce(reply);
    mocks.apiRequest.mockResolvedValueOnce({ match: { id: 'saved-123' }, humanAiPracticeRating: { rating: 1180 }, humanRatingDelta: -20 });
    setup();
    fireEvent.click(screen.getByRole('button', { name: 'Play' }));
    const aiData = { offerId: 'test-offer', aiOpponent: { id: 'ai-1', displayName: 'Test AI', rating: 1200 }, color: 'white', timeCategory: 'bullet', timeControlLabel: '1+1', initialSeconds: 60, incrementSeconds: 1 };
    emit('matchmaking:ai_matched', aiData); // Unoffered event must be ignored
    expect(screen.getByText('Finding an opponent')).toBeTruthy();
    expect(screen.getByText('Finding an opponent').closest('.match-lobby-layout')).not.toBeNull();
    emit('matchmaking:fallback_ready', aiData);
    expect(mocks.emitter).toHaveBeenCalledWith('matchmaking:accept_ai',
      { offerId: aiData.offerId, aiIdentityId: aiData.aiOpponent.id }, expect.any(Function));
    expect(mocks.analyze).not.toHaveBeenCalled();
    expect(screen.queryByText('Play AI Opponent')).toBeNull();
    expect(screen.getByText('Opponent found')).toBeTruthy();
    emit('matchmaking:ai_matched', aiData);
    expect(screen.getByLabelText('AI opponent')).toBeTruthy();
    expect(screen.getByLabelText('AI opponent').closest('.match-lobby-layout')).toBeNull();
    fireEvent.click(screen.getByText('e2e4'));
    await waitFor(() => expect((screen.getByText('g1f3') as HTMLButtonElement).disabled).toBe(false), { timeout: 4000 });
    fireEvent.click(screen.getByText('g1f3'));
    await waitFor(() => expect((screen.getByText('f1b5') as HTMLButtonElement).disabled).toBe(false), { timeout: 4000 });
    fireEvent.click(screen.getByText('f1b5'));
    fireEvent.click(screen.getByRole('button', { name: 'Resign' }));
    fireEvent.click(screen.getByRole('button', { name: 'Resign Match' }));
    await waitFor(() => expect(screen.getByText('Review').getAttribute('href')).toBe('/review?matchId=saved-123'), { timeout: 4000 });
    const finalFen = screen.getByTestId('fen').textContent;
    await act(async () => { finishReply({ bestMove: 'a7a6', lines: [] }); });
    expect(screen.getByTestId('fen').textContent).toBe(finalFen);
    expect(screen.getByTestId('result').textContent).toContain('resignation');
    expect(mocks.apiRequest).toHaveBeenCalledTimes(1);
    expect(mocks.apiRequest.mock.calls[0][1].body.uciMoves).toHaveLength(5);
    expect(mocks.refreshUser).toHaveBeenCalledTimes(1);
  }, 15000);

  it('rehydrates own and opponent draw offers, and clears both when server says null', async () => {
    setup();
    const base = { id: 'human-match', whiteUserId: 'human', blackUserId: 'opponent', currentFen: initialFen, status: 'active', initialSeconds: 60, incrementSeconds: 0, lastMoveAtMs: Date.now(), whiteTimeMs: 60_000, blackTimeMs: 60_000, moves: [], revision: 1 };
    emit('match:state', { ...base, drawOfferedBy: 'human' });
    expect((screen.getByRole('button', { name: 'Draw Sent' }) as HTMLButtonElement).disabled).toBe(true);
    emit('match:state', { ...base, revision: 2, drawOfferedBy: 'opponent' });
    expect(screen.getByText('Opponent offered a draw.')).toBeTruthy();
    expect((screen.getByRole('button', { name: 'Draw' }) as HTMLButtonElement).disabled).toBe(false);
    emit('match:state', { ...base, revision: 3, drawOfferedBy: null });
    expect(screen.queryByText('Opponent offered a draw.')).toBeNull();
    expect((screen.getByRole('button', { name: 'Draw' }) as HTMLButtonElement).disabled).toBe(false);
  });

  it('charges missed timer callbacks and applies a Fischer increment after both local moves', () => {
    vi.useFakeTimers();
    const now = vi.spyOn(performance, 'now').mockReturnValue(100);
    render(<MemoryRouter><LocalPlayPage /></MemoryRouter>);
    fireEvent.click(screen.getByRole('button', { name: '15+10' }));
    fireEvent.click(screen.getByRole('button', { name: 'Start Game' }));
    fireEvent.click(screen.getByText('e2e4'));
    expect(screen.getByText('15:10')).toBeTruthy();
    expect(screen.getByText('15:00')).toBeTruthy();
    now.mockReturnValue(5100);
    act(() => { vi.advanceTimersByTime(250); });
    expect(screen.getByText('14:55')).toBeTruthy();
    fireEvent.click(screen.getByText('e7e5'));
    expect(screen.getByText('15:05')).toBeTruthy();
    expect(screen.getByText('15:10')).toBeTruthy();
  });

  it('human online clock catches up after a delayed browser callback', () => {
    vi.useFakeTimers();
    const now = vi.spyOn(performance, 'now').mockReturnValue(100);
    setup();
    emit('match:state', { id: 'hm', whiteUserId: 'human', blackUserId: 'opponent', currentFen: initialFen, status: 'active', initialSeconds: 60, incrementSeconds: 0, lastMoveAtMs: Date.now(), whiteTimeMs: 60_000, blackTimeMs: 60_000, moves: [], revision: 1 });
    now.mockReturnValue(5100);
    act(() => { vi.advanceTimersByTime(250); });
    expect(screen.getByText('0:55')).toBeTruthy();
    expect(screen.getByText('1:00')).toBeTruthy();
    now.mockReturnValue(61_100);
    act(() => { vi.advanceTimersByTime(1000); });
    expect(mocks.emitter.mock.calls.filter(c => c[0] === 'match:claim_timeout')).toEqual([['match:claim_timeout', { matchId: 'hm' }]]);
  });


  it('Play Computer records all plies and submits canonical repetition after two complete cycles', async () => {
    const ai = { id: 'ai-1', displayName: 'Test AI', handle: 'test', personality: 'Test', countryCode: 'UN', countryFlag: '🌐', calibratedStrengthElo: 2000, ratings: {} };
    mocks.apiRequest.mockResolvedValueOnce({ opponents: [ai], total: 1, limit: 100 }).mockResolvedValueOnce({});
    for (const bestMove of ['g8f6', 'f6g8', 'g8f6', 'f6g8']) mocks.analyze.mockResolvedValueOnce({ bestMove, lines: [] });
    render(<MemoryRouter><PlayComputerPage /></MemoryRouter>);
    await waitFor(() => expect((screen.getByRole('button', { name: 'Play White' }) as HTMLButtonElement).disabled).toBe(false));
    fireEvent.click(screen.getByRole('button', { name: 'Play White' }));
    for (const uci of ['g1f3', 'f3g1', 'g1f3', 'f3g1']) {
      await waitFor(() => expect((screen.getByText(uci) as HTMLButtonElement).disabled).toBe(false));
      fireEvent.click(screen.getByText(uci));
    }
    await waitFor(() => expect(screen.getByTestId('result').textContent).toContain('Threefold repetition'));
    expect(screen.getByTestId('result-pgn').textContent).toContain('1. Nf3 Nf6 2. Ng1 Ng8 3. Nf3 Nf6 4. Ng1 Ng8 1/2-1/2');
    expect(mocks.apiRequest.mock.calls[1][1].body).toMatchObject({ terminationReason: 'threefold_repetition', declaredResult: 'draw', uciMoves: ['g1f3','g8f6','f3g1','f6g8','g1f3','g8f6','f3g1','f6g8'] });
  });

  it('Play Computer ignores engine reply from resigned game after rematch', async () => {
    const ai = { id: 'ai-1', displayName: 'Test AI', handle: 'test', personality: 'Test', countryCode: 'UN', countryFlag: '🌐', calibratedStrengthElo: 2000, ratings: {} };
    mocks.apiRequest.mockResolvedValueOnce({ opponents: [ai], total: 1, limit: 100 });
    let finish!: (r: any) => void;
    mocks.analyze.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
    render(<MemoryRouter><PlayComputerPage /></MemoryRouter>);
    await waitFor(() => expect((screen.getByRole('button', { name: 'Play White' }) as HTMLButtonElement).disabled).toBe(false));
    fireEvent.click(screen.getByRole('button', { name: 'Play White' }));
    fireEvent.click(screen.getByText('e2e4'));
    fireEvent.click(screen.getByRole('button', { name: 'Resign' }));
    expect(screen.getByTestId('result-pgn').textContent).toContain('1. e4 0-1');
    fireEvent.click(screen.getByRole('button', { name: 'Rematch' }));
    await act(async () => { finish({ bestMove: 'e7e5', lines: [] }); });
    expect(screen.getByTestId('fen').textContent).toBe(initialFen);
    expect(screen.queryByTestId('result')).toBeNull();
    expect((screen.getByText('e2e4') as HTMLButtonElement).disabled).toBe(false);
    expect(mocks.apiRequest).toHaveBeenCalledTimes(1);
  });

  it('Pass & Play undo after timeout restores previous position clock, not zero or selected future control', () => {
    vi.useFakeTimers();
    const now = vi.spyOn(performance, 'now').mockReturnValue(100);
    render(<MemoryRouter><LocalPlayPage /></MemoryRouter>);
    fireEvent.click(screen.getByRole('button', { name: '15+10' }));
    fireEvent.click(screen.getByRole('button', { name: 'Start Game' }));
    fireEvent.click(screen.getByText('e2e4'));
    const afterWhite = screen.getByTestId('fen').textContent;
    now.mockReturnValue(5100);
    fireEvent.click(screen.getByText('e7e5'));
    now.mockReturnValue(1_000_000);
    act(() => { vi.advanceTimersByTime(250); });
    expect(screen.getByTestId('result').textContent).toContain('timeout');
    fireEvent.click(screen.getByRole('button', { name: 'Close Result' }));
    fireEvent.click(screen.getByRole('button', { name: '3+0' }));
    fireEvent.click(screen.getByRole('button', { name: 'Undo' }));
    expect(screen.getByTestId('fen').textContent).toBe(afterWhite);
    expect(screen.getByText('15:10')).toBeTruthy();
    expect(screen.getByText('15:00')).toBeTruthy();
    now.mockReturnValue(1_005_000);
    act(() => { vi.advanceTimersByTime(250); });
    expect(screen.getByText('14:55')).toBeTruthy();
    expect(screen.queryByTestId('result')).toBeNull();
  });

  it('auto-accepts only once, ignores cancelled offers, and remembers Human only', () => {
    setup();
    const offer = { offerId: 'offer-test', aiOpponent: { id: 'ai-1', displayName: 'Test AI', rating: 1200 }, color: 'black', timeCategory: 'bullet', timeControlLabel: '1+1', initialSeconds: 60, incrementSeconds: 1 };
    fireEvent.click(screen.getByRole('button', { name: 'Play' }));
    emit('matchmaking:fallback_ready', offer);
    emit('matchmaking:fallback_ready', offer);
    const acceptCalls = () => mocks.emitter.mock.calls.filter(c => c[0] === 'matchmaking:accept_ai');
    expect(acceptCalls()).toHaveLength(1);
    fireEvent.click(screen.getByText('Cancel Search'));
    emit('matchmaking:ai_matched', offer);
    expect(mocks.analyze).not.toHaveBeenCalled();
    fireEvent.click(screen.getByText('Match options'));
    fireEvent.click(screen.getByLabelText('Human only'));
    expect(localStorage.getItem('ascendra.matchmaking.humanOnly')).toBe('1');
    cleanup(); setup();
    expect((screen.getByLabelText('Human only') as HTMLInputElement).checked).toBe(true);
    fireEvent.click(screen.getByRole('button', { name: 'Play' }));
    emit('matchmaking:fallback_ready', offer);
    expect(acceptCalls()).toHaveLength(1);
    expect(screen.getByText('Finding an opponent')).toBeTruthy();
    expect(mocks.emitter).toHaveBeenCalledWith('matchmaking:join', expect.objectContaining({ humanOnly: true }));
  });
});
