import { classifyTimeControl, type RatedCategory } from '../chess/timeCategory';

export interface PlayPreference {
  label: string;
  category: RatedCategory;
  initialSeconds: number;
  incrementSeconds: number;
  mode: 'ranked' | 'casual';
}

const STORAGE_KEY = 'ascendra_last_play_pref_v1';

export const DEFAULT_PLAY_PREF: PlayPreference = {
  label: '10+0',
  category: 'rapid',
  initialSeconds: 600,
  incrementSeconds: 0,
  mode: 'ranked',
};

export function loadPlayPref(): PlayPreference {
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    if (!raw) return { ...DEFAULT_PLAY_PREF };
    const p = JSON.parse(raw) as Partial<PlayPreference>;
    const initialSeconds = Number(p?.initialSeconds);
    const incrementSeconds = Number(p?.incrementSeconds);
    if (
      !Number.isFinite(initialSeconds) ||
      initialSeconds < 60 ||
      initialSeconds > 7200 ||
      !Number.isFinite(incrementSeconds) ||
      incrementSeconds < 0 ||
      incrementSeconds > 120
    ) {
      return { ...DEFAULT_PLAY_PREF };
    }
    const min = Math.round(initialSeconds / 60);
    const inc = Math.round(incrementSeconds);
    const label = typeof p?.label === 'string' && /^\d+\+\d+$/.test(p.label) ? p.label : `${min}+${inc}`;
    const mode: 'ranked' | 'casual' = p?.mode === 'casual' ? 'casual' : 'ranked';
    return {
      label,
      category: classifyTimeControl(min * 60, inc),
      initialSeconds: min * 60,
      incrementSeconds: inc,
      mode,
    };
  } catch {
    return { ...DEFAULT_PLAY_PREF };
  }
}

/**
 * Persists only the player's last-selected preset and Ranked/Casual preference.
 * Never stores or triggers a queued matchmaking request.
 */
export function savePlayPref(pref: Omit<PlayPreference, 'category'> & { category?: RatedCategory }): void {
  try {
    const initialSeconds = Math.max(60, Math.min(7200, Math.round(pref.initialSeconds)));
    const incrementSeconds = Math.max(0, Math.min(120, Math.round(pref.incrementSeconds)));
    const normalized: PlayPreference = {
      label: pref.label,
      category: pref.category ?? classifyTimeControl(initialSeconds, incrementSeconds),
      initialSeconds,
      incrementSeconds,
      mode: pref.mode === 'casual' ? 'casual' : 'ranked',
    };
    localStorage.setItem(STORAGE_KEY, JSON.stringify(normalized));
  } catch {
    // ignore storage errors
  }
}

export function formatPlayButtonLabel(pref: Pick<PlayPreference, 'label' | 'category'>): string {
  const cat = pref.category[0].toUpperCase() + pref.category.slice(1);
  return `Play ${pref.label} ${cat}`;
}
