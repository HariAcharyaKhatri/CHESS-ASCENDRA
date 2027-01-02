import React from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { ascendraMoveAccuracy, ascendraAggregate } from '../chess/ascendraAccuracy';
import { GameReviewPage, savedReviewVariation, terminalReviewPosition } from '../pages/GameReviewPage';

const mockUser = {
  id: 'u-white',
  username: 'WhiteUser',
  profile: { displayName: 'WhiteUser', countryCode: 'IN', avatarVersion: 0 },
};

const mockPrefs = {reviewAutoStart:true,reviewShowEvalBar:true,reviewShowBestArrow:true};
vi.mock('../services/themeContext',()=>({useThemePrefs:()=>({prefs:mockPrefs})}));
vi.mock('../services/authContext', () => ({
  useAuth: () => ({ user: mockUser }),
}));

const apiRequestMock = vi.fn();
const engineAnalyzeMock = vi.fn();
const runReviewMock = vi.fn();
vi.mock('../services/api', () => ({
  apiRequest: (...args: any[]) => apiRequestMock(...args),
  getStoredToken: () => null,
}));

vi.mock('../components/ChessBoard', () => ({
  ChessBoard: (props: any) => (
    <div data-testid="review-board" data-fen={props.fen} data-badge={props.squareBadge?.symbol ?? ''} data-flipped={String(props.flipped)} />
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


function v4Cache(cache:any) {
  cache.accuracyFormulaVersion='ascendra_accuracy_v4';
  cache.classificationFormulaVersion='ascendra-web-v5';
  cache.requestedTargetDepth=cache.analysisLevel==='full'?20:12;
  cache.actualMinDepth=Math.min(...cache.positions.map((p:any)=>p.depth));
  for(const p of cache.positions){
    p.side??=(p.ply%2===1?'w':'b');
    const sign=p.side==='w'?1:-1;
    const best={type:'cp',value:p.evalBeforeCp*sign};
    const played={type:'cp',value:p.evalAfterCp*sign};
    if(p.bestUci===p.playedUci)p.evalBeforeCp=p.evalAfterCp;
    p.accuracyInput=p.accuracyInput??{best:p.bestUci===p.playedUci?played:best,played,depth:p.depth};
    p.accuracy=ascendraMoveAccuracy(p.accuracyInput);
  }
  cache.whiteAccuracy=ascendraAggregate(cache.positions.filter((p:any)=>p.side==='w').map((p:any)=>p.accuracy));
  cache.blackAccuracy=ascendraAggregate(cache.positions.filter((p:any)=>p.side==='b').map((p:any)=>p.accuracy));
  return cache;
}

describe('GameReviewPage Summary + Move-by-Move Chess.com flow', () => {
  beforeEach(() => {
    localStorage.clear();
    apiRequestMock.mockReset();
    engineAnalyzeMock.mockReset();
    runReviewMock.mockReset();
    mockPrefs.reviewAutoStart = true;
  });
  afterEach(() => {
    cleanup();
  });

  it('does not run a local review when active or server denies with MATCH_ACTIVE',async()=>{
    apiRequestMock.mockResolvedValueOnce({id:'live',status:'active',moves:[]});
    const {unmount}=render(<MemoryRouter initialEntries={['/review?matchId=live']}><GameReviewPage/></MemoryRouter>);
    await screen.findByText('Game Review is unavailable until the match is complete.');
    expect(runReviewMock).not.toHaveBeenCalled();unmount();
    apiRequestMock.mockResolvedValueOnce({id:'done',status:'completed',moves:[]}).mockRejectedValueOnce(Object.assign(new Error('Review unavailable while playing'),{code:'MATCH_ACTIVE',status:409}));
    render(<MemoryRouter initialEntries={['/review?matchId=done']}><GameReviewPage/></MemoryRouter>);
    await screen.findByRole('button',{name:'Retry Review'});
    expect(runReviewMock).not.toHaveBeenCalled();
  });
  it('does not automatically compute a missing review when auto-start is off',async()=>{
    mockPrefs.reviewAutoStart = false;
    apiRequestMock.mockResolvedValueOnce({id:'m-missing',status:'completed',moves:[{uci:'e2e4'}]})
      .mockResolvedValueOnce({});
    render(<MemoryRouter initialEntries={['/review?matchId=m-missing']}><GameReviewPage/></MemoryRouter>);
    await screen.findByRole('button',{name:'Start analysis'});
    expect(apiRequestMock).toHaveBeenCalledTimes(2);
    expect(runReviewMock).not.toHaveBeenCalled();
    expect(engineAnalyzeMock).not.toHaveBeenCalled();
  });
  it('distinguishes a failed game list from an empty list',async()=>{
    apiRequestMock.mockRejectedValueOnce(new Error('Offline'));
    render(<MemoryRouter><GameReviewPage/></MemoryRouter>);
    await screen.findByRole('alert');
    expect(screen.queryByText(/No completed games yet/)).toBeNull();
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

  it.each([true, false])('opens saved Summary and Coach review with automatic analysis %s', async (autoStart) => {
    mockPrefs.reviewAutoStart = autoStart;
    const match = {
      id: 'm-cached',status:'completed',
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
          pvSan: ['c5', 'Nf3'],
          alternatives:[{uci:'c7c5',san:'c5',evalWhiteCp:28,pvUci:['c7c5','g1f3'],depth:20},{uci:'g8f6',san:'Nf6',evalWhiteCp:45,pvUci:['g8f6','b1c3'],depth:20}],
          wdl: { white: 62, draw: 22, black: 16 },
          classification: 'inaccuracy',
          depth: 20,
          isCritical: true,
        },
      ],
    };
    apiRequestMock.mockImplementation(async (path: string) => {
      if (path === '/api/v1/matches/m-cached') return match;
      if (path === '/api/v1/matches/m-cached/review') return { full: v4Cache(cached), preferred: cached };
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
    expect(screen.getByText(/1 move · Full/)).toBeTruthy();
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
    // Saved line is immediately available, no separate analysis or engine lines tab.
    expect(screen.queryByRole('tab',{name:'Lines'})).toBeNull();
    expect(screen.queryByText('Engine Lines')).toBeNull();
    expect(screen.queryByRole('button',{name:'More lines'})).toBeNull();
    expect(screen.getByLabelText('Saved engine continuation')).toBeTruthy();
    expect(screen.getByText('Alternative 2')).toBeTruthy();
    fireEvent.click(screen.getByRole('button',{name:'Explore alternative 2: Nf6'}));
    expect(screen.getByLabelText('Evaluation —')).toBeTruthy();
    expect(screen.getByTestId('review-board').getAttribute('data-fen')).not.toBe(playedFen);
    fireEvent.click(screen.getByRole('button',{name:'Back to main game'}));
    fireEvent.click(screen.getByRole('button',{name:'Explore saved line: Nf3'}));
    expect(screen.getByLabelText('Evaluation —')).toBeTruthy();
    fireEvent.click(screen.getByRole('button',{name:'Back to main game'}));
    expect(screen.getByTestId('review-board').getAttribute('data-fen')).toBe(playedFen);
    expect(runReviewMock).not.toHaveBeenCalled();
    expect(engineAnalyzeMock).not.toHaveBeenCalled();
    // Moves tab shows real notation.
    fireEvent.click(screen.getByRole('tab', { name: /Moves \(1\)/i }));
    await waitFor(() => expect(screen.getByTestId('move-list')).toBeTruthy());
    expect(within(screen.getByTestId('move-list')).getByText('e4')).toBeTruthy();
    expect(within(screen.getByTestId('move-list')).getByText('e5')).toBeTruthy();
    const pair=within(screen.getByLabelText('Current move pair'));
    expect(pair.getByRole('button',{name:'e5'}).getAttribute('aria-pressed')).toBe('true');
    fireEvent.click(pair.getByRole('button',{name:'e4'}));
    expect(screen.getByTestId('review-board').getAttribute('data-badge')).toBe('★');
    fireEvent.click(pair.getByRole('button',{name:'e5'}));

    // Return to Summary cleanly.
    fireEvent.click(screen.getAllByRole('button', { name: /^Summary$/i })[0]);
    await waitFor(() => expect(screen.getByText('Classification')).toBeTruthy());
    expect(screen.getByTestId('review-board').getAttribute('data-fen')).toBe(playedFen);
    // Clicking a side-specific count jumps directly to that exact position.
    fireEvent.click(screen.getByRole('button',{name:'White Best (1)'}));
    expect(screen.getByTestId('review-board').getAttribute('data-badge')).toBe('★');
    expect(screen.getAllByLabelText('Classification filter')[0].textContent).toContain('White Best · 1/1');
    expect(screen.queryByRole('button',{name:'Black Best (0)'})).toBeNull();
    fireEvent.click(screen.getAllByRole('button',{name:'Summary'})[0]);
    fireEvent.click(screen.getByRole('button',{name:'Black Inaccuracy (1)'}));
    expect(screen.getByTestId('review-board').getAttribute('data-fen')).toBe(playedFen);
    expect(screen.getByTestId('review-board').getAttribute('data-badge')).toBe('?!');
  });

  it('filters matching moves by side and steps through every occurrence without touching other plies', async () => {
    const match={id:'m-filter',status:'completed',whiteUserId:'u-white',blackUserId:'u-black',initialFen:'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',moves:['e2e4','e7e5','g1f3','b8c6'].map(uci=>({uci}))};
    const cached={analysisLevel:'normal',actualAvgDepth:10,positions:match.moves.map((m,i)=>({ply:i+1,playedUci:m.uci,bestUci:m.uci,classification:'best',evalBeforeCp:20,evalAfterCp:20,depth:10}))};
    apiRequestMock.mockImplementation(async (path:string)=>path.endsWith('/review')?{preferred:v4Cache(cached)}:match);
    render(<MemoryRouter initialEntries={['/review?matchId=m-filter']}><Routes><Route path="/review" element={<GameReviewPage/>}/></Routes></MemoryRouter>);
    await waitFor(()=>expect(screen.getByRole('button',{name:'White Best (2)'})).toBeTruthy());
    fireEvent.click(screen.getByRole('button',{name:'White Best (2)'}));
    const first=screen.getByTestId('review-board').getAttribute('data-fen');
    expect(screen.getAllByLabelText('Classification filter')[0].textContent).toContain('1/2');
    fireEvent.click(screen.getAllByRole('button',{name:'Next matching move'})[0]);
    expect(screen.getByTestId('review-board').getAttribute('data-fen')).not.toBe(first);
    expect(screen.getAllByLabelText('Classification filter')[0].textContent).toContain('2/2');
    expect((screen.getAllByRole('button',{name:'Next matching move'})[0] as HTMLButtonElement).disabled).toBe(true);
    fireEvent.click(screen.getAllByRole('button',{name:'Previous matching move'})[0]);
    expect(screen.getByTestId('review-board').getAttribute('data-fen')).toBe(first);
    fireEvent.click(screen.getAllByRole('button',{name:'All moves'})[0]);
    expect(screen.queryByLabelText('Classification filter')).toBeNull();
  });


  it('focuses the signed-in Black player and displays a real checkmate outcome instead of a clipped score, including variation replay', async () => {
    const moves=['f2f3','e7e5','g2g4','d8h4'];
    const match={id:'m-mate',status:'completed',whiteUserId:'u-black',blackUserId:'u-white',outcome:'black_win',terminationReason:'checkmate',
      initialFen:'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',moves:moves.map(uci=>({uci}))};
    const cached={analysisLevel:'normal',actualAvgDepth:8,positions:moves.map((uci,i)=>({ply:i+1,playedUci:uci,bestUci:uci,classification:'best',evalBeforeCp:10,evalAfterCp:i===3?-2500:20,depth:8,...(i===3?{accuracyInput:{best:{type:'mate',value:1},played:{type:'mate',value:1},depth:8}}:{}),wdl:{white:20,draw:30,black:50},...(i===1?{alternatives:[{uci:'e7e5',san:'e5',evalWhiteCp:10,pvUci:['e7e5','g2g4','d8h4'],depth:8}]}:{})}))};
    apiRequestMock.mockImplementation(async (path:string)=>path.endsWith('/review')?{preferred:v4Cache(cached)}:match);
    render(<MemoryRouter initialEntries={['/review?matchId=m-mate']}><Routes><Route path="/review" element={<GameReviewPage/>}/></Routes></MemoryRouter>);
    await waitFor(()=>expect(screen.getByLabelText('Evaluation 0-1 · Checkmate')).toBeTruthy());
    expect(screen.getByLabelText('Win draw loss probabilities').textContent).toContain('Black 100.0%');
    expect(screen.getByTestId('review-board').getAttribute('data-flipped')).toBe('true');
    fireEvent.click(screen.getAllByRole('button',{name:'Start Review'})[0]);
    expect(screen.getAllByText('Move 1/2 · B').length).toBeGreaterThan(0);
    expect(screen.getByRole('button',{name:'Explore saved line: Qh4#'})).toBeTruthy();
    fireEvent.click(screen.getByRole('button',{name:'Explore saved line: Qh4#'}));
    expect(screen.getByLabelText('Evaluation 0-1 · Checkmate')).toBeTruthy();
    expect(screen.queryByLabelText('Saved engine continuation')).toBeNull();
    expect(screen.getByLabelText('Win draw loss probabilities').textContent).toContain('Black 100.0%');
    fireEvent.click(screen.getByRole('button',{name:'Back to main game'}));
    expect(screen.getByLabelText('Evaluation +0.20')).toBeTruthy();
    fireEvent.click(screen.getAllByRole('button',{name:'Last move'})[0]);
    expect(screen.getByLabelText('Evaluation 0-1 · Checkmate')).toBeTruthy();
    expect(screen.queryByLabelText('Saved engine continuation')).toBeNull();
    expect(screen.getByLabelText('Win draw loss probabilities').textContent).toContain('Black 100.0%');
    // The explicitly requested Best preview refers to the position BEFORE mate.
    fireEvent.click(screen.getAllByRole('button',{name:'Show best move'})[0]);
    expect(screen.getByLabelText('Evaluation -M1')).toBeTruthy();
    expect(screen.getByLabelText('Saved engine continuation')).toBeTruthy();
  });

  it('determines the winner and draw from the actual terminal FEN, not an engine score', () => {
    expect(terminalReviewPosition('rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3')).toEqual({result:'0-1',reason:'Checkmate',whitePercent:0});
    expect(terminalReviewPosition('7k/6Q1/5K2/8/8/8/8/8 b - - 0 1')).toEqual({result:'1-0',reason:'Checkmate',whitePercent:100});
    expect(terminalReviewPosition('7k/5Q2/6K1/8/8/8/8/8 b - - 0 1')).toEqual({result:'½-½',reason:'Stalemate',whitePercent:50});
    expect(terminalReviewPosition('7k/8/6K1/8/8/8/8/8 b - - 0 1')).toEqual({result:'½-½',reason:'Insufficient material',whitePercent:50});
    expect(terminalReviewPosition('rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1')).toBeNull();
  });

  it('does not present a contradictory or illegal saved line as the engine recommendation', () => {
    const row: any = {fenBefore:'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',bestMoveUci:'c7c5',pvSan:['e5','Nf3']};
    expect(savedReviewVariation(row).map(m=>m.san)).toEqual(['c5']);
    expect(savedReviewVariation({...row,pvSan:['c5','Nf3','illegal']}).map(m=>m.san)).toEqual(['c5','Nf3']);
    expect(savedReviewVariation({...row,bestMoveUci:'a1a8'})).toEqual([]);
  });

  it('does not claim 100% completion while final position is still being analyzed', async () => {
    const match = {id:'m-wait',status:'completed',whiteUserId:'u-white',blackUserId:'u-black',moves:[{uci:'e2e4'},{uci:'e7e5'}],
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
