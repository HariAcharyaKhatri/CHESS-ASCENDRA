import { Chess } from 'chess.js';

type Table = Record<string, { games: number; lines: Record<string, Array<[string, number]>> }>;
let tablesPromise: Promise<Table> | null = null;
function loadTables(): Promise<Table> {
  return tablesPromise ??= import('../data/gmOpenings.json')
    .then(module => module.default as unknown as Table)
    .catch(() => { tablesPromise = null; return {}; });
}

/** Weighted observed opening continuations; never returns an illegal move. */
export async function chooseGmBookMove(fideId: string | undefined, game: Chess, random = Math.random): Promise<string | null> {
  const history = game.history();
  if (!fideId || history.length >= 12) return null;
  const positionKey = game.fen().split(' ').slice(0, 3).join(' ');
  const tables = await loadTables();
  const lines = tables[fideId + game.turn()]?.lines[positionKey];
  if (!lines) return null;
  const legal = new Set(game.moves());
  const candidates = lines.filter(([san, count]) => count > 0 && legal.has(san));
  let pick = random() * candidates.reduce((sum, [, n]) => sum + n, 0);
  for (const [san, count] of candidates) {
    pick -= count;
    if (pick < 0) return san;
  }
  return candidates[0]?.[0] ?? null;
}

/** Only break ties between comparable, near-best engine lines. */
export function chooseGmStyleMove(
  game: Chess, style: string,
  lines: Array<{ depth: number; bound?: string; score: { type: string; value: number }; pv: string[] }>,
  bestMove: string,
): string {
  if (!lines.length || lines.some(l => l.score.type === 'mate')) return bestMove;
  const best = lines.find(l => l.pv[0] === bestMove);
  if (!best || best.bound || best.score.type !== 'cp') return bestMove;
  const sign = game.turn() === 'w' ? 1 : -1;
  let chosen = bestMove, top = sign * best.score.value;
  const material = game.board().flat().filter(p => p && p.type !== 'p' && p.type !== 'k').length;
  for (const l of lines) {
    if (l.bound || l.depth !== best.depth || l.score.type !== 'cp' || sign * (best.score.value - l.score.value) > 25 || !l.pv[0]) continue;
    try {
      const copy = new Chess(game.fen()), u = l.pv[0];
      const m = copy.move({ from: u.slice(0, 2), to: u.slice(2, 4), promotion: u[4] });
      let bonus = 0;
      if (['Tactical', 'Aggressive', 'Gambit-oriented'].includes(style)) {
        if (m.san.includes('+') || m.san.includes('#')) bonus += 5;
        if (m.captured) bonus += 4;
      }
      if (style === 'Defensive' && (m.san.startsWith('O-O'))) bonus += 5;
      if (style === 'Positional' && ['n', 'b'].includes(m.piece) && ['c3','d4','e4','f3','c6','d5','e5','f6'].includes(m.to)) bonus += 3;
      if (style === 'Endgame specialist' && material <= 4 && m.piece === 'p' &&
          (Number(m.to[1]) - Number(m.from[1])) * (game.turn() === 'w' ? 1 : -1) > 0) bonus += 4;
      if (material <= 4 && m.piece === 'k') {
        const f = m.to.charCodeAt(0) - 97, r = Number(m.to[1]) - 1;
        bonus += (7 - (Math.abs(f - 3.5) + Math.abs(r - 3.5))) * 2;
      }
      if (sign * l.score.value + bonus > top) { top = sign * l.score.value + bonus; chosen = l.pv[0]; }
    } catch { /* ignore invalid PV */ }
  }
  return chosen;
}
