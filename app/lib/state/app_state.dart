import '../domain/models/local_bot_draft.dart';
import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../core/animation/ascendra_animations.dart';
import '../core/audio/sound_haptics_service.dart';
import '../core/config/app_config.dart';
import '../core/theme/design_tokens.dart';
import '../data/local/app_database.dart';
import '../data/local/owner_avatar_version_cache.dart';
import '../data/network/api_client.dart';
import '../domain/cosmetics/cosmetics_models.dart';
import '../domain/models/bot_model.dart';
import '../domain/progression/progression_engine.dart';
import '../domain/relics/relic_system.dart';
import '../domain/services/asset_resolver.dart';
import '../domain/services/ai_result_outbox.dart';
import '../domain/voice/voice_preferences.dart';

const _uuid = Uuid();

const _competitiveRatingCategories = ['bullet', 'blitz', 'rapid', 'classical'];

Map<String, int> _readCompetitiveStats(dynamic raw) => {
  if (raw is Map)
    for (final key in ['games', 'wins', 'losses', 'draws'])
      if (raw[key] is num) key: (raw[key] as num).toInt(),
};

Map<String, Map<String, int>> readStatsByCategory(dynamic raw) => {
  if (raw is Map)
    for (final category in _competitiveRatingCategories)
      if (raw[category] is Map) category: _readCompetitiveStats(raw[category]),
};

Map<String, Map<String, int>> readStatsBySide(dynamic raw) => {
  if (raw is Map)
    for (final side in ['white', 'black'])
      if (raw[side] is Map) side: _readCompetitiveStats(raw[side]),
};

Map<String, int> _parseHighestRatings(dynamic raw) => {
  if (raw is Map)
    for (final category in _competitiveRatingCategories)
      if (raw[category] is num) category: (raw[category] as num).round(),
};

DateTime? parseServerJoinDate(dynamic raw) =>
    raw is String ? DateTime.tryParse(raw)?.toUtc() : null;

class AppBootstrapData {
  final AppRegistryConfig config;
  final PieceAssetResolver resolver;
  final LocalDriftDatabase database;
  final LocalPreferences prefs;
  final bool darkMode;
  final AscendraThemeId appThemeId;
  final bool onboarded;
  final bool autoRotate;
  final bool soundEnabled;
  final int aiDepthCap;
  final String backendUrl;

  const AppBootstrapData({
    required this.config,
    required this.resolver,
    required this.database,
    required this.prefs,
    required this.darkMode,
    this.appThemeId = AscendraThemeId.obsidianEmerald,
    required this.onboarded,
    required this.autoRotate,
    required this.soundEnabled,
    required this.aiDepthCap,
    required this.backendUrl,
  });
}

final bootstrapProvider = Provider<AppBootstrapData>((ref) {
  throw UnimplementedError('bootstrapProvider must be overridden in main()');
});

int _readLegacyUnverifiedGames(dynamic value) =>
    value is num && value.isFinite && value >= 0 ? value.toInt() : 0;

class AppState {
  final bool darkMode;
  final AscendraThemeId appThemeId;
  final bool highContrast;
  final bool reducedMotion;
  final double animationSpeed;
  final bool showCoordinates;
  final bool showLegalHighlights;
  final AudioSettings audioSettings;
  final EquippedCosmetics cosmetics;
  final bool onboarded;
  final bool sessionActive;
  final bool isGuest;
  final String username;
  final String displayName;
  final String firstName;
  final String lastName;
  final String bio;
  final String location;
  final String favoriteOpening;
  final String email;
  final String playerCode;
  final String countryCode;
  final Map<String, dynamic> privacySettings;
  final Map<String, dynamic> appPreferences;
  final String backendUrl;
  final bool backendOnline;
  final String backendStatusLabel;
  final bool autoRotatePassAndPlay;
  final bool soundEnabled;
  final int aiDepthCap;

  final int totalXp;
  final int apBalance;
  final int puzzleRating;
  final int puzzleStreak;
  final int puzzleBestStreak;
  final String equippedArmyId;
  final String onlineVisualMode; // 'classic' | 'fantasy'
  final Set<String> favoriteArmyIds;
  final Map<String, ArmyOwnershipRecord> ownedArmies;
  /// Server-backed owner cosmetic rights, separate from ranked-win achievements.
  final Set<String> ownerRelicIds;
  final Map<String, BotProgressState> botProgress;
  final Set<String> claimedMatchIds;
  final SavedPlayerCounters counters;
  final Map<String, double> ratings;
  /// The historical Overall entry is retained only for older server versions.
  double? get overallRating => ratings['overall'];
  bool get hasCategoryRatings => ratings.keys.any(_competitiveRatingCategories.contains);
  double? get displayedCompetitiveRating => hasCategoryRatings ? ratings['rapid'] : overallRating;
  String? get displayedRatingCategory => hasCategoryRatings ? 'Rapid' : null;
  double? ratingForTimeCategory(TimeCategory category) =>
      hasCategoryRatings ? ratings[category.name] : overallRating;
  final Map<String, int> competitiveStats;
  final Map<String, Map<String, int>> competitiveStatsByCategory;
  final Map<String, int> onlineStats;
  final int legacyUnverifiedGames;
  final Map<String, Map<String, int>> onlineStatsByCategory;
  final Map<String, Map<String, int>> onlineStatsBySide;
  final Map<String, int> highestRatings;
  final List<StoredMatchSummary> matchHistory;
  final List<String> titles;
  final List<String> notifications;
  final Set<String> solvedPuzzleIds;
  final Set<String> hintedPuzzleIds;
  final Set<String> failedPuzzleIds;
  final DateTime? accountCreatedAt;
  final String lastOnlineMode; // 'ranked' | 'casual'
  final String lastOnlineTimeControlLabel;
  final String lastPassAndPlayTimeControlLabel;
  final int? lastBotPickerPage;
  final int? pendingCampaignJumpFromOrder; // 1..27
  final int? pendingCampaignJumpToOrder; // 2..28 (28 = all 27 completed)
  final bool campaignCompletedCelebrated;
  final bool cosmeticsUserCustomized;
  final int brilliantMovesCount;
  final int greatMovesCount;
  final VoicePreferences voicePreferences;

  const AppState({
    required this.darkMode,
    this.appThemeId = AscendraThemeId.obsidianEmerald,
    this.highContrast = false,
    this.reducedMotion = false,
    this.animationSpeed = 1.0,
    this.showCoordinates = true,
    this.showLegalHighlights = true,
    this.audioSettings = const AudioSettings(),
    this.cosmetics = const EquippedCosmetics(),
    required this.onboarded,
    required this.sessionActive,
    required this.isGuest,
    required this.username,
    this.displayName = '',
    this.firstName = '',
    this.lastName = '',
    this.bio = '',
    this.location = '',
    this.favoriteOpening = '',
    this.email = '',
    required this.playerCode,
    this.countryCode = 'UN',
    this.privacySettings = const {
      'showCountry': true,
      'showRecentGames': true,
      'allowChallenges': true,
      'showOnlineStatus': true,
      'allowFriendRequests': true,
      'friendsListVisibility': 'everyone',
      'gameChatScope': 'everyone',
    },
    this.appPreferences = const {
      'interactionMode': 'both',
      'enablePremoves': true,
      'autoQueen': false,
      'showPlayerRatings': true,
      'showRelicBadges': true,
      'reviewAutoStart': true,
      'reviewShowEvalBar': true,
      'reviewShowBestArrow': true,
      'reviewShowThreatArrows': true,
      'reviewShowEngineLines': true,
      'reviewShowMoveFeedback': true,
      'notifyFriendRequests': true,
      'notifyFriendAccepted': true,
      'notifyChallenges': true,
      'notifyChallengeAccepted': true,
      'notifyGameOver': true,
      'notifyReviewComplete': true,
      'notifyKingdomRewards': true,
      'notifyAppUpdates': true,
    },
    required this.backendUrl,
    required this.backendOnline,
    required this.backendStatusLabel,
    required this.autoRotatePassAndPlay,
    required this.soundEnabled,
    required this.aiDepthCap,
    required this.totalXp,
    required this.apBalance,
    required this.puzzleRating,
    required this.puzzleStreak,
    required this.puzzleBestStreak,
    required this.equippedArmyId,
    required this.onlineVisualMode,
    required this.favoriteArmyIds,
    required this.ownedArmies,
    this.ownerRelicIds = const {},
    required this.botProgress,
    required this.claimedMatchIds,
    required this.counters,
    required this.ratings,
    this.competitiveStats = const {},
    this.competitiveStatsByCategory = const {},
    this.onlineStats = const {},
    this.legacyUnverifiedGames = 0,
    this.onlineStatsByCategory = const {},
    this.onlineStatsBySide = const {},
    this.highestRatings = const {},
    required this.matchHistory,
    required this.titles,
    required this.notifications,
    required this.solvedPuzzleIds,
    this.hintedPuzzleIds = const {},
    this.failedPuzzleIds = const {},
    required this.accountCreatedAt,
    this.lastOnlineMode = 'ranked',
    this.lastOnlineTimeControlLabel = '5+0',
    this.lastPassAndPlayTimeControlLabel = 'Untimed',
    this.lastBotPickerPage,
    this.pendingCampaignJumpFromOrder,
    this.pendingCampaignJumpToOrder,
    this.campaignCompletedCelebrated = false,
    this.cosmeticsUserCustomized = false,
    this.brilliantMovesCount = 0,
    this.greatMovesCount = 0,
    this.voicePreferences = const VoicePreferences(),
  });

  bool get hasPendingCampaignJump =>
      pendingCampaignJumpFromOrder != null && pendingCampaignJumpToOrder != null;

  /// Returns 0-based index of the current reachable undefeated King (0..26),
  /// or `bots.length` (27) when all 27 campaign Kings have been defeated.
  int currentCampaignIndex(List<BotEntry> bots) {
    for (int i = 0; i < bots.length; i++) {
      final p = botProgress[bots[i].id];
      final unlocked = p?.unlocked ?? (i == 0);
      final defeated = bots[i].isFinalBoss
          ? (p?.conquestWins ?? 0) >= bots[i].requiredConquestWins
          : p?.defeatedOnce ?? false;
      if (unlocked && !defeated) return i;
    }
    final allDefeated = bots.isNotEmpty &&
        bots.every((b) => b.isFinalBoss
            ? (botProgress[b.id]?.conquestWins ?? 0) >= b.requiredConquestWins
            : botProgress[b.id]?.defeatedOnce ?? false);
    return allDefeated ? bots.length : 0;
  }

  int currentCampaignChapter(List<BotEntry> bots) {
    final idx = currentCampaignIndex(bots);
    return (idx ~/ 9).clamp(0, 2);
  }

  int clearedCampaignCount(List<BotEntry> bots) =>
      bots.where((b) => b.isFinalBoss
          ? (botProgress[b.id]?.conquestWins ?? 0) >= b.requiredConquestWins
          : botProgress[b.id]?.defeatedOnce ?? false).length;

  int get playerLevel => ProgressionEngine.calculatePlayerLevel(totalXp);

  int get xpForCurrentLevel => ProgressionEngine.xpForLevel(playerLevel);
  int get xpForNextLevel => ProgressionEngine.xpForLevel(playerLevel + 1);
  double get levelProgress {
    final span = xpForNextLevel - xpForCurrentLevel;
    if (span <= 0) return 0;
    return ((totalXp - xpForCurrentLevel) / span).clamp(0.0, 1.0);
  }

  AscendraAnimationPolicy get animationPolicy => AscendraAnimationPolicy(
        reducedMotion: reducedMotion,
        speedMultiplier: animationSpeed,
      );

  RelicProgress relicProgress(List<RelicTier> tiers) =>
      RelicSystem.evaluate(counters.verifiedRankedWins, tiers: tiers);

  int get highestDefeatedBotElo {
    int maxElo = 0;
    for (final p in botProgress.values) {
      if (p.defeatedOnce) {
        final match = RegExp(r'(\d+)$').firstMatch(p.botId);
        final elo = match != null ? int.tryParse(match.group(1)!) ?? 0 : 0;
        if (elo > maxElo) maxElo = elo;
      }
    }
    return maxElo;
  }

