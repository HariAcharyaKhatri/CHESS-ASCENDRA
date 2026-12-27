import { spawn, type ChildProcessWithoutNullStreams } from 'node:child_process';
import { createRequire } from 'node:module';
import { setPriority } from 'node:os';
import { dirname, join } from 'node:path';
import { createInterface } from 'node:readline';
import { Chess, type Move } from 'chess.js';
import type { MatchRecord } from '../../store/types.js';
import { computeCanonicalPgnHash, type AnalysisLevel, type StoredGameReviewRecord } from './reviewService.js';

export const SHARED_ENGINE = 'stockfish-18-lite-single';
export const SHARED_ACCURACY = 'chess-review-v3.2-standard';
export const SHARED_CLASSIFICATION = 'ascendra-shared-v1';
export const SHARED_WDL = 'stockfish_wdl_or_logistic_v1';
export const SHARED_ENV = 'server_stockfish_v1';
export const MAX_SHARED_PLIES = 240;
type RecordInput = Omit<StoredGameReviewRecord,'id'|'matchId'|'submittedByUserId'|'createdAt'|'completedAt'>;
type Position = RecordInput['positions'][number];
type Line = { depth:number; cp:number; mate:number|null; pv:string[]; nodes:number; timeMs:number };
type Search = { best:Line; other:Line|null };

export function normalNodeBudget(plies:number):number {
  return plies <= 40 ? 40000 : plies <= 100 ? 30000 : 24000;
}
function nodesFor(level:AnalysisLevel,plies:number) {return level==='full'?200000:normalNodeBudget(plies);}
const round1=(n:number)=>Math.round(n*10)/10;
const clamp=(n:number,lo:number,hi:number)=>Math.max(lo,Math.min(hi,n));
const win=(cp:number)=>50+50*(2/(1+Math.exp(-0.00368208*clamp(cp,-3000,3000)))-1);
const standardCp=(line:Line)=>line.mate===null?clamp(line.cp,-2000,2000):
  line.mate>0?Math.max(1000,2500-line.mate*50):Math.min(-1000,-2500-line.mate*50);
