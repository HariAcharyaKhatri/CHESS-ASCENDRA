// Ignore results from a previous connection or a disposed Home screen.
export function createHomeConnectionMonitor(
  probe: () => Promise<{ status: string }>,
  isOnline: () => boolean,
  publish: (available: boolean) => void,
) {
  let live = true;
  let generation = 0;
  let pending = false;
  async function check() {
    if (!live) return;
    if (!isOnline()) { publish(false); return; }
    if (pending) return;
    const request = ++generation;
    pending = true;
    try {
      const result = await probe();
      if (live && request === generation && isOnline()) publish(result.status === 'ok');
    } catch {
      if (live && request === generation) publish(false);
    } finally {
      if (request === generation) pending = false;
    }
  }
  function offline() {
    ++generation;
    pending = false;
    if (live) publish(false);
  }
  function dispose() { live = false; ++generation; }
  return { check, offline, dispose };
}
