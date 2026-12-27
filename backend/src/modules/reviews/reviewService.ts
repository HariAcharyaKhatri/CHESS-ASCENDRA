import crypto from 'node:crypto';
import { z } from 'zod';
import { accuracyInputSchema, ACCURACY_V4 } from './accuracyV4.js';

export const ACCURACY_FORMULA_VERSION = ACCURACY_V4;
export const CLASSIFICATION_FORMULA_VERSION = 'ascendra_tactical_v2';
export const WDL_MODEL_VERSION = 'stockfish_wdl_or_logistic_v1';

export type AnalysisLevel = 'normal' | 'full';
export type AnalysisJobStatus =
  | 'PENDING'
  | 'QUEUED'
  | 'PROCESSING'
  | 'PAUSED'
  | 'COMPLETED'
  | 'FAILED'
  | 'CANCELLED';

export type ReviewAccessMode = 'FREE' | 'REWARDED_AD' | 'PREMIUM' | 'FREE_FALLBACK';

/**
 * Future rewarded-advertisement review access policy.
 * Advertisements are strictly DISABLED right now — zero ad SDKs or permissions!
 */
export const DEFAULT_REVIEW_ACCESS_POLICY = {
  advertisementsEnabled: false,
  reviewAccessMode: 'FREE' as ReviewAccessMode,
  allowFreeReviewWhenAdUnavailable: true,
  freePermanentFeatures: [
    'match_results',
    'game_history',
    'pgn_view_copy_download',
    'final_board',
    'basic_manual_analysis',
    'normal_review',
    'rematch',
    'new_game',
  ],
} as const;

export function evaluateReviewAccessPolicy(params: {
  level: AnalysisLevel;
  alreadyEntitled: boolean;
  adAvailable?: boolean;
  adRewardVerified?: boolean;
  policy?: {
    advertisementsEnabled: boolean;
    reviewAccessMode: ReviewAccessMode;
    allowFreeReviewWhenAdUnavailable: boolean;
  };
}): { allowed: boolean; source: 'free_policy' | 'free_fallback' | 'rewarded_ad' | 'premium'; reason: string } {
  const policy = params.policy ?? DEFAULT_REVIEW_ACCESS_POLICY;
  if (params.level === 'normal' || params.alreadyEntitled) {
    return { allowed: true, source: 'free_policy', reason: 'Already unlocked or always free.' };
  }
  if (!policy.advertisementsEnabled || policy.reviewAccessMode === 'FREE') {
    return { allowed: true, source: 'free_policy', reason: 'Full Game Review is currently free.' };
  }
  if (policy.reviewAccessMode === 'REWARDED_AD') {
    if (params.adRewardVerified) {
      return { allowed: true, source: 'rewarded_ad', reason: 'Verified rewarded ad completion.' };
    }
    if (!params.adAvailable && policy.allowFreeReviewWhenAdUnavailable) {
      return { allowed: true, source: 'free_fallback', reason: 'Ad unavailable; free fallback granted.' };
    }
    return { allowed: false, source: 'rewarded_ad', reason: 'Rewarded ad required to unlock Full Review.' };
  }
  return { allowed: true, source: 'free_fallback', reason: 'Fallback free access.' };
}

export function computeCanonicalPgnHash(initialFen: string, uciMoves: string[]): string {
  const canonical = `${initialFen.trim()}|${uciMoves.map((m) => m.trim().toLowerCase()).join(' ')}`;
  return crypto.createHash('sha256').update(canonical).digest('hex');
}

const reviewUciSchema = z.string().regex(/^[a-h][1-8][a-h][1-8][qrbn]?$/);
export const moveAlternativeSchema = z.object({
  uci: reviewUciSchema,
  san: z.string().min(1).max(12),
  evalWhiteCp: z.number().int().min(-30000).max(30000),
  pvUci: z.array(reviewUciSchema).max(16).default([]),
  depth: z.number().int().min(1).max(80).nullable().optional(),
  mateInWhite: z.number().int().min(-200).max(200).nullable().optional(),
}).refine(a => a.pvUci.length === 0 || a.pvUci[0] === a.uci, { message: 'PV must start with the scored move' });

