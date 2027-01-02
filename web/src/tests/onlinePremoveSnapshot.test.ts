import { Chess } from 'chess.js';
import { describe, expect, it } from 'vitest';
import { advanceOnlineFen, classifyOnlinePremoveSnapshot, onlinePositionKey,
  type OnlinePosition, type PendingPosition } from '../chess/onlinePremoveSnapshot';

const start = new Chess();
start.move('e4');
const before: OnlinePosition = { id: 'm1', fen: start.fen(), ply: 1, active: true };
const afterFen = advanceOnlineFen(before.fen, 'e7e5')!;
const after: OnlinePosition = { ...before, fen: afterFen, ply: 2 };
const ownFen = advanceOnlineFen(afterFen, 'g1f3')!;
const own: OnlinePosition = { ...after, fen: ownFen, ply: 3 };
const pending: PendingPosition = { key: onlinePositionKey(after), expectedFen: ownFen };

describe('online premove snapshots', () => {
  it('keeps queued intents and pending moves on an unchanged draw/room snapshot', () => {
    const input = { previous: after, next: after, source: 'state' as const,
      myColor: 'white' as const, ended: false };
    expect(classifyOnlinePremoveSnapshot({ ...input, pending: null })).toBe('keep');
    expect(classifyOnlinePremoveSnapshot({ ...input, pending })).toBe('keep');
    expect(classifyOnlinePremoveSnapshot({ ...input, pending: { ...pending, timedOut: true } })).toBe('clear');
  });
  it('accepts a verified opponent ply before or after the moved event, once', () => {
    const input = { previous: before, next: after, pending: null, lastUci: 'e7e5',
      myColor: 'white' as const, ended: false };
    expect(classifyOnlinePremoveSnapshot({ ...input, source: 'state' })).toBe('clear');
    expect(classifyOnlinePremoveSnapshot({ ...input, source: 'move' })).toBe('ready');
    expect(classifyOnlinePremoveSnapshot({ ...input, previous: after, source: 'move' })).toBe('keep');
  });
  it('confirms only the matching own move and clears gaps or mismatches', () => {
    const input = { previous: after, next: own, source: 'state' as const, pending,
      lastUci: 'g1f3', myColor: 'white' as const, ended: false };
    expect(classifyOnlinePremoveSnapshot(input)).toBe('confirm');
    expect(classifyOnlinePremoveSnapshot({ ...input, pending: { ...pending, expectedFen: afterFen } })).toBe('clear');
    expect(classifyOnlinePremoveSnapshot({ ...input, next: { ...own, ply: 5 } })).toBe('clear');
    expect(classifyOnlinePremoveSnapshot({ ...input, next: { ...own, id: 'other' } })).toBe('clear');
    expect(classifyOnlinePremoveSnapshot({ ...input, ended: true })).toBe('clear');
    expect(classifyOnlinePremoveSnapshot({ ...input, lastUci: 'a2a5' })).toBe('clear');
  });
});
