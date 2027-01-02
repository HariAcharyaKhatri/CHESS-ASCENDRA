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


/** Device-local recent online controls, most recently started first. */
export type RecentTimeControl = Pick<PlayPreference, 'label' | 'category' | 'initialSeconds' | 'incrementSeconds'>;
const recentKey = (owner: string) => 'ascendra_recent_time_controls_v1:' + owner;
const defaults: RecentTimeControl[] = [
  { label: '2+1', category: 'bullet', initialSeconds: 120, incrementSeconds: 1 },
  { label: '10+0', category: 'rapid', initialSeconds: 600, incrementSeconds: 0 },
  { label: '5+0', category: 'blitz', initialSeconds: 300, incrementSeconds: 0 },
];
function validRecent(value: unknown): RecentTimeControl | null {
  if (!value || typeof value !== 'object') return null;
  const p = value as Partial<RecentTimeControl>;
  const seconds = p.initialSeconds, inc = p.incrementSeconds;
  if (!Number.isInteger(seconds) || !Number.isInteger(inc) ||
      seconds! < 60 || seconds! > 7200 || inc! < 0 || inc! > 120 || seconds! % 60 !== 0) return null;
  const minutes = seconds! / 60;
  return { label: `${minutes}+${inc}`, initialSeconds: seconds!, incrementSeconds: inc!,
    category: classifyTimeControl(seconds!, inc!) };
}
export function loadRecentTimeControls(owner: string): RecentTimeControl[] {
  let stored: unknown = [];
  try { stored = JSON.parse(localStorage.getItem(recentKey(owner)) || '[]'); } catch { /* unavailable */ }
  const result: RecentTimeControl[] = [];
  for (const entry of [...(Array.isArray(stored) ? stored : []), ...defaults]) {
    const p = validRecent(entry);
    if (p && !result.some(x => x.initialSeconds === p.initialSeconds && x.incrementSeconds === p.incrementSeconds)) result.push(p);
    if (result.length === 3) break;
  }
  return result;
}
export function rememberRecentTimeControl(owner: string, value: RecentTimeControl): void {
  const p = validRecent(value);
  if (!p) return;
  const old = loadRecentTimeControls(owner).filter(x => x.initialSeconds !== p.initialSeconds || x.incrementSeconds !== p.incrementSeconds);
  try { localStorage.setItem(recentKey(owner), JSON.stringify([p, ...old].slice(0, 3))); } catch { /* unavailable */ }
}
