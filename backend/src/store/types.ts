import type { TimeCategory, OnlineRewardTier } from '../config/index.js';
import type { Glicko2Rating } from '../modules/ratings/glicko2.js';

export type UserRole = 'player' | 'moderator' | 'admin';
export type UserStatus = 'active' | 'restricted' | 'suspended' | 'banned' | 'deleted';
export type MatchMode =
  | 'bot_campaign'
  | 'bot_practice'
  | 'ranked_online'
  | 'casual_online'
  | 'friend_online'
  | 'pass_and_play';

export interface UserRecord {
  id: string;
  playerCode: string;
  username: string;
  email: string | null;
  passwordHash: string | null;
  isGuest: boolean;
  role: UserRole;
  status: UserStatus;
  tokenVersion?: number;
  emailVerified?: boolean;
  passwordChangedAt?: string | null;
  createdAt: string;
}

export interface PasswordResetTokenRecord {
  id: string;
  userId: string;
  tokenHash: string;
  expiresAt: string;
  usedAt: string | null;
  createdAt: string;
}

export interface ProfileRecord {
  userId: string;
  displayName: string;
  totalXp: number;
  playerLevel: number;
  apBalance: number;
  puzzleRating: number;
  highestDefeatedBotElo: number;
  equippedArmyId: string;
  onlineVisualMode: 'classic' | 'fantasy';
  favoriteArmyIds: Set<string>;
  countryCode?: string;
  favoriteOpening?: string;
  preferredTheme?: string;
  bio?: string;
  avatarVersion?: number;
  privacySettings?: {
    showCountry: boolean;
    showRecentGames: boolean;
    allowChallenges: boolean;
    showOnlineStatus?: boolean;
    allowFriendRequests?: boolean;
    friendsListVisibility?: 'everyone' | 'friends' | 'nobody';
    gameChatScope?: 'everyone' | 'friends' | 'nobody';
  };
  preferences?: Record<string, unknown>;
  aiPracticeRatings?: UserRatingsMap;
}

export interface OnlineProgressionRecord {
  totalRecordedGames: number;
  verifiedRankedGames: number;
  verifiedRankedWins: number;
  draws: number;
  losses: number;
  abortedGames: number;
  invalidatedGames: number;
  pendingVerificationGames: number;
}

export interface BotProgressRecord {
  botId: string;
  unlocked: boolean;
  defeatedOnce: boolean;
  conquestWins: number;
  rewardEligibleWinsPostOwnership: number;
  drawCount: number;
  lossCount: number;
  practiceGames: number;
  bestPerformance: string | null;
}

export interface ArmyOwnershipRecord {
  armyId: string;
  unlockPath: 'conquest' | 'currency' | 'veteran';
  acquiredAt: string;
  revoked: boolean;
  revokedReason: string | null;
}

export type VerificationLevel =
  | 'server_authoritative'
  | 'client_replay_unverified'
  | 'offline_practice'
  | 'custom_position_practice'
  | 'human_online_authoritative'
  | 'standard';

export interface BotMoveIdempotencyRecord {
  userId: string;
  matchId: string;
  idempotencyKey: string;
  requestFingerprint: string;
  expectedPly: number | null;
  playerUci: string;
  responseJson: Record<string, unknown>;
  createdAt: string;
}

export interface MatchMoveRecord {
  ply: number;
  san: string;
  uci: string;
  fenAfter: string;
  elapsedMs: number;
  serverTimestamp: string;
}

export interface MatchRecord {
  id: string;
  mode: MatchMode;
  timeCategory: TimeCategory | 'untimed';
  timeControlLabel: string;
  initialSeconds: number;
  incrementSeconds: number;
  whiteUserId: string | null;
  blackUserId: string | null;
  botId: string | null;
  playerColor: 'white' | 'black' | null;
  initialFen: string;
  currentFen: string;
  pgn: string;
  whiteTimeMs: number;
  blackTimeMs: number;
  lastMoveAtMs: number | null;
  startedAtMs?: number | null;
  readinessDeadlineMs?: number | null;
  readyWhite?: boolean;
  readyBlack?: boolean;
  revision?: number;
  disconnectedWhiteAtMs?: number | null;
  disconnectedBlackAtMs?: number | null;
  disconnectGraceSeconds?: number;
  abortedByUserId?: string | null;
  status: 'waiting' | 'waiting_for_players' | 'active' | 'completed' | 'aborted' | 'invalidated';
  outcome: 'white_win' | 'black_win' | 'draw' | 'aborted' | null;
  terminationReason: string | null;
  isRewardEligible: boolean;
  isCustomPosition?: boolean;
  verificationLevel?: VerificationLevel;
  fairPlayStatus: 'clear' | 'pending_verification' | 'flagged' | 'invalidated';
  drawOfferedBy: string | null;
  moves: MatchMoveRecord[];
  fenHistory: string[];
  ratingDeltaWhite: number | null;
  ratingDeltaBlack: number | null;
  whiteRatingBefore?: number | null;
  whiteRatingAfter?: number | null;
  blackRatingBefore?: number | null;
  blackRatingAfter?: number | null;
  ratingScope?: 'human_competitive' | 'ai_competitive' | 'unrated';
  ratingSystem?: 'overall_v1' | 'category_v2';
  /** When the category rating was actually applied, not when the game ended. */
  ratingSettledAt?: string;
  origin?: 'matchmaking' | 'friend_challenge' | 'private_room';
  opponentFixedRating?: boolean;
  /** Server-captured effective tier at ranked human match creation. */
  onlineRewardTierSnapshot?: OnlineRewardTier;
  xpAwardedWhite: number;
  xpAwardedBlack: number;
  apAwardedWhite: number;
  apAwardedBlack: number;
  matchClassification?:
    | 'HUMAN_VS_HUMAN_RANKED'
    | 'HUMAN_VS_HUMAN_CASUAL'
    | 'HUMAN_VS_AI_FALLBACK'
    | 'HUMAN_VS_AI_PRACTICE'
    | 'CAMPAIGN'
    | 'PASS_AND_PLAY';
  aiIdentityId?: string | null;
  openingName?: string | null;
  ecoCode?: string | null;
  pgnHash?: string | null;
  durationSeconds?: number | null;
  whiteCountryCode?: string | null;
  blackCountryCode?: string | null;
  createdAt: string;
  completedAt: string | null;
}

