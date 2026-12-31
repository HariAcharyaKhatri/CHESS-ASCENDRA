import { ACCURACY_V4, accuracyEvidenceValid, roundAccuracy } from '../modules/reviews/accuracyV4.js';
import { SHARED_ENV, sharedCacheMatches } from '../modules/reviews/sharedReview.js';
import { assertEmailNotReserved, assertNoEmailChangeInProgress } from '../admin/emailReservation.js';
import { effectiveArmyIds, effectiveKingdomIds, effectiveKingdomUnlocked, ownerEntitlements, manualArmyOwned, manualKingdomUnlocked, kingdomEnabled, kingdomArmyAvailable, kingdomChanging, aiOpponentChanging, getAdminRemoteConfig, grantedRelics } from '../admin/adminOpsState.js';
import { assertFeature, assertNotOwner, assertPlayerAllowed, playerRestricted, assertNoAdminPairConflict } from '../admin/playerAccess.js';
import crypto from 'node:crypto';
import type { AppConfig, TimeCategory } from '../config/index.js';
import {
  generatePasswordResetToken,
  generatePlayerCode,
  generateRoomCode,
  hashPassword,
  hashResetToken,
  validateUsername,
  verifyPassword,
} from '../auth/authService.js';
import { calculatePlayerLevel, computeBotReward, computeOnlineReward } from '../modules/economy/economyService.js';
import { captureOnlineRewardTier, economyWithOnlineRewardTier } from '../modules/economy/onlineRewardPolicy.js';
import { createInitialRating } from '../modules/ratings/glicko2.js';
import { CATEGORY_RATING_SYSTEM, RATING_CATEGORIES, categoryRatingAfter, canonicalTimeControlLabel, classifyTimeControl, scoreForMatch, type CategoryRatingPoint, type CategoryRatingMigrationBackup } from '../modules/ratings/categoryRatings.js';
import { evaluateArmyUnlock, evaluateOnlineGate, resolveAetherionTitles } from '../modules/armies/unlockEvaluator.js';
import { replayAndValidateMoves, validateAndApplyMove, adjudicateTimeout, validateFenString, isStandardStartFen, STANDARD_START_FEN, countPositionRepetitions, getHalfmoveClock } from '../modules/chess/chessRules.js';
import { selectBotMove } from '../modules/chess/botEngine.js';
import { formatMatchPgn, recoverMoveHistory } from '../modules/chess/matchPgn.js';
import type { BotMoveTelemetry } from '../modules/chess/botEngine.js';
import { screenMatchForFairPlay } from '../modules/fairplay/fairPlayEngine.js';
import {
  generateAiPopulation,
  type AiIdentityRecord,
  type AiRatingHistoryRecord,
} from '../modules/ai/aiPopulation.js';
import { getCountryByCode, isValidCountryCode } from '../modules/ai/countryCatalog.js';
import {
  canSupersedeReview,
  computeCanonicalPgnHash,
  pickPreferredReview,
  type AnalysisJobRecord,
  type AnalysisLevel,
  type StoredGameReviewRecord,
} from '../modules/reviews/reviewService.js';
import {
  loadLegalCatalog,
  PILOT_AI_HANDLES,
  type AccountDeletionRequestRecord,
  type LegalAcceptanceRecord,
} from '../modules/legal/legalService.js';
import type {
  AppealRecord,
  ApTransactionRecord,
  ArmyOwnershipRecord,
  AuditLogRecord,
  BotMoveIdempotencyRecord,
  BotProgressRecord,
  FriendChallengeRecord,
  FriendRequestRecord,
  InvestigationRecord,
  MatchMode,
  MatchRecord,
  NotificationRecord,
  OnlineProgressionRecord,
  PasswordResetTokenRecord,
  PrivateRoomRecord,
  ProfileRecord,
  ReportRecord,
  RewardClaimRecord,
  SanctionRecord,
  TournamentRecord,
  UserRatingsMap,
  UserRecord,
  UserRole,
  VerificationLevel,
  XpTransactionRecord,
} from './types.js';

const START_FEN = STANDARD_START_FEN;

/** Generate an unused short identifier before mutating any store records. */
function allocateUniqueCode(generate: () => string, exists: (code: string) => boolean): string {
  for (let attempt = 0; attempt < 32; attempt++) {
    const code = generate();
    if (!exists(code)) return code;
  }
  throw new DomainError(503, 'Could not allocate a unique code. Please retry.', 'CODE_ALLOCATION_FAILED');
}

function hashFingerprint(parts: unknown): string {
  return crypto.createHash('sha256').update(JSON.stringify(parts)).digest('hex');
}

function scopedClaimKey(userId: string, operation: string, resourceId: string, idempotencyKey: string): string {
  return `${userId}:${operation}:${resourceId}:${idempotencyKey}`;
}

function deriveOutcomeFromReplay(
  replay: ReturnType<typeof replayAndValidateMoves>,
  terminationReason: string,
  playerColor: 'white' | 'black',
): { ok: true; result: 'win' | 'draw' | 'loss'; outcome: 'white_win' | 'black_win' | 'draw' } | { ok: false; code: string; message: string } {
  if (terminationReason === 'checkmate') {
    if (!replay.isCheckmate) {
      return { ok: false, code: 'INVALID_TERMINATION', message: 'Claimed checkmate does not match validated board position' };
    }
    const turnToMove = replay.finalFen.split(' ')[1]; // Side to move is checkmated!
    const winnerColor = turnToMove === 'w' ? 'black' : 'white';
    const outcome = winnerColor === 'white' ? 'white_win' : 'black_win';
    const result = winnerColor === playerColor ? 'win' : 'loss';
    return { ok: true, result, outcome };
  }
  if (terminationReason === 'stalemate') {
    if (!replay.isStalemate) return { ok: false, code: 'INVALID_TERMINATION', message: 'Position is not stalemate' };
    return { ok: true, result: 'draw', outcome: 'draw' };
  }
  if (terminationReason === 'insufficient_material') {
    if (!replay.isInsufficientMaterial) return { ok: false, code: 'INVALID_TERMINATION', message: 'Position has sufficient material' };
    return { ok: true, result: 'draw', outcome: 'draw' };
  }
  if (terminationReason === 'threefold_repetition') {
    if (!replay.isThreefoldRepetition) return { ok: false, code: 'INVALID_TERMINATION', message: 'Position is not a threefold repetition' };
    return { ok: true, result: 'draw', outcome: 'draw' };
  }
  if (terminationReason === 'fivefold_repetition') {
    if (!replay.isFivefoldRepetition) return { ok: false, code: 'INVALID_TERMINATION', message: 'Position is not a fivefold repetition' };
    return { ok: true, result: 'draw', outcome: 'draw' };
  }
  if (terminationReason === 'fifty_move_rule') {
    if (!replay.isFiftyMoveRule) return { ok: false, code: 'INVALID_TERMINATION', message: 'Fifty-move rule threshold not reached' };
    return { ok: true, result: 'draw', outcome: 'draw' };
  }
  if (terminationReason === 'seventy_five_move_rule') {
    if (!replay.isSeventyFiveMoveRule) return { ok: false, code: 'INVALID_TERMINATION', message: 'Seventy-five-move rule threshold not reached' };
    return { ok: true, result: 'draw', outcome: 'draw' };
  }
  return { ok: false, code: 'UNSUPPORTED_TERMINATION', message: 'Termination cannot be verified from board state' };
}

export class DomainError extends Error {
  constructor(
    public readonly statusCode: number,
    message: string,
    public readonly code?: string,
  ) {
    super(message);
  }
}

/**
 * Complete authoritative state store supporting full transactional semantics
 * (used for local dev when PostgreSQL/Redis are unavailable and for automated tests).
 */
export class AscendraStore {
  public readonly users = new Map<string, UserRecord>();
  public readonly profiles = new Map<string, ProfileRecord>();
  public readonly ratings = new Map<string, UserRatingsMap>();
  public readonly categoryRatingMigrationBackups = new Map<string, CategoryRatingMigrationBackup>();
  public readonly migratedCategoryRatingPoints: CategoryRatingPoint[] = [];
  public readonly onlineProgression = new Map<string, OnlineProgressionRecord>();
  public readonly botProgress = new Map<string, Map<string, BotProgressRecord>>();
  public readonly armyOwnership = new Map<string, Map<string, ArmyOwnershipRecord>>();
  public readonly aetherionCompletedPaths = new Map<string, Set<'conquest' | 'currency' | 'veteran'>>();
  public readonly userTitles = new Map<string, Array<{ code: string; label: string; revoked: boolean }>>();
  public readonly matches = new Map<string, MatchRecord>();
  // Transient transport fence, never loaded/saved as account or match data.
  public readonly pendingOnlineSettlements = new Set<string>();
  public readonly pendingOnlineCreations = new Set<string>();
  public readonly onlineSettlementInFlight = new Map<string, Promise<void>>();
  public readonly botMoveIdempotency = new Map<string, BotMoveIdempotencyRecord>();
  public readonly xpTransactions: XpTransactionRecord[] = [];
  public readonly apTransactions: ApTransactionRecord[] = [];
  public readonly rewardClaims = new Map<string, RewardClaimRecord>();
  public readonly friendRequests = new Map<string, FriendRequestRecord>();
  public readonly friendChallenges = new Map<string, FriendChallengeRecord>();
  public readonly friendships = new Map<string, Set<string>>();
  public readonly blocks = new Map<string, Set<string>>();
  public readonly privateRooms = new Map<string, PrivateRoomRecord>();
  public readonly passwordResetTokens = new Map<string, PasswordResetTokenRecord>();
  public readonly reports = new Map<string, ReportRecord>();
  public readonly investigations = new Map<string, InvestigationRecord>();
  public readonly sanctions = new Map<string, SanctionRecord>();
  public readonly appeals = new Map<string, AppealRecord>();
  public readonly tournaments = new Map<string, TournamentRecord>();
  public readonly notifications = new Map<string, NotificationRecord[]>();
  public readonly auditLogs: AuditLogRecord[] = [];
  public readonly onlinePresence = new Set<string>();
  public readonly presenceHeartbeatMs = new Map<string, number>();
  public readonly reconnectingPresence = new Map<string, number>();
  public readonly lastSeenAtMs = new Map<string, number>();
  public readonly challengeCooldowns = new Map<string, number>();
  public readonly userAbortHistory = new Map<string, number[]>();
  public readonly abortedMatchIdsToDelete = new Set<string>();
  public readonly aiIdentities = new Map<string, AiIdentityRecord>();
  public readonly aiRatingHistory: AiRatingHistoryRecord[] = [];
  public readonly gameReviews = new Map<string, StoredGameReviewRecord>();
  // Staged rows are serialized by persistence, but never served before that write succeeds.
  public readonly pendingSharedReviews = new Set<string>();
  public readonly analysisJobs = new Map<string, AnalysisJobRecord>();
  public readonly reviewEntitlements = new Map<string, { userId: string; matchId: string; accessLevel: AnalysisLevel; source: string; grantedAt: string }>();
  public readonly legalAcceptances: LegalAcceptanceRecord[] = [];
  public readonly accountDeletionRequests: AccountDeletionRequestRecord[] = [];
  public emitToUser?: (userId: string, event: string, payload: unknown) => void;
  public onMatchAborted?: (matchId: string) => void;
  /** Realtime transports must revoke old sockets synchronously when credentials change. */
  public onCredentialVersionChanged?: (userId: string) => void;

  public logLifecycle(event: string, data: Record<string, unknown> = {}) {
    if (process.env.NODE_ENV === 'test') return;
    const safe: Record<string, unknown> = { ts: new Date().toISOString(), event };
    for (const [k, v] of Object.entries(data)) {
      if (/token|password|secret|authorization/i.test(k)) continue;
      safe[k] = v;
    }
    console.info('[AscendraLifecycle]', JSON.stringify(safe));
  }

  public getDisconnectGraceSeconds(timeCategory: TimeCategory | 'untimed', initialSeconds: number): number {
    if (initialSeconds >= 600) return 120;
    if (timeCategory === 'bullet') return 10;
    if (timeCategory === 'blitz') return 20;
    if (timeCategory === 'rapid') return 30;
    return 60;
  }

  public onlineDisconnectGraceSeconds(match: MatchRecord): number {
    return match.initialSeconds >= 600 ? 120 :
      (match.disconnectGraceSeconds ?? this.getDisconnectGraceSeconds(match.timeCategory, match.initialSeconds));
  }

  /** Shared deadline policy for socket and REST paths. Caller publishes result. */
  public settleOnlineDeadline(match: MatchRecord, now = Date.now()):
    { match: MatchRecord; abortInfo?: NonNullable<ReturnType<AscendraStore['abortOnlineMatch']>> } | null {
    if (match.status !== 'active' || ((!match.whiteUserId || !match.blackUserId) && !this.isOnlineAiMatch(match))) return null;
    const graceMs = this.onlineDisconnectGraceSeconds(match) * 1000;
    const whiteDeadline = match.disconnectedWhiteAtMs != null ? match.disconnectedWhiteAtMs + graceMs : Infinity;
    const blackDeadline = match.disconnectedBlackAtMs != null ? match.disconnectedBlackAtMs + graceMs : Infinity;
    const disconnectDeadline = Math.min(whiteDeadline, blackDeadline);
    const clockDeadline = match.initialSeconds > 0 && match.lastMoveAtMs != null
      ? match.lastMoveAtMs + (match.currentFen.split(' ')[1] === 'w' ? match.whiteTimeMs : match.blackTimeMs)
      : Infinity;
    if (Math.min(disconnectDeadline, clockDeadline) > now) return null;
    const abort = (by: string | null) => {
      const abortInfo = this.abortOnlineMatch(match.id, 'disconnect_abort', by);
      return abortInfo ? {match, abortInfo} : null;
    };
    // Honor the earliest decisive deadline. If both disconnected before the
    // first deadline, the outcome is a mutual abort (not a flag win).
    const bothOfflineAt = Math.max(match.disconnectedWhiteAtMs ?? Infinity, match.disconnectedBlackAtMs ?? Infinity);
    if (bothOfflineAt <= Math.min(clockDeadline, disconnectDeadline)) return abort(null);
    if (clockDeadline <= disconnectDeadline) {
      const check = this.claimOnlineTimeout(match.id, now);
      if (!check.timedOut) return null;
      return {match: check.match, ...(check.abortInfo ? {abortInfo:check.abortInfo} : {})};
    }
    const whiteExpired = whiteDeadline <= blackDeadline;
    const by = whiteExpired ? match.whiteUserId : match.blackUserId;
    if (match.moves.length < 2 || !by) return abort(by);
    this.finalizeOnlineMatch(match, whiteExpired ? 'black_win' : 'white_win', 'disconnect_timeout');
    return {match};
  }
  public areUsersBlocked(a: string, b: string): boolean {
    return Boolean(this.blocks.get(a)?.has(b) || this.blocks.get(b)?.has(a));
  }

  public assertHumanMatchAvailable(a: string, b: string): void {
    if (a === b) throw new DomainError(400, 'Cannot play against yourself');
    if (this.users.get(a)?.status !== 'active' || this.users.get(b)?.status !== 'active') {
      throw new DomainError(403, 'One of the players is unavailable', 'ACCOUNT_UNAVAILABLE');
    }
    if (this.areUsersBlocked(a, b)) {
      throw new DomainError(403, 'Cannot play against this player', 'USER_BLOCKED');
    }
    this.assertNoPendingOnlineSettlement(a);
    this.assertNoPendingOnlineSettlement(b);
    if (this.getActiveCompetitiveMatchForUser(a) || this.getActiveCompetitiveMatchForUser(b)) {
      throw new DomainError(409, 'One of the players already has an active or waiting match', 'ALREADY_IN_MATCH');
    }
  }

  public hasPendingOnlineSettlement(userId: string): boolean {
    for (const id of this.pendingOnlineSettlements) {
      const match = this.matches.get(id);
      if (match && (match.whiteUserId === userId || match.blackUserId === userId)) return true;
    }
    return false;
  }

  public assertNoPendingOnlineSettlement(userId: string): void {
    if (this.hasPendingOnlineSettlement(userId)) {
      throw new DomainError(409, 'Your previous match result is still being saved. Please retry shortly.', 'MATCH_SETTLING');
    }
  }

  // Includes ranked, casual, and friend matches; single-human campaign/practice games do not count.
  public getActiveCompetitiveMatchForUser(userId: string): MatchRecord | null {
    for (const m of this.matches.values()) {
      if ((!m.whiteUserId || !m.blackUserId) && !this.isOnlineAiMatch(m)) continue;
      if (m.status !== 'active' && m.status !== 'waiting_for_players') continue;
      if (m.whiteUserId === userId || m.blackUserId === userId) return m;
    }
    return null;
  }

  constructor(public readonly config: AppConfig) {
    this.config={...config,registry:structuredClone(config.registry),gates:structuredClone(config.gates)};
    this.seedInitialTournament();
    this.seedAiPopulation();
  }

  public seedAiPopulation(count = 220) {
    // Include already seeded expanded rosters in the flag correction, but do
    // not add or rename arbitrary/custom identities or reset any match stats.
    const existingCount = [...this.aiIdentities.values()].reduce((max, ai) => {
      const match = /^ai_(\d{4})$/.exec(ai.handle);
      return match ? Math.max(max, Number(match[1])) : max;
    }, count);
    const generated = generateAiPopulation(existingCount);
    const canonicalIds = new Set<string>();
    for (const [index, ai] of generated.entries()) {
      const current = this.aiIdentities.get(ai.id);
      if (!current) {
        if (index >= Math.max(200, Math.min(2000, count))) continue;
        this.aiIdentities.set(ai.id, ai);
        canonicalIds.add(ai.id);
      } else if (current.handle === ai.handle && current.displayName === ai.displayName) {
        // Correct only the fictional country metadata for known roster IDs.
        current.countryCode = ai.countryCode;
        current.countryFlag = ai.countryFlag;
        canonicalIds.add(ai.id);
      }
    }
    for (const match of this.matches.values()) {
      if (!match.aiIdentityId || !canonicalIds.has(match.aiIdentityId)) continue;
      const ai = this.aiIdentities.get(match.aiIdentityId)!;
      if (match.playerColor === 'white') match.blackCountryCode = ai.countryCode;
      if (match.playerColor === 'black') match.whiteCountryCode = ai.countryCode;
    }
  }

  private seedInitialTournament() {
    const id = 'tourn_season_1_blitz';
    this.tournaments.set(id, {
      id,
      name: 'Ascendra Season 1 Blitz Arena',
      format: 'arena',
      visibility: 'seasonal',
      timeCategory: 'blitz',
      timeControlLabel: '3+2',
      maxPlayers: 128,
      status: 'upcoming',
      participants: [],
      createdAt: new Date().toISOString(),
    });
  }

  public getBotById(botId: string) {
    return this.config.registry.bots.find((b) => b.id === botId) ?? null;
  }

  public getBotByArmyId(armyId: string) {
    return this.config.registry.bots.find((b) => b.armyId === armyId) ?? null;
  }

  public upgradeGuest(userId: string, params: { username: string; email: string; passwordHash: string; countryCode?: string }): UserRecord {
    const user = this.users.get(userId);
    if (!user || !user.isGuest || user.status !== 'active') {
      throw new DomainError(409, 'Only an active guest session can be upgraded', 'NOT_ACTIVE_GUEST');
    }
    const check = validateUsername(params.username);
    if (!check.valid) throw new DomainError(400, check.error ?? 'Invalid username', 'INVALID_USERNAME');
    if (params.countryCode !== undefined && !isValidCountryCode(params.countryCode)) {
      throw new DomainError(400, 'Unsupported country code', 'INVALID_COUNTRY_CODE');
    }
    const email = params.email.trim().toLowerCase();
    assertEmailNotReserved(this,email,userId);
    for (const other of this.users.values()) {
      if (other.id === userId) continue;
      if (other.username.toLowerCase() === check.normalized.toLowerCase()) {
        throw new DomainError(409, 'Username already taken', 'USERNAME_EXISTS');
      }
      if (other.email?.toLowerCase() === email) {
        throw new DomainError(409, 'Email already registered', 'EMAIL_EXISTS');
      }
    }
    const profile = this.profiles.get(userId)!;
    if (params.countryCode !== undefined) profile.countryCode = getCountryByCode(params.countryCode).code;
    if (profile.displayName === user.username) profile.displayName = check.normalized;
    user.username = check.normalized;
    user.email = email;
    user.passwordHash = params.passwordHash;
    user.isGuest = false;
    user.emailVerified = false;
    user.tokenVersion = (user.tokenVersion ?? 1) + 1;
    this.onCredentialVersionChanged?.(user.id);
    user.passwordChangedAt = new Date().toISOString();
    return user;
  }

  public createUser(params: {
    username: string;
    email?: string | null;
    password?: string | null;
    passwordHashOverride?: string | null;
    isGuest?: boolean;
    role?: UserRole;
    countryCode?: string;
    initialRating?: number;
  }): UserRecord {
    const check = validateUsername(params.username);
    if (!check.valid && !params.isGuest) {
      throw new DomainError(400, check.error ?? 'Invalid username', 'INVALID_USERNAME');
    }
    if (params.countryCode !== undefined && !isValidCountryCode(params.countryCode)) {
      throw new DomainError(400, 'Unsupported country code', 'INVALID_COUNTRY_CODE');
    }
    const normalizedUsername = params.username.trim();
    assertEmailNotReserved(this,params.email);
    const usedPlayerCodes = new Set<string>();
    for (const u of this.users.values()) {
      usedPlayerCodes.add(u.playerCode.toUpperCase());
      if (u.username.toLowerCase() === normalizedUsername.toLowerCase()) {
        throw new DomainError(409, 'Username already taken', 'USERNAME_EXISTS');
      }
      if (params.email && u.email && u.email.toLowerCase() === params.email.toLowerCase()) {
        throw new DomainError(409, 'Email already registered', 'EMAIL_EXISTS');
      }
    }

    const id = crypto.randomUUID();
    const user: UserRecord = {
      id,
      playerCode: allocateUniqueCode(generatePlayerCode, code => usedPlayerCodes.has(code)),
      username: normalizedUsername,
      email: params.email?.trim().toLowerCase() ?? null,
      passwordHash: params.passwordHashOverride ?? (params.password ? hashPassword(params.password) : null),
      isGuest: Boolean(params.isGuest),
      role: params.role ?? 'player',
      status: 'active',
      tokenVersion: 1,
      emailVerified: false,
      passwordChangedAt: null,
      createdAt: new Date().toISOString(),
    };
    this.users.set(id, user);

    this.profiles.set(id, {
      userId: id,
      displayName: normalizedUsername,
      totalXp: 0,
      playerLevel: 1,
      apBalance: 0,
      puzzleRating: 1200,
      highestDefeatedBotElo: 0,
      equippedArmyId: 'standard',
      onlineVisualMode: 'classic',
      favoriteArmyIds: new Set<string>(),
      countryCode: getCountryByCode(params.countryCode).code,
      favoriteOpening: '',
      preferredTheme: 'standard',
      privacySettings: { showCountry: true, showRecentGames: true, allowChallenges: true },
      aiPracticeRatings: {
        bullet: createInitialRating(),
        blitz: createInitialRating(),
        rapid: createInitialRating(),
        classical: createInitialRating(),
      },
    });

    this.ratings.set(id, {
      bullet: createInitialRating(params.initialRating ?? 1200),
      blitz: createInitialRating(params.initialRating ?? 1200),
      rapid: createInitialRating(params.initialRating ?? 1200),
      classical: createInitialRating(params.initialRating ?? 1200),
    });

    this.onlineProgression.set(id, {
      totalRecordedGames: 0,
      verifiedRankedGames: 0,
      verifiedRankedWins: 0,
      draws: 0,
      losses: 0,
      abortedGames: 0,
      invalidatedGames: 0,
      pendingVerificationGames: 0,
    });

    // Sequential campaign starts strictly at Mochi (100 ELO)
    const botMap = new Map<string, BotProgressRecord>();
    this.config.registry.bots.forEach((bot, idx) => {
      botMap.set(bot.id, {
        botId: bot.id,
        unlocked: idx === 0,
        defeatedOnce: false,
        conquestWins: 0,
        rewardEligibleWinsPostOwnership: 0,
        drawCount: 0,
        lossCount: 0,
        practiceGames: 0,
        bestPerformance: null,
      });
    });
    this.botProgress.set(id, botMap);
    this.armyOwnership.set(id, new Map());
    this.aetherionCompletedPaths.set(id, new Set());
    this.userTitles.set(id, []);
    this.friendships.set(id, new Set());
    this.blocks.set(id, new Set());
    this.notifications.set(id, []);

    return user;
  }

  public getCategoryRating(userId: string, category: TimeCategory): UserRatingsMap[TimeCategory] {
    const map = this.ratings.get(userId);
    if (!map) throw new DomainError(404, 'Rating not found');
    return map[category];
  }

  /** Legacy read-only compatibility endpoint alias. Never use this in rating calculations. */
  public getOverallRating(userId: string): NonNullable<UserRatingsMap['overall']> {
    return this.getCategoryRating(userId, 'rapid');
  }

  private matchRatingCategory(match: MatchRecord): TimeCategory | 'untimed' {
    return match.ratingSystem === 'overall_v1' && match.timeCategory !== 'untimed'
      ? classifyTimeControl(match.initialSeconds, match.incrementSeconds) : match.timeCategory;
  }

  /** Actual completed online games, independent of whether they earned rating.
   * Server-recorded human/AI matches and explicitly tagged historical AI fallback
   * records are counted. The legacy fallback subtotal is informational only: the
   * moves were client-reported, not server-authoritative, and do not grant Elo.
   * Generic practice/offline replays (including newer unverified uploads) are excluded.
   */
  public getOnlineStatsForUser(userId: string) {
    const empty = () => ({ games: 0, wins: 0, draws: 0, losses: 0 });
    const onlineStats = empty();
    const onlineStatsByCategory = { bullet: empty(), blitz: empty(), rapid: empty(), classical: empty() };
    const sideStats = { white: empty(), black: empty() };
    let legacyUnverifiedGames = 0;
    for (const m of this.matches.values()) {
      if (m.status !== 'completed' || m.fairPlayStatus === 'invalidated' ||
          m.isCustomPosition || m.timeCategory === 'untimed' || m.terminationReason === 'aborted' ||
          (m.whiteUserId !== userId && m.blackUserId !== userId) ||
          (m.outcome !== 'white_win' && m.outcome !== 'black_win' && m.outcome !== 'draw')) continue;
      const onlineMode = m.mode === 'ranked_online' || m.mode === 'casual_online' || m.mode === 'friend_online';
      const human = onlineMode && Boolean(m.whiteUserId && m.blackUserId && m.whiteUserId !== m.blackUserId && !m.aiIdentityId && !m.botId &&
          (m.verificationLevel === undefined || m.verificationLevel === 'standard' || m.verificationLevel === 'human_online_authoritative'));
      const ai = this.isOnlineAiMatch(m);
      // Before server-authoritative online AI, clients recorded their fallback
      // matches as bot_practice. Old eligible online fallback records carried
      // ai_competitive, not today's unrated replay scope. Both tags, one actual
      // human participant, and a consistent side distinguish these from offline
      // computer games. Never use this predicate in settlement/leaderboards.
      const legacyFallback = m.mode === 'bot_practice' && m.matchClassification === 'HUMAN_VS_AI_FALLBACK' &&
          m.ratingScope === 'ai_competitive' && !m.ratingSystem && Boolean(m.aiIdentityId) && !m.botId &&
          Boolean(m.whiteUserId) !== Boolean(m.blackUserId) &&
          (!m.playerColor || m.playerColor === (m.whiteUserId ? 'white' : 'black')) &&
          (m.verificationLevel == null || m.verificationLevel === 'standard' || m.verificationLevel === 'client_replay_unverified');
      if (!human && !ai && !legacyFallback) continue;
      if (!Number.isFinite(m.initialSeconds) || m.initialSeconds <= 0 || !Number.isFinite(m.incrementSeconds) || m.incrementSeconds < 0) continue;
      const cat = classifyTimeControl(m.initialSeconds, m.incrementSeconds);
      const side = m.whiteUserId === userId ? 'white' : 'black';
      const result = m.outcome === 'draw' ? 'draws' : m.outcome === (side === 'white' ? 'white_win' : 'black_win') ? 'wins' : 'losses';
      if (legacyFallback) legacyUnverifiedGames++;
      for (const stats of [onlineStats, onlineStatsByCategory[cat], sideStats[side]]) {
        stats.games++;
        stats[result]++;
      }
    }
    return {onlineStats, onlineStatsByCategory, sideStats, legacyUnverifiedGames};
  }

  public getCompetitiveStats(userId: string, category?: TimeCategory) {
    let wins = 0, draws = 0, losses = 0;
    const replayed = new Set(this.migratedCategoryRatingPoints.filter(p => p.userId === userId).map(p => p.matchId));
    for (const m of this.matches.values()) {
      if (m.status !== 'completed' ||
          (m.whiteUserId !== userId && m.blackUserId !== userId)) continue;
      const delta = m.whiteUserId === userId ? m.ratingDeltaWhite : m.ratingDeltaBlack;
      const legacyHumanRated = !m.ratingSystem && m.mode === 'ranked_online' && m.whiteUserId && m.blackUserId &&
          m.fairPlayStatus === 'clear' && delta != null;
      if (m.ratingScope !== 'human_competitive' && !legacyHumanRated) continue;
      if (category && this.matchRatingCategory(m) !== category) continue;
      if (m.ratingSystem === 'overall_v1' && !replayed.has(m.id)) continue;
      if (m.outcome === 'draw') draws++;
      else if (m.outcome === (m.whiteUserId === userId ? 'white_win' : 'black_win')) wins++;
      else if (m.outcome === 'white_win' || m.outcome === 'black_win') losses++;
    }
    return { games: wins + draws + losses, wins, draws, losses };
  }

  public getCompetitiveStatsByCategory(userId: string) {
    return Object.fromEntries(RATING_CATEGORIES.map(cat => [cat, this.getCompetitiveStats(userId, cat)])) as Record<TimeCategory, ReturnType<AscendraStore['getCompetitiveStats']>>;
  }

