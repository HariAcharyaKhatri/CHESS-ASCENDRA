import type { BoardInteractionMode } from '../components/ChessBoard';

export interface GameplayPrefs {
  interactionMode: BoardInteractionMode; // 'both' | 'tap' | 'drag'
  enablePremoves: boolean;
  premoveLimit: 1 | 5;
  vibration: boolean;
  autoQueen: boolean;
  animateMoves: boolean;
}

const KEY = 'ascendra_gameplay_prefs_v1';
export const GAMEPLAY_PREFS_EVENT = 'ascendra:gameplay-preference';

export const DEFAULT_GAMEPLAY_PREFS: GameplayPrefs = {
  interactionMode: 'both',
  enablePremoves: true,
  premoveLimit: 1,
  vibration: true,
  autoQueen: false,
  animateMoves: true,
};

export function loadGameplayPrefs(): GameplayPrefs {
  try {
    const raw = localStorage.getItem(KEY);
    if (!raw) return { ...DEFAULT_GAMEPLAY_PREFS };
    const p = JSON.parse(raw);
    return {
      interactionMode: p?.interactionMode === 'tap' || p?.interactionMode === 'drag' ? p.interactionMode : 'both',
      enablePremoves: typeof p?.enablePremoves === 'boolean' ? p.enablePremoves : true,
      premoveLimit: p?.premoveLimit === 5 ? 5 : 1,
      vibration: typeof p?.vibration === 'boolean' ? p.vibration : true,
      autoQueen: Boolean(p?.autoQueen),
      animateMoves: true,
    };
  } catch {
    return {...DEFAULT_GAMEPLAY_PREFS};
  }
}

export function saveGameplayPrefs(next: GameplayPrefs): void {
  try {
    localStorage.setItem(KEY, JSON.stringify(next));
    window.dispatchEvent(new CustomEvent(GAMEPLAY_PREFS_EVENT));
  } catch {
    // ignore
  }
}

// Only hydrate typed gameplay fields from an authenticated account's preferences.
export function hydrateGameplayPrefs(raw: Record<string,unknown> | undefined) {
  if (!raw) return;
  const next = loadGameplayPrefs();
  if (raw.interactionMode === 'both' || raw.interactionMode === 'tap' || raw.interactionMode === 'drag') next.interactionMode=raw.interactionMode;
  if (typeof raw.enablePremoves === 'boolean') next.enablePremoves=raw.enablePremoves;
  if (raw.premoveLimit === 1 || raw.premoveLimit === 5) next.premoveLimit=raw.premoveLimit;
  if (typeof raw.autoQueen === 'boolean') next.autoQueen=raw.autoQueen;
  if (typeof raw.vibration === 'boolean') next.vibration=raw.vibration;
  next.animateMoves=true;
  saveGameplayPrefs(next);
}
