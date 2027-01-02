import { describe, expect, it, beforeEach } from 'vitest';
import { earnedBotStars, readBotStars, saveBotStars } from '../utils/botStars';
describe('offline bot stars', () => {
  beforeEach(() => localStorage.clear());
  it('rewards wins according to actual assistance only', () => {
    expect(earnedBotStars(false, 0, 0)).toBe(0);
    expect(earnedBotStars(true, 0, 0)).toBe(3);
    expect(earnedBotStars(true, 1, 2)).toBe(2);
    expect(earnedBotStars(true, 2, 2)).toBe(1);
  });
  it('keeps best result per opponent and account', () => {
    saveBotStars('a', 'bot', 3); saveBotStars('a', 'bot', 1);
    saveBotStars('b', 'bot', 2);
    expect(readBotStars('a')).toEqual({bot: 3});
    expect(readBotStars('b')).toEqual({bot: 2});
  });
});
