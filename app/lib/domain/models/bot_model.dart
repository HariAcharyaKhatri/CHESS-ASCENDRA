/// Apply elapsed monotonic milliseconds to a countdown without granting time on delayed ticks.
int consumeClockMs(int remainingMs, int elapsedMs) =>
    (remainingMs - (elapsedMs < 0 ? 0 : elapsedMs)).clamp(0, 999999999);

enum GameModeType {
  botCampaign,
  botPractice,
  rankedOnline,
  casualOnline,
  friendOnline,
  passAndPlay,
}

enum TimeCategory { bullet, blitz, rapid, classical, untimed }

/// Same clock classification as the category-v2 server. Use its authoritative
/// value when present and this estimate only for locally constructed controls.
TimeCategory classifyCompetitiveTimeControl(int base, int increment, {String? serverCategory}) {
  for (final value in TimeCategory.values) {
    if (value.name == serverCategory) return value;
  }
  if (base <= 0) return TimeCategory.untimed;
  final estimated = base + 40 * increment;
  if (estimated < 180) return TimeCategory.bullet;
  if (estimated < 600) return TimeCategory.blitz;
  if (estimated < 3600) return TimeCategory.rapid;
  return TimeCategory.classical;
}

class TimeControlPreset {
  final String label;
  final TimeCategory category;
  final int initialSeconds;
  final int incrementSeconds;

  const TimeControlPreset({
    required this.label,
    required this.category,
    required this.initialSeconds,
    required this.incrementSeconds,
  });

  static const untimed = TimeControlPreset(
    label: 'Untimed',
    category: TimeCategory.untimed,
    initialSeconds: 0,
    incrementSeconds: 0,
  );
}

class BotEngineProfile {
  final int searchDepth;
  final int skillLevel;
  final int movetimeMs;
  final double blunderRate;
  final double inaccuracyRate;
  final double topMoveTemperature;
  final int thinkTimeMinMs;
  final int thinkTimeMaxMs;
  final int openingBookDepth;
  final int? maiaTargetRating;

  const BotEngineProfile({
    required this.searchDepth,
    required this.skillLevel,
    required this.movetimeMs,
    required this.blunderRate,
    required this.inaccuracyRate,
    required this.topMoveTemperature,
    required this.thinkTimeMinMs,
    required this.thinkTimeMaxMs,
    required this.openingBookDepth,
    required this.maiaTargetRating,
  });

  factory BotEngineProfile.fromJson(Map<String, dynamic> json) {
    return BotEngineProfile(
      searchDepth: json['searchDepth'] as int,
      skillLevel: json['skillLevel'] as int,
      movetimeMs: json['movetimeMs'] as int,
      blunderRate: (json['blunderRate'] as num).toDouble(),
      inaccuracyRate: (json['inaccuracyRate'] as num).toDouble(),
      topMoveTemperature: (json['topMoveTemperature'] as num).toDouble(),
      thinkTimeMinMs: json['thinkTimeMinMs'] as int,
      thinkTimeMaxMs: json['thinkTimeMaxMs'] as int,
      openingBookDepth: json['openingBookDepth'] as int,
      maiaTargetRating: json['maiaTargetRating'] as int?,
    );
  }
}

class BotEntry {
  final int order;
  final String id;
  final String kingName;
  final String armyId;
  final String armyName;
  final int targetElo;
  final String difficultyTier;
  final String personality;
  final String playingStyle;
  final String description;
  final int requiredConquestWins;
  final int requiredOnlineGamesGate;
  final int pointsPrice;
  final int veteranGamesRequired;
  final int veteranWinsRequired;
  final bool isFinalBoss;
  final Map<String, String> titles;
  final BotEngineProfile engineProfile;
  final String pieceDirectory;
  final String? portraitPath;
  final String? armyArtworkPath;
  final String? soundPackPath;

  const BotEntry({
    required this.order,
    required this.id,
    required this.kingName,
    required this.armyId,
    required this.armyName,
    required this.targetElo,
    required this.difficultyTier,
    required this.personality,
    required this.playingStyle,
    required this.description,
    required this.requiredConquestWins,
    required this.requiredOnlineGamesGate,
    required this.pointsPrice,
    required this.veteranGamesRequired,
    required this.veteranWinsRequired,
    required this.isFinalBoss,
    required this.titles,
    required this.engineProfile,
    required this.pieceDirectory,
    this.portraitPath,
    this.armyArtworkPath,
    this.soundPackPath,
  });

