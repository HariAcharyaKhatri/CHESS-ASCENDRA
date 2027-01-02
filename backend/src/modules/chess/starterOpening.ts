import { Chess, type Move } from 'chess.js';
import { starterOpeningBook as book } from './starterOpeningBook.js';

export const STARTER_PLIES = 10; // five full moves
export const useStarterOpening = (elo: number, isGm: boolean, ply: number) =>
  !isGm && elo <= 1200 && ply >= 0 && ply < STARTER_PLIES;

const values: Record<string, number> = { p: 100, n: 320, b: 335, r: 500, q: 900, k: 0 };
const uci = (m: Move) => m.from + m.to + (m.promotion ?? '');
const key = (fen: string) => fen.split(' ').slice(0, 4).join(' ');

// A cheap two-ply tactical safety search when the opponent leaves the curated
// book. This avoids intentional beginner randomness, not a guarantee of perfection.
function evaluate(g: Chess, side: 'w' | 'b'): number {
  if (g.isCheckmate()) return g.turn() === side ? -100000 : 100000;
  if (g.isDraw()) return 0;
  let white = 0;
  for (const row of g.board()) for (const p of row) if (p) {
    const file = p.square.charCodeAt(0) - 97, rank = Number(p.square[1]) - 1;
    const center = 6 - Math.abs(3.5 - file) - Math.abs(3.5 - rank);
    let v = values[p.type];
    if (p.type === 'p') v += center * 3 + (p.color === 'w' ? rank : 7 - rank) * 3;
    if (p.type === 'n' || p.type === 'b') v += center * 8;
    if (p.type === 'k' && (p.square === 'g1' || p.square === 'c1' || p.square === 'g8' || p.square === 'c8')) v += 25;
    white += p.color === 'w' ? v : -v;
  }
  return side === 'w' ? white : -white;
}

export function starterOpeningMove(fen: string, salt = ''): string | null {
  const g = new Chess(fen), side = g.turn();
  const legal = g.moves({ verbose: true });
  if (!legal.length) return null;
  const choices = (book as Record<string, string[]>)[key(g.fen())]?.filter(m => legal.some(x => uci(x) === m));
  if (choices?.length) {
    // Stable variety across opponents, never select a move absent from the book.
    const hash = [...salt].reduce((n, c) => (n * 31 + c.charCodeAt(0)) >>> 0, 0);
    return choices[hash % Math.min(2, choices.length)];
  }
  let best = -Infinity, pick = uci(legal[0]);
  for (const move of legal) {
    g.move(move);
    let worst = evaluate(g, side);
    if (!g.isGameOver()) {
      worst = Infinity;
      for (const reply of g.moves({ verbose: true })) {
        g.move(reply);
        worst = Math.min(worst, evaluate(g, side));
        g.undo();
      }
    }
    g.undo();
    if (worst > best) { best = worst; pick = uci(move); }
  }
  return pick;
}
