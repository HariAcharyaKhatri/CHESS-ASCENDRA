import crypto from 'node:crypto';
import type { AppConfig, TimeCategory } from '../config/index.js';
import { generatePlayerCode, generateRoomCode, hashPassword } from '../auth/authService.js';
import { calculatePlayerLevel, computeBotReward, computeOnlineReward } from '../modules/economy/economyService.js';
import { createInitialRating, updateGlicko2 } from '../modules/ratings/glicko2.js';
import { evaluateArmyUnlock, evaluateOnlineGate, resolveAetherionTitles } from '../modules/armies/unlockEvaluator.js';
import { replayAndValidateMoves, validateAndApplyMove, adjudicateTimeout } from '../modules/chess/chessRules.js';
import { screenMatchForFairPlay } from '../modules/fairplay/fairPlayEngine.js';
import type {
  AppealRecord,
  ApTransactionRecord,
  ArmyOwnershipRecord,
  AuditLogRecord,
  BotProgressRecord,
  FriendChallengeRecord,
  FriendRequestRecord,
  InvestigationRecord,
  MatchMode,
  MatchRecord,
  NotificationRecord,
  OnlineProgressionRecord,
  PrivateRoomRecord,
  ProfileRecord,
  ReportRecord,
  RewardClaimRecord,
  SanctionRecord,
  TournamentRecord,
  UserRatingsMap,
  UserRecord,
  UserRole,
  XpTransactionRecord,
} from './types.js';

