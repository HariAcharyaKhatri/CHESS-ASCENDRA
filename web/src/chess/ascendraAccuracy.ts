// Ascendra's own versioned, root-comparable accuracy. Do not label this as a
// proprietary Chess.com or exact Lichess accuracy calculation.
export const ASCENDRA_ACCURACY_VERSION = 'ascendra_accuracy_v4';

export interface RootScore { type: 'cp' | 'mate'; value: number }
export interface AccuracyInput {
  /** Both scores are from the mover's perspective, from the same root/depth. */
  best: RootScore;
  played: RootScore;
  depth: number;
}
const clamp = (n:number,min:number,max:number) => Math.max(min,Math.min(max,n));
const round1 = (n:number) => Math.round(n*10)/10;
export function validRootScore(score: unknown): score is RootScore {
  const s=score as RootScore;
  return !!s && (s.type==='cp'||s.type==='mate') && Number.isInteger(s.value) &&
    Math.abs(s.value) <= (s.type==='cp'?30000:200) && (s.type!=='mate'||s.value!==0);
}
export function validAccuracyInput(input: unknown): input is AccuracyInput {
  const i=input as AccuracyInput;
  return !!i && validRootScore(i.best) && validRootScore(i.played) &&
    Number.isInteger(i.depth) && i.depth>=5 && i.depth<=80;
}
export function moverWinProbability(score:RootScore):number {
  if(!validRootScore(score)) throw new Error('Missing or invalid exact engine score');
  if(score.type==='mate') return score.value>0?100:0;
  return 50+50*(2/(1+Math.exp(-0.00368208*clamp(score.value,-2000,2000)))-1);
}
export function scoreInMoverPerspective(score:RootScore,side:'w'|'b'):RootScore {
  return {type:score.type,value:side==='w'?score.value:-score.value};
}
export function ascendraMoveAccuracy(input:AccuracyInput):number {
  if(!validAccuracyInput(input)) throw new Error('Missing comparable root evaluations');
  const loss=Math.max(0,moverWinProbability(input.best)-moverWinProbability(input.played));
  return round1(clamp(103.1668*Math.exp(-0.04354*loss)-3.1669,0,100));
}
export function ascendraAggregate(values:readonly number[]):number|null {
  if(!values.length) return null;
  if(values.some(v=>!Number.isFinite(v)||v<0||v>100)) throw new Error('Missing or invalid move accuracy');
  const mean=values.reduce((a,b)=>a+b,0)/values.length;
  const harmonic=values.length/values.reduce((sum,v)=>sum+1/Math.max(1,v),0);
  return round1((mean+harmonic)/2);
}

export function accuracyCentipawns(score:RootScore):number {
  if(!validRootScore(score))throw new Error('Missing or invalid exact engine score');
  return score.type==='mate'?(score.value>0?2500:-2500):clamp(score.value,-2000,2000);
}
export function displayRootCp(score:RootScore):number {
  return score.type==='mate'?(score.value>0?1000:-1000):clamp(score.value,-30000,30000);
}
export function estimateRootWdl(score:RootScore) {
  if(score.type==='mate')return {white:score.value>0?100:0,draw:0,black:score.value<0?100:0};
  const cp=displayRootCp(score),wp=moverWinProbability(score);
  const draw=round1(clamp(38*Math.exp(-0.0000045*cp*cp),0,Math.min(60,Math.min(wp,100-wp)*1.4)));
  const white=round1(clamp(wp-draw/2,0,100));
  return {white,draw,black:round1(clamp(100-white-draw,0,100))};
}