export const compactPositionSchema = z.object({
  ply: z.number().int().min(1).max(600),
  moveNumber: z.number().int().min(1).max(300),
  side: z.enum(['w', 'b']),
  playedUci: z.string().min(4).max(5),
  playedSan: z.string().min(1).max(12),
  bestUci: z.string().min(4).max(5).nullable().optional(),
  bestSan: z.string().min(1).max(12).nullable().optional(),
  depth: z.number().int().min(0).max(80).nullable().optional(),
  selDepth: z.number().int().min(0).max(120).nullable().optional(),
  nodes: z.number().int().min(0).max(500_000_000).nullable().optional(),
  timeMs: z.number().int().min(0).max(600_000).nullable().optional(),
  evalBeforeCp: z.number().int().min(-30000).max(30000),
  evalAfterCp: z.number().int().min(-30000).max(30000),
  mateScore: z.number().int().min(-200).max(200).nullable().optional(),
  pvSan: z.array(z.string().max(12)).max(12).optional().default([]),
  alternatives: z.array(moveAlternativeSchema).max(3).refine(a => new Set(a.map(x => x.uci)).size === a.length, { message: 'Alternative roots must be distinct' }).optional(),
  wdl: z
    .object({
      white: z.number().min(0).max(100),
      draw: z.number().min(0).max(100),
      black: z.number().min(0).max(100),
    })
    .refine((w) => Math.abs(w.white + w.draw + w.black - 100) <= 1.5, {
      message: 'WDL probabilities must sum to ~100%',
    })
    .nullable()
    .optional(),
  classification: z.string().min(1).max(24),
  accuracy: z.number().min(0).max(100).nullable().optional(),
  accuracyInput: accuracyInputSchema.optional(),
  isCritical: z.boolean().optional().default(false),
});

export const submitReviewSchema = z.object({
  pgnHash: z.string().min(32).max(128),
  analysisLevel: z.enum(['normal', 'full']),
  engineName: z.string().min(1).max(64),
  engineVersion: z.string().min(1).max(64),
  nnueNetworkId: z.string().max(128).nullable().optional(),
  requestedTargetDepth: z.number().int().min(1).max(64).nullable().optional(),
  actualMinDepth: z.number().int().min(0).max(80).nullable().optional(),
  actualMaxDepth: z.number().int().min(0).max(80).nullable().optional(),
  actualAvgDepth: z.number().min(0).max(80).nullable().optional(),
  actualMedianDepth: z.number().min(0).max(80).nullable().optional(),
  totalNodes: z.number().int().min(0).nullable().optional(),
  totalDurationMs: z.number().int().min(0).nullable().optional(),
  threads: z.number().int().min(1).max(32).nullable().optional(),
  hashMb: z.number().int().min(1).max(4096).nullable().optional(),
  multipv: z.number().int().min(1).max(10).nullable().optional(),
  accuracyFormulaVersion: z.string().min(1).max(64),
  classificationFormulaVersion: z.string().min(1).max(64),
  wdlModelVersion: z.string().min(1).max(64),
  executionEnv: z.string().min(1).max(64),
  whiteAccuracy: z.number().min(0).max(100).nullable().optional(),
  blackAccuracy: z.number().min(0).max(100).nullable().optional(),
  whitePerformanceEstimate: z.record(z.string(), z.unknown()).nullable().optional(),
  blackPerformanceEstimate: z.record(z.string(), z.unknown()).nullable().optional(),
  openingName: z.string().max(120).nullable().optional(),
  ecoCode: z.string().max(12).nullable().optional(),
  summaryCounts: z.record(z.string(), z.unknown()).optional().default({}),
  positions: z.array(compactPositionSchema).max(600),
});

