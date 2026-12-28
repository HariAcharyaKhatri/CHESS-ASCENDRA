import { Chess } from 'chess.js';
import type { MatchRecord, MatchMoveRecord } from '../../store/types.js';
import { isStandardStartFen, replayAndValidateMoves } from './chessRules.js';

type Participant = { displayName: string; username: string };

/** Reconstruct presentation-only SAN/FEN positions from a complete legal UCI sequence. */
export function recoverMoveHistory(initialFen: string, moves: readonly MatchMoveRecord[], expectedFinalFen: string) {
  try {
    const game = new Chess(initialFen);
    const fenHistory = [game.fen()];
    const repaired = moves.map((move, index) => {
      const applied = game.move({from:move.uci.slice(0,2),to:move.uci.slice(2,4),promotion:move.uci[4]});
      const fenAfter = game.fen();
      fenHistory.push(fenAfter);
      return {...move,ply:index+1,san:applied.san,fenAfter};
    });
    if (game.fen() !== expectedFinalFen) return null;
    return { moves: repaired, fenHistory };
  } catch { return null; }
}

/** PGN presentation is independent of the UCI-based review hash and scoring.
 *  Use only recorded game metadata; never infer a result from the board alone.
 *  Existing rows with placeholder headers are corrected on read, not rewritten.
 */
export function formatMatchPgn(match: MatchRecord, players: { white: Participant; black: Participant }): string {
  const result = match.status === 'completed'
    ? ({ white_win: '1-0', black_win: '0-1', draw: '1/2-1/2' } as Record<string, string>)[match.outcome ?? ''] ?? '*'
    : '*';
  const events: Record<MatchRecord['mode'], string> = {
    bot_campaign: 'Kingdom Campaign', bot_practice: 'Computer Practice',
    ranked_online: 'Ranked Online', casual_online: 'Casual Online',
    friend_online: 'Friend Challenge', pass_and_play: 'Pass and Play',
  };
  const date = new Date(match.createdAt);
  const tags: Record<string, string> = {
    Event: events[match.mode], Site: 'Chess Ascendra',
    Date: Number.isFinite(date.getTime()) ? date.toISOString().slice(0, 10).replace(/-/g, '.') : '????.??.??',
    Round: '-', White: players.white.displayName || players.white.username,
    Black: players.black.displayName || players.black.username, Result: result,
    TimeControl: match.initialSeconds > 0 ? `${match.initialSeconds}+${match.incrementSeconds}` : '-',
  };
  if (!isStandardStartFen(match.initialFen)) {
    tags.SetUp = '1';
    tags.FEN = match.initialFen;
  }
  if (match.status === 'completed' && match.terminationReason) tags.Termination = match.terminationReason;
  // Completed games may contain header-only or truncated historical PGNs.
  // Prefer authoritative legal UCI replay when it matches the recorded final board.
  let source = match.pgn;
  if ((match.status === 'completed' || !source.trim()) && match.moves.length) {
    const replay = replayAndValidateMoves(match.initialFen, match.moves.map(m => m.uci));
    if (replay.valid && replay.finalFen === match.currentFen) source = replay.pgn;
  }
  const body = source.replace(/^\s*(?:\[[^\r\n]*\]\s*)+/, '').trim()
    .replace(/(?:^|\s)(?:1-0|0-1|1\/2-1\/2|\*)\s*$/, '').trim();
  const quote = (value: string) => value.replace(/[\r\n\u0000-\u001f]/g, ' ').replace(/\\/g, '\\\\').replace(/"/g, '\\"');
  const header = Object.entries(tags).map(([key, value]) => `[${key} "${quote(value)}"]`).join('\n');
  return `${header}\n\n${body ? body + ' ' : ''}${result}`;
}