  public getHighestRatings(userId: string): Record<TimeCategory, number> {
    const map = this.ratings.get(userId);
    if (!map) throw new DomainError(404, 'Rating not found');
    const peaks = Object.fromEntries(RATING_CATEGORIES.map(cat => [cat, Math.max(map[cat].rating, map[cat].peakRating ?? map[cat].rating)])) as Record<TimeCategory, number>;
    for (const m of this.matches.values()) {
      if (m.status !== 'completed' || !m.ratingSystem && m.mode !== 'ranked_online' ||
          m.ratingSystem === 'overall_v1' || m.timeCategory === 'untimed' ||
          (m.whiteUserId !== userId && m.blackUserId !== userId)) continue;
      const white = m.whiteUserId === userId;
      const delta = white ? m.ratingDeltaWhite : m.ratingDeltaBlack;
      if (m.ratingScope !== 'human_competitive' && !(m.mode === 'ranked_online' && m.whiteUserId && m.blackUserId && delta != null && m.fairPlayStatus === 'clear')) continue;
      const before = white ? m.whiteRatingBefore : m.blackRatingBefore;
      const after = white ? m.whiteRatingAfter : m.blackRatingAfter;
      peaks[m.timeCategory] = Math.max(peaks[m.timeCategory], before ?? 0, after ?? 0);
    }
    for (const p of this.migratedCategoryRatingPoints) {
      if (p.userId === userId && this.matches.get(p.matchId)?.status === 'completed') peaks[p.timeCategory] = Math.max(peaks[p.timeCategory], p.before, p.rating);
    }
    for (const cat of RATING_CATEGORIES) peaks[cat] = Math.round(peaks[cat]);
    return peaks;
  }

  public getUserSummary(userId: string) {
    const user = this.users.get(userId);
    const profile = this.profiles.get(userId);
    const ratings = this.ratings.get(userId);
    const online = this.onlineProgression.get(userId);
    if (!user || !profile || !ratings || !online) {
      throw new DomainError(404, 'User not found');
    }
    const publicRatings = { bullet: ratings.bullet, blitz: ratings.blitz, rapid: ratings.rapid, classical: ratings.classical };
    const legacyRapid = publicRatings.rapid;
    const ownership = this.armyOwnership.get(userId)!;
    const ownedArmyIds = [...new Set([...ownership.values()].filter((a) => !a.revoked).map((a) => a.armyId).concat(effectiveArmyIds(this, userId)))];
    const winRateInfo =
      online.verifiedRankedGames > 0
        ? Math.round((online.verifiedRankedWins / online.verifiedRankedGames) * 1000) / 10
        : 0;
    const presence = this.getPresence(userId, userId);
    const prefs = (profile.preferences ?? {}) as Record<string, unknown>;
    return {
      id: user.id,
      playerCode: user.playerCode,
      username: user.username,
      email: user.email,
      isGuest: user.isGuest,
      role: user.role,
      status: user.status,
      createdAt: user.createdAt,
      online: presence.online,
      presenceStatus: presence.status,
      lastSeenAt: presence.lastSeenAt,
      profile: {
        displayName: profile.displayName,
        firstName: typeof prefs.firstName === 'string' ? prefs.firstName : '',
        lastName: typeof prefs.lastName === 'string' ? prefs.lastName : '',
        location: typeof prefs.location === 'string' ? prefs.location : '',
        totalXp: profile.totalXp,
        playerLevel: profile.playerLevel,
        apBalance: profile.apBalance,
        puzzleRating: profile.puzzleRating,
        highestDefeatedBotElo: profile.highestDefeatedBotElo,
        equippedArmyId: profile.equippedArmyId,
        onlineVisualMode: profile.onlineVisualMode,
        favoriteArmyIds: [...profile.favoriteArmyIds],
        countryCode: profile.countryCode ?? 'UN',
        countryFlag: getCountryByCode(profile.countryCode).flag,
        favoriteOpening: profile.favoriteOpening ?? '',
        preferredTheme: profile.preferredTheme ?? 'standard',
        bio: profile.bio ?? '',
        avatarVersion: profile.avatarVersion ?? 0,
        avatarUrl: (profile.avatarVersion ?? 0) > 0 ? `/api/v1/profiles/${user.id}/avatar?size=master&v=${profile.avatarVersion}` : null,
        privacySettings: {
          showCountry: profile.privacySettings?.showCountry !== false,
          showRecentGames: profile.privacySettings?.showRecentGames !== false,
          allowChallenges: profile.privacySettings?.allowChallenges !== false,
          showOnlineStatus: profile.privacySettings?.showOnlineStatus !== false,
          allowFriendRequests: profile.privacySettings?.allowFriendRequests !== false,
          friendsListVisibility: profile.privacySettings?.friendsListVisibility ?? 'everyone',
          gameChatScope: profile.privacySettings?.gameChatScope ?? 'everyone',
        },
        preferences: profile.preferences ?? {},
        // Deprecated compatibility fields are aliases, not active AI ratings.
        aiPracticeRatings: publicRatings,
      },
      ratings: { ...publicRatings, overall: legacyRapid },
      highestRatings: this.getHighestRatings(userId),
      competitiveStatsByCategory: this.getCompetitiveStatsByCategory(userId),
      ratingSystem: CATEGORY_RATING_SYSTEM,
      competitiveStats: this.getCompetitiveStats(userId),
      ...this.getOnlineStatsForUser(userId),
      onlineProgression: {
        ...online,
        informationalWinRatePercent: winRateInfo,
      },
      ownedArmyIds,
      ownerEntitlements: ownerEntitlements(this,userId), // private authenticated account DTO only
      grantedRelics: grantedRelics(this,userId),
      titles: (this.userTitles.get(userId) ?? []).filter((t) => !t.revoked),
    };
  }

  public creditXp(userId: string, amount: number, reason: string, matchId: string | null) {
    const profile = this.profiles.get(userId);
    if (!profile) throw new DomainError(404, 'Profile not found');
    const intAmount = Math.trunc(amount);
    if (intAmount === 0) return;
    profile.totalXp = Math.max(0, profile.totalXp + intAmount);
    profile.playerLevel = calculatePlayerLevel(profile.totalXp, this.config.economy.levelCurve.baseStepXp);
    this.xpTransactions.push({
      id: crypto.randomUUID(),
      userId,
      amount: intAmount,
      reason,
      matchId,
      createdAt: new Date().toISOString(),
    });
  }

  public mutateAp(userId: string, delta: number, reason: string, matchId: string | null): number {
    const profile = this.profiles.get(userId);
    if (!profile) throw new DomainError(404, 'Profile not found');
    const intDelta = Math.trunc(delta);
    const nextBalance = profile.apBalance + intDelta;
    if (nextBalance < 0) {
      throw new DomainError(400, 'Insufficient Ascendra Points', 'INSUFFICIENT_AP');
    }
    profile.apBalance = nextBalance;
    this.apTransactions.push({
      id: crypto.randomUUID(),
      userId,
      amount: intDelta,
      balanceAfter: nextBalance,
      reason,
      matchId,
      createdAt: new Date().toISOString(),
    });
    return nextBalance;
  }

  public logAudit(
    actorUserId: string | null,
    action: string,
    entityType: string,
    entityId: string,
    details: Record<string, unknown>,
  ) {
    this.auditLogs.push({
      id: crypto.randomUUID(),
      actorUserId,
      action,
      entityType,
      entityId,
      details,
      createdAt: new Date().toISOString(),
    });
  }

  public pushNotification(userId: string, type: string, title: string, body: string) {
    const list = this.notifications.get(userId);
    if (!list) return;
    list.unshift({
      id: crypto.randomUUID(),
      userId,
      type,
      title,
      body,
      read: false,
      createdAt: new Date().toISOString(),
    });
    if (list.length > 100) list.length = 100;
  }

  public getSnapshot(userId: string) {
    const user = this.users.get(userId);
    const profile = this.profiles.get(userId);
    const online = this.onlineProgression.get(userId);
    const botMap = this.botProgress.get(userId);
    const ownership = this.armyOwnership.get(userId);
    if (!user || !profile || !online || !botMap || !ownership) {
      throw new DomainError(404, 'User not found');
    }
    const reachedBotIds = new Set<string>(effectiveKingdomIds(this, userId));
    const botConquestWins: Record<string, number> = {};
    for (const [botId, rec] of botMap.entries()) {
      if (rec.unlocked) reachedBotIds.add(botId);
      botConquestWins[botId] = rec.conquestWins;
    }
    const ownedArmyIds = new Set<string>(effectiveArmyIds(this, userId));
    for (const [armyId, rec] of ownership.entries()) {
      if (!rec.revoked) ownedArmyIds.add(armyId);
    }
    return {
      verifiedRankedGames: online.verifiedRankedGames,
      verifiedRankedWins: online.verifiedRankedWins,
      apBalance: profile.apBalance,
      fairPlayClean: user.status === 'active',
      reachedBotIds,
      botConquestWins,
      ownedArmyIds,
    };
  }

  public listBotsForUser(userId: string) {
    const botMap = this.botProgress.get(userId);
    const online = this.onlineProgression.get(userId);
    const ownership = this.armyOwnership.get(userId);
    if (!botMap || !online || !ownership) throw new DomainError(404, 'User not found');

    const owner = ownerEntitlements(this,userId);
    return this.config.registry.bots.map((bot) => {
      const progress = botMap.get(bot.id)!;
      const gate = evaluateOnlineGate(bot, this.config.gates, online.verifiedRankedGames);
      const owned = ownership.get(bot.armyId);
      const manuallyUnlocked = manualKingdomUnlocked(this, userId, bot.id);
      const manuallyOwned = manualArmyOwned(this, userId, bot.armyId);
      const available=kingdomEnabled(this,bot.id);
      return {
        ...bot,
        enabled:available,
        armyAvailable:kingdomArmyAvailable(this,bot.id),
        progress: {
          unlocked: progress.unlocked || manuallyUnlocked || Boolean(owner),
          earnedUnlocked: progress.unlocked,
          ownerUnlock: Boolean(owner),
          manualUnlock: manuallyUnlocked,
          defeatedOnce: progress.defeatedOnce,
          conquestWins: progress.conquestWins,
          drawCount: progress.drawCount,
          lossCount: progress.lossCount,
          practiceGames: progress.practiceGames,
          bestPerformance: progress.bestPerformance,
          armyOwned: Boolean(owned && !owned.revoked) || manuallyOwned || Boolean(owner),
          earnedArmyOwned: Boolean(owned && !owned.revoked),
          ownerArmyGrant: Boolean(owner),
          manualArmyGrant: manuallyOwned,
        },
        gate,
        playModeAllowed: available && (progress.unlocked || manuallyUnlocked || Boolean(owner))
          ? gate.isGateSatisfied
            ? 'campaign_and_practice'
            : 'practice_only'
          : 'locked',
      };
    });
  }

  public listArmiesForUser(userId: string) {
    const snapshot = this.getSnapshot(userId);
    const profile = this.profiles.get(userId)!;
    const ownership = this.armyOwnership.get(userId)!;
    const owner = ownerEntitlements(this,userId);
    return this.config.registry.bots.map((bot) => {
      const evalResult = evaluateArmyUnlock(bot, this.config.gates, snapshot);
      const armyAvailable=kingdomArmyAvailable(this,bot.id);
      if(!armyAvailable){evalResult.conquest.eligible=false;evalResult.currency.eligible=false;evalResult.veteran.eligible=false;evalResult.canUnlockAnyPath=false;}
      const completedPaths = bot.isFinalBoss ? [...(this.aetherionCompletedPaths.get(userId) ?? [])] : [];
      if (bot.isFinalBoss) {
        if (completedPaths.includes('conquest')) evalResult.conquest.eligible = false;
        if (completedPaths.includes('currency')) evalResult.currency.eligible = false;
        if (completedPaths.includes('veteran')) evalResult.veteran.eligible = false;
        evalResult.canUnlockAnyPath = evalResult.conquest.eligible || evalResult.currency.eligible || evalResult.veteran.eligible;
      }
      const ownedRecord = ownership.get(bot.armyId);
      const manuallyOwned = manualArmyOwned(this, userId, bot.armyId);
      return {
        armyId: bot.armyId,
        armyName: bot.armyName,
        kingName: bot.kingName,
        botId: bot.id,
        targetElo: bot.targetElo,
        difficultyTier: bot.difficultyTier,
        pieceDirectory: bot.assets.pieceDirectory,
        available:armyAvailable,
        owned: Boolean(ownedRecord && !ownedRecord.revoked) || manuallyOwned || Boolean(owner),
        ownerEntitlement:Boolean(owner),
        manualGrant: manuallyOwned,
        ownershipDetails: ownedRecord && !ownedRecord.revoked ? ownedRecord : null,
        equipped: profile.equippedArmyId === bot.armyId,
        favorite: profile.favoriteArmyIds.has(bot.armyId),
        completedPaths,
        unlockEvaluation: evalResult,
      };
    });
  }

  private grantArmyOwnership(
    userId: string,
    armyId: string,
    path: 'conquest' | 'currency' | 'veteran',
  ) {
    const ownership = this.armyOwnership.get(userId)!;
    const bot = this.getBotByArmyId(armyId);
    if (!bot) throw new DomainError(404, 'Army not found');

    if (bot.isFinalBoss) {
      const paths = this.aetherionCompletedPaths.get(userId)!;
      paths.add(path);
      const titles = resolveAetherionTitles(paths, this.config.gates);
      const existing = this.userTitles.get(userId)!;
      for (const t of titles) {
        if (!existing.some((e) => e.code === t.code && !e.revoked)) {
          existing.push({ ...t, revoked: false });
        }
      }
    }

    const existingOwned = ownership.get(armyId);
    if (!existingOwned || existingOwned.revoked) {
      ownership.set(armyId, {
        armyId,
        unlockPath: path,
        acquiredAt: new Date().toISOString(),
        revoked: false,
        revokedReason: null,
      });
      this.pushNotification(
        userId,
        'army_unlocked',
        `Army Unlocked: ${bot.armyName}`,
        `You unlocked ${bot.armyName} via the ${path} path.`,
      );
      this.logAudit(userId, 'army_unlocked', 'army', armyId, { path });
    }
  }

  /**
   * Unlocks an army using Ascendra Points.
   * NEVER marks the bot as defeated or skips campaign opponents!
   */
  public unlockArmyByCurrency(userId: string, armyId: string, idempotencyKey?: string) {
    const key = idempotencyKey ? scopedClaimKey(userId, 'army_unlock', armyId, idempotencyKey) : null;
    const fingerprint = hashFingerprint({ userId, armyId, op: 'army_unlock' });
    if (key && this.rewardClaims.has(key)) {
      const existing = this.rewardClaims.get(key)!;
      if (existing.userId !== userId || (existing.requestFingerprint && existing.requestFingerprint !== fingerprint)) {
        throw new DomainError(409, 'Idempotency key already used for a different request', 'IDEMPOTENCY_KEY_REUSE');
      }
      return { duplicate: true, balanceAfter: this.profiles.get(userId)!.apBalance, claim: existing };
    }
    const bot = this.getBotByArmyId(armyId);
    if (!bot) throw new DomainError(404, 'Army not found');
    if (!kingdomArmyAvailable(this,bot.id) || kingdomChanging(this,bot.id)) throw new DomainError(409,'Army is temporarily unavailable for new unlocks','ARMY_UNAVAILABLE');
    const snapshot = this.getSnapshot(userId);
    // Aetherion's independent paths award distinct titles even when the
    // army was earned by another path. Each path can be claimed only once.
    if (snapshot.ownedArmyIds.has(armyId) &&
        (!bot.isFinalBoss || this.aetherionCompletedPaths.get(userId)?.has('currency'))) {
      throw new DomainError(409, 'Army already owned', 'ALREADY_OWNED');
    }
    const evaluation = evaluateArmyUnlock(bot, this.config.gates, snapshot);
    if (!snapshot.fairPlayClean) {
      throw new DomainError(403, 'Account is not in good Fair Play standing', 'FAIR_PLAY_BLOCKED');
    }
    if (!evaluation.gate.isGateSatisfied) {
      throw new DomainError(
        403,
        `Requires ${evaluation.gate.remainingOnlineGames} more verified ranked online games.`,
        'ONLINE_GATE_LOCKED',
      );
    }
    if (!evaluation.currency.eligible) {
      throw new DomainError(400, 'Insufficient Ascendra Points', 'INSUFFICIENT_AP');
    }

    const balanceAfter = this.mutateAp(userId, -bot.pointsPrice, `unlock_army_${armyId}`, null);
    this.grantArmyOwnership(userId, armyId, 'currency');

    const storedKey = key ?? scopedClaimKey(userId, 'army_unlock', armyId, crypto.randomUUID());
    const claim: RewardClaimRecord = {
      id: crypto.randomUUID(),
      idempotencyKey: storedKey,
      requestFingerprint: fingerprint,
      userId,
      matchId: null,
      claimType: 'army_currency_unlock',
      xpAmount: 0,
      apAmount: -bot.pointsPrice,
      armyId,
      status: 'granted',
      createdAt: new Date().toISOString(),
    };
    this.rewardClaims.set(storedKey, claim);
    return { duplicate: false, balanceAfter, claim };
  }

  /**
   * Unlocks an army via cumulative Veteran ranked games & wins (ZERO percentage win rate!).
   * NEVER skips campaign opponents!
   */
  public unlockArmyByVeteran(userId: string, armyId: string) {
    const bot = this.getBotByArmyId(armyId);
    if (!bot) throw new DomainError(404, 'Army not found');
    if (!kingdomArmyAvailable(this,bot.id) || kingdomChanging(this,bot.id)) throw new DomainError(409,'Army is temporarily unavailable for new unlocks','ARMY_UNAVAILABLE');
    const snapshot = this.getSnapshot(userId);
    if (snapshot.ownedArmyIds.has(armyId) &&
        (!bot.isFinalBoss || this.aetherionCompletedPaths.get(userId)?.has('veteran'))) {
      throw new DomainError(409, 'Army already owned', 'ALREADY_OWNED');
    }
    const evaluation = evaluateArmyUnlock(bot, this.config.gates, snapshot);
    if (!snapshot.fairPlayClean) {
      throw new DomainError(403, 'Account is not in good Fair Play standing', 'FAIR_PLAY_BLOCKED');
    }
    if (!evaluation.veteran.eligible) {
      throw new DomainError(
        403,
        `Requires ${bot.veteranGamesRequired} verified ranked games and ${bot.veteranWinsRequired} verified ranked wins.`,
        'VETERAN_REQUIREMENTS_NOT_MET',
      );
    }
    this.grantArmyOwnership(userId, armyId, 'veteran');
    return { unlocked: true, armyId, path: 'veteran' };
  }

  public static readonly MAX_ACTIVE_BOT_MATCHES_PER_USER = 3;
  public static readonly BOT_MATCH_IDLE_EXPIRY_MS = 24 * 60 * 60 * 1000;
  public static readonly BOT_MOVE_IDEMPOTENCY_TTL_MS = 30 * 24 * 60 * 60 * 1000;

  public expireIdleBotMatches(nowMs = Date.now(), maxIdleMs = AscendraStore.BOT_MATCH_IDLE_EXPIRY_MS): number {
    let expired = 0;
    for (const m of this.matches.values()) {
      if (!m.botId || m.status !== 'active') continue;
      const last = m.lastMoveAtMs ?? Date.parse(m.createdAt);
      if (Number.isFinite(last) && nowMs - last >= maxIdleMs) {
        m.status = 'aborted';
        m.outcome = 'aborted';
        m.terminationReason = 'idle_expired';
        m.isRewardEligible = false;
        m.completedAt = new Date(nowMs).toISOString();
        expired += 1;
      }
    }
    if (expired > 0) this.pruneBotMoveIdempotency(nowMs);
    return expired;
  }

  public pruneBotMoveIdempotency(nowMs = Date.now()): number {
    let removed = 0;
    for (const [k, rec] of this.botMoveIdempotency.entries()) {
      const ts = Date.parse(rec.createdAt);
      if (
        !this.matches.has(rec.matchId) ||
        (Number.isFinite(ts) && nowMs - ts >= AscendraStore.BOT_MOVE_IDEMPOTENCY_TTL_MS)
      ) {
        this.botMoveIdempotency.delete(k);
        removed += 1;
      }
    }
    return removed;
  }

  public listActiveBotMatches(userId: string, botId?: string): MatchRecord[] {
    this.expireIdleBotMatches();
    const out: MatchRecord[] = [];
    for (const m of this.matches.values()) {
      if (!m.botId || m.status !== 'active') continue;
      if (m.whiteUserId !== userId && m.blackUserId !== userId) continue;
      if (botId && m.botId !== botId) continue;
      out.push(m);
    }
    return out.sort((a, b) => (b.lastMoveAtMs ?? 0) - (a.lastMoveAtMs ?? 0));
  }

