/** Local guest games have no account ID; use the recorded AI side instead. */
export function reviewPlayerSide(
  match: { id?: string; blackUserId?: string | null; participants?: {
    white?: { isAi?: boolean; id?: string | null }; black?: { isAi?: boolean; id?: string | null }
  } } | null,
  user: { id: string } | null | undefined,
): 'w' | 'b' {
  if (match?.id?.startsWith('local-game-'))
    return match.participants?.white?.isAi && !match.participants?.black?.isAi ? 'b' : 'w';
  return user && (match?.blackUserId ?? match?.participants?.black?.id) === user.id ? 'b' : 'w';
}