function whiteCp(line:Line,side:'w'|'b') { return (side==='w'?1:-1)*(line.mate===null?clamp(line.cp,-1000,1000):line.mate>0?1000:-1000); }
function moveAccuracy(before:number,after:number,isBest:boolean):number {
  const cpl=Math.max(0,before-after), a=win(before), b=win(after), delta=Math.max(0,a-b);
  if(isBest||cpl<=10||(delta<=0.65&&cpl<=12))return 100;
  const wp=103.1668*Math.exp(-0.04354*Math.max(0,delta-0.55))-3.1668;
  const cpa=a<20&&cpl>60?100*Math.exp(-0.0045*cpl):100;
  return clamp(round1(Math.min(wp,cpa)),0,100);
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
function chooseLabel(move:Move, before:Search, after:Line, legal:number, sac:boolean, book:boolean):string {
  const a=win(standardCp(before.best)),b=win(-standardCp(after));
  const cpl=Math.max(0,standardCp(before.best)+standardCp(after));
  const loss=Math.max(0,a-b);
  const best=before.best.pv[0]===move.lan;
  if(legal===1)return 'forced';
  const gap=before.other ? Math.max(0,a-win(standardCp(before.other))) : 0;
  if(sac && (best||cpl<=10)&&a<92&&b>=60&&gap>=8&&before.best.depth>=10&&after.depth>=10)return 'brilliant';
  if((best||cpl<=8)&&legal>=3&&((a<=38&&b>=50)||b-a>=12||gap>=12&&loss<=2))return 'great';
  if(book&&cpl<=25&&loss<=4)return 'book';
  if(best||cpl<=10)return 'best';
  if((before.best.mate!==null&&before.best.mate>0&&!(after.mate!==null&&after.mate<=0)) || a>=75&&b<=55&&(loss>=20||cpl>=180))return 'missed_win';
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
function terminal(chess:Chess):Search|null {
  if(!chess.isCheckmate()&&!chess.isStalemate()&&!chess.isInsufficientMaterial())return null;
  return {best:{depth:0,cp:chess.isCheckmate()?-30000:0,mate:chess.isCheckmate()?0:null,pv:[],nodes:0,timeMs:0},other:null};
}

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
  async search(initialFen:string,history:string[],nodes:number):Promise<Search>{
    const lines=new Map<string,Line>();
    return this.command(['position fen '+initialFen+(history.length?' moves '+history.join(' '):''),'go nodes '+nodes],line=>{
      const info=line.match(/^info depth (\d+) .*?multipv (\d+) score (cp|mate) (-?\d+)(.*?)\bpv (.+)$/);
      if(info&&!/\b(?:lowerbound|upperbound)\b/.test(info[5])){
        const depth=+info[1], mate=info[3]==='mate'?+info[4]:null;
        lines.set(info[2]+':'+depth,{depth,cp:mate===null?+info[4]:mate>=0?30000:-30000,mate,pv:info[6].split(' '),nodes:+(info[5].match(/\bnodes (\d+)/)?.[1]??0),timeMs:+(info[5].match(/\btime (\d+)/)?.[1]??0)});
      }
      if(!line.startsWith('bestmove '))return undefined;
      const bestmove=line.split(' ')[1];
      const candidates=[...lines].filter(([key,v])=>key.startsWith('1:')&&v.pv[0]===bestmove).map(([,v])=>v).sort((a,b)=>b.depth-a.depth);
      const best=candidates[0];
      if(!best||best.depth<5)throw new Error('No usable engine evaluation');
      return {best,other:lines.get('2:'+best.depth)??null};
    });
  }
  close(){this.reader.close();this.child.kill();}
}

export function sharedCacheMatches(review:StoredGameReviewRecord,match:MatchRecord,level:AnalysisLevel):boolean {
  const hash=computeCanonicalPgnHash(match.initialFen,match.moves.map(m=>m.uci));
  return review.matchId===match.id&&review.pgnHash===hash&&review.analysisLevel===level&&review.verificationStatus==='verified'&&
    review.provenance==='server_worker'&&review.executionEnv===SHARED_ENV&&review.engineVersion===SHARED_ENGINE&&
    review.accuracyFormulaVersion===SHARED_ACCURACY&&review.classificationFormulaVersion===SHARED_CLASSIFICATION&&review.wdlModelVersion===SHARED_WDL&&
    review.completionStatus==='completed'&&review.positions.length===match.moves.length&&review.positions.every((p,i)=>p.ply===i+1&&p.playedUci===match.moves[i].uci);
}

/** Real independent analysis of the authoritative legal replay. No client scores used. */
export async function analyzeSharedReview(match:MatchRecord,level:AnalysisLevel,onProgress:(n:number)=>void=()=>{},canContinue:()=>boolean=()=>true):Promise<RecordInput>{
  if(match.status!=='completed'||match.outcome==='aborted'||match.moves.length<2||match.moves.length>MAX_SHARED_PLIES)throw new Error('Review not eligible');
  const ucis=match.moves.map(m=>m.uci);
  const hash=computeCanonicalPgnHash(match.initialFen,ucis);
  const chess=new Chess(match.initialFen), fens=[chess.fen()], played:Move[]=[];
  for(const uci of ucis){
    if(terminal(chess))throw new Error('Moves after terminal position');
    const move=chess.move({from:uci.slice(0,2),to:uci.slice(2,4),promotion:uci[4]});
    if(move.lan!==uci)throw new Error('Noncanonical move');
    played.push(move);fens.push(chess.fen());
  }
  const budget=nodesFor(level,ucis.length), engine=new UciEngine(), results:Search[]=[];
  const started=Date.now();
  try{
    await engine.init();
    // One search per unique sequential position; next position's score reused as previous after-score.
    const replay=new Chess(match.initialFen);
    for(let i=0;i<fens.length;i++){
      if(Date.now()-started>120000||!canContinue())throw new Error('Shared analysis interrupted');
      const r=terminal(replay)??await engine.search(match.initialFen,ucis.slice(0,i),budget);
      if(r.best.pv.length&&!vettedPv(fens[i],r.best.pv).ucis.length)throw new Error('Illegal engine PV');
      results.push(r);onProgress(Math.min(i,ucis.length));
      if(i<ucis.length)replay.move(played[i]);
    }
  } finally {engine.close();}
  const opening=openingInfo(match.initialFen,ucis);
  const positions:Position[]=played.map((m,i)=>{
    const before=results[i],after=results[i+1].best,side=m.color;
    const root=new Chess(fens[i]),next=new Chess(fens[i+1]);
    const legal=root.moves().length, sac=sacrifice(root,next,side);
    const label=chooseLabel(m,before,after,legal,sac,opening!==null&&i<opening[0].split(' ').length);
    const b=standardCp(before.best),a=-standardCp(after);
    const accuracy=moveAccuracy(b,a,legal===1||m.lan===before.best.pv[0]||label==='brilliant'||label==='great'||label==='book');
    const alternatives=[before.best,before.other].filter((v):v is Line=>v!==null).map(l=>{
      const pv=vettedPv(fens[i],l.pv);
      return {uci:pv.ucis[0],san:pv.sans[0],pvUci:pv.ucis,evalWhiteCp:whiteCp(l,side),depth:l.depth,mateInWhite:l.mate===null?null:(side==='w'?1:-1)*l.mate};
    }).filter(a=>a.uci);
    return {ply:i+1,moveNumber:+fens[i].split(' ')[5],side,playedUci:m.lan,playedSan:m.san,
      bestUci:alternatives[0]?.uci??null,bestSan:alternatives[0]?.san??null,depth:Math.min(before.best.depth,after.depth||before.best.depth),
      evalBeforeCp:whiteCp(before.best,side),evalAfterCp:after.mate===0?(side==='w'?1000:-1000):whiteCp(after,side==='w'?'b':'w'),
      mateScore:after.mate===null?null:(side==='w'?-1:1)*after.mate,pvSan:[m.san,...vettedPv(fens[i+1],after.pv).sans].slice(0,12),
      alternatives,classification:label,accuracy,isCritical:['brilliant','great','missed_win','blunder'].includes(label)};
  });
  const aggregate=(side:'w'|'b')=>{const rows=positions.filter(p=>p.side===side);return rows.length?round1(rows.reduce((n,p)=>n+(p.accuracy??0),0)/rows.length):null;};
  const depths=positions.map(p=>p.depth??0).sort((a,b)=>a-b);
  return {pgnHash:hash,analysisLevel:level,engineName:'Stockfish 18 Lite',engineVersion:SHARED_ENGINE,nnueNetworkId:'nn-9067e33176e8.nnue',
    requestedTargetDepth:null,actualMinDepth:depths[0],actualMaxDepth:depths.at(-1)!,actualAvgDepth:round1(depths.reduce((a,b)=>a+b,0)/depths.length),
    actualMedianDepth:depths[Math.floor(depths.length/2)],totalNodes:results.reduce((n,r)=>n+r.best.nodes,0),totalDurationMs:Date.now()-started,threads:1,hashMb:16,multipv:2,
    accuracyFormulaVersion:SHARED_ACCURACY,classificationFormulaVersion:SHARED_CLASSIFICATION,wdlModelVersion:SHARED_WDL,executionEnv:SHARED_ENV,
    provenance:'server_worker',verificationStatus:'verified',completionStatus:'completed',whiteAccuracy:aggregate('w'),blackAccuracy:aggregate('b'),
    whitePerformanceEstimate:null,blackPerformanceEstimate:null,openingName:opening?.[1]??null,ecoCode:opening?.[2]??null,summaryCounts:positions.reduce<Record<string,number>>((a,p)=>{a[p.classification]=(a[p.classification]??0)+1;return a;},{}),positions};
}
