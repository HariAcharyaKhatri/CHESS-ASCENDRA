type Mode = 'ranked' | 'casual';

function participant(match: any, side: 'white' | 'black') {
  return match?.[side + 'UserId'] ?? match?.[side + 'PlayerId'] ?? match?.participants?.[side]?.id;
}

export function rematchMode(match: any, owner: string | undefined): Mode | null {
  if (!owner || !match?.id || match.status !== 'completed' ||
      !['white_win', 'black_win', 'draw'].includes(match.outcome) ||
      ['pending_verification', 'flagged', 'invalidated'].includes(match.fairPlayStatus) ||
      (match.moves?.length ?? 0) < 2 || match.botId || !(Number(match.initialSeconds) > 0) ||
      (participant(match, 'white') !== owner && participant(match, 'black') !== owner)) return null;
  if (!['ranked_online', 'casual_online', 'friend_online'].includes(match.mode)) return null;
  return match.mode === 'ranked_online' ? 'ranked' : 'casual';
}

export function validateRematchResponse(response: any, previous: any, owner: string, mode: Mode) {
  if (response?.kind === 'requested') {
    const challenge = response.challenge;
    const other = participant(previous, 'white') === owner ? participant(previous, 'black') : participant(previous, 'white');
    if (!previous.aiIdentityId && challenge?.id && challenge.rematchOfMatchId === previous.id &&
        challenge.challengerId === owner && challenge.opponentId === other && other && other !== owner &&
        challenge.status === 'pending' && challenge.mode === mode &&
        challenge.initialSeconds === previous.initialSeconds && challenge.incrementSeconds === previous.incrementSeconds) {
      const remaining = Date.parse(challenge.expiresAt) - Number(challenge.serverTimestampMs);
      return { kind: 'requested' as const, waitMs: Number.isFinite(remaining) ? Math.max(0, Math.min(30_000, remaining)) : 30_000 };
    }
  } else if (response?.kind === 'matched') {
    const match = response.match;
    const nextOwnerSide = participant(previous, 'white') === owner ? 'black' : 'white';
    if (previous.aiIdentityId && match?.id && match.id !== previous.id && match.id === response.matchId &&
        ['waiting_for_players', 'active'].includes(match.status) && match.aiIdentityId === previous.aiIdentityId &&
        participant(match, nextOwnerSide) === owner && match.mode === (mode === 'ranked' ? 'ranked_online' : 'casual_online') &&
        match.initialSeconds === previous.initialSeconds && match.incrementSeconds === previous.incrementSeconds) {
      return { kind: 'matched' as const, match };
    }
  }
  throw new Error('Could not verify the rematch response. Check Social or retry.');
}
