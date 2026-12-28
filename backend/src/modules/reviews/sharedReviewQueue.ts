import { trackRequestWork, isRequestDraining } from '../../runtime/shutdownDrain.js';
import { readFileSync } from 'node:fs';
import { freemem } from 'node:os';
import type { AscendraStore } from '../../store/inMemoryStore.js';
import type { MatchRecord } from '../../store/types.js';
import type { AnalysisLevel, StoredGameReviewRecord } from './reviewService.js';
import { analyzeSharedReview, sharedCacheMatches, MAX_SHARED_PLIES } from './sharedReview.js';

type Job={match:MatchRecord;level:AnalysisLevel;owner:string;status:'queued'|'processing';done:number};
export type SharedReviewResult =
 | {status:'ready';review:StoredGameReviewRecord}
 | {status:'queued'|'processing';done:number;total:number}
 | {status:'unavailable';reason:string};

/** Render's 512 MiB plan needs reserve for gameplay + Node worker threads.
 * A real measured Lite child peaked near 150 MiB; require 200 MiB at launch. */
function memoryHeadroom():number {
  for(const [max,current] of [['/sys/fs/cgroup/memory.max','/sys/fs/cgroup/memory.current'],
    ['/sys/fs/cgroup/memory/memory.limit_in_bytes','/sys/fs/cgroup/memory/memory.usage_in_bytes']]){
    try {const limit=Number(readFileSync(max,'utf8')),used=Number(readFileSync(current,'utf8'));
      if(Number.isFinite(limit)&&limit>0&&limit<Number.MAX_SAFE_INTEGER&&Number.isFinite(used))return limit-used;
    }catch{/* platform has no readable cgroup */}
  }
  return Math.min(freemem(),process.env.NODE_ENV==='production'?512*1024*1024-process.memoryUsage.rss():Infinity);
}
/** Single bounded low-priority engine. No client-supplied positions/scores/worker IDs. */
export class SharedReviewQueue {
  private jobs=new Map<string,Job>();
  private failures=new Map<string,number>();
  private working=false;
  constructor(private store:AscendraStore,private persist?:()=>Promise<void>,
    private analyze=analyzeSharedReview, private enabled=true,
    private available=(launch:boolean)=>memoryHeadroom()>=(launch?200:48)*1024*1024,
    private botEngineBusy:()=>boolean=()=>false){}
  private canAnalyze(launch:boolean){
    if(isRequestDraining()||!this.available(launch)||this.botEngineBusy())return false;
    const recent=Date.now()-30000;
    for(const m of this.store.matches.values()){
      if((m.status!=='active'&&m.status!=='waiting_for_players')||m.verificationLevel!=='server_authoritative')continue;
      // Timed online AI always takes priority. Saved campaign sessions can
      // remain active for days, so only recent activity (or busy bot pool)
      // reserves capacity. The check repeats before every engine search.
      if(m.aiIdentityId || (m.botId && (m.lastMoveAtMs??Date.parse(m.createdAt))>=recent))return false;
    }
    return true;
  }
  request(match:MatchRecord,viewerId:string,level:AnalysisLevel):SharedReviewResult{
    if(match.whiteUserId!==viewerId&&match.blackUserId!==viewerId)
      return {status:'unavailable',reason:'Not a participant'};
    if(match.status!=='completed'||match.outcome==='aborted'||match.moves.length<2||match.moves.length>MAX_SHARED_PLIES)
      return {status:'unavailable',reason:'Game cannot be analyzed by the shared engine'};
    const key=match.id+':'+level;
    const job=this.jobs.get(key);
    if(job)return {status:job.status,done:job.done,total:match.moves.length}; // wait for persistence
    const saved=[...this.store.gameReviews.values()].find(r=>sharedCacheMatches(r,match,level));
    if(saved)return {status:'ready',review:saved};
    if(!this.enabled)return {status:'unavailable',reason:'Shared engine disabled'};
    const fail=this.failures.get(key);
    if(fail&&Date.now()-fail<120000)return {status:'unavailable',reason:'Shared engine temporarily unavailable'};
    if(!this.canAnalyze(true)||this.jobs.size>=3||[...this.jobs.values()].some(j=>j.owner===viewerId))return {status:'unavailable',reason:'Shared engine busy'};
    const created:Job={match,level,owner:viewerId,status:'queued',done:0};
    this.jobs.set(key,created);
    void trackRequestWork(this.drain());
    return {status:created.status,done:0,total:match.moves.length};
  }
  private async drain(){
    if(this.working)return;
    this.working=true;
    try{
      while(this.jobs.size){
        const [key,job]=this.jobs.entries().next().value!;
        job.status='processing';
        try {
          if(!this.canAnalyze(true))throw new Error('Gameplay priority');
          const record=await this.analyze(job.match,job.level,n=>{job.done=n;},()=>this.canAnalyze(false));
          if(isRequestDraining()||this.store.matches.get(job.match.id)!==job.match)throw new Error('Match removed during analysis');
          const saved=this.store.saveGameReview(job.match.id,null,record);
          try{await this.persist?.();}catch(err){
            if(saved.accepted&&saved.review){
              this.store.gameReviews.delete(saved.review.id);
              for(const user of [job.match.whiteUserId,job.match.blackUserId]){
                if(!user||this.store.getReviewsForMatch(job.match.id,user)[job.level])continue;
                for(const entry of this.store.analysisJobs.values()){
                  if(entry.matchId===job.match.id&&entry.analysisLevel===job.level&&entry.requestedByUserId===user){
                    entry.status='PENDING';entry.progressPct=0;entry.completedPositions=0;entry.lastCheckpoint=0;
                  }
                }
              }
            }
            throw err;
          }
        }catch{
          // Bounded retry memory; failed results never appear as verified rows.
          this.failures.set(key,Date.now());
          for(const [k,t] of this.failures)if(Date.now()-t>=120000)this.failures.delete(k);
          while(this.failures.size>128)this.failures.delete(this.failures.keys().next().value!);
        }finally{this.jobs.delete(key);}
      }
    }finally{this.working=false;}
  }
}
