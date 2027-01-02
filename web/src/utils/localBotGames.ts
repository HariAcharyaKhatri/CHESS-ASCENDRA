import { Chess } from 'chess.js';
import type { HistoryMatchRow } from '../components/GameHistoryTable';

export interface BotDraft {
  id: string; botId: string; color: 'w' | 'b'; moves: string[];
  timeIndex: number; hints: boolean; takebacks: boolean;
  hintsUsed: number; takebacksUsed: number; whiteMs: number; blackMs: number;
  startedAt: string;
}
export type LocalBotRecord = HistoryMatchRow & {
  initialFen: string; moves: Array<{ uci: string }>; totalPlies: number;
};
const key = (owner: string, kind: string) => `ascendra:local-bot:${kind}:v1:${owner}`;
function read<T>(owner: string, kind: string, fallback: T): T {
  try { return JSON.parse(localStorage.getItem(key(owner, kind)) || 'null') ?? fallback; }
  catch { return fallback; }
}
function write(owner: string, kind: string, value: unknown): boolean {
  try { localStorage.setItem(key(owner, kind), JSON.stringify(value)); return true; }
  catch { return false; }
}
export function readBotDraft(owner: string): BotDraft | null {
  const d = read<BotDraft | null>(owner, 'draft', null);
  if (!d || !['w', 'b'].includes(d.color) || !Array.isArray(d.moves) ||
      !Number.isInteger(d.timeIndex) || d.timeIndex < 0 || !d.id || !d.botId) return null;
  return d;
}
export function saveBotDraft(owner: string, draft: BotDraft | null): boolean {
  return write(owner, 'draft', draft);
}
export function replayBotDraft(draft: BotDraft): Chess | null {
  try {
    const game = new Chess();
    for (const u of draft.moves) game.move({ from: u.slice(0, 2), to: u.slice(2, 4), promotion: u[4] });
    return game.isGameOver() ? null : game;
  } catch { return null; }
}
export function readLocalBotHistory(owner: string): LocalBotRecord[] {
  const rows = read<unknown>(owner, 'history', []);
  return Array.isArray(rows) ? rows.filter((r): r is LocalBotRecord =>
    r && typeof r.id === 'string' && r.id.startsWith('local-game-') && Array.isArray(r.moves)) : [];
}
export function saveLocalBotHistory(owner: string, row: LocalBotRecord): boolean {
  const rows = readLocalBotHistory(owner);
  return write(owner, 'history', [row, ...rows.filter(r => r.id !== row.id)].slice(0, 500));
}
export function localBotHistoryMatch(owner: string, id: string): LocalBotRecord | undefined {
  return readLocalBotHistory(owner).find(r => r.id === id);
}