  /// Builds an online AI's local-engine configuration from the actual matched identity.
  /// A campaign entry is only a fallback engine template, never the opponent identity.
  factory BotEntry.forOnlineAi(Map<String, dynamic> ai, BotEntry template) {
    final raw = (ai['engineConfig'] as Map?) ?? const {};
    final base = template.engineProfile;
    final elo = (ai['calibratedStrengthElo'] as num?)?.round() ?? template.targetElo;
    return BotEntry(
      order: 0, id: ai['id'].toString(), kingName: ai['displayName'].toString(),
      armyId: 'standard', armyName: 'Online AI', targetElo: elo,
      difficultyTier: template.difficultyTier,
      personality: ai['personality']?.toString() ?? 'Balanced',
      playingStyle: ai['personality']?.toString() ?? 'Balanced',
      description: 'Online AI practice opponent',
      requiredConquestWins: 0, requiredOnlineGamesGate: 0, pointsPrice: 0,
      veteranGamesRequired: 0, veteranWinsRequired: 0, isFinalBoss: false,
      titles: const {}, pieceDirectory: template.pieceDirectory,
      engineProfile: BotEngineProfile(
        searchDepth: (raw['searchDepth'] as num?)?.toInt() ?? base.searchDepth,
        skillLevel: base.skillLevel,
        movetimeMs: (raw['movetimeMs'] as num?)?.toInt() ?? base.movetimeMs,
        blunderRate: (raw['blunderRate'] as num?)?.toDouble() ?? base.blunderRate,
        inaccuracyRate: (raw['inaccuracyRate'] as num?)?.toDouble() ?? base.inaccuracyRate,
        topMoveTemperature: (raw['topMoveTemperature'] as num?)?.toDouble() ?? base.topMoveTemperature,
        thinkTimeMinMs: base.thinkTimeMinMs, thinkTimeMaxMs: base.thinkTimeMaxMs,
        openingBookDepth: base.openingBookDepth, maiaTargetRating: base.maiaTargetRating,
      ),
    );
  }

  factory BotEntry.fromJson(Map<String, dynamic> json) {
    final assets = json['assets'] as Map<String, dynamic>;
    final rawTitles = (json['titles'] as Map<String, dynamic>? ?? {});
    return BotEntry(
      order: json['order'] as int,
      id: json['id'] as String,
      kingName: json['kingName'] as String,
      armyId: json['armyId'] as String,
      armyName: json['armyName'] as String,
      targetElo: json['targetElo'] as int,
      difficultyTier: json['difficultyTier'] as String,
      personality: json['personality'] as String,
      playingStyle: json['playingStyle'] as String,
      description: json['description'] as String,
      requiredConquestWins: json['requiredConquestWins'] as int,
      requiredOnlineGamesGate: json['requiredOnlineGamesGate'] as int,
      pointsPrice: json['pointsPrice'] as int,
      veteranGamesRequired: json['veteranGamesRequired'] as int,
      veteranWinsRequired: json['veteranWinsRequired'] as int,
      isFinalBoss: json['isFinalBoss'] as bool? ?? false,
      titles: rawTitles.map((k, v) => MapEntry(k, v.toString())),
      engineProfile: BotEngineProfile.fromJson(json['engineProfile'] as Map<String, dynamic>),
      pieceDirectory: assets['pieceDirectory'] as String,
      portraitPath: assets['portraitPath'] as String?,
      armyArtworkPath: assets['armyArtworkPath'] as String?,
      soundPackPath: assets['soundPackPath'] as String?,
    );
  }
}

class BotProgressState {
  final String botId;
  final bool _baseUnlocked;
  final bool ownerUnlocked;
  bool get unlocked => _baseUnlocked || ownerUnlocked;
  final bool defeatedOnce;
  final int conquestWins;
  final int rewardEligibleWinsPostOwnership;
  final int drawCount;
  final int lossCount;
  final int practiceGames;
  final String bestPerformance;

  const BotProgressState({
    required this.botId,
    bool unlocked = false,
    this.ownerUnlocked = false,
    this.defeatedOnce = false,
    this.conquestWins = 0,
    this.rewardEligibleWinsPostOwnership = 0,
    this.drawCount = 0,
    this.lossCount = 0,
    this.practiceGames = 0,
    this.bestPerformance = 'None yet',
  }) : _baseUnlocked = unlocked;

