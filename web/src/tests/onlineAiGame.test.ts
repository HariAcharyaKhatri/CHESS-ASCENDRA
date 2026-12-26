import { describe, expect, it } from 'vitest';
import { Chess } from 'chess.js';
import { boardTermination, canApplyAiReply, clockAfterMove, readClock, replayOnlineAiMoves, localTimeoutResult } from '../chess/onlineAiGame';

describe('online AI fallback clock and move lifecycle', () => {
  it('charges wall elapsed time even if backgrounded and adds increment to both sides', () => {
    const start = { white: 60_000, black: 60_000, turn: 'white' as const, startedAt: 100 };
    expect(readClock(start, 2_100)).toEqual({ white: 58_000, black: 60_000 });
    const first = clockAfterMove(start, 2_100, 1_000)!;
    expect(first).toEqual({ white: 59_000, black: 60_000, turn: 'black', startedAt: 2_100 });
    const second = clockAfterMove(first, 5_100, 1_000);
    expect(second).toEqual({ white: 59_000, black: 58_000, turn: 'white', startedAt: 5_100 });
  });

  it('cannot add increment to rescue an already expired clock', () => {
    const start = { white: 100, black: 500, turn: 'white' as const, startedAt: 0 };
    expect(clockAfterMove(start, 101, 10_000)).toBeNull();
  });

  it('preserves move history for repetition, canonical server reason and full PGN', () => {
    const moves = ['g1f3', 'g8f6', 'f3g1', 'f6g8', 'g1f3', 'g8f6', 'f3g1', 'f6g8'];
    const game = replayOnlineAiMoves(moves);
    expect(game.history()).toHaveLength(8);
    expect(boardTermination(game)).toEqual({ outcome: 'draw', reason: 'threefold_repetition' });
    expect(game.pgn()).toContain('4. Ng1 Ng8');
    expect(boardTermination(new Chess(game.fen()))).toBeNull();
  });

  it('uses canonical replay validation reasons for checkmate and fifty-move rule', () => {
    expect(boardTermination(replayOnlineAiMoves(['f2f3', 'e7e5', 'g2g4', 'd8h4']))).toEqual({ outcome: 'black_win', reason: 'checkmate' });
    expect(boardTermination(new Chess('4k3/8/8/8/8/8/R7/4K3 w - - 100 51'))).toEqual({ outcome: 'draw', reason: 'fifty_move_rule' });
  });

  it('rejects late engine replies after timeout, resignation, game replacement or ply advancement', () => {
    const game = { sessionKey: 'game-1', uciMoves: ['e2e4'], outcome: null };
    expect(canApplyAiReply(game, 'game-1', 1)).toBe(true);
    expect(canApplyAiReply({ ...game, outcome: 'white_win' }, 'game-1', 1)).toBe(false);
    expect(canApplyAiReply({ ...game, sessionKey: 'game-2' }, 'game-1', 1)).toBe(false);
    expect(canApplyAiReply({ ...game, uciMoves: ['e2e4', 'e7e5'] }, 'game-1', 1)).toBe(false);
    expect(canApplyAiReply(null, 'game-1', 1)).toBe(false);
  });
  it('matches backend timeout adjudication for parity FENs, including material draws', () => {
    const cases: Array<[string, 'w' | 'b', string, string]> = [
      ['8/4k3/8/8/8/8/5q2/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/8/8/5r2/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/8/8/5p2/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/8/5bn1/8/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/8/5nn1/8/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/3b4/3B4/8/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/4P3/4b3/8/4K3 w - - 0 1', 'w', 'black_win', 'timeout'],
      ['8/4k3/8/8/8/5n2/8/4K3 w - - 0 1', 'w', 'draw', 'timeout_insufficient_material'],
      ['8/4k3/8/8/8/5b2/8/4K3 w - - 0 1', 'w', 'draw', 'timeout_insufficient_material'],
      ['8/4k3/8/8/4b3/3B4/8/4K3 w - - 0 1', 'w', 'draw', 'timeout_insufficient_material'],
    ];

    for (const [fen, flagged, outcome, reason] of cases) {
      expect(localTimeoutResult(new Chess(fen), flagged), fen).toEqual({ outcome, reason });
    }
    expect(localTimeoutResult(new Chess('4k3/8/8/8/8/8/R7/4K3 w - - 0 1'), 'w')).toEqual({ outcome: 'draw', reason: 'timeout_insufficient_material' });
  });
});