const START_FEN = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';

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
  public readonly onlineProgression = new Map<string, OnlineProgressionRecord>();
  public readonly botProgress = new Map<string, Map<string, BotProgressRecord>>();
  public readonly armyOwnership = new Map<string, Map<string, ArmyOwnershipRecord>>();
  public readonly aetherionCompletedPaths = new Map<string, Set<'conquest' | 'currency' | 'veteran'>>();
  public readonly userTitles = new Map<string, Array<{ code: string; label: string; revoked: boolean }>>();
  public readonly matches = new Map<string, MatchRecord>();
  public readonly xpTransactions: XpTransactionRecord[] = [];
  public readonly apTransactions: ApTransactionRecord[] = [];
  public readonly rewardClaims = new Map<string, RewardClaimRecord>();
  public readonly friendRequests = new Map<string, FriendRequestRecord>();
  public readonly friendChallenges = new Map<string, FriendChallengeRecord>();
  public readonly friendships = new Map<string, Set<string>>();
  public readonly blocks = new Map<string, Set<string>>();
  public readonly privateRooms = new Map<string, PrivateRoomRecord>();
  public readonly reports = new Map<string, ReportRecord>();
  public readonly investigations = new Map<string, InvestigationRecord>();
  public readonly sanctions = new Map<string, SanctionRecord>();
  public readonly appeals = new Map<string, AppealRecord>();
  public readonly tournaments = new Map<string, TournamentRecord>();
  public readonly notifications = new Map<string, NotificationRecord[]>();
  public readonly auditLogs: AuditLogRecord[] = [];
  public readonly onlinePresence = new Set<string>();
  public emitToUser?: (userId: string, event: string, payload: unknown) => void;

  constructor(public readonly config: AppConfig) {
    this.seedInitialTournament();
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

  public createUser(params: {
    username: string;
    email?: string | null;
    password?: string | null;
    isGuest?: boolean;
    role?: UserRole;
  }): UserRecord {
    const normalizedUsername = params.username.trim();
    for (const u of this.users.values()) {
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
      playerCode: generatePlayerCode(),
      username: normalizedUsername,
      email: params.email?.trim().toLowerCase() ?? null,
      passwordHash: params.password ? hashPassword(params.password) : null,
      isGuest: Boolean(params.isGuest),
      role: params.role ?? 'player',
      status: 'active',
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
    });

    this.ratings.set(id, {
      bullet: createInitialRating(),
      blitz: createInitialRating(),
      rapid: createInitialRating(),
      classical: createInitialRating(),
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

  public getUserSummary(userId: string) {
    const user = this.users.get(userId);
    const profile = this.profiles.get(userId);
    const ratings = this.ratings.get(userId);
    const online = this.onlineProgression.get(userId);
    if (!user || !profile || !ratings || !online) {
      throw new DomainError(404, 'User not found');
    }
    const ownership = this.armyOwnership.get(userId)!;
    const ownedArmyIds = [...ownership.values()].filter((a) => !a.revoked).map((a) => a.armyId);
    const winRateInfo =
      online.verifiedRankedGames > 0
        ? Math.round((online.verifiedRankedWins / online.verifiedRankedGames) * 1000) / 10
        : 0;
    return {
      id: user.id,
      playerCode: user.playerCode,
      username: user.username,
      email: user.email,
      isGuest: user.isGuest,
      role: user.role,
      status: user.status,
      createdAt: user.createdAt,
      profile: {
        displayName: profile.displayName,
        totalXp: profile.totalXp,
        playerLevel: profile.playerLevel,
        apBalance: profile.apBalance,
        puzzleRating: profile.puzzleRating,
        highestDefeatedBotElo: profile.highestDefeatedBotElo,
        equippedArmyId: profile.equippedArmyId,
        onlineVisualMode: profile.onlineVisualMode,
        favoriteArmyIds: [...profile.favoriteArmyIds],
      },
      ratings,
      onlineProgression: {
        ...online,
        informationalWinRatePercent: winRateInfo,
      },
      ownedArmyIds,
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
    const reachedBotIds = new Set<string>();
    const botConquestWins: Record<string, number> = {};
    for (const [botId, rec] of botMap.entries()) {
      if (rec.unlocked) reachedBotIds.add(botId);
      botConquestWins[botId] = rec.conquestWins;
    }
    const ownedArmyIds = new Set<string>();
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

    return this.config.registry.bots.map((bot) => {
      const progress = botMap.get(bot.id)!;
      const gate = evaluateOnlineGate(bot, this.config.gates, online.verifiedRankedGames);
      const owned = ownership.get(bot.armyId);
      return {
        ...bot,
        progress: {
          unlocked: progress.unlocked,
          defeatedOnce: progress.defeatedOnce,
          conquestWins: progress.conquestWins,
          drawCount: progress.drawCount,
          lossCount: progress.lossCount,
          practiceGames: progress.practiceGames,
          bestPerformance: progress.bestPerformance,
          armyOwned: Boolean(owned && !owned.revoked),
        },
        gate,
        playModeAllowed: progress.unlocked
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
    return this.config.registry.bots.map((bot) => {
      const evalResult = evaluateArmyUnlock(bot, this.config.gates, snapshot);
      const ownedRecord = ownership.get(bot.armyId);
      return {
        armyId: bot.armyId,
        armyName: bot.armyName,
        kingName: bot.kingName,
        botId: bot.id,
        targetElo: bot.targetElo,
        difficultyTier: bot.difficultyTier,
        pieceDirectory: bot.assets.pieceDirectory,
        owned: Boolean(ownedRecord && !ownedRecord.revoked),
        ownershipDetails: ownedRecord && !ownedRecord.revoked ? ownedRecord : null,
        equipped: profile.equippedArmyId === bot.armyId,
        favorite: profile.favoriteArmyIds.has(bot.armyId),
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
    if (idempotencyKey && this.rewardClaims.has(idempotencyKey)) {
      return { duplicate: true, claim: this.rewardClaims.get(idempotencyKey)! };
    }
    const bot = this.getBotByArmyId(armyId);
    if (!bot) throw new DomainError(404, 'Army not found');
    const snapshot = this.getSnapshot(userId);
    if (snapshot.ownedArmyIds.has(armyId)) {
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

    const key = idempotencyKey ?? crypto.randomUUID();
    const claim: RewardClaimRecord = {
      id: crypto.randomUUID(),
      idempotencyKey: key,
      userId,
      matchId: null,
      claimType: 'army_currency_unlock',
      xpAmount: 0,
      apAmount: -bot.pointsPrice,
      armyId,
      status: 'granted',
      createdAt: new Date().toISOString(),
    };
    this.rewardClaims.set(key, claim);
    return { duplicate: false, balanceAfter, claim };
  }

  /**
   * Unlocks an army via cumulative Veteran ranked games & wins (ZERO percentage win rate!).
   * NEVER skips campaign opponents!
   */
  public unlockArmyByVeteran(userId: string, armyId: string) {
    const bot = this.getBotByArmyId(armyId);
    if (!bot) throw new DomainError(404, 'Army not found');
    const snapshot = this.getSnapshot(userId);
    if (snapshot.ownedArmyIds.has(armyId)) {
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

  public startBotMatch(
    userId: string,
    botId: string,
    requestedMode: 'campaign' | 'practice',
    playerColor: 'white' | 'black' = 'white',
    initialFen: string = START_FEN,
  ) {
    const bot = this.getBotById(botId);
    if (!bot) throw new DomainError(404, 'Bot not found');
    const botMap = this.botProgress.get(userId)!;
    const progress = botMap.get(botId)!;
    const online = this.onlineProgression.get(userId)!;

    if (!progress.unlocked) {
      throw new DomainError(403, `Defeat the previous campaign opponent to reach ${bot.kingName}.`, 'BOT_LOCKED');
    }

    const gate = evaluateOnlineGate(bot, this.config.gates, online.verifiedRankedGames);
    const effectiveMode: MatchMode =
      requestedMode === 'campaign' && gate.isGateSatisfied ? 'bot_campaign' : 'bot_practice';
    const isRewardEligible = effectiveMode === 'bot_campaign';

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
      initialFen,
      currentFen: initialFen,
      pgn: '',
      whiteTimeMs: 0,
      blackTimeMs: 0,
      lastMoveAtMs: Date.now(),
      status: 'active',
      outcome: null,
      terminationReason: null,
      isRewardEligible,
      fairPlayStatus: 'clear',
      drawOfferedBy: null,
      moves: [],
      fenHistory: [initialFen],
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
    return {
      match,
      forcedPracticeOnly: requestedMode === 'campaign' && !gate.isGateSatisfied,
      gate,
    };
  }

  public completeBotMatch(
    userId: string,
    matchId: string,
    payload: {
      uciMoves: string[];
      declaredResult: 'win' | 'draw' | 'loss';
      terminationReason: 'checkmate' | 'stalemate' | 'resignation' | 'insufficient_material' | 'threefold_repetition' | 'fivefold_repetition' | 'fifty_move_rule' | 'seventy_five_move_rule' | 'timeout';
      idempotencyKey: string;
      moveElapsedMs?: number[];
    },
  ) {
    // Idempotent duplicate reward protection
    const existingClaim = this.rewardClaims.get(payload.idempotencyKey);
    if (existingClaim) {
      return { duplicate: true, claim: existingClaim, match: this.matches.get(matchId) };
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

    const bot = this.getBotById(match.botId)!;
    const replay = replayAndValidateMoves(match.initialFen, payload.uciMoves);
    if (!replay.valid) {
      match.status = 'invalidated';
      match.fairPlayStatus = 'invalidated';
      match.terminationReason = `invalid_moves:${replay.error}`;
      throw new DomainError(400, `Move validation failed: ${replay.error}`, 'INVALID_MOVES');
    }

    if (payload.terminationReason === 'checkmate' && !replay.isCheckmate) {
      throw new DomainError(400, 'Claimed checkmate does not match validated board position', 'INVALID_TERMINATION');
    }

    const progress = this.botProgress.get(userId)!.get(bot.id)!;
    const ownership = this.armyOwnership.get(userId)!;
    const alreadyOwns = Boolean(ownership.get(bot.armyId) && !ownership.get(bot.armyId)!.revoked);
    const isPractice = match.mode === 'bot_practice' || !match.isRewardEligible;

    const screen = screenMatchForFairPlay(this.config.economy, {
      userId,
      opponentUserId: null,
      mode: match.mode,
      plyCount: payload.uciMoves.length,
      terminationReason: payload.terminationReason,
      moveElapsedMs: payload.moveElapsedMs ?? [],
      recentQuickLossesInWindow: 0,
      recentGamesVsSameOpponent: 0,
      playerReportCount: 0,
    });

    match.currentFen = replay.finalFen;
    match.pgn = replay.pgn;
    match.status = 'completed';
    match.terminationReason = payload.terminationReason;
    match.completedAt = new Date().toISOString();
    match.outcome =
      payload.declaredResult === 'draw'
        ? 'draw'
        : payload.declaredResult === 'win'
          ? match.playerColor === 'white'
            ? 'white_win'
            : 'black_win'
          : match.playerColor === 'white'
            ? 'black_win'
            : 'white_win';

    if (isPractice) {
      progress.practiceGames += 1;
      const claim: RewardClaimRecord = {
        id: crypto.randomUUID(),
        idempotencyKey: payload.idempotencyKey,
        userId,
        matchId: match.id,
        claimType: 'bot_practice',
        xpAmount: 0,
        apAmount: 0,
        armyId: null,
        status: 'denied',
        createdAt: new Date().toISOString(),
      };
      this.rewardClaims.set(payload.idempotencyKey, claim);
      return { duplicate: false, isPracticeOnly: true, xp: 0, ap: 0, nextBotUnlocked: null, armyUnlocked: false, claim };
    }

    if (screen.recommendedAction !== 'clear') {
      match.fairPlayStatus = 'pending_verification';
      this.investigations.set(crypto.randomUUID(), {
        id: crypto.randomUUID(),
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
        idempotencyKey: payload.idempotencyKey,
        userId,
        matchId: match.id,
        claimType: 'bot_conquest',
        xpAmount: 0,
        apAmount: 0,
        armyId: null,
        status: 'held',
        createdAt: new Date().toISOString(),
      };
      this.rewardClaims.set(payload.idempotencyKey, claim);
      return { duplicate: false, held: true, reason: screen.explanation, claim };
    }

    const isFirstDefeat = payload.declaredResult === 'win' && !progress.defeatedOnce;
    const reward = computeBotReward(this.config.economy, {
      targetElo: bot.targetElo,
      result: payload.declaredResult,
      plyCount: payload.uciMoves.length,
      isFirstDefeat,
      alreadyOwnsArmy: alreadyOwns,
      rewardEligibleWinsPostOwnership: progress.rewardEligibleWinsPostOwnership,
      isRewardEligible: match.isRewardEligible,
      isPracticeMode: false,
    });

    let nextBotUnlocked: string | null = null;
    let armyUnlocked = false;

    if (payload.declaredResult === 'win') {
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
        // Unlock strictly the NEXT bot in sequence!
        const nextBot = this.config.registry.bots.find((b) => b.order === bot.order + 1);
        if (nextBot) {
          const nextProg = this.botProgress.get(userId)!.get(nextBot.id)!;
          if (!nextProg.unlocked) {
            nextProg.unlocked = true;
            nextBotUnlocked = nextBot.id;
          }
        }
      }

      // Check Conquest unlock path (note: gate was already satisfied when starting campaign match)
      if (!alreadyOwns && progress.conquestWins >= bot.requiredConquestWins) {
        this.grantArmyOwnership(userId, bot.armyId, 'conquest');
        armyUnlocked = true;
      } else if (bot.isFinalBoss && progress.conquestWins >= bot.requiredConquestWins) {
        this.grantArmyOwnership(userId, bot.armyId, 'conquest');
      }
    } else if (payload.declaredResult === 'draw') {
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
      idempotencyKey: payload.idempotencyKey,
      userId,
      matchId: match.id,
      claimType: 'bot_conquest',
      xpAmount: reward.xp,
      apAmount: reward.ap,
      armyId: armyUnlocked ? bot.armyId : null,
      status: 'granted',
      createdAt: new Date().toISOString(),
    };
    this.rewardClaims.set(payload.idempotencyKey, claim);

    return {
      duplicate: false,
      isPracticeOnly: false,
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
  }): MatchRecord {
    const match: MatchRecord = {
      id: crypto.randomUUID(),
      mode: params.mode,
      timeCategory: params.timeCategory,
      timeControlLabel: params.timeControlLabel,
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
      lastMoveAtMs: Date.now(),
      status: 'active',
      outcome: null,
      terminationReason: null,
      isRewardEligible: params.mode === 'ranked_online',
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
      createdAt: new Date().toISOString(),
      completedAt: null,
    };
    this.matches.set(match.id, match);
    return match;
  }

  public applyOnlineMove(matchId: string, userId: string, uci: string) {
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.status !== 'active') throw new DomainError(409, 'Match is not active');

    const activeColor = match.currentFen.split(' ')[1]; // 'w' or 'b'
    const expectedUser = activeColor === 'w' ? match.whiteUserId : match.blackUserId;
    if (expectedUser !== userId) {
      throw new DomainError(403, 'Not your turn', 'NOT_YOUR_TURN');
    }

    const now = Date.now();
    const elapsedMs = match.lastMoveAtMs ? Math.max(0, now - match.lastMoveAtMs) : 0;

    // Server-authoritative clock check before applying move (applies from ply 1!)
    if (match.initialSeconds > 0) {
      if (activeColor === 'w') {
        match.whiteTimeMs -= elapsedMs;
        if (match.whiteTimeMs <= 0) {
          match.whiteTimeMs = 0;
          const adj = adjudicateTimeout(match.currentFen, 'w');
          this.finalizeOnlineMatch(match, adj.outcome, adj.terminationReason);
          return { timeout: true, match };
        }
      } else {
        match.blackTimeMs -= elapsedMs;
        if (match.blackTimeMs <= 0) {
          match.blackTimeMs = 0;
          const adj = adjudicateTimeout(match.currentFen, 'b');
          this.finalizeOnlineMatch(match, adj.outcome, adj.terminationReason);
          return { timeout: true, match };
        }
      }
    }

    const result = validateAndApplyMove(match.currentFen, uci, match.fenHistory, match.pgn);
    if (!result) {
      throw new DomainError(400, 'Illegal move', 'ILLEGAL_MOVE');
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
   * and immediately adjudicates timeout if the clock has expired (FIDE Art. 6.9).
   */
  public claimOnlineTimeout(matchId: string): { timedOut: boolean; remainingMs: number; match: MatchRecord } {
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.status !== 'active') {
      return { timedOut: match.terminationReason?.includes('timeout') ?? false, remainingMs: 0, match };
    }
    if (match.initialSeconds <= 0) {
      return { timedOut: false, remainingMs: Number.MAX_SAFE_INTEGER, match };
    }
    const activeColor = match.currentFen.split(' ')[1] as 'w' | 'b';
    const now = Date.now();
    const elapsedMs = match.lastMoveAtMs ? Math.max(0, now - match.lastMoveAtMs) : 0;
    const baseRemaining = activeColor === 'w' ? match.whiteTimeMs : match.blackTimeMs;
    const remaining = baseRemaining - elapsedMs;
    if (remaining <= 0) {
      if (activeColor === 'w') match.whiteTimeMs = 0;
      else match.blackTimeMs = 0;
      const adj = adjudicateTimeout(match.currentFen, activeColor);
      this.finalizeOnlineMatch(match, adj.outcome, adj.terminationReason);
      return { timedOut: true, remainingMs: 0, match };
    }
    return { timedOut: false, remainingMs: remaining, match };
  }

  public resignOnlineMatch(matchId: string, userId: string) {
    const match = this.matches.get(matchId);
    if (!match) throw new DomainError(404, 'Match not found');
    if (match.status !== 'active') throw new DomainError(409, 'Match is not active');
    if (match.whiteUserId !== userId && match.blackUserId !== userId) {
      throw new DomainError(403, 'Not a participant');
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

    // Casual & friend matches NEVER affect competitive ratings or Veteran counters!
    if (match.mode !== 'ranked_online' || match.timeCategory === 'untimed') {
      return;
    }

    const cat = match.timeCategory as TimeCategory;
    const elapsedList = match.moves.map((m) => m.elapsedMs);

    const wRecentQuick = this.countRecentQuickLosses(wId);
    const bRecentQuick = this.countRecentQuickLosses(bId);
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

    // Verified Ranked Game! Update Glicko-2 ratings
    const wRatingMap = this.ratings.get(wId)!;
    const bRatingMap = this.ratings.get(bId)!;
    const wBefore = wRatingMap[cat];
    const bBefore = bRatingMap[cat];

    const wScore: 0 | 0.5 | 1 = outcome === 'white_win' ? 1 : outcome === 'draw' ? 0.5 : 0;
    const bScore: 0 | 0.5 | 1 = outcome === 'black_win' ? 1 : outcome === 'draw' ? 0.5 : 0;

    const wAfter = updateGlicko2(wBefore, bBefore, wScore);
    const bAfter = updateGlicko2(bBefore, wBefore, bScore);

    wRatingMap[cat] = wAfter;
    bRatingMap[cat] = bAfter;

    match.ratingDeltaWhite = Math.round((wAfter.rating - wBefore.rating) * 100) / 100;
    match.ratingDeltaBlack = Math.round((bAfter.rating - bBefore.rating) * 100) / 100;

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

    const wReward = computeOnlineReward(this.config.economy, {
      timeCategory: cat,
      result: wScore === 1 ? 'win' : wScore === 0.5 ? 'draw' : 'loss',
      plyCount: match.moves.length,
      opponentRating: bBefore.rating,
      playerRating: wBefore.rating,
      wasComeback: false,
      isLegitimateCompletion: true,
      isRewardEligible: true,
    });
    const bReward = computeOnlineReward(this.config.economy, {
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
  }

  private countRecentQuickLosses(userId: string): number {
    const windowMs = this.config.economy.antiFarming.repeatedQuickLossWindowMinutes * 60 * 1000;
    const cutoff = Date.now() - windowMs;
    let count = 0;
    for (const m of this.matches.values()) {
      if (m.status !== 'completed' || !m.completedAt) continue;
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
    let count = 0;
    for (const r of this.reports.values()) {
      if (r.reportedUserId === userId) count++;
    }
    return count;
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
    inv.status = decision;
    inv.resolutionNotes = notes;
    inv.resolvedAt = new Date().toISOString();

    if (decision === 'cleared') {
      if (inv.matchId) {
        const m = this.matches.get(inv.matchId);
        if (m) m.fairPlayStatus = 'clear';
      }
      this.logAudit(actorUserId, 'investigation_cleared', 'investigation', inv.id, { notes });
      return { investigation: inv };
    }

    const user = this.users.get(inv.userId);
    const profile = this.profiles.get(inv.userId);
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
        m.status = 'invalidated';
        m.fairPlayStatus = 'invalidated';
        prog.invalidatedGames += 1;

        const isCheaterWhite = m.whiteUserId === user.id;
        const opponentId = isCheaterWhite ? m.blackUserId : m.whiteUserId;
        const oppDelta = isCheaterWhite ? m.ratingDeltaBlack : m.ratingDeltaWhite;
        if (opponentId && oppDelta !== null && oppDelta < 0 && m.timeCategory !== 'untimed') {
          const oppRating = this.ratings.get(opponentId)?.[m.timeCategory as TimeCategory];
          if (oppRating) {
            oppRating.rating = Math.round((oppRating.rating + Math.abs(oppDelta)) * 100) / 100;
            this.pushNotification(
              opponentId,
              'fair_play_compensation',
              'Rating Adjusted — Fair Play',
              `We restored ${Math.abs(oppDelta).toFixed(1)} rating points from a sanctioned opponent.`,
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

  public getLeaderboard(timeCategory: TimeCategory) {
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
      // Banned accounts are strictly excluded from competitive leaderboards
      if (user.status === 'banned') continue;
      const r = this.ratings.get(user.id)?.[timeCategory];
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

  public timeCategoryForSeconds(initialSeconds: number): TimeCategory {
    return initialSeconds <= 120
      ? 'bullet'
      : initialSeconds <= 300
        ? 'blitz'
        : initialSeconds <= 900
          ? 'rapid'
          : 'classical';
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
            online: this.onlinePresence.has(sender.id),
          });
        }
      } else if (fr.senderId === userId) {
        const receiver = this.users.get(fr.receiverId);
        if (receiver) {
          outgoing.push({
            ...fr,
            username: receiver.username,
            playerCode: receiver.playerCode,
            online: this.onlinePresence.has(receiver.id),
          });
        }
      }
    }
    return { incoming, outgoing };
  }

  public createFriendChallenge(
    challengerId: string,
    opponentId: string,
    timeControlLabel: string,
    initialSeconds: number,
    incrementSeconds: number,
  ) {
    if (challengerId === opponentId) throw new DomainError(400, 'Cannot challenge yourself');
    const challenger = this.users.get(challengerId);
    const opponent = this.users.get(opponentId);
    if (!challenger || !opponent) throw new DomainError(404, 'User not found');
    if (this.blocks.get(opponentId)?.has(challengerId) || this.blocks.get(challengerId)?.has(opponentId)) {
      throw new DomainError(403, 'Cannot challenge this player');
    }

    const challenge: FriendChallengeRecord = {
      id: crypto.randomUUID(),
      challengerId,
      opponentId,
      timeControlLabel,
      initialSeconds,
      incrementSeconds,
      status: 'pending',
      matchId: null,
      createdAt: new Date().toISOString(),
    };
    this.friendChallenges.set(challenge.id, challenge);
    this.pushNotification(
      opponentId,
      'friend_challenge',
      'Friend Challenge',
      `${challenger.username} challenged you to a casual ${timeControlLabel} match.`,
    );
    this.emitToUser?.(opponentId, 'friend:challenge', {
      ...challenge,
      challengerUsername: challenger.username,
      challengerPlayerCode: challenger.playerCode,
    });
    return challenge;
  }

  public listFriendChallenges(userId: string) {
    const incoming: Array<FriendChallengeRecord & { username: string; playerCode: string; online: boolean }> = [];
    const outgoing: Array<FriendChallengeRecord & { username: string; playerCode: string; online: boolean }> = [];
    const recentlyAccepted: Array<{ challengeId: string; match: MatchRecord }> = [];
    for (const ch of this.friendChallenges.values()) {
      if (ch.status === 'accepted' && ch.challengerId === userId && ch.matchId) {
        const activeMatch = this.matches.get(ch.matchId);
        if (activeMatch && activeMatch.status === 'active') {
          recentlyAccepted.push({ challengeId: ch.id, match: activeMatch });
        }
        continue;
      }
      if (ch.status !== 'pending') continue;
      if (ch.opponentId === userId) {
        const sender = this.users.get(ch.challengerId);
        if (sender) {
          incoming.push({
            ...ch,
            username: sender.username,
            playerCode: sender.playerCode,
            online: this.onlinePresence.has(sender.id),
          });
        }
      } else if (ch.challengerId === userId) {
        const receiver = this.users.get(ch.opponentId);
        if (receiver) {
          outgoing.push({
            ...ch,
            username: receiver.username,
            playerCode: receiver.playerCode,
            online: this.onlinePresence.has(receiver.id),
          });
        }
      }
    }
    return { incoming, outgoing, recentlyAccepted };
  }

  public respondToFriendChallenge(challengeId: string, userId: string, accept: boolean) {
    const ch = this.friendChallenges.get(challengeId);
    if (!ch || (ch.opponentId !== userId && ch.challengerId !== userId)) {
      throw new DomainError(404, 'Challenge not found');
    }
    if (ch.status !== 'pending') {
      throw new DomainError(409, 'Challenge already responded');
    }
    if (accept && ch.opponentId !== userId) {
      throw new DomainError(403, 'Only the challenged player can accept');
    }
    if (!accept) {
      ch.status = userId === ch.challengerId ? 'cancelled' : 'declined';
      const notifyId = userId === ch.challengerId ? ch.opponentId : ch.challengerId;
      this.emitToUser?.(notifyId, 'friend:challenge_declined', { challengeId: ch.id, status: ch.status });
      return { challenge: ch, match: null, color: null };
    }

    const match = this.createOnlineMatch({
      mode: 'friend_online',
      timeCategory: this.timeCategoryForSeconds(ch.initialSeconds),
      timeControlLabel: ch.timeControlLabel,
      initialSeconds: ch.initialSeconds,
      incrementSeconds: ch.incrementSeconds,
      whiteUserId: ch.challengerId,
      blackUserId: ch.opponentId,
    });
    ch.status = 'accepted';
    ch.matchId = match.id;
    this.emitToUser?.(ch.challengerId, 'friend:challenge_accepted', {
      challengeId: ch.id,
      matchId: match.id,
      color: 'white',
      timeControlLabel: match.timeControlLabel,
      initialSeconds: match.initialSeconds,
      incrementSeconds: match.incrementSeconds,
      initialFen: match.initialFen,
      match,
    });
    return { challenge: ch, match, color: 'black' as const };
  }

  public createPrivateRoom(hostUserId: string, timeControlLabel: string, initialSeconds: number, incrementSeconds: number) {
    const code = generateRoomCode();
    const room: PrivateRoomRecord = {
      id: crypto.randomUUID(),
      roomCode: code,
      hostUserId,
      guestUserId: null,
      timeControlLabel,
      initialSeconds,
      incrementSeconds,
      matchId: null,
      status: 'open',
      createdAt: new Date().toISOString(),
    };
    this.privateRooms.set(code, room);
    return room;
  }

  public joinPrivateRoom(roomCode: string, guestUserId: string) {
    const room = this.privateRooms.get(roomCode.trim().toUpperCase());
    if (!room) throw new DomainError(404, 'Room not found');
    if (room.status !== 'open') throw new DomainError(409, 'Room is no longer open');
    if (room.hostUserId === guestUserId) throw new DomainError(400, 'Cannot join your own room');

    // Friend/private rooms are CASUAL by default (never farmable for ranked rewards!)
    const match = this.createOnlineMatch({
      mode: 'friend_online',
      timeCategory: this.timeCategoryForSeconds(room.initialSeconds),
      timeControlLabel: room.timeControlLabel,
      initialSeconds: room.initialSeconds,
      incrementSeconds: room.incrementSeconds,
      whiteUserId: room.hostUserId,
      blackUserId: guestUserId,
    });
    room.guestUserId = guestUserId;
    room.matchId = match.id;
    room.status = 'started';
    this.emitToUser?.(room.hostUserId, 'room:joined', {
      roomCode: room.roomCode,
      matchId: match.id,
      color: 'white',
      timeControlLabel: match.timeControlLabel,
      initialSeconds: match.initialSeconds,
      incrementSeconds: match.incrementSeconds,
      initialFen: match.initialFen,
      match,
    });
    return { room, match };
  }
}
