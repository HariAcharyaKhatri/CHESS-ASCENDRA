import { AsyncLocalStorage } from 'node:async_hooks';
import type { RequestListener, Server } from 'node:http';

const httpContext = new AsyncLocalStorage<ShutdownDrain>();

/** Tracks work beyond response lifetime, e.g. an aborted browser request. */
export class ShutdownDrain {
  private tasks = new Set<Promise<unknown>>();
  private stopping = false;

  get draining() { return this.stopping; }
  begin() { this.stopping = true; }

  track<T>(task: Promise<T>): Promise<T> {
    this.tasks.add(task);
    const release = () => { this.tasks.delete(task); };
    void task.then(release, release);
    return task;
  }

  async wait(): Promise<void> {
    while (this.tasks.size) await Promise.allSettled([...this.tasks]);
  }

  http(listener: RequestListener): RequestListener {
    return (req, res) => {
      if (this.draining) {
        res.writeHead(503, {'Content-Type':'application/json', Connection:'close', 'Retry-After':'3'});
        res.end(JSON.stringify({error:'Server restarting. Please reconnect.', code:'SERVER_RESTARTING'}));
        return;
      }
      // Existing HTTP connections can continue; async handlers are separately
      // tracked so a client disconnect does not release their mutation work.
      this.track(new Promise<void>(resolve => {
        res.once('finish', resolve);
        res.once('close', resolve);
      }));
      httpContext.run(this, () => listener(req, res));
    };
  }
}

export function trackRequestWork<T>(task: Promise<T>): Promise<T> {
  return httpContext.getStore()?.track(task) ?? task;
}
export function isRequestDraining(): boolean {
  return httpContext.getStore()?.draining ?? false;
}

/** Await HTTP connection closure after Socket.IO transports are shut down. */
export function closeHttp(server: Server): Promise<void> {
  return new Promise<void>((resolve, reject) => {
    server.close(err => {
      if (err && (err as NodeJS.ErrnoException).code !== 'ERR_SERVER_NOT_RUNNING') reject(err);
      else resolve();
    });
    server.closeIdleConnections();
  });
}

/** A failed drain must not proceed to a supposedly final database close. */
export async function withinShutdownDeadline<T>(work: Promise<T>, timeoutMs: number): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([work, new Promise<never>((_, reject) => {
      timer = setTimeout(() => reject(new Error('Shutdown deadline exceeded; drain or flush did not complete')), timeoutMs);
    })]);
  } finally { if (timer) clearTimeout(timer); }
}