export interface XpTransactionRecord {
  id: string;
  userId: string;
  amount: number;
  reason: string;
  matchId: string | null;
  createdAt: string;
}

export interface ApTransactionRecord {
  id: string;
  userId: string;
  amount: number;
  balanceAfter: number;
  reason: string;
  matchId: string | null;
  createdAt: string;
}

export interface RewardClaimRecord {
  id: string;
  idempotencyKey: string;
  requestFingerprint?: string;
  userId: string;
  matchId: string | null;
  claimType: string;
  xpAmount: number;
  apAmount: number;
  armyId: string | null;
  status: 'granted' | 'held' | 'denied' | 'reversed';
  createdAt: string;
}

export interface FriendRequestRecord {
  id: string;
  senderId: string;
  receiverId: string;
  status: 'pending' | 'accepted' | 'rejected' | 'cancelled';
  createdAt: string;
  respondedAt?: string | null;
}

export interface FriendChallengeRecord {
  id: string;
  challengerId: string;
  opponentId: string;
  timeControlLabel: string;
  initialSeconds: number;
  incrementSeconds: number;
  mode?: 'ranked' | 'casual';
  /** Present only for a recent completed match with the same two participants. */
  rematchOfMatchId?: string;
  status: 'pending' | 'accepted' | 'declined' | 'cancelled' | 'expired';
  matchId: string | null;
  createdAt: string;
  expiresAt?: string;
  respondedAt?: string | null;
}

export interface PrivateRoomRecord {
  id: string;
  roomCode: string;
  hostUserId: string;
  guestUserId: string | null;
  timeControlLabel: string;
  initialSeconds: number;
  incrementSeconds: number;
  mode?: 'ranked' | 'casual';
  matchId: string | null;
  status: 'open' | 'started' | 'closed' | 'expired';
  createdAt: string;
}

export interface ReportRecord {
  id: string;
  reporterId: string;
  reportedUserId: string;
  matchId: string | null;
  category: 'engine_assistance' | 'collusion' | 'sandbagging' | 'abuse' | 'harassment' | 'spam' | 'inappropriate_username' | 'inappropriate_avatar' | 'rating_farming' | 'technical_match_problem' | 'other';
  details: string;
  status: 'open' | 'reviewed' | 'dismissed' | 'escalated' | 'under_review' | 'action_required' | 'resolved' | 'rejected' | 'appealed';
  createdAt: string;
}

export interface InvestigationRecord {
  id: string;
  userId: string;
  matchId: string | null;
  triggerReason: string;
  signals: string[];
  riskScore: number;
  status: 'open' | 'screening' | 'deep_review' | 'cleared' | 'sanctioned';
  resolutionNotes: string | null;
  createdAt: string;
  resolvedAt: string | null;
}

export interface SanctionRecord {
  id: string;
  userId: string;
  investigationId: string | null;
  sanctionType: 'warning' | 'reward_hold' | 'temporary_ban' | 'permanent_ban';
  reason: string;
  xpRevoked: number;
  apRevoked: number;
  armiesRevoked: string[];
  active: boolean;
  createdAt: string;
}

export interface AppealRecord {
  id: string;
  userId: string;
  sanctionId: string;
  statement: string;
  status: 'submitted' | 'under_review' | 'approved' | 'denied';
  reviewerNotes: string | null;
  createdAt: string;
}

export interface TournamentRecord {
  id: string;
  name: string;
  format: 'arena' | 'swiss' | 'knockout';
  visibility: 'public' | 'private' | 'seasonal';
  timeCategory: TimeCategory;
  timeControlLabel: string;
  maxPlayers: number;
  status: 'upcoming' | 'active' | 'completed' | 'cancelled';
  participants: Array<{ userId: string; score: number; wins: number; draws: number; losses: number }>;
  createdAt: string;
}

export interface NotificationRecord {
  id: string;
  userId: string;
  type: string;
  title: string;
  body: string;
  read: boolean;
  createdAt: string;
}

export interface AuditLogRecord {
  id: string;
  actorUserId: string | null;
  action: string;
  entityType: string;
  entityId: string;
  details: Record<string, unknown>;
  createdAt: string;
}

export interface UserRatingsMap {
  // Categories are canonical. The former overall value is retained only as an immutable archive.
  overall?: Glicko2Rating;
  bullet: Glicko2Rating;
  blitz: Glicko2Rating;
  rapid: Glicko2Rating;
  classical: Glicko2Rating;
}
