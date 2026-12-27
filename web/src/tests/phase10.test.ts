import { describe, expect, it } from 'vitest';
import { formatTerminationReason } from '../components/PostGameResultModal';
import { DEFAULT_GAMEPLAY_PREFS } from '../utils/gameplayPrefs';
import { suggestCountryFromLocale } from '../utils/countrySuggest';

describe('Phase 10 — Termination Copy, Gameplay Defaults & Country Suggestion', () => {
  it('formats raw backend termination enums into clear human-readable messages from player perspective', () => {
    expect(formatTerminationReason('resignation', 'white_win', 'black')).toBe('You resigned');
    expect(formatTerminationReason('resignation', 'white_win', 'white')).toBe('Your opponent resigned');
    expect(formatTerminationReason('timeout', 'black_win', 'white')).toBe('You lost on time');
    expect(formatTerminationReason('timeout', 'black_win', 'black')).toBe('You won on time');
    expect(formatTerminationReason('checkmate', 'white_win', 'white')).toBe('You won by checkmate');
    expect(formatTerminationReason('disconnect_timeout', 'black_win', 'black')).toBe('Opponent disconnected');
    expect(formatTerminationReason('disconnect_timeout', 'draw', 'white')).toBe('Draw by disconnection');
    expect(formatTerminationReason('seventy_five_move_rule', 'draw', 'white')).toBe('Draw by move rule');
    expect(formatTerminationReason('stalemate', 'draw', 'white')).toBe('Draw by stalemate');
    expect(formatTerminationReason('threefold_repetition', 'draw', 'black')).toBe('Draw by repetition');
    expect(formatTerminationReason('ai_engine_unavailable', 'aborted', 'black')).toBe('Game interrupted by server engine. No rating change.');
    expect(formatTerminationReason('ai_engine_timeout', 'aborted', 'white')).toBe('Game interrupted by server engine. No rating change.');
    expect(formatTerminationReason('aborted', 'aborted', 'white')).toBe('Game aborted. No rating change.');
    expect(formatTerminationReason('readiness_timeout', 'aborted', 'white')).toBe('Game aborted before play began');
    expect(formatTerminationReason('disconnect_abort', 'aborted', 'white')).toBe('Game aborted due to disconnection. No rating change.');
  });

  it('defaults board interaction to simultaneous Tap & Drag with single premoves and animations enabled', () => {
    expect(DEFAULT_GAMEPLAY_PREFS.interactionMode).toBe('both');
    expect(DEFAULT_GAMEPLAY_PREFS.enablePremoves).toBe(true);
    expect(DEFAULT_GAMEPLAY_PREFS.animateMoves).toBe(true);
    expect(DEFAULT_GAMEPLAY_PREFS.autoQueen).toBe(false);
  });

  it('suggests country safely from locale tag without throwing in jsdom', () => {
    const out = suggestCountryFromLocale();
    if (out !== null) {
      expect(out.code).toMatch(/^[A-Z]{2}$/);
      expect(out.name.length).toBeGreaterThan(1);
    }
  });
});