  AppState copyWith({
    bool? darkMode,
    AscendraThemeId? appThemeId,
    bool? highContrast,
    bool? reducedMotion,
    double? animationSpeed,
    bool? showCoordinates,
    bool? showLegalHighlights,
    AudioSettings? audioSettings,
    EquippedCosmetics? cosmetics,
    bool? onboarded,
    bool? sessionActive,
    bool? isGuest,
    String? username,
    String? displayName,
    String? firstName,
    String? lastName,
    String? bio,
    String? location,
    String? favoriteOpening,
    String? email,
    String? playerCode,
    String? countryCode,
    Map<String, dynamic>? privacySettings,
    Map<String, dynamic>? appPreferences,
    String? backendUrl,
    bool? backendOnline,
    String? backendStatusLabel,
    bool? autoRotatePassAndPlay,
    bool? soundEnabled,
    int? aiDepthCap,
    int? totalXp,
    int? apBalance,
    int? puzzleRating,
    int? puzzleStreak,
    int? puzzleBestStreak,
    String? equippedArmyId,
    String? onlineVisualMode,
    Set<String>? favoriteArmyIds,
    Map<String, ArmyOwnershipRecord>? ownedArmies,
    Set<String>? ownerRelicIds,
    Map<String, BotProgressState>? botProgress,
    Set<String>? claimedMatchIds,
    SavedPlayerCounters? counters,
    Map<String, double>? ratings,
    Map<String, int>? competitiveStats,
    Map<String, Map<String, int>>? competitiveStatsByCategory,
    Map<String, int>? onlineStats,
    int? legacyUnverifiedGames,
    Map<String, Map<String, int>>? onlineStatsByCategory,
    Map<String, Map<String, int>>? onlineStatsBySide,
    Map<String, int>? highestRatings,
    List<StoredMatchSummary>? matchHistory,
    List<String>? titles,
    List<String>? notifications,
    Set<String>? solvedPuzzleIds,
    Set<String>? hintedPuzzleIds,
    Set<String>? failedPuzzleIds,
    DateTime? accountCreatedAt,
    String? lastOnlineMode,
    String? lastOnlineTimeControlLabel,
    String? lastPassAndPlayTimeControlLabel,
    int? lastBotPickerPage,
    int? pendingCampaignJumpFromOrder,
    int? pendingCampaignJumpToOrder,
    bool clearPendingCampaignJump = false,
    bool? campaignCompletedCelebrated,
    bool? cosmeticsUserCustomized,
    int? brilliantMovesCount,
    int? greatMovesCount,
    VoicePreferences? voicePreferences,
  }) {
    return AppState(
      darkMode: darkMode ?? this.darkMode,
      appThemeId: appThemeId ?? this.appThemeId,
      highContrast: highContrast ?? this.highContrast,
      reducedMotion: reducedMotion ?? this.reducedMotion,
      animationSpeed: animationSpeed ?? this.animationSpeed,
      showCoordinates: showCoordinates ?? this.showCoordinates,
      showLegalHighlights: showLegalHighlights ?? this.showLegalHighlights,
      audioSettings: audioSettings ?? this.audioSettings,
      cosmetics: cosmetics ?? this.cosmetics,
      onboarded: onboarded ?? this.onboarded,
      sessionActive: sessionActive ?? this.sessionActive,
      isGuest: isGuest ?? this.isGuest,
      username: username ?? this.username,
      displayName: displayName ?? this.displayName,
      firstName: firstName ?? this.firstName,
      lastName: lastName ?? this.lastName,
      bio: bio ?? this.bio,
      location: location ?? this.location,
      favoriteOpening: favoriteOpening ?? this.favoriteOpening,
      email: email ?? this.email,
      playerCode: playerCode ?? this.playerCode,
      countryCode: countryCode ?? this.countryCode,
      privacySettings: privacySettings ?? this.privacySettings,
      appPreferences: appPreferences ?? this.appPreferences,
      backendUrl: backendUrl ?? this.backendUrl,
      backendOnline: backendOnline ?? this.backendOnline,
      backendStatusLabel: backendStatusLabel ?? this.backendStatusLabel,
      autoRotatePassAndPlay: autoRotatePassAndPlay ?? this.autoRotatePassAndPlay,
      soundEnabled: soundEnabled ?? this.soundEnabled,
      aiDepthCap: aiDepthCap ?? this.aiDepthCap,
      totalXp: totalXp ?? this.totalXp,
      apBalance: apBalance ?? this.apBalance,
      puzzleRating: puzzleRating ?? this.puzzleRating,
      puzzleStreak: puzzleStreak ?? this.puzzleStreak,
      puzzleBestStreak: puzzleBestStreak ?? this.puzzleBestStreak,
      equippedArmyId: equippedArmyId ?? this.equippedArmyId,
      onlineVisualMode: onlineVisualMode ?? this.onlineVisualMode,
      favoriteArmyIds: favoriteArmyIds ?? this.favoriteArmyIds,
      ownedArmies: ownedArmies ?? this.ownedArmies,
      ownerRelicIds: ownerRelicIds ?? this.ownerRelicIds,
      botProgress: botProgress ?? this.botProgress,
      claimedMatchIds: claimedMatchIds ?? this.claimedMatchIds,
      counters: counters ?? this.counters,
      ratings: ratings ?? this.ratings,
      competitiveStats: competitiveStats ?? this.competitiveStats,
      competitiveStatsByCategory: competitiveStatsByCategory ?? this.competitiveStatsByCategory,
      onlineStats: onlineStats ?? this.onlineStats,
      legacyUnverifiedGames: legacyUnverifiedGames ?? this.legacyUnverifiedGames,
      onlineStatsByCategory: onlineStatsByCategory ?? this.onlineStatsByCategory,
      onlineStatsBySide: onlineStatsBySide ?? this.onlineStatsBySide,
      highestRatings: highestRatings ?? this.highestRatings,
      matchHistory: matchHistory ?? this.matchHistory,
      titles: titles ?? this.titles,
      notifications: notifications ?? this.notifications,
      solvedPuzzleIds: solvedPuzzleIds ?? this.solvedPuzzleIds,
      hintedPuzzleIds: hintedPuzzleIds ?? this.hintedPuzzleIds,
      failedPuzzleIds: failedPuzzleIds ?? this.failedPuzzleIds,
      accountCreatedAt: accountCreatedAt ?? this.accountCreatedAt,
      lastOnlineMode: lastOnlineMode ?? this.lastOnlineMode,
      lastOnlineTimeControlLabel: lastOnlineTimeControlLabel ?? this.lastOnlineTimeControlLabel,
      lastPassAndPlayTimeControlLabel:
          lastPassAndPlayTimeControlLabel ?? this.lastPassAndPlayTimeControlLabel,
      lastBotPickerPage: lastBotPickerPage ?? this.lastBotPickerPage,
      pendingCampaignJumpFromOrder: clearPendingCampaignJump
          ? null
          : (pendingCampaignJumpFromOrder ?? this.pendingCampaignJumpFromOrder),
      pendingCampaignJumpToOrder: clearPendingCampaignJump
          ? null
          : (pendingCampaignJumpToOrder ?? this.pendingCampaignJumpToOrder),
      campaignCompletedCelebrated:
          campaignCompletedCelebrated ?? this.campaignCompletedCelebrated,
      cosmeticsUserCustomized: cosmeticsUserCustomized ?? this.cosmeticsUserCustomized,
      brilliantMovesCount: brilliantMovesCount ?? this.brilliantMovesCount,
      greatMovesCount: greatMovesCount ?? this.greatMovesCount,
      voicePreferences: voicePreferences ?? this.voicePreferences,
    );
  }
}

class AppStateNotifier extends Notifier<AppState> {
  late final AppBootstrapData _boot;
  late final AscendraApiClient apiClient;
  late final AppState _initialState;
  String _ownerKey = 'guest';
  int _profileRequest = 0;
  int _botRequest = 0;
  final Map<String, Map<String,dynamic>> _pendingPreferences = {};
  Future<void> _preferenceTail = Future.value();
  String get localOwnerKey => _ownerKey;

  Future<LocalBotDraft?> loadLocalBotDraft() async {
    final owner = _ownerKey;
    final data = await _boot.database.getJson('local-bot-draft:$owner');
    return _ownerKey == owner ? LocalBotDraft.fromJson(data) : null;
  }

  Future<void> saveLocalBotDraft(String owner, LocalBotDraft draft) async {
    if (_ownerKey != owner) throw StateError('Account changed');
    await _boot.database.putJson('local-bot-draft:$owner', draft.toJson());
  }

  Future<void> clearLocalBotDraft(String owner, {String? matchId}) async {
    if (_ownerKey != owner) return;
    final key = 'local-bot-draft:$owner';
    final current = await _boot.database.getJson(key);
    if (_ownerKey != owner || (matchId != null && current?['id'] != matchId)) return;
    // Empty object is an invalid draft and acts as a tombstone.
    await _boot.database.putJson(key, const {});
  }

  Future<Map<String, int>> loadLocalBotStars() async {
    final owner = _ownerKey;
    try {
      final data = await _boot.database.getJson('local_bot_stars_v1:$owner');
      if (owner != _ownerKey || data == null) return {};
      return {for (final e in data.entries) if (e.value is int && e.value >= 1 && e.value <= 3) e.key: e.value as int};
    } catch (_) { return {}; }
  }
  Future<void> saveLocalBotStars(String owner, String botId, int stars) async {
    if (owner != _ownerKey || stars < 1 || stars > 3) return;
    try {
      final key = 'local_bot_stars_v1:$owner';
      final data = await _boot.database.getJson(key) ?? <String, dynamic>{};
      if (owner != _ownerKey) return;
      final previous = data[botId];
      if (previous is int && previous >= stars) return;
      data[botId] = stars;
      await _boot.database.putJson(key, data);
    } catch (_) {}
  }
  Future<({String owner, int revision})?>? _initialLocalHydration;
  /// Resolves after local preferences are restored, independently of network ping.
  Future<({String owner, int revision})?> get initialLocalHydration =>
      _initialLocalHydration ?? Future.value(null);

  /// Recheck after awaiting any automatic update work; a session switch or
  /// toggling notifications off must invalidate the earlier decision.
  bool permitsAutomaticUpdate(({String owner, int revision}) scope) =>
      ref.mounted && _ownerKey == scope.owner &&
      apiClient.authRevision == scope.revision &&
      state.appPreferences['notifyAppUpdates'] != false;
  late final OwnerAvatarVersionCache _avatarVersions;
  // Preserve the confirmed version per account across offline relaunches.
  // A confirmed removal records zero rather than reusing an older photo.
  void notifyAvatarChanged() {
    if (!ref.mounted || apiClient.authenticatedUserId == null ||
        _ownerKey != 'user:${apiClient.authenticatedUserId}') {
      return;
    }
    ++_profileRequest;
    unawaited(_avatarVersions.rememberConfirmedVersion(_ownerKey, apiClient.cachedAvatarVersion));
    state = state.copyWith();
  }

  late final AiResultOutbox _aiOutbox;
  final Map<String, ({int brilliant, int great})> _reviewCounts = {};
  String get _stateKey => 'player_state_v2:$_ownerKey';

  Future<void> _switchOwner(String owner, {int? expectedAuthRevision}) async {
    if (owner == _ownerKey) return;
    if (expectedAuthRevision != null && apiClient.authRevision != expectedAuthRevision) return;
    await _persistState();
    if (!ref.mounted ||
        (expectedAuthRevision != null && apiClient.authRevision != expectedAuthRevision)) {
      return;
    }
    _ownerKey = owner;
    _reviewCounts.clear();
    state = _initialState.copyWith(
      appThemeId: state.appThemeId,
      darkMode: state.darkMode,
      onboarded: state.onboarded,
    );
    await _hydrateFromLocalDb();
  }


