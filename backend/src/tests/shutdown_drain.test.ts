import http from 'node:http';
import { once } from 'node:events';
import { describe, expect, it } from 'vitest';
import { ShutdownDrain, closeHttp, trackRequestWork, withinShutdownDeadline } from '../runtime/shutdownDrain.js';

const deferred = () => {
  let resolve!: () => void;
  const promise = new Promise<void>(r => { resolve = r; });
  return { promise, resolve };
};

describe('graceful server shutdown', () => {
  it('drains the admitted HTTP mutation before final storage close and rejects new requests', async () => {
    const drain = new ShutdownDrain();
    const started = deferred(), resume = deferred();
    const writes: string[] = [];
    const server = http.createServer(drain.http((_req,res) => {
      void trackRequestWork((async () => {
        started.resolve();
        await resume.promise;
        writes.push('friend');
        res.setHeader('Connection','close');
        res.end('ok');
      })());
    }));
    try {
      server.listen(0,'127.0.0.1');
      await once(server,'listening');
      const address = server.address();
      if (!address || typeof address === 'string') throw new Error('Missing address');
      const url = 'http://127.0.0.1:'+address.port;
      const pending = fetch(url,{method:'POST'});
      await started.promise;
      drain.begin();
      const rejection = await fetch(url,{method:'POST'});
      expect(rejection.status).toBe(503);
      expect(await rejection.json()).toMatchObject({code:'SERVER_RESTARTING'});
      const final = closeHttp(server).then(()=>drain.wait()).then(()=>[...writes]);
      expect(writes).toEqual([]);
      resume.resolve();
      expect(await (await pending).text()).toBe('ok');
      expect(await final).toEqual(['friend']);
    } finally { resume.resolve(); server.closeAllConnections(); server.close(); }
  });

  it('keeps async mutation tracked after the client aborts its request', async () => {
    const drain = new ShutdownDrain(), started=deferred(), resume=deferred();
    const server = http.createServer(drain.http((_req,res) => {
      void trackRequestWork((async () => {
        started.resolve();
        await resume.promise;
        res.end('ok');
      })());
    }));
    try {
      server.listen(0,'127.0.0.1');
      await once(server,'listening');
      const address=server.address();
      if (!address || typeof address==='string') throw new Error('Missing address');
      const req=http.request({host:'127.0.0.1',port:address.port,method:'POST'});
      req.on('error',()=>undefined);
      req.end();
      await started.promise;
      req.destroy();
      drain.begin();
      const httpClosed=closeHttp(server);
      await httpClosed;
      let completed=false;
      const final=drain.wait().then(()=>{completed=true;});
      await new Promise(resolve=>setImmediate(resolve));
      expect(completed).toBe(false);
      resume.resolve();
      await final;
      expect(completed).toBe(true);
    } finally { resume.resolve(); server.closeAllConnections(); server.close(); }
  });

  it('reports a deadline failure instead of claiming a successful drain', async () => {
    const work=deferred();
    await expect(withinShutdownDeadline(work.promise,5)).rejects.toThrow('Shutdown deadline exceeded');
    work.resolve();
  });
});
