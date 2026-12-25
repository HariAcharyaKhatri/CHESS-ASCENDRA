import { describe, expect, it } from 'vitest';
import { APP_THEMES, BOARD_THEMES, DEFAULT_UI_PREFS, normalizeUiPrefs, SOUND_PACKS } from '../utils/themeSystem';

describe('Phase 11 — Shared Themes, Boards, Sounds & Scope Rules', () => {
  it('defines all 6 official themes with unique IDs and distinct backgrounds', () => {
    const ids = APP_THEMES.map((t) => t.id);
    expect(ids).toEqual([
      'obsidian_emerald',
      'classic_olive',
      'midnight_blue',
      'royal_gold',
      'graphite',
      'ivory_light',
    ]);
    expect(new Set(APP_THEMES.map((t) => t.bg)).size).toBe(6);
    expect(APP_THEMES.filter((t) => t.isLight).map((t) => t.id)).toEqual(['ivory_light']);
  });

  it('provides independent board themes and sound packs with safe normalization', () => {
    expect(BOARD_THEMES.length).toBeGreaterThanOrEqual(6);
    expect(SOUND_PACKS.map((s) => s.id)).toEqual(['classic', 'wood', 'soft', 'silent']);
    const norm = normalizeUiPrefs({ appTheme: 'bad_id' as any, boardTheme: 'nope' as any, soundPack: 'boom' as any, animationSpeed: 99 });
    expect(norm.appTheme).toBe(DEFAULT_UI_PREFS.appTheme);
    expect(norm.boardTheme).toBe(DEFAULT_UI_PREFS.boardTheme);
    expect(norm.soundPack).toBe(DEFAULT_UI_PREFS.soundPack);
    expect(norm.animationSpeed).toBe(DEFAULT_UI_PREFS.animationSpeed);
  });
});
