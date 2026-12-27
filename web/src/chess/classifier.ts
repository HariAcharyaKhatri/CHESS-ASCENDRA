// Adapted from HariAcharyaKhatri/Chess-Review (MIT License) using isomorphic accuracyCore.mjs
import { accuracyCentipawns, ascendraMoveAccuracy, moverWinProbability, scoreInMoverPerspective } from './ascendraAccuracy';

export type EngineScore = { type: 'cp' | 'mate'; value: number };

export type MoveLabel =
  | 'brilliant'
  | 'great'
  | 'best'
  | 'excellent'
  | 'good'
  | 'book'
  | 'forced'
  | 'inaccuracy'
  | 'mistake'
  | 'missed_win'
  | 'blunder';

export const LABEL_META: Record<MoveLabel, { short: string; name: string; color: string }> = {
  brilliant: { short: '!!', name: 'Brilliant', color: '#26C6DA' },
  great: { short: '!', name: 'Great', color: '#5C9CE6' },
  best: { short: '★', name: 'Best', color: '#56C271' },
  excellent: { short: '✓', name: 'Excellent', color: '#7FD18E' },
  good: { short: '✓', name: 'Good', color: '#A0D5A6' },
  book: { short: 'B', name: 'Book', color: '#C8AB72' },
  forced: { short: '→', name: 'Forced', color: '#8FA3B5' },
  inaccuracy: { short: '?!', name: 'Inaccuracy', color: '#F3C94A' },
  mistake: { short: '?', name: 'Mistake', color: '#F2994A' },
  missed_win: { short: '×', name: 'Miss', color: '#E07A85' },
  blunder: { short: '??', name: 'Blunder', color: '#EF5350' },
};

export function classifyReviewedMove(params: {
  san: string;
  uci: string;
  bestMoveUci: string;
  turn: 'w' | 'b';
  evalBefore: EngineScore; // White-POV
  evalAfter: EngineScore; // White-POV
  legalMoveCount: number;
  isBook: boolean;
  isSacrifice: boolean;
  secondBest?: EngineScore;
  comparableDepth?:number;
  mode: 'standard' | 'balanced' | 'lichess';
}): { label: MoveLabel; accuracy: number; cpl: number; winProbBefore: number; winProbAfter: number; commentary: string } {
  const { san, uci, bestMoveUci, turn, evalBefore, evalAfter, legalMoveCount, isBook, isSacrifice, mode } = params;
  const isBest = Boolean(bestMoveUci && uci.toLowerCase() === bestMoveUci.toLowerCase());
  const played = evalAfter;
  const bestScore = scoreInMoverPerspective(evalBefore,turn);
  const playedScore = scoreInMoverPerspective(played,turn);
  const wpBefore = moverWinProbability(bestScore);
  const wpAfter = moverWinProbability(playedScore);
  const cpl = Math.max(0,accuracyCentipawns(bestScore)-accuracyCentipawns(playedScore));
  const acc = ascendraMoveAccuracy({best:bestScore,played:playedScore,depth:params.comparableDepth??5});

  if (legalMoveCount === 1) {
    return { label: 'forced', accuracy: 100, cpl: 0, winProbBefore: wpBefore, winProbAfter: wpAfter, commentary: 'Only legal move.' };
  }
  const hasMateBefore = evalBefore.type === 'mate' && (turn === 'w' ? evalBefore.value > 0 : evalBefore.value < 0);
  const hasMateAfter = playedScore.type === 'mate' && playedScore.value > 0;
  const deltaWp = Math.max(0, wpBefore - wpAfter);

  const gap=params.secondBest?Math.max(0,wpBefore-moverWinProbability(scoreInMoverPerspective(params.secondBest,turn))):0;
  if ((isBest || cpl <= 10) && isSacrifice && wpBefore < 92 && wpAfter >= 60 && gap>=8 && (params.comparableDepth??0)>=10) {
    return { label: 'brilliant', accuracy: acc, cpl, winProbBefore: wpBefore, winProbAfter: wpAfter, commentary: `Sound tactical sacrifice (${san}) keeping strong compensation.` };
  }
  if ((isBest||cpl<=8) && legalMoveCount >= 3 && gap>=12 && deltaWp<=2) {
    return { label: 'great', accuracy: acc, cpl, winProbBefore: wpBefore, winProbAfter: wpAfter, commentary: `Critical move (${san}); alternatives lose substantial winning chances.` };
  }
  if (isBook && cpl <= 25 && deltaWp <= 4) {
    return { label: 'book', accuracy: acc, cpl, winProbBefore: wpBefore, winProbAfter: wpAfter, commentary: `Known opening theory (${san}).` };
  }
  if (isBest || cpl <= 10) {
    return { label: 'best', accuracy: acc, cpl, winProbBefore: wpBefore, winProbAfter: wpAfter, commentary: `Top engine choice (${san}).` };
  }
  if ((hasMateBefore && !hasMateAfter) || (wpBefore >= 75 && wpAfter <= 55 && (deltaWp >= 20 || cpl >= 180))) {
    return { label: 'missed_win', accuracy: acc, cpl, winProbBefore: wpBefore, winProbAfter: wpAfter, commentary: `Missed a winning continuation.` };
  }
  if (deltaWp >= 25 || (cpl >= 250 && wpAfter <= 65)) {
    return { label: 'blunder', accuracy: acc, cpl, winProbBefore: wpBefore, winProbAfter: wpAfter, commentary: `Major tactical or positional drop.` };
  }
  if (deltaWp >= 12 || (cpl >= 130 && wpAfter <= 75)) {
    return { label: 'mistake', accuracy: acc, cpl, winProbBefore: wpBefore, winProbAfter: wpAfter, commentary: `Significant mistake conceding initiative.` };
  }
  if (deltaWp >= 6 || cpl >= 60) {
    return { label: 'inaccuracy', accuracy: acc, cpl, winProbBefore: wpBefore, winProbAfter: wpAfter, commentary: `Slightly inaccurate.` };
  }
  if (cpl <= 25 || deltaWp <= 2.5) {
    return { label: 'excellent', accuracy: acc, cpl, winProbBefore: wpBefore, winProbAfter: wpAfter, commentary: `Nearly as strong as the best line.` };
  }
  return { label: 'good', accuracy: acc, cpl, winProbBefore: wpBefore, winProbAfter: wpAfter, commentary: `Solid playable move.` };
}

