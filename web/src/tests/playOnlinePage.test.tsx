import React from 'react';
import { Chess } from 'chess.js';
import * as gmRepertoire from '../chess/gmRepertoire';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter, useNavigate } from 'react-router-dom';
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
    token: null as string | null,
    user: { id: 'human', username: 'QA', profile: { displayName: 'QA', countryCode: 'UN' }, ratings: {} },
  };
});
vi.mock('../services/authContext', () => ({ useAuth: () => ({ user: mocks.user, token: mocks.token, refreshUser: mocks.refreshUser, loading: false }) }));
vi.mock('../services/realtimeContext', () => ({ useRealtime: () => ({ socket: mocks.socket, connected: true, setIsInActiveGame: mocks.setIsInActiveGame }) }));
vi.mock('../services/api', () => ({ apiRequest: mocks.apiRequest, getStoredToken: () => mocks.token, ACTIVE_MATCH_KEY: 'test' }));
vi.mock('../engine/stockfishWorker', () => ({ StockfishWorkerClient: class { analyze = mocks.analyze; dispose() {} } }));
vi.mock('../services/soundService', () => ({ soundService: { playMove() {}, playCapture() {}, playCheck() {}, playGameEnd() {}, playCastle() {} } }));
vi.mock('../components/PlayerAvatar', () => ({ PlayerAvatar: () => null }));
vi.mock('../components/CountryFlag', () => ({ CountryFlag: () => null }));
vi.mock('../components/MoveList', () => ({ MoveList: () => null }));
vi.mock('../components/PostGameResultModal', () => ({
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
  it('uses only server-authoritative AI moves and one persisted category result', async () => {
    setup();
    fireEvent.click(screen.getByRole('button', { name: /^Play$/ }));
    expect(mocks.emitter).toHaveBeenCalledWith('matchmaking:join', expect.objectContaining({ serverAi: true }));
    const aiData = { offerId: 'test-offer', aiOpponent: { id: 'ai-1', displayName: 'Test AI', rating: 1200 }, color: 'white', timeCategory: 'bullet', timeControlLabel: '1+1', initialSeconds: 60, incrementSeconds: 1 };
    emit('matchmaking:ai_matched', aiData);
    expect(screen.getByText('Finding an opponent')).toBeTruthy();
    expect(screen.getByText('Finding an opponent').closest('.match-lobby-layout')).not.toBeNull();
    emit('matchmaking:fallback_ready', aiData);
    expect(mocks.emitter).toHaveBeenCalledWith('matchmaking:accept_ai',
      { offerId: aiData.offerId, aiIdentityId: aiData.aiOpponent.id }, expect.any(Function));
    expect(screen.getByText('Opponent found')).toBeTruthy();
    const base = {
      id: 'server-ai', whiteUserId: 'human', blackUserId: null, currentFen: initialFen, status: 'waiting_for_players',
      initialSeconds: 60, incrementSeconds: 1, timeControlLabel: '1+1', whiteTimeMs: 60000, blackTimeMs: 60000,
      moves: [], revision: 1, mode: 'ranked_online', aiIdentityId: 'ai-1',
      participants: {
        white: { id: 'human', displayName: 'QA', rating: 1240 },
        black: { id: 'ai-1', displayName: 'Test AI', rating: 1200, isAi: true },
      },
    };
    emit('matchmaking:matched', { ...aiData, isAi: true, match: base, participants: base.participants });
    expect(screen.queryByLabelText('AI opponent')).toBeNull();
    expect(screen.queryByText('Test AI')).toBeNull();
    expect(mocks.emitter).toHaveBeenCalledWith('match:ready', { matchId: 'server-ai', revision: 1 });
    emit('match:started', { match: { ...base, status: 'active', revision: 2 } });
    expect(screen.getByLabelText('AI opponent')).toBeTruthy();
    expect(screen.getByLabelText('AI opponent').closest('.match-lobby-layout')).toBeNull();
    fireEvent.click(screen.getByText('e2e4'));
    expect(mocks.emitter).toHaveBeenCalledWith('match:move', { matchId: 'server-ai', expectedPly:0, uci: 'e2e4' }, expect.any(Function));
    expect(screen.getByTestId('fen').textContent).toBe(initialFen);
    const afterWhite = 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1';
    const afterBlack = 'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2';
    emit('match:moved', { match: { ...base, status: 'active', revision: 3, currentFen: afterWhite, moves: [{ uci: 'e2e4', san: 'e4' }] } });
    expect(screen.getByTestId('fen').textContent).toBe(afterWhite);
    expect((screen.getByText('g1f3') as HTMLButtonElement).disabled).toBe(true);
    const latest = { ...base, status: 'active', revision: 4, currentFen: afterBlack, moves: [{ uci: 'e2e4', san: 'e4' }, { uci: 'e7e5', san: 'e5' }] };
    emit('match:moved', { match: latest });
    expect((screen.getByText('g1f3') as HTMLButtonElement).disabled).toBe(false);
    fireEvent.click(screen.getByRole('button', { name: 'Resign' }));
    fireEvent.click(screen.getByRole('button', { name: 'Resign Match' }));
    expect(mocks.emitter).toHaveBeenCalledWith('match:resign', { matchId: 'server-ai' });
    const ended = { ...latest, status: 'completed', outcome: 'black_win', terminationReason: 'resignation', ratingSystem: 'category_v2', timeCategory: 'bullet', ratingScope: 'human_competitive', whiteRatingBefore: 1240, whiteRatingAfter: 1220, ratingDeltaWhite: -20, xpAwardedWhite: 12, apAwardedWhite: 0, pgn: '1. e4 e5 0-1', revision: 5 };
    emit('match:ended', { match: ended });
    expect(screen.getByText('Review').getAttribute('href')).toBe('/review?matchId=server-ai');
    expect(screen.getByTestId('result').getAttribute('data-rating-delta')).toBe('-20');
    expect(screen.getByTestId('result').getAttribute('data-xp')).toBe('12');
    expect(screen.getByTestId('result').getAttribute('data-ap')).toBe('0');
    fireEvent.click(screen.getByRole('button', { name: 'Close Result' }));
    emit('match:ended', { match: ended });
    expect(screen.queryByTestId('result')).toBeNull();
    expect(mocks.analyze).not.toHaveBeenCalled();
    expect(mocks.apiRequest).not.toHaveBeenCalled();
    expect(mocks.refreshUser).toHaveBeenCalledTimes(1);
  });
  it('consumes multi-premove intents exactly once after each server-confirmed opponent move, never on resync', () => {
    localStorage.setItem('ascendra_gameplay_prefs_v1',JSON.stringify({enablePremoves:true,premoveLimit:5}));
    setup();
    const game=new Chess();
    const base={id:'pm-match',whiteUserId:'human',blackUserId:'opponent',status:'active',initialSeconds:180,incrementSeconds:2,whiteTimeMs:180000,blackTimeMs:180000,mode:'ranked_online'};
    const snapshot=(rev:number)=>({...base,revision:rev,currentFen:game.fen(),moves:game.history({verbose:true}).map(m=>({san:m.san,uci:m.from+m.to+(m.promotion??'')}))});
    emit('match:state',snapshot(1));
    fireEvent.click(screen.getByText('e2e4'));
    fireEvent.click(screen.getByText('e2e4')); // disabled while authoritative move pending
    game.move('e4');emit('match:moved',{match:snapshot(2)});
    fireEvent.click(screen.getByText('Queue Nf3'));
    fireEvent.click(screen.getByText('Queue Ng1'));
    expect(screen.getByText('Cancel All')).toBeTruthy();
    game.move('e5');emit('match:moved',{match:snapshot(3)});
    emit('match:moved',{match:snapshot(3)}); // duplicate event
    expect(mocks.emitter.mock.calls.filter(c=>c[0]==='match:move').map(c=>c[1].uci)).toEqual(['e2e4','g1f3']);
    game.move('Nf3');emit('match:moved',{match:snapshot(4)});
    game.move('Nc6');emit('match:moved',{match:snapshot(5)});
    expect(mocks.emitter.mock.calls.filter(c=>c[0]==='match:move').map(c=>c[1].uci)).toEqual(['e2e4','g1f3','f3g1']);
    game.move('Ng1');emit('match:moved',{match:snapshot(6)});
    fireEvent.click(screen.getByText('Queue Nf3'));
    game.move('Nf6');emit('match:state',snapshot(7)); // reconnect snapshot, not move
    expect(screen.queryByText('Cancel All')).toBeNull();
    expect(mocks.emitter.mock.calls.filter(c=>c[0]==='match:move')).toHaveLength(3);
    expect(mocks.emitter.mock.calls.filter(c=>c[0]==='match:move').map(c=>c[1].expectedPly)).toEqual([0,2,4]);
  });

  it('drops an illegal queued move and every dependent intent rather than submitting or retrying',()=>{
    localStorage.setItem('ascendra_gameplay_prefs_v1',JSON.stringify({enablePremoves:true,premoveLimit:5}));
    setup();
    const game=new Chess('4k3/8/8/8/8/8/3q4/4K1N1 b - - 0 1');
    const base={id:'pm-illegal',whiteUserId:'human',blackUserId:'opponent',status:'active',initialSeconds:180,whiteTimeMs:180000,blackTimeMs:180000,mode:'ranked_online'};
    const snapshot=(revision:number)=>({...base,revision,currentFen:game.fen(),moves:game.history({verbose:true}).map(m=>({san:m.san,uci:m.from+m.to}))});
    emit('match:state',snapshot(1));
    fireEvent.click(screen.getByText('Queue Nf3'));
    fireEvent.click(screen.getByText('Queue Ng1'));
    expect(screen.getByText('Cancel All')).toBeTruthy();
    game.move('Qe2+');emit('match:moved',snapshot(2));
    expect(screen.queryByText('Cancel All')).toBeNull();
    expect(mocks.emitter.mock.calls.filter(c=>c[0]==='match:move')).toHaveLength(0);
  });

  it('keeps settings to the five primary controls and clears premoves on disable',()=>{
    setup();
    const game=new Chess();game.move('e4');
    emit('match:state',{id:'pm-menu',whiteUserId:'human',blackUserId:'other',status:'active',currentFen:game.fen(),initialSeconds:180,incrementSeconds:2,moves:[{uci:'e2e4',san:'e4'}],revision:2});
    fireEvent.click(screen.getByText('Queue Nf3'));
    fireEvent.click(screen.getByRole('button',{name:'Game settings'}));
    expect(screen.getByRole('switch',{name:'Sound'}).getAttribute('aria-checked')).toBe('true');
    expect((screen.getByRole('switch',{name:'Voice Chess'}) as HTMLButtonElement).disabled).toBe(true);
    expect(screen.getByRole('switch',{name:'Auto Queen'}).getAttribute('aria-checked')).toBe('false');
    expect(screen.getAllByRole('switch').length).toBeLessThanOrEqual(5);
    const size=screen.getByRole('combobox',{name:'Premove queue size'});
    fireEvent.change(size,{target:{value:'5'}});
    expect(screen.queryByText('Cancel All')).toBeNull();
    fireEvent.click(screen.getByText('Queue Nf3'));
    fireEvent.click(screen.getByText('Queue Ng1'));
    expect(screen.getByText('Cancel All')).toBeTruthy();
    fireEvent.click(screen.getByRole('switch',{name:'Premove'}));
    expect(screen.queryByText('Cancel All')).toBeNull();
    expect((size as HTMLSelectElement).disabled).toBe(true);
  });

  it('never starts local fallback even when an old server acknowledges a legacy offer', () => {
    setup();
    fireEvent.click(screen.getByRole('button', { name: /^Play$/ }));
    const offer = { offerId: 'legacy', aiOpponent: { id: 'ai-1', displayName: 'Legacy AI', rating: 1200 } };
    emit('matchmaking:fallback_ready', offer);
    emit('matchmaking:ai_matched', offer);
    expect(screen.getByText(/Could not start this match/)).toBeTruthy();
    expect(mocks.analyze).not.toHaveBeenCalled();
    expect(mocks.apiRequest).not.toHaveBeenCalled();
  });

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

  it('does not resurrect a declined draw from delayed snapshots or events',()=>{
    setup();
    const base={id:'draw-match',whiteUserId:'human',blackUserId:'opponent',currentFen:initialFen,status:'active',initialSeconds:180,incrementSeconds:0,whiteTimeMs:180000,blackTimeMs:180000,moves:[],revision:8,drawOfferedBy:'opponent'};
    emit('match:state',base);
    expect(screen.getByText('Opponent offered a draw.')).toBeTruthy();
    emit('match:draw_declined',{matchId:'draw-match',revision:9,drawOfferedBy:null,by:'human'});
    emit('match:state',base);
    emit('match:draw_offered',{matchId:'draw-match',revision:8,drawOfferedBy:'opponent',by:'opponent'});
    expect(screen.queryByText('Opponent offered a draw.')).toBeNull();
  });

  it('offers a rule claim only on our turn and anchors clocks to server time after reconnect', () => {
    vi.useFakeTimers();
    vi.spyOn(performance,'now').mockReturnValue(100);
    setup();
    const base={id:'repetition',whiteUserId:'human',blackUserId:'opponent',currentFen:initialFen,status:'active',
      initialSeconds:60,incrementSeconds:0,serverTimestampMs:10000,lastMoveAtMs:7000,
      whiteTimeMs:60000,blackTimeMs:50000,moves:[],revision:1,drawClaimReason:'threefold_repetition'};
    emit('match:state',base);
    expect(screen.getByText('0:57')).toBeTruthy();
    expect(screen.getByText('0:50')).toBeTruthy();
    fireEvent.click(screen.getByRole('button',{name:'Claim draw (repetition)'}));
    expect(mocks.emitter).toHaveBeenCalledWith('match:claim_draw',{matchId:'repetition'});
    const next = new Chess(); next.move('e4');
    emit('match:moved',{match:{...base,currentFen:next.fen(),revision:2,moves:[{uci:'e2e4',san:'e4'}]}});
    expect(screen.queryByRole('button',{name:'Claim draw (repetition)'})).toBeNull();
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

  it('Play Computer discards the previous account game and delayed AI response on account switch', async () => {
    const ai = { id: 'ai-1', displayName: 'Test AI', handle: 'test', personality: 'Test', countryCode: 'UN', countryFlag: '🌐', calibratedStrengthElo: 2000, ratings: {} };
    const previousUser = mocks.user;
    const previousToken = mocks.token;
    mocks.token = 'account-a';
    mocks.apiRequest.mockResolvedValueOnce({ opponents: [ai], total: 1, limit: 100 })
      .mockResolvedValueOnce({ opponents: [ai], total: 1, limit: 100 });
    mocks.analyze.mockResolvedValueOnce({ bestMove: 'e7e5', lines: [] })
      .mockResolvedValueOnce({ bestMove: 'b8c6', lines: [] });
    let finish!: (r: any) => void;
    mocks.analyze.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
    try {
      const view = () => <MemoryRouter><PlayComputerPage /></MemoryRouter>;
      const { rerender } = render(view());
      await waitFor(() => expect((screen.getByRole('button', { name: 'Play White' }) as HTMLButtonElement).disabled).toBe(false));
      fireEvent.click(screen.getByRole('button', { name: 'Play White' }));
      fireEvent.click(screen.getByText('e2e4'));
      await waitFor(() => expect((screen.getByText('g1f3') as HTMLButtonElement).disabled).toBe(false));
      fireEvent.click(screen.getByText('g1f3'));
      await waitFor(() => expect((screen.getByText('f1b5') as HTMLButtonElement).disabled).toBe(false));
      fireEvent.click(screen.getByText('f1b5'));
      expect(screen.getByTestId('fen').textContent).not.toBe(initialFen);
      mocks.token = 'account-b';
      mocks.user = { ...previousUser, id: 'second', username: 'Second', profile: { ...previousUser.profile, displayName: 'Second' } };
      rerender(view());
      await act(async () => finish({ bestMove: 'a7a6', lines: [] }));
      expect(screen.getByTestId('fen').textContent).toBe(initialFen);
      expect(screen.queryByRole('button', { name: 'Resign' })).toBeNull();
      expect(screen.queryByTestId('result')).toBeNull();
      expect(mocks.apiRequest.mock.calls.some(c => c[0] === '/api/v1/ai/matches/complete')).toBe(false);
    } finally {
      mocks.user = previousUser;
      mocks.token = previousToken;
    }
  });

  it('Play Computer ignores a late All directory response after switching to Pilot', async () => {
    const ai = (id: string, name: string) => ({ id, displayName: name, handle: id, personality: 'Test', countryCode: 'UN', countryFlag: '🌐', calibratedStrengthElo: 2000, ratings: {} });
    let finishAll!: (r: any) => void;
    mocks.apiRequest.mockReturnValueOnce(new Promise(resolve => { finishAll = resolve; }))
      .mockResolvedValueOnce({ opponents: [ai('pilot', 'Pilot Bot')], total: 1, limit: 100 });
    render(<MemoryRouter><PlayComputerPage /></MemoryRouter>);
    const start = screen.getByRole('button', { name: 'Play White' }) as HTMLButtonElement;
    expect(start.disabled).toBe(true);
    fireEvent.click(screen.getByRole('button', { name: '5-Bot Pilot' }));
    await waitFor(() => expect(start.disabled).toBe(false));
    expect(screen.getByRole('link', { name: 'Profile' }).getAttribute('href')).toBe('/ai/pilot');
    await act(async () => finishAll({ opponents: [ai('old-all', 'Old All Bot')], total: 1, limit: 100 }));
    expect(screen.getByRole('link', { name: 'Profile' }).getAttribute('href')).toBe('/ai/pilot');
    expect(screen.queryByText('Old All Bot')).toBeNull();
  });

  it('Play Computer disables stale selections and honors a changed deep link', async () => {
    const ai = (id: string) => ({ id, displayName: id, handle: id, personality: 'Test', countryCode: 'UN', countryFlag: '🌐', calibratedStrengthElo: 2000, ratings: {} });
    const list = { opponents: [ai('bot-a'), ai('bot-b')], total: 2, limit: 100 };
    let finish!: (r: any) => void;
    mocks.apiRequest.mockResolvedValueOnce(list)
      .mockReturnValueOnce(new Promise(resolve => { finish = resolve; }))
      .mockResolvedValueOnce(list);
    function RouteControls() {
      const navigate = useNavigate();
      return <><button onClick={() => navigate('?aiId=bot-b')}>Open B</button>
        <button onClick={() => navigate('?aiId=missing')}>Open missing</button><PlayComputerPage /></>;
    }
    render(<MemoryRouter initialEntries={['/computer?aiId=bot-a']}><RouteControls /></MemoryRouter>);
    const start = screen.getByRole('button', { name: 'Play White' }) as HTMLButtonElement;
    await waitFor(() => expect(start.disabled).toBe(false));
    expect(screen.getByRole('link', { name: 'Profile' }).getAttribute('href')).toBe('/ai/bot-a');
    fireEvent.click(screen.getByText('Open B'));
    expect(start.disabled).toBe(true);
    expect(screen.queryByRole('link', { name: 'Profile' })).toBeNull();
    await act(async () => finish(list));
    expect(start.disabled).toBe(false);
    expect(screen.getByRole('link', { name: 'Profile' }).getAttribute('href')).toBe('/ai/bot-b');
    fireEvent.click(screen.getByText('Open missing'));
    await waitFor(() => expect(screen.getByText(/Requested opponent is unavailable/)).toBeTruthy());
    expect(start.disabled).toBe(true);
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
    fireEvent.click(screen.getByRole('button', { name: 'Resign Match' }));
    expect(screen.getByTestId('result-pgn').textContent).toContain('1. e4 0-1');
    fireEvent.click(screen.getByRole('button', { name: 'Rematch' }));
    await act(async () => { finish({ bestMove: 'e7e5', lines: [] }); });
    expect(screen.getByTestId('fen').textContent).toBe(initialFen);
    expect(screen.queryByTestId('result')).toBeNull();
    expect((screen.getByText('e2e4') as HTMLButtonElement).disabled).toBe(false);
    expect(mocks.apiRequest).toHaveBeenCalledTimes(1);
  });

  it('starts a bundled beginner bot without a registry request or engine download', async () => {
    vi.useFakeTimers();
    render(<MemoryRouter><LocalPlayPage initialMode="bots" /></MemoryRouter>);
    fireEvent.click(screen.getByRole('button', { name: /Beginner/ }));
    fireEvent.click(screen.getByRole('button', { name: /Krishna Kunal V/ }));
    fireEvent.click(screen.getByRole('button', { name: 'Play' }));
    fireEvent.click(screen.getByText('e2e4'));
    await act(async () => { await vi.advanceTimersByTimeAsync(6000); });
    expect(screen.getByTestId('fen').textContent?.split(' ')[1]).toBe('w');
    expect(mocks.apiRequest).not.toHaveBeenCalled();
    expect(mocks.analyze).not.toHaveBeenCalled();
  });

  it('resumes the same offline bot and replaces the draft only when another game starts', () => {
    vi.useFakeTimers();
    const first = render(<MemoryRouter><LocalPlayPage initialMode="bots" /></MemoryRouter>);
    fireEvent.click(screen.getByRole('button', { name: /Beginner/ }));
    fireEvent.click(screen.getByRole('button', { name: /Krishna Kunal V/ }));
    fireEvent.click(screen.getByRole('button', { name: 'Play' }));
    fireEvent.click(screen.getByText('e2e4'));
    const fen = screen.getByTestId('fen').textContent;
    first.unmount();
    render(<MemoryRouter><LocalPlayPage initialMode="bots" /></MemoryRouter>);
    fireEvent.click(screen.getByRole('button', { name: /Beginner/ }));
    fireEvent.click(screen.getByRole('button', { name: /Krishna Kunal V/ }));
    fireEvent.click(screen.getByRole('button', { name: 'Resume Game' }));
    expect(screen.getByTestId('fen').textContent).toBe(fen);
  });

  it('does not clear a newer hint when an old game’s hint settles', async () => {
    let rejectOld!: (e: Error) => void;
    let resolveNew!: (v: any) => void;
    mocks.analyze.mockImplementationOnce(() => new Promise((_, reject) => { rejectOld = reject; }))
      .mockImplementationOnce(() => new Promise(resolve => { resolveNew = resolve; }));
    render(<MemoryRouter><LocalPlayPage initialMode="bots" /></MemoryRouter>);
    fireEvent.click(screen.getByRole('button', { name: /Beginner/ }));
    fireEvent.click(screen.getByRole('button', { name: /Krishna Kunal V/ }));
    fireEvent.click(screen.getByRole('button', { name: 'Play' }));
    fireEvent.click(screen.getByRole('button', { name: 'Hint' }));
    fireEvent.click(screen.getByRole('button', { name: 'Restart Game' }));
    fireEvent.click(screen.getByRole('button', { name: 'Hint' }));
    await act(async () => { rejectOld(new Error('CANCELLED')); });
    expect((screen.getByRole('button', { name: 'Finding hint…' }) as HTMLButtonElement).disabled).toBe(true);
    await act(async () => { resolveNew({ bestMove: 'e2e4' }); });
    expect(screen.getByText('Hint: e4')).toBeTruthy();
  });

  it('preserves the GM book, then uses a modest timed Stockfish search outside it', async () => {
    vi.spyOn(gmRepertoire, 'chooseGmBookMove').mockResolvedValueOnce('e4').mockResolvedValue(null);
    mocks.analyze.mockResolvedValueOnce({ bestMove: 'g1f3', lines: [
      { depth: 18, multipv: 1, score: { type: 'cp', value: 20 }, pv: ['g1f3'] },
    ] });
    render(<MemoryRouter><LocalPlayPage initialMode="bots" /></MemoryRouter>);
    fireEvent.click(screen.getByRole('button', { name: /Indian GMs/ }));
    fireEvent.click(screen.getByRole('button', { name: /Pentala Harikrishna/ }));
    fireEvent.click(screen.getByRole('button', { name: 'Play Black' }));
    fireEvent.click(screen.getByRole('button', { name: 'Play' }));
    await waitFor(() => expect(screen.getByTestId('fen').textContent).toContain(' b '), { timeout: 8000 });
    expect(mocks.analyze).not.toHaveBeenCalled();
    fireEvent.click(screen.getByText('e7e5'));
    await waitFor(() => expect(mocks.analyze).toHaveBeenCalledWith(expect.objectContaining({
      movetimeMs: expect.any(Number), skillLevel: 20, multipv: 2, limitElo: 2800,
    })), { timeout: 6000 });
  }, 18000);

  it('keeps the finished bot game identity while configuring the next game', () => {
    const { container } = render(<MemoryRouter><LocalPlayPage initialMode="bots" /></MemoryRouter>);
    fireEvent.click(screen.getByRole('button', { name: /Beginner/ }));
    fireEvent.click(screen.getByRole('button', { name: /Krishna Kunal V/ }));
    fireEvent.click(screen.getByRole('button', { name: 'Play' }));
    fireEvent.click(screen.getByRole('button', { name: 'Resign' }));
    fireEvent.click(screen.getByRole('button', { name: 'Resign Match' }));
    fireEvent.click(screen.getByRole('button', { name: 'Close Result' }));
    fireEvent.click(screen.getByRole('button', { name: /Advanced/ }));
    fireEvent.click(screen.getByRole('button', { name: 'Play Black' }));
    fireEvent.click(screen.getByText('Options'));
    fireEvent.click(screen.getByRole('button', { name: '10+0' }));
    expect(container.querySelector('.player-bar .player-name')?.textContent).toContain('Krishna Kunal V');
    expect(container.querySelectorAll('.player-clock')).toHaveLength(0);
    fireEvent.click(screen.getByRole('button', { name: 'Play' }));
    expect(container.querySelector('.player-bar .player-name')?.textContent).toContain('Hari Khatri');
    expect(container.querySelectorAll('.player-clock')).toHaveLength(2);
  });

  it.each(['', '(none)', 'a1a8', 'e7e5'])('keeps local bot moving when the engine returns %s', async (bestMove) => {
    vi.useFakeTimers();
    vi.spyOn(Math, 'random').mockReturnValue(0.99);
    mocks.apiRequest.mockResolvedValue({bots:[{id:'fixture',kingName:'Fixture',armyName:'Test',targetElo:1800,personality:'Test'}]});
    mocks.analyze.mockResolvedValue({bestMove, lines:[]});
    render(<MemoryRouter><LocalPlayPage initialMode="bots" /></MemoryRouter>);
    await act(async () => {});
    fireEvent.click(screen.getByRole('button', {name:'Play'}));
    fireEvent.click(screen.getByText('e2e4'));
    await act(async () => { await vi.advanceTimersByTimeAsync(6000); });
    const fen = screen.getByTestId('fen').textContent!;
    expect(fen.split(' ')[1]).toBe('w');
    expect(fen.split(' ')[5]).toBe('2');
    expect(mocks.analyze).toHaveBeenCalledTimes(1);
    if (bestMove === 'e7e5') expect(fen).toContain('4p3/4P3');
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

  it('auto-accepts only once, ignores cancelled offers, and ignores stale human-only preferences', () => {
    setup();
    const offer = { offerId: 'offer-test', aiOpponent: { id: 'ai-1', displayName: 'Test AI', rating: 1200 }, color: 'black', timeCategory: 'bullet', timeControlLabel: '1+1', initialSeconds: 60, incrementSeconds: 1 };
    fireEvent.click(screen.getByRole('button', { name: /^Play$/ }));
    emit('matchmaking:fallback_ready', offer);
    emit('matchmaking:fallback_ready', offer);
    const acceptCalls = () => mocks.emitter.mock.calls.filter(c => c[0] === 'matchmaking:accept_ai');
    expect(acceptCalls()).toHaveLength(1);
    fireEvent.click(screen.getByText('Cancel Search'));
    emit('matchmaking:ai_matched', offer);
    expect(mocks.analyze).not.toHaveBeenCalled();
    expect(screen.queryByText('Match options')).toBeNull();
    localStorage.setItem('ascendra.matchmaking.humanOnly','1');
    cleanup(); setup();
    expect(screen.queryByLabelText('Human only')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: /^Play$/ }));
    emit('matchmaking:fallback_ready', offer);
    expect(acceptCalls()).toHaveLength(2);
    expect(screen.getByText('Opponent found')).toBeTruthy();
    expect(mocks.emitter).toHaveBeenCalledWith('matchmaking:join', expect.objectContaining({ humanOnly: false }));
  });
  it('paints a server terminal preview without enabling moves or opening uncommitted rewards', () => {
    setup();
    const game = new Chess();
    const uciMoves = ['f2f3','e7e5','g2g4','d8h4'];
    const moves: any[] = [];
    for (const uci of uciMoves.slice(0,3)) {
      const move = game.move({from:uci.slice(0,2),to:uci.slice(2,4)});
      moves.push({uci,san:move.san});
    }
    const base = {id:'settling-match',whiteUserId:'human',blackUserId:'other',status:'active',
      initialSeconds:300,incrementSeconds:0,whiteTimeMs:290000,blackTimeMs:290000,
      currentFen:game.fen(),moves:[...moves],revision:4};
    emit('match:state',base);
    const final = game.move({from:'d8',to:'h4'});
    moves.push({uci:'d8h4',san:final.san});
    const preview = {...base,status:'settling',currentFen:game.fen(),moves,revision:5,outcome:'black_win',terminationReason:'checkmate'};
    emit('match:terminal_preview',preview);
    expect(screen.getByTestId('fen').textContent).toBe(game.fen());
    expect(screen.getByText('Checkmate — saving result…')).toBeTruthy();
    expect((screen.getByRole('button',{name:'e2e4'}) as HTMLButtonElement).disabled).toBe(true);
    expect(screen.queryByTestId('result')).toBeNull();
    expect(mocks.refreshUser).not.toHaveBeenCalled();
    emit('match:state',base);
    expect(screen.getByTestId('fen').textContent).toBe(game.fen());
    emit('match:ended',{...preview,status:'completed',ratingScope:'human_competitive',ratingSystem:'category_v2',ratingDeltaWhite:-8});
    expect(screen.getByTestId('result')).toBeTruthy();
    expect(mocks.refreshUser).toHaveBeenCalledTimes(1);
  });
  it('shows only authoritative own-side rewards and suppresses held awards', () => {
    setup();
    const base={id:'reward-match',whiteUserId:'other',blackUserId:'human',status:'completed',
      initialSeconds:180,incrementSeconds:0,currentFen:initialFen,moves:[],outcome:'black_win',terminationReason:'resignation',
      xpAwardedWhite:2,xpAwardedBlack:18,apAwardedWhite:0,apAwardedBlack:3,mode:'casual_online'};
    emit('match:ended',{match:{...base,revision:1,fairPlayStatus:'pending_verification'}});
    const modal=screen.getByTestId('result');
    expect(modal.getAttribute('data-xp')).toBe('');
    expect(modal.getAttribute('data-ap')).toBe('');
    expect(modal.getAttribute('data-reward-note')).toContain('pending');
    emit('match:ended',{match:{...base,revision:2,fairPlayStatus:'clear'}});
    expect(modal.getAttribute('data-xp')).toBe('18');
    expect(modal.getAttribute('data-ap')).toBe('3');
    expect(modal.getAttribute('data-reward-note')).toBe('');
  });
});
