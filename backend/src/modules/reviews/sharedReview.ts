import { spawn, type ChildProcessWithoutNullStreams } from 'node:child_process';
import { createRequire } from 'node:module';
import { setPriority } from 'node:os';
import { dirname, join } from 'node:path';
import { createInterface } from 'node:readline';
import { Chess, type Move } from 'chess.js';
import type { MatchRecord } from '../../store/types.js';
import { ACCURACY_V4, type AccuracyScore, type AccuracyInput, scoreWinProbability, scoreCentipawns, moveAccuracyV4, aggregateAccuracyV4, accuracyEvidenceValid, roundAccuracy } from './accuracyV4.js';
import { computeCanonicalPgnHash, type AnalysisLevel, type StoredGameReviewRecord } from './reviewService.js';

export const SHARED_ENGINE = 'stockfish-18-lite-single';
export const SHARED_ACCURACY = ACCURACY_V4;
export const SHARED_CLASSIFICATION = 'ascendra-shared-v2';
export const SHARED_WDL = 'stockfish_wdl_or_logistic_v1';
export const SHARED_ENV = 'server_stockfish_v1';
export const MAX_SHARED_PLIES = 240;
type RecordInput = Omit<StoredGameReviewRecord,'id'|'matchId'|'submittedByUserId'|'createdAt'|'completedAt'>;
type Position = RecordInput['positions'][number];
type Line = { depth:number; cp:number; mate:number|null; pv:string[]; nodes:number; timeMs:number };
type Search = { best:Line; other:Line|null; played:Line; nodes:number; timeMs:number };
type Iterations = { lines:Map<string,Line>; nodes:number; timeMs:number };

