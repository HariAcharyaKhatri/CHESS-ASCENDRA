// Best earned result per bot, scoped to the current local account.
export function earnedBotStars(won: boolean, hints: number, takebacks: number): number {
  if (!won) return 0;
  const assistance = hints + takebacks;
  return assistance === 0 ? 3 : assistance <= 3 ? 2 : 1;
}
const key = (owner: string) => 'ascendra:bot-stars:v1:' + owner;
export function readBotStars(owner: string): Record<string, number> {
  try { return JSON.parse(localStorage.getItem(key(owner)) || '{}'); } catch { return {}; }
}
export function saveBotStars(owner: string, botId: string, stars: number): void {
  if (stars < 1 || stars > 3) return;
  try {
    const data = readBotStars(owner);
    data[botId] = Math.max(data[botId] || 0, stars);
    localStorage.setItem(key(owner), JSON.stringify(data));
  } catch { /* Storage may be unavailable. */ }
}
