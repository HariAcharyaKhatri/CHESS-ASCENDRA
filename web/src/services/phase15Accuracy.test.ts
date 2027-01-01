import { describe, expect, it, vi } from 'vitest';
import { Chess } from 'chess.js';
import { ascendraAggregate, ascendraMoveAccuracy, moverWinProbability, ASCENDRA_ACCURACY_VERSION } from '../chess/ascendraAccuracy';
import { classifyReviewedMove } from '../chess/classifier';
import { evaluateComparableRoot, reconstructCachedReview, runPositionByPositionAnalysis } from './reviewSync';
import type { EngineLine, SearchResult, StockfishWorkerClient } from '../engine/stockfishWorker';

const fen = new Chess().fen();
const line=(depth:number,multipv:number,uci:string,value:number):EngineLine=>({depth,multipv,pv:[uci],score:{type:'cp',value}});
const result=(lines:EngineLine[],bestMove='e2e4'):SearchResult=>({lines,bestMove,depth:lines[0].depth,nodes:600,durationMs:20,exactLinesByDepth:lines});
const mockWorker = (results:SearchResult[])=>({analyze:vi.fn().mockImplementation(async()=>results.shift()),dispose:vi.fn(),init:vi.fn(),engineVersion:'Stockfish 18',engineVariant:'lite',nnueNetworkId:'lite'} as unknown as StockfishWorkerClient);
const rootInput = {worker:mockWorker([]),fen,playedUci:'d2d4',targetDepth:12,multipv:2,nodes:40000};
describe('Ascendra v4 root-comparable move accuracy',()=>{
 it('same mover score gives 100, losing best opportunity penalizes both sides equally',()=>{
   expect(ascendraMoveAccuracy({best:{type:'cp',value:120},played:{type:'cp',value:120},depth:12})).toBe(100);
   expect(ascendraMoveAccuracy({best:{type:'cp',value:120},played:{type:'cp',value:-35},depth:12})).toBe(52.7);
   expect(moverWinProbability({type:'mate',value:1})).toBe(100);
   expect(moverWinProbability({type:'mate',value:-2})).toBe(0);
   expect(ascendraAggregate([100,100,10])).toBe(47.5);
   expect(ascendraAggregate([])).toBeNull();
   for(const [best,played,expected] of [
     [{type:'cp',value:100},{type:'cp',value:0},66.2],
     [{type:'mate',value:1},{type:'cp',value:0},8.5],
     [{type:'cp',value:0},{type:'mate',value:-1},8.5],
     [{type:'cp',value:-500},{type:'cp',value:-1000},60.1],
   ] as const) expect(ascendraMoveAccuracy({best,played,depth:12})).toBe(expected);
   expect(ascendraAggregate([100,50,0])).toBe(26.5);
   expect(ascendraAggregate([100,100,1])).toBe(35);
   expect(()=>ascendraMoveAccuracy({best:{type:'mate',value:0},played:{type:'cp',value:0},depth:12})).toThrow();

 });
 it('takes exact matching PV2 without running a second engine search',async()=>{
   const worker=mockWorker([result([line(12,1,'e2e4',100),line(12,2,'d2d4',20)])]);
   const root=await evaluateComparableRoot({...rootInput,worker});
   expect(root).toMatchObject({bestMove:'e2e4',bestScore:{value:100},playedScore:{value:20},depth:12});
   expect(worker.analyze).toHaveBeenCalledTimes(1);
 });
 it('compares same root using constrained search instead of a separate board',async()=>{
   const worker=mockWorker([result([line(12,1,'e2e4',100),line(12,2,'g1f3',80),line(10,1,'e2e4',60)]),
      result([line(10,1,'d2d4',-120)],'d2d4')]);
   const root=await evaluateComparableRoot({...rootInput,worker});
   expect(root).toMatchObject({bestMove:'e2e4',bestScore:{value:60},playedScore:{value:-120},depth:10});
   expect(worker.analyze).toHaveBeenLastCalledWith({fen,initialFen:undefined,history:undefined,depth:12,multipv:1,nodes:40000,searchmoves:['d2d4'],resetHash:true});
 });
 it('rejects missing, bound or non-comparable root scores; never yields fabricated 100 or 0',async()=>{
   for(const lines of [[line(12,2,'d2d4',20)],[{...line(12,1,'e2e4',20),bound:'lower' as const}]]) {
     await expect(evaluateComparableRoot({...rootInput,worker:mockWorker([result(lines)])})).rejects.toThrow(/best-move/);
   }
   await expect(evaluateComparableRoot({...rootInput,worker:mockWorker([result([line(12,1,'e2e4',100)]),result([line(11,1,'d2d4',0)],'d2d4')])})).rejects.toThrow(/same-depth/);
 });
 it('classification is separate from book and near-best accuracy; no label override to 100',()=>{
   const scored=classifyReviewedMove({san:'d4',uci:'d2d4',bestMoveUci:'e2e4',turn:'w',evalBefore:{type:'cp',value:100},evalAfter:{type:'cp',value:90},legalMoveCount:20,isBook:true,isSacrifice:false,mode:'standard'});
   expect(scored.label).toBe('book');
   expect(scored.accuracy).toBeLessThan(100);
 });
 it('validates compact cache formula, evidence, side, legal move, accuracy and aggregate',()=>{
   const input={best:{type:'cp' as const,value:100},played:{type:'cp' as const,value:20},depth:12};
   const accuracy=ascendraMoveAccuracy(input);
   const match={initialFen:fen,moves:[{uci:'d2d4'}]};
   const p={ply:1,side:'w',playedUci:'d2d4',bestUci:'e2e4',evalBeforeCp:100,evalAfterCp:20,classification:'good',accuracyInput:input,depth:12,accuracy};
   const cache={classificationFormulaVersion:'ascendra-web-v5',accuracyFormulaVersion:ASCENDRA_ACCURACY_VERSION,positions:[p],whiteAccuracy:ascendraAggregate([accuracy]),blackAccuracy:null};
   expect(reconstructCachedReview(match,cache)?.[0].accuracy).toBe(accuracy);
   expect(reconstructCachedReview(match,{...cache,whiteAccuracy:100})).toBeNull();
   expect(reconstructCachedReview(match,{...cache,accuracyFormulaVersion:'legacy'})).toBeNull();
   expect(reconstructCachedReview(match,{...cache,positions:[{...p,accuracyInput:null}]})).toBeNull();
   expect(reconstructCachedReview(match,{...cache,positions:[{...p,side:'b'}]})).toBeNull();
   expect(reconstructCachedReview(match,{...cache,positions:[{...p,accuracy:100}]})).toBeNull();
 });
 it('uses PGN setup position, preserves promotion identity and refuses empty games',async()=>{
   const initialFen='7k/P7/8/8/8/8/8/7K w - - 0 1';
   const worker=mockWorker([result([line(12,1,'a7a8q',1000),line(12,2,'a7a8r',500)],'a7a8q')]);
   const output=await runPositionByPositionAnalysis({worker,uciOrPgnMoves:{pgn:`[SetUp "1"]\n[FEN "${initialFen}"]\n\n1. a8=R+ *`},targetDepth:12,multipv:2,mode:'standard'});
   expect(worker.analyze).toHaveBeenCalledWith(expect.objectContaining({initialFen,history:[],resetHash:true}));
   expect(output.initialFen).toBe(initialFen); expect(output.rows[0].uci).toBe('a7a8r');
   expect(output.whiteAccuracy).toBeLessThan(100);
   await expect(runPositionByPositionAnalysis({worker,uciOrPgnMoves:{pgn:'[Event "Empty"]\n[Result "*"]\n\n*'},targetDepth:12,mode:'standard'})).rejects.toThrow(/no recorded moves/);
 });
});
