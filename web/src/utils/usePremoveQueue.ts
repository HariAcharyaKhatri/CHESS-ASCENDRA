import { useCallback, useRef, useState } from 'react';
import { enqueuePremove, type Premove } from '../chess/premove';
import type { Color } from 'chess.js';

/** A ref and displayed state updated atomically prevents duplicate consumes. */
export function usePremoveQueue() {
  const queueRef = useRef<Premove[]>([]);
  const [queue, setQueue] = useState<Premove[]>([]);
  const replace = useCallback((next: Premove[]) => { queueRef.current = next; setQueue(next); }, []);
  const clear = useCallback(() => { if (queueRef.current.length) replace([]); }, [replace]);
  const enqueue = useCallback((fen: string, move: Premove, color: Color, limit: 1 | 5) => {
    replace(enqueuePremove(fen, queueRef.current, move, color, limit));
  }, [replace]);
  const consume = useCallback(() => {
    const next = queueRef.current[0];
    if (next) replace(queueRef.current.slice(1));
    return next;
  }, [replace]);
  return { queue, queueRef, clear, enqueue, consume };
}