  @override
  AppState build() {
    _boot = ref.read(bootstrapProvider);
    apiClient = AscendraApiClient(baseUrl: _boot.backendUrl);
    _avatarVersions = OwnerAvatarVersionCache(_boot.database, apiClient);
    _aiOutbox = AiResultOutbox(_boot.database);
    apiClient.onRealtimeConnected = () {
      if (ref.mounted) unawaited(refreshServerProfile());
    };

    final initialBotProgress = <String, BotProgressState>{};
    for (int i = 0; i < _boot.config.bots.length; i++) {
      final b = _boot.config.bots[i];
      // Campaign starts strictly at Mochi (index 0, 100 ELO)
      initialBotProgress[b.id] = BotProgressState(botId: b.id, unlocked: i == 0);
    }

    _initialLocalHydration = Future.microtask(() async {
      await apiClient.loadToken();
      if (!ref.mounted) return null;
      final userId = apiClient.authenticatedUserId;
      if (userId != null) _ownerKey = 'user:$userId';
      final owner = _ownerKey;
      final revision = apiClient.authRevision;
      final restored = await _hydrateFromLocalDb();
      if (!restored || !ref.mounted || owner != _ownerKey ||
          revision != apiClient.authRevision) {
        return null;
      }
      return (owner: owner, revision: revision);
    });
    unawaited(initialLocalHydration.then((_) async {
      if (ref.mounted) await pingBackend();
    }));

    return _initialState = AppState(
      darkMode: _boot.darkMode,
      appThemeId: _boot.appThemeId,
      onboarded: _boot.onboarded,
      sessionActive: false,
      isGuest: true,
      username: 'Challenger',
      playerCode: 'ASC-LOCAL',
      backendUrl: _boot.backendUrl,
      backendOnline: false,
      backendStatusLabel: 'Checking connection…',
      autoRotatePassAndPlay: _boot.autoRotate,
      soundEnabled: _boot.soundEnabled,
      aiDepthCap: _boot.aiDepthCap,
      totalXp: 0,
      apBalance: 0,
      puzzleRating: 1200,
      puzzleStreak: 0,
      puzzleBestStreak: 0,
      equippedArmyId: 'standard',
      onlineVisualMode: 'classic',
      favoriteArmyIds: const {},
      ownedArmies: const {},
      botProgress: initialBotProgress,
      claimedMatchIds: const {},
      counters: const SavedPlayerCounters(),
      ratings: const {},
      matchHistory: const [],
      titles: const [],
      notifications: const [
        'Welcome to Chess Ascendra! Begin the Rise of Kings against Mochi (100 ELO).',
        'Standard Classic pieces are equipped by default. Starlight is free in Cosmetics Studio, and 27 Kingdoms await in the campaign!',
      ],
      solvedPuzzleIds: const {},
      accountCreatedAt: null,
    );
  }

  Future<bool> _hydrateFromLocalDb() async {
    try {
      final owner = _ownerKey;
      final matches = await _boot.database.loadMatches(ownerKey: owner);
      final saved = await _boot.database.getJson('player_state_v2:$owner');
      if (!ref.mounted || _ownerKey != owner) return false;
      await _avatarVersions.restoreForCurrentOwner(owner);
      if (!ref.mounted || _ownerKey != owner) return false;
      if (saved != null) {
        if (saved['pendingPreferences'] is Map) _pendingPreferences[owner] = Map<String,dynamic>.from(saved['pendingPreferences'] as Map);
        _reviewCounts.clear();
        final reviewRaw = saved['reviewCounts'];
        if (reviewRaw is Map) {
          for (final entry in reviewRaw.entries) {
            final counts = entry.value;
            if (counts is Map) {
              _reviewCounts[entry.key.toString()] = (
                brilliant: (counts['brilliant'] as num?)?.toInt() ?? 0,
                great: (counts['great'] as num?)?.toInt() ?? 0,
              );
            }
          }
        }
        final bpRaw = saved['botProgress'] as Map<String, dynamic>? ?? {};
        final bp = Map<String, BotProgressState>.from(state.botProgress);
        for (final entry in bpRaw.entries) {
          bp[entry.key] = BotProgressState.fromJson(entry.value as Map<String, dynamic>);
        }
        final ownedRaw = saved['ownedArmies'] as Map<String, dynamic>? ?? {};
        final owned = ownedRaw.map(
          (k, v) => MapEntry(k, ArmyOwnershipRecord.fromJson(v as Map<String, dynamic>)),
        );
        final savedEquipped = saved['equippedArmyId'] as String?;
        final savedCosmeticsRaw = saved['cosmetics'] as Map<String, dynamic>?;
        final cosmeticsSchemaVer = saved['cosmeticsSchemaVersion'] as int? ?? 1;
        final userCustomized = saved['cosmeticsUserCustomized'] as bool? ?? false;
        EquippedCosmetics hydratedCosmetics = savedCosmeticsRaw != null
            ? EquippedCosmetics.fromJson(savedCosmeticsRaw)
            : (savedEquipped != null
                ? EquippedCosmetics(
                    avatarArmyId: savedEquipped,
                    equippedPieceSetId: savedEquipped,
                    soundPackId: savedEquipped,
                  )
                : EquippedCosmetics.classic);
        // Careful one-time migration: old automatic Starlight starter defaults migrate to
        // Standard Classic; explicit user customizations and owned armies are preserved!
        if (cosmeticsSchemaVer < 2 && !userCustomized && hydratedCosmetics.isLegacyAutoStarlightDefault) {
          hydratedCosmetics = EquippedCosmetics.classic.copyWith(
            equippedRelicId: hydratedCosmetics.equippedRelicId,
            equippedTitle: hydratedCosmetics.equippedTitle,
          );
        }
        final hydratedAudio = saved['audioSettings'] != null
            ? AudioSettings.fromJson(saved['audioSettings'] as Map<String, dynamic>)
            : AudioSettings(activeSoundPackId: hydratedCosmetics.soundPackId);
        state = state.copyWith(
          appThemeId: saved['appThemeId'] != null
              ? AscendraThemeIdMeta.fromKey(saved['appThemeId'].toString())
              : state.appThemeId,
          sessionActive: saved['sessionActive'] as bool? ?? false,
          isGuest: saved['isGuest'] as bool? ?? true,
          username: saved['username'] as String? ?? state.username,
          displayName: saved['displayName'] as String? ?? state.displayName,
          firstName: saved['firstName'] as String? ?? state.firstName,
          lastName: saved['lastName'] as String? ?? state.lastName,
          bio: saved['bio'] as String? ?? state.bio,
          location: saved['location'] as String? ?? state.location,
          favoriteOpening: saved['favoriteOpening'] as String? ?? state.favoriteOpening,
          email: saved['email'] as String? ?? state.email,
          playerCode: saved['playerCode'] as String? ?? state.playerCode,
          countryCode: saved['countryCode'] as String? ?? 'UN',
          privacySettings: saved['privacySettings'] is Map
              ? Map<String, dynamic>.from(saved['privacySettings'] as Map)
              : state.privacySettings,
          appPreferences: saved['appPreferences'] is Map
              ? {...state.appPreferences, ...Map<String, dynamic>.from(saved['appPreferences'] as Map)}
              : state.appPreferences,
          ratings: {
            if (saved['overallRating'] is num)
              'overall': (saved['overallRating'] as num).toDouble(),
            if (saved['categoryRatings'] is Map)
              for (final category in _competitiveRatingCategories)
                if ((saved['categoryRatings'] as Map)[category] is num)
                  category: ((saved['categoryRatings'] as Map)[category] as num).toDouble(),
          },
          competitiveStats: _readCompetitiveStats(saved['competitiveStats']),
          competitiveStatsByCategory: readStatsByCategory(saved['competitiveStatsByCategory']),
          onlineStats: _readCompetitiveStats(saved['onlineStats']),
          legacyUnverifiedGames: _readLegacyUnverifiedGames(saved['legacyUnverifiedGames']),
          onlineStatsByCategory: readStatsByCategory(saved['onlineStatsByCategory']),
          onlineStatsBySide: readStatsBySide(saved['onlineStatsBySide']),
          highestRatings: _parseHighestRatings(saved['highestRatings']),
          accountCreatedAt: parseServerJoinDate(saved['accountCreatedAt']),
          totalXp: saved['totalXp'] as int? ?? 0,
          apBalance: saved['apBalance'] as int? ?? 0,
          puzzleRating: saved['puzzleRating'] as int? ?? 1200,
          puzzleStreak: saved['puzzleStreak'] as int? ?? 0,
          puzzleBestStreak: saved['puzzleBestStreak'] as int? ?? 0,
          equippedArmyId: hydratedCosmetics.equippedPieceSetId,
          onlineVisualMode: saved['onlineVisualMode'] as String? ?? 'classic',
          favoriteArmyIds: ((saved['favoriteArmyIds'] as List<dynamic>?) ?? [])
              .map((e) => e.toString())
              .toSet(),
          ownedArmies: owned,
          ownerRelicIds: owner.startsWith('user:') && saved['ownerRelicIds'] is List
              ? (saved['ownerRelicIds'] as List).whereType<String>().toSet() : const {},
          botProgress: bp,
          claimedMatchIds: ((saved['claimedMatchIds'] as List<dynamic>?) ?? [])
              .map((e) => e.toString())
              .toSet(),
          hintedPuzzleIds: ((saved['hintedPuzzleIds'] as List<dynamic>?) ?? [])
              .map((e) => e.toString()).toSet(),
          failedPuzzleIds: ((saved['failedPuzzleIds'] as List<dynamic>?) ?? [])
              .map((e) => e.toString()).toSet(),
          solvedPuzzleIds: ((saved['solvedPuzzleIds'] as List<dynamic>?) ?? [])
              .map((e) => e.toString())
              .toSet(),
          counters: saved['counters'] != null
              ? SavedPlayerCounters.fromJson(saved['counters'] as Map<String, dynamic>)
              : state.counters,
          highContrast: saved['highContrast'] as bool? ?? false,
          reducedMotion: saved['reducedMotion'] as bool? ?? false,
          animationSpeed: (saved['animationSpeed'] as num?)?.toDouble() ?? 1.0,
          showCoordinates: saved['showCoordinates'] as bool? ?? true,
          showLegalHighlights: saved['showLegalHighlights'] as bool? ?? true,
          audioSettings: hydratedAudio.copyWith(activeSoundPackId: hydratedCosmetics.soundPackId),
          cosmetics: hydratedCosmetics,
          cosmeticsUserCustomized: userCustomized,
          brilliantMovesCount: saved['brilliantMovesCount'] as int? ?? 0,
          greatMovesCount: saved['greatMovesCount'] as int? ?? 0,
          voicePreferences: saved['voicePreferences'] != null
              ? VoicePreferences.fromJson(saved['voicePreferences'] as Map<String, dynamic>)
              : const VoicePreferences(),
          matchHistory: matches,
          lastOnlineMode: saved['lastOnlineMode'] as String? ?? 'ranked',
          lastOnlineTimeControlLabel: '5+0',
          lastPassAndPlayTimeControlLabel:
              saved['lastPassAndPlayTimeControlLabel'] as String? ?? 'Untimed',
          lastBotPickerPage: saved['lastBotPickerPage'] as int?,
          campaignCompletedCelebrated: saved['campaignCompletedCelebrated'] as bool? ?? false,
        );
      } else if (matches.isNotEmpty) {
        state = state.copyWith(matchHistory: matches);
      }
      return true;
    } catch (_) {
      // Safe fallback in unit test environments without SQLite native binary
      return false;
    }
  }