export function formatWhiteScore(score: EngineScore | null): string {
  if (!score) return '—';
  if (score.type === 'mate') {
    if (score.value === 0) return 'M0';
    return score.value > 0 ? `M${score.value}` : `-M${Math.abs(score.value)}`;
  }
  const v = score.value / 100;
  return v > 0 ? `+${v.toFixed(2)}` : v.toFixed(2) === '-0.00' ? '0.00' : v.toFixed(2);
}

export interface OpeningEntry {
  eco: string;
  name: string;
  moves?: string;
}

let cachedOpenings: Array<{ eco: string; name: string; norm: string }> | null = null;

export async function loadOpenings(): Promise<Array<{ eco: string; name: string; norm: string }>> {
  if (cachedOpenings) return cachedOpenings;
  try {
    const res = await fetch('./openings/openingsData.json');
    if (!res.ok) return [];
    const data = await res.json();
    const list: OpeningEntry[] = Array.isArray(data) ? data : Object.values(data);
    cachedOpenings = list
      .filter((e) => e && e.eco && e.name && e.moves)
      .map((e) => ({
        eco: e.eco,
        name: e.name,
        norm: String(e.moves).replace(/\d+\.\s*/g, '').replace(/\s+/g, ' ').trim(),
      }))
      .sort((a, b) => b.norm.length - a.norm.length);
    return cachedOpenings;
  } catch {
    return [];
  }
}

export function detectOpeningFromSan(
  sanMoves: string[],
  openings: Array<{ eco: string; name: string; norm: string }>,
): { eco: string; name: string; bookPlies: number } | null {
  const joined = sanMoves.join(' ').trim();
  if (!joined) return null;
  let best: { eco: string; name: string; norm: string } | null = null;
  for (const op of openings) {
    if (joined === op.norm || joined.startsWith(op.norm + ' ')) {
      if (!best || op.norm.length > best.norm.length) best = op;
    }
  }
  return best ? { eco: best.eco, name: best.name, bookPlies: best.norm.split(' ').length } : null;
}
