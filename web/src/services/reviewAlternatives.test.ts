import { describe, expect, it } from 'vitest';
import { Chess } from 'chess.js';
import { collectReviewAlternatives, decodeReviewAlternatives, reconstructCachedReview, REVIEW_PROFILES } from './reviewSync';
import type { EngineLine, SearchResult } from '../engine/stockfishWorker';

const fen = new Chess().fen();
const line = (multipv:number,pv:string[],value:number,depth=8):EngineLine => ({multipv,depth,score:{type:'cp',value},pv});
const result = (lines:EngineLine[],bestMove='e2e4'):SearchResult=>({bestMove,lines,depth:8,nodes:100,durationMs:10});
describe('review scored alternatives',()=>{
  it('normal requests depth 12 and two real lines',()=>{
    expect(REVIEW_PROFILES.normal).toMatchObject({depth:12,multipv:2,variant:'lite'});
    const data=collectReviewAlternatives(fen,result([line(2,['d2d4','d7d5'],14),line(1,['e2e4','e7e5'],25)]));
    expect(data.primary.multipv).toBe(1);
    expect(data.alternatives).toEqual([
      {uci:'e2e4',san:'e4',evalWhiteCp:25,pvUci:['e2e4','e7e5'],depth:8,mateInWhite:null},
      {uci:'d2d4',san:'d4',evalWhiteCp:14,pvUci:['d2d4','d7d5'],depth:8,mateInWhite:null},
    ]);
  });
  it('rejects PV2-only, contradictory, illegal and bound PV1 instead of using false score',()=>{
    expect(()=>collectReviewAlternatives(fen,result([line(2,['d2d4'],12)]))).toThrow(/best-move/);
    expect(()=>collectReviewAlternatives(fen,result([line(1,['d2d4'],12)]))).toThrow(/best-move/);
    expect(()=>collectReviewAlternatives(fen,result([line(1,['a1a8'],12)],'a1a8'))).toThrow(/best-move/);
    expect(()=>collectReviewAlternatives(fen,result([{...line(1,['e2e4'],12),bound:'lower'}]))).toThrow(/best-move/);
  });
  it('drops duplicate roots, stale depth, unscored and illegal alternate lines',()=>{
    const primary=line(1,['e2e4','e7e5','a1a8'],25);
    const bad=[line(2,['e2e4'],20),line(2,['d2d4'],20,7),line(2,['a1a8'],20),line(2,['d2d4'],NaN),{...line(2,['d2d4'],10),bound:'upper' as const}];
    for (const alt of bad) {
      expect(collectReviewAlternatives(fen,result([primary,alt])).alternatives.map(a=>a.pvUci)).toEqual([['e2e4','e7e5']]);
    }
  });
  it('decodes persisted legal alternatives and rejects missing evaluation cache',()=>{
    const alternatives=collectReviewAlternatives(fen,result([line(1,['e2e4','e7e5'],25),line(2,['d2d4','d7d5'],17)])).alternatives;
    expect(decodeReviewAlternatives(fen,'e2e4',alternatives)).toEqual(alternatives);
    expect(decodeReviewAlternatives(fen,'e2e4',[alternatives[1]])).toEqual([]);
    const match={initialFen:fen,moves:[{uci:'e2e4'}]};
    const position={ply:1,side:'w',playedUci:'e2e4',bestUci:'e2e4',evalBeforeCp:25,evalAfterCp:25,classification:'best',depth:8,accuracy:100,accuracyInput:{best:{type:'cp',value:25},played:{type:'cp',value:25},depth:8},alternatives};
    const cache={classificationFormulaVersion:'ascendra-web-v5',accuracyFormulaVersion:'ascendra_accuracy_v4',whiteAccuracy:100,blackAccuracy:null};
    expect(reconstructCachedReview(match,{...cache,positions:[position]})?.[0].alternatives).toEqual(alternatives);
    expect(reconstructCachedReview(match,{...cache,positions:[{...position,evalAfterCp:null}]})).toBeNull();
  });
});
