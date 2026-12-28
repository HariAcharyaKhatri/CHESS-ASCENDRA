import { afterEach, describe, expect, it, vi } from 'vitest';
import { loadFullEngineAsset, StockfishWorkerClient } from './stockfishWorker';
import { Chess } from 'chess.js';

afterEach(()=>{vi.unstubAllGlobals();vi.useRealTimers();});
describe('engine startup', () => {
  it('coalesces duplicate full asset downloads', async()=>{
    const fetch = vi.fn().mockResolvedValue(new Response('engine'));
    vi.stubGlobal('fetch',fetch);
    const [a,b]=await Promise.all([loadFullEngineAsset('https://example.invalid/engine.js'),loadFullEngineAsset('https://example.invalid/engine.js')]);
    expect(fetch).toHaveBeenCalledTimes(1);
    expect(a).toBe(b);
  });
  it('terminates a silent search and retries startup after initialization failure', async()=>{
    vi.useFakeTimers();
    class MockWorker {
      static workers:MockWorker[]=[];
      onmessage?: (e:{data:string})=>void;
      onerror?: (e:Error)=>void;
      terminated=false;
      constructor(){MockWorker.workers.push(this);}
      postMessage(msg:string){
        if(MockWorker.workers.length>1 && msg==='uci') queueMicrotask(()=>this.onmessage?.({data:'uciok'}));
        if(msg==='isready') queueMicrotask(()=>this.onmessage?.({data:'readyok'}));
      }
      terminate(){this.terminated=true;}
    }
    vi.stubGlobal('Worker',MockWorker);
    const sf=new StockfishWorkerClient();
    const first=sf.init().catch(e=>e.message);
    await vi.advanceTimersByTimeAsync(18000);
    expect(await first).toContain('timed out');
    expect(MockWorker.workers[0].terminated).toBe(true);
    await sf.init();
    const search=sf.analyze({fen:new Chess().fen(),movetimeMs:1000}).catch(e=>e.message);
    await vi.advanceTimersByTimeAsync(15000);
    expect(await search).toContain('search timed out');
    expect(MockWorker.workers[1].terminated).toBe(true);
    sf.dispose();
  });
  it('waits for stopped search bestmove before starting replacement', async()=>{
    class MockWorker {
      static latest: MockWorker;
      onmessage?: (e:{data:string})=>void;
      onerror?: (e:Error)=>void;
      sent:string[]=[];
      constructor(){MockWorker.latest=this;}
      postMessage(msg:string){this.sent.push(msg); if(msg==='uci') queueMicrotask(()=>this.emit('uciok')); if(msg==='isready') queueMicrotask(()=>this.emit('readyok'));}
      emit(data:string){this.onmessage?.({data});}
      terminate(){}
    }
    vi.stubGlobal('Worker',MockWorker);
    const sf = new StockfishWorkerClient();
    await sf.init();
    const fen = new Chess().fen();
    const first = sf.analyze({fen,depth:8}).catch(e=>e.message);
    await vi.waitFor(()=>expect(MockWorker.latest.sent.filter(m=>m.startsWith('go '))).toHaveLength(1));
    const second = sf.analyze({fen,depth:10});
    await vi.waitFor(()=>expect(MockWorker.latest.sent).toContain('stop'));
    expect(MockWorker.latest.sent.filter(m=>m.startsWith('go '))).toHaveLength(1);
    MockWorker.latest.emit('bestmove e2e4');
    await vi.waitFor(()=>expect(MockWorker.latest.sent.filter(m=>m.startsWith('go '))).toHaveLength(2));
    MockWorker.latest.emit('info depth 10 score cp 12 pv d2d4');
    MockWorker.latest.emit('bestmove d2d4');
    expect(await first).toBe('CANCELLED');
    expect((await second).bestMove).toBe('d2d4');
    sf.dispose();
  });
});
