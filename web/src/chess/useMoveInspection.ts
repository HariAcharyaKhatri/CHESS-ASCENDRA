import { useMemo, useState } from 'react';
import { Chess } from 'chess.js';

/** Read-only inspection of recorded plies; never mutates the live game. */
export function useMoveInspection(initialFen: string, sans: string[], sessionKey: string | number) {
  const [selection, setSelection] = useState<{ key: string | number; ply: number } | null>(null);
  const ply = selection?.key === sessionKey && selection.ply < sans.length ? selection.ply : null;
  const position = useMemo(() => {
    if (ply === null) return null;
    try {
      const game = new Chess(initialFen);
      let last: { from: string; to: string } | null = null;
      for (const san of sans.slice(0, ply)) {
        const move = game.move(san);
        last = { from: move.from, to: move.to };
      }
      return { fen: game.fen(), last };
    } catch { return null; }
  }, [initialFen, sans, ply]);
  return {
    ply: position ? ply : null,
    position,
    select: (next: number) => setSelection(next >= sans.length ? null : { key: sessionKey, ply: Math.max(0, next) }),
    live: () => setSelection(null),
  };
}
