export function moveStartFromFen(fen: string): { initialMoveNumber: number; initialTurn: 'w' | 'b' } {
  const parts = fen.trim().split(/\s+/);
  const fullmove = Number(parts[5]);
  return { initialMoveNumber: Number.isSafeInteger(fullmove) && fullmove > 0 ? fullmove : 1,
    initialTurn: parts[1] === 'b' ? 'b' : 'w' };
}
