import { Chess } from 'chess.js';

export type OnlinePosition = { id: string; fen: string; ply: number; active: boolean };
export type PendingPosition = { key: string; expectedFen: string; timedOut?: boolean };
export type PremoveSnapshotDecision = 'keep' | 'confirm' | 'ready' | 'clear';

export const onlinePositionKey = (p: OnlinePosition) => `${p.id}:${p.ply}:${p.fen}`;

function normalizedFen(fen: string): string | null {
  try { return new Chess(fen).fen(); } catch { return null; }
}

/** Validate the complete resulting position, including turn and castling rights. */
export function advanceOnlineFen(fen: string, uci: string | undefined): string | null {
  if (!uci || !/^[a-h][1-8][a-h][1-8][qrbn]?$/.test(uci)) return null;
  try {
    const board = new Chess(fen);
    board.move({ from: uci.slice(0, 2), to: uci.slice(2, 4),
      promotion: uci[4] as 'q' | 'r' | 'b' | 'n' | undefined });
    return board.fen();
  } catch { return null; }
}

/** Duplicate state messages must not cancel a plan or unlock a pending move. */
export function classifyOnlinePremoveSnapshot(input: {
  previous: OnlinePosition | null; next: OnlinePosition; source: 'state' | 'move' | 'other';
  pending: PendingPosition | null; lastUci?: string; myColor: 'white' | 'black'; ended: boolean;
}): PremoveSnapshotDecision {
  const { previous, next, source, pending, lastUci, myColor, ended } = input;
  if (!previous || previous.id !== next.id || !previous.active || !next.active || ended) return 'clear';
  if (previous.ply === next.ply && previous.fen === next.fen) {
    return pending?.timedOut && source === 'state' ? 'clear' : 'keep';
  }
  if (source === 'other' || next.ply !== previous.ply + 1) return 'clear';
  const advanced = advanceOnlineFen(previous.fen, lastUci);
  if (!advanced || advanced !== normalizedFen(next.fen)) return 'clear';
  if (pending) {
    return pending.key === onlinePositionKey(previous) && pending.expectedFen === advanced
      ? 'confirm' : 'clear';
  }
  const mine = myColor === 'white' ? 'w' : 'b';
  // A full state may be a reconnect or REST recovery. It can confirm a
  // submitted move, but must never trigger an automatic premove.
  if (source === 'move' && previous.fen.split(' ')[1] !== mine &&
      next.fen.split(' ')[1] === mine) return 'ready';
  // A move from this side on another device is not our pending submission.
  return 'clear';
}
