import { performance } from 'node:perf_hooks';
import type { RequestHandler } from 'express';

export interface RuntimeMetricsSnapshot {
  apiLatencyMs:number|null;
  apiP95LatencyMs:number|null;
  apiSampleCount:number;
  websocketConnections:number|null;
}
export class RuntimeMetrics {
  private readonly capacity=512;
  private durations:number[]=[];
  private next=0;
  readonly observe:RequestHandler=(req,res,next)=>{
    if(req.path.startsWith('/api/v1/')) {
      const begin=performance.now();
      res.once('finish',()=>{
        const ms=performance.now()-begin;
        if(!Number.isFinite(ms)||ms<0)return;
        if(this.durations.length<this.capacity)this.durations.push(ms);
        else {this.durations[this.next]=ms;this.next=(this.next+1)%this.capacity;}
      });
    }
    next();
  };
  snapshot(websocketConnections:number|null=null):RuntimeMetricsSnapshot {
    const samples=this.durations;
    if(!samples.length)return {apiLatencyMs:null,apiP95LatencyMs:null,apiSampleCount:0,websocketConnections};
    const sorted=[...samples].sort((a,b)=>a-b);
    return {
      apiLatencyMs:Math.round(samples.reduce((sum,v)=>sum+v,0)/samples.length*100)/100,
      apiP95LatencyMs:Math.round(sorted[Math.ceil(sorted.length*.95)-1]*100)/100,
      apiSampleCount:samples.length,websocketConnections,
    };
  }
}