  BotProgressState copyWith({
    bool? unlocked,
    bool? ownerUnlocked,
    bool? defeatedOnce,
    int? conquestWins,
    int? rewardEligibleWinsPostOwnership,
    int? drawCount,
    int? lossCount,
    int? practiceGames,
    String? bestPerformance,
  }) {
    return BotProgressState(
      botId: botId,
      unlocked: unlocked ?? _baseUnlocked,
      ownerUnlocked: ownerUnlocked ?? this.ownerUnlocked,
      defeatedOnce: defeatedOnce ?? this.defeatedOnce,
      conquestWins: conquestWins ?? this.conquestWins,
      rewardEligibleWinsPostOwnership:
          rewardEligibleWinsPostOwnership ?? this.rewardEligibleWinsPostOwnership,
      drawCount: drawCount ?? this.drawCount,
      lossCount: lossCount ?? this.lossCount,
      practiceGames: practiceGames ?? this.practiceGames,
      bestPerformance: bestPerformance ?? this.bestPerformance,
    );
  }

  Map<String, dynamic> toJson() => {
        'botId': botId,
        'unlocked': _baseUnlocked,
        'ownerUnlocked': ownerUnlocked,
        'defeatedOnce': defeatedOnce,
        'conquestWins': conquestWins,
        'rewardEligibleWinsPostOwnership': rewardEligibleWinsPostOwnership,
        'drawCount': drawCount,
        'lossCount': lossCount,
        'practiceGames': practiceGames,
        'bestPerformance': bestPerformance,
      };

  factory BotProgressState.fromJson(Map<String, dynamic> j) => BotProgressState(
        botId: j['botId'] as String,
        unlocked: j['unlocked'] as bool? ?? false,
        ownerUnlocked: j['ownerUnlocked'] as bool? ?? false,
        defeatedOnce: j['defeatedOnce'] as bool? ?? false,
        conquestWins: j['conquestWins'] as int? ?? 0,
        rewardEligibleWinsPostOwnership: j['rewardEligibleWinsPostOwnership'] as int? ?? 0,
        drawCount: j['drawCount'] as int? ?? 0,
        lossCount: j['lossCount'] as int? ?? 0,
        practiceGames: j['practiceGames'] as int? ?? 0,
        bestPerformance: j['bestPerformance'] as String? ?? 'None yet',
      );
}

class ArmyOwnershipRecord {
  final String armyId;
  final String unlockPath;
  final DateTime acquiredAt;

  const ArmyOwnershipRecord({
    required this.armyId,
    required this.unlockPath,
    required this.acquiredAt,
  });

  Map<String, dynamic> toJson() => {
        'armyId': armyId,
        'unlockPath': unlockPath,
        'acquiredAt': acquiredAt.toIso8601String(),
      };

  factory ArmyOwnershipRecord.fromJson(Map<String, dynamic> j) => ArmyOwnershipRecord(
        armyId: j['armyId'] as String,
        unlockPath: j['unlockPath'] as String,
        acquiredAt: DateTime.tryParse(j['acquiredAt'] as String? ?? '') ?? DateTime.now(),
      );
}

class StoredMatchSummary {
  final String id;
  final String mode;
  final String whiteName;
  final String blackName;
  final String result;
  final String terminationReason;
  final String pgn;
  final String? initialFen;
  final String finalFen;
  final List<String> uciMoves;
  final String? botId;
  final String? whiteArmyId;
  final String? blackArmyId;
  final int xpDelta;
  final int apDelta;
  final bool isVerifiedServer;
  final bool isPracticeOnly;
  final DateTime playedAt;
  final String? aiSyncStatus;
  final String? clientMatchId;
  final double? aiRatingDelta;
  final Map<String, dynamic> historyMetadata;
  String? get playerColor => historyMetadata['playerColor']?.toString();

  String? get aiSyncLabel => mode != 'Online AI Practice' ? null : switch (aiSyncStatus) {
    'pending' => 'Saving game',
    'confirmed' => 'Archived result',
    'rejected' => 'Unrated',
    'unrated' => 'Unrated',
    _ => 'Unrated',
  };

  StoredMatchSummary withAiSync(String status, {String? serverId, double? ratingDelta}) =>
      StoredMatchSummary.fromJson({...toJson(), 'id': serverId ?? id,
        'clientMatchId': clientMatchId ?? id, 'aiSyncStatus': status,
        'aiRatingDelta': status == 'confirmed' ? ratingDelta : null,
        'isVerifiedServer': status == 'confirmed'});