  Future<void> _persistState() async {
    try {
      await _boot.database.putJson(_stateKey, {
        'reviewCounts': _reviewCounts.map((id, c) => MapEntry(id, {'brilliant': c.brilliant, 'great': c.great})),
        'appThemeId': state.appThemeId.key,
        'sessionActive': state.sessionActive,
        'isGuest': state.isGuest,
        'username': state.username,
        'displayName': state.displayName,
        'firstName': state.firstName,
        'lastName': state.lastName,
        'bio': state.bio,
        'location': state.location,
        'favoriteOpening': state.favoriteOpening,
        'email': state.email,
        'playerCode': state.playerCode,
        'countryCode': state.countryCode,
        'privacySettings': state.privacySettings,
        'appPreferences': state.appPreferences,
        'pendingPreferences': _pendingPreferences[_ownerKey] ?? {},
        'overallRating': state.overallRating,
        'categoryRatings': {
          for (final category in _competitiveRatingCategories)
            if (state.ratings[category] != null) category: state.ratings[category],
        },
        'competitiveStats': state.competitiveStats,
        'competitiveStatsByCategory': state.competitiveStatsByCategory,
        'onlineStats': state.onlineStats,
        'legacyUnverifiedGames': state.legacyUnverifiedGames,
        'onlineStatsByCategory': state.onlineStatsByCategory,
        'onlineStatsBySide': state.onlineStatsBySide,
        'highestRatings': state.highestRatings,
        'accountCreatedAt': state.accountCreatedAt?.toIso8601String(),
        'totalXp': state.totalXp,
        'apBalance': state.apBalance,
        'puzzleRating': state.puzzleRating,
        'puzzleStreak': state.puzzleStreak,
        'puzzleBestStreak': state.puzzleBestStreak,
        'equippedArmyId': state.equippedArmyId,
        'onlineVisualMode': state.onlineVisualMode,
        'favoriteArmyIds': state.favoriteArmyIds.toList(),
        'ownedArmies': state.ownedArmies.map((k, v) => MapEntry(k, v.toJson())),
        'ownerRelicIds': state.ownerRelicIds.toList(),
        'botProgress': state.botProgress.map((k, v) => MapEntry(k, v.toJson())),
        'claimedMatchIds': state.claimedMatchIds.toList(),
        'solvedPuzzleIds': state.solvedPuzzleIds.toList(),
        'hintedPuzzleIds': state.hintedPuzzleIds.toList(),
        'failedPuzzleIds': state.failedPuzzleIds.toList(),
        'counters': state.counters.toJson(),
        'highContrast': state.highContrast,
        'reducedMotion': state.reducedMotion,
        'animationSpeed': state.animationSpeed,
        'showCoordinates': state.showCoordinates,
        'showLegalHighlights': state.showLegalHighlights,
        'audioSettings': state.audioSettings.toJson(),
        'cosmetics': state.cosmetics.toJson(),
        'cosmeticsSchemaVersion': 2,
        'cosmeticsUserCustomized': state.cosmeticsUserCustomized,
        'brilliantMovesCount': state.brilliantMovesCount,
        'greatMovesCount': state.greatMovesCount,
        'voicePreferences': state.voicePreferences.toJson(),
        'lastOnlineMode': state.lastOnlineMode,
        // Time selection is transient; the actual match retains its time control.
        'lastPassAndPlayTimeControlLabel': state.lastPassAndPlayTimeControlLabel,
        'lastBotPickerPage': state.lastBotPickerPage,
        'campaignCompletedCelebrated': state.campaignCompletedCelebrated,
      });
    } catch (_) {}
  }

  Future<void> setDarkMode(bool value) async {
    await setAppThemeId(value ? AscendraThemeId.obsidianEmerald : AscendraThemeId.ivoryLight);
    await _boot.prefs.setDarkMode(value);
  }

  Future<void> setAppThemeId(AscendraThemeId themeId, {bool syncServer = true}) async {
    final isDark = !themeId.isLight;
    state = state.copyWith(appThemeId: themeId, darkMode: isDark);
    await _boot.prefs.setAppThemeId(themeId.key);
    await _persistState();
    if (syncServer) await updateAppPreferences({'appTheme': themeId.key});
  }

  void setHighContrast(bool value) {
    state = state.copyWith(highContrast: value);
    unawaited(updateAppPreferences({'highContrast': value}));
  }

  void setReducedMotion(bool value) {
    state = state.copyWith(reducedMotion: value);
    unawaited(updateAppPreferences({'reducedMotion': value}));
  }

  void setAnimationSpeed(double value) {
    final speed = value.clamp(0.5, 2.0).toDouble();
    state = state.copyWith(animationSpeed: speed);
    unawaited(updateAppPreferences({'animationSpeed': speed}));
  }

  void setShowCoordinates(bool value) {
    state = state.copyWith(showCoordinates: value);
    unawaited(updateAppPreferences({'showCoordinates': value}));
  }

  void setShowLegalHighlights(bool value) {
    state = state.copyWith(showLegalHighlights: value);
    unawaited(updateAppPreferences({'showLegalHighlights': value}));
  }

  void updateAudioSettings(AudioSettings next) {
    final eff = (next.masterVolume * next.sfxVolume).clamp(0.0, 1.0);
    if (!next.gameplaySoundsEnabled || eff <= 0.01) {
      SoundHapticsService.stopAll();
    }
    state = state.copyWith(audioSettings: next, soundEnabled: next.gameplaySoundsEnabled);
    _persistState();
  }

  /// True for base appearances (`standard` and free starter `starlight`) or unlocked campaign armies.
  /// Never adds `starlight` to `ownedArmies` so collection remains strictly `0/27` for new players.
  bool isBaseOrOwnedPieceSet(String armyId) =>
      armyId == 'standard' || armyId == 'starlight' || state.ownedArmies.containsKey(armyId);

  /// Equips cosmetics ONLY if eligible (base starter or owned; never forces auto-equip on unlock).
  String? updateCosmetics(EquippedCosmetics next) {
    if (!isBaseOrOwnedPieceSet(next.avatarArmyId)) {
      return 'Unlock ${next.avatarArmyId} first to use its piece avatar.';
    }
    if (next.equippedBoardThemeId != 'standard' &&
        !state.ownedArmies.containsKey(next.equippedBoardThemeId)) {
      return 'Unlock that army first to equip its board theme.';
    }
    if (!isBaseOrOwnedPieceSet(next.equippedPieceSetId)) {
      return 'Unlock that army first to equip its piece set.';
    }
    if (!isBaseOrOwnedPieceSet(next.opponentPieceSetId)) {
      return 'Unlock that army first to equip it for opponent pieces.';
    }
    if (!isBaseOrOwnedPieceSet(next.soundPackId)) {
      return 'Unlock that army first to equip its sound pack.';
    }
    if (next.profileBackgroundId != 'standard' &&
        !state.ownedArmies.containsKey(next.profileBackgroundId)) {
      return 'Unlock that army first to equip its profile background.';
    }
    final tier = RelicSystem.tierById(next.equippedRelicId, tiers: _boot.config.relicTiers);
    if (state.counters.verifiedRankedWins < tier.requiredVerifiedWins && !state.ownerRelicIds.contains(tier.id)) {
      return '${tier.name} requires ${tier.requiredVerifiedWins} verified Ranked Online wins.';
    }
    state = state.copyWith(
      cosmetics: next,
      cosmeticsUserCustomized: true,
      equippedArmyId: next.equippedPieceSetId,
      audioSettings: state.audioSettings.copyWith(activeSoundPackId: next.soundPackId),
    );
    _persistState();
    return null;
  }

  void resetCosmeticsToClassic() {
    state = state.copyWith(
      cosmetics: EquippedCosmetics.classic.copyWith(
        equippedRelicId: state.cosmetics.equippedRelicId,
        equippedTitle: state.cosmetics.equippedTitle,
      ),
      cosmeticsUserCustomized: true,
      equippedArmyId: 'standard',
      audioSettings: state.audioSettings.copyWith(activeSoundPackId: 'standard'),
    );
    _persistState();
  }

  void updateVoicePreferences(VoicePreferences next) {
    state = state.copyWith(voicePreferences: next);
    _persistState();
  }

  void recordReviewStats({required String matchId, required int brilliant, required int great}) {
    // Client temp ID remains the stable key even after a server ID replaces it.
    for (final match in state.matchHistory) {
      if (match.id == matchId && match.clientMatchId != null) {
        matchId = match.clientMatchId!;
        break;
      }
    }
    final previous = _reviewCounts[matchId];
    _reviewCounts[matchId] = (brilliant: brilliant, great: great);
    state = state.copyWith(
      brilliantMovesCount: state.brilliantMovesCount + brilliant - (previous?.brilliant ?? 0),
      greatMovesCount: state.greatMovesCount + great - (previous?.great ?? 0),
    );
    _persistState();
  }

  void playSound(AscendraSoundEvent event, {String? dedupeKey}) {
    SoundHapticsService.trigger(event, state.audioSettings, dedupeKey: dedupeKey);
  }

  void playArmyClip(String armyId, String cue) {
    SoundHapticsService.playArmyClip(
      resolver: _boot.resolver,
      settings: state.audioSettings,
      armyId: armyId,
      cue: cue,
    );
  }

  void playMoveCue({
    required String matchId,
    required int ply,
    required String armyId,
    required Role movingRoleBeforeMove,
    required bool isCapture,
    required bool isCastle,
    required bool isPromotion,
    required bool isCheck,
    required bool isCheckmate,
  }) {
    SoundHapticsService.playMoveCue(
      resolver: _boot.resolver,
      settings: state.audioSettings,
      matchId: matchId,
      ply: ply,
      armyId: armyId,
      movingRoleBeforeMove: movingRoleBeforeMove,
      isCapture: isCapture,
      isCastle: isCastle,
      isPromotion: isPromotion,
      isCheck: isCheck,
      isCheckmate: isCheckmate,
    );
  }

  Future<void> completeOnboarding() async {
    state = state.copyWith(onboarded: true);
    await _boot.prefs.setOnboarded(true);
  }

  Future<void> setAutoRotatePassAndPlay(bool value) async {
    state = state.copyWith(autoRotatePassAndPlay: value);
    await _boot.prefs.setAutoRotatePassAndPlay(value);
  }

  Future<void> setSoundEnabled(bool value) async {
    state = state.copyWith(soundEnabled: value);
    await _boot.prefs.setSoundEnabled(value);
  }

  Future<void> setAiDepthCap(int cap) async {
    final safe = cap.clamp(1, 3);
    state = state.copyWith(aiDepthCap: safe);
    await _boot.prefs.setAiDepthCap(safe);
  }

  Future<void> setBackendUrl(String url) async {
    final cleaned = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (kReleaseMode && cleaned.isNotEmpty && !cleaned.toLowerCase().startsWith('https://')) {
      state = state.copyWith(
        backendStatusLabel: 'Production requires an HTTPS backend URL (https://...)',
      );
      return;
    }
    final target = cleaned.isEmpty ? AscendraApiClient.defaultProductionUrl : cleaned;
    apiClient.baseUrl = target;
    state = state.copyWith(backendUrl: target);
    await _boot.prefs.setBackendUrl(target);
    await pingBackend();
  }

  Future<bool> pingBackend() async {
    if (!ref.mounted) return false;
    final url = apiClient.baseUrl;
    final revision = apiClient.authRevision;
    bool current() => ref.mounted && apiClient.baseUrl == url &&
        apiClient.authRevision == revision;
    state = state.copyWith(backendStatusLabel: 'Connecting to server...');
    final ok = await apiClient.checkHealth(
      onStatus: (msg) {
        if (current()) state = state.copyWith(backendStatusLabel: msg);
      },
    );
    if (!current()) return false;
    // A successful authenticated request may have confirmed the connection
    // while the health probe was waiting for the server.
    if (!ok && state.backendOnline &&
        state.backendStatusLabel == 'Authenticated (authoritative server)') {
      return true;
    }
    state = state.copyWith(
      backendOnline: ok,
      backendStatusLabel: ok
          ? 'Connected to authoritative server'
          : 'Offline — local provisional mode (server unreachable)',
    );
    if (ok) {
      unawaited(refreshServerProfile());
    }
    return ok;
  }

  Future<void> continueAsLocalGuest({String name = 'Challenger'}) async {
    if (_ownerKey != 'guest' || await apiClient.loadToken() != null) await logout();
    if (!ref.mounted || _ownerKey != 'guest' || await apiClient.loadToken() != null) return;
    state = state.copyWith(
      onboarded: true,
      sessionActive: true,
      isGuest: true,
      username: name.trim().isEmpty ? 'Challenger' : name.trim(),
      displayName: '', email: '', firstName: '', lastName: '', bio: '', location: '',
    );
    _persistState();
  }

