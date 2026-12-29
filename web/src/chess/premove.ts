import { Chess, type Square, type PieceSymbol, type Color } from 'chess.js';

/** Client intent queue; never changes the authoritative game or clock. */
export interface Premove { from: string; to: string; promotion?: string; }
export interface ProjectedPiece { color: Color; type: PieceSymbol; }
// The persisted value 5 identifies multiple-premove mode, not a quantity.
// Retain a generous internal memory/work guard without a visible game limit.
export const MAX_PREMOVES = 256;
const square = /^[a-h][1-8]$/;

export function projectPremoves(fen: string, queue: readonly Premove[]): Map<string, ProjectedPiece> {
  const pieces = new Map<string, ProjectedPiece>();
  const game = new Chess(fen);
  for (const row of game.board()) for (const p of row) if (p) pieces.set(p.square, { color:p.color, type:p.type });
  // An opponent reply is unknown: this is only a visual preview of intentions,
  // not legal analysis. Execution validates every intent after the confirmed reply.
  for (const m of queue) {
    const piece = pieces.get(m.from);
    if (!piece || m.from === m.to) break;
    pieces.delete(m.from);
    pieces.set(m.to, { ...piece, type: (m.promotion as PieceSymbol) ?? piece.type });
    // Preview rook displacement on a conventional castling intent.
    if (piece.type === 'k' && m.from[0] === 'e' && m.from[1] === m.to[1] &&
      (m.to[0] === 'g' || m.to[0] === 'c')) {
      const rank = m.to[1];
      const rookFrom = (m.to[0] === 'g' ? 'h' : 'a') + rank;
      const rookTo = (m.to[0] === 'g' ? 'f' : 'd') + rank;
      const rook = pieces.get(rookFrom);
      if (rook?.type === 'r' && rook.color === piece.color) {
        pieces.delete(rookFrom); pieces.set(rookTo, rook);
      }
    }
  }
  return pieces;
}

/** Geometry-only checks are safe for premoves; blockers and check can change. */
export function plausiblePremove(piece: ProjectedPiece, m: Premove): boolean {
  if (!square.test(m.from) || !square.test(m.to) || m.from === m.to) return false;
  const dx = m.to.charCodeAt(0) - m.from.charCodeAt(0);
  const dy = Number(m.to[1]) - Number(m.from[1]);
  const x = Math.abs(dx), y = Math.abs(dy);
  if (piece.type === 'p') {
    const forward = piece.color === 'w' ? 1 : -1;
    return (dy === forward && x <= 1) ||
      (x === 0 && dy === 2 * forward && m.from[1] === (piece.color === 'w' ? '2' : '7'));
  }
  if (piece.type === 'n') return x * y === 2;
  if (piece.type === 'b') return x === y;
  if (piece.type === 'r') return x === 0 || y === 0;
  if (piece.type === 'q') return x === y || x === 0 || y === 0;
  return Math.max(x, y) === 1 || (x === 2 && y === 0 && m.from[0] === 'e');
}

export function enqueuePremove(fen: string, current: readonly Premove[], move: Premove, color: Color, limit: 1 | 5): Premove[] {
  const prefix = limit === 1 ? [] : current;
  if (prefix.length >= (limit === 1 ? 1 : MAX_PREMOVES)) return [...current];
  const piece = projectPremoves(fen, prefix).get(move.from);
  if (!piece || piece.color !== color || !plausiblePremove(piece, move)) return [...current];
  const isPromotion = piece.type === 'p' && (move.to[1] === (color === 'w' ? '8' : '1'));
  if (isPromotion && !['q','r','b','n'].includes(move.promotion ?? '')) return [...current];
  // A repeated intent after a complete projected cycle is valid (e.g. Nf3, Ng1, Nf3).
  // Immediate duplicates are already rejected by projected source ownership.
  return [...prefix, { from: move.from, to: move.to, promotion: isPromotion ? move.promotion : undefined }];
}

/** Execute a single validated intent on a scratch board only. */
export function resolvePremove(fen: string, move: Premove, color: Color) {
  try {
    const game = new Chess(fen);
    if (game.turn() !== color || game.isGameOver()) return null;
    return game.move({from:move.from as Square,to:move.to as Square,promotion:move.promotion});
  } catch { return null; }
}