export function normalNodeBudget(plies:number):number {
  return plies <= 40 ? 40000 : plies <= 100 ? 30000 : 24000;
}
function nodesFor(level:AnalysisLevel,plies:number) {return level==='full'?200000:normalNodeBudget(plies);}
const targetDepthFor=(level:AnalysisLevel)=>level==='full'?16:12;
const clamp=(n:number,lo:number,hi:number)=>Math.max(lo,Math.min(hi,n));
const score=(line:Line):AccuracyScore=>line.mate===null?{type:'cp',value:line.cp}:{type:'mate',value:line.mate};
function whiteCp(line:Line,side:'w'|'b') { return (side==='w'?1:-1)*(line.mate===null?clamp(line.cp,-30000,30000):line.mate>0?1000:-1000); }
function wdl(line:Line, side:'w'|'b',terminal:AccuracyScore|null){
  if(terminal?.type==='cp'&&terminal.value===0)return {white:0,draw:100,black:0};
  if(line.mate!==null){
    const whiteWins=(line.mate>0)===(side==='w');
    return {white:whiteWins?100:0,draw:0,black:whiteWins?0:100};
  }
  // Documented logistic estimate (not Stockfish NNUE's empirical WDL).
  const whiteScore=whiteCp(line,side),whiteWin=scoreWinProbability({type:'cp',value:whiteScore});
  const draw=roundAccuracy(clamp(38*Math.exp(-0.0000045*whiteScore*whiteScore),0,Math.min(60,Math.min(whiteWin,100-whiteWin)*1.4)));
  const white=roundAccuracy(clamp(whiteWin-draw/2,0,100));
  return {white,draw,black:roundAccuracy(clamp(100-white-draw,0,100))};
}
const pieceValues={p:100,n:320,b:335,r:500,q:900,k:0};
function netMaterial(chess:Chess,side:'w'|'b'):number {
  return chess.board().flat().reduce((n,p)=>n+(p?(p.color===side?1:-1)*pieceValues[p.type]:0),0);
}
function sacrifice(before:Chess,after:Chess,side:'w'|'b'):boolean {
  const initial=netMaterial(before,side);
  let worst=netMaterial(after,side);
  for(const reply of after.moves({verbose:true})) if(reply.captured){
    const pos=new Chess(after.fen());pos.move(reply);
    worst=Math.min(worst,netMaterial(pos,side));
  }
  return initial-worst>=200;
}
function chooseLabel(move:Move, search:Search, legal:number, sac:boolean, book:boolean):string {
  const a=scoreWinProbability(score(search.best)),b=scoreWinProbability(score(search.played));
  const cpl=Math.max(0,scoreCentipawns(score(search.best))-scoreCentipawns(score(search.played)));
  const loss=Math.max(0,a-b);
  const best=search.best.pv[0]===move.lan;
  if(legal===1)return 'forced';
  const gap=search.other ? Math.max(0,a-scoreWinProbability(score(search.other))) : 0;
  if(sac && (best||cpl<=10)&&a<92&&b>=60&&gap>=8&&search.best.depth>=10)return 'brilliant';
  if((best||cpl<=8)&&legal>=3&&(gap>=12&&loss<=2))return 'great';
  if(book&&cpl<=25&&loss<=4)return 'book';
  if(best||cpl<=10)return 'best';
  if((search.best.mate!==null&&search.best.mate>0&&!(search.played.mate!==null&&search.played.mate>0)) || a>=75&&b<=55&&(loss>=20||cpl>=180))return 'missed_win';
  if(loss>=25||cpl>=250&&b<=65)return 'blunder';
  if(loss>=12||cpl>=130&&b<=75)return 'mistake';
  if(loss>=6||cpl>=60)return 'inaccuracy';
  return cpl<=25||loss<=2.5?'excellent':'good';
}
const OPENINGS: Array<[string,string,string]> = [
  ['e2e4 e7e5 g1f3 b8c6 f1b5','Ruy Lopez (Spanish Opening)','C60'],
  ['e2e4 e7e5 g1f3 b8c6 f1c4','Italian Game','C50'],
  ['d2d4 d7d5 c2c4','Queen’s Gambit','D06'],
  ['d2d4 g8f6 c2c4','Indian Defense','A50'],
  ['e2e4 c7c5','Sicilian Defense','B20'],['e2e4 e7e6','French Defense','C00'],
  ['e2e4 c7c6','Caro-Kann Defense','B10'],['e2e4 e7e5','Open Game','C20'],
  ['d2d4','Queen’s Pawn Game','D00'],['e2e4','King’s Pawn Game','B00'],
  ['c2c4','English Opening','A10'],['g1f3','Reti Opening','A04'],
];
function openingInfo(initialFen:string,ucis:string[]) {
  if(initialFen!==new Chess().fen())return null;
  return OPENINGS.find(([prefix])=>ucis.slice(0,prefix.split(' ').length).join(' ')===prefix)??null;
}
function vettedPv(fen:string,pv:string[]) {
  const chess=new Chess(fen), ucis:string[]=[], sans:string[]=[];
  for(const uci of pv.slice(0,16)){
    try{const m=chess.move({from:uci.slice(0,2),to:uci.slice(2,4),promotion:uci[4]});ucis.push(m.lan);sans.push(m.san);}
    catch{break;}
  }
  return {ucis,sans};
}
function automaticTerminal(chess:Chess,repetitions:number):boolean {
  return chess.isCheckmate()||chess.isStalemate()||chess.isInsufficientMaterial()||
    repetitions>=5||Number(chess.fen().split(' ')[4])>=150;
}
function terminalPlayedScore(chess:Chess,repetitions:number,final:boolean,reason:string|null):AccuracyScore|null{
  if(chess.isCheckmate())return {type:'mate',value:1};
  if(chess.isStalemate()||chess.isInsufficientMaterial()||repetitions>=5||Number(chess.fen().split(' ')[4])>=150)
    return {type:'cp',value:0};
  if(final&&((reason==='threefold_repetition'&&repetitions>=3)||
    (reason==='fifty_move_rule'&&Number(chess.fen().split(' ')[4])>=100)))return {type:'cp',value:0};
  return null;
}
const positionKey=(fen:string)=>fen.split(' ').slice(0,4).join(' ');

