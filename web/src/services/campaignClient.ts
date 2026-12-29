import { apiRequest } from './api';

export interface CampaignMoveResponse {
  duplicate: boolean;
  ply: number;
  receiptPly?: number;
  verificationLevel: string;
  playerMove?: { uci: string; san: string } | null;
  botMove?: { uci: string; san: string } | null;
  engineMeta?: { depth: number; nodes: number; elapsedMs: number; source: string } | null;
  completion?: {
    isPracticeOnly?: boolean;
    isCustomPosition?: boolean;
    verificationLevel?: string;
    xp?: number;
    ap?: number;
    nextBotUnlocked?: string | null;
    armyUnlocked?: boolean;
  } | null;
  match: {
    id: string;
    botId: string;
    mode: string;
    playerColor: 'white' | 'black';
    initialFen: string;
    currentFen: string;
    pgn: string;
    createdAt?: string;
    status: string;
    outcome: string | null;
    terminationReason: string | null;
    drawClaimReason?: string | null;
    isCustomPosition?: boolean;
    isRewardEligible: boolean;
    verificationLevel?: string;
    moves: Array<{ ply: number; uci: string; san: string; fenAfter: string }>;
  };
}

export function buildCampaignMoveKey(matchId: string, expectedPly: number, uci: string): string {
  return `web_${matchId}_p${expectedPly}_${uci.toLowerCase()}`;
}

export async function listActiveCampaignMatches(botId?: string) {
  const qs = botId ? `?botId=${encodeURIComponent(botId)}` : '';
  return apiRequest<{ matches: CampaignMoveResponse['match'][] }>(`/api/v1/bots/matches/active${qs}`);
}

export async function startCampaignMatch(params: {
  botId: string;
  mode: 'campaign' | 'practice';
  playerColor: 'white' | 'black';
  initialFen?: string;
}) {
  return apiRequest<{
    match: CampaignMoveResponse['match'];
    ply: number;
    verificationLevel: string;
    isCustomPosition: boolean;
    forcedPracticeOnly: boolean;
    openingBotMove: { uci: string; san: string } | null;
  }>(`/api/v1/bots/${encodeURIComponent(params.botId)}/matches`, {
    method: 'POST',
    body: {
      mode: params.mode,
      playerColor: params.playerColor,
      ...(params.initialFen?.trim() ? { initialFen: params.initialFen.trim() } : {}),
    },
  });
}

export async function submitCampaignMove(params: {
  botId: string;
  matchId: string;
  uci: string;
  expectedPly: number;
  idempotencyKey: string;
}) {
  return apiRequest<CampaignMoveResponse>(
    `/api/v1/bots/${encodeURIComponent(params.botId)}/matches/${encodeURIComponent(params.matchId)}/move`,
    {
      method: 'POST',
      body: {
        uci: params.uci.toLowerCase(),
        expectedPly: params.expectedPly,
        idempotencyKey: params.idempotencyKey,
      },
    },
  );
}

export async function getCampaignMatchSnapshot(botId: string, matchId: string) {
  return apiRequest<{ match: CampaignMoveResponse['match']; ply: number }>(
    `/api/v1/bots/${encodeURIComponent(botId)}/matches/${encodeURIComponent(matchId)}`,
  );
}

export async function resignCampaignMatch(botId: string, matchId: string) {
  return apiRequest<CampaignMoveResponse>(
    `/api/v1/bots/${encodeURIComponent(botId)}/matches/${encodeURIComponent(matchId)}/resign`,
    { method: 'POST', body: {} },
  );
}

export async function offerCampaignDraw(botId: string, matchId: string) {
  return apiRequest<{
    accepted: boolean;
    reason: string;
    completion: CampaignMoveResponse['completion'];
    match: CampaignMoveResponse['match'];
  }>(
    `/api/v1/bots/${encodeURIComponent(botId)}/matches/${encodeURIComponent(matchId)}/offer-draw`,
    { method: 'POST', body: {} },
  );
}

export function formatCampaignRewardLabel(params: {
  isCustomPosition?: boolean;
  isPracticeOnly?: boolean;
  verificationLevel?: string;
  xp?: number;
  ap?: number;
}): string {
  if (params.isCustomPosition || params.verificationLevel === 'custom_position_practice') {
    return 'Custom position — Practice only (0 XP / 0 AP / no Kingdom unlocks)';
  }
  if (params.isPracticeOnly) {
    return 'Practice mode — No rewards or unlocks';
  }
  if (params.verificationLevel === 'server_authoritative') {
    return `+${params.xp ?? 0} XP · +${params.ap ?? 0} AP (server-verified)`;
  }
  return 'Unverified replay — No trusted server rewards';
}

export async function claimCampaignDraw(botId:string,matchId:string) {
 return apiRequest<CampaignMoveResponse>(`/api/v1/bots/${encodeURIComponent(botId)}/matches/${encodeURIComponent(matchId)}/claim-draw`,{method:'POST',body:{}});
}
