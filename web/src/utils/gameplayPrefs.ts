import type { BoardInteractionMode } from '../components/ChessBoard';

export interface GameplayPrefs {
  interactionMode: BoardInteractionMode; // 'both' | 'tap' | 'drag'
  enablePremoves: boolean;
  autoQueen: boolean;
  animateMoves: boolean;
}

const KEY = 'ascendra_gameplay_prefs_v1';

export const DEFAULT_GAMEPLAY_PREFS: GameplayPrefs = {
  interactionMode: 'both',
  enablePremoves: true,
  autoQueen: false,
  animateMoves: true,
};

export function loadGameplayPrefs(): GameplayPrefs {
  try {
    const raw = localStorage.getItem(KEY);
    if (!raw) return DEFAULT_GAMEPLAY_PREFS;
    const p = JSON.parse(raw);
    return {
      interactionMode: p?.interactionMode === 'tap' || p?.interactionMode === 'drag' ? p.interactionMode : 'both',
      enablePremoves: typeof p?.enablePremoves === 'boolean' ? p.enablePremoves : true,
      autoQueen: Boolean(p?.autoQueen),
      animateMoves: typeof p?.animateMoves === 'boolean' ? p.animateMoves : true,
    };
  } catch {
    return DEFAULT_GAMEPLAY_PREFS;
  }
}

export function saveGameplayPrefs(next: GameplayPrefs): void {
  try {
    localStorage.setItem(KEY, JSON.stringify(next));
  } catch {
    // ignore
  }
}
