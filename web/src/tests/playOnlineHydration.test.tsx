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
    loading: false,
    token: 'token-A',
    user: { id: 'human', username: 'QA', profile: { displayName: 'QA', countryCode: 'UN' }, ratings: {} },
  };
});
vi.mock('../services/authContext', () => ({ useAuth: () => ({ user: mocks.user, refreshUser: mocks.refreshUser, loading: mocks.loading, token: mocks.token }) }));
vi.mock('../services/realtimeContext', () => ({ useRealtime: () => ({ socket: mocks.socket, connected: true, setIsInActiveGame: mocks.setIsInActiveGame }) }));
vi.mock('../services/api', () => ({ apiRequest: mocks.apiRequest, ACTIVE_MATCH_KEY: 'test' }));
vi.mock('../engine/stockfishWorker', () => ({ StockfishWorkerClient: class { analyze = mocks.analyze; dispose() {} } }));
vi.mock('../services/soundService', () => ({ soundService: { playMove() {}, playCapture() {}, playCheck() {}, playGameEnd() {}, playCastle() {} } }));
vi.mock('../components/PlayerAvatar', () => ({ PlayerAvatar: () => null }));
vi.mock('../components/CountryFlag', () => ({ CountryFlag: () => null }));
vi.mock('../components/MoveList', () => ({ MoveList: () => null }));
vi.mock('../components/PostGameResultModal', () => ({
  formatTerminationReason: () => 'Ended',
  PostGameResultModal: (props: any) => props.open ? <div data-testid="result" data-rating-delta={props.ratingDelta ?? ""} data-rating-scope={props.ratingScopeLabel ?? ""} data-xp={props.xpAwarded ?? ""} data-ap={props.apAwarded ?? ""} data-reward-note={props.rewardNote ?? ""}>{props.title}<span>{props.terminationReason}</span><span>{props.subtitle}</span><pre data-testid="result-pgn">{props.pgn}</pre>{props.onRematch && <button onClick={props.onRematch}>Rematch</button>}{props.onClose && <button onClick={props.onClose}>Close Result</button>}{props.reviewHref && <a href={props.reviewHref}>Review</a>}</div> : null,
}));
vi.mock('../components/ChessBoard', () => ({
  ChessBoard: (props: any) => <div>
    <div data-testid="fen">{props.fen}</div>
    {['e2e4', 'e7e5', 'g1f3', 'f1b5', 'f3g1'].map(u => <button key={u} disabled={!props.interactive} onClick={() => props.onMove(u.slice(0, 2), u.slice(2, 4))}>{u}</button>)}
    {props.onPremove&&<><button disabled={!props.allowPremove} onClick={()=>props.onPremove('g1','f3')}>Queue Nf3</button><button disabled={!props.allowPremove} onClick={()=>props.onPremove('f3','g1')}>Queue Ng1</button></>}
  </div>,
  computeCapturedMaterial: () => ({ whiteCaptured: [], blackCaptured: [], whiteAdv: 0, blackAdv: 0 }),
  pieceUrl: () => '',
}));


import { PlayOnlinePage } from '../pages/PlayOnlinePage';

const initialFen = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';
const actualMatch = {
  id: 'hydration-match', whiteUserId: 'human', blackUserId: 'opponent', status: 'active',
  initialSeconds: 180, incrementSeconds: 0, whiteTimeMs: 180000, blackTimeMs: 180000,
  mode: 'ranked_online', revision: 1, currentFen: initialFen, moves: [],
};
const root = () => <MemoryRouter initialEntries={['/play?matchId=hydration-match']}><PlayOnlinePage /></MemoryRouter>;
const userA = {...mocks.user};
const emit = (event: string, payload: any) => act(() => { mocks.handlers.get(event)?.(payload); });

describe('PlayOnlinePage route hydration', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mocks.handlers.clear();
    mocks.user = {...userA};
    mocks.loading = false;
    mocks.token = 'token-A';
    localStorage.clear();
  });
  afterEach(cleanup);

  it('does not hide the active board or repeat match GET during a same-account profile refresh', async () => {
    mocks.apiRequest.mockResolvedValue(actualMatch);
    const page = render(root());
    await waitFor(() => expect(screen.getByTestId('fen').textContent).toBe(initialFen));
    mocks.loading = true;
    page.rerender(root());
    expect(screen.queryByText('Loading Match…')).toBeNull();
    expect((screen.getByText('e2e4') as HTMLButtonElement).disabled).toBe(false);
    mocks.loading = false;
    mocks.user = {...userA};
    page.rerender(root());
    expect(mocks.apiRequest).toHaveBeenCalledTimes(1);
    fireEvent.click(screen.getByText('e2e4'));
    expect(mocks.emitter).toHaveBeenCalledWith('match:move', {matchId: actualMatch.id, expectedPly: 0, uci: 'e2e4'}, expect.any(Function));
  });

  it('keeps socket-confirmed state and playable controls when the initial GET subsequently fails with 503', async () => {
    let reject!: (e: unknown) => void;
    mocks.apiRequest.mockReturnValue(new Promise((_, r) => { reject = r; }));
    render(root());
    expect(screen.getByText('Loading Match…')).toBeTruthy();
    emit('match:state', actualMatch);
    await act(async () => reject({status: 503, message: 'Temporary REST error'}));
    expect(screen.queryByText('Temporary REST error')).toBeNull();
    expect(screen.getByTestId('fen').textContent).toBe(initialFen);
    expect((screen.getByText('e2e4') as HTMLButtonElement).disabled).toBe(false);
  });

  it('retains initial failure behavior without a confirmed socket state', async () => {
    mocks.apiRequest.mockRejectedValue({status: 503, message: 'Initial match unavailable'});
    render(root());
    expect(await screen.findByText('Initial match unavailable')).toBeTruthy();
    expect(screen.queryByTestId('fen')).toBeNull();
  });

  it('never keeps the old board on a real account/credential switch and discards its outstanding request', async () => {
    let rejectOld!: (e: unknown) => void;
    mocks.apiRequest
      .mockReturnValueOnce(new Promise((_, r) => { rejectOld = r; }))
      .mockRejectedValueOnce({status: 403, message: 'Not authorized for this match'});
    const page = render(root());
    emit('match:state', actualMatch);
    expect(screen.getByTestId('fen').textContent).toBe(initialFen);
    mocks.user = {...userA, id: 'different-user'};
    mocks.token = 'token-B';
    page.rerender(root());
    expect(await screen.findByText('Not authorized for this match')).toBeTruthy();
    expect(screen.queryByTestId('fen')).toBeNull();
    await act(async () => rejectOld({status: 503, message: 'Old account failure'}));
    expect(screen.queryByText('Old account failure')).toBeNull();
    expect(screen.getByText('Not authorized for this match')).toBeTruthy();
  });

  it('surfaces definitive authorization failure even if a socket snapshot arrived first', async () => {
    let reject!: (e: unknown) => void;
    mocks.apiRequest.mockReturnValue(new Promise((_, r) => { reject = r; }));
    render(root());
    emit('match:state', actualMatch);
    await act(async () => reject({status: 401, message: 'Session expired'}));
    expect(screen.getByText('Session expired')).toBeTruthy();
    expect(screen.queryByTestId('fen')).toBeNull();
  });
});