  const StoredMatchSummary({
    required this.id,
    required this.mode,
    required this.whiteName,
    required this.blackName,
    required this.result,
    required this.terminationReason,
    required this.pgn,
    this.initialFen,
    required this.finalFen,
    required this.uciMoves,
    this.botId,
    this.whiteArmyId,
    this.blackArmyId,
    this.xpDelta = 0,
    this.apDelta = 0,
    this.isVerifiedServer = false,
    this.isPracticeOnly = false,
    required this.playedAt,
    this.aiSyncStatus,
    this.clientMatchId,
    this.aiRatingDelta,
    this.historyMetadata = const {},
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'mode': mode,
        'whiteName': whiteName,
        'blackName': blackName,
        'result': result,
        'terminationReason': terminationReason,
        'pgn': pgn,
        'initialFen': initialFen,
        'finalFen': finalFen,
        'uciMoves': uciMoves,
        'botId': botId,
        'whiteArmyId': whiteArmyId,
        'blackArmyId': blackArmyId,
        'xpDelta': xpDelta,
        'apDelta': apDelta,
        'isVerifiedServer': isVerifiedServer,
        'isPracticeOnly': isPracticeOnly,
        'playedAt': playedAt.toIso8601String(),
        'aiSyncStatus': aiSyncStatus,
        'clientMatchId': clientMatchId,
        'aiRatingDelta': aiRatingDelta,
        'historyMetadata': historyMetadata,
      };

  factory StoredMatchSummary.fromJson(Map<String, dynamic> j) => StoredMatchSummary(
        id: j['id'] as String,
        mode: j['mode'] as String,
        whiteName: j['whiteName'] as String,
        blackName: j['blackName'] as String,
        result: j['result'] as String,
        terminationReason: j['terminationReason'] as String,
        pgn: j['pgn'] as String,
        initialFen: j['initialFen'] as String?,
        finalFen: j['finalFen'] as String,
        uciMoves: (j['uciMoves'] as List<dynamic>).map((e) => e.toString()).toList(),
        botId: j['botId'] as String?,
        whiteArmyId: j['whiteArmyId'] as String?,
        blackArmyId: j['blackArmyId'] as String?,
        xpDelta: j['xpDelta'] as int? ?? 0,
        apDelta: j['apDelta'] as int? ?? 0,
        isVerifiedServer: j['isVerifiedServer'] as bool? ?? false,
        isPracticeOnly: j['isPracticeOnly'] as bool? ?? false,
        aiSyncStatus: j['aiSyncStatus'] as String?,
        clientMatchId: j['clientMatchId'] as String?,
        aiRatingDelta: (j['aiRatingDelta'] as num?)?.toDouble(),
        historyMetadata: j['historyMetadata'] is Map ? Map<String, dynamic>.from(j['historyMetadata'] as Map) : const {},
        playedAt: DateTime.tryParse(j['playedAt'] as String? ?? '') ?? DateTime.now(),
      );
}

class SavedPlayerCounters {
  final int totalRecordedGames;
  final int verifiedRankedGames;
  final int verifiedRankedWins;
  final int draws;
  final int losses;
  final int abortedGames;
  final int invalidatedGames;
  final int pendingVerificationGames;

  const SavedPlayerCounters({
    this.totalRecordedGames = 0,
    this.verifiedRankedGames = 0,
    this.verifiedRankedWins = 0,
    this.draws = 0,
    this.losses = 0,
    this.abortedGames = 0,
    this.invalidatedGames = 0,
    this.pendingVerificationGames = 0,
  });

  double get informationalWinRatePercent =>
      verifiedRankedGames > 0 ? (verifiedRankedWins / verifiedRankedGames) * 100.0 : 0.0;

  Map<String, dynamic> toJson() => {
        'totalRecordedGames': totalRecordedGames,
        'verifiedRankedGames': verifiedRankedGames,
        'verifiedRankedWins': verifiedRankedWins,
        'draws': draws,
        'losses': losses,
        'abortedGames': abortedGames,
        'invalidatedGames': invalidatedGames,
        'pendingVerificationGames': pendingVerificationGames,
      };

  factory SavedPlayerCounters.fromJson(Map<String, dynamic> j) => SavedPlayerCounters(
        totalRecordedGames: j['totalRecordedGames'] as int? ?? 0,
        verifiedRankedGames: j['verifiedRankedGames'] as int? ?? 0,
        verifiedRankedWins: j['verifiedRankedWins'] as int? ?? 0,
        draws: j['draws'] as int? ?? 0,
        losses: j['losses'] as int? ?? 0,
        abortedGames: j['abortedGames'] as int? ?? 0,
        invalidatedGames: j['invalidatedGames'] as int? ?? 0,
        pendingVerificationGames: j['pendingVerificationGames'] as int? ?? 0,
      );
}