  public getBotMatchSnapshot(userId: string, botId: string, matchId: string) {
    this.expireIdleBotMatches();
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.whiteUserId !== userId && match.blackUserId !== userId) {
      throw new DomainError(403, 'Not a participant in this match');
    }
    if (!match.botId) throw new DomainError(400, 'Not a bot match');
    if (match.botId !== botId) throw new DomainError(400, 'Bot ID does not match this match', 'BOT_MISMATCH');
    const claim = [...this.rewardClaims.values()].find((c) => c.matchId === match.id && c.userId === userId) ?? null;
    return {
      match,
      ply: match.moves.length,
      verificationLevel: match.verificationLevel ?? 'standard',
      isCustomPosition: Boolean(match.isCustomPosition),
      isRewardEligible: match.isRewardEligible,
      rewardClaim: claim,
    };
  }

  private botMoveIdempKey(userId: string, matchId: string, idempotencyKey: string): string {
    return `${userId}:${matchId}:${idempotencyKey}`;
  }

  public startBotMatch(
    userId: string,
    botId: string,
    requestedMode: 'campaign' | 'practice',
    playerColor: 'white' | 'black' = 'white',
    initialFen: string = START_FEN,
    opts?: { skipOpeningMove?: boolean },
  ) {
    this.expireIdleBotMatches();
    const bot = this.getBotById(botId);
    if (!bot) throw new DomainError(404, 'Bot not found');
    if (!kingdomEnabled(this,bot.id) || kingdomChanging(this,bot.id)) throw new DomainError(409,'Kingdom is temporarily unavailable','KINGDOM_UNAVAILABLE');
    const botMap = this.botProgress.get(userId)!;
    const progress = botMap.get(botId)!;
    const online = this.onlineProgression.get(userId)!;

    if (!progress.unlocked && !effectiveKingdomUnlocked(this, userId, botId)) {
      throw new DomainError(403, `Defeat the previous campaign opponent to reach ${bot.kingName}.`, 'BOT_LOCKED');
    }

    const activeMatches = this.listActiveBotMatches(userId);
    if (activeMatches.length >= AscendraStore.MAX_ACTIVE_BOT_MATCHES_PER_USER) {
      throw new DomainError(
        409,
        `You already have ${activeMatches.length} active bot matches. Resume or resign one before starting another.`,
        'TOO_MANY_ACTIVE_BOT_MATCHES',
      );
    }

    const fenCheck = validateFenString(initialFen);
    if (!fenCheck.valid) {
      throw new DomainError(400, `Invalid starting FEN: ${fenCheck.error ?? 'malformed'}`, 'INVALID_FEN');
    }
    const startBoard = replayAndValidateMoves(fenCheck.normalized, []);
    if (startBoard.isCheckmate || startBoard.isStalemate ||
        startBoard.isInsufficientMaterial || startBoard.isSeventyFiveMoveRule) {
      throw new DomainError(400, 'Starting position is already terminal', 'TERMINAL_FEN');
    }
    const isCustomPosition = !isStandardStartFen(fenCheck.normalized);

    const gate = evaluateOnlineGate(bot, this.config.gates, online.verifiedRankedGames);
    // Custom FEN positions are ALWAYS forced to practice-only (ZERO campaign progression/rewards!).
    const effectiveMode: MatchMode =
      !isCustomPosition && requestedMode === 'campaign' && gate.isGateSatisfied
        ? 'bot_campaign'
        : 'bot_practice';
    const isRewardEligible = effectiveMode === 'bot_campaign' && !isCustomPosition;
    const verificationLevel: VerificationLevel = isCustomPosition
      ? 'custom_position_practice'
      : 'server_authoritative';

    const match: MatchRecord = {
      id: crypto.randomUUID(),
      mode: effectiveMode,
      timeCategory: 'untimed',
      timeControlLabel: 'untimed',
      initialSeconds: 0,
      incrementSeconds: 0,
      whiteUserId: playerColor === 'white' ? userId : null,
      blackUserId: playerColor === 'black' ? userId : null,
      botId,
      playerColor,
      initialFen: fenCheck.normalized,
      currentFen: fenCheck.normalized,
      pgn: '',
      whiteTimeMs: 0,
      blackTimeMs: 0,
      lastMoveAtMs: Date.now(),
      status: 'active',
      outcome: null,
      terminationReason: null,
      isRewardEligible,
      isCustomPosition,
      verificationLevel,
      fairPlayStatus: 'clear',
      drawOfferedBy: null,
      moves: [],
      fenHistory: [fenCheck.normalized],
      ratingDeltaWhite: null,
      ratingDeltaBlack: null,
      xpAwardedWhite: 0,
      xpAwardedBlack: 0,
      apAwardedWhite: 0,
      apAwardedBlack: 0,
      createdAt: new Date().toISOString(),
      completedAt: null,
    };
    this.matches.set(match.id, match);

    // If player chose Black in a standard server-authoritative bot match, bot makes the opening move.
    let openingBotMove: { uci: string; san: string } | null = null;
    const sideToMove = match.currentFen.split(' ')[1];
    const botTurn = playerColor === 'black' ? 'w' : 'b';
    if (!opts?.skipOpeningMove && sideToMove === botTurn && match.status === 'active') {
      const botPick = selectBotMove(match.currentFen, bot.targetElo);
      if (botPick) {
        openingBotMove = this.applyOpeningBotMove(match.id, botPick);
      }
    }

    return {
      match,
      ply: match.moves.length,
      verificationLevel,
      openingBotMove,
      isCustomPosition,
      forcedPracticeOnly: requestedMode === 'campaign' && (isCustomPosition || !gate.isGateSatisfied),
      gate,
    };
  }

  public applyOpeningBotMove(matchId: string, botPick: { uci: string; san: string }): { uci: string; san: string } | null {
    const match = this.matches.get(matchId);
    if (!match || match.status !== 'active' || match.moves.length > 0) return null;
    const applied = validateAndApplyMove(match.currentFen, botPick.uci, match.fenHistory, match.pgn);
    if (!applied) return null;
    match.currentFen = applied.fenAfter;
    match.pgn = applied.pgn;
    match.lastMoveAtMs = Date.now();
    match.fenHistory.push(applied.fenAfter);
    match.moves.push({
      ply: 1,
      san: applied.san,
      uci: applied.uci,
      fenAfter: applied.fenAfter,
      elapsedMs: 0,
      serverTimestamp: new Date().toISOString(),
    });
    if (applied.isGameOver && applied.outcome && applied.terminationReason) {
      const uid = match.whiteUserId ?? match.blackUserId;
      const bot = match.botId && this.getBotById(match.botId);
      if (uid && bot) this.finalizeServerBotOutcome(uid, match, bot, applied.outcome, applied.terminationReason);
    }
    return { uci: applied.uci, san: applied.san };
  }

  /**
   * Validates a campaign move request WITHOUT mutating match state yet, so the route
   * handler can compute the bot reply inside a worker thread and avoid leaving a
   * half-applied turn if the engine returns backpressure (503).
   */
  public prepareBotCampaignMove(
    userId: string,
    botId: string,
    matchId: string,
    playerUci: string,
    opts?: { expectedPly?: number; idempotencyKey?: string },
  ):
    | { duplicate: true; cachedResponse: Record<string, unknown> }
    | {
        duplicate: false;
        match: MatchRecord;
        bot: NonNullable<ReturnType<AscendraStore['getBotById']>>;
        playerApplied: NonNullable<ReturnType<typeof validateAndApplyMove>>;
        fingerprint: string;
        normalizedKey: string | null;
        elapsedMs: number;
      } {
    this.expireIdleBotMatches();
    const cleanedUci = playerUci.trim().toLowerCase();
    const normalizedKey = opts?.idempotencyKey?.trim() || null;
    const fingerprint = hashFingerprint({
      userId,
      botId,
      matchId,
      playerUci: cleanedUci,
      expectedPly: opts?.expectedPly ?? null,
    });

    if (normalizedKey) {
      const cached = this.botMoveIdempotency.get(this.botMoveIdempKey(userId, matchId, normalizedKey));
      if (cached) {
        if (cached.userId !== userId || cached.requestFingerprint !== fingerprint) {
          throw new DomainError(409, 'Idempotency key already used with different move parameters', 'IDEMPOTENCY_KEY_REUSE');
        }
        const match = this.matches.get(matchId);
        if (!match) throw new DomainError(404, 'Match not found');
        if (match.whiteUserId !== userId && match.blackUserId !== userId) {
          throw new DomainError(403, 'Not a participant in this match');
        }
        if (match.botId !== botId) throw new DomainError(400, 'Bot ID does not match this match', 'BOT_MISMATCH');
        // The historical move receipt is immutable; match and ply are always the
        // current authoritative snapshot, even after another device advances it.
        // Do not trust the embedded match from older persisted receipts.
        const receipt = cached.responseJson;
        return { duplicate: true, cachedResponse: {
          ...receipt, duplicate: true, receiptPly: receipt.receiptPly ?? receipt.ply,
          ply: match.moves.length, match,
        } };
      }
    }

    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.whiteUserId !== userId && match.blackUserId !== userId) {
      throw new DomainError(403, 'Not a participant in this match');
    }
    if (!match.botId) throw new DomainError(400, 'Not a bot match');
    if (match.botId !== botId) {
      throw new DomainError(400, 'Bot ID does not match this match', 'BOT_MISMATCH');
    }
    if (match.status !== 'active') {
      throw new DomainError(409, 'Match is not active', 'MATCH_NOT_ACTIVE');
    }
    if (opts?.expectedPly !== undefined && opts.expectedPly !== match.moves.length) {
      throw new DomainError(
        409,
        `Move sequence mismatch: expected ply ${match.moves.length}, received ${opts.expectedPly}.`,
        'STALE_PLY',
      );
    }

    const bot = this.getBotById(match.botId)!;
    const expectedTurn = match.playerColor === 'black' ? 'b' : 'w';
    const currentTurn = match.currentFen.split(' ')[1];
    if (currentTurn !== expectedTurn) {
      throw new DomainError(409, 'Not your turn', 'NOT_YOUR_TURN');
    }

    const elapsedMs = match.lastMoveAtMs ? Math.max(0, Date.now() - match.lastMoveAtMs) : 0;
    const playerApplied = validateAndApplyMove(match.currentFen, cleanedUci, match.fenHistory, match.pgn);
    if (!playerApplied) {
      throw new DomainError(400, 'Illegal move', 'ILLEGAL_MOVE');
    }

    return {
      duplicate: false,
      match,
      bot,
      playerApplied,
      fingerprint,
      normalizedKey,
      elapsedMs,
    };
  }

  /**
   * Atomically commits the validated player move + optional server-generated bot reply,
   * finalizes outcomes & rewards once, and caches the exact response for idempotent retries.
   */
  public commitBotCampaignMove(
    userId: string,
    prepared: Exclude<ReturnType<AscendraStore['prepareBotCampaignMove']>, { duplicate: true }>,
    botPick: BotMoveTelemetry | { uci: string; san: string; depth?: number; nodes?: number; elapsedMs?: number; source?: string } | null,
  ): Record<string, unknown> {
    const { match, bot, playerApplied, fingerprint, normalizedKey, elapsedMs } = prepared;
    const now = Date.now();
    match.currentFen = playerApplied.fenAfter;
    match.pgn = playerApplied.pgn;
    match.lastMoveAtMs = now;
    match.fenHistory.push(playerApplied.fenAfter);
    match.moves.push({
      ply: match.moves.length + 1,
      san: playerApplied.san,
      uci: playerApplied.uci,
      fenAfter: playerApplied.fenAfter,
      elapsedMs,
      serverTimestamp: new Date(now).toISOString(),
    });

    let botApplied: ReturnType<typeof validateAndApplyMove> = null;
    let completion: ReturnType<AscendraStore['finalizeServerBotOutcome']> | null = null;
    let engineMeta: Record<string, unknown> | null = null;

    if (playerApplied.isGameOver && playerApplied.terminationReason) {
      completion = this.finalizeServerBotOutcome(
        userId,
        match,
        bot,
        playerApplied.outcome!,
        playerApplied.terminationReason,
      );
    } else if (!botPick) {
      completion = this.finalizeServerBotOutcome(userId, match, bot, 'draw', 'stalemate');
    } else {
      botApplied = validateAndApplyMove(match.currentFen, botPick.uci, match.fenHistory, match.pgn);
      if (!botApplied) {
        // Guaranteed safe rollback impossible? No — pick first legal move via chess rule safety only if worker returned invalid.
        const fallback = selectBotMove(match.currentFen, 100);
        if (!fallback) throw new DomainError(500, 'Bot engine failed to produce a legal move');
        botApplied = validateAndApplyMove(match.currentFen, fallback.uci, match.fenHistory, match.pgn);
        if (!botApplied) throw new DomainError(500, 'Bot engine failed to produce a legal move');
      }
      const botNow = Date.now();
      match.currentFen = botApplied.fenAfter;
      match.pgn = botApplied.pgn;
      match.lastMoveAtMs = botNow;
      match.fenHistory.push(botApplied.fenAfter);
      match.moves.push({
        ply: match.moves.length + 1,
        san: botApplied.san,
        uci: botApplied.uci,
        fenAfter: botApplied.fenAfter,
        elapsedMs: 0,
        serverTimestamp: new Date(botNow).toISOString(),
      });
      if ('depth' in botPick) {
        engineMeta = {
          depth: botPick.depth ?? 0,
          nodes: botPick.nodes ?? 0,
          elapsedMs: botPick.elapsedMs ?? 0,
          source: botPick.source ?? 'search',
        };
      }
      if (botApplied.isGameOver && botApplied.terminationReason) {
        completion = this.finalizeServerBotOutcome(
          userId,
          match,
          bot,
          botApplied.outcome!,
          botApplied.terminationReason,
        );
      }
    }

    const response: Record<string, unknown> = {
      duplicate: false,
      match,
      ply: match.moves.length,
      receiptPly: match.moves.length,
      playerMove: playerApplied,
      botMove: botApplied,
      engineMeta,
      verificationLevel: match.verificationLevel ?? 'server_authoritative',
      completion,
    };

    if (normalizedKey) {
      // Never persist a mutable full match inside each historical response.
      // Completion may itself contain the same live match reference.
      const receipt = { ...response };
      delete receipt.match;
      if (completion) {
        const completionReceipt: Record<string, unknown> = { ...completion };
        delete completionReceipt.match;
        receipt.completion = completionReceipt;
      }
      this.botMoveIdempotency.set(this.botMoveIdempKey(userId, match.id, normalizedKey), {
        userId,
        matchId: match.id,
        idempotencyKey: normalizedKey,
        requestFingerprint: fingerprint,
        expectedPly: playerApplied.ply,
        playerUci: playerApplied.uci,
        responseJson: structuredClone(receipt),
        createdAt: new Date(now).toISOString(),
      });
    }
    return response;
  }

  /**
   * Synchronous convenience wrapper used by unit tests (no worker thread wait).
   * Production HTTP route uses `prepareBotCampaignMove` + `botEnginePool` + `commitBotCampaignMove`.
   */
  public applyBotCampaignMove(
    userId: string,
    matchId: string,
    playerUci: string,
    opts?: { botId?: string; expectedPly?: number; idempotencyKey?: string },
  ) {
    const existing = this.matches.get(matchId);
    const botId = opts?.botId ?? existing?.botId ?? '';
    const prep = this.prepareBotCampaignMove(userId, botId, matchId, playerUci, {
      expectedPly: opts?.expectedPly,
      idempotencyKey: opts?.idempotencyKey,
    });
    if (prep.duplicate) return prep.cachedResponse;
    if (prep.playerApplied.isGameOver) {
      return this.commitBotCampaignMove(userId, prep, null);
    }
    const botPick = selectBotMove(prep.playerApplied.fenAfter, prep.bot.targetElo);
    return this.commitBotCampaignMove(userId, prep, botPick);
  }

  public resignBotMatch(userId: string, botId: string, matchId: string) {
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.whiteUserId !== userId && match.blackUserId !== userId) {
      throw new DomainError(403, 'Not a participant in this match');
    }
    if (!match.botId || match.botId !== botId) {
      throw new DomainError(400, 'Bot ID does not match this match', 'BOT_MISMATCH');
    }
    if (match.status !== 'active') {
      throw new DomainError(409, 'Match is not active', 'MATCH_NOT_ACTIVE');
    }
    const bot = this.getBotById(match.botId)!;
    const outcome = match.playerColor === 'black' ? 'white_win' : 'black_win';
    const completion = this.finalizeServerBotOutcome(userId, match, bot, outcome, 'resignation');
    return { match, ply: match.moves.length, verificationLevel: match.verificationLevel ?? 'server_authoritative', completion };
  }

  public claimBotMatchDraw(userId: string, botId: string, matchId: string) {
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.whiteUserId !== userId && match.blackUserId !== userId) {
      throw new DomainError(403, 'Not a participant in this match');
    }
    if (!match.botId || match.botId !== botId) {
      throw new DomainError(400, 'Bot ID does not match this match', 'BOT_MISMATCH');
    }
    if (match.status !== 'active') {
      throw new DomainError(409, 'Match is not active', 'MATCH_NOT_ACTIVE');
    }
    const expectedTurn = match.playerColor === 'black' ? 'b' : 'w';
    if (match.currentFen.split(' ')[1] !== expectedTurn) {
      throw new DomainError(409, 'Only the side to move may claim a draw', 'NOT_YOUR_TURN');
    }
    const replay = replayAndValidateMoves(match.initialFen, match.moves.map((m) => m.uci));
    let reason: string | null = null;
    if (replay.isFivefoldRepetition) reason = 'fivefold_repetition';
    else if (replay.isThreefoldRepetition) reason = 'threefold_repetition';
    else if (replay.isSeventyFiveMoveRule) reason = 'seventy_five_move_rule';
    else if (replay.isFiftyMoveRule) reason = 'fifty_move_rule';
    if (!reason) {
      throw new DomainError(400, 'No threefold repetition or 50-move draw claim is currently available.', 'DRAW_CLAIM_INVALID');
    }
    const bot = this.getBotById(match.botId)!;
    const completion = this.finalizeServerBotOutcome(userId, match, bot, 'draw', reason);
    return { match, ply: match.moves.length, verificationLevel: match.verificationLevel ?? 'server_authoritative', completion };
  }

  public decideBotDrawOffer(userId: string, botId: string, matchId: string, whiteEvalCp: number) {
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.whiteUserId !== userId && match.blackUserId !== userId) {
      throw new DomainError(403, 'Not a participant in this match');
    }
    if (!match.botId || match.botId !== botId) {
      throw new DomainError(400, 'Bot ID does not match this match', 'BOT_MISMATCH');
    }
    if (match.status !== 'active') {
      throw new DomainError(409, 'Match is not active', 'MATCH_NOT_ACTIVE');
    }
    const parts = match.currentFen.split(/\s+/);
    const fullmoves = Number.parseInt(parts[5] ?? '1', 10) || 1;
    if (fullmoves <= 10) {
      return {
        accepted: false,
        reason: `Too early to draw (move ${fullmoves})`,
        whiteEvalCp: Math.round(whiteEvalCp),
        match,
        completion: null,
      };
    }
    const botEvalCp = match.playerColor === 'black' ? whiteEvalCp : -whiteEvalCp;
    if (Math.abs(botEvalCp) <= 60) {
      const bot = this.getBotById(match.botId)!;
      const completion = this.finalizeServerBotOutcome(userId, match, bot, 'draw', 'agreement');
      return {
        accepted: true,
        reason: 'Bot accepted the draw offer.',
        whiteEvalCp: Math.round(whiteEvalCp),
        match,
        completion,
      };
    }
    const sideLabel = whiteEvalCp >= 0 ? 'White' : 'Black';
    return {
      accepted: false,
      reason: `Bot evaluated the position at +${Math.round(Math.abs(whiteEvalCp))} for ${sideLabel}`,
      whiteEvalCp: Math.round(whiteEvalCp),
      match,
      completion: null,
    };
  }

  private finalizeServerBotOutcome(
    userId: string,
    match: MatchRecord,
    bot: NonNullable<ReturnType<AscendraStore['getBotById']>>,
    outcome: 'white_win' | 'black_win' | 'draw' | 'aborted',
    terminationReason: string,
  ) {
    const derivedResult: 'win' | 'draw' | 'loss' =
      outcome === 'draw'
        ? 'draw'
        : (outcome === 'white_win' && match.playerColor === 'white') ||
            (outcome === 'black_win' && match.playerColor === 'black')
          ? 'win'
          : 'loss';
    const effectiveLevel: VerificationLevel =
      match.isCustomPosition || !isStandardStartFen(match.initialFen)
        ? 'custom_position_practice'
        : 'server_authoritative';
    return this.grantValidatedBotMatchResult({
      userId,
      match,
      bot,
      derivedResult,
      outcome: outcome === 'aborted' ? 'draw' : outcome,
      terminationReason,
      idempotencyKey: `server-auth-${match.id}`,
      fingerprint: hashFingerprint({ userId, matchId: match.id, serverAuthoritative: true }),
      moveElapsedMs: match.moves.map((m) => m.elapsedMs),
      plyCount: match.moves.length,
      verificationLevel: effectiveLevel,
    });
  }

  public completeBotMatch(
    userId: string,
    matchId: string,
    payload: {
      uciMoves: string[];
      declaredResult?: 'win' | 'draw' | 'loss';
      terminationReason: 'checkmate' | 'stalemate' | 'resignation' | 'insufficient_material' | 'threefold_repetition' | 'fivefold_repetition' | 'fifty_move_rule' | 'seventy_five_move_rule' | 'timeout';
      idempotencyKey: string;
      moveElapsedMs?: number[];
    },
  ): {
    duplicate: boolean;
    isPracticeOnly?: boolean;
    isCustomPosition?: boolean;
    unverifiedReplayBlocked?: boolean;
    held?: boolean;
    reason?: string;
    verificationLevel?: VerificationLevel;
    xp?: number;
    ap?: number;
    nextBotUnlocked?: string | null;
    armyUnlocked?: boolean;
    claim: RewardClaimRecord;
    match?: MatchRecord;
  } {
    const scopedKey = scopedClaimKey(userId, 'bot_complete', matchId, payload.idempotencyKey);
    const fingerprint = hashFingerprint({
      userId,
      matchId,
      uciMoves: payload.uciMoves,
      terminationReason: payload.terminationReason,
      declaredResult: payload.declaredResult ?? null,
    });
    const existingClaim = this.rewardClaims.get(scopedKey);
    if (existingClaim) {
      if (existingClaim.userId !== userId || (existingClaim.requestFingerprint && existingClaim.requestFingerprint !== fingerprint)) {
        throw new DomainError(409, 'Idempotency key already used with different parameters', 'IDEMPOTENCY_KEY_REUSE');
      }
      return {
        duplicate: true,
        unverifiedReplayBlocked: existingClaim.claimType === 'bot_unverified_replay',
        claim: existingClaim,
        match: this.matches.get(matchId),
      };
    }

    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.whiteUserId !== userId && match.blackUserId !== userId) {
      throw new DomainError(403, 'Not a participant in this match');
    }
    if (match.status !== 'active') {
      throw new DomainError(409, 'Match already completed', 'MATCH_ALREADY_COMPLETED');
    }
    if (!match.botId) throw new DomainError(400, 'Not a bot match');
    if (match.moves.length > 0 && match.verificationLevel === 'server_authoritative') {
      throw new DomainError(
        409,
        'Server-authoritative match already has moves in progress. Continue via /move or /resign.',
        'SERVER_AUTHORITATIVE_MATCH_IN_PROGRESS',
      );
    }

    const bot = this.getBotById(match.botId)!;
    const replay = replayAndValidateMoves(match.initialFen, payload.uciMoves);
    if (!replay.valid) {
      match.status = 'invalidated';
      match.fairPlayStatus = 'invalidated';
      match.terminationReason = `invalid_moves:${replay.error}`;
      throw new DomainError(400, `Move validation failed: ${replay.error}`, 'INVALID_MOVES');
    }

    const playerColor = match.playerColor ?? 'white';
    let derivedResult: 'win' | 'draw' | 'loss';
    let derivedOutcome: 'white_win' | 'black_win' | 'draw';

    if (payload.terminationReason === 'resignation' || payload.terminationReason === 'timeout') {
      // Never allow client-declared bot resignation or bot timeout to grant a victory!
      if (payload.declaredResult !== 'loss') {
        throw new DomainError(
          403,
          `Client-claimed bot ${payload.terminationReason} cannot be verified for rewards.`,
          payload.terminationReason === 'resignation'
            ? 'BOT_RESIGN_NOT_VERIFIABLE'
            : 'BOT_TIMEOUT_NOT_VERIFIABLE',
        );
      }
      derivedResult = 'loss';
      derivedOutcome = playerColor === 'white' ? 'black_win' : 'white_win';
    } else {
      const checked = deriveOutcomeFromReplay(replay, payload.terminationReason, playerColor);
      if (!checked.ok) {
        throw new DomainError(400, checked.message, checked.code);
      }
      if (payload.declaredResult && payload.declaredResult !== checked.result) {
        throw new DomainError(
          400,
          `Declared result '${payload.declaredResult}' conflicts with validated board outcome '${checked.result}'.`,
          'OUTCOME_MISMATCH',
        );
      }
      derivedResult = checked.result;
      derivedOutcome = checked.outcome;
    }

    // Zero-move or single-ply campaign completion is never allowed for standard matches.
    // Custom FEN practice positions (e.g., mate-in-1 puzzles) remain playable with zero rewards.
    if (!match.isCustomPosition && match.isRewardEligible && derivedResult !== 'loss' && payload.uciMoves.length < 2) {
      throw new DomainError(400, 'Match must contain legal moves from both sides.', 'INSUFFICIENT_MOVES');
    }

    match.currentFen = replay.finalFen;
    match.pgn = replay.pgn;
    if (match.moves.length === 0 && payload.uciMoves.length > 0) {
      const nowIso = new Date().toISOString();
      const rawMoves = payload.uciMoves.map((u, idx) => ({
        ply: idx + 1, san: u, uci: u, fenAfter: match.initialFen,
        elapsedMs: payload.moveElapsedMs?.[idx] ?? 0, serverTimestamp: nowIso,
      }));
      const history = recoverMoveHistory(match.initialFen, rawMoves, replay.finalFen);
      if (!history) throw new DomainError(400, 'Could not reconstruct validated game history', 'INVALID_MOVES');
      match.moves = history.moves;
      match.fenHistory = history.fenHistory;
    }

    // PHASE 15 SECURITY INVARIANT: Client-submitted replays can NEVER claim server_authoritative status
    // or grant trusted XP, AP, conquest wins, Kingdom unlocks, or Godslayer titles!
    const replayVerification: VerificationLevel =
      match.isCustomPosition || !isStandardStartFen(match.initialFen)
        ? 'custom_position_practice'
        : 'client_replay_unverified';

    return this.grantValidatedBotMatchResult({
      userId,
      match,
      bot,
      derivedResult,
      outcome: derivedOutcome,
      terminationReason: payload.terminationReason,
      idempotencyKey: scopedKey,
      fingerprint,
      moveElapsedMs: payload.moveElapsedMs ?? [],
      plyCount: payload.uciMoves.length,
      verificationLevel: replayVerification,
    });
  }

  private grantValidatedBotMatchResult(params: {
    userId: string;
    match: MatchRecord;
    bot: NonNullable<ReturnType<AscendraStore['getBotById']>>;
    derivedResult: 'win' | 'draw' | 'loss';
    outcome: 'white_win' | 'black_win' | 'draw';
    terminationReason: string;
    idempotencyKey: string;
    fingerprint: string;
    moveElapsedMs: number[];
    plyCount: number;
    verificationLevel: VerificationLevel;
  }): {
    duplicate: boolean;
    isPracticeOnly?: boolean;
    isCustomPosition?: boolean;
    unverifiedReplayBlocked?: boolean;
    held?: boolean;
    reason?: string;
    verificationLevel?: VerificationLevel;
    xp?: number;
    ap?: number;
    nextBotUnlocked?: string | null;
    armyUnlocked?: boolean;
    claim: RewardClaimRecord;
    match?: MatchRecord;
  } {
    const { userId, match, bot, derivedResult, outcome, terminationReason, idempotencyKey, fingerprint, moveElapsedMs, plyCount, verificationLevel } = params;
    const progress = this.botProgress.get(userId)!.get(bot.id)!;
    const ownership = this.armyOwnership.get(userId)!;
    const alreadyOwns = Boolean(ownership.get(bot.armyId) && !ownership.get(bot.armyId)!.revoked);
    const customFen = Boolean(match.isCustomPosition) || !isStandardStartFen(match.initialFen);
    const isUnverified = verificationLevel !== 'server_authoritative';
    const isPractice = customFen || isUnverified || match.mode === 'bot_practice' || !match.isRewardEligible;

    // Prevent double-granting even if a different idempotency key is sent later.
    for (const c of this.rewardClaims.values()) {
      if (
        c.matchId === match.id &&
        c.userId === userId &&
        (c.claimType === 'bot_conquest' ||
          c.claimType === 'bot_practice' ||
          c.claimType === 'bot_unverified_replay' ||
          c.claimType === 'bot_custom_position')
      ) {
        return { duplicate: true, claim: c, match };
      }
    }

    const screen = screenMatchForFairPlay(this.config.economy, {
      userId,
      opponentUserId: null,
      mode: match.mode,
      plyCount,
      terminationReason,
      moveElapsedMs,
      recentQuickLossesInWindow: 0,
      recentGamesVsSameOpponent: 0,
      playerReportCount: 0,
    });

    match.status = 'completed';
    match.terminationReason = terminationReason;
    match.completedAt = new Date().toISOString();
    match.outcome = outcome;
    match.pgn = this.getDisplayPgn(match);
    match.verificationLevel = customFen
      ? 'custom_position_practice'
      : isUnverified
        ? verificationLevel
        : 'server_authoritative';
    if (customFen || isUnverified) {
      match.isRewardEligible = false;
      if (customFen) match.isCustomPosition = true;
    }

    if (isPractice) {
      progress.practiceGames += 1;
      const claimType = customFen
        ? 'bot_custom_position'
        : isUnverified
          ? 'bot_unverified_replay'
          : 'bot_practice';
      const claim: RewardClaimRecord = {
        id: crypto.randomUUID(),
        idempotencyKey,
        requestFingerprint: fingerprint,
        userId,
        matchId: match.id,
        claimType,
        xpAmount: 0,
        apAmount: 0,
        armyId: null,
        status: 'denied',
        createdAt: new Date().toISOString(),
      };
      this.rewardClaims.set(idempotencyKey, claim);
      return {
        duplicate: false,
        isPracticeOnly: true,
        isCustomPosition: customFen,
        unverifiedReplayBlocked: !customFen && isUnverified,
        verificationLevel: match.verificationLevel,
        xp: 0,
        ap: 0,
        nextBotUnlocked: null,
        armyUnlocked: false,
        claim,
        match,
      };
    }

    if (screen.recommendedAction !== 'clear') {
      match.fairPlayStatus = 'pending_verification';
      const invId = crypto.randomUUID();
      this.investigations.set(invId, {
        id: invId,
        userId,
        matchId: match.id,
        triggerReason: screen.explanation,
        signals: screen.flags,
        riskScore: screen.riskScore,
        status: 'open',
        resolutionNotes: null,
        createdAt: new Date().toISOString(),
        resolvedAt: null,
      });
      const claim: RewardClaimRecord = {
        id: crypto.randomUUID(),
        idempotencyKey,
        requestFingerprint: fingerprint,
        userId,
        matchId: match.id,
        claimType: 'bot_conquest',
        xpAmount: 0,
        apAmount: 0,
        armyId: null,
        status: 'held',
        createdAt: new Date().toISOString(),
      };
      this.rewardClaims.set(idempotencyKey, claim);
      return { duplicate: false, held: true, verificationLevel, reason: screen.explanation, claim };
    }

    const isFirstDefeat = derivedResult === 'win' && !progress.defeatedOnce;
    const reward = derivedResult === 'loss' && terminationReason === 'resignation' && plyCount < 10
      ? { xp: 0, ap: 0, reason: 'early_bot_resignation_no_reward' }
      : computeBotReward(this.config.economy, {
      targetElo: bot.targetElo,
      result: derivedResult,
      plyCount,
      isFirstDefeat,
      alreadyOwnsArmy: alreadyOwns,
      rewardEligibleWinsPostOwnership: progress.rewardEligibleWinsPostOwnership,
      isRewardEligible: match.isRewardEligible,
      isPracticeMode: false,
    });

    let nextBotUnlocked: string | null = null;
    let armyUnlocked = false;

    if (derivedResult === 'win') {
      progress.conquestWins += 1;
      if (alreadyOwns) {
        progress.rewardEligibleWinsPostOwnership += 1;
      }
      if (!progress.defeatedOnce) {
        progress.defeatedOnce = true;
        const profile = this.profiles.get(userId)!;
        if (bot.targetElo > profile.highestDefeatedBotElo) {
          profile.highestDefeatedBotElo = bot.targetElo;
        }
        const nextBot = this.config.registry.bots.find((b) => b.order === bot.order + 1);
        if (nextBot) {
          const nextProg = this.botProgress.get(userId)!.get(nextBot.id)!;
          if (!nextProg.unlocked) {
            nextProg.unlocked = true;
            nextBotUnlocked = nextBot.id;
          }
        }
      }

      if (kingdomArmyAvailable(this,bot.id) && !alreadyOwns && progress.conquestWins >= bot.requiredConquestWins) {
        this.grantArmyOwnership(userId, bot.armyId, 'conquest');
        armyUnlocked = true;
      } else if (kingdomArmyAvailable(this,bot.id) && bot.isFinalBoss && progress.conquestWins >= bot.requiredConquestWins) {
        this.grantArmyOwnership(userId, bot.armyId, 'conquest');
      }
    } else if (derivedResult === 'draw') {
      progress.drawCount += 1;
    } else {
      progress.lossCount += 1;
    }

    this.creditXp(userId, reward.xp, reward.reason, match.id);
    if (reward.ap > 0) {
      this.mutateAp(userId, reward.ap, reward.reason, match.id);
    }

    if (match.playerColor === 'white') {
      match.xpAwardedWhite = reward.xp;
      match.apAwardedWhite = reward.ap;
    } else {
      match.xpAwardedBlack = reward.xp;
      match.apAwardedBlack = reward.ap;
    }

    const claim: RewardClaimRecord = {
      id: crypto.randomUUID(),
      idempotencyKey,
      requestFingerprint: fingerprint,
      userId,
      matchId: match.id,
      claimType: 'bot_conquest',
      xpAmount: reward.xp,
      apAmount: reward.ap,
      armyId: armyUnlocked ? bot.armyId : null,
      status: 'granted',
      createdAt: new Date().toISOString(),
    };
    this.rewardClaims.set(idempotencyKey, claim);
    this.ensureAnalysisJob(match, 'normal', 3, userId);

    return {
      duplicate: false,
      isPracticeOnly: false,
      isCustomPosition: false,
      verificationLevel,
      xp: reward.xp,
      ap: reward.ap,
      nextBotUnlocked,
      armyUnlocked,
      claim,
    };
  }

  public createOnlineMatch(params: {
    mode: 'ranked_online' | 'casual_online' | 'friend_online';
    timeCategory: TimeCategory;
    timeControlLabel: string;
    initialSeconds: number;
    incrementSeconds: number;
    whiteUserId: string;
    blackUserId: string;
    requireReadiness?: boolean;
    origin?: 'matchmaking' | 'friend_challenge' | 'private_room';
  }): MatchRecord {
    const feature = params.origin === 'friend_challenge' ? 'friend' : params.origin === 'private_room' ? 'room' : 'matchmaking';
    assertFeature(this,feature);
    for (const id of [params.whiteUserId,params.blackUserId]) {
      assertPlayerAllowed(this,id,'account');
      if (params.mode === 'ranked_online') assertPlayerAllowed(this,id,'ranked');
      if (feature !== 'matchmaking') assertPlayerAllowed(this,id,'friend');
      if (feature === 'friend') assertPlayerAllowed(this,id,'social');
    }
    if(params.mode==='ranked_online') assertNoAdminPairConflict(this,params.whiteUserId,params.blackUserId);
    this.assertHumanMatchAvailable(params.whiteUserId, params.blackUserId);
    const now = Date.now();
    const waitReady = Boolean(params.requireReadiness);
    const timeCategory = classifyTimeControl(params.initialSeconds, params.incrementSeconds);
    const match: MatchRecord = {
      id: crypto.randomUUID(),
      mode: params.mode,
      origin: params.origin ?? 'matchmaking',
      timeCategory,
      timeControlLabel: canonicalTimeControlLabel(params.initialSeconds, params.incrementSeconds),
      initialSeconds: params.initialSeconds,
      incrementSeconds: params.incrementSeconds,
      whiteUserId: params.whiteUserId,
      blackUserId: params.blackUserId,
      botId: null,
      playerColor: null,
      initialFen: START_FEN,
      currentFen: START_FEN,
      pgn: '',
      whiteTimeMs: params.initialSeconds * 1000,
      blackTimeMs: params.initialSeconds * 1000,
      lastMoveAtMs: waitReady ? null : now,
      startedAtMs: waitReady ? null : now,
      readinessDeadlineMs: waitReady ? now + 15_000 : null,
      readyWhite: !waitReady,
      readyBlack: !waitReady,
      revision: 1,
      disconnectedWhiteAtMs: null,
      disconnectedBlackAtMs: null,
      disconnectGraceSeconds: this.getDisconnectGraceSeconds(classifyTimeControl(params.initialSeconds, params.incrementSeconds), params.initialSeconds),
      abortedByUserId: null,
      status: waitReady ? 'waiting_for_players' : 'active',
      outcome: null,
      terminationReason: null,
      isRewardEligible: params.mode === 'ranked_online',
      onlineRewardTierSnapshot: params.mode === 'ranked_online'
        ? captureOnlineRewardTier(this.config.economy, timeCategory, getAdminRemoteConfig(this).onlineRewardOverrides)
        : undefined,
      isCustomPosition: false,
      verificationLevel: 'human_online_authoritative',
      fairPlayStatus: 'clear',
      drawOfferedBy: null,
      moves: [],
      fenHistory: [START_FEN],
      ratingDeltaWhite: null,
      ratingDeltaBlack: null,
      xpAwardedWhite: 0,
      xpAwardedBlack: 0,
      apAwardedWhite: 0,
      apAwardedBlack: 0,
      createdAt: new Date(now).toISOString(),
      completedAt: null,
    };
    this.matches.set(match.id, match);
    this.logLifecycle('match:created', {
      matchId: match.id,
      mode: match.mode,
      status: match.status,
      whiteUserId: match.whiteUserId,
      blackUserId: match.blackUserId,
      readiness: { white: match.readyWhite, black: match.readyBlack },
      revision: match.revision,
    });
    return match;
  }

  public isOnlineAiMatch(match: MatchRecord): boolean {
    return Boolean(match.aiIdentityId && match.verificationLevel === 'server_authoritative' &&
      (match.mode === 'ranked_online' || match.mode === 'casual_online') &&
      ((match.whiteUserId && !match.blackUserId && match.playerColor === 'white') ||
       (match.blackUserId && !match.whiteUserId && match.playerColor === 'black')));
  }

  /** Only call from accepted server matchmaking ticket, not a client start/replay route. */
  public createOnlineAiMatch(params: {
    mode: 'ranked_online' | 'casual_online'; timeCategory: TimeCategory;
    timeControlLabel: string; initialSeconds: number; incrementSeconds: number;
    humanUserId: string; aiIdentityId: string; color: 'white' | 'black'; requireReadiness?: boolean;
  }): MatchRecord {
    const uid = params.humanUserId;
    assertFeature(this,'ai');
    assertPlayerAllowed(this,uid,'account');
    if (params.mode === 'ranked_online') assertPlayerAllowed(this,uid,'ranked');
    const ai = this.aiIdentities.get(params.aiIdentityId);
    if (aiOpponentChanging(this,params.aiIdentityId)) throw new DomainError(409,'AI configuration updating','AI_OFFER_EXPIRED');
    if (this.users.get(uid)?.status !== 'active') throw new DomainError(403, 'Account unavailable');
    if (!ai?.active) throw new DomainError(404, 'AI opponent not available');
    this.assertNoPendingOnlineSettlement(uid);
    if (this.getActiveCompetitiveMatchForUser(uid)) throw new DomainError(409, 'Already in an active match', 'ALREADY_IN_MATCH');
    if (params.initialSeconds <= 0) throw new DomainError(400, 'Timed match required');
    const now = Date.now();
    const waiting = Boolean(params.requireReadiness);
    const match: MatchRecord = {
      id: crypto.randomUUID(), mode: params.mode, origin: 'matchmaking', timeCategory: classifyTimeControl(params.initialSeconds, params.incrementSeconds),
      timeControlLabel: canonicalTimeControlLabel(params.initialSeconds, params.incrementSeconds), initialSeconds: params.initialSeconds,
      incrementSeconds: params.incrementSeconds,
      whiteUserId: params.color === 'white' ? uid : null,
      blackUserId: params.color === 'black' ? uid : null,
      botId: null, playerColor: params.color, aiIdentityId: ai.id,
      initialFen: START_FEN, currentFen: START_FEN, pgn: '',
      whiteTimeMs: params.initialSeconds * 1000, blackTimeMs: params.initialSeconds * 1000,
      lastMoveAtMs: waiting ? null : now, startedAtMs: waiting ? null : now,
      readinessDeadlineMs: waiting ? now + 15_000 : null,
      readyWhite: !waiting || params.color === 'black', readyBlack: !waiting || params.color === 'white',
      revision: 1, disconnectedWhiteAtMs: null, disconnectedBlackAtMs: null,
      disconnectGraceSeconds: this.getDisconnectGraceSeconds(classifyTimeControl(params.initialSeconds, params.incrementSeconds), params.initialSeconds),
      status: waiting ? 'waiting_for_players' : 'active', outcome: null, terminationReason: null,
      isRewardEligible: params.mode === 'ranked_online', isCustomPosition: false,
      onlineRewardTierSnapshot: params.mode === 'ranked_online'
        ? captureOnlineRewardTier(this.config.economy, classifyTimeControl(params.initialSeconds, params.incrementSeconds), getAdminRemoteConfig(this).onlineRewardOverrides)
        : undefined,
      verificationLevel: 'server_authoritative', fairPlayStatus: 'clear', drawOfferedBy: null,
      moves: [], fenHistory: [START_FEN], ratingDeltaWhite: null, ratingDeltaBlack: null,
      xpAwardedWhite: 0, xpAwardedBlack: 0, apAwardedWhite: 0, apAwardedBlack: 0,
      matchClassification: 'HUMAN_VS_AI_FALLBACK', opponentFixedRating: true,
      createdAt: new Date(now).toISOString(), completedAt: null,
    };
    this.matches.set(match.id, match);
    return match;
  }

  public applyOnlineAiMove(matchId: string, expectedPly: number, uci: string) {
    const match = this.matches.get(matchId);
    if (!match || !this.isOnlineAiMatch(match)) throw new DomainError(404, 'Authoritative AI match not found');
    if (match.status !== 'active' || match.moves.length !== expectedPly) throw new DomainError(409, 'AI turn changed', 'STALE_AI_TURN');
    const active = match.currentFen.split(' ')[1] === 'w' ? 'white' : 'black';
    if (active === match.playerColor) throw new DomainError(403, 'Not AI turn', 'NOT_YOUR_TURN');
    return this.applyOnlineMoveInternal(matchId, null, uci);
  }

  public markMatchPlayerReady(matchId: string, userId: string): { startedNow: boolean; alreadyStarted: boolean; noChange?: boolean; match: MatchRecord } {
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.whiteUserId !== userId && match.blackUserId !== userId) {
      throw new DomainError(403, 'Not a participant in this match');
    }
    if (this.pendingOnlineCreations.has(matchId)) throw new DomainError(409, 'Match is still being prepared', 'MATCH_PREPARING');
    if (match.status === 'active') {
      return { startedNow: false, alreadyStarted: true, noChange: true, match };
    }
    if (match.status !== 'waiting_for_players') {
      throw new DomainError(409, 'Match is not waiting for players');
    }
    if (match.readinessDeadlineMs != null && Date.now() >= match.readinessDeadlineMs) {
      throw new DomainError(409, 'Readiness deadline has expired', 'READINESS_EXPIRED');
    }
    const alreadyReady =
      (match.whiteUserId === userId && Boolean(match.readyWhite)) ||
      (match.blackUserId === userId && Boolean(match.readyBlack));
    if (alreadyReady) {
      return { startedNow: false, alreadyStarted: false, noChange: true, match };
    }
    if (match.whiteUserId === userId) match.readyWhite = true;
    if (match.blackUserId === userId) match.readyBlack = true;
    match.revision = (match.revision ?? 1) + 1;

    if (match.readyWhite && match.readyBlack) {
      const now = Date.now();
      match.status = 'active';
      match.startedAtMs = now;
      match.lastMoveAtMs = now;
      match.readinessDeadlineMs = null;
      match.revision += 1;
      this.logLifecycle('match:started', {
        matchId: match.id,
        userId,
        readiness: { white: true, black: true },
        revision: match.revision,
      });
      return { startedNow: true, alreadyStarted: false, match };
    }
    this.logLifecycle('match:ready_ack', {
      matchId: match.id,
      userId,
      readiness: { white: Boolean(match.readyWhite), black: Boolean(match.readyBlack) },
      revision: match.revision,
    });
    return { startedNow: false, alreadyStarted: false, match };
  }

  /**
   * Aborts an unstarted or <2-ply match cleanly so ZERO permanent history, ratings,
   * XP/AP, wins/losses/draws, or PostgreSQL rows are created.
   */
  public abortOnlineMatch(
    matchId: string,
    reason: string,
    abortedByUserId: string | null = null,
  ): { matchId: string; reason: string; mode: MatchRecord['mode']; plyCount: number; abortedByUserId: string | null; participants: ReturnType<AscendraStore['getMatchParticipantsMeta']>; whiteUserId: string | null; blackUserId: string | null; abortWarning: string | null } | null {
    const match = this.matches.get(matchId);
    if (!match) return null;
    if (match.status === 'completed' || match.status === 'invalidated') return null;

    const participants = this.getMatchParticipantsMeta(match);
    const whiteUserId = match.whiteUserId;
    const blackUserId = match.blackUserId;

    // Lightweight in-memory abort abuse warning (never bans automatically)
    let abortWarning: string | null = null;
    if (abortedByUserId) {
      const now = Date.now();
      const cutoff = now - 5 * 60_000;
      const hist = (this.userAbortHistory.get(abortedByUserId) ?? []).filter((ts) => ts >= cutoff);
      hist.push(now);
      this.userAbortHistory.set(abortedByUserId, hist);
      if (hist.length >= 3) {
        abortWarning = 'Frequent early aborts detected. Repeated aborts may temporarily limit matchmaking.';
      }
    }

    // Delete match & any linked analysis jobs / pending challenge refs cleanly
    this.matches.delete(matchId);
    this.pendingOnlineCreations.delete(matchId);
    for (const [code, room] of this.privateRooms) {
      if (room.matchId === matchId) this.privateRooms.delete(code);
    }
    for (const [jobId, job] of this.analysisJobs.entries()) {
      if (job.matchId === matchId) this.analysisJobs.delete(jobId);
    }
    for (const ch of this.friendChallenges.values()) {
      if (ch.matchId === matchId) ch.matchId = null;
    }
    this.abortedMatchIdsToDelete.add(matchId);
    this.onMatchAborted?.(matchId);

    this.logLifecycle('match:aborted', {
      matchId,
      reason,
      abortedByUserId,
      plyCount: match.moves.length,
      revision: (match.revision ?? 1) + 1,
    });
    return {
      matchId,
      reason,
      mode: match.mode,
      plyCount: match.moves.length,
      abortedByUserId,
      participants,
      whiteUserId,
      blackUserId,
      abortWarning,
    };
  }

  public applyOnlineMove(matchId: string, userId: string, uci: string, expectedPly?: number) {
    if (!userId) throw new DomainError(403, 'Not a participant');
    if (expectedPly !== undefined) {
      const match = this.matches.get(matchId);
      if (!match || (match.whiteUserId !== userId && match.blackUserId !== userId)) {
        throw new DomainError(403,'Not a participant','NOT_PARTICIPANT');
      }
      if (match.moves.length !== expectedPly) throw new DomainError(409,'Position changed; resynchronize before moving.','STALE_MOVE');
    }
    return this.applyOnlineMoveInternal(matchId, userId, uci);
  }

  private applyOnlineMoveInternal(matchId: string, userId: string | null, uci: string) {
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.status === 'waiting_for_players') {
      throw new DomainError(409, 'Waiting for both players to join before starting moves', 'WAITING_FOR_PLAYERS');
    }
    if (match.status !== 'active') throw new DomainError(409, 'Match is not active');

    const activeColor = match.currentFen.split(' ')[1]; // 'w' or 'b'
    const expectedUser = activeColor === 'w' ? match.whiteUserId : match.blackUserId;
    if (expectedUser !== userId) {
      throw new DomainError(403, 'Not your turn', 'NOT_YOUR_TURN');
    }

    const now = Date.now();
    const elapsedMs = match.lastMoveAtMs != null ? Math.max(0, now - match.lastMoveAtMs) : 0;

    // Invalid moves must not deduct the elapsed interval multiple times.
    const result = validateAndApplyMove(match.currentFen, uci, match.fenHistory, match.pgn);
    if (!result) throw new DomainError(400, 'Illegal move', 'ILLEGAL_MOVE');
    // Server-authoritative clock check before applying move (applies from ply 1!)
    if (match.initialSeconds > 0) {
      if (activeColor === 'w') {
        match.whiteTimeMs -= elapsedMs;
        if (match.whiteTimeMs <= 0) {
          match.whiteTimeMs = 0;
          if (this.isOnlineAiMatch(match) && !match.whiteUserId) {
            const aborted = this.abortOnlineMatch(match.id, 'ai_engine_timeout', null);
            return { timeout: true, aborted: true, abortInfo: aborted, match: { ...match, status: 'aborted' as const, outcome: 'aborted' as const, terminationReason: 'ai_engine_timeout' } };
          }
          if (match.moves.length < 2) {
            const aborted = this.abortOnlineMatch(match.id, 'aborted_timeout', match.whiteUserId);
            return { timeout: true, aborted: true, abortInfo: aborted, match: { ...match, status: 'aborted' as const, outcome: 'aborted' as const, terminationReason: 'aborted_timeout' } };
          }
          const adj = adjudicateTimeout(match.currentFen, 'w');
          this.finalizeOnlineMatch(match, adj.outcome, adj.terminationReason);
          return { timeout: true, match };
        }
      } else {
        match.blackTimeMs -= elapsedMs;
        if (match.blackTimeMs <= 0) {
          match.blackTimeMs = 0;
          if (this.isOnlineAiMatch(match) && !match.blackUserId) {
            const aborted = this.abortOnlineMatch(match.id, 'ai_engine_timeout', null);
            return { timeout: true, aborted: true, abortInfo: aborted, match: { ...match, status: 'aborted' as const, outcome: 'aborted' as const, terminationReason: 'ai_engine_timeout' } };
          }
          if (match.moves.length < 2) {
            const aborted = this.abortOnlineMatch(match.id, 'aborted_timeout', match.blackUserId);
            return { timeout: true, aborted: true, abortInfo: aborted, match: { ...match, status: 'aborted' as const, outcome: 'aborted' as const, terminationReason: 'aborted_timeout' } };
          }
          const adj = adjudicateTimeout(match.currentFen, 'b');
          this.finalizeOnlineMatch(match, adj.outcome, adj.terminationReason);
          return { timeout: true, match };
        }
      }
    }

    if (match.initialSeconds > 0) {
      const incMs = match.incrementSeconds * 1000;
      if (activeColor === 'w') match.whiteTimeMs += incMs;
      else match.blackTimeMs += incMs;
    }

    match.currentFen = result.fenAfter;
    match.pgn = result.pgn;
    match.lastMoveAtMs = now;
    match.drawOfferedBy = null;
    match.revision = (match.revision ?? 1) + 1;
    match.fenHistory.push(result.fenAfter);
    match.moves.push({
      ply: match.moves.length + 1,
      san: result.san,
      uci: result.uci,
      fenAfter: result.fenAfter,
      elapsedMs,
      serverTimestamp: new Date(now).toISOString(),
    });

    if (result.isGameOver && result.outcome && result.terminationReason) {
      this.finalizeOnlineMatch(match, result.outcome, result.terminationReason);
    }

    return { timeout: false, move: result, match };
  }

  /**
   * Computes live elapsed time for the active side without requiring a legal move
   * and immediately adjudicates timeout (or aborts if < 2 plies!).
   */
  public claimOnlineTimeout(matchId: string, now = Date.now()): { timedOut: boolean; aborted?: boolean; abortInfo?: ReturnType<AscendraStore['abortOnlineMatch']>; remainingMs: number; match: MatchRecord } {
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.status !== 'active') {
      return { timedOut: match.terminationReason?.includes('timeout') ?? false, remainingMs: 0, match };
    }
    if (match.initialSeconds <= 0) {
      return { timedOut: false, remainingMs: Number.MAX_SAFE_INTEGER, match };
    }
    const activeColor = match.currentFen.split(' ')[1] as 'w' | 'b';
    const elapsedMs = match.lastMoveAtMs != null ? Math.max(0, now - match.lastMoveAtMs) : 0;
    const baseRemaining = activeColor === 'w' ? match.whiteTimeMs : match.blackTimeMs;
    const remaining = baseRemaining - elapsedMs;
    if (remaining <= 0) {
      if (activeColor === 'w') match.whiteTimeMs = 0;
      else match.blackTimeMs = 0;
      if (this.isOnlineAiMatch(match) && !(activeColor === 'w' ? match.whiteUserId : match.blackUserId)) {
        const abortInfo = this.abortOnlineMatch(match.id, 'ai_engine_timeout', null);
        return { timedOut: true, aborted: true, abortInfo, remainingMs: 0,
          match: { ...match, status: 'aborted', outcome: 'aborted', terminationReason: 'ai_engine_timeout' } };
      }
      if (match.moves.length < 2) {
        const timedOutUser = activeColor === 'w' ? match.whiteUserId : match.blackUserId;
        const abortInfo = this.abortOnlineMatch(match.id, 'aborted_timeout', timedOutUser);
        return {
          timedOut: true,
          aborted: true,
          abortInfo,
          remainingMs: 0,
          match: { ...match, status: 'aborted', outcome: 'aborted', terminationReason: 'aborted_timeout' },
        };
      }
      const adj = adjudicateTimeout(match.currentFen, activeColor);
      this.finalizeOnlineMatch(match, adj.outcome, adj.terminationReason);
      return { timedOut: true, remainingMs: 0, match };
    }
    return { timedOut: false, remainingMs: remaining, match };
  }

  /** A claim is not an offer: only the side to move may claim an already
   * reached repetition / 50-move draw, independently of the opponent. */
  public onlineDrawClaimReason(match: MatchRecord): 'threefold_repetition' | 'fifty_move_rule' | null {
    if (match.status !== 'active' || !['ranked_online','casual_online','friend_online'].includes(match.mode)) return null;
    if (countPositionRepetitions(match.fenHistory, match.currentFen) >= 3) return 'threefold_repetition';
    if (getHalfmoveClock(match.currentFen) >= 100) return 'fifty_move_rule';
    return null;
  }

  public claimOnlineDraw(matchId: string, userId: string): ReturnType<AscendraStore['claimOnlineTimeout']> {
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.whiteUserId !== userId && match.blackUserId !== userId) throw new DomainError(403, 'Not a participant');
    if (match.status !== 'active') throw new DomainError(409, 'Match not active');
    const turnUser = match.currentFen.split(' ')[1] === 'w' ? match.whiteUserId : match.blackUserId;
    if (turnUser !== userId) throw new DomainError(409, 'Only the side to move may claim a draw', 'NOT_YOUR_TURN');
    const reason = this.onlineDrawClaimReason(match);
    if (!reason) throw new DomainError(400, 'No threefold repetition or 50-move draw is currently available', 'DRAW_CLAIM_INVALID');
    // A late claim cannot convert a flag fall into a draw.
    const clock = this.claimOnlineTimeout(matchId);
    if (clock.timedOut) return clock;
    this.finalizeOnlineMatch(match, 'draw', reason);
    return { timedOut: false, remainingMs: clock.remainingMs, match };
  }

  public resignOnlineMatch(matchId: string, userId: string) {
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.status !== 'active' && match.status !== 'waiting_for_players') {
      throw new DomainError(409, 'Match is not active');
    }
    if (match.whiteUserId !== userId && match.blackUserId !== userId) {
      throw new DomainError(403, 'Not a participant');
    }
    // Mandatory Phase 8 abort rule: < 2 plies (before BOTH sides play 1 legal move) MUST abort!
    if (match.moves.length < 2) {
      const abortInfo = this.abortOnlineMatch(match.id, 'aborted_by_player', userId);
      return {
        ...match,
        status: 'aborted' as const,
        outcome: 'aborted' as const,
        terminationReason: 'aborted_by_player',
        abortedByUserId: userId,
        abortWarning: abortInfo?.abortWarning ?? null,
      };
    }
    const outcome = match.whiteUserId === userId ? 'black_win' : 'white_win';
    this.finalizeOnlineMatch(match, outcome, 'resignation');
    return match;
  }

  public finalizeOnlineMatch(
    match: MatchRecord,
    outcome: 'white_win' | 'black_win' | 'draw' | 'aborted',
    terminationReason: string,
  ) {
    if (match.status !== 'active') return;
    match.status = outcome === 'aborted' ? 'aborted' : 'completed';
    match.outcome = outcome;
    match.terminationReason = terminationReason;
    match.completedAt = new Date().toISOString();
    match.pgn = this.getDisplayPgn(match);
    match.pgnHash = computeCanonicalPgnHash(match.initialFen, match.moves.map((m) => m.uci));
    match.durationSeconds = Math.max(0, Math.round((Date.parse(match.completedAt) - Date.parse(match.createdAt)) / 1000));
    match.matchClassification =
      this.isOnlineAiMatch(match) ? 'HUMAN_VS_AI_FALLBACK' : match.mode === 'ranked_online'
        ? 'HUMAN_VS_HUMAN_RANKED'
        : match.mode === 'casual_online' || match.mode === 'friend_online'
          ? 'HUMAN_VS_HUMAN_CASUAL'
          : match.mode === 'bot_campaign'
            ? 'CAMPAIGN'
            : 'HUMAN_VS_AI_PRACTICE';

    // Schedule durable automatic Normal Review asynchronously (never blocks completion/ratings/rewards!)
    if (outcome !== 'aborted' && match.moves.length >= 2) {
      for (const participant of new Set([match.whiteUserId, match.blackUserId])) {
        if (participant) this.ensureAnalysisJob(match, 'normal', 3, participant);
      }
    }

    if (this.isOnlineAiMatch(match)) {
      this.finalizeOnlineAiResult(match);
      return;
    }
    const wId = match.whiteUserId;
    const bId = match.blackUserId;
    if (!wId || !bId) return;

    const wProg = this.onlineProgression.get(wId)!;
    const bProg = this.onlineProgression.get(bId)!;
    wProg.totalRecordedGames += 1;
    bProg.totalRecordedGames += 1;

    if (outcome === 'aborted') {
      wProg.abortedGames += 1;
      bProg.abortedGames += 1;
      return;
    }

    // Casual games remain unrated and never grant AP or ranked unlock credit.
    // Genuine completed games can receive participation XP under the same anti-farming safeguards.
    if (match.mode !== 'ranked_online' || match.timeCategory === 'untimed' || match.moves.length < 2 ||
        match.isCustomPosition || !isStandardStartFen(match.initialFen)) {
      match.ratingScope = 'unrated';
      if (match.mode === 'casual_online' || match.mode === 'friend_online') this.awardOnlineParticipationXp(match, false);
      return;
    }

    const elapsedList = match.moves.map((m) => m.elapsedMs);

    const wRecentQuick = this.countRecentQuickLosses(wId, match.id);
    const bRecentQuick = this.countRecentQuickLosses(bId, match.id);
    const pairCount = this.countRecentPairGames(wId, bId);

    const wScreen = screenMatchForFairPlay(this.config.economy, {
      userId: wId,
      opponentUserId: bId,
      mode: match.mode,
      plyCount: match.moves.length,
      terminationReason,
      moveElapsedMs: elapsedList.filter((_, idx) => idx % 2 === 0),
      recentQuickLossesInWindow: outcome === 'black_win' ? wRecentQuick : 0,
      recentGamesVsSameOpponent: pairCount,
      playerReportCount: this.countReportsAgainst(wId),
    });
    const bScreen = screenMatchForFairPlay(this.config.economy, {
      userId: bId,
      opponentUserId: wId,
      mode: match.mode,
      plyCount: match.moves.length,
      terminationReason,
      moveElapsedMs: elapsedList.filter((_, idx) => idx % 2 === 1),
      recentQuickLossesInWindow: outcome === 'white_win' ? bRecentQuick : 0,
      recentGamesVsSameOpponent: pairCount,
      playerReportCount: this.countReportsAgainst(bId),
    });

    if (wScreen.recommendedAction !== 'clear' || bScreen.recommendedAction !== 'clear') {
      match.fairPlayStatus = 'pending_verification';
      wProg.pendingVerificationGames += 1;
      bProg.pendingVerificationGames += 1;
      const flaggedUserId = wScreen.riskScore >= bScreen.riskScore ? wId : bId;
      const worst = wScreen.riskScore >= bScreen.riskScore ? wScreen : bScreen;
      const invId = crypto.randomUUID();
      this.investigations.set(invId, {
        id: invId,
        userId: flaggedUserId,
        matchId: match.id,
        triggerReason: worst.explanation,
        signals: worst.flags,
        riskScore: worst.riskScore,
        status: 'open',
        resolutionNotes: null,
        createdAt: new Date().toISOString(),
        resolvedAt: null,
      });
      return;
    }

    this.applyVerifiedRankedResult(match);
  }

  /** Apply the same ranked result pipeline after normal screening or a moderator clears a hold.
   * Rating scope plus the two persisted rating deltas are the idempotency marker.
   * The registration counters are intentionally handled only by finalizeOnlineMatch.
   */
  private applyVerifiedRankedResult(match: MatchRecord): boolean {
    const { whiteUserId: wId, blackUserId: bId, outcome } = match;
    if (match.mode !== 'ranked_online' || match.timeCategory === 'untimed' ||
        match.status !== 'completed' || match.fairPlayStatus !== 'clear' ||
        !match.isRewardEligible || !wId || !bId || wId === bId || match.moves.length < 2 ||
        match.isCustomPosition || !isStandardStartFen(match.initialFen) ||
        (outcome !== 'white_win' && outcome !== 'black_win' && outcome !== 'draw') ||
        match.ratingScope === 'human_competitive' || match.ratingDeltaWhite != null ||
        match.ratingDeltaBlack != null) return false;
    const wProg = this.onlineProgression.get(wId)!;
    const bProg = this.onlineProgression.get(bId)!;
    const cat = match.timeCategory as TimeCategory;

    const cutoff = Date.now() - this.config.economy.antiFarming.sameOpponentCollusionWindowHours * 3_600_000;
    const previouslyRated = [...this.matches.values()].filter(m => m.id !== match.id && m.status === 'completed' &&
      m.ratingScope === 'human_competitive' && ((m.whiteUserId === wId && m.blackUserId === bId) ||
      (m.whiteUserId === bId && m.blackUserId === wId)) && Date.parse(m.completedAt ?? m.createdAt) >= cutoff).length;
    if (previouslyRated >= this.config.economy.antiFarming.sameOpponentRankedGamesThreshold) {
      match.ratingScope = 'unrated';
      match.isRewardEligible = false;
      return false;
    }
    // Verified Ranked Game! Update only the server-classified Glicko-2 category.
    const wRatingMap = this.ratings.get(wId)!;
    const bRatingMap = this.ratings.get(bId)!;
    const wBefore = this.getCategoryRating(wId, cat);
    const bBefore = this.getCategoryRating(bId, cat);

    const wScore: 0 | 0.5 | 1 = outcome === 'white_win' ? 1 : outcome === 'draw' ? 0.5 : 0;
    const bScore: 0 | 0.5 | 1 = outcome === 'black_win' ? 1 : outcome === 'draw' ? 0.5 : 0;

    const wAfter = categoryRatingAfter(wBefore, bBefore, wScore);
    const bAfter = categoryRatingAfter(bBefore, wBefore, bScore);

    wRatingMap[cat] = wAfter;
    bRatingMap[cat] = bAfter;
    match.ratingSystem = CATEGORY_RATING_SYSTEM;
    match.ratingSettledAt = new Date().toISOString();

    match.ratingDeltaWhite = Math.round((wAfter.rating - wBefore.rating) * 100) / 100;
    match.ratingDeltaBlack = Math.round((bAfter.rating - bBefore.rating) * 100) / 100;
    match.whiteRatingBefore = wBefore.rating;
    match.whiteRatingAfter = wAfter.rating;
    match.blackRatingBefore = bBefore.rating;
    match.blackRatingAfter = bAfter.rating;
    match.ratingScope = 'human_competitive';
    match.opponentFixedRating = false;

    // Separate verified counters
    wProg.verifiedRankedGames += 1;
    bProg.verifiedRankedGames += 1;
    if (outcome === 'white_win') {
      wProg.verifiedRankedWins += 1;
      bProg.losses += 1;
    } else if (outcome === 'black_win') {
      bProg.verifiedRankedWins += 1;
      wProg.losses += 1;
    } else {
      wProg.draws += 1;
      bProg.draws += 1;
    }

    const rewardEconomy = economyWithOnlineRewardTier(this.config.economy, cat, match.onlineRewardTierSnapshot);
    const wReward = computeOnlineReward(rewardEconomy, {
      timeCategory: cat,
      result: wScore === 1 ? 'win' : wScore === 0.5 ? 'draw' : 'loss',
      plyCount: match.moves.length,
      opponentRating: bBefore.rating,
      playerRating: wBefore.rating,
      wasComeback: false,
      isLegitimateCompletion: true,
      isRewardEligible: true,
    });
    const bReward = computeOnlineReward(rewardEconomy, {
      timeCategory: cat,
      result: bScore === 1 ? 'win' : bScore === 0.5 ? 'draw' : 'loss',
      plyCount: match.moves.length,
      opponentRating: wBefore.rating,
      playerRating: bBefore.rating,
      wasComeback: false,
      isLegitimateCompletion: true,
      isRewardEligible: true,
    });

    match.xpAwardedWhite = wReward.xp;
    match.apAwardedWhite = wReward.ap;
    match.xpAwardedBlack = bReward.xp;
    match.apAwardedBlack = bReward.ap;

    this.creditXp(wId, wReward.xp, wReward.reason, match.id);
    if (wReward.ap > 0) this.mutateAp(wId, wReward.ap, wReward.reason, match.id);
    this.creditXp(bId, bReward.xp, bReward.reason, match.id);
    if (bReward.ap > 0) this.mutateAp(bId, bReward.ap, bReward.reason, match.id);
    return true;
  }

  private recentRatedAiPairCount(match: MatchRecord, uid: string): number {
    const cutoff = Date.now() - this.config.economy.antiFarming.sameOpponentCollusionWindowHours * 3_600_000;
    return [...this.matches.values()].filter(m => m.id !== match.id &&
      m.aiIdentityId === match.aiIdentityId && (m.whiteUserId === uid || m.blackUserId === uid) &&
      (m.ratingSystem === 'overall_v1' || m.ratingSystem === CATEGORY_RATING_SYSTEM) && m.status === 'completed' && Date.parse(m.completedAt ?? m.createdAt) >= cutoff).length;
  }

  private finalizeOnlineAiResult(match: MatchRecord): void {
    const uid = match.whiteUserId ?? match.blackUserId;
    if (!uid) return;
    const progress = this.onlineProgression.get(uid);
    if (progress) {
      progress.totalRecordedGames++;
      if (match.status === 'aborted') progress.abortedGames++;
    }
    match.opponentFixedRating = true;
    if (match.mode === 'casual_online') {
      match.ratingScope = 'unrated';
      this.awardOnlineParticipationXp(match, false);
      return;
    }
    if (match.status !== 'completed' || match.mode !== 'ranked_online' || !match.isRewardEligible ||
        match.moves.length < 2 || match.isCustomPosition || match.fairPlayStatus !== 'clear') {
      match.ratingScope = 'unrated';
      return;
    }
    // The same-AI cap is enforced across time formats, regardless of outcome.
    const pairCount = this.recentRatedAiPairCount(match, uid);
    if (pairCount >= this.config.economy.antiFarming.sameOpponentRankedGamesThreshold) {
      match.isRewardEligible = false;
      match.ratingScope = 'unrated';
      return;
    }
    const humanWhite = match.playerColor === 'white';
    const humanLost = match.outcome === (humanWhite ? 'black_win' : 'white_win');
    const isQuickLoss = humanLost && match.terminationReason === 'resignation' &&
      match.moves.length <= this.config.economy.antiFarming.suspiciousResignPliesThreshold;
    const screen = screenMatchForFairPlay(this.config.economy, {
      userId: uid,
      opponentUserId: match.aiIdentityId ?? null,
      mode: match.mode,
      plyCount: match.moves.length,
      terminationReason: match.terminationReason ?? 'unknown',
      moveElapsedMs: match.moves.filter(m => (m.ply % 2 === 1) === humanWhite).map(m => m.elapsedMs),
      recentQuickLossesInWindow: isQuickLoss ? this.countRecentQuickLosses(uid, match.id) : 0,
      recentGamesVsSameOpponent: pairCount,
      playerReportCount: this.countReportsAgainst(uid),
    });
    if (screen.recommendedAction !== 'clear') {
      match.fairPlayStatus = 'pending_verification';
      if (progress) progress.pendingVerificationGames++;
      const id = crypto.randomUUID();
      this.investigations.set(id, {
        id,userId:uid,matchId:match.id,triggerReason:screen.explanation,signals:screen.flags,
        riskScore:screen.riskScore,status:'open',resolutionNotes:null,
        createdAt:new Date().toISOString(),resolvedAt:null,
      });
      return;
    }
    this.settleOnlineAiMatch(match);
  }

  private settleOnlineAiMatch(match: MatchRecord): boolean {
    const uid = match.whiteUserId ?? match.blackUserId;
    const ai = match.aiIdentityId ? this.aiIdentities.get(match.aiIdentityId) : null;
    if (!uid || !ai || match.ratingScope || match.ratingDeltaWhite != null || match.ratingDeltaBlack != null) return false;
    if (!this.isOnlineAiMatch(match) || match.status !== 'completed' ||
        match.mode !== 'ranked_online' || !match.isRewardEligible || match.isCustomPosition ||
        match.moves.length < 2 || match.fairPlayStatus !== 'clear' || !isStandardStartFen(match.initialFen) ||
        !['white_win','black_win','draw'].includes(match.outcome ?? '')) return false;
    if (this.recentRatedAiPairCount(match, uid) >= this.config.economy.antiFarming.sameOpponentRankedGamesThreshold) {
      match.isRewardEligible = false;
      match.ratingScope = 'unrated';
      return false;
    }
    const cat = match.timeCategory as TimeCategory;
    const before = this.getCategoryRating(uid, cat);
    const fixed = { ...ai.ratings[cat], rating: ai.calibratedStrengthElo };
    const humanWhite = match.playerColor === 'white';
    const result: 0 | 0.5 | 1 = match.outcome === 'draw' ? 0.5 :
      match.outcome === (humanWhite ? 'white_win' : 'black_win') ? 1 : 0;
    const after = categoryRatingAfter(before, fixed, result);
    this.ratings.get(uid)![cat] = after;
    const delta = Math.round((after.rating - before.rating) * 100) / 100;
    match.ratingScope = 'human_competitive';
    match.ratingSystem = CATEGORY_RATING_SYSTEM;
    match.ratingSettledAt = new Date().toISOString();
    match.whiteRatingBefore = humanWhite ? before.rating : fixed.rating;
    match.whiteRatingAfter = humanWhite ? after.rating : fixed.rating;
    match.blackRatingBefore = humanWhite ? fixed.rating : before.rating;
    match.blackRatingAfter = humanWhite ? fixed.rating : after.rating;
    match.ratingDeltaWhite = humanWhite ? delta : 0;
    match.ratingDeltaBlack = humanWhite ? 0 : delta;
    const stats = ai.statsByTimeControl[cat];
    ai.totalGames++; stats.games++;
    if (result === 1) { ai.losses++; stats.losses++; }
    else if (result === 0) { ai.wins++; stats.wins++; }
    else { ai.draws++; stats.draws++; }
    ai.lastMatchAt = match.completedAt;
    // Ranked AI grants XP for a genuine completed game, but never AP or
    // campaign/Veteran credit; those retain their verified human-only requirements.
    this.awardOnlineParticipationXp(match, true, before.rating);
    return true;
  }

  /**
   * Participation XP for completed authoritative online AI and casual games.
   * This does not change rating, AP, ranked counters, or offline campaign gates.
   * Award once per match/player; cap repeated same-opponent XP across modes.
   * A genuine fast checkmate can earn XP, but two-move resign/timeout loops cannot.
   */
  private awardOnlineParticipationXp(match: MatchRecord, rankedAi: boolean, humanRatingBefore?: number): void {
    const aiMatch = this.isOnlineAiMatch(match);
    if (rankedAi && (!aiMatch || match.ratingScope !== 'human_competitive' || !match.isRewardEligible)) return;
    if (!rankedAi && match.mode !== 'casual_online' && match.mode !== 'friend_online') return;
    if (match.status !== 'completed' || match.fairPlayStatus !== 'clear' ||
        match.timeCategory === 'untimed' || match.isCustomPosition || !isStandardStartFen(match.initialFen) ||
        !['white_win','black_win','draw'].includes(match.outcome ?? '') || match.moves.length < 2 ||
        (!aiMatch && match.verificationLevel !== 'human_online_authoritative')) return;
    const af = this.config.economy.antiFarming;
    if (match.terminationReason !== 'checkmate' && match.moves.length <= af.suspiciousResignPliesThreshold) return;
    const w = match.whiteUserId;
    const b = match.blackUserId;
    if (!aiMatch && (!w || !b || w === b)) return;
    const ai = aiMatch && match.aiIdentityId ? this.aiIdentities.get(match.aiIdentityId) : null;
    if (aiMatch && !ai) return;
    const cat = match.timeCategory as TimeCategory;
    const resultFor = (white: boolean) => match.outcome === 'draw' ? 'draw' as const :
      match.outcome === (white ? 'white_win' : 'black_win') ? 'win' as const : 'loss' as const;
    const cutoff = Date.now() - af.sameOpponentCollusionWindowHours * 3_600_000;
    const samePair = (m: MatchRecord) => aiMatch
      ? m.aiIdentityId === match.aiIdentityId && (m.whiteUserId === (w ?? b) || m.blackUserId === (w ?? b))
      : (m.whiteUserId === w && m.blackUserId === b) || (m.whiteUserId === b && m.blackUserId === w);
    const prior = [...this.matches.values()].filter(m =>
      m.id !== match.id && m.status === 'completed' && samePair(m) &&
      Date.parse(m.completedAt ?? m.createdAt) >= cutoff &&
      (m.xpAwardedWhite > 0 || m.xpAwardedBlack > 0)).length;
    if (prior >= af.sameOpponentRankedGamesThreshold) return;
    const players = [{uid:w,white:true},{uid:b,white:false}].filter(
      (p): p is {uid:string;white:boolean} => !!p.uid);
    // The ranked AI result already passed screening or a moderator explicitly cleared it.
    if (!rankedAi) {
      const blocked = players.some(({uid,white}) => {
        const quickLoss = resultFor(white) === 'loss' && match.terminationReason === 'resignation' &&
          match.moves.length <= af.suspiciousResignPliesThreshold;
        const screened = screenMatchForFairPlay(this.config.economy, {
          userId: uid, opponentUserId: ai?.id ?? (white ? b : w),
          mode:match.mode, plyCount:match.moves.length, terminationReason:match.terminationReason ?? 'unknown',
          moveElapsedMs:match.moves.filter(m => (m.ply % 2 === 1) === white).map(m => m.elapsedMs),
          recentQuickLossesInWindow: quickLoss ? this.countRecentQuickLosses(uid, match.id) : 0,
          recentGamesVsSameOpponent:prior, playerReportCount:this.countReportsAgainst(uid),
        });
        return screened.recommendedAction !== 'clear';
      });
      if (blocked) return;
    }
    const economy = rankedAi ? economyWithOnlineRewardTier(this.config.economy,cat,match.onlineRewardTierSnapshot) : this.config.economy;
    for (const {uid,white} of players) {
      // Award marker also lives in the XP ledger so a stale replay cannot double-credit.
      if ((white ? match.xpAwardedWhite : match.xpAwardedBlack) > 0 ||
          this.xpTransactions.some(tx => tx.matchId === match.id && tx.userId === uid && tx.amount > 0)) continue;
      const opponentId=white ? b : w;
      const playerRating=rankedAi && humanRatingBefore !== undefined ? humanRatingBefore : this.getCategoryRating(uid,cat).rating;
      const opponentRating=ai?.calibratedStrengthElo ?? (opponentId ? this.getCategoryRating(opponentId,cat).rating : playerRating);
      const result=resultFor(white);
      const reward=computeOnlineReward(economy,{
        timeCategory:cat,result,plyCount:match.moves.length,opponentRating,playerRating,
        wasComeback:false,isLegitimateCompletion:true,isRewardEligible:true,
      });
      // Casual is lower stakes; only ranked AI receives full category XP.
      const xp=rankedAi ? reward.xp : Math.floor(reward.xp / 2);
      if (xp <= 0) continue;
      if (white) match.xpAwardedWhite=xp; else match.xpAwardedBlack=xp;
      this.creditXp(uid,xp,`online_${rankedAi ? 'ranked_ai' : 'casual'}_${cat}_${result}`,match.id);
    }
  }

  private releasePendingCounters(match: MatchRecord): void {
    if (match.mode !== 'ranked_online' || match.timeCategory === 'untimed') return;
    for (const userId of new Set([match.whiteUserId, match.blackUserId])) {
      if (!userId) continue;
      const prog = this.onlineProgression.get(userId);
      if (prog) prog.pendingVerificationGames = Math.max(0, prog.pendingVerificationGames - 1);
    }
  }

  private releaseClearedMatch(matchId: string, repairLegacyClear = false): void {
    const match = this.matches.get(matchId);
    if (!match || match.status !== 'completed' ||
        match.fairPlayStatus === 'invalidated' || match.fairPlayStatus === 'flagged') return;
    // Clearing one case must not override other unresolved or sanctioned cases on this match.
    const cases = [...this.investigations.values()].filter((i) => i.matchId === matchId);
    if (cases.length === 0 || cases.some((i) => i.status !== 'cleared')) return;

    const wasPending = match.fairPlayStatus === 'pending_verification';
    if (!wasPending && !repairLegacyClear) return;
    match.fairPlayStatus = 'clear';
    const applied = this.isOnlineAiMatch(match) ? this.settleOnlineAiMatch(match) : this.applyVerifiedRankedResult(match);
    if (wasPending || (repairLegacyClear && applied)) this.releasePendingCounters(match);
  }

  private countRecentQuickLosses(userId: string, excludeMatchId: string): number {
    const windowMs = this.config.economy.antiFarming.repeatedQuickLossWindowMinutes * 60 * 1000;
    const cutoff = Date.now() - windowMs;
    let count = 0;
    for (const m of this.matches.values()) {
      // The screening engine adds the current loss itself. Only count prior
      // authoritative ranked games, not imported/offline/practice records.
      if (m.id === excludeMatchId || m.status !== 'completed' || !m.completedAt ||
          m.mode !== 'ranked_online' || m.fairPlayStatus === 'invalidated' ||
          m.isCustomPosition || !isStandardStartFen(m.initialFen) ||
          m.timeCategory === 'untimed' || m.moves.length < 2) continue;
      const human = m.verificationLevel === 'human_online_authoritative' &&
        Boolean(m.whiteUserId && m.blackUserId && m.whiteUserId !== m.blackUserId &&
          !m.aiIdentityId && !m.botId);
      if (!human && !this.isOnlineAiMatch(m)) continue;
      if (Date.parse(m.completedAt) < cutoff) continue;
      if (m.terminationReason !== 'resignation') continue;
      if (m.moves.length > this.config.economy.antiFarming.suspiciousResignPliesThreshold) continue;
      const lost =
        (m.whiteUserId === userId && m.outcome === 'black_win') ||
        (m.blackUserId === userId && m.outcome === 'white_win');
      if (lost) count++;
    }
    return count;
  }

  private countRecentPairGames(u1: string, u2: string): number {
    const windowMs = this.config.economy.antiFarming.sameOpponentCollusionWindowHours * 3600 * 1000;
    const cutoff = Date.now() - windowMs;
    let count = 0;
    for (const m of this.matches.values()) {
      if (m.mode !== 'ranked_online') continue;
      if (Date.parse(m.createdAt) < cutoff) continue;
      const samePair =
        (m.whiteUserId === u1 && m.blackUserId === u2) ||
        (m.whiteUserId === u2 && m.blackUserId === u1);
      if (samePair) count++;
    }
    return count;
  }

  private countReportsAgainst(userId: string): number {
    const uniqueReporters = new Set<string>();
    for (const r of this.reports.values()) {
      if (r.reportedUserId === userId && !['dismissed','rejected'].includes(r.status) && ['engine_assistance','collusion','sandbagging','rating_farming'].includes(r.category) && r.reporterId !== userId) uniqueReporters.add(r.reporterId);
    }
    return uniqueReporters.size;
  }

  /**
   * Resolves a Fair Play investigation. On confirmed cheating:
   * - Bans account
   * - Reverses fraudulent XP & AP
   * - Revokes fraudulently acquired armies
   * - Invalidates rating gains & compensates affected opponents
   */
  public resolveInvestigation(
    actorUserId: string,
    investigationId: string,
    decision: 'cleared' | 'sanctioned',
    notes: string,
  ) {
    const inv = this.investigations.get(investigationId);
    if (!inv) throw new DomainError(404, 'Investigation not found');
    if (inv.status === 'cleared' || inv.status === 'sanctioned') {
      if (inv.status !== decision) throw new DomainError(409, 'Investigation already resolved', 'INVESTIGATION_ALREADY_RESOLVED');
      if (decision === 'cleared') {
        // A previous application version marked held matches clear without applying
        // ratings or rewards. An explicit repeat clear can safely repair such records.
        if (inv.matchId) this.releaseClearedMatch(inv.matchId, true);
        return { investigation: inv };
      }
      const sanction = [...this.sanctions.values()].find((s) => s.investigationId === inv.id);
      return { investigation: inv, ...(sanction ? { sanction } : {}) };
    }

    assertNotOwner(this,inv.userId);
    const user = this.users.get(inv.userId);
    const profile = this.profiles.get(inv.userId);
    if (decision === 'sanctioned' && (!user || !profile)) throw new DomainError(404, 'Target user not found');

    inv.status = decision;
    inv.resolutionNotes = notes;
    inv.resolvedAt = new Date().toISOString();

    if (decision === 'cleared') {
      if (inv.matchId) this.releaseClearedMatch(inv.matchId);
      this.logAudit(actorUserId, 'investigation_cleared', 'investigation', inv.id, { notes });
      return { investigation: inv };
    }

    if (!user || !profile) throw new DomainError(404, 'Target user not found');
    user.status = 'banned';

    // Revoke XP & AP earned through flagged matches (or full balance if confirmed severe cheat)
    const xpRevoked = profile.totalXp;
    const apRevoked = profile.apBalance;
    if (xpRevoked > 0) this.creditXp(user.id, -xpRevoked, 'fair_play_sanction_revocation', inv.matchId);
    if (apRevoked > 0) this.mutateAp(user.id, -apRevoked, 'fair_play_sanction_revocation', inv.matchId);

    const ownership = this.armyOwnership.get(user.id)!;
    const armiesRevoked: string[] = [];
    for (const rec of ownership.values()) {
      if (!rec.revoked) {
        rec.revoked = true;
        rec.revokedReason = notes;
        armiesRevoked.push(rec.armyId);
      }
    }

    // Revoke titles and reset equipped army
    for (const t of this.userTitles.get(user.id) ?? []) {
      t.revoked = true;
    }
    profile.equippedArmyId = 'standard';

    // Roll back affected ranked games & compensate opponents
    const prog = this.onlineProgression.get(user.id)!;
    for (const m of this.matches.values()) {
      if (m.whiteUserId !== user.id && m.blackUserId !== user.id) continue;
      if (m.mode !== 'ranked_online') continue;
      if (m.status === 'completed') {
        if (m.fairPlayStatus === 'pending_verification') this.releasePendingCounters(m);
        m.status = 'invalidated';
        m.fairPlayStatus = 'invalidated';
        prog.invalidatedGames += 1;

        const isCheaterWhite = m.whiteUserId === user.id;
        const opponentId = isCheaterWhite ? m.blackUserId : m.whiteUserId;
        const migratedPoint = m.ratingSystem === 'overall_v1'
          ? this.migratedCategoryRatingPoints.find(p => p.matchId === m.id && p.userId === opponentId) : undefined;
        const oppDelta = m.ratingSystem === 'overall_v1' ? migratedPoint?.delta : isCheaterWhite ? m.ratingDeltaBlack : m.ratingDeltaWhite;
        const category = migratedPoint?.timeCategory ?? m.timeCategory;
        if (opponentId && oppDelta != null && oppDelta < 0 && category !== 'untimed' &&
            (m.ratingSystem === CATEGORY_RATING_SYSTEM || migratedPoint)) {
          const oppRating = this.ratings.has(opponentId) ? this.getCategoryRating(opponentId, category) : undefined;
          if (oppRating) {
            const manualCompensation=this.auditLogs.filter(a=>a.entityId===opponentId&&a.details.matchId===m.id&&a.details.timeCategory===category&&['rating_refund_admin','rating_refund_admin_reversed'].includes(a.action))
              .reduce((sum,a)=>sum+Number(a.details.delta??0),0);
            const refund=Math.max(0,Math.abs(oppDelta)-Math.max(0,manualCompensation));
            if(refund<=0)continue; // already compensated through a separate audited administrative refund
            const previous = oppRating.rating;
            oppRating.rating = Math.round((oppRating.rating + refund) * 100) / 100;
            oppRating.peakRating = Math.max(oppRating.peakRating ?? previous, oppRating.rating);
            this.logAudit(actorUserId, 'rating_refund_fair_play', 'user', opponentId, {matchId:m.id,timeCategory:category,previous,updated:oppRating.rating,delta:refund});
            this.pushNotification(
              opponentId,
              'fair_play_compensation',
              'Rating Adjusted — Fair Play',
              `We restored ${refund.toFixed(1)} ${category} rating points from a sanctioned opponent.`,
            );
          }
        }
      }
    }

    const sanction: SanctionRecord = {
      id: crypto.randomUUID(),
      userId: user.id,
      investigationId: inv.id,
      sanctionType: 'permanent_ban',
      reason: notes,
      xpRevoked,
      apRevoked,
      armiesRevoked,
      active: true,
      createdAt: new Date().toISOString(),
    };
    this.sanctions.set(sanction.id, sanction);
    this.logAudit(actorUserId, 'account_banned_sanctioned', 'user', user.id, {
      investigationId: inv.id,
      xpRevoked,
      apRevoked,
      armiesRevoked,
    });
    return { investigation: inv, sanction };
  }

  public getLeaderboard(timeCategory: TimeCategory | 'overall') {
    const cat: TimeCategory = timeCategory === 'overall' ? 'rapid' : timeCategory;
    const entries: Array<{
      userId: string;
      username: string;
      playerCode: string;
      rating: number;
      rd: number;
      gamesPlayed: number;
      provisional: boolean;
    }> = [];

    for (const user of this.users.values()) {
      // Banned or deleted accounts are strictly excluded from competitive leaderboards
      if (user.status === 'banned' || user.status === 'deleted' || playerRestricted(this,user.id,'leaderboard')) continue;
      const r = this.ratings.has(user.id) ? this.getCategoryRating(user.id, cat) : undefined;
      if (!r || r.gamesPlayed === 0) continue;
      entries.push({
        userId: user.id,
        username: user.username,
        playerCode: user.playerCode,
        rating: r.rating,
        rd: r.rd,
        gamesPlayed: r.gamesPlayed,
        provisional: r.provisional,
      });
    }
    return entries.sort((a, b) => b.rating - a.rating);
  }

  /**
   * Shared cross-platform leaderboards supporting `humans` (default official competitive),
   * `ai` (220 identities or 5-bot pilot using actual stored time-control ratings), and
   * `all` (combined with explicit AI badges & non-comparability disclaimer).
   * Equal ratings ALWAYS receive equal competition ranks (1, 2, 2, 4).
   */
  public queryLeaderboard(params: {
    timeCategory: TimeCategory | 'overall';
    category?: 'humans' | 'ai_competitive' | 'ai' | 'all';
    scope?: 'all' | 'pilot';
    country?: string;
    search?: string;
    page?: number;
    limit?: number;
    viewerUserId?: string | null;
  }) {
    const cat: TimeCategory = params.timeCategory === 'overall' ? 'rapid' : params.timeCategory;
    const category = params.category === 'ai_competitive' ? 'humans' : params.category ?? 'humans';
    const scope = params.scope ?? 'all';
    const countryFilter = params.country?.trim().toUpperCase() || '';
    const q = params.search?.trim().toLowerCase() || '';
    const pilotSet = scope === 'pilot' ? new Set(PILOT_AI_HANDLES) : null;

    type Row = {
      id: string;
      userId?: string;
      username: string;
      handle: string;
      displayName: string;
      playerCode?: string;
      countryCode: string;
      countryFlag: string;
      avatarId: string;
      rating: number;
      rd: number;
      gamesPlayed: number;
      wins: number;
      losses: number;
      draws: number;
      isAi: boolean;
      fixedRating?: boolean;
      ratingScope?: 'human_competitive' | 'ai_competitive' | 'ai_fixed';
      provisional: boolean;
      rank: number;
    };

    const raw: Array<Omit<Row, 'rank'>> = [];

    if (category === 'humans' || category === 'all') {
      const replayed = new Map<string, Set<string>>();
      for (const point of this.migratedCategoryRatingPoints) {
        let users = replayed.get(point.matchId);
        if (!users) replayed.set(point.matchId, users = new Set());
        users.add(point.userId);
      }
      const stats = new Map<string, {wins: number; losses: number; draws: number}>();
      for (const m of this.matches.values()) {
        if (m.status !== 'completed' || this.matchRatingCategory(m) !== cat) continue;
        for (const id of new Set([m.whiteUserId, m.blackUserId])) {
          if (!id) continue;
          const delta = m.whiteUserId === id ? m.ratingDeltaWhite : m.ratingDeltaBlack;
          const legacy = !m.ratingSystem && m.mode === 'ranked_online' &&
            m.whiteUserId && m.blackUserId && m.fairPlayStatus === 'clear' && delta != null;
          if (m.ratingScope !== 'human_competitive' && !legacy) continue;
          if (m.ratingSystem === 'overall_v1' && !replayed.get(m.id)?.has(id)) continue;
          let row = stats.get(id);
          if (!row) stats.set(id, row = {wins: 0, losses: 0, draws: 0});
          if (m.outcome === 'draw') row.draws++;
          else if (m.outcome === (m.whiteUserId === id ? 'white_win' : 'black_win')) row.wins++;
          else if (m.outcome === 'white_win' || m.outcome === 'black_win') row.losses++;
        }
      }
      for (const user of this.users.values()) {
        if (user.status === 'banned' || user.status === 'deleted' || playerRestricted(this,user.id,'leaderboard')) continue;
        const r = this.ratings.has(user.id) ? this.getCategoryRating(user.id, cat) : undefined;
        if (!r || r.gamesPlayed === 0) continue;
        const prof = this.profiles.get(user.id);
        const showCountry = prof?.privacySettings?.showCountry ?? true;
        const cc = showCountry ? (prof?.countryCode ?? 'UN') : 'UN';
        const cInfo = getCountryByCode(cc);
        const {wins, losses, draws} = stats.get(user.id) ?? {wins: 0, losses: 0, draws: 0};
        raw.push({
          id: user.id,
          userId: user.id,
          username: user.username,
          handle: user.username,
          displayName: prof?.displayName ?? user.username,
          playerCode: user.playerCode,
          countryCode: cInfo.code,
          countryFlag: cInfo.flag,
          avatarId: 'standard_king',
          rating: Math.round(r.rating),
          rd: Math.round(r.rd),
          gamesPlayed: r.gamesPlayed,
          wins,
          losses,
          draws,
          isAi: false,
          provisional: r.provisional,
        });
      }
    }

    if (category === 'ai' || category === 'all') {
      for (const ai of this.aiIdentities.values()) {
        if (!ai.active) continue;
        if (pilotSet && !pilotSet.has(ai.handle)) continue;
        const r = ai.ratings[cat];
        if (!r) continue;
        const st = ai.statsByTimeControl[cat] ?? { games: 0, wins: 0, losses: 0, draws: 0 };
        const cInfo = getCountryByCode(ai.countryCode);
        raw.push({
          id: ai.id,
          username: ai.handle,
          handle: ai.handle,
          displayName: ai.displayName,
          countryCode: cInfo.code,
          countryFlag: cInfo.flag,
          avatarId: ai.avatarId,
          rating: Math.round(ai.calibratedStrengthElo),
          rd: Math.round(r.rd),
          gamesPlayed: st.games,
          wins: st.wins,
          losses: st.losses,
          draws: st.draws,
          isAi: true,
          fixedRating: true,
          ratingScope: 'ai_fixed',
          provisional: false,
        });
      }
    }

    // Deterministic ordering: rating DESC, gamesPlayed DESC, displayName ASC, id ASC
    raw.sort((a, b) => {
      if (b.rating !== a.rating) return b.rating - a.rating;
      if (b.gamesPlayed !== a.gamesPlayed) return b.gamesPlayed - a.gamesPlayed;
      const cmp = a.displayName.localeCompare(b.displayName);
      if (cmp !== 0) return cmp;
      return a.id.localeCompare(b.id);
    });

    // Standard competition ranking (equal ratings ALWAYS receive equal rank: 1, 2, 2, 4)
    const ranked: Row[] = [];
    for (let i = 0; i < raw.length; i++) {
      const prev = i > 0 ? ranked[i - 1] : null;
      const rank = prev && prev.rating === raw[i].rating ? prev.rank : i + 1;
      ranked.push({ ...raw[i], rank });
    }

    const currentUserRank = params.viewerUserId
      ? ranked.find((e) => !e.isAi && e.id === params.viewerUserId) ?? null
      : null;

    const filtered = ranked.filter((e) => {
      if (countryFilter && e.countryCode !== countryFilter) return false;
      if (q) {
        const hit =
          e.displayName.toLowerCase().includes(q) ||
          e.handle.toLowerCase().includes(q) ||
          e.countryCode.toLowerCase() === q;
        if (!hit) return false;
      }
      return true;
    });

    const page = Math.max(1, params.page ?? 1);
    const limit = Math.max(1, Math.min(100, params.limit ?? 50));
    const start = (page - 1) * limit;

    return {
      timeCategory: params.timeCategory,
      category,
      scope,
      total: filtered.length,
      page,
      limit,
      currentUserRank,
      disclaimer:
        category === 'all'
          ? 'Combined view includes fictional AI opponents labeled with an AI badge. Human competitive ratings and AI strength ratings may not be directly comparable.'
          : category === 'ai'
            ? 'AI opponents are fictional identities with configured fixed strengths.'
            : null,
      entries: filtered.slice(start, start + limit),
    };
  }

  public timeCategoryForSeconds(initialSeconds: number, incrementSeconds = 0): TimeCategory {
    return classifyTimeControl(initialSeconds, incrementSeconds);
  }

  public listFriendRequests(userId: string) {
    const incoming: Array<FriendRequestRecord & { username: string; playerCode: string; online: boolean }> = [];
    const outgoing: Array<FriendRequestRecord & { username: string; playerCode: string; online: boolean }> = [];
    for (const fr of this.friendRequests.values()) {
      if (fr.status !== 'pending') continue;
      if (fr.receiverId === userId) {
        const sender = this.users.get(fr.senderId);
        if (sender) {
          incoming.push({
            ...fr,
            username: sender.username,
            playerCode: sender.playerCode,
            online: this.getPresence(sender.id, userId).online,
          });
        }
      } else if (fr.senderId === userId) {
        const receiver = this.users.get(fr.receiverId);
        if (receiver) {
          outgoing.push({
            ...fr,
            username: receiver.username,
            playerCode: receiver.playerCode,
            online: this.getPresence(receiver.id, userId).online,
          });
        }
      }
    }
    return { incoming, outgoing };
  }

  public expirePendingChallenges(nowMs = Date.now()): FriendChallengeRecord[] {
    const expired: FriendChallengeRecord[] = [];
    // Phase 10: keep at most 1 newest unexpired pending challenge per (challengerId, opponentId) pair.
    const latestByPair = new Map<string, FriendChallengeRecord>();
    const pendingSorted = [...this.friendChallenges.values()]
      .filter((ch) => ch.status === 'pending')
      .sort((a, b) => Date.parse(b.createdAt) - Date.parse(a.createdAt));

    for (const ch of pendingSorted) {
      const expMs = ch.expiresAt ? Date.parse(ch.expiresAt) : Date.parse(ch.createdAt) + 30_000;
      const pairKey = `${ch.challengerId}:${ch.opponentId}`;
      const isDuplicate = latestByPair.has(pairKey);
      if (nowMs >= expMs || isDuplicate) {
        ch.status = 'expired';
        ch.respondedAt = new Date(nowMs).toISOString();
        expired.push(ch);
        this.logLifecycle('challenge:expired', {
          challengeId: ch.id,
          challengerId: ch.challengerId,
          opponentId: ch.opponentId,
          reason: isDuplicate ? 'duplicate_superseded' : 'ttl_expired',
        });
        this.emitToUser?.(ch.challengerId, 'friend:challenge_expired', { challengeId: ch.id, status: 'expired' });
        this.emitToUser?.(ch.opponentId, 'friend:challenge_expired', { challengeId: ch.id, status: 'expired' });
      } else {
        latestByPair.set(pairKey, ch);
      }
    }
    return expired;
  }

  public invalidatePendingChallengesBetween(userA: string, userB: string, reason: 'cancelled' | 'expired' = 'cancelled') {
    for (const ch of this.friendChallenges.values()) {
      if (ch.status !== 'pending') continue;
      const pair =
        (ch.challengerId === userA && ch.opponentId === userB) ||
        (ch.challengerId === userB && ch.opponentId === userA);
      if (!pair) continue;
      ch.status = reason;
      ch.respondedAt = new Date().toISOString();
      const ev = reason === 'expired' ? 'friend:challenge_expired' : 'friend:challenge_declined';
      this.emitToUser?.(ch.challengerId, ev, { challengeId: ch.id, status: reason });
      this.emitToUser?.(ch.opponentId, ev, { challengeId: ch.id, status: reason });
    }
  }

  private eligibleRematchSource(matchId: string, userId: string): MatchRecord {
    const m = this.matches.get(matchId);
    if (!m || (m.whiteUserId !== userId && m.blackUserId !== userId)) {
      throw new DomainError(404, 'Match not found');
    }
    const completedAt = Date.parse(m.completedAt ?? '');
    if (this.pendingOnlineSettlements.has(m.id) || m.status !== 'completed' || m.outcome === 'aborted' || m.moves.length < 2 ||
        !['ranked_online','casual_online','friend_online'].includes(m.mode) ||
        m.initialSeconds <= 0 || !Number.isFinite(completedAt) ||
        completedAt > Date.now() || Date.now() - completedAt > 10 * 60_000) {
      throw new DomainError(409, 'Rematch is available only after a recent completed online game.', 'REMATCH_UNAVAILABLE');
    }
    return m;
  }

  /** Derive opponent/settings from the completed match; human rematches always require consent. */
  public requestOnlineRematch(matchId: string, userId: string, mode: 'ranked' | 'casual') {
    const m = this.eligibleRematchSource(matchId, userId);
    if (m.aiIdentityId) {
      if (!this.isOnlineAiMatch(m)) throw new DomainError(409, 'This game cannot be rematched online.', 'REMATCH_UNAVAILABLE');
      assertFeature(this, 'matchmaking');
      const ai = this.aiIdentities.get(m.aiIdentityId);
      if (!ai?.active) throw new DomainError(404, 'Opponent is unavailable');
      const category = classifyTimeControl(m.initialSeconds, m.incrementSeconds);
      // Match the same ranked-AI range enforced when accepting an initial offer.
      if (mode === 'ranked' && Math.abs(ai.calibratedStrengthElo - this.getCategoryRating(userId, category).rating) > 350) {
        throw new DomainError(409, 'Opponent is outside your current rated range. Choose casual rematch.', 'AI_OFFER_EXPIRED');
      }
      const color = m.whiteUserId === userId ? 'black' : 'white';
      const match = this.createOnlineAiMatch({
        mode: mode === 'ranked' ? 'ranked_online' : 'casual_online',
        timeCategory: category, timeControlLabel: m.timeControlLabel, initialSeconds: m.initialSeconds,
        incrementSeconds: m.incrementSeconds, humanUserId: userId, aiIdentityId: ai.id,
        color, requireReadiness: true,
      });
      const enriched = this.enrichMatchPayload(match);
      return {kind: 'matched' as const, matchId: match.id, color, match: enriched, participants: enriched.participants};
    }
    const opponent = m.whiteUserId === userId ? m.blackUserId : m.whiteUserId;
    if (!opponent || opponent === userId || m.botId) throw new DomainError(409, 'This game cannot be rematched online.', 'REMATCH_UNAVAILABLE');
    const challenge = this.createFriendChallenge(userId, opponent, m.timeControlLabel, m.initialSeconds, m.incrementSeconds, mode, m.id);
    return {kind: 'requested' as const, challenge};
  }

  public createFriendChallenge(
    challengerId: string,
    opponentId: string,
    timeControlLabel: string,
    initialSeconds: number,
    incrementSeconds: number,
    mode: 'ranked' | 'casual' = 'ranked',
    rematchOfMatchId?: string,
  ) {
    timeControlLabel = canonicalTimeControlLabel(initialSeconds, incrementSeconds);
    assertFeature(this,'friend');
    for (const id of [challengerId,opponentId]) {
      assertPlayerAllowed(this,id,'friend');
      assertPlayerAllowed(this,id,'social');
      if (mode === 'ranked') assertPlayerAllowed(this,id,'ranked');
    }
    this.expirePendingChallenges();
    if (challengerId === opponentId) throw new DomainError(400, 'Cannot challenge yourself');
    const challenger = this.users.get(challengerId);
    const opponent = this.users.get(opponentId);
    if (!challenger || !opponent) throw new DomainError(404, 'User not found');
    if (challenger.status !== 'active' || opponent.status !== 'active') {
      throw new DomainError(403, 'Cannot challenge an unavailable or suspended account', 'ACCOUNT_UNAVAILABLE');
    }
    if (this.areUsersBlocked(challengerId, opponentId)) {
      throw new DomainError(403, 'Cannot challenge this player', 'USER_BLOCKED');
    }
    // Phase 8: STRICTLY accepted mutual friends only!
    const isMutualFriend =
      Boolean(this.friendships.get(challengerId)?.has(opponentId)) &&
      Boolean(this.friendships.get(opponentId)?.has(challengerId));
    if (rematchOfMatchId) {
      const prior = this.eligibleRematchSource(rematchOfMatchId, challengerId);
      const other = prior.whiteUserId === challengerId ? prior.blackUserId : prior.whiteUserId;
      if (prior.aiIdentityId || prior.botId || other !== opponentId ||
          prior.initialSeconds !== initialSeconds || prior.incrementSeconds !== incrementSeconds) {
        throw new DomainError(403, 'Rematch must use the same prior opponent and time control');
      }
    } else if (!isMutualFriend) {
      throw new DomainError(403, 'Direct challenges are only available between accepted friends.', 'NOT_FRIENDS');
    }
    const opponentProfile = this.profiles.get(opponentId);
    if (opponentProfile?.privacySettings?.allowChallenges === false) {
      throw new DomainError(403, 'This friend is not accepting challenges right now.', 'CHALLENGES_DISABLED');
    }
    // Prevent starting a challenge while already in an active competitive game
    this.assertNoPendingOnlineSettlement(challengerId);
    this.assertNoPendingOnlineSettlement(opponentId);
    if (this.getActiveCompetitiveMatchForUser(challengerId)) {
      throw new DomainError(409, 'Finish your current online match before sending a challenge.', 'ALREADY_IN_MATCH');
    }
    if (this.getActiveCompetitiveMatchForUser(opponentId)) {
      throw new DomainError(409, 'Your friend is currently in an active match.', 'OPPONENT_IN_MATCH');
    }

    // Deduplicate: at most 1 pending outgoing challenge per sender–recipient pair
    for (const existing of this.friendChallenges.values()) {
      if (existing.status === 'pending' && existing.challengerId === challengerId && existing.opponentId === opponentId) {
        if (rematchOfMatchId && (existing.rematchOfMatchId !== rematchOfMatchId || existing.mode !== mode)) {
          throw new DomainError(409, 'Another challenge is already pending with this player.', 'CHALLENGE_PENDING');
        }
        return {...existing, timeControlLabel: canonicalTimeControlLabel(existing.initialSeconds, existing.incrementSeconds), serverTimestampMs: Date.now()};
      }
    }

    // 10-second spam cooldown between challenges for the same pair
    const pairKey = `${challengerId}:${opponentId}`;
    const lastSentAt = this.challengeCooldowns.get(pairKey) ?? 0;
    const now = Date.now();
    if (now - lastSentAt < 10_000) {
      const waitSec = Math.ceil((10_000 - (now - lastSentAt)) / 1000);
      throw new DomainError(429, `Please wait ${waitSec}s before sending another challenge.`, 'CHALLENGE_COOLDOWN');
    }
    this.challengeCooldowns.set(pairKey, now);

    const challenge: FriendChallengeRecord = {
      id: crypto.randomUUID(),
      challengerId,
      opponentId,
      timeControlLabel,
      initialSeconds,
      incrementSeconds,
      mode,
      ...(rematchOfMatchId ? {rematchOfMatchId} : {}),
      status: 'pending',
      matchId: null,
      createdAt: new Date(now).toISOString(),
      expiresAt: new Date(now + 30_000).toISOString(),
      respondedAt: null,
    };
    this.friendChallenges.set(challenge.id, challenge);
    const cProfile = this.profiles.get(challengerId);
    const cat = this.timeCategoryForSeconds(initialSeconds, incrementSeconds);
    const cRating = Math.round(this.getCategoryRating(challengerId, cat).rating ?? 1200);
    const cCountry = cProfile?.privacySettings?.showCountry !== false ? (cProfile?.countryCode ?? 'UN') : 'UN';

    this.pushNotification(
      opponentId,
      'friend_challenge',
      rematchOfMatchId ? 'Rematch request' : 'Friend Challenge',
      `${challenger.username} challenged you to a ${mode} ${timeControlLabel} ${rematchOfMatchId ? 'rematch' : 'match'}.`,
    );
    this.logLifecycle('challenge:created', {
      challengeId: challenge.id,
      challengerId,
      opponentId,
      timeControlLabel,
      expiresAt: challenge.expiresAt,
    });
    const challengerAvatarVersion = cProfile?.avatarVersion ?? 0;
    const challengerAvatarUrl = challengerAvatarVersion > 0
      ? `/api/v1/profiles/${challengerId}/avatar?size=thumb&v=${challengerAvatarVersion}`
      : null;
    this.emitToUser?.(opponentId, 'friend:challenge', {
      ...challenge,
      serverTimestampMs: Date.now(),
      username: challenger.username,
      challengerUsername: challenger.username,
      challengerDisplayName: cProfile?.displayName ?? challenger.username,
      challengerPlayerCode: challenger.playerCode,
      challengerRating: cRating,
      challengerCountryCode: cCountry,
      challengerAvatarVersion,
      challengerAvatarUrl,
      mode,
    });
    return {...challenge, serverTimestampMs: Date.now()};
  }

  public listFriendChallenges(userId: string) {
    this.expirePendingChallenges();
    const incoming: Array<FriendChallengeRecord & {
      serverTimestampMs: number;
      username: string;
      challengerUsername: string;
      displayName: string;
      playerCode: string;
      countryCode: string;
      avatarVersion: number;
      avatarUrl: string | null;
      rating: number;
      online: boolean;
    }> = [];
    const outgoing: Array<FriendChallengeRecord & { serverTimestampMs: number; username: string; playerCode: string; online: boolean }> = [];
    const recentlyAccepted: Array<{ challengeId: string; match: ReturnType<AscendraStore['enrichMatchPayload']>; participants: ReturnType<AscendraStore['getMatchParticipantsMeta']> }> = [];
    for (const ch of this.friendChallenges.values()) {
      if (ch.status === 'accepted' && (ch.challengerId === userId || ch.opponentId === userId) && ch.matchId) {
        const activeMatch = this.matches.get(ch.matchId);
        if (activeMatch && !this.pendingOnlineCreations.has(activeMatch.id) && (activeMatch.status === 'active' || activeMatch.status === 'waiting_for_players')) {
          const enriched = this.enrichMatchPayload(activeMatch);
          recentlyAccepted.push({
            challengeId: ch.id,
            match: enriched,
            participants: enriched.participants,
          });
        }
        continue;
      }
      if (ch.status !== 'pending') continue;
      if (ch.opponentId === userId) {
        const sender = this.users.get(ch.challengerId);
        if (sender) {
          const sp = this.profiles.get(sender.id);
          const cat = this.timeCategoryForSeconds(ch.initialSeconds, ch.incrementSeconds);
          const av = sp?.avatarVersion ?? 0;
          incoming.push({
            ...ch,
            timeControlLabel: canonicalTimeControlLabel(ch.initialSeconds, ch.incrementSeconds),
            serverTimestampMs: Date.now(),
            username: sender.username,
            challengerUsername: sender.username,
            displayName: sp?.displayName ?? sender.username,
            playerCode: sender.playerCode,
            countryCode: sp?.privacySettings?.showCountry !== false ? (sp?.countryCode ?? 'UN') : 'UN',
            avatarVersion: av,
            avatarUrl: av > 0 ? `/api/v1/profiles/${sender.id}/avatar?size=thumb&v=${av}` : null,
            rating: Math.round(this.getCategoryRating(sender.id, cat).rating ?? 1200),
            online: this.getPresence(sender.id, userId).online,
          });
        }
      } else if (ch.challengerId === userId) {
        const receiver = this.users.get(ch.opponentId);
        if (receiver) {
          outgoing.push({
            ...ch,
            timeControlLabel: canonicalTimeControlLabel(ch.initialSeconds, ch.incrementSeconds),
            serverTimestampMs: Date.now(),
            username: receiver.username,
            playerCode: receiver.playerCode,
            online: this.getPresence(receiver.id, userId).online,
          });
        }
      }
    }
    return { incoming, outgoing, recentlyAccepted };
  }

  public respondToFriendChallenge(challengeId: string, userId: string, accept: boolean, mode: 'ranked' | 'casual' = 'casual', deferAnnouncement = false) {
    this.expirePendingChallenges();
    const ch = this.friendChallenges.get(challengeId);
    if (!ch || (ch.opponentId !== userId && ch.challengerId !== userId)) {
      throw new DomainError(404, 'Challenge not found');
    }
    ch.timeControlLabel = canonicalTimeControlLabel(ch.initialSeconds, ch.incrementSeconds);
    // Idempotent accept: repeated click/retry returns the existing match safely!
    if (accept && ch.status === 'accepted' && ch.opponentId === userId && ch.matchId) {
      const existingMatch = this.matches.get(ch.matchId);
      if (existingMatch) {
        if (this.pendingOnlineCreations.has(existingMatch.id)) throw new DomainError(409, 'Match is still being prepared', 'MATCH_PREPARING');
        const enriched = this.enrichMatchPayload(existingMatch);
        return {
          challenge: ch,
          match: enriched,
          participants: enriched.participants,
          color: existingMatch.whiteUserId === userId ? 'white' as const : 'black' as const,
          idempotent: true,
        };
      }
    }
    if (ch.status === 'expired') {
      throw new DomainError(409, 'Challenge expired', 'CHALLENGE_EXPIRED');
    }
    if (ch.status !== 'pending') {
      throw new DomainError(409, 'Challenge already responded', 'CHALLENGE_ALREADY_RESPONDED');
    }
    if (accept && ch.opponentId !== userId) {
      throw new DomainError(403, 'Only the challenged player can accept');
    }
    if (!accept) {
      ch.status = userId === ch.challengerId ? 'cancelled' : 'declined';
      ch.respondedAt = new Date().toISOString();
      const notifyId = userId === ch.challengerId ? ch.opponentId : ch.challengerId;
      this.logLifecycle('challenge:declined', { challengeId: ch.id, userId, status: ch.status });
      this.emitToUser?.(notifyId, 'friend:challenge_declined', { challengeId: ch.id, status: ch.status });
      return { challenge: ch, match: null, color: null };
    }

    if ((ch.mode ?? 'casual') !== mode) {
      throw new DomainError(409, 'Confirm the challenge mode before accepting', 'RANKED_CONFIRMATION_REQUIRED');
    }
    // Re-verify mutual friendship, blocks, active status, and no concurrent match at accept time
    const challenger = this.users.get(ch.challengerId);
    const opponent = this.users.get(ch.opponentId);
    if (!challenger || !opponent || challenger.status !== 'active' || opponent.status !== 'active') {
      ch.status = 'cancelled';
      throw new DomainError(403, 'Player is no longer available');
    }
    let prior: MatchRecord | undefined;
    if (ch.rematchOfMatchId) {
      prior = this.eligibleRematchSource(ch.rematchOfMatchId, ch.challengerId);
      const other = prior.whiteUserId === ch.challengerId ? prior.blackUserId : prior.whiteUserId;
      if (prior.aiIdentityId || prior.botId || other !== ch.opponentId ||
          prior.initialSeconds !== ch.initialSeconds || prior.incrementSeconds !== ch.incrementSeconds) {
        ch.status = 'cancelled';
        throw new DomainError(403, 'Invalid rematch');
      }
    }
    if (
      this.areUsersBlocked(ch.opponentId,ch.challengerId) ||
      (!prior && (!this.friendships.get(ch.challengerId)?.has(ch.opponentId) ||
        !this.friendships.get(ch.opponentId)?.has(ch.challengerId))) ||
      this.profiles.get(ch.opponentId)?.privacySettings?.allowChallenges === false
    ) {
      ch.status = 'cancelled';
      throw new DomainError(403, 'Friendship is no longer active');
    }
    this.assertNoPendingOnlineSettlement(ch.challengerId);
    this.assertNoPendingOnlineSettlement(ch.opponentId);
    if (this.getActiveCompetitiveMatchForUser(ch.challengerId) || this.getActiveCompetitiveMatchForUser(ch.opponentId)) {
      throw new DomainError(409, 'One of the players is already in an active match', 'ALREADY_IN_MATCH');
    }

    const match = this.createOnlineMatch({
      mode: ch.mode === 'ranked' ? 'ranked_online' : 'friend_online',
      origin: 'friend_challenge',
      timeCategory: this.timeCategoryForSeconds(ch.initialSeconds, ch.incrementSeconds),
      timeControlLabel: ch.timeControlLabel,
      initialSeconds: ch.initialSeconds,
      incrementSeconds: ch.incrementSeconds,
      whiteUserId: prior?.whiteUserId === ch.challengerId ? ch.opponentId : ch.challengerId,
      blackUserId: prior?.whiteUserId === ch.challengerId ? ch.challengerId : ch.opponentId,
      requireReadiness: true,
    });
    ch.status = 'accepted';
    ch.matchId = match.id;
    ch.respondedAt = new Date().toISOString();
    if (deferAnnouncement) {
      this.pendingOnlineCreations.add(match.id);
      const enriched = this.enrichMatchPayload(match);
      return { challenge: ch, match: enriched, participants: enriched.participants, color: match.whiteUserId === userId ? 'white' as const : 'black' as const };
    }
    return this.announceAcceptedChallenge(ch, match);
  }

  public announceAcceptedChallenge(ch: FriendChallengeRecord, match: MatchRecord) {
    const enriched = this.enrichMatchPayload(match);
    const sharedPayload = {
      challengeId: ch.id,
      matchId: match.id,
      whitePlayerId: enriched.whitePlayerId,
      blackPlayerId: enriched.blackPlayerId,
      timeControlLabel: match.timeControlLabel,
      initialSeconds: match.initialSeconds,
      incrementSeconds: match.incrementSeconds,
      initialFen: match.initialFen,
      participants: enriched.participants,
      match: enriched,
    };
    this.logLifecycle('challenge:accepted', {
      challengeId: ch.id,
      matchId: match.id,
      challengerId: ch.challengerId,
      opponentId: ch.opponentId,
      revision: match.revision,
    });
    // Emit to BOTH participants so multi-device/multi-tab sessions sync reliably!
    const challengerColor = match.whiteUserId === ch.challengerId ? 'white' as const : 'black' as const;
    const opponentColor = challengerColor === 'white' ? 'black' as const : 'white' as const;
    this.emitToUser?.(ch.challengerId, 'friend:challenge_accepted', { ...sharedPayload, color: challengerColor });
    this.emitToUser?.(ch.opponentId, 'friend:challenge_accepted', { ...sharedPayload, color: opponentColor });
    return { challenge: ch, match: enriched, participants: enriched.participants, color: opponentColor };
  }

  public checkUsernameAvailability(rawUsername: string) {
    const check = validateUsername(rawUsername);
    if (!check.valid) {
      return {
        valid: false,
        available: false,
        error: check.error,
      };
    }
    const taken = [...this.users.values()].some(
      (u) => u.username.toLowerCase() === check.normalized.toLowerCase(),
    );
    return {
      valid: true,
      available: !taken,
      error: taken ? 'Username is already taken.' : null,
    };
  }

  public changePassword(
    userId: string,
    currentPassword: string,
    newPassword: string,
    opts?: { skipSyncVerify?: boolean; newPasswordHashOverride?: string },
  ): UserRecord {
    assertNoEmailChangeInProgress(this,userId);
    const user = this.users.get(userId);
    if (!user || !user.passwordHash) {
      throw new DomainError(400, 'Password change is only available for email/password accounts.');
    }
    if (!opts?.skipSyncVerify && !verifyPassword(currentPassword, user.passwordHash)) {
      throw new DomainError(401, 'Current password is incorrect.', 'INVALID_CREDENTIALS');
    }
    if (newPassword.length < 8 || newPassword.length > 128) {
      throw new DomainError(400, 'New password must be 8–128 characters.');
    }
    user.passwordHash = opts?.newPasswordHashOverride ?? hashPassword(newPassword);
    user.tokenVersion = (user.tokenVersion ?? 1) + 1;
    this.onCredentialVersionChanged?.(user.id);
    user.passwordChangedAt = new Date().toISOString();
    for (const tok of this.passwordResetTokens.values()) {
      if (tok.userId === userId && !tok.usedAt) {
        tok.usedAt = user.passwordChangedAt;
      }
    }
    return user;
  }

  public createPasswordResetRequest(email: string): { issued: boolean; userId?: string; rawToken?: string; expiresAt?: string } {
    const now = Date.now();
    // Prune expired or used tokens older than 1 hour to keep map bounded.
    for (const [k, tok] of this.passwordResetTokens.entries()) {
      if (Date.parse(tok.expiresAt) < now - 3600_000) {
        this.passwordResetTokens.delete(k);
      }
    }
    const norm = email.trim().toLowerCase();
    const user = [...this.users.values()].find((u) => u.email?.toLowerCase() === norm && !u.isGuest && u.status === 'active');
    if (!user || !user.passwordHash) {
      return { issued: false };
    }
    // Do not issue a code to the previous mailbox while its verified change
    // transaction is committing. Keep forgot-password enumeration resistance.
    try { assertNoEmailChangeInProgress(this,user.id); } catch { return { issued:false }; }
    // Cap active unused reset tokens per account at 3 (invalidate oldest).
    const activeForUser = [...this.passwordResetTokens.values()]
      .filter((t) => t.userId === user.id && !t.usedAt && Date.parse(t.expiresAt) > now)
      .sort((a, b) => a.createdAt.localeCompare(b.createdAt));
    while (activeForUser.length >= 3) {
      const oldest = activeForUser.shift();
      if (oldest) oldest.usedAt = new Date(now).toISOString();
    }
    const { rawToken, tokenHash, expiresAt } = generatePasswordResetToken();
    const id = crypto.randomUUID();
    this.passwordResetTokens.set(tokenHash, {
      id,
      userId: user.id,
      tokenHash,
      expiresAt,
      usedAt: null,
      createdAt: new Date(now).toISOString(),
    });
    return { issued: true, userId: user.id, rawToken, expiresAt };
  }

  public resetPasswordWithToken(rawToken: string, newPassword: string, newPasswordHashOverride?: string): UserRecord {
    if (newPassword.length < 8 || newPassword.length > 128) {
      throw new DomainError(400, 'New password must be 8–128 characters.');
    }
    const tokenHash = hashResetToken(rawToken);
    const record = this.passwordResetTokens.get(tokenHash);
    if (!record) {
      throw new DomainError(400, 'Invalid or expired reset token.', 'INVALID_RESET_TOKEN');
    }
    if (record.usedAt) {
      throw new DomainError(400, 'This reset token has already been used.', 'RESET_TOKEN_USED');
    }
    if (Date.parse(record.expiresAt) < Date.now()) {
      throw new DomainError(400, 'This reset token has expired.', 'RESET_TOKEN_EXPIRED');
    }
    const user = this.users.get(record.userId);
    if (!user || user.status === 'deleted') {
      throw new DomainError(404, 'Account no longer exists.');
    }
    assertNoEmailChangeInProgress(this,user.id);
    const nowIso = new Date().toISOString();
    record.usedAt = nowIso;
    user.passwordHash = newPasswordHashOverride ?? hashPassword(newPassword);
    user.tokenVersion = (user.tokenVersion ?? 1) + 1;
    this.onCredentialVersionChanged?.(user.id);
    user.passwordChangedAt = nowIso;
    for (const tok of this.passwordResetTokens.values()) {
      if (tok.userId === user.id && !tok.usedAt) {
        tok.usedAt = nowIso;
      }
    }
    return user;
  }

  public getMatchParticipantsMeta(match: MatchRecord) {
    const cat: TimeCategory =
      match.timeCategory === 'untimed' ? 'blitz' : (match.timeCategory as TimeCategory);
    const describeUser = (uid: string | null, isAiSlot = false) => {
      if (isAiSlot && match.aiIdentityId) {
        const ai = this.aiIdentities.get(match.aiIdentityId);
        if (ai) {
          return {
            id: ai.id,
            username: ai.handle,
            displayName: ai.displayName,
            countryCode: ai.countryCode,
            countryFlag: ai.countryFlag,
            rating: Math.round(ai.calibratedStrengthElo),
            isAi: true,
            online: true,
          };
        }
      }
      if (!uid) {
        const bot = match.botId ? this.getBotById(match.botId) : undefined;
        if (bot) {
          return {
            id: null,
            username: bot.kingName,
            displayName: bot.kingName,
            countryCode: 'UN',
            countryFlag: getCountryByCode('UN').flag,
            rating: bot.targetElo,
            avatarVersion: 0,
            avatarUrl: null,
            isAi: true,
            online: false,
          };
        }
        return {
          id: null,
          username: 'Opponent',
          displayName: 'Opponent',
          countryCode: 'UN',
          countryFlag: getCountryByCode('UN').flag,
          rating: 1200,
          isAi: Boolean(match.botId),
          online: false,
        };
      }
      const u = this.users.get(uid);
      const p = this.profiles.get(uid);
      const r = this.ratings.get(uid);
      if (!u || !p) {
        return {
          id: uid,
          username: 'Player',
          displayName: 'Player',
          countryCode: 'UN',
          countryFlag: getCountryByCode('UN').flag,
          rating: 1200,
          isAi: false,
          online: this.getPresence(uid).online,
        };
      }
      const showCountry = p.privacySettings?.showCountry !== false;
      const countryCode = showCountry ? (p.countryCode ?? 'UN') : 'UN';
      const avatarVersion = p.avatarVersion ?? 0;
      const avatarUrl = avatarVersion > 0 ? `/api/v1/profiles/${u.id}/avatar?size=thumb&v=${avatarVersion}` : null;
      return {
        id: u.id,
        userId: u.id,
        username: u.username,
        displayName: p.displayName || u.username,
        countryCode,
        countryFlag: getCountryByCode(countryCode).flag,
        rating: Math.round(r ? this.getCategoryRating(uid, cat).rating : 1200),
        avatarVersion,
        avatarUrl,
        isAi: false,
        online: this.getPresence(uid).online,
      };
    };

    const whiteIsAi = Boolean(match.aiIdentityId && match.playerColor === 'black');
    const blackIsAi = Boolean(match.aiIdentityId && match.playerColor === 'white');
    return {
      white: describeUser(match.whiteUserId, whiteIsAi),
      black: describeUser(match.blackUserId, blackIsAi),
    };
  }

  /**
   * Single authoritative match-state contract shared identically across
   * REST responses, Socket.IO events, reconnects, and recovery cards.
   */
  public getDisplayPgn(match: MatchRecord) {
    return formatMatchPgn(match, this.getMatchParticipantsMeta(match));
  }

  /** Country privacy applies to legacy snapshot fields as well as participant metadata.
   * Always project a copy: the stored historical country is not changed, and a
   * shared REST/socket response cannot depend on which participant receives it. */
  public projectMatchCountryPrivacy(match: MatchRecord): MatchRecord {
    const hidden = (userId: string | null) => Boolean(userId &&
      this.profiles.get(userId)?.privacySettings?.showCountry === false);
    return {
      ...match,
      ...(hidden(match.whiteUserId) ? { whiteCountryCode: 'UN' } : {}),
      ...(hidden(match.blackUserId) ? { blackCountryCode: 'UN' } : {}),
    };
  }

  public enrichMatchPayload(match: MatchRecord) {
    const activeColor: 'white' | 'black' = match.currentFen.split(' ')[1] === 'b' ? 'black' : 'white';
    const participants = this.getMatchParticipantsMeta(match);
    // Historical client replay rows sometimes stored UCI as SAN and repeated
    // the initial board for every ply. Restore only if the entire replay is legal
    // and reaches the recorded final FEN; no scores or verification are changed.
    const legacy = match.status === 'completed' && match.moves.some(m => m.san === m.uci)
      ? recoverMoveHistory(match.initialFen, match.moves, match.currentFen) : null;
    return {
      ...this.projectMatchCountryPrivacy(match),
      ...(Number.isSafeInteger(match.initialSeconds) && match.initialSeconds > 0 &&
          Number.isSafeInteger(match.incrementSeconds) && match.incrementSeconds >= 0 &&
          ['ranked_online','casual_online','friend_online'].includes(match.mode)
        ? { timeControlLabel: canonicalTimeControlLabel(match.initialSeconds, match.incrementSeconds) } : {}),
      ...((match.status === 'active' || match.status === 'waiting_for_players') && ['ranked_online','casual_online','friend_online'].includes(match.mode)
        ? { disconnectGraceSeconds: this.onlineDisconnectGraceSeconds(match) } : {}),
      ...(legacy ?? {}),
      pgn: formatMatchPgn(match, participants),
      matchId: match.id,
      whitePlayerId: match.whiteUserId,
      blackPlayerId: match.blackUserId,
      activeColor,
      drawClaimReason: this.onlineDrawClaimReason(match),
      plyCount: match.moves.length,
      revision: match.revision ?? 1,
      serverTimestampMs: Date.now(),
      readiness: {
        white: Boolean(match.readyWhite),
        black: Boolean(match.readyBlack),
      },
      participants,
    };
  }

  public getPrivateRoom(roomCode: string): PrivateRoomRecord | undefined {
    const code = roomCode.trim().toUpperCase();
    const room = this.privateRooms.get(code);
    if (room && ((room.status === 'open' && !room.matchId && Date.now() - Date.parse(room.createdAt) >= 30 * 60_000) ||
        (room.status === 'started' && (!room.matchId || !this.matches.has(room.matchId))))) {
      this.privateRooms.delete(code);
      return undefined;
    }
    if (room) room.timeControlLabel = canonicalTimeControlLabel(room.initialSeconds, room.incrementSeconds);
    return room;
  }

  public createPrivateRoom(hostUserId: string, timeControlLabel: string, initialSeconds: number, incrementSeconds: number, mode: 'ranked' | 'casual' = 'casual') {
    timeControlLabel = canonicalTimeControlLabel(initialSeconds, incrementSeconds);
    assertFeature(this,'room');
    assertPlayerAllowed(this,hostUserId,'friend');
    if (mode === 'ranked') assertPlayerAllowed(this,hostUserId,'ranked');
    const code = allocateUniqueCode(generateRoomCode, candidate => this.privateRooms.has(candidate));
    // Expire unused open rooms older than 30 minutes without touching active matches.
    const cutoff = Date.now() - 30 * 60 * 1000;
    for (const [k, r] of this.privateRooms.entries()) {
      if (r.status === 'open' && !r.matchId && Date.parse(r.createdAt) <= cutoff) {
        this.privateRooms.delete(k);
      }
    }
    const room: PrivateRoomRecord = {
      id: crypto.randomUUID(),
      roomCode: code,
      hostUserId,
      guestUserId: null,
      timeControlLabel,
      initialSeconds,
      incrementSeconds,
      mode,
      matchId: null,
      status: 'open',
      createdAt: new Date().toISOString(),
    };
    this.privateRooms.set(code, room);
    return room;
  }

  public cancelPrivateRoom(roomCode: string, userId: string): boolean {
    const code = roomCode.trim().toUpperCase();
    const room = this.privateRooms.get(code);
    if (!room) return false;
    if (room.hostUserId !== userId) {
      throw new DomainError(403, 'Only the host can cancel this room');
    }
    if (room.status === 'started' && (!room.matchId || !this.matches.has(room.matchId))) {
      this.privateRooms.delete(code);
      return true;
    }
    if (room.status !== 'open' || room.matchId) {
      // Never invalidate an active match!
      return false;
    }
    this.privateRooms.delete(code);
    return true;
  }

  public joinPrivateRoom(roomCode: string, guestUserId: string, mode: 'ranked' | 'casual' = 'casual', deferAnnouncement = false) {
    const room = this.getPrivateRoom(roomCode);
    if (!room) throw new DomainError(404, 'Room not found');
    if (room.status !== 'open') throw new DomainError(409, 'Room is no longer open');
    if (room.hostUserId === guestUserId) throw new DomainError(400, 'Cannot join your own room');

    if ((room.mode ?? 'casual') !== mode) {
      throw new DomainError(409, 'Confirm the room mode before joining', 'RANKED_CONFIRMATION_REQUIRED');
    }
    const match = this.createOnlineMatch({
      mode: room.mode === 'ranked' ? 'ranked_online' : 'friend_online',
      origin: 'private_room',
      timeCategory: this.timeCategoryForSeconds(room.initialSeconds, room.incrementSeconds),
      timeControlLabel: room.timeControlLabel,
      initialSeconds: room.initialSeconds,
      incrementSeconds: room.incrementSeconds,
      whiteUserId: room.hostUserId,
      blackUserId: guestUserId,
      requireReadiness: true,
    });
    room.guestUserId = guestUserId;
    room.matchId = match.id;
    room.status = 'started';
    if (deferAnnouncement) {
      this.pendingOnlineCreations.add(match.id);
      return { room, match: this.projectMatchCountryPrivacy(match), participants: this.getMatchParticipantsMeta(match) };
    }
    return this.announceJoinedRoom(room, match);
  }

  public announceJoinedRoom(room: PrivateRoomRecord, match: MatchRecord) {
    const participants = this.getMatchParticipantsMeta(match);
    this.emitToUser?.(room.hostUserId, 'room:joined', {
      roomCode: room.roomCode,
      matchId: match.id,
      color: 'white',
      timeControlLabel: match.timeControlLabel,
      initialSeconds: match.initialSeconds,
      incrementSeconds: match.incrementSeconds,
      initialFen: match.initialFen,
      participants,
      match: this.projectMatchCountryPrivacy(match),
    });
    return { room, match: this.projectMatchCountryPrivacy(match), participants };
  }

  public isUserInActiveMatch(userId: string): boolean {
    for (const m of this.matches.values()) {
      if (m.status === 'active' && ['ranked_online', 'casual_online', 'friend_online'].includes(m.mode) &&
          (m.whiteUserId === userId || m.blackUserId === userId)) {
        return true;
      }
    }
    return false;
  }

  public getPresence(
    userId: string,
    viewerId?: string | null,
  ): { online: boolean; status: 'online' | 'in_game' | 'reconnecting' | 'offline'; lastSeenAt: string | null } {
    const profile = this.profiles.get(userId);
    const isSelf = Boolean(viewerId && viewerId === userId);
    const lastMs = this.lastSeenAtMs.get(userId) ?? null;
    const lastSeenAt = lastMs != null ? new Date(lastMs).toISOString() : null;
    if (!isSelf && profile?.privacySettings?.showOnlineStatus === false) {
      return { online: false, status: 'offline', lastSeenAt: null };
    }
    if (this.onlinePresence.has(userId)) {
      if (this.isUserInActiveMatch(userId)) {
        return { online: true, status: 'in_game', lastSeenAt };
      }
      return { online: true, status: 'online', lastSeenAt };
    }
    const reconnAt = this.reconnectingPresence.get(userId);
    if (reconnAt != null && Date.now() - reconnAt < 25_000) {
      return { online: false, status: 'reconnecting', lastSeenAt };
    }
    return { online: false, status: 'offline', lastSeenAt };
  }

  // ---- Profile Extensions & Paginated Match History ----
  public updateUserProfile(
    userId: string,
    patch: {
      username?: string;
      displayName?: string;
      firstName?: string;
      lastName?: string;
      location?: string;
      countryCode?: string;
      favoriteOpening?: string;
      preferredTheme?: string;
      bio?: string;
      privacySettings?: {
        showCountry?: boolean;
        showRecentGames?: boolean;
        allowChallenges?: boolean;
        showOnlineStatus?: boolean;
        allowFriendRequests?: boolean;
        friendsListVisibility?: 'everyone' | 'friends' | 'nobody';
        gameChatScope?: 'everyone' | 'friends' | 'nobody';
      };
    },
  ) {
    const user = this.users.get(userId);
    const profile = this.profiles.get(userId);
    if (!user || !profile) throw new DomainError(404, 'Profile not found');
    // Validate the entire request before changing any stored fields.
    if (patch.countryCode !== undefined && !isValidCountryCode(patch.countryCode)) {
      throw new DomainError(400, 'Unsupported ISO country code');
    }
    const cleanDisplay = patch.displayName?.trim();
    if (cleanDisplay !== undefined && (cleanDisplay.length < 2 || cleanDisplay.length > 32)) {
      throw new DomainError(400, 'Display name must be 2–32 characters');
    }
    if (patch.username !== undefined) {
      const check = validateUsername(patch.username);
      if (!check.valid) throw new DomainError(400, check.error ?? 'Invalid username');
      const taken = [...this.users.values()].some(
        (u) => u.id !== userId && u.status !== 'deleted' && u.username.toLowerCase() === check.normalized.toLowerCase(),
      );
      if (taken) throw new DomainError(409, 'That username is already taken.');
      user.username = check.normalized;
    }
    if (cleanDisplay !== undefined) profile.displayName = cleanDisplay;
    const prevPrefs = (profile.preferences ?? {}) as Record<string, unknown>;
    let prefsDirty = false;
    const nextPrefs: Record<string, unknown> = { ...prevPrefs };
    if (patch.firstName !== undefined) {
      nextPrefs.firstName = patch.firstName.trim().slice(0, 40);
      prefsDirty = true;
    }
    if (patch.lastName !== undefined) {
      nextPrefs.lastName = patch.lastName.trim().slice(0, 40);
      prefsDirty = true;
    }
    if (patch.location !== undefined) {
      nextPrefs.location = patch.location.trim().slice(0, 80);
      prefsDirty = true;
    }
    if (prefsDirty) {
      profile.preferences = nextPrefs;
    }
    if (patch.countryCode !== undefined) {
      profile.countryCode = patch.countryCode.trim().toUpperCase();
    }
    if (patch.favoriteOpening !== undefined) {
      profile.favoriteOpening = patch.favoriteOpening.trim().slice(0, 80);
    }
    if (patch.preferredTheme !== undefined) {
      profile.preferredTheme = patch.preferredTheme.trim().slice(0, 48);
    }
    if (patch.bio !== undefined) {
      profile.bio = patch.bio.trim().slice(0, 240);
    }
    if (patch.privacySettings !== undefined) {
      const existing = profile.privacySettings;
      profile.privacySettings = {
        showCountry: patch.privacySettings.showCountry ?? existing?.showCountry ?? true,
        showRecentGames: patch.privacySettings.showRecentGames ?? existing?.showRecentGames ?? true,
        allowChallenges: patch.privacySettings.allowChallenges ?? existing?.allowChallenges ?? true,
        showOnlineStatus: patch.privacySettings.showOnlineStatus ?? existing?.showOnlineStatus ?? true,
        allowFriendRequests: patch.privacySettings.allowFriendRequests ?? existing?.allowFriendRequests ?? true,
        friendsListVisibility: patch.privacySettings.friendsListVisibility ?? existing?.friendsListVisibility ?? 'everyone',
        gameChatScope: patch.privacySettings.gameChatScope ?? existing?.gameChatScope ?? 'everyone',
      };
    }
    return this.getUserSummary(userId);
  }

  public updateUserPreferences(userId: string, patch: Record<string, unknown>) {
    const profile = this.profiles.get(userId);
    if (!profile) throw new DomainError(404, 'Profile not found');
    const prev = (profile.preferences ?? {}) as Record<string, unknown>;
    const next: Record<string, unknown> = { ...prev, ...patch };
    profile.preferences = next;
    if (typeof patch.appTheme === 'string' && patch.appTheme.trim().length > 0) {
      profile.preferredTheme = patch.appTheme.trim().slice(0, 48);
    }
    return { preferences: profile.preferences, preferredTheme: profile.preferredTheme ?? 'obsidian_emerald' };
  }

  public computeEquippedRelic(verifiedRankedWins: number): { id: string; name: string; minWins: number } {
    if (verifiedRankedWins >= 500) return { id: 'ascendant', name: 'Ascendant Relic', minWins: 500 };
    if (verifiedRankedWins >= 250) return { id: 'obsidian', name: 'Obsidian Relic', minWins: 250 };
    if (verifiedRankedWins >= 100) return { id: 'gold', name: 'Gold Relic', minWins: 100 };
    if (verifiedRankedWins >= 50) return { id: 'silver', name: 'Silver Relic', minWins: 50 };
    if (verifiedRankedWins >= 10) return { id: 'bronze', name: 'Bronze Relic', minWins: 10 };
    return { id: 'unranked', name: 'Unranked', minWins: 0 };
  }

  public getReviewStatusForMatch(matchId: string, viewerId: string | null): 'completed' | 'pending' | 'none' {
    for (const rev of this.gameReviews.values()) {
      if (rev.matchId === matchId && this.reviewVisibleTo(rev, viewerId) && rev.completionStatus === 'completed') return 'completed';
    }
    for (const job of this.analysisJobs.values()) {
      if (job.matchId === matchId && viewerId && job.requestedByUserId === viewerId && (job.status === 'PENDING' || job.status === 'QUEUED' || job.status === 'PROCESSING')) {
        return 'pending';
      }
    }
    return 'none';
  }

  /** Compact list projection: only current, complete, viewer-visible review
   * accuracy. Group once for the page; never return private review bodies. */
  public getHistoryReviewMetadata(matches: readonly MatchRecord[], viewerId: string | null) {
    const ids = new Set(matches.map(m => m.id));
    const byMatch = new Map<string, StoredGameReviewRecord[]>();
    for (const review of this.gameReviews.values()) {
      if (!ids.has(review.matchId) || !this.reviewVisibleTo(review, viewerId)) continue;
      const rows = byMatch.get(review.matchId) ?? [];
      rows.push(review);
      byMatch.set(review.matchId, rows);
    }
    const pending = new Set<string>();
    for (const job of this.analysisJobs.values()) {
      if (ids.has(job.matchId) && viewerId && job.requestedByUserId === viewerId &&
          ['PENDING', 'QUEUED', 'PROCESSING'].includes(job.status)) pending.add(job.matchId);
    }
    return new Map(matches.map(match => {
      const candidates = byMatch.get(match.id) ?? [];
      const status = candidates.some(r => r.completionStatus === 'completed')
        ? 'completed' as const : pending.has(match.id) ? 'pending' as const : 'none' as const;
      // Match list visibility does not grant access to participant-only review caches.
      const participant = viewerId != null && (match.whiteUserId === viewerId || match.blackUserId === viewerId);
      const review = participant && match.status === 'completed' && candidates.length > 0
        ? this.selectReviewsForMatch(match.id, viewerId, true, candidates).preferred : null;
      return [match.id, {
        reviewStatus: status,
        ...(review ? {
          historyAccuracyVersion: ACCURACY_V4,
          whiteAccuracy: review.whiteAccuracy,
          blackAccuracy: review.blackAccuracy,
        } : {}),
      }] as const;
    }));
  }

  public getRatingHistoryForUser(userId: string, viewerId: string | null = userId) {
    const ratings = this.ratings.get(userId);
    if (!ratings) throw new DomainError(404, 'Rating not found');
    type Point = { matchId: string; timestamp: string; rating: number; delta: number; outcome: string; source?: string };
    type DailyPoint = { timestamp: string; rating: number; source: 'daily_aggregate'; matchId?: never; delta?: never; outcome?: never };
    const series: Record<TimeCategory, Point[]> = { bullet: [], blitz: [], rapid: [], classical: [] };
    // Legacy records did not capture settlement time. A matching online reward
    // transaction is evidence of when the rating was applied (also covers
    // legacy repeat-clear repairs). If rewards were zero, use the final linked
    // investigation's clearance only when every linked case was cleared.
    const rewardTimes = new Map<string, string>();
    for (const tx of this.xpTransactions) {
      if (tx.userId !== userId || !tx.matchId || tx.amount <= 0 ||
          !/^online_(?:ranked_ai_)?(?:bullet|blitz|rapid|classical)_(?:win|draw|loss)$/.test(tx.reason) ||
          !Number.isFinite(Date.parse(tx.createdAt))) continue;
      const prior = rewardTimes.get(tx.matchId);
      if (!prior || Date.parse(tx.createdAt) < Date.parse(prior)) rewardTimes.set(tx.matchId, tx.createdAt);
    }
    const clearedTimes = new Map<string, string | null>();
    for (const inv of this.investigations.values()) {
      if (!inv.matchId) continue;
      if (inv.status !== 'cleared' || !inv.resolvedAt || !Number.isFinite(Date.parse(inv.resolvedAt))) {
        clearedTimes.set(inv.matchId, null);
        continue;
      }
      const prior = clearedTimes.get(inv.matchId);
      if (prior === null) continue;
      if (!prior || Date.parse(inv.resolvedAt) > Date.parse(prior)) clearedTimes.set(inv.matchId, inv.resolvedAt);
    }
    const ratingTimestamp = (m: MatchRecord) => {
      const completed = m.completedAt ?? m.createdAt;
      // Prefer durable explicit time; only use legacy evidence at/after completion.
      for (const candidate of [m.ratingSettledAt, rewardTimes.get(m.id), clearedTimes.get(m.id)]) {
        if (candidate && Number.isFinite(Date.parse(candidate)) && Date.parse(candidate) >= Date.parse(completed)) {
          return new Date(candidate).toISOString();
        }
      }
      return completed;
    };

    for (const m of this.matches.values()) {
      if ((m.whiteUserId !== userId && m.blackUserId !== userId) || m.status !== 'completed' ||
          m.timeCategory === 'untimed' || m.ratingSystem === 'overall_v1') continue;
      const isWhite = m.whiteUserId === userId;
      const ratingAfter = isWhite ? m.whiteRatingAfter : m.blackRatingAfter;
      const delta = isWhite ? m.ratingDeltaWhite : m.ratingDeltaBlack;
      if (ratingAfter == null || !Number.isFinite(ratingAfter) || delta == null || !Number.isFinite(delta)) continue;
      const legacyRated = !m.ratingSystem && m.mode === 'ranked_online' && m.whiteUserId && m.blackUserId && m.fairPlayStatus === 'clear';
      if (m.ratingScope !== 'human_competitive' && !legacyRated) continue;
      const score = scoreForMatch(m, isWhite);
      series[m.timeCategory].push({ matchId:m.id,timestamp:ratingTimestamp(m),
        rating:Math.round(ratingAfter),delta:Math.round(delta),outcome:score===1?'win':score===0.5?'draw':'loss',
        source:m.ratingSystem ?? 'legacy_category' });
    }
    for (const p of this.migratedCategoryRatingPoints) {
      if (p.userId !== userId || this.matches.get(p.matchId)?.status !== 'completed') continue;
      series[p.timeCategory].push({matchId:p.matchId,timestamp:p.timestamp,rating:Math.round(p.rating),
        delta:Math.round(p.delta),outcome:p.outcome,source:'phase11_replay'});
    }
    const canViewMatch = (matchId: string) => {
      const m = this.matches.get(matchId);
      if (!m) return false;
      if (viewerId && (m.whiteUserId === viewerId || m.blackUserId === viewerId)) return true;
      return ![m.whiteUserId, m.blackUserId].some(id =>
        id && this.profiles.get(id)?.privacySettings?.showRecentGames === false);
    };
    const projected: Record<TimeCategory, (Point | DailyPoint)[]> = { bullet: [], blitz: [], rapid: [], classical: [] };
    for (const cat of RATING_CATEGORIES) {
      const points = series[cat].sort((a,b) => a.timestamp.localeCompare(b.timestamp) || a.matchId.localeCompare(b.matchId));
      const days = new Map<string, Point[]>();
      for (const point of points) {
        const day = point.timestamp.slice(0, 10); // Persisted timestamps are UTC ISO strings.
        const rows = days.get(day) ?? [];
        rows.push(point);
        days.set(day, rows);
      }
      for (const [day, rows] of days) {
        // Retain permitted game points. Hidden matches contribute only a single
        // end-of-day rating snapshot, and only if the last visible game does not
        // already give the same end-of-day state. Never expose IDs, exact
        // timestamps, outcomes, or per-game deltas for private matches.
        projected[cat].push(...rows.filter(p => canViewMatch(p.matchId)));
        const last = rows[rows.length - 1];
        if (!canViewMatch(last.matchId)) {
          projected[cat].push({ timestamp: day, rating: last.rating, source: 'daily_aggregate' });
        }
      }
    }
    const currentRatings = Object.fromEntries(RATING_CATEGORIES.map(cat => [cat, Math.round(ratings[cat].rating)])) as Record<TimeCategory,number>;
    return { userId, ratingSystem: CATEGORY_RATING_SYSTEM, highestRatings:this.getHighestRatings(userId),
      currentRatings: { ...currentRatings, overall:currentRatings.rapid },
      series: { ...projected, overall:projected.rapid } };
  }

  public getPublicHumanProfile(userId: string, viewerId?: string | null) {
    const summary = this.getUserSummary(userId);
    const profRec = this.profiles.get(userId);
    const privacy = summary.profile.privacySettings;
    const isSelf = viewerId === userId;
    const avatarVersion = profRec?.avatarVersion ?? 0;
    const avatarUrl = avatarVersion > 0 ? `/api/v1/profiles/${userId}/avatar?size=master&v=${avatarVersion}` : null;
    const matches = [...this.matches.values()].filter(
      (m) => (m.whiteUserId === userId || m.blackUserId === userId) && m.status === 'completed',
    );
    const aiMatches = matches.filter(
      (m) => m.aiIdentityId || m.botId || m.matchClassification === 'HUMAN_VS_AI_FALLBACK' || m.matchClassification === 'HUMAN_VS_AI_PRACTICE' || m.matchClassification === 'CAMPAIGN',
    );
    let aiWins = 0;
    let aiLosses = 0;
    let aiDraws = 0;
    for (const m of aiMatches) {
      const isWhite = m.whiteUserId === userId;
      if (m.outcome === 'draw') aiDraws++;
      else if ((isWhite && m.outcome === 'white_win') || (!isWhite && m.outcome === 'black_win')) aiWins++;
      else if (m.outcome === 'white_win' || m.outcome === 'black_win') aiLosses++;
    }
    const isFriend = Boolean(viewerId && viewerId !== userId && this.friendships.get(viewerId)?.has(userId));
    const hasPendingRequest = Boolean(
      viewerId &&
        viewerId !== userId &&
        [...this.friendRequests.values()].some(
          (r) =>
            r.status === 'pending' &&
            ((r.senderId === viewerId && r.receiverId === userId) ||
              (r.senderId === userId && r.receiverId === viewerId)),
        ),
    );
    const isBlocked = Boolean(viewerId && this.blocks.get(viewerId)?.has(userId));
    const countryCode = isSelf || privacy.showCountry ? summary.profile.countryCode : 'UN';
    const equippedRelic = this.computeEquippedRelic(summary.onlineProgression.verifiedRankedWins);
    const presence = this.getPresence(userId, viewerId);
    const prefs = (profRec?.preferences ?? {}) as Record<string, unknown>;
    return {
      id: summary.id,
      userId: summary.id,
      playerCode: summary.playerCode,
      username: summary.username,
      displayName: summary.profile.displayName,
      ...(isSelf ? { firstName: typeof prefs.firstName === 'string' ? prefs.firstName : '' } : {}),
      ...(isSelf ? { lastName: typeof prefs.lastName === 'string' ? prefs.lastName : '' } : {}),
      ...(isSelf ? { location: typeof prefs.location === 'string' ? prefs.location : '' } : {}),
      bio: profRec?.bio ?? '',
      avatarVersion,
      avatarUrl,
      countryCode,
      countryFlag: isSelf || privacy.showCountry ? summary.profile.countryFlag : getCountryByCode('UN').flag,
      playerLevel: summary.profile.playerLevel,
      favoriteOpening: summary.profile.favoriteOpening,
      equippedRelic,
      grantedRelics: summary.grantedRelics,
      isAi: false,
      createdAt: summary.createdAt,
      online: presence.online,
      presenceStatus: presence.status,
      lastSeenAt: presence.lastSeenAt,
      profile: {
        displayName: summary.profile.displayName,
        ...(isSelf ? { firstName: typeof prefs.firstName === 'string' ? prefs.firstName : '' } : {}),
        ...(isSelf ? { lastName: typeof prefs.lastName === 'string' ? prefs.lastName : '' } : {}),
        ...(isSelf ? { location: typeof prefs.location === 'string' ? prefs.location : '' } : {}),
        bio: profRec?.bio ?? '',
        avatarVersion,
        avatarUrl,
        totalXp: summary.profile.totalXp,
        playerLevel: summary.profile.playerLevel,
        equippedArmyId: summary.profile.equippedArmyId,
        favoriteOpening: summary.profile.favoriteOpening,
        countryCode,
        countryFlag: isSelf || privacy.showCountry ? summary.profile.countryFlag : getCountryByCode('UN').flag,
        aiPracticeRatings: summary.profile.aiPracticeRatings,
        ...(isSelf ? { preferences: profRec?.preferences ?? {} } : {}),
      },
      ratings: summary.ratings,
      competitiveStats: summary.competitiveStats,
      competitiveStatsByCategory: summary.competitiveStatsByCategory,
      onlineStats: summary.onlineStats,
      onlineStatsByCategory: summary.onlineStatsByCategory,
      legacyUnverifiedGames: summary.legacyUnverifiedGames,
      highestRatings: summary.highestRatings,
      ratingSystem: CATEGORY_RATING_SYSTEM,
      onlineProgression: summary.onlineProgression,
      aiPracticeStats: {
        games: aiMatches.length,
        wins: aiWins,
        losses: aiLosses,
        draws: aiDraws,
      },
      ownedKingdomsCount: summary.ownedArmyIds.length,
      ownedArmyIds: summary.ownedArmyIds,
      titles: summary.titles,
      friendsCount: this.friendships.get(userId)?.size ?? 0,
      isFriend,
      hasPendingRequest,
      isBlocked,
      sideStats: summary.sideStats,
      canViewRecentGames: isSelf || privacy.showRecentGames,
      allowChallenges: privacy.allowChallenges,
    };
  }

  public getPaginatedMatchesForUser(
    userId: string,
    page = 1,
    limit = 20,
    filters: {
      opponentType?: 'human' | 'ai';
      timeCategory?: string;
      rated?: boolean;
      result?: 'win' | 'loss' | 'draw';
      historyOnly?: boolean;
    } = {},
    viewerId: string | null = userId,
  ) {
    const safePage = Number.isFinite(page) ? Math.max(1, Math.trunc(page)) : 1;
    const safeLimit = Number.isFinite(limit) ? Math.max(1, Math.min(50, Math.trunc(limit))) : 20;
    const all = [...this.matches.values()]
      .filter((m) => !this.pendingOnlineCreations.has(m.id) && !this.pendingOnlineSettlements.has(m.id) && (m.whiteUserId === userId || m.blackUserId === userId))
      .filter((m) => !filters.historyOnly || ['completed', 'aborted', 'invalidated'].includes(m.status))
      .filter((m) => {
        // Match history must enforce the same participant/private-game rules as
        // GET /matches/:matchId, including when browsing someone else's profile.
        if (viewerId && (m.whiteUserId === viewerId || m.blackUserId === viewerId)) return true;
        if (m.status !== 'completed') return false;
        return ![m.whiteUserId, m.blackUserId].some(id =>
          id && this.profiles.get(id)?.privacySettings?.showRecentGames === false);
      })
      .filter((m) => {
        const isAiMatch = Boolean(
          m.aiIdentityId ||
            m.botId ||
            m.matchClassification === 'HUMAN_VS_AI_FALLBACK' ||
            m.matchClassification === 'HUMAN_VS_AI_PRACTICE' ||
            m.matchClassification === 'CAMPAIGN',
        );
        if (filters.opponentType === 'ai' && !isAiMatch) return false;
        if (filters.opponentType === 'human' && isAiMatch) return false;
        if (filters.timeCategory && this.matchRatingCategory(m) !== filters.timeCategory) return false;
        const isRated = m.ratingScope === 'human_competitive' || (!m.ratingSystem && m.mode === 'ranked_online' && m.whiteUserId && m.blackUserId && m.ratingDeltaWhite != null && m.ratingDeltaBlack != null);
        if (typeof filters.rated === 'boolean' && isRated !== filters.rated) return false;
        if (filters.result) {
          const isWhite = m.whiteUserId === userId;
          if (filters.result === 'draw' && m.outcome !== 'draw') return false;
          if (filters.result === 'win' && !((isWhite && m.outcome === 'white_win') || (!isWhite && m.outcome === 'black_win'))) return false;
          if (filters.result === 'loss' && !((isWhite && m.outcome === 'black_win') || (!isWhite && m.outcome === 'white_win'))) return false;
        }
        return true;
      })
      .sort((a, b) => filters.historyOnly
        ? (b.completedAt ?? b.createdAt).localeCompare(a.completedAt ?? a.createdAt)
        : b.createdAt.localeCompare(a.createdAt));
    const start = (safePage - 1) * safeLimit;
    const pageMatches = all.slice(start, start + safeLimit);
    const reviewMetadata = this.getHistoryReviewMetadata(pageMatches, viewerId);
    const sliced = pageMatches.map((m) => ({
      ...this.enrichMatchPayload(m),
      timeCategory: this.matchRatingCategory(m),
      ...(m.ratingSystem === 'overall_v1' ? { historicalTimeCategory: m.timeCategory } : {}),
      totalPlies: m.moves.length,
      ...reviewMetadata.get(m.id),
    }));
    return {
      page: safePage,
      limit: safeLimit,
      total: all.length,
      matches: sliced,
    };
  }

  // ---- Persistent AI Identities & Separate Dynamic AI Ratings ----
  public listAiOpponents(params: { search?: string; timeCategory?: TimeCategory; scope?: 'all' | 'pilot'; page?: number; limit?: number; sort?: 'rating_desc' | 'rating_asc' } = {}) {
    const q = params.search?.trim().toLowerCase() ?? '';
    const cat = params.timeCategory ?? 'blitz';
    const pilotSet = params.scope === 'pilot' ? new Set(PILOT_AI_HANDLES) : null;
    const desc = params.sort === 'rating_desc';
    const all = [...this.aiIdentities.values()]
      .filter((ai) => ai.active)
      .filter((ai) => !pilotSet || pilotSet.has(ai.handle))
      .filter((ai) =>
        !q ||
        ai.displayName.toLowerCase().includes(q) ||
        ai.handle.toLowerCase().includes(q) ||
        ai.personality.toLowerCase().includes(q) ||
        ai.countryCode.toLowerCase() === q,
      )
      .sort((a, b) => {
        const ra = a.ratings[cat]?.rating ?? a.calibratedStrengthElo;
        const rb = b.ratings[cat]?.rating ?? b.calibratedStrengthElo;
        return desc ? rb - ra : ra - rb;
      });
    const page = Math.max(1, params.page ?? 1);
    const limit = Math.max(1, Math.min(100, params.limit ?? 50));
    const start = (page - 1) * limit;
    return {
      total: all.length,
      page,
      limit,
      opponents: all.slice(start, start + limit),
    };
  }

  public getAiOpponentProfile(aiId: string) {
    const ai = this.aiIdentities.get(aiId);
    if (!ai) throw new DomainError(404, 'AI opponent not found');
    const history = this.aiRatingHistory
      .filter((h) => h.aiIdentityId === aiId)
      .sort((a, b) => b.recordedAt.localeCompare(a.recordedAt))
      .slice(0, 60);
    // These totals describe real authoritative online games, including casual
    // games. Keep the stored rated counters (used for rating/leaderboards) intact.
    const onlineStats = { games: 0, wins: 0, losses: 0, draws: 0 };
    for (const m of this.matches.values()) {
      if (m.aiIdentityId !== aiId || !this.isOnlineAiMatch(m) ||
          m.status !== 'completed' || m.fairPlayStatus === 'invalidated' ||
          this.pendingOnlineSettlements.has(m.id) || m.isCustomPosition ||
          m.timeCategory === 'untimed' || m.moves.length < 2 ||
          !['white_win', 'black_win', 'draw'].includes(m.outcome ?? '')) continue;
      onlineStats.games++;
      if (m.outcome === 'draw') onlineStats.draws++;
      else if (m.outcome === (m.playerColor === 'white' ? 'black_win' : 'white_win')) onlineStats.wins++;
      else onlineStats.losses++;
    }
    const recentMatches = [...this.matches.values()]
      .filter((m) => m.aiIdentityId === aiId && m.status === 'completed' && !this.pendingOnlineSettlements.has(m.id) &&
        [m.whiteUserId, m.blackUserId].every(id => !id ||
          this.profiles.get(id)?.privacySettings?.showRecentGames !== false))
      .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
      .slice(0, 20)
      .map(m => this.projectMatchCountryPrivacy(m));
    return {
      ...ai,
      rating: ai.calibratedStrengthElo,
      isAi: true,
      winPercentage: ai.totalGames > 0 ? Math.round((ai.wins / ai.totalGames) * 1000) / 10 : 0,
      onlineStats,
      ratingHistory: history,
      recentMatches,
    };
  }

  /**
   * Completes an AI fallback / AI practice match with legal move replay validation.
   * STRICT INVARIANT: NEVER touches human ranked ratings, leaderboards, Veteran
   * 10,000/4,000 counters, online gate counters, or human Relic progress!
   */
  public completeAiFallbackMatch(
    userId: string,
    payload: {
      aiIdentityId: string;
      matchClassification: 'HUMAN_VS_AI_FALLBACK' | 'HUMAN_VS_AI_PRACTICE';
      timeCategory: TimeCategory | 'untimed';
      timeControlLabel: string;
      initialSeconds: number;
      incrementSeconds: number;
      playerColor: 'white' | 'black';
      uciMoves: string[];
      terminationReason: string;
      declaredResult: 'win' | 'loss' | 'draw';
      idempotencyKey: string;
      openingName?: string | null;
      ecoCode?: string | null;
      durationSeconds?: number | null;
      initialFen?: string;
    },
  ) {
    const untimed = payload.timeCategory === 'untimed';
    if (untimed
      ? payload.matchClassification !== 'HUMAN_VS_AI_PRACTICE' || payload.initialSeconds !== 0 || payload.incrementSeconds !== 0
      : !Number.isInteger(payload.initialSeconds) || payload.initialSeconds < 30 || payload.initialSeconds > 7200 ||
        !Number.isInteger(payload.incrementSeconds) || payload.incrementSeconds < 0 || payload.incrementSeconds > 120) {
      throw new DomainError(400, 'Invalid practice time control', 'INVALID_TIME_CONTROL');
    }
    const scopedKey = scopedClaimKey(userId, 'ai_match', payload.aiIdentityId, payload.idempotencyKey);
    const fingerprint = hashFingerprint({
      userId,
      aiIdentityId: payload.aiIdentityId,
      uciMoves: payload.uciMoves,
      terminationReason: payload.terminationReason,
      declaredResult: payload.declaredResult,
      initialFen: payload.initialFen ?? START_FEN, playerColor: payload.playerColor,
      initialSeconds: payload.initialSeconds, incrementSeconds: payload.incrementSeconds,
      matchClassification: payload.matchClassification,
    });
    const existingClaim = this.rewardClaims.get(scopedKey);
    if (existingClaim) {
      if (existingClaim.userId !== userId || (existingClaim.requestFingerprint && existingClaim.requestFingerprint !== fingerprint)) {
        throw new DomainError(409, 'Idempotency key already used with different parameters', 'IDEMPOTENCY_KEY_REUSE');
      }
      return { duplicate: true, match: existingClaim.matchId ? this.matches.get(existingClaim.matchId) ?? null : null };
    }
    const profile = this.profiles.get(userId);
    const ai = this.aiIdentities.get(payload.aiIdentityId);
    if (!profile) throw new DomainError(404, 'User profile not found');
    if (!ai) throw new DomainError(404, 'AI opponent not found');

    const startFenRaw = payload.initialFen ?? START_FEN;
    const fenCheck = validateFenString(startFenRaw);
    if (!fenCheck.valid) {
      throw new DomainError(400, `Invalid initial FEN: ${fenCheck.error ?? 'malformed'}`, 'INVALID_FEN');
    }
    const startFen = fenCheck.normalized;
    const isCustomPosition = !isStandardStartFen(startFen);

    const replay = replayAndValidateMoves(startFen, payload.uciMoves);
    if (!replay.valid) {
      throw new DomainError(400, `AI match replay failed: ${replay.error}`, 'INVALID_MOVES');
    }

    const history = [startFen];
    let reconstructedPgn = '';
    const reconstructed = payload.uciMoves.map((uci, idx) => {
      const mv = validateAndApplyMove(history[history.length - 1], uci, history, reconstructedPgn)!;
      history.push(mv.fenAfter); reconstructedPgn = mv.pgn;
      return { ply: idx + 1, san: mv.san, uci: mv.uci, fenAfter: mv.fenAfter, elapsedMs: 0, serverTimestamp: new Date().toISOString() };
    });
    let derivedResult: 'win' | 'loss' | 'draw' = payload.declaredResult;
    let outcome: 'white_win' | 'black_win' | 'draw';
    if (payload.terminationReason === 'resignation' || payload.terminationReason === 'timeout') {
      if (payload.declaredResult === 'win') {
        throw new DomainError(
          403,
          `Client-claimed AI ${payload.terminationReason} cannot grant a rated win.`,
          'AI_WIN_NOT_VERIFIABLE',
        );
      }
      derivedResult = 'loss';
      outcome = payload.playerColor === 'white' ? 'black_win' : 'white_win';
    } else if (payload.terminationReason === 'agreement') {
      if (payload.declaredResult !== 'draw') {
        throw new DomainError(400, 'Draw agreement must have draw outcome', 'OUTCOME_MISMATCH');
      }
      derivedResult = 'draw';
      outcome = 'draw';
    } else {
      const checked = deriveOutcomeFromReplay(replay, payload.terminationReason, payload.playerColor);
      if (!checked.ok) {
        throw new DomainError(400, checked.message, checked.code);
      }
      if (payload.declaredResult !== checked.result) {
        throw new DomainError(
          400,
          `Declared result '${payload.declaredResult}' conflicts with validated board outcome '${checked.result}'.`,
          'OUTCOME_MISMATCH',
        );
      }
      derivedResult = checked.result;
      outcome = checked.outcome;
    }

    const cat = untimed ? 'untimed' : this.timeCategoryForSeconds(payload.initialSeconds, payload.incrementSeconds);
    const eligible = !isCustomPosition && payload.uciMoves.length >= 4 && payload.terminationReason !== 'aborted';
    const matchId = crypto.randomUUID();
    const nowIso = new Date().toISOString();

    const pgnHash = computeCanonicalPgnHash(startFen, payload.uciMoves);
    const match: MatchRecord = {
      id: matchId,
      mode: 'bot_practice',
      timeCategory: cat,
      timeControlLabel: untimed ? 'untimed' : canonicalTimeControlLabel(payload.initialSeconds, payload.incrementSeconds),
      initialSeconds: payload.initialSeconds,
      incrementSeconds: payload.incrementSeconds,
      whiteUserId: payload.playerColor === 'white' ? userId : null,
      blackUserId: payload.playerColor === 'black' ? userId : null,
      botId: null,
      playerColor: payload.playerColor,
      initialFen: startFen,
      currentFen: replay.finalFen,
      pgn: replay.pgn,
      whiteTimeMs: payload.initialSeconds * 1000,
      blackTimeMs: payload.initialSeconds * 1000,
      lastMoveAtMs: Date.now(),
      status: 'completed',
      outcome,
      terminationReason: payload.terminationReason,
      isRewardEligible: false,
      isCustomPosition,
      verificationLevel: isCustomPosition ? 'custom_position_practice' : 'client_replay_unverified',
      fairPlayStatus: 'clear',
      drawOfferedBy: null,
      moves: reconstructed,
      fenHistory: history,
      ratingDeltaWhite: null,
      ratingDeltaBlack: null,
      xpAwardedWhite: 0,
      xpAwardedBlack: 0,
      apAwardedWhite: 0,
      apAwardedBlack: 0,
      matchClassification: payload.matchClassification,
      aiIdentityId: ai.id,
      openingName: payload.openingName ?? null,
      ecoCode: payload.ecoCode ?? null,
      pgnHash,
      durationSeconds: payload.durationSeconds ?? null,
      whiteCountryCode: payload.playerColor === 'white' ? (profile.countryCode ?? 'UN') : ai.countryCode,
      blackCountryCode: payload.playerColor === 'black' ? (profile.countryCode ?? 'UN') : ai.countryCode,
      createdAt: nowIso,
      completedAt: nowIso,
    };

    // Legacy replay is not server-authoritative, regardless of a legal move list.
    // It can be saved for history/review but never awards rating or progression.
    const humanRatingDelta = 0;
    match.ratingScope = 'unrated';
    match.opponentFixedRating = true;

    match.pgn = this.getDisplayPgn(match);
    this.matches.set(match.id, match);
    this.rewardClaims.set(scopedKey, {
      id: crypto.randomUUID(),
      idempotencyKey: scopedKey,
      requestFingerprint: fingerprint,
      userId,
      matchId,
      claimType: 'ai_match_record',
      xpAmount: 0,
      apAmount: 0,
      armyId: null,
      status: 'granted',
      createdAt: nowIso,
    });

    if (eligible) {
      this.ensureAnalysisJob(match, 'normal', 3, userId);
    }

    return {
      duplicate: false,
      match,
      humanAiPracticeRating: cat === 'untimed' ? null : this.getCategoryRating(userId, cat),
      humanRatingDelta,
      aiOpponent: {
        id: ai.id,
        displayName: ai.displayName,
        countryCode: ai.countryCode,
        countryFlag: ai.countryFlag,
        rating: cat === 'untimed' ? null : ai.ratings[cat],
        ratingDelta: 0,
        fixedRating: true,
      },
    };
  }

  // ---- Permanent Depth-Aware Review Cache & Durable Analysis Jobs ----
  public ensureAnalysisJob(
    match: MatchRecord,
    level: AnalysisLevel,
    priority: number,
    requestedByUserId: string | null = null,
  ): AnalysisJobRecord {
    return this.ensureAnalysisJobFromCandidates(match, level, priority, requestedByUserId, this.analysisJobs.values());
  }

  private ensureAnalysisJobFromCandidates(
    match: MatchRecord,
    level: AnalysisLevel,
    priority: number,
    requestedByUserId: string | null,
    candidates: Iterable<AnalysisJobRecord>,
  ): AnalysisJobRecord {
    const pgnHash = match.pgnHash ?? computeCanonicalPgnHash(match.initialFen, match.moves.map((m) => m.uci));
    match.pgnHash = pgnHash;
    const key = `${match.id}:${level}:${pgnHash}:${requestedByUserId ?? 'server'}`;
    const existing = [...candidates].find(j => j.matchId === match.id && j.analysisLevel === level && j.pgnHash === pgnHash && j.requestedByUserId === requestedByUserId);
    if (existing) {
      // Reuse existing job; bump priority if user explicitly requested Full Review.
      if (priority < existing.priority && existing.status !== 'COMPLETED') {
        existing.priority = priority;
        existing.updatedAt = new Date().toISOString();
      }
      return existing;
    }
    const nowIso = new Date().toISOString();
    const job: AnalysisJobRecord = {
      id: crypto.randomUUID(),
      matchId: match.id,
      pgnHash,
      analysisLevel: level,
      priority,
      status: 'PENDING',
      workerIdentity: null,
      leaseExpiresAt: null,
      attemptCount: 0,
      maxAttempts: 5,
      progressPct: 0,
      completedPositions: 0,
      totalPositions: match.moves.length,
      lastCheckpoint: 0,
      failureReason: null,
      retryAt: null,
      requestedByUserId,
      createdAt: nowIso,
      updatedAt: nowIso,
    };
    this.analysisJobs.set(key, job);
    return job;
  }

  private reviewVisibleTo(review: StoredGameReviewRecord, viewerId: string | null): boolean {
    return !this.pendingSharedReviews.has(review.id) && ((review.verificationStatus === 'verified' && review.submittedByUserId === null) ||
      (review.verificationStatus !== 'rejected' && viewerId !== null && review.submittedByUserId === viewerId));
  }

  public getReviewsForMatch(matchId: string, viewerId: string | null, currentOnly = false): {
    preferred: StoredGameReviewRecord | null;
    normal: StoredGameReviewRecord | null;
    full: StoredGameReviewRecord | null;
    jobs: AnalysisJobRecord[];
  } {
    const reviews = this.selectReviewsForMatch(matchId, viewerId, currentOnly, this.gameReviews.values());
    const jobs = [...this.analysisJobs.values()].filter((j) => j.matchId === matchId && viewerId !== null && j.requestedByUserId === viewerId);
    return { ...reviews, jobs };
  }

  private selectReviewsForMatch(
    matchId: string,
    viewerId: string | null,
    currentOnly: boolean,
    candidates: Iterable<StoredGameReviewRecord>,
  ) {
    const match = this.matches.get(matchId);
    const participant = match && (match.whiteUserId === viewerId || match.blackUserId === viewerId);
    const expectedHash = match && computeCanonicalPgnHash(match.initialFen, match.moves.map(m => m.uci));
    const list = [...candidates].filter((r) => r.matchId === matchId &&
      r.pgnHash === expectedHash && this.reviewVisibleTo(r, viewerId) &&
      (r.executionEnv !== SHARED_ENV || (participant && sharedCacheMatches(r, match!, r.analysisLevel))) &&
      (r.accuracyFormulaVersion !== ACCURACY_V4 || accuracyEvidenceValid(r.positions,r.whiteAccuracy,r.blackAccuracy)) &&
      (!currentOnly || r.accuracyFormulaVersion === ACCURACY_V4));
    const preferCurrent = (rows: StoredGameReviewRecord[]) => {
      const current = rows.filter(r => r.accuracyFormulaVersion === ACCURACY_V4);
      return pickPreferredReview(current.length ? current : rows);
    };
    const normal = preferCurrent(list.filter((r) => r.analysisLevel === 'normal'));
    const full = preferCurrent(list.filter((r) => r.analysisLevel === 'full'));
    const preferred = preferCurrent(list);
    return { preferred, normal, full };
  }

  public saveGameReview(
    matchId: string,
    userId: string | null,
    record: Omit<StoredGameReviewRecord, 'id' | 'matchId' | 'submittedByUserId' | 'createdAt' | 'completedAt'>,
    stageShared = false,
  ): { accepted: boolean; reason: string; review: StoredGameReviewRecord | null } {
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    const expectedHash = computeCanonicalPgnHash(match.initialFen, match.moves.map((m) => m.uci));
    if (record.executionEnv === SHARED_ENV && (userId !== null || record.verificationStatus !== 'verified')) {
      throw new DomainError(403, 'Shared engine records can only be produced by the server');
    }
    if (record.pgnHash !== expectedHash) {
      throw new DomainError(400, 'Canonical PGN hash mismatch — analysis rejected', 'PGN_HASH_MISMATCH');
    }
    if (record.positions.length !== match.moves.length && match.moves.length > 0) {
      throw new DomainError(400, `Expected ${match.moves.length} analyzed positions, got ${record.positions.length}`, 'POSITION_COUNT_MISMATCH');
    }

    if (record.accuracyFormulaVersion === ACCURACY_V4) {
      const initial = match.initialFen.trim().split(/\s+/);
      const startsBlack = initial[1] === 'b';
      if (!accuracyEvidenceValid(record.positions,record.whiteAccuracy,record.blackAccuracy) ||
          record.positions.some((p,i)=>p.ply!==i+1||p.playedUci!==match.moves[i].uci||
            p.side!==((i+(startsBlack?1:0))%2===0?'w':'b')||
            p.moveNumber!==Number(initial[5])+Math.floor((i+(startsBlack?1:0))/2))) {
        throw new DomainError(400,'Accuracy evidence must cover the exact replay and recompute consistently','ACCURACY_EVIDENCE_INVALID');
      }
      // Quality metadata comes from the actual comparable depth evidence,
      // not a caller's claimed Full/depth number.
      const depths=record.positions.map(p=>p.accuracyInput!.depth).sort((a,b)=>a-b);
      record={...record,actualMinDepth:depths[0],actualMaxDepth:depths.at(-1)!,
        actualAvgDepth:roundAccuracy(depths.reduce((n,d)=>n+d,0)/depths.length),
        actualMedianDepth:depths[Math.floor(depths.length/2)]};
    }

    const existingSameLevel = pickPreferredReview(
      [...this.gameReviews.values()].filter(
        (r) => r.matchId === matchId && r.pgnHash === expectedHash && r.analysisLevel === record.analysisLevel && r.accuracyFormulaVersion === record.accuracyFormulaVersion && this.reviewVisibleTo(r, userId) &&
          (record.executionEnv !== SHARED_ENV || r.verificationStatus === 'verified' && sharedCacheMatches(r, match, record.analysisLevel)),
      ),
    );
    if (!canSupersedeReview(existingSameLevel, record)) {
      return {
        accepted: false,
        reason: 'Existing completed review has equal or higher quality/trust; preserved without overwrite.',
        review: existingSameLevel,
      };
    }

    const nowIso = new Date().toISOString();
    const saved: StoredGameReviewRecord = {
      ...record,
      id: crypto.randomUUID(),
      matchId,
      submittedByUserId: userId,
      createdAt: nowIso,
      completedAt: nowIso,
    };
    this.gameReviews.set(saved.id, saved);
    if (stageShared) this.pendingSharedReviews.add(saved.id);
    else this.completeReviewJobs(saved);

    return { accepted: true, reason: 'Saved permanently to review cache.', review: saved };
  }

  public finishSharedReview(reviewId: string, committed: boolean): void {
    if (!this.pendingSharedReviews.delete(reviewId)) return;
    const saved = this.gameReviews.get(reviewId);
    if (!saved) return;
    if (!committed) {
      this.gameReviews.delete(reviewId);
      return;
    }
    this.completeReviewJobs(saved);
  }

  private completeReviewJobs(record: StoredGameReviewRecord): void {
    const {matchId, pgnHash: expectedHash, submittedByUserId: userId} = record;
    const nowIso = new Date().toISOString();
    for (const job of this.analysisJobs.values()) {
      if (job.matchId !== matchId || job.analysisLevel !== record.analysisLevel || job.pgnHash !== expectedHash ||
        (record.verificationStatus !== 'verified' && job.requestedByUserId !== userId)) continue;
      job.status = 'COMPLETED';
      job.progressPct = 100;
      job.completedPositions = record.positions.length;
      job.lastCheckpoint = record.positions.length;
      job.leaseExpiresAt = null;
      job.updatedAt = nowIso;
    }

  }

  public getPendingAnalysisJobsForUser(userId: string, limit = 10, currentOnly = false, analysisLevel?: AnalysisLevel, excludedIds: ReadonlySet<string> = new Set()): AnalysisJobRecord[] {
    const now = Date.now();
    // Idle clients poll frequently even when every game is reviewed. Group
    // relevant records once per poll rather than rescanning the global maps
    // for every completed game. Local indexes cannot drift across hydration
    // or mutations, and review selection retains the public cache checks.
    const reviewsByMatch = new Map<string, StoredGameReviewRecord[]>();
    for (const review of this.gameReviews.values()) {
      if (!this.reviewVisibleTo(review, userId)) continue;
      const rows = reviewsByMatch.get(review.matchId) ?? [];
      rows.push(review);
      reviewsByMatch.set(review.matchId, rows);
    }
    const jobsByMatch = new Map<string, AnalysisJobRecord[]>();
    for (const job of this.analysisJobs.values()) {
      if (job.requestedByUserId !== userId) continue;
      const rows = jobsByMatch.get(job.matchId) ?? [];
      rows.push(job);
      jobsByMatch.set(job.matchId, rows);
    }
    const selectedByMatch = new Map<string, ReturnType<AscendraStore['selectReviewsForMatch']>>();
    const selected = (matchId: string) => {
      let result = selectedByMatch.get(matchId);
      if (!result) {
        result = this.selectReviewsForMatch(matchId, userId, currentOnly, reviewsByMatch.get(matchId) ?? []);
        selectedByMatch.set(matchId, result);
      }
      return result;
    };
    // Existing saves may predate per-participant jobs. Create an independent
    // baseline job only for eligible completed games lacking a visible review.
    for (const match of this.matches.values()) {
      if (!this.pendingOnlineSettlements.has(match.id) && match.status === 'completed' && match.outcome !== 'aborted' && match.moves.length >= 2 &&
        (match.whiteUserId === userId || match.blackUserId === userId) &&
        !selected(match.id).preferred) {
        const job = this.ensureAnalysisJobFromCandidates(match, 'normal', 3, userId, jobsByMatch.get(match.id) ?? []);
        if (job.status === 'COMPLETED') { // Legacy completion without the requested current formula
          job.status = 'PENDING'; job.attemptCount = 0; job.progressPct = 0; job.completedPositions = 0; job.lastCheckpoint = 0;
        }
      }
    }
    // Automatically recover stale expired leases
    for (const j of this.analysisJobs.values()) {
      if (j.status === 'PROCESSING' && j.leaseExpiresAt && Date.parse(j.leaseExpiresAt) < now) {
        j.status = j.attemptCount >= j.maxAttempts ? 'FAILED' : 'PENDING';
        j.workerIdentity = null;
        j.leaseExpiresAt = null;
        j.updatedAt = new Date().toISOString();
      }
    }
    return [...this.analysisJobs.values()]
      .filter((j) => j.status === 'PENDING' || j.status === 'PAUSED' || j.status === 'QUEUED')
      .filter((j) => (analysisLevel === undefined || j.analysisLevel === analysisLevel) && !excludedIds.has(j.id))
      .filter((j) => {
        const m = this.matches.get(j.matchId);
        return m && !this.pendingOnlineSettlements.has(m.id) && j.requestedByUserId === userId && (m.whiteUserId === userId || m.blackUserId === userId) && !selected(m.id)[j.analysisLevel];
      })
      // Give untouched jobs a turn before retrying interrupted/failed work.
      // Among retries, rotate least-recently attempted first, even if an
      // interrupted older game has a higher original priority.
      .sort((a, b) => {
        const retry = (j: AnalysisJobRecord) => j.status === 'PAUSED' || j.attemptCount > 0;
        return Number(retry(a)) - Number(retry(b)) ||
          (retry(a) && retry(b) ? a.updatedAt.localeCompare(b.updatedAt) : 0) ||
          a.priority - b.priority || a.createdAt.localeCompare(b.createdAt) || a.id.localeCompare(b.id);
      })
      .slice(0, limit);
  }

  public claimAnalysisJob(jobId: string, userId: string, workerIdentity: string, leaseMs = 120_000): AnalysisJobRecord {
    const job = [...this.analysisJobs.values()].find((j) => j.id === jobId);
    if (!job) throw new DomainError(404, 'Analysis job not found');
    const match = this.matches.get(job.matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (job.requestedByUserId !== userId || (match.whiteUserId !== userId && match.blackUserId !== userId)) {
      throw new DomainError(403, 'Not authorized to claim this job');
    }
    if (job.status === 'COMPLETED') return job;
    const now = Date.now();
    if (job.status === 'PROCESSING' && job.leaseExpiresAt && Date.parse(job.leaseExpiresAt) > now) {
      throw new DomainError(409, 'Analysis job is currently leased by another worker');
    }
    if (job.status === 'FAILED' || job.status === 'CANCELLED' || job.attemptCount >= job.maxAttempts) {
      throw new DomainError(409, 'Analysis job has exhausted its attempts or was cancelled', 'ANALYSIS_JOB_UNAVAILABLE');
    }
    job.status = 'PROCESSING';
    job.workerIdentity = workerIdentity.slice(0, 64);
    job.leaseExpiresAt = new Date(now + Math.max(15_000, Math.min(leaseMs, 600_000))).toISOString();
    job.attemptCount += 1;
    job.updatedAt = new Date(now).toISOString();
    return job;
  }

  public failAnalysisJob(jobId: string, userId: string, reason: string, workerIdentity?: string, cancelled = false): AnalysisJobRecord {
    const job = [...this.analysisJobs.values()].find((j) => j.id === jobId);
    if (!job) throw new DomainError(404, 'Analysis job not found');
    const match = this.matches.get(job.matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (job.requestedByUserId !== userId || (match.whiteUserId !== userId && match.blackUserId !== userId)) {
      throw new DomainError(403, 'Not authorized to update this job');
    }
    if (job.status === 'COMPLETED') return job;
    // A worker must not release another device's renewed lease. Preserve the
    // existing no-identity API for older clients using their original IDs.
    const scopedWorker = /^(web_bg_|android_bg_)/.test(job.workerIdentity ?? '');
    if (job.status !== 'PROCESSING' || !job.leaseExpiresAt || Date.parse(job.leaseExpiresAt) <= Date.now() ||
        ((scopedWorker || workerIdentity !== undefined) && workerIdentity !== job.workerIdentity)) {
      throw new DomainError(409, 'Analysis job lease is no longer owned by this worker', 'ANALYSIS_JOB_LEASE_EXPIRED');
    }
    // Voluntary cancellation while a match starts or app backgrounds is not
    // an engine failure. Only refund the current authenticated matching lease.
    const pause = (cancelled && workerIdentity === job.workerIdentity) ||
      (!scopedWorker && reason === 'CANCELLED');
    if (pause) job.attemptCount = Math.max(0, job.attemptCount - 1);
    job.status = pause ? 'PAUSED' : job.attemptCount >= job.maxAttempts ? 'FAILED' : 'PENDING';
    job.failureReason = pause ? null : reason.slice(0, 300);
    job.workerIdentity = null;
    job.leaseExpiresAt = null;
    job.updatedAt = new Date().toISOString();
    return job;
  }

  // ---- Versioned Legal Agreements & Account Deletion ----
  public getLegalStatusForUser(userId: string) {
    const catalog = loadLegalCatalog();
    const userAcceptances = this.legalAcceptances
      .filter((a) => a.userId === userId)
      .sort((a, b) => b.acceptedAt.localeCompare(a.acceptedAt));

    const requiredPending = catalog.documents
      .filter(
        (doc) =>
          doc.publicationStatus === 'published' &&
          doc.requiresMandatoryAcceptanceWhenPublished &&
          !userAcceptances.some(
            (a) =>
              a.docType === doc.docType &&
              a.version === doc.version &&
              a.contentHash === doc.contentHash,
          ),
      )
      .map((doc) => ({
        id: doc.id,
        docType: doc.docType,
        version: doc.version,
        title: doc.title,
        contentHash: doc.contentHash,
        materialChange: doc.materialChange,
        summary: doc.summary,
        effectiveDate: doc.effectiveDate,
      }));

    return {
      documentsVersion: catalog.documentsVersion,
      pendingOwnerConfirmations: catalog.pendingOwnerConfirmations,
      enforceAcceptance: requiredPending.length > 0,
      requiredPending,
      acceptances: userAcceptances,
    };
  }

  public recordLegalAcceptance(
    userId: string,
    payload: {
      docType: string;
      version: string;
      contentHash: string;
      clientPlatform: 'android' | 'web' | 'api';
      appVersion?: string | null;
    },
  ): LegalAcceptanceRecord {
    const catalog = loadLegalCatalog();
    const doc = catalog.documents.find(
      (d) => d.docType === payload.docType && d.version === payload.version,
    );
    if (!doc) {
      throw new DomainError(404, 'Legal document version not found', 'LEGAL_DOC_NOT_FOUND');
    }
    if (doc.contentHash !== payload.contentHash) {
      throw new DomainError(409, 'Document content hash mismatch — please reload latest terms', 'LEGAL_HASH_MISMATCH');
    }
    const existing = this.legalAcceptances.find(
      (a) =>
        a.userId === userId &&
        a.docType === doc.docType &&
        a.version === doc.version &&
        a.contentHash === doc.contentHash,
    );
    if (existing) return existing;

    const record: LegalAcceptanceRecord = {
      id: crypto.randomUUID(),
      userId,
      documentId: doc.id,
      docType: doc.docType,
      version: doc.version,
      contentHash: doc.contentHash,
      acceptedAt: new Date().toISOString(), // Server-authoritative timestamp ONLY!
      clientPlatform: payload.clientPlatform,
      appVersion: payload.appVersion ? payload.appVersion.slice(0, 32) : null,
    };
    this.legalAcceptances.push(record);
    return record;
  }

  public deleteAndAnonymizeAccount(
    userId: string,
    payload: { password?: string; confirmText: string; reason?: string | null },
    opts?: { skipSyncPasswordVerify?: boolean },
  ): AccountDeletionRequestRecord {
    assertNotOwner(this,userId);
    assertNoEmailChangeInProgress(this,userId);
    const user = this.users.get(userId);
    if (!user) throw new DomainError(404, 'User not found');
    if (user.status === 'deleted') {
      throw new DomainError(409, 'Account has already been deleted');
    }
    if (payload.confirmText !== 'DELETE') {
      throw new DomainError(400, 'Please type DELETE to confirm account deletion', 'CONFIRM_REQUIRED');
    }
    if (!opts?.skipSyncPasswordVerify && !user.isGuest && user.passwordHash) {
      if (!payload.password || !verifyPassword(payload.password, user.passwordHash)) {
        throw new DomainError(401, 'Current password is required to delete this account', 'INVALID_PASSWORD');
      }
    }

    const shortHash = crypto.createHash('sha256').update(userId).digest('hex').slice(0, 8);
    const anonymizedLabel = `deleted_${shortHash}`;
    const nowIso = new Date().toISOString();

    // Erase credentials & personal identifiers immediately; invalidate all JWT sessions.
    user.username = anonymizedLabel;
    user.email = null;
    user.passwordHash = null;
    user.status = 'deleted';
    user.tokenVersion = (user.tokenVersion ?? 1) + 1;
    this.onCredentialVersionChanged?.(user.id);
    user.passwordChangedAt = nowIso;

    const profile = this.profiles.get(userId);
    if (profile) {
      profile.displayName = 'Deleted Player';
      profile.countryCode = 'UN';
      profile.favoriteOpening = '';
      profile.preferredTheme = 'standard';
      profile.bio = '';
      profile.preferences = {};
      profile.avatarVersion = 0;
      profile.privacySettings = { showCountry: false, showRecentGames: false, allowChallenges: false };
    }

    // Revoke reset tokens, social links, challenges, blocks, and notifications.
    for (const [k, tok] of this.passwordResetTokens.entries()) {
      if (tok.userId === userId) this.passwordResetTokens.delete(k);
    }
    this.notifications.delete(userId);
    this.blocks.delete(userId);
    const myFriends = this.friendships.get(userId);
    if (myFriends) {
      for (const fid of myFriends) {
        this.friendships.get(fid)?.delete(userId);
      }
      myFriends.clear();
    }
    for (const [k, fr] of this.friendRequests.entries()) {
      if (fr.senderId === userId || fr.receiverId === userId) this.friendRequests.delete(k);
    }
    for (const [k, fc] of this.friendChallenges.entries()) {
      if (fc.challengerId === userId || fc.opponentId === userId) this.friendChallenges.delete(k);
    }
    this.onlinePresence.delete(userId);

    const request: AccountDeletionRequestRecord = {
      id: crypto.randomUUID(),
      userId,
      status: 'completed',
      reason: payload.reason ? payload.reason.slice(0, 300) : null,
      anonymizedLabel,
      requestedAt: nowIso,
      completedAt: nowIso,
    };
    this.accountDeletionRequests.push(request);
    return request;
  }
}
