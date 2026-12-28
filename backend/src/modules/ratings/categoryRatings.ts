import type { TimeCategory } from '../../config/index.js';
import type { MatchRecord, UserRatingsMap } from '../../store/types.js';
import { createInitialRating, updateGlicko2, type Glicko2Rating } from './glicko2.js';

export const RATING_CATEGORIES = ['bullet', 'blitz', 'rapid', 'classical'] as const;
export const CATEGORY_RATING_SYSTEM = 'category_v2' as const;

/** FIDE-style estimated time for 40 moves per player. Client hints never choose a rating pool. */
export function classifyTimeControl(initialSeconds: number, incrementSeconds = 0): TimeCategory {
  const effective = initialSeconds + 40 * incrementSeconds;
  return effective < 180 ? 'bullet' : effective < 600 ? 'blitz' : effective < 3600 ? 'rapid' : 'classical';
}

/** Display the authoritative base time and increment, not a client-supplied label.
 * Standard whole/half/decimal-minute controls keep familiar notation. When a
 * minute fraction cannot be represented exactly in decimal, show seconds.
 */
export function canonicalTimeControlLabel(initialSeconds: number, incrementSeconds: number): string {
  const base = initialSeconds % 3 === 0 ? String(initialSeconds / 60) : `${initialSeconds}s`;
  return `${base}+${incrementSeconds}`;
}

/** Phase 11 clients used base time alone. Accept only their known stale hints, but derive the actual pool. */
export function legacyTimeCategory(initialSeconds: number): TimeCategory {
  return initialSeconds <= 120 ? 'bullet' : initialSeconds <= 300 ? 'blitz' :
    initialSeconds <= 900 ? 'rapid' : 'classical';
}

export interface CategoryRatingPoint {
  userId: string;
  matchId: string;
  timeCategory: TimeCategory;
  timestamp: string;
  rating: number;
  before: number;
  delta: number;
  outcome: 'win' | 'draw' | 'loss';
}
export interface CategoryRatingMigrationBackup {
  userId: string;
  original: UserRatingsMap;
  fallbackCategory?: TimeCategory;
  reconstructed: number;
}

const validRating = (r: Glicko2Rating | undefined): r is Glicko2Rating =>
  Boolean(r && Number.isFinite(r.rating) && r.rating >= 100 && Number.isFinite(r.rd) && r.rd > 0 &&
    Number.isFinite(r.volatility) && r.volatility > 0 && Number.isInteger(r.gamesPlayed) && r.gamesPlayed >= 0);

export function categoryRatingAfter(before: Glicko2Rating, opponent: Glicko2Rating, score: 0 | 0.5 | 1): Glicko2Rating {
  const after = updateGlicko2(before, opponent, score);
  return { ...after, peakRating: Math.max(before.peakRating ?? before.rating, before.rating, after.rating) };
}

export function scoreForMatch(match: MatchRecord, isWhite: boolean): 0 | 0.5 | 1 {
  return match.outcome === 'draw' ? 0.5 : match.outcome === (isWhite ? 'white_win' : 'black_win') ? 1 : 0;
}

/** Migrate only prior authoritative Phase11 settlements, not older category results already in the seeds.
 * Existing historical records and overall ledger are immutable. Replayed points are separate audit records.
 */