  Future<String?> registerWithBackend(String username, String email, String password, {String? countryCode, Map<String, dynamic>? placement}) async {
    try {
      final legal = await apiClient.getJson('/legal/documents');
      final docs = (legal['documents'] as List? ?? []).whereType<Map>().where((d) => ['terms_of_service','privacy_policy'].contains(d['docType'])).toList();
      if (docs.length != 2 || docs.any((d) => d['contentHash']?.toString().length != 64)) return 'Could not verify current terms. Please retry.';
      final res = await apiClient.register(
        username: username.trim(),
        email: email.trim(),
        password: password,
        countryCode: countryCode,
        placement: placement,
        legalAcceptances: [for (final doc in docs) {'docType': doc['docType'], 'version': doc['version'], 'contentHash': doc['contentHash'], 'clientPlatform': 'android'}],
      );
      await _applyServerUser(res['user'] as Map<String, dynamic>);
      unawaited(flushPendingAiResults());
      return null;
    } on TimeoutException {
      return 'Server is waking up (free tier takes ~30–50s). Please tap again in a moment.';
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Unable to reach backend at ${state.backendUrl}. You can play offline as Guest.';
    }
  }

  Future<String?> loginWithBackend(String email, String password) async {
    try {
      final res = await apiClient.login(email: email.trim(), password: password);
      await _applyServerUser(res['user'] as Map<String, dynamic>);
      unawaited(flushPendingAiResults());
      return null;
    } on TimeoutException {
      return 'Server is waking up (free tier takes ~30–50s). Please tap again in a moment.';
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Unable to reach backend at ${state.backendUrl}. You can play offline as Guest.';
    }
  }

  Map<String, dynamic> exportLocalBackupJson() {
    // Local data backup/export (read-only JSON snapshot before one-time debug->production signing migration)
    return {
      'schema': 'chess_ascendra_local_backup_v1',
      'exportedAt': DateTime.now().toIso8601String(),
      'username': state.username,
      'playerCode': state.playerCode,
      'totalXp': state.totalXp,
      'apBalance': state.apBalance,
      'ownedArmies': state.ownedArmies.map((k, v) => MapEntry(k, v.toJson())),
      'botProgress': state.botProgress.map((k, v) => MapEntry(k, v.toJson())),
      'cosmetics': state.cosmetics.toJson(),
      'titles': state.titles,
      'counters': state.counters.toJson(),
      'matchCount': state.matchHistory.length,
      'pgns': state.matchHistory.map((m) => {'id': m.id, 'pgn': m.pgn, 'result': m.result, 'mode': m.mode}).toList(),
    };
  }

