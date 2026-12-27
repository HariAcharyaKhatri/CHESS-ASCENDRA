import { Chess } from 'chess.js';

export function formatGamePgn(pgn: string, meta: {
  white: string; black: string; outcome?: string | null; scoreLabel?: string; event?: string; startedAt?: string; timeControl?: string;
}): string {
  const game = new Chess();
  try { if (pgn.trim()) game.loadPgn(pgn); }
  catch { return pgn; }
  const clean = (s: string) => s.replace(/["\\\r\n]/g, ' ').trim() || '?';
  const headers = game.getHeaders();
  game.setHeader('White', clean(meta.white));
  game.setHeader('Black', clean(meta.black));
  if (!headers.Event || headers.Event === '?') game.setHeader('Event', clean(meta.event ?? 'Chess Ascendra'));
  if (!headers.Site || headers.Site === '?') game.setHeader('Site', 'Chess Ascendra');
  if ((!headers.Date || headers.Date.includes('?')) && meta.startedAt) {
    const date = new Date(meta.startedAt);
    if (Number.isFinite(date.getTime())) game.setHeader('Date', date.toISOString().slice(0, 10).replace(/-/g, '.'));
  }
  if ((!headers.TimeControl || headers.TimeControl === '?') && meta.timeControl) game.setHeader('TimeControl', clean(meta.timeControl));
  const byOutcome: Record<string, string> = { white_win: '1-0', black_win: '0-1', draw: '1/2-1/2', aborted: '*' };
  const raw = meta.scoreLabel?.replace(/\s/g, '').replace(/½/g, '1/2');
  const result = meta.outcome ? byOutcome[meta.outcome] : raw;
  if (result && ['1-0', '0-1', '1/2-1/2', '*'].includes(result)) game.setHeader('Result', result);
  return game.pgn();
}