class UciEngine {
  private child:ChildProcessWithoutNullStreams;
  private reader:ReturnType<typeof createInterface>;
  private pending:((line:string)=>void)|null=null;
  private fail:((err:Error)=>void)|null=null;
  constructor(){
    const root=dirname(createRequire(import.meta.url).resolve('stockfish/package.json'));
    this.child=spawn(process.execPath,[join(root,'bin',SHARED_ENGINE+'.js')],{stdio:['pipe','pipe','pipe']});
    try { if(this.child.pid) setPriority(this.child.pid,10); } catch { /* supported platforms lower priority */ }
    this.child.stderr.resume();
    // A killed/failed engine must reject its own job, not emit an unhandled
    // pipe error that can terminate the main gameplay server.
    this.child.stdin.on('error',e=>this.fail?.(e));
    this.child.stdout.on('error',e=>this.fail?.(e));
    this.reader=createInterface({input:this.child.stdout});
    this.reader.on('line',line=>this.pending?.(line.trim()));
    this.child.on('error',e=>this.fail?.(e));
    this.child.on('exit',()=>this.fail?.(new Error('Stockfish exited')));
  }
  private command<T>(cmds:string[], parse:(line:string)=>T|undefined):Promise<T>{
    return new Promise((resolve,reject)=>{
      const timer=setTimeout(()=>finish(new Error('Stockfish timeout')),4000);
      const finish=(err:Error|null,result?:T)=>{clearTimeout(timer);this.pending=null;this.fail=null;err?reject(err):resolve(result!);};
      this.fail=e=>finish(e);
      this.pending=line=>{try{const r=parse(line);if(r!==undefined)finish(null,r);}catch(e){finish(e as Error);}};
      this.child.stdin.write(cmds.join('\n')+'\n',err=>{if(err)finish(err);});
    });
  }
  async init(){
    await this.command(['uci'],l=>l==='uciok'?true:undefined);
    await this.command(['setoption name Threads value 1','setoption name Hash value 16','setoption name MultiPV value 2','setoption name UCI_LimitStrength value false','isready'],l=>l==='readyok'?true:undefined);
  }
  async search(initialFen:string,history:string[],nodes:number,depth:number,root?:string):Promise<Iterations>{
    // Reset both independent root searches to avoid cached/previous game bias.
    await this.command(['ucinewgame','setoption name MultiPV value '+(root?1:2),'isready'],l=>l==='readyok'?true:undefined);
    const lines=new Map<string,Line>();
    let totalNodes=0,totalTime=0;
    return this.command(['position fen '+initialFen+(history.length?' moves '+history.join(' '):''),
      'go depth '+depth+' nodes '+nodes+(root?' searchmoves '+root:'')],line=>{
      const info=line.match(/^info depth (\d+) .*?multipv (\d+) score (cp|mate) (-?\d+)(.*?)\bpv (.+)$/);
      if(info){
        const d=+info[1], mate=info[3]==='mate'?+info[4]:null,cp=mate===null?+info[4]:mate>0?30000:-30000;
        const n=+(info[5].match(/\bnodes (\d+)/)?.[1]??0),t=+(info[5].match(/\btime (\d+)/)?.[1]??0);
        totalNodes=Math.max(totalNodes,n);totalTime=Math.max(totalTime,t);
        const pv=info[6].trim().split(/\s+/);
        if(!/\b(?:lowerbound|upperbound)\b/.test(info[5])&&mate!==0&&d>=5&&pv.length&&(!root||pv[0]===root)){
          lines.set(info[2]+':'+d,{depth:d,cp,mate,pv,nodes:n,timeMs:t});
        }
      }
      if(!line.startsWith('bestmove '))return undefined;
      if(![...lines.keys()].some(k=>k.startsWith('1:')))throw new Error('No usable exact engine evaluation');
      return {lines,nodes:totalNodes,timeMs:totalTime};
    });
  }
  close(){this.reader.close();this.child.kill();}
}