  Future<bool> refreshServerProfile({bool syncAiOutbox = true}) async {
    final generation = ++_profileRequest;
    String? requestToken;
    int? requestRevision;
    try {
      requestToken = await apiClient.loadToken();
      if (!ref.mounted || requestToken == null || requestToken.isEmpty) return false;
      requestRevision = apiClient.authRevision;
      final summary = await apiClient.getJson('/auth/me');
      if (!ref.mounted || generation != _profileRequest || !apiClient.isCurrentAuth(requestToken, requestRevision)) return false;
      await _applyServerUser(summary, profileGeneration: generation);
      if (!ref.mounted || generation != _profileRequest || !apiClient.isCurrentAuth(requestToken, requestRevision)) return false;
      unawaited(_flushPreferences(_ownerKey, requestRevision));
      unawaited(refreshServerBotProgress());
      if (syncAiOutbox) unawaited(flushPendingAiResults());
      return true;
    } on ApiException catch (e) {
      if (generation == _profileRequest && (e.statusCode == 401 || e.statusCode == 403) &&
          requestToken != null && requestRevision != null &&
          ref.mounted && await apiClient.clearTokenIfCurrent(requestToken, requestRevision)) {
        final invalidatedRevision = requestRevision + 1;
        if (!ref.mounted || !apiClient.isCurrentAuth(null, invalidatedRevision)) return false;
        // Preserve expired account's local history in its per-owner store, but expose only guest data.
        await _switchOwner('guest', expectedAuthRevision: invalidatedRevision);
        if (!ref.mounted || !apiClient.isCurrentAuth(null, invalidatedRevision)) return false;
        state = state.copyWith(
          sessionActive: false,
          isGuest: true,
          username: 'Challenger',
          displayName: '',
          email: '',
          firstName: '',
          lastName: '',
          bio: '',
          location: '',
          favoriteOpening: '',
          countryCode: 'UN',
          backendStatusLabel: 'Session expired — please sign in again',
        );
        await _persistState();
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Synchronizes authoritative campaign bot progression & owned armies from the server
  /// without ever discarding higher legitimate unlocked history.
  Future<bool> refreshServerBotProgress() async {
    if (state.isGuest) return false;
    final generation = ++_botRequest;
    final owner = _ownerKey;
    final revision = apiClient.authRevision;
    try {
      final token = await apiClient.loadToken();
      if (token == null || token.isEmpty) return false;
      final res = await apiClient.getJson('/bots');
      if (!ref.mounted || owner != _ownerKey || generation != _botRequest || !apiClient.isCurrentAuth(token, revision)) return false;
      final rawBots = res['bots'];
      if (rawBots is! List) return false;
      final bpMap = Map<String, BotProgressState>.from(state.botProgress);
      final ownedMap = Map<String, ArmyOwnershipRecord>.from(state.ownedArmies);
      for (final item in rawBots) {
        if (item is! Map) continue;
        final botId = item['id']?.toString();
        final armyId = item['armyId']?.toString();
        final progRaw = item['progress'];
        if (botId == null || progRaw is! Map) continue;
        final prev = bpMap[botId] ?? BotProgressState(botId: botId, unlocked: item['order'] == 1);
        bpMap[botId] = prev.copyWith(
          unlocked: progRaw['ownerUnlock'] == true
              ? progRaw['earnedUnlocked'] == true || progRaw['manualUnlock'] == true
              : progRaw['unlocked'] == true,
          ownerUnlocked: progRaw['ownerUnlock'] == true,
          defeatedOnce: progRaw['defeatedOnce'] == true,
          conquestWins: (progRaw['conquestWins'] as num?)?.toInt() ?? prev.conquestWins,
          rewardEligibleWinsPostOwnership:
              (progRaw['rewardEligibleWinsPostOwnership'] as num?)?.toInt() ??
                  prev.rewardEligibleWinsPostOwnership,
          drawCount: (progRaw['drawCount'] as num?)?.toInt() ?? prev.drawCount,
          lossCount: (progRaw['lossCount'] as num?)?.toInt() ?? prev.lossCount,
          practiceGames: (progRaw['practiceGames'] as num?)?.toInt() ?? prev.practiceGames,
        );
        if (armyId != null) {
          final current = ownedMap[armyId];
          final ownerOnly = progRaw['ownerArmyGrant'] == true &&
              progRaw['earnedArmyOwned'] != true && progRaw['manualArmyGrant'] != true;
          if (progRaw['armyOwned'] == true &&
              (current == null || (current.unlockPath == 'owner_entitlement' && !ownerOnly))) {
            ownedMap[armyId] = ArmyOwnershipRecord(
              armyId: armyId,
              unlockPath: ownerOnly ? 'owner_entitlement' :
                  progRaw['manualArmyGrant'] == true && progRaw['earnedArmyOwned'] != true
                      ? 'manual_grant' : 'server_owned',
              acquiredAt: DateTime.now(),
            );
          } else if (progRaw['armyOwned'] == false && current != null) {
            ownedMap.remove(armyId);
          }
        }
      }
      final removed = state.ownedArmies.keys.toSet().difference(ownedMap.keys.toSet());
      String valid(String id) => removed.contains(id) ? 'standard' : id;
      final cosmetics = state.cosmetics.copyWith(
        equippedPieceSetId: valid(state.cosmetics.equippedPieceSetId),
        equippedBoardThemeId: valid(state.cosmetics.equippedBoardThemeId),
        avatarArmyId: valid(state.cosmetics.avatarArmyId),
        profileBackgroundId: valid(state.cosmetics.profileBackgroundId),
        avatarFrameId: removed.any((id) => state.cosmetics.avatarFrameId == 'frame_$id') ? 'frame_standard' : state.cosmetics.avatarFrameId,
        soundPackId: valid(state.cosmetics.soundPackId),
        opponentPieceSetId: valid(state.cosmetics.opponentPieceSetId),
      );
      state = state.copyWith(botProgress: bpMap, ownedArmies: ownedMap,
        equippedArmyId: valid(state.equippedArmyId), cosmetics: cosmetics,
        audioSettings: state.audioSettings.copyWith(activeSoundPackId: cosmetics.soundPackId));
      await _persistState();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> updateCountryCode(String code) async {
    final normalized = code.trim().toUpperCase();
    state = state.copyWith(countryCode: normalized);
    await _persistState();
    try {
      final token = await apiClient.loadToken();
      if (token != null && token.isNotEmpty) {
        await apiClient.putJson('/profiles/me', {'countryCode': normalized});
      }
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Saved locally — will sync when online.';
    }
  }

  Future<({bool valid, bool available, String? error})> checkUsernameAvailability(String raw) async {
    try {
      final res = await apiClient.getJson(
        '/auth/username-availability?username=${Uri.encodeComponent(raw.trim())}',
        timeout: const Duration(seconds: 8),
      );
      return (
        valid: res['valid'] == true,
        available: res['available'] == true,
        error: res['error']?.toString(),
      );
    } catch (_) {
      return (valid: true, available: true, error: null);
    }
  }

  Future<String?> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    try {
      final res = await apiClient.postJson('/auth/change-password', {
        'currentPassword': currentPassword,
        'newPassword': newPassword,
      });
      await apiClient.saveToken(res['token'] as String?);
      await _applyServerUser(res['user'] as Map<String, dynamic>);
      unawaited(flushPendingAiResults());
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not reach server to update password.';
    }
  }

  Future<String> requestPasswordReset(String email) async {
    try {
      final res = await apiClient.postJson('/auth/forgot-password', {'email': email.trim()});
      return res['message']?.toString() ?? 'Request received.';
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not reach server right now.';
    }
  }

  Future<String?> resetPasswordWithToken(String token, String newPassword) async {
    try {
      await apiClient.postJson('/auth/reset-password', {
        'token': token.trim(),
        'newPassword': newPassword,
      });
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not reach server right now.';
    }
  }

  Future<String?> deleteAccount({
    required String password,
    required String confirmText,
    String reason = 'self_service_android',
  }) async {
    try {
      await apiClient.postJson('/account/delete', {
        'password': password,
        'confirmText': confirmText,
        'reason': reason,
      });
      await logout();
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not reach server to delete account.';
    }
  }

  Future<void> logout() async {
    final revision = apiClient.authRevision + 1;
    await apiClient.saveToken(null);
    if (!ref.mounted || !apiClient.isCurrentAuth(null, revision)) return;
    apiClient.disconnectRealtime();
    await _switchOwner('guest', expectedAuthRevision: revision);
    if (!ref.mounted || !apiClient.isCurrentAuth(null, revision)) return;
    state = state.copyWith(
      sessionActive: false,
      isGuest: true,
      username: 'Challenger',
      countryCode: 'UN',
    );
    await _persistState();
  }

  Future<String?> updateProfileFull({
    String? username,
    String? displayName,
    String? firstName,
    String? lastName,
    String? bio,
    String? location,
    String? countryCode,
    String? favoriteOpening,
  }) async {
    final body = <String, dynamic>{};
    if (username != null && username.trim().isNotEmpty) body['username'] = username.trim();
    if (displayName != null && displayName.trim().isNotEmpty) body['displayName'] = displayName.trim();
    if (firstName != null) body['firstName'] = firstName.trim();
    if (lastName != null) body['lastName'] = lastName.trim();
    if (bio != null) body['bio'] = bio.trim();
    if (location != null) body['location'] = location.trim();
    if (countryCode != null && countryCode.trim().length == 2) body['countryCode'] = countryCode.trim().toUpperCase();
    if (favoriteOpening != null) body['favoriteOpening'] = favoriteOpening.trim();
    try {
      final token = await apiClient.loadToken();
      if (token != null && token.isNotEmpty && !state.isGuest) {
        final res = await apiClient.putJson('/profiles/me', body);
        if (res['user'] is Map<String, dynamic>) {
          await _applyServerUser(res['user'] as Map<String, dynamic>);
          return null;
        }
      }
      state = state.copyWith(
        username: username?.trim().isNotEmpty == true ? username!.trim() : state.username,
        displayName: displayName?.trim().isNotEmpty == true ? displayName!.trim() : state.displayName,
        firstName: firstName ?? state.firstName,
        lastName: lastName ?? state.lastName,
        bio: bio ?? state.bio,
        location: location ?? state.location,
        countryCode: countryCode?.trim().length == 2 ? countryCode!.trim().toUpperCase() : state.countryCode,
        favoriteOpening: favoriteOpening ?? state.favoriteOpening,
      );
      await _persistState();
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Could not reach server. Changes were not synced.';
    }
  }

  bool _privacySaving = false;
  Future<String?> updatePrivacySettings(Map<String, dynamic> patch) async {
    if (_privacySaving) return 'A privacy change is already saving. Please retry.';
    _privacySaving = true;
    final owner = _ownerKey;
    try {
      final token = await apiClient.loadToken();
      if (token == null || token.isEmpty || state.isGuest) {
        return 'Sign in and connect to the server to change public privacy settings.';
      }
      final next = {...state.privacySettings, ...patch};
      await apiClient.putJson('/profiles/me', {'privacySettings': patch});
      if (_ownerKey != owner) return 'Account changed before settings were saved.';
      state = state.copyWith(privacySettings: next);
      await _persistState();
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (_) {
      return 'Privacy settings were not saved. Reconnect and retry.';
    } finally {
      _privacySaving = false;
    }
  }

  Future<void> updateAppPreferences(Map<String, dynamic> patch) async {
    final owner = _ownerKey;
    final revision = apiClient.authRevision;
    final next = {...state.appPreferences, ...patch};
    state = state.copyWith(appPreferences: next);
    if (_ownerKey == owner && apiClient.authRevision == revision && !state.isGuest && state.sessionActive) {
      final serverAllowed = <String, dynamic>{};
      for (final key in const [
        'appTheme',
        'highContrast',
        'reducedMotion',
        'animationSpeed',
        'showCoordinates',
        'showLegalHighlights',
        'interactionMode',
        'enablePremoves',
        'autoQueen',
        'showPlayerRatings',
        'showRelicBadges',
        'notifyChallenges',
        'notifyFriendRequests',
        'notifyGameOver',
        'notifyLowTime',
        'gameChatScope',
        'reviewAutoStart',
        'reviewShowEvalBar',
        'reviewShowBestArrow',
      ]) {
        if (patch.containsKey(key)) serverAllowed[key] = patch[key];
      }
      if (serverAllowed.isNotEmpty) {
        (_pendingPreferences[owner] ??= {}).addAll(serverAllowed);
        await _persistState();
        await _flushPreferences(owner, revision);
        return;
      }
    }
    await _persistState();
  }

  Future<void> _flushPreferences(String owner, int revision) {
    final operation = _preferenceTail.then((_) async {
      if (!ref.mounted || owner != _ownerKey || revision != apiClient.authRevision) return;
      final pending = _pendingPreferences[owner];
      if (pending == null || pending.isEmpty) return;
      final sent = Map<String,dynamic>.from(pending);
      try {
        await apiClient.putJson('/profiles/me/preferences', sent);
        if (!ref.mounted || owner != _ownerKey || revision != apiClient.authRevision) return;
        ++_profileRequest;
        for (final entry in sent.entries) {
          if (pending[entry.key] == entry.value) pending.remove(entry.key);
        }
        await _persistState();
      } catch (_) {
        // Retain pending settings for next successful profile refresh.
      }
    });
    _preferenceTail = operation;
    return operation;
  }

  Future<void> _applyServerUser(Map<String, dynamic> user, {int? profileGeneration}) async {
    bool fresh() => profileGeneration == null || profileGeneration == _profileRequest;
    final revision = apiClient.authRevision;
    final token = await apiClient.loadToken();
    final id = user['id']?.toString() ?? apiClient.authenticatedUserId;
    if (id == null) throw StateError('Missing authenticated user ID');
    if (!ref.mounted || !fresh() || token == null || apiClient.authenticatedUserId != id ||
        !apiClient.isCurrentAuth(token, revision)) {
      return;
    }
    await _switchOwner('user:$id', expectedAuthRevision: revision);
    if (!ref.mounted || !fresh() || _ownerKey != 'user:$id' ||
        !apiClient.isCurrentAuth(token, revision)) {
      return;
    }

    final profile = user['profile'] as Map<String, dynamic>;
    final ratingsRaw = user['ratings'] as Map<String, dynamic>;
    final categoryRatings = user['ratingSystem'] == 'category_v2';
    final onlineRaw = user['onlineProgression'] as Map<String, dynamic>;
    final serverPrefs = <String,dynamic>{if (profile['preferences'] is Map) ...Map<String,dynamic>.from(profile['preferences'] as Map), ...?_pendingPreferences[_ownerKey]};
    final avatarVersion = profile['avatarVersion'];
    if (avatarVersion is num && avatarVersion.isFinite && avatarVersion >= 0) {
      unawaited(_avatarVersions.rememberConfirmedVersion(_ownerKey, avatarVersion.toInt()));
    }
    final syncedThemeKey = serverPrefs['appTheme'];
    final syncedTheme = syncedThemeKey is String && AscendraThemeId.values.any((t) => t.key == syncedThemeKey)
        ? AscendraThemeIdMeta.fromKey(syncedThemeKey) : state.appThemeId;
    // The server issues these catalogue IDs only to the immutable configured
    // owner. Do not infer access from role, email, username or client data.
    final entitlement = user['ownerEntitlements'];
    Set<String> ids(String key) => entitlement is Map && entitlement[key] is List
        ? (entitlement[key] as List).whereType<String>().toSet() : <String>{};
    final kingdomIds = ids('kingdomIds');
    final armyIds = ids('armyIds');
    final relicIds = ids('relicIds').intersection(_boot.config.relicTiers.map((t) => t.id).toSet());
    final botProgress = <String, BotProgressState>{
      for (final entry in state.botProgress.entries)
        entry.key: entry.value.copyWith(ownerUnlocked: kingdomIds.contains(entry.key)),
    };
    final expiredOwnerArmies = state.ownedArmies.values
        .where((r) => r.unlockPath == 'owner_entitlement' && !armyIds.contains(r.armyId))
        .map((r) => r.armyId).toSet();
    final ownedArmies = Map<String, ArmyOwnershipRecord>.from(state.ownedArmies)
        ..removeWhere((id, rec) => rec.unlockPath == 'owner_entitlement' && !armyIds.contains(id));
    for (final bot in _boot.config.bots.where((b) => armyIds.contains(b.armyId))) {
      ownedArmies.putIfAbsent(bot.armyId, () => ArmyOwnershipRecord(
          armyId: bot.armyId, unlockPath: 'owner_entitlement', acquiredAt: DateTime.now()));
    }
    final equippedTier = RelicSystem.tierById(state.cosmetics.equippedRelicId, tiers: _boot.config.relicTiers);
    final actualWins = (onlineRaw['verifiedRankedWins'] as num?)?.toInt() ?? 0;
    var cosmetics = state.ownerRelicIds.contains(equippedTier.id) &&
            !relicIds.contains(equippedTier.id) && actualWins < equippedTier.requiredVerifiedWins
        ? state.cosmetics.copyWith(equippedRelicId: RelicSystem.evaluate(actualWins,
            tiers: _boot.config.relicTiers).currentHighest.id)
        : state.cosmetics;
    // If owner configuration changes, avoid leaving formerly granted cosmetics
    // equipped on the old account. Independent server-owned armies are retained.
    final serverOwned = user['ownedArmyIds'] is List
        ? (user['ownedArmyIds'] as List).whereType<String>().toSet() : <String>{};
    for (final id in expiredOwnerArmies.intersection(serverOwned)) {
      ownedArmies[id] = ArmyOwnershipRecord(
        armyId: id, unlockPath: 'server_owned', acquiredAt: DateTime.now());
    }
    expiredOwnerArmies.removeAll(serverOwned);
    String preserve(String id) => expiredOwnerArmies.contains(id) ? 'standard' : id;
    if (expiredOwnerArmies.isNotEmpty) {
      cosmetics = cosmetics.copyWith(
        avatarArmyId: preserve(cosmetics.avatarArmyId),
        profileBackgroundId: preserve(cosmetics.profileBackgroundId),
        equippedBoardThemeId: preserve(cosmetics.equippedBoardThemeId),
        equippedPieceSetId: preserve(cosmetics.equippedPieceSetId),
        opponentPieceSetId: preserve(cosmetics.opponentPieceSetId),
        soundPackId: preserve(cosmetics.soundPackId),
        avatarFrameId: expiredOwnerArmies.any((id) => cosmetics.avatarFrameId == 'frame_$id')
            ? 'frame_standard' : cosmetics.avatarFrameId,
      );
    }
    state = state.copyWith(
      botProgress: botProgress, ownedArmies: ownedArmies, ownerRelicIds: relicIds, cosmetics: cosmetics,
      audioSettings: state.audioSettings.copyWith(activeSoundPackId: cosmetics.soundPackId),
      appThemeId: syncedTheme,
      darkMode: !syncedTheme.isLight,
      highContrast: serverPrefs['highContrast'] is bool ? serverPrefs['highContrast'] as bool : state.highContrast,
      reducedMotion: serverPrefs['reducedMotion'] is bool ? serverPrefs['reducedMotion'] as bool : state.reducedMotion,
      showCoordinates: serverPrefs['showCoordinates'] is bool ? serverPrefs['showCoordinates'] as bool : state.showCoordinates,
      showLegalHighlights: serverPrefs['showLegalHighlights'] is bool ? serverPrefs['showLegalHighlights'] as bool : state.showLegalHighlights,
      animationSpeed: serverPrefs['animationSpeed'] is num
          ? (serverPrefs['animationSpeed'] as num).clamp(0.5, 2.0).toDouble() : state.animationSpeed,
      onboarded: true,
      sessionActive: true,
      backendOnline: true,
      backendStatusLabel: 'Authenticated (authoritative server)',
      isGuest: user['isGuest'] as bool? ?? false,
      username: user['username'] as String,
      displayName: profile['displayName'] as String? ?? user['username'] as String,
      firstName: profile['firstName'] as String? ?? '',
      lastName: profile['lastName'] as String? ?? '',
      bio: profile['bio'] as String? ?? '',
      location: profile['location'] as String? ?? '',
      favoriteOpening: profile['favoriteOpening'] as String? ?? '',
      email: user['email'] as String? ?? state.email,
      playerCode: user['playerCode'] as String,
      countryCode: profile['countryCode'] as String? ?? state.countryCode,
      privacySettings: profile['privacySettings'] is Map
          ? {...state.privacySettings, ...Map<String, dynamic>.from(profile['privacySettings'] as Map)}
          : state.privacySettings,
      appPreferences: {...state.appPreferences, ...serverPrefs,
        'aetherionCompletedPaths': (user['titles'] is List ? (user['titles'] as List).whereType<Map>().map((t) => t['code']?.toString() ?? '').where((c) => ['aetherion_conquest','aetherion_currency','aetherion_veteran'].contains(c)).map((c) => c.replaceFirst('aetherion_', '')).toList() : <String>[])},
      titles: user['titles'] is List ? (user['titles'] as List).whereType<Map>().map((t) => t['label']?.toString() ?? '').where((t) => t.isNotEmpty).toList() : state.titles,
      totalXp: (profile['totalXp'] as num).toInt(),
      apBalance: (profile['apBalance'] as num).toInt(),
      // Puzzle practice is device-local; the server currently has no verified puzzle result API.
      puzzleRating: state.puzzleRating,
      equippedArmyId: profile['equippedArmyId'] as String? ?? state.equippedArmyId,
      onlineVisualMode: profile['onlineVisualMode'] as String? ?? 'classic',
      ratings: {
        if (!categoryRatings && ratingsRaw['overall'] is Map &&
            (ratingsRaw['overall'] as Map)['rating'] is num)
          'overall': ((ratingsRaw['overall'] as Map)['rating'] as num).toDouble(),
        if (categoryRatings)
          for (final category in _competitiveRatingCategories)
            if (ratingsRaw[category] is Map &&
                (ratingsRaw[category] as Map)['rating'] is num)
              category: ((ratingsRaw[category] as Map)['rating'] as num).toDouble(),
      },
      competitiveStats: _readCompetitiveStats(user['competitiveStats']),
      competitiveStatsByCategory: readStatsByCategory(user['competitiveStatsByCategory']),
      onlineStats: _readCompetitiveStats(user['onlineStats']),
      legacyUnverifiedGames: _readLegacyUnverifiedGames(user['legacyUnverifiedGames']),
      onlineStatsByCategory: readStatsByCategory(user['onlineStatsByCategory']),
      onlineStatsBySide: readStatsBySide(user['sideStats']),
      highestRatings: _parseHighestRatings(user['highestRatings']),
      accountCreatedAt: parseServerJoinDate(user['createdAt']),
      counters: SavedPlayerCounters.fromJson(onlineRaw),
    );
    _persistState();
  }

  /// Apply only a backend-settled result belonging to this account. The
  /// category-v2 result never overwrites an unrelated time category.
  void applyConfirmedOverallRating(String owner, int rating, {String? category}) {
    if (_ownerKey != owner || !owner.startsWith('user:')) return;
    ++_profileRequest;
    if (category == null) {
      if (state.hasCategoryRatings) return;
      state = state.copyWith(ratings: {'overall': rating.toDouble()});
    } else {
      if (!_competitiveRatingCategories.contains(category)) return;
      state = state.copyWith(ratings: {
        for (final entry in state.ratings.entries)
          if (_competitiveRatingCategories.contains(entry.key)) entry.key: entry.value,
        category: rating.toDouble(),
      });
    }
    unawaited(_persistState());
  }

  Future<void> recordCompletedOnlineHistory(String owner, StoredMatchSummary summary) async {
    if (!owner.startsWith('user:')) return;
    await _boot.database.saveMatch(summary, ownerKey: owner);
    if (ref.mounted && _ownerKey == owner) _replaceAiHistory(summary);
  }

  /// Capture owner at game start, persist before contacting the server.
  Future<StoredMatchSummary> recordOnlineAiResult({
    required String owner,
    required StoredMatchSummary summary,
    required Map<String, dynamic>? payload,
  }) async {
    final saved = await _boot.database.enqueueAiResult(owner, summary,
      owner.startsWith('user:') ? payload : null);
    if (ref.mounted && _ownerKey == owner) {
      _replaceAiHistory(saved);
      unawaited(flushPendingAiResults());
    }
    return saved;
  }

  void _replaceAiHistory(StoredMatchSummary saved) {
    state = state.copyWith(matchHistory: [
      saved,
      for (final entry in state.matchHistory)
        if (entry.id != saved.id && entry.id != saved.clientMatchId &&
            !(saved.clientMatchId != null && entry.clientMatchId == saved.clientMatchId)) entry,
    ]..sort((a, b) => b.playedAt.compareTo(a.playedAt)));
  }

  Future<void> flushPendingAiResults() async {
    if (!ref.mounted || !state.sessionActive || state.isGuest) return;
    final owner = _ownerKey;
    final token = await apiClient.loadToken();
    final revision = apiClient.authRevision;
    bool canSend() => ref.mounted && _ownerKey == owner &&
      token != null && owner == 'user:${apiClient.authenticatedUserId}' &&
      apiClient.isCurrentAuth(token, revision);
    if (!canSend()) return;
    try {
      final changed = await _aiOutbox.flush(
        owner: owner,
        canSend: canSend,
        send: (payload) => apiClient.postJson('/ai/matches/complete', payload),
        onUpdated: (saved) {
          if (ref.mounted && _ownerKey == owner && state.sessionActive &&
              owner == 'user:${apiClient.authenticatedUserId}') { _replaceAiHistory(saved); }
        },
      );
      if (changed && ref.mounted && _ownerKey == owner && state.sessionActive &&
          owner == 'user:${apiClient.authenticatedUserId}') {
        // Do not apply potentially historical rating from duplicate replay.
        // Refresh the server's current unified rating instead.
        await refreshServerProfile(syncAiOutbox: false);
      }
    } catch (_) {
      // SQLite/network failures leave the durable outbox pending for retry.
    }
  }

  /// Records a completed **server-authoritative** campaign game using exact rewards
  /// returned by the backend (zero client-side reward fabrication).
  ({int xp, int ap, String? unlockedBotName, String? unlockedArmyName, bool isPracticeOnly})
      recordServerAuthoritativeBotResult({
    required String matchId,
    required BotEntry bot,
    required String result, // 'win' | 'draw' | 'loss'
    required String terminationReason,
    required String pgn,
    required String finalFen,
    required List<String> uciMoves,
    required Map<String, dynamic> completion,
    String? whiteArmyId,
    String? blackArmyId,
    required String whiteName,
    required String blackName,
    String? initialFen,
    Map<String, dynamic> historyMetadata = const {},
  }) {
    final isPracticeOnly = completion['isPracticeOnly'] == true;
    final xpDelta = (completion['xp'] as num?)?.toInt() ?? 0;
    final apDelta = (completion['ap'] as num?)?.toInt() ?? 0;
    final nextBotId = completion['nextBotUnlocked']?.toString();
    final armyUnlocked = completion['armyUnlocked'] == true;
    String? unlockedBotName;
    String? unlockedArmyName;
    int? jumpFromOrder;
    int? jumpToOrder;

    final bpMap = Map<String, BotProgressState>.from(state.botProgress);
    final ownedMap = Map<String, ArmyOwnershipRecord>.from(state.ownedArmies);
    final notifs = List<String>.from(state.notifications);
    final titles = List<String>.from(state.titles);

    if (!state.claimedMatchIds.contains(matchId)) {
      ++_profileRequest;
      ++_botRequest;
      if (nextBotId != null) {
        final nextBot = _boot.config.bots.where((b) => b.id == nextBotId).firstOrNull;
        if (nextBot != null && bpMap[nextBot.id]?.unlocked != true) {
          unlockedBotName = '${nextBot.kingName} (${nextBot.targetElo} ELO)';
          final prevNext = bpMap[nextBot.id] ?? BotProgressState(botId: nextBot.id);
          bpMap[nextBot.id] = prevNext.copyWith(unlocked: true);
          notifs.insert(0, 'New campaign opponent unlocked: $unlockedBotName!');
          jumpFromOrder = bot.order;
          jumpToOrder = nextBot.order;
        }
      }
      if (armyUnlocked && !ownedMap.containsKey(bot.armyId)) {
        ownedMap[bot.armyId] = ArmyOwnershipRecord(
          armyId: bot.armyId,
          unlockPath: 'conquest',
          acquiredAt: DateTime.now(),
        );
        unlockedArmyName = bot.armyName;
        notifs.insert(0, 'Army unlocked via Conquest: ${bot.armyName}!');
        if (bot.isFinalBoss && !titles.contains('Godslayer')) {
          titles.add('Godslayer');
        }
      }
      final summary = StoredMatchSummary(
        id: matchId,
        mode: isPracticeOnly ? 'Bot Practice' : 'Campaign Conquest',
        whiteName: whiteName,
        blackName: blackName,
        result: result,
        terminationReason: terminationReason,
        pgn: pgn,
        initialFen: initialFen,
        finalFen: finalFen,
        uciMoves: uciMoves,
        botId: bot.id,
        whiteArmyId: whiteArmyId,
        blackArmyId: blackArmyId,
        xpDelta: xpDelta,
        apDelta: apDelta,
        isVerifiedServer: !isPracticeOnly,
        isPracticeOnly: isPracticeOnly,
        historyMetadata: historyMetadata,
      playedAt: DateTime.now(),
      );
      state = state.copyWith(
        totalXp: state.totalXp + xpDelta,
        apBalance: state.apBalance + apDelta,
        botProgress: bpMap,
        ownedArmies: ownedMap,
        claimedMatchIds: {...state.claimedMatchIds, matchId},
        matchHistory: [summary, ...state.matchHistory],
        notifications: notifs,
        titles: titles,
        pendingCampaignJumpFromOrder: jumpFromOrder ?? state.pendingCampaignJumpFromOrder,
        pendingCampaignJumpToOrder: jumpToOrder ?? state.pendingCampaignJumpToOrder,
      );
      _boot.database.saveMatch(summary, ownerKey: _ownerKey).catchError((_) {});
      _persistState();
    }

    // Reconcile full authoritative totals straight from backend.
    unawaited(refreshServerProfile());
    return (
      xp: xpDelta,
      ap: apDelta,
      unlockedBotName: unlockedBotName,
      unlockedArmyName: unlockedArmyName,
      isPracticeOnly: isPracticeOnly,
    );
  }

  /// Records a completed Bot game (campaign conquest or practice).
  /// - Idempotent via `matchId`.
  /// - Practice games and gate-locked games NEVER grant XP, AP, conquest wins, or unlocks.
  /// - Never retroactively awards prior practice games.
  ({int xp, int ap, String? unlockedBotName, String? unlockedArmyName, bool isPracticeOnly})
      recordBotMatchResult({
    required String matchId,
    required BotEntry bot,
    required String result, // 'win' | 'draw' | 'loss'
    required bool requestedPractice,
    required String terminationReason,
    required String pgn,
    required String finalFen,
    required List<String> uciMoves,
    String? whiteArmyId,
    String? blackArmyId,
    required String whiteName,
    required String blackName,
    String? initialFen,
    Map<String, dynamic> historyMetadata = const {},
  }) {
    if (state.claimedMatchIds.contains(matchId)) {
      return (
        xp: 0,
        ap: 0,
        unlockedBotName: null,
        unlockedArmyName: null,
        isPracticeOnly: requestedPractice,
      );
    }

    final gate = ProgressionEngine.evaluateGate(
      bot: bot,
      config: _boot.config,
      verifiedRankedGames: state.counters.verifiedRankedGames,
    );
    final isPracticeOnly = requestedPractice || !gate.isGateSatisfied;

    final bpMap = Map<String, BotProgressState>.from(state.botProgress);
    final currentProg = bpMap[bot.id] ?? BotProgressState(botId: bot.id, unlocked: bot.order == 1);
    final ownedMap = Map<String, ArmyOwnershipRecord>.from(state.ownedArmies);
    final alreadyOwns = ownedMap.containsKey(bot.armyId);

    int xpDelta = 0;
    int apDelta = 0;
    String? unlockedBotName;
    String? unlockedArmyName;
    int? jumpFromOrder;
    int? jumpToOrder;
    final notifs = List<String>.from(state.notifications);
    final titles = List<String>.from(state.titles);

    if (isPracticeOnly) {
      bpMap[bot.id] = currentProg.copyWith(practiceGames: currentProg.practiceGames + 1);
    } else {
      final isFirstDefeat = result == 'win' && !currentProg.defeatedOnce;
      final reward = ProgressionEngine.computeProvisionalBotReward(
        bot: bot,
        result: result,
        isPracticeOnly: false,
        isFirstDefeat: isFirstDefeat,
        alreadyOwnsArmy: alreadyOwns,
        rewardWinsPostOwnership: currentProg.rewardEligibleWinsPostOwnership,
      );
      xpDelta = reward.xp;
      apDelta = reward.ap;

      if (result == 'win') {
        final nextWins = currentProg.conquestWins + 1;
        final nextPost = alreadyOwns
            ? currentProg.rewardEligibleWinsPostOwnership + 1
            : currentProg.rewardEligibleWinsPostOwnership;
        bpMap[bot.id] = currentProg.copyWith(
          defeatedOnce: true,
          conquestWins: nextWins,
          rewardEligibleWinsPostOwnership: nextPost,
          bestPerformance: 'Victory ($terminationReason)',
        );

        if (!currentProg.defeatedOnce) {
          final nextBotIdx = bot.order; // 0-based index of order+1
          if (nextBotIdx < _boot.config.bots.length) {
            final nextBot = _boot.config.bots[nextBotIdx];
            final nextPrev = bpMap[nextBot.id] ?? BotProgressState(botId: nextBot.id);
            if (!nextPrev.unlocked) {
              bpMap[nextBot.id] = nextPrev.copyWith(unlocked: true);
              unlockedBotName = '${nextBot.kingName} (${nextBot.targetElo} ELO)';
              notifs.insert(0, 'New campaign opponent unlocked: $unlockedBotName!');
              jumpFromOrder = bot.order;
              jumpToOrder = nextBot.order;
            }
          }
        }

        if (bot.isFinalBoss && nextWins == bot.requiredConquestWins) {
          jumpFromOrder = bot.order;
          jumpToOrder = bot.order + 1;
        }
        if (!alreadyOwns && nextWins >= bot.requiredConquestWins) {
          ownedMap[bot.armyId] = ArmyOwnershipRecord(
            armyId: bot.armyId,
            unlockPath: 'conquest',
            acquiredAt: DateTime.now(),
          );
          unlockedArmyName = bot.armyName;
          notifs.insert(0, 'Army unlocked via Conquest: ${bot.armyName}!');
          if (bot.isFinalBoss && !titles.contains('Godslayer')) {
            titles.add('Godslayer');
          }
        }
      } else if (result == 'draw') {
        bpMap[bot.id] = currentProg.copyWith(
          drawCount: currentProg.drawCount + 1,
          bestPerformance: currentProg.defeatedOnce ? currentProg.bestPerformance : 'Draw',
        );
      } else {
        bpMap[bot.id] = currentProg.copyWith(lossCount: currentProg.lossCount + 1);
      }
    }

    final summary = StoredMatchSummary(
      id: matchId,
      mode: isPracticeOnly ? 'Bot Practice' : 'Campaign Conquest',
      whiteName: whiteName,
      blackName: blackName,
      result: result,
      terminationReason: terminationReason,
      pgn: pgn,
      initialFen: initialFen,
      finalFen: finalFen,
      uciMoves: uciMoves,
      botId: bot.id,
      whiteArmyId: whiteArmyId,
      blackArmyId: blackArmyId,
      xpDelta: xpDelta,
      apDelta: apDelta,
      isVerifiedServer: false,
      isPracticeOnly: isPracticeOnly,
      historyMetadata: historyMetadata,
      playedAt: DateTime.now(),
    );

    final nextHistory = [summary, ...state.matchHistory];
    final nextClaimed = {...state.claimedMatchIds, matchId};

    state = state.copyWith(
      totalXp: state.totalXp + xpDelta,
      apBalance: state.apBalance + apDelta,
      botProgress: bpMap,
      ownedArmies: ownedMap,
      claimedMatchIds: nextClaimed,
      matchHistory: nextHistory,
      notifications: notifs,
      titles: titles,
      pendingCampaignJumpFromOrder: jumpFromOrder ?? state.pendingCampaignJumpFromOrder,
      pendingCampaignJumpToOrder: jumpToOrder ?? state.pendingCampaignJumpToOrder,
    );

    _boot.database.saveMatch(summary, ownerKey: _ownerKey).catchError((_) {});
    _persistState();

    return (
      xp: xpDelta,
      ap: apDelta,
      unlockedBotName: unlockedBotName,
      unlockedArmyName: unlockedArmyName,
      isPracticeOnly: isPracticeOnly,
    );
  }

  /// Pass & Play awards ZERO XP, AP, conquest victories, or veteran progress.
  StoredMatchSummary recordPassAndPlayMatch({
    required String result,
    required String terminationReason,
    required String pgn,
    String? initialFen,
    required String finalFen,
    required List<String> uciMoves,
    String? whiteArmyId,
    String? blackArmyId,
    Map<String, dynamic> historyMetadata = const {},
  }) {
    final summary = StoredMatchSummary(
      id: _uuid.v4(),
      mode: 'Pass & Play',
      whiteName: 'White Player',
      blackName: 'Black Player',
      result: result,
      terminationReason: terminationReason,
      pgn: pgn,
      initialFen: initialFen,
      finalFen: finalFen,
      uciMoves: uciMoves,
      whiteArmyId: whiteArmyId,
      blackArmyId: blackArmyId,
      xpDelta: 0,
      apDelta: 0,
      isVerifiedServer: false,
      isPracticeOnly: true,
      historyMetadata: historyMetadata,
      playedAt: DateTime.now(),
    );
    state = state.copyWith(matchHistory: [summary, ...state.matchHistory]);
    _boot.database.saveMatch(summary, ownerKey: _ownerKey).catchError((_) {});
    _persistState();
    return summary;
  }

  Future<String?> unlockArmyAuthoritative(BotEntry bot, {required bool veteran}) async {
    if (state.isGuest || !state.sessionActive) {
      return veteran ? unlockArmyWithVeteran(bot) : unlockArmyWithAp(bot);
    }
    final owner = _ownerKey;
    final token = await apiClient.loadToken();
    final revision = apiClient.authRevision;
    if (token == null || owner != 'user:${apiClient.authenticatedUserId}') return 'Please sign in again.';
    try {
      await apiClient.postJson('/armies/${bot.armyId}/unlock/${veteran ? 'veteran' : 'currency'}',
        veteran ? {} : {'idempotencyKey': _uuid.v4()});
      if (!ref.mounted || owner != _ownerKey || !apiClient.isCurrentAuth(token, revision)) return 'Account changed.';
      final profileOk = await refreshServerProfile();
      final botsOk = await refreshServerBotProgress();
      return profileOk && botsOk ? null : 'Unlock accepted; reconnect to refresh your army and points.';
    } on ApiException catch (e) { return e.message; }
    catch (_) { return 'Could not confirm unlock. Reconnect and check ownership before retrying.'; }
  }

  /// Unlock Army via AP. NEVER skips campaign opponents!
  String? unlockArmyWithAp(BotEntry bot) {
    if (state.ownedArmies.containsKey(bot.armyId)) return 'Already owned';
    final gate = ProgressionEngine.evaluateGate(
      bot: bot,
      config: _boot.config,
      verifiedRankedGames: state.counters.verifiedRankedGames,
    );
    if (!gate.isGateSatisfied) {
      return 'Requires ${gate.remainingOnlineGames} more verified Ranked Online games.';
    }
    if (state.apBalance < bot.pointsPrice) {
      return 'Insufficient AP (need ${bot.pointsPrice} AP).';
    }
    final nextOwned = Map<String, ArmyOwnershipRecord>.from(state.ownedArmies)
      ..[bot.armyId] = ArmyOwnershipRecord(
        armyId: bot.armyId,
        unlockPath: 'currency',
        acquiredAt: DateTime.now(),
      );
    final titles = List<String>.from(state.titles);
    if (bot.isFinalBoss && !titles.contains('Ascendant')) {
      titles.add('Ascendant');
    }
    state = state.copyWith(
      apBalance: state.apBalance - bot.pointsPrice,
      ownedArmies: nextOwned,
      titles: titles,
      notifications: [
        'Army unlocked with AP: ${bot.armyName} (campaign progression unchanged).',
        ...state.notifications,
      ],
    );
    _persistState();
    return null;
  }

  /// Unlock Army via cumulative Veteran ranked games & wins. ZERO percentage win-rate rule!
  String? unlockArmyWithVeteran(BotEntry bot) {
    if (state.ownedArmies.containsKey(bot.armyId)) return 'Already owned';
    if (state.counters.verifiedRankedGames < bot.veteranGamesRequired ||
        state.counters.verifiedRankedWins < bot.veteranWinsRequired) {
      return 'Requires ${bot.veteranGamesRequired} verified ranked games and ${bot.veteranWinsRequired} verified ranked wins.';
    }
    final nextOwned = Map<String, ArmyOwnershipRecord>.from(state.ownedArmies)
      ..[bot.armyId] = ArmyOwnershipRecord(
        armyId: bot.armyId,
        unlockPath: 'veteran',
        acquiredAt: DateTime.now(),
      );
    final titles = List<String>.from(state.titles);
    if (bot.isFinalBoss && !titles.contains('Eternal Veteran')) {
      titles.add('Eternal Veteran');
    }
    state = state.copyWith(
      ownedArmies: nextOwned,
      titles: titles,
      notifications: [
        'Army unlocked via Veteran mastery: ${bot.armyName}!',
        ...state.notifications,
      ],
    );
    _persistState();
    return null;
  }

  void equipArmy(String armyId) {
    if (!isBaseOrOwnedPieceSet(armyId)) return;
    state = state.copyWith(
      equippedArmyId: armyId,
      cosmetics: state.cosmetics.copyWith(equippedPieceSetId: armyId),
    );
    _persistState();
  }

  void toggleFavoriteArmy(String armyId) {
    final next = Set<String>.from(state.favoriteArmyIds);
    if (next.contains(armyId)) {
      next.remove(armyId);
    } else {
      next.add(armyId);
    }
    state = state.copyWith(favoriteArmyIds: next);
    _persistState();
  }

  void setOnlineVisualMode(String mode) {
    state = state.copyWith(onlineVisualMode: mode == 'fantasy' ? 'fantasy' : 'classic');
    _persistState();
  }

  void setOnlinePreferences({required String mode, required String timeControlLabel}) {
    state = state.copyWith(
      lastOnlineMode: mode == 'casual' ? 'casual' : 'ranked',
      lastOnlineTimeControlLabel: timeControlLabel,
    );
    _persistState();
  }

  void setPassAndPlayTimeControl(String timeControlLabel) {
    state = state.copyWith(lastPassAndPlayTimeControlLabel: timeControlLabel);
    _persistState();
  }

  void setLastBotPickerPage(int page) {
    state = state.copyWith(lastBotPickerPage: page.clamp(0, 2));
    _persistState();
  }

  void consumePendingCampaignJump() {
    if (!state.hasPendingCampaignJump) return;
    state = state.copyWith(clearPendingCampaignJump: true);
  }

  void markCampaignCompletedCelebrated() {
    if (state.campaignCompletedCelebrated) return;
    state = state.copyWith(campaignCompletedCelebrated: true);
    _persistState();
  }

  void recordPuzzleHint(String puzzleId) {
    if (state.hintedPuzzleIds.contains(puzzleId) || state.solvedPuzzleIds.contains(puzzleId)) return;
    state = state.copyWith(hintedPuzzleIds: {...state.hintedPuzzleIds, puzzleId});
    _persistState();
  }

  void recordPuzzleResult({required String puzzleId, required bool solved, bool assisted = false}) {
    // Solved positions can be replayed for learning but cannot farm rating or streak.
    if (state.solvedPuzzleIds.contains(puzzleId)) return;
    if (assisted || state.hintedPuzzleIds.contains(puzzleId) ||
        state.failedPuzzleIds.contains(puzzleId)) {
      // Hints and retries after a failed rated attempt are practice only.
      // Completion remains visible, but never changes the original rating result.
      if (solved) {
        state = state.copyWith(solvedPuzzleIds: {...state.solvedPuzzleIds, puzzleId});
        _persistState();
      }
      return;
    }
    final nextSolved = Set<String>.from(state.solvedPuzzleIds);
    final nextStreak = solved ? state.puzzleStreak + 1 : 0;
    final nextBest = nextStreak > state.puzzleBestStreak ? nextStreak : state.puzzleBestStreak;
    final nextRating = (state.puzzleRating + (solved ? 18 : -12)).clamp(400, 3200);
    if (solved) nextSolved.add(puzzleId);
    state = state.copyWith(
      puzzleRating: nextRating,
      puzzleStreak: nextStreak,
      puzzleBestStreak: nextBest,
      solvedPuzzleIds: nextSolved,
      failedPuzzleIds: solved ? state.failedPuzzleIds : {...state.failedPuzzleIds, puzzleId},
    );
    _persistState();
  }
}

final appStateProvider = NotifierProvider<AppStateNotifier, AppState>(AppStateNotifier.new);
