import { z } from 'zod';

export const ACCURACY_V4 = 'ascendra_accuracy_v4';
export const accuracyScoreSchema=z.object({
  type:z.enum(['cp','mate']),value:z.number().int().min(-30000).max(30000),
}).strict().refine(s=>s.type!=='mate'||(s.value!==0&&Math.abs(s.value)<=200),'Mate score must have nonzero signed distance');
export const accuracyInputSchema=z.object({
  best:accuracyScoreSchema,played:accuracyScoreSchema,depth:z.number().int().min(5).max(80),
}).strict();
export type AccuracyScore=z.infer<typeof accuracyScoreSchema>;
export type AccuracyInput=z.infer<typeof accuracyInputSchema>;
const clamp=(v:number,min:number,max:number)=>Math.max(min,Math.min(max,v));
export const roundAccuracy=(v:number)=>Math.round(v*10)/10;

/** Ascendra v4 uses published Lichess win-probability / per-move curve, with
 * same-root same-depth comparisons and our explicitly different aggregate.
 * It is neither the proprietary Chess.com metric nor Lichess's game score. */
export function scoreWinProbability(score:AccuracyScore):number {
  if(score.type==='mate')return score.value>0?100:0;
  return 50+50*(2/(1+Math.exp(-0.00368208*clamp(score.value,-2000,2000)))-1);
}
export function scoreCentipawns(score:AccuracyScore):number{
  return score.type==='mate'?(score.value>0?2500:-2500):clamp(score.value,-2000,2000);
}
export function moveAccuracyV4(input:AccuracyInput):number{
  const loss=Math.max(0,scoreWinProbability(input.best)-scoreWinProbability(input.played));
  return roundAccuracy(clamp(103.1668*Math.exp(-0.04354*loss)-3.1669,0,100));
}
/** Arithmetic + harmonic mean of the exact persisted one-decimal move scores.
 * A 1% floor in the harmonic component avoids division by zero without erasing a blunder. */
export function aggregateAccuracyV4(scores:readonly number[]):number|null {
  if(!scores.length)return null;
  if(scores.some(s=>!Number.isFinite(s)||s<0||s>100))throw new Error('Invalid move accuracy');
  const arithmetic=scores.reduce((a,b)=>a+b,0)/scores.length;
  const harmonic=scores.length/scores.reduce((a,b)=>a+1/Math.max(1,b),0);
  return roundAccuracy((arithmetic+harmonic)/2);
}
export function accuracyEvidenceValid(rows:readonly {accuracy?:number|null;accuracyInput?:AccuracyInput;side:'w'|'b';depth?:number|null}[],
  white:number|null|undefined,black:number|null|undefined):boolean {
  if(!rows.length)return false;
  if(rows.some(r=>!r.accuracyInput||!accuracyInputSchema.safeParse(r.accuracyInput).success||
      r.depth!==r.accuracyInput.depth||r.accuracy!==moveAccuracyV4(r.accuracyInput)))return false;
  const expected=(side:'w'|'b')=>aggregateAccuracyV4(rows.filter(r=>r.side===side).map(r=>r.accuracy!));
  return (white??null)===expected('w')&&(black??null)===expected('b');
}
