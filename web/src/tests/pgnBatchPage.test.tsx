import React from 'react';
import { MemoryRouter } from 'react-router-dom';
vi.mock('../services/themeContext',()=>({useThemePrefs:()=>({prefs:{reviewShowEvalBar:true,reviewShowBestArrow:true}})}));
import { act,cleanup,fireEvent,render,screen,waitFor,within } from '@testing-library/react';
import {afterEach,beforeEach,describe,expect,it,vi} from 'vitest';
const mock=vi.hoisted(()=>({analyze:vi.fn(),dispose:vi.fn()}));
vi.mock('../services/reviewSync',()=>({beginForegroundReview:()=>()=>{},runPositionByPositionAnalysis:mock.analyze}));
vi.mock('../engine/stockfishWorker',()=>({StockfishWorkerClient:class{dispose=mock.dispose;stop=vi.fn();analyze=vi.fn();}}));
vi.mock('../chess/classifier',async(importOriginal)=>({...await importOriginal<any>(),loadOpenings:async()=>[]}));
import { AnalysisPage } from '../pages/AnalysisPage';
const game=(i:number,body='1.e4 e5 2.Nf3 Nc6 *')=>`[Event "Synthetic"]\n[Round "${i}"]\n[White "W${i}"]\n[Black "B${i}"]\n[Result "*"]\n\n${body}`;
function result(params:any){return {rows:params.uciOrPgnMoves.uciMoves.map((uci:string)=>({uci,san:'e4',label:'good',evalBefore:{type:'cp',value:0},evalAfter:{type:'cp',value:0},commentary:'Engine review'})),whiteAccuracy:80,blackAccuracy:81,avgDepth:8};}
const row=(i:number)=>screen.getByRole('listitem',{name:`Game ${i}`});
const load=async(input:string)=>{
  fireEvent.change(screen.getByRole('textbox',{name:'PGN games'}),{target:{value:input}});
  fireEvent.click(screen.getByRole('button',{name:'Load PGN'}));
  await screen.findByRole('region',{name:'Imported games'});
};
beforeEach(()=>{vi.clearAllMocks();mock.analyze.mockImplementation(async(p:any)=>result(p));});
afterEach(cleanup);
describe('Analysis board PGN collection',()=>{
  it('preserves analyzed games on invalid import and allows rerun',async()=>{
    render(<MemoryRouter><AnalysisPage/></MemoryRouter>);
    await load(game(1));
    fireEvent.click(screen.getByRole('button',{name:'Analyze selected (1)'}));
    await screen.findByText('Analyzed',{exact:true});
    await load('invalid');
    await screen.findByRole('alert');
    expect(within(row(1)).getByText('Analyzed')).toBeTruthy();
    fireEvent.click(screen.getByRole('checkbox',{name:'Select all games / reanalyze'}));
    fireEvent.click(screen.getByRole('button',{name:'Analyze selected (1)'}));
    await waitFor(()=>expect(mock.analyze).toHaveBeenCalledTimes(2));
  });
  it('queues 13 games serially and renders independent completed results',async()=>{
    render(<MemoryRouter><AnalysisPage/></MemoryRouter>);
    await load(Array.from({length:13},(_,i)=>game(i+1)).join('\n\n'));
    expect(screen.getAllByRole('listitem')).toHaveLength(13);
    fireEvent.click(screen.getByRole('button',{name:'Analyze selected (13)'}));
    await screen.findByText('Batch finished: 13 analyzed, 0 failed of 13 selected.');
    expect(mock.analyze).toHaveBeenCalledTimes(13);
    expect(screen.getAllByText('Analyzed',{exact:true})).toHaveLength(13);
    fireEvent.click(within(row(8)).getByRole('button'));
    expect(within(row(8)).getByRole('button').getAttribute('aria-current')).toBe('true');
    expect(screen.getByText('Batch game analysis (this session)')).toBeTruthy();
    expect(mock.dispose.mock.calls.length).toBe(13);
  });
  it('does not enqueue empty/invalid/duplicate; can deselect, cancel and resume uncompleted entries',async()=>{
    render(<MemoryRouter><AnalysisPage/></MemoryRouter>);
    await load([game(1),game(2,''),game(1),game(3),game(4,'1.e4 Kf2 *')].join('\n\n'));
    expect(screen.getByRole('button',{name:'Analyze selected (2)'})).toBeTruthy();
    expect((within(row(2)).getByRole('checkbox') as HTMLInputElement).disabled).toBe(true);
    expect((within(row(3)).getByRole('checkbox') as HTMLInputElement).disabled).toBe(true);
    let resolveFirst:(v:any)=>void=()=>{};
    mock.analyze.mockImplementationOnce((p:any)=>new Promise(r=>{resolveFirst=()=>r(result(p))}));
    fireEvent.click(screen.getByRole('button',{name:'Analyze selected (2)'}));
    await waitFor(()=>expect(within(row(1)).getByText('Analyzing')).toBeTruthy());
    fireEvent.click(screen.getByRole('button',{name:'Cancel batch'}));
    expect(screen.getByText('Batch cancelled. Completed results are retained.')).toBeTruthy();
    await act(async()=>resolveFirst(null));
    expect(mock.analyze).toHaveBeenCalledTimes(1);
    expect(screen.getAllByText('Cancelled',{exact:true})).toHaveLength(2);
    fireEvent.click(within(row(4)).getByRole('checkbox'));
    fireEvent.click(screen.getByRole('button',{name:'Analyze selected (1)'}));
    await screen.findByText('Batch finished: 1 analyzed, 0 failed of 1 selected.');
    expect(mock.analyze).toHaveBeenCalledTimes(2);
    expect(within(row(1)).getByText('Analyzed')).toBeTruthy();
  });
  it('keeps FEN and single-PGN flow; custom Black-to-move displays real move number',async()=>{
    render(<MemoryRouter><AnalysisPage/></MemoryRouter>);
    await load('[SetUp "1"]\n[FEN "4k3/8/8/8/8/8/4P3/4K3 b - - 0 42"]\n\n42... Kf7 43.Kf2 *');
    const moves=screen.getByTestId('move-list');
    expect(within(moves).getByText('42.')).toBeTruthy();
    expect(within(moves).getByText('43.')).toBeTruthy();
    expect(screen.getByText('Evaluation and WDL unavailable until analyzed.')).toBeTruthy();
  });
});
