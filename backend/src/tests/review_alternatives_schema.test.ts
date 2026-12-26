import {describe, expect, it} from 'vitest';
import {compactPositionSchema, pickPreferredReview, type StoredGameReviewRecord} from '../modules/reviews/reviewService.js';
const p = {ply:1,moveNumber:1,side:'w',playedUci:'e2e4',playedSan:'e4',evalBeforeCp:25,evalAfterCp:20,classification:'best'};
const a = {uci:'e2e4',san:'e4',evalWhiteCp:25,pvUci:['e2e4','e7e5'],depth:8,mateInWhite:null};
const b = {uci:'d2d4',san:'d4',evalWhiteCp:17,pvUci:['d2d4','d7d5'],depth:8};
describe('compact review alternatives',()=>{
 it('retains Android and web alternatives, including nullable metadata and old records',()=>{
  expect(compactPositionSchema.parse({...p,alternatives:[a,b]}).alternatives).toEqual([a,b]);
  expect(compactPositionSchema.parse(p).alternatives).toBeUndefined();
 });
 it('rejects invalid UCI, duplicated roots, inconsistent first PV and unbounded alternatives',()=>{
  for (const alternatives of [[{...a,uci:'e2e9'}],[a,a],[{...a,pvUci:['d2d4']}],[a,b,{...a,uci:'c2c4',pvUci:['c2c4']},{...b,uci:'g1f3',pvUci:['g1f3']}]]) {
   expect(compactPositionSchema.safeParse({...p,alternatives}).success).toBe(false);
  }
 });
 it('selects newer equal-depth review, then richer same-time data, while preserving trust/full/depth',()=>{
  const make=(id:string, overrides:Partial<StoredGameReviewRecord>={})=>({id,completionStatus:'completed',verificationStatus:'unverified',analysisLevel:'normal',actualAvgDepth:8,createdAt:'2026-01-01T00:00:00Z',completedAt:'2026-01-01T00:00:00Z',positions:[compactPositionSchema.parse(p)],...overrides}) as StoredGameReviewRecord;
  const old=make('old'), newer=make('new',{completedAt:'2026-01-02T00:00:00Z'});
  const rich=make('rich',{positions:[compactPositionSchema.parse({...p,alternatives:[a,b]})]});
  expect(pickPreferredReview([old,newer])?.id).toBe('new');
  expect(pickPreferredReview([rich,old])?.id).toBe('rich');
  expect(pickPreferredReview([old,make('last')])?.id).toBe('last');
  expect(pickPreferredReview([newer,make('deep',{actualAvgDepth:15})])?.id).toBe('deep');
  expect(pickPreferredReview([newer,make('full',{analysisLevel:'full'})])?.id).toBe('full');
  expect(pickPreferredReview([newer,make('verified',{verificationStatus:'verified'})])?.id).toBe('verified');
 });
});
