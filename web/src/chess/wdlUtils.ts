// Adapted from HariAcharyaKhatri/Chess-Review (MIT License)
export interface WdlProbability {
  white: number;
  draw: number;
  black: number;
  source: 'stockfish_wdl' | 'estimated' | 'unavailable';
}

export function allocateWdlPercentages(
  weights: [number, number, number],
  precision: 0 | 1 = 1,
): [number, number, number] | null {
  const safe = weights.map((v) => (Number.isFinite(v) && v > 0 ? v : 0)) as [number, number, number];
  const sum = safe[0] + safe[1] + safe[2];
  if (sum <= 0) return null;
  const scale = precision === 1 ? 10 : 1;
  const targetUnits = 100 * scale;
  const exact = safe.map((v) => (v / sum) * targetUnits);
  const floors = exact.map((v) => Math.floor(v));
  let remainder = targetUnits - (floors[0] + floors[1] + floors[2]);
  const order = exact
    .map((v, idx) => ({ idx, frac: v - floors[idx], raw: safe[idx] }))
    .sort((a, b) => (b.frac !== a.frac ? b.frac - a.frac : b.raw - a.raw));
  for (let k = 0; remainder > 0 && k < 3; k++) {
    floors[order[k].idx] += 1;
    remainder -= 1;
  }
  return [floors[0] / scale, floors[1] / scale, floors[2] / scale];
}

export function normalizeWdlFromPerMille(raw: [number, number, number], turn: 'w' | 'b'): WdlProbability {
  const [w, d, l] = raw;
  const whitePOV: [number, number, number] = turn === 'w' ? [w, d, l] : [l, d, w];
  const alloc = allocateWdlPercentages(whitePOV, 1);
  if (!alloc) return { white: 0, draw: 100, black: 0, source: 'unavailable' };
  return { white: alloc[0], draw: alloc[1], black: alloc[2], source: 'stockfish_wdl' };
}

export function estimateWdlFromCp(whiteCp: number): WdlProbability {
  const clamped = Math.max(-2000, Math.min(2000, whiteCp));
  const winProb = 1 / (1 + Math.exp(-0.004 * clamped));
  const drawBase = Math.max(0.02, 0.42 * Math.exp(-Math.abs(clamped) / 360));
  const white = Math.max(0, winProb * (1 - drawBase));
  const black = Math.max(0, (1 - winProb) * (1 - drawBase));
  const alloc = allocateWdlPercentages([white, drawBase, black], 1);
  if (!alloc) return { white: 33.3, draw: 33.4, black: 33.3, source: 'estimated' };
  return { white: alloc[0], draw: alloc[1], black: alloc[2], source: 'estimated' };
}
