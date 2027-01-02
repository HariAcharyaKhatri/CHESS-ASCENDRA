import { describe, expect, it } from 'vitest';
import { reviewPlayerSide } from '../chess/reviewSide';
describe('review player colour', () => {
  it('uses the guest’s colour in a local bot game', () => {
    expect(reviewPlayerSide({ id: 'local-game-1', participants: {
      white: { isAi: true }, black: { isAi: false },
    } }, null)).toBe('b');
    expect(reviewPlayerSide({ id: 'local-game-2', participants: {
      white: { isAi: false }, black: { isAi: true },
    } }, null)).toBe('w');
  });
  it('still uses authenticated server match identity', () => {
    expect(reviewPlayerSide({ id: 'remote', blackUserId: 'alice' }, { id: 'alice' })).toBe('b');
    expect(reviewPlayerSide({ id: 'remote', blackUserId: 'bob' }, { id: 'alice' })).toBe('w');
  });
});
