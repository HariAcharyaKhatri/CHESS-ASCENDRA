import { describe, expect, it } from 'vitest';
import { createHomeConnectionMonitor } from '../services/homeConnectionMonitor';

describe('Home connection recovery', () => {
  it('ignores a stale failure after reconnect and accepts the fresh probe', async () => {
    let online = true;
    let rejectOld!: (reason: Error) => void;
    let resolveNew!: (value: {status: string}) => void;
    let calls = 0;
    const states: boolean[] = [];
    const monitor = createHomeConnectionMonitor(() => ++calls === 1
      ? new Promise((_, reject) => { rejectOld = reject; })
      : new Promise(resolve => { resolveNew = resolve; }), () => online, v => states.push(v));
    const old = monitor.check();
    online = false; monitor.offline(); online = true;
    const fresh = monitor.check();
    resolveNew({ status: 'ok' }); await fresh;
    rejectOld(new Error('offline')); await old;
    expect(states).toEqual([false, true]);
    monitor.dispose();
  });
  it('does not publish after disposal', async () => {
    let resolve!: (v: {status: string}) => void;
    const states: boolean[] = [];
    const monitor = createHomeConnectionMonitor(() => new Promise(r => { resolve = r; }), () => true, v => states.push(v));
    const pending = monitor.check(); monitor.dispose(); resolve({status:'ok'}); await pending;
    expect(states).toEqual([]);
  });
});
