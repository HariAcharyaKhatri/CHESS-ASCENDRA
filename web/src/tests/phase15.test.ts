import { describe, expect, it, vi, beforeEach } from 'vitest';
import {
  buildCampaignMoveKey,
  formatCampaignRewardLabel,
  submitCampaignMove,
  listActiveCampaignMatches,
} from '../services/campaignClient';

describe('Phase 15 Web Authoritative Campaign Client', () => {
  beforeEach(() => {
    vi.restoreAllMocks();
  });

  it('builds stable idempotency keys and submits expectedPly without client bot moves', async () => {
    const fetchMock = vi.fn().mockResolvedValue({
      ok: true,
      text: async () =>
        JSON.stringify({
          duplicate: false,
          ply: 2,
          verificationLevel: 'server_authoritative',
          playerMove: { uci: 'e2e4', san: 'e4' },
          botMove: { uci: 'e7e5', san: 'e5' },
          match: {
            id: 'm1',
            botId: 'bot_mochi_100',
            mode: 'bot_campaign',
            playerColor: 'white',
            initialFen: 'start',
            currentFen: 'fen',
            pgn: '1. e4 e5',
            status: 'active',
            outcome: null,
            terminationReason: null,
            isRewardEligible: true,
            moves: [],
          },
        }),
    });
    vi.stubGlobal('fetch', fetchMock);

    const key = buildCampaignMoveKey('m1', 0, 'E2E4');
    const res = await submitCampaignMove({
      botId: 'bot_mochi_100',
      matchId: 'm1',
      uci: 'E2E4',
      expectedPly: 0,
      idempotencyKey: key,
    });
    expect(res.botMove?.uci).toBe('e7e5');
    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [, init] = fetchMock.mock.calls[0];
    const parsed = JSON.parse(init.body);
    expect(parsed).toEqual({ uci: 'e2e4', expectedPly: 0, idempotencyKey: key });
    expect(parsed.botMove).toBeUndefined();
  });

  it('loads active matches for resume after browser refresh', async () => {
    vi.stubGlobal(
      'fetch',
      vi.fn().mockResolvedValue({
        ok: true,
        text: async () => JSON.stringify({ matches: [{ id: 'resume-1', botId: 'bot_mochi_100', moves: [{ ply: 1, uci: 'e2e4', san: 'e4', fenAfter: 'x' }] }] }),
      }),
    );
    const list = await listActiveCampaignMatches();
    expect(list.matches).toHaveLength(1);
    expect(list.matches[0].id).toBe('resume-1');
  });

  it('labels custom FEN, practice, unverified, and server-verified rewards honestly', () => {
    expect(formatCampaignRewardLabel({ isCustomPosition: true })).toContain('Custom position');
    expect(formatCampaignRewardLabel({ isPracticeOnly: true })).toContain('Practice mode');
    expect(formatCampaignRewardLabel({ verificationLevel: 'client_replay_unverified' })).toContain('Unverified replay');
    expect(
      formatCampaignRewardLabel({ verificationLevel: 'server_authoritative', xp: 45, ap: 12 }),
    ).toBe('+45 XP · +12 AP (server-verified)');
  });
});