function exactLine(iterations:Iterations,index:number,d:number,fen:string):Line|null{
  const l=iterations.lines.get(index+':'+d);
  if(!l)return null;
  const vetted=vettedPv(fen,l.pv);
  return vetted.ucis.length&&vetted.ucis[0]===l.pv[0]?{...l,pv:vetted.ucis}:null;
}
function selectPair(root:Iterations,restricted:Iterations|null,fen:string,uci:string,terminal:AccuracyScore|null):Search|null{
  const depths=[...root.lines.keys()].filter(k=>k.startsWith('1:')).map(k=>Number(k.split(':')[1])).sort((a,b)=>b-a);
  for(const d of depths){
    const best=exactLine(root,1,d,fen);
    if(!best)continue;
    let other=exactLine(root,2,d,fen);
    if(other?.pv[0]===best.pv[0])other=null;
    const reused=best.pv[0]===uci?best:other?.pv[0]===uci?other:null;
    const played=terminal?{depth:d,cp:terminal.type==='cp'?terminal.value:terminal.value>0?30000:-30000,
      mate:terminal.type==='mate'?terminal.value:null,pv:[uci],nodes:0,timeMs:0}:
      reused??(restricted?exactLine(restricted,1,d,fen):null);
    if(!played||played.pv[0]!==uci)continue;
    return {best:terminal&&best.pv[0]===uci?played:best,other,played,nodes:root.nodes+(restricted?.nodes??0),timeMs:root.timeMs+(restricted?.timeMs??0)};
  }
  return null;
}

export function sharedCacheMatches(review:StoredGameReviewRecord,match:MatchRecord,level:AnalysisLevel):boolean {
  const hash=computeCanonicalPgnHash(match.initialFen,match.moves.map(m=>m.uci));
  return review.matchId===match.id&&review.pgnHash===hash&&review.analysisLevel===level&&review.verificationStatus==='verified'&&
    review.provenance==='server_worker'&&review.submittedByUserId===null&&review.executionEnv===SHARED_ENV&&review.engineVersion===SHARED_ENGINE&&
    review.accuracyFormulaVersion===SHARED_ACCURACY&&review.classificationFormulaVersion===SHARED_CLASSIFICATION&&review.wdlModelVersion===SHARED_WDL&&
    review.completionStatus==='completed'&&review.positions.length===match.moves.length&&review.positions.every((p,i)=>p.ply===i+1&&p.playedUci===match.moves[i].uci)&&
    accuracyEvidenceValid(review.positions,review.whiteAccuracy,review.blackAccuracy);
}

