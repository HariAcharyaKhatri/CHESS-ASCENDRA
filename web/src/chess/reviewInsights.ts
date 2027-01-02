import { getPlayerWinProbability, isValidScore } from './accuracyCore.mjs';
import type { FullReviewedPly } from '../services/reviewSync';

export interface ReviewBookmark {
  userId: string;
  matchId: string;
  ply: number; // 1-indexed main-line ply (> 0)
  moveLabel: string; // e.g. "18…Nf6" or "18.Nf3"
  flipped: boolean;
  totalPlies: number;
  accuracyVersion: string;
  reportLevel: 'normal' | 'full';
  updatedAt: number;
}

export interface TurningPoint {
  ply: number;
  moveNumber: number;
  side: 'w' | 'b';
  san: string;
  moveLabel: string;
  winLossPct: number;
  bestMoveSan: string | null;
}

const PREFIX = 'ascendra_review_bookmark_v1';
const LATEST_PREFIX = 'ascendra_review_latest_v1';

function bookmarkKey(userId: string, matchId: string): string {
  return `${PREFIX}:${userId}:${matchId}`;
}

function latestKey(userId: string): string {
  return `${LATEST_PREFIX}:${userId}`;
}

export function formatMoveNotation(moveNumber: number, side: 'w' | 'b', san: string): string {
  return side === 'w' ? `${moveNumber}.${san}` : `${moveNumber}…${san}`;
}

function isValidBookmark(raw: unknown, userId: string, matchId?: string): raw is ReviewBookmark {
  if (!raw || typeof raw !== 'object') return false;
  const b = raw as ReviewBookmark;
  if (b.userId !== userId) return false;
  if (typeof b.matchId !== 'string' || !b.matchId) return false;
  if (matchId && b.matchId !== matchId) return false;
  if (!Number.isInteger(b.ply) || b.ply <= 0) return false;
  if (!Number.isInteger(b.totalPlies) || b.totalPlies < b.ply) return false;
  if (typeof b.moveLabel !== 'string' || !b.moveLabel.trim()) return false;
  if (typeof b.flipped !== 'boolean') return false;
  if (typeof b.accuracyVersion !== 'string' || !b.accuracyVersion) return false;
  if (b.reportLevel !== 'normal' && b.reportLevel !== 'full') return false;
  if (!Number.isFinite(b.updatedAt)) return false;
  return true;
}

/**
 * Loads a scoped main-line review bookmark only when it matches the signed-in
 * player, game ID, and compatible report metadata.
 */
export function loadReviewBookmark(
  userId: string,
  matchId: string,
  expected?: {
    totalPlies: number;
    accuracyVersion: string;
    reportLevel: 'normal' | 'full';
    rows?: Pick<FullReviewedPly, 'ply' | 'moveNumber' | 'side' | 'san'>[];
  },
): ReviewBookmark | null {
  if (!userId || !matchId) return null;
  try {
    const raw = localStorage.getItem(bookmarkKey(userId, matchId));
    if (!raw) return null;
    const parsed = JSON.parse(raw);
    if (!isValidBookmark(parsed, userId, matchId)) {
      localStorage.removeItem(bookmarkKey(userId, matchId));
      return null;
    }
    if (expected) {
      if (
        parsed.totalPlies !== expected.totalPlies ||
        parsed.accuracyVersion !== expected.accuracyVersion ||
        parsed.reportLevel !== expected.reportLevel
      ) {
        return null;
      }
      if (expected.rows) {
        const row = expected.rows.find((r) => r.ply === parsed.ply);
        if (!row || formatMoveNotation(row.moveNumber, row.side, row.san) !== parsed.moveLabel) {
          return null;
        }
      }
    }
    return parsed;
  } catch {
    return null;
  }
}

export function loadLatestReviewBookmark(userId: string): ReviewBookmark | null {
  if (!userId) return null;
  try {
    const matchId = localStorage.getItem(latestKey(userId));
    if (!matchId) return null;
    return loadReviewBookmark(userId, matchId);
  } catch {
    return null;
  }
}

/**
 * Persists only the last main-line ply and orientation for a completed review.
 * Never stores chat, variations, or a second copy of PGN.
 */
export function saveReviewBookmark(bookmark: ReviewBookmark): void {
  if (!bookmark.userId || !bookmark.matchId || bookmark.ply <= 0) return;
  try {
    const clean: ReviewBookmark = {
      userId: bookmark.userId,
      matchId: bookmark.matchId,
      ply: bookmark.ply,
      moveLabel: bookmark.moveLabel,
      flipped: Boolean(bookmark.flipped),
      totalPlies: bookmark.totalPlies,
      accuracyVersion: bookmark.accuracyVersion,
      reportLevel: bookmark.reportLevel,
      updatedAt: bookmark.updatedAt,
    };
    localStorage.setItem(bookmarkKey(bookmark.userId, bookmark.matchId), JSON.stringify(clean));
    localStorage.setItem(latestKey(bookmark.userId), bookmark.matchId);
  } catch {
    // ignore storage errors
  }
}

export function clearReviewBookmark(userId: string, matchId: string): void {
  if (!userId || !matchId) return;
  try {
    localStorage.removeItem(bookmarkKey(userId, matchId));
    if (localStorage.getItem(latestKey(userId)) === matchId) {
      localStorage.removeItem(latestKey(userId));
    }
  } catch {
    // ignore storage errors
  }
}

/**
 * Finds the largest verified loss of winning chances (>= 10 pp) for the given
 * side (or either side when `side` is null). Skips forced moves and positions
 * lacking reliable pre/post engine scores. No extra engine pass required.
 */
export function findTurningPoint(
  rows: FullReviewedPly[],
  side: 'w' | 'b' | null,
  minLossPct = 10,
): TurningPoint | null {
  let best: TurningPoint | null = null;
  for (const row of rows) {
    if (side && row.side !== side) continue;
    if (row.label === 'forced' || row.label === 'book') continue;
    if (!isValidScore(row.evalBefore) || !isValidScore(row.evalAfter)) continue;
    if (!row.depth || row.depth <= 0) continue;

    const beforePct = getPlayerWinProbability(row.evalBefore, row.side);
    const afterPct = getPlayerWinProbability(row.evalAfter, row.side);
    if (!Number.isFinite(beforePct) || !Number.isFinite(afterPct)) continue;

    const loss = beforePct - afterPct;
    if (loss < minLossPct) continue;
    if (!best || loss > best.winLossPct) {
      best = {
        ply: row.ply,
        moveNumber: row.moveNumber,
        side: row.side,
        san: row.san,
        moveLabel: formatMoveNotation(row.moveNumber, row.side, row.san),
        winLossPct: Math.round(loss * 10) / 10,
        bestMoveSan: row.bestMoveSan || null,
      };
    }
  }
  return best;
}