export function migrateCategoryRatings(
  ratings: Map<string, UserRatingsMap>,
  matches: Iterable<MatchRecord>,
): { backups: CategoryRatingMigrationBackup[]; points: CategoryRatingPoint[] } {
  const backups: CategoryRatingMigrationBackup[] = [];
  const byUser = new Map<string, CategoryRatingMigrationBackup>();
  const points: CategoryRatingPoint[] = [];
  for (const [uid, map] of ratings.entries()) {
    const b = { userId: uid, original: structuredClone(map), reconstructed: 0 };
    backups.push(b);
    byUser.set(uid, b);
    for (const cat of RATING_CATEGORIES) {
      if (!validRating(map[cat])) map[cat] = createInitialRating();
      else map[cat] = { ...map[cat] };
    }
  }
  const seen = new Set<string>();
  const phase11Known = new Set<string>();
  const relevant = [...matches]
    .filter(m => m.ratingSystem === 'overall_v1')
    .sort((a,b) => ((a.completedAt ?? a.createdAt).localeCompare(b.completedAt ?? b.createdAt)) || a.id.localeCompare(b.id));
  for (const m of relevant) {
    if (seen.has(m.id)) continue;
    seen.add(m.id);
    if (m.whiteUserId) phase11Known.add(m.whiteUserId);
    if (m.blackUserId) phase11Known.add(m.blackUserId);
    if (m.status !== 'completed' || m.ratingScope !== 'human_competitive' || m.fairPlayStatus !== 'clear' ||
        m.mode !== 'ranked_online' || m.isCustomPosition || !['white_win','black_win','draw'].includes(m.outcome ?? '') ||
        !Number.isFinite(m.initialSeconds) || m.initialSeconds <= 0 || !Number.isFinite(m.incrementSeconds) ||
        m.incrementSeconds < 0 || m.moves.length < 2) continue;
    const cat = classifyTimeControl(m.initialSeconds, m.incrementSeconds);
    const wId = m.whiteUserId, bId = m.blackUserId;
    const w = wId ? ratings.get(wId)?.[cat] : undefined;
    const b = bId ? ratings.get(bId)?.[cat] : undefined;
    const timestamp = m.completedAt ?? m.createdAt;
    const add = (uid: string, previous: Glicko2Rating, opponent: Glicko2Rating, score: 0|0.5|1) => {
      const after = categoryRatingAfter(previous, opponent, score);
      if (!validRating(after)) return;
      ratings.get(uid)![cat] = after;
      byUser.get(uid)!.reconstructed++;
      points.push({ userId: uid, matchId: m.id, timeCategory: cat, timestamp,
        rating: after.rating, before: previous.rating, delta: Math.round((after.rating - previous.rating) * 100) / 100,
        outcome: score === 1 ? 'win' : score === 0.5 ? 'draw' : 'loss' });
    };
    if (wId && bId && wId !== bId && w && b && m.verificationLevel === 'human_online_authoritative' &&
        Number.isFinite(m.ratingDeltaWhite) && Number.isFinite(m.ratingDeltaBlack)) {
      add(wId, w, b, scoreForMatch(m, true));
      add(bId, b, w, scoreForMatch(m, false));
    } else if (m.aiIdentityId && m.verificationLevel === 'server_authoritative' && Boolean(wId) !== Boolean(bId)) {
      // The fixed advertised bot rating at settlement is more reliable than current mutable roster settings.
      const humanWhite = Boolean(wId);
      const uid = humanWhite ? wId : bId;
      const human = humanWhite ? w : b;
      const fixedElo = humanWhite ? m.blackRatingBefore : m.whiteRatingBefore;
      const humanDelta = humanWhite ? m.ratingDeltaWhite : m.ratingDeltaBlack;
      if (uid && human && Number.isFinite(fixedElo) && fixedElo! >= 100 && Number.isFinite(humanDelta)) {
        const fixed = { rating: fixedElo!, rd: 140, volatility: 0.06, gamesPlayed: 0, provisional: false };
        add(uid, human, fixed, scoreForMatch(m, humanWhite));
      }
    }
  }
  // Missing legacy history: preserve a known noninitial overall rating in ONE category only
  // when no category has played games and no known Phase11 settlement can distinguish provenance.
  // Never copy overall into all four; never revive known invalidated/held results.
  for (const backup of backups) {
    const map = ratings.get(backup.userId)!;
    if (!phase11Known.has(backup.userId) && backup.reconstructed === 0 &&
        RATING_CATEGORIES.every(cat => map[cat].gamesPlayed === 0 && map[cat].rating === 1200) &&
        validRating(backup.original.overall) && backup.original.overall.gamesPlayed > 0) {
      map.rapid = { ...backup.original.overall };
      backup.fallbackCategory = 'rapid';
    }
  }
  return { backups, points };
}
