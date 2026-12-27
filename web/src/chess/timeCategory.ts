/** The server uses the same base + 40 × increment estimate per player. */
export const RATED_CATEGORIES = ['bullet', 'blitz', 'rapid', 'classical'] as const;
export type RatedCategory = typeof RATED_CATEGORIES[number];
export const CATEGORY_LABEL: Record<RatedCategory, string> = { bullet: 'Bullet', blitz: 'Blitz', rapid: 'Rapid', classical: 'Classical' };
export const validCategory = (value: unknown): value is RatedCategory => RATED_CATEGORIES.includes(value as RatedCategory);
export function classifyTimeControl(seconds: number, increment: number): RatedCategory {
  const duration = Math.max(0, seconds) + 40 * Math.max(0, increment);
  return duration < 180 ? 'bullet' : duration < 600 ? 'blitz' : duration < 3600 ? 'rapid' : 'classical';
}
export const matchModeIsRanked = (mode: unknown): boolean => mode === 'ranked' || mode === 'ranked_online';
export const matchModeLabel = (mode: unknown): string => matchModeIsRanked(mode) ? 'Ranked' : 'Casual';
export interface CategoryRating { rating: number; rd: number; gamesPlayed: number; provisional: boolean; }
export interface CategoryStats { games: number; wins: number; draws: number; losses: number; }