/** Real independent analysis of the authoritative legal replay. No client scores used. */
export async function analyzeSharedReview(match:MatchRecord,level:AnalysisLevel,onProgress:(n:number)=>void=()=>{},canContinue:()=>boolean=()=>true):Promise<RecordInput>{
  if(match.status!=='completed'||match.outcome==='aborted'||match.moves.length<2||match.moves.length>MAX_SHARED_PLIES)throw new Error('Review not eligible');
  const ucis=match.moves.map(m=>m.uci);
  const hash=computeCanonicalPgnHash(match.initialFen,ucis);
  const chess=new Chess(match.initialFen), fens=[chess.fen()], played:Move[]=[], terminalScores:(AccuracyScore|null)[]=[];
  const repetitions=new Map<string,number>([[positionKey(chess.fen()),1]]);
  let previousRepetitions=1;
  for(let i=0;i<ucis.length;i++){
    if(automaticTerminal(chess,previousRepetitions))throw new Error('Moves after terminal position');
    const uci=ucis[i],move=chess.move({from:uci.slice(0,2),to:uci.slice(2,4),promotion:uci[4]});
    if(move.lan!==uci)throw new Error('Noncanonical move');
    played.push(move);fens.push(chess.fen());
    const key=positionKey(chess.fen());previousRepetitions=(repetitions.get(key)??0)+1;repetitions.set(key,previousRepetitions);
    terminalScores.push(terminalPlayedScore(chess,previousRepetitions,i===ucis.length-1,match.terminationReason??null));
  }
  const budget=nodesFor(level,ucis.length), target=targetDepthFor(level), engine=new UciEngine(), results:Search[]=[];
  const started=Date.now();
  const check=()=>{if(Date.now()-started>120000||!canContinue())throw new Error('Shared analysis interrupted');};
  try{
    await engine.init();
    for(let i=0;i<played.length;i++){
      check();
      const history=ucis.slice(0,i),root=await engine.search(match.initialFen,history,budget,target);
      // A terminal move has an exact chess result. Otherwise reuse a comparable
      // scored PV if it contains the played move at the highest completed depth,
      // or independently restrict the root to that move and find a shared depth.
      let paired=selectPair(root,null,fens[i],ucis[i],terminalScores[i]);
      const maxDepth=Math.max(...[...root.lines.keys()].filter(k=>k.startsWith('1:')).map(k=>Number(k.split(':')[1])));
      if(!paired||paired.best.depth<maxDepth){
        check();
        const restricted=await engine.search(match.initialFen,history,budget,Math.min(target,maxDepth),ucis[i]);
        paired=selectPair(root,restricted,fens[i],ucis[i],terminalScores[i]);
      }
      if(!paired)throw new Error('No comparable exact scored best and played root');
      results.push(paired);onProgress(i+1);
    }
  } finally {engine.close();}
  const opening=openingInfo(match.initialFen,ucis);
  const positions:Position[]=played.map((m,i)=>{
    const before=results[i],side=m.color;
    const root=new Chess(fens[i]),next=new Chess(fens[i+1]);
    const legal=root.moves().length, sac=sacrifice(root,next,side);
    const label=chooseLabel(m,before,legal,sac,opening!==null&&i<opening[0].split(' ').length);
    const accuracyInput:AccuracyInput={best:score(before.best),played:score(before.played),depth:before.best.depth};
    const accuracy=moveAccuracyV4(accuracyInput);
    const alternatives=[before.best,before.other].filter((v):v is Line=>v!==null).map(l=>{
      const pv=vettedPv(fens[i],l.pv);
      return {uci:pv.ucis[0],san:pv.sans[0],pvUci:pv.ucis,evalWhiteCp:whiteCp(l,side),depth:l.depth,mateInWhite:l.mate===null?null:(side==='w'?1:-1)*l.mate};
    }).filter(a=>a.uci);
    return {ply:i+1,moveNumber:+fens[i].split(' ')[5],side,playedUci:m.lan,playedSan:m.san,
      bestUci:alternatives[0]?.uci??null,bestSan:alternatives[0]?.san??null,depth:before.best.depth,nodes:before.nodes,timeMs:before.timeMs,
      evalBeforeCp:whiteCp(before.best,side),evalAfterCp:whiteCp(before.played,side),
      mateScore:before.played.mate===null?null:(side==='w'?1:-1)*before.played.mate,pvSan:vettedPv(fens[i],before.played.pv).sans.slice(0,12),
      alternatives,wdl:wdl(before.played,side,terminalScores[i]),classification:label,accuracy,accuracyInput,isCritical:['brilliant','great','missed_win','blunder'].includes(label)};
  });
  const aggregate=(side:'w'|'b')=>aggregateAccuracyV4(positions.filter(p=>p.side===side).map(p=>p.accuracy!));
  const depths=positions.map(p=>p.depth??0).sort((a,b)=>a-b);
  return {pgnHash:hash,analysisLevel:level,engineName:'Stockfish 18 Lite',engineVersion:SHARED_ENGINE,nnueNetworkId:'nn-9067e33176e8.nnue',
    requestedTargetDepth:target,actualMinDepth:depths[0],actualMaxDepth:depths.at(-1)!,actualAvgDepth:roundAccuracy(depths.reduce((a,b)=>a+b,0)/depths.length),
    actualMedianDepth:depths[Math.floor(depths.length/2)],totalNodes:results.reduce((n,r)=>n+r.nodes,0),totalDurationMs:Date.now()-started,threads:1,hashMb:16,multipv:2,
    accuracyFormulaVersion:SHARED_ACCURACY,classificationFormulaVersion:SHARED_CLASSIFICATION,wdlModelVersion:SHARED_WDL,executionEnv:SHARED_ENV,
    provenance:'server_worker',verificationStatus:'verified',completionStatus:'completed',whiteAccuracy:aggregate('w'),blackAccuracy:aggregate('b'),
    whitePerformanceEstimate:null,blackPerformanceEstimate:null,openingName:opening?.[1]??null,ecoCode:opening?.[2]??null,summaryCounts:positions.reduce<Record<string,number>>((a,p)=>{a[p.classification]=(a[p.classification]??0)+1;return a;},{}),positions};
}
