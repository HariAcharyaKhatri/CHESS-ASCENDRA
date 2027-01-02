import { beforeEach, describe, expect, it } from 'vitest';
import { readBotDraft, saveBotDraft, replayBotDraft, readLocalBotHistory, saveLocalBotHistory, localBotHistoryMatch, type BotDraft } from '../utils/localBotGames';
const draft: BotDraft = { id: 'local-game-a', botId: 'local-test', color: 'b',
  moves: ['e2e4','e7e5'], timeIndex: 0, hints: false, takebacks: true,
  hintsUsed: 0, takebacksUsed: 0, whiteMs: 0, blackMs: 0, startedAt: '2027-01-01T00:00:00Z' };
beforeEach(() => localStorage.clear());
describe('offline bot saves', () => {
  it('restores only the owner’s legal unfinished game', () => {
    expect(saveBotDraft('alice', draft)).toBe(true);
    expect(readBotDraft('bob')).toBeNull();
    expect(replayBotDraft(readBotDraft('alice')!)?.history()).toEqual(['e4','e5']);
    expect(replayBotDraft({ ...draft, moves: ['e2e5'] })).toBeNull();
  });
  it('keeps unrated history owner-scoped and deduplicated', () => {
    const row = { id: 'local-game-a', status: 'completed', outcome: 'white_win',
      initialFen: 'start', moves: [{ uci: 'e2e4' }], totalPlies: 1 };
    saveLocalBotHistory('alice', row); saveLocalBotHistory('alice', row);
    expect(readLocalBotHistory('alice')).toHaveLength(1);
    expect(localBotHistoryMatch('bob', row.id)).toBeUndefined();
  });
});