export interface StoredGameReviewRecord {
  id: string;
  matchId: string;
  pgnHash: string;
  analysisLevel: AnalysisLevel;
  engineName: string;
  engineVersion: string;
  nnueNetworkId: string | null;
  requestedTargetDepth: number | null;
  actualMinDepth: number | null;
  actualMaxDepth: number | null;
  actualAvgDepth: number | null;
  actualMedianDepth: number | null;
  totalNodes: number | null;
  totalDurationMs: number | null;
  threads: number | null;
  hashMb: number | null;
  multipv: number | null;
  accuracyFormulaVersion: string;
  classificationFormulaVersion: string;
  wdlModelVersion: string;
  executionEnv: string;
  provenance: 'on_device' | 'server_worker' | 'verified' | 'unverified';
  verificationStatus: 'verified' | 'unverified' | 'rejected';
  completionStatus: 'partial' | 'completed' | 'failed';
  whiteAccuracy: number | null;
  blackAccuracy: number | null;
  whitePerformanceEstimate: Record<string, unknown> | null;
  blackPerformanceEstimate: Record<string, unknown> | null;
  openingName: string | null;
  ecoCode: string | null;
  summaryCounts: Record<string, unknown>;
  positions: Array<z.infer<typeof compactPositionSchema>>;
  submittedByUserId: string | null;
  createdAt: string;
  completedAt: string | null;
}

export interface AnalysisJobRecord {
  id: string;
  matchId: string;
  pgnHash: string;
  analysisLevel: AnalysisLevel;
  priority: number;
  status: AnalysisJobStatus;
  workerIdentity: string | null;
  leaseExpiresAt: string | null;
  attemptCount: number;
  maxAttempts: number;
  progressPct: number;
  completedPositions: number;
  totalPositions: number;
  lastCheckpoint: number;
  failureReason: string | null;
  retryAt: string | null;
  requestedByUserId: string | null;
  createdAt: string;
  updatedAt: string;
}

/**
 * Selects the preferred completed review for cache-first retrieval:
 * verified > unverified, full > normal, higher actualAvgDepth > lower.
 */
export function pickPreferredReview(reviews: StoredGameReviewRecord[]): StoredGameReviewRecord | null {
  const completed = reviews.filter((r) => r.completionStatus === 'completed' && r.verificationStatus !== 'rejected');
  if (completed.length === 0) return null;
  return [...completed].reverse().sort((a, b) => {
    const provRank = (r: StoredGameReviewRecord) => (r.verificationStatus === 'verified' ? 2 : 1);
    if (provRank(a) !== provRank(b)) return provRank(b) - provRank(a);
    const levelRank = (r: StoredGameReviewRecord) => (r.analysisLevel === 'full' ? 2 : 1);
    if (levelRank(a) !== levelRank(b)) return levelRank(b) - levelRank(a);
    const depthDiff = (b.actualAvgDepth ?? 0) - (a.actualAvgDepth ?? 0);
    if (depthDiff) return depthDiff;
    const completionTime = (r: StoredGameReviewRecord) => Date.parse(r.completedAt ?? r.createdAt) || 0;
    const timeDiff = completionTime(b) - completionTime(a);
    if (timeDiff) return timeDiff;
    const createdDiff = (Date.parse(b.createdAt) || 0) - (Date.parse(a.createdAt) || 0);
    if (createdDiff) return createdDiff;
    const richness = (r: StoredGameReviewRecord) => (r.positions ?? []).reduce((n,p)=>n+(p.alternatives?.length ?? 0),0);
    return richness(b) - richness(a); // exact tie: reverse() prefers newest insertion

  })[0];
}

/**
 * Returns true if `candidate` is strictly allowed to supersede `existing`.
 * Never replaces a completed Full Review with Normal, partial, failed, or lower-trust data.
 */
export function canSupersedeReview(
  existing: StoredGameReviewRecord | null,
  candidate: {
    analysisLevel: AnalysisLevel;
    actualAvgDepth: number | null;
    verificationStatus: 'verified' | 'unverified' | 'rejected';
    completionStatus: 'partial' | 'completed' | 'failed';
  },
): boolean {
  if (candidate.completionStatus !== 'completed' || candidate.verificationStatus === 'rejected') {
    return false;
  }
  if (!existing) return true;
  if (existing.verificationStatus === 'verified' && candidate.verificationStatus !== 'verified') {
    return false;
  }
  if (existing.analysisLevel === 'full' && candidate.analysisLevel === 'normal') {
    return false;
  }
  if (candidate.verificationStatus === 'verified' && existing.verificationStatus !== 'verified') return true;
  if (
    existing.analysisLevel === candidate.analysisLevel &&
    existing.actualAvgDepth !== null &&
    candidate.actualAvgDepth !== null &&
    candidate.actualAvgDepth < existing.actualAvgDepth
  ) {
    return false;
  }
  return true;
}
