enum VoiceMode {
  off,
  tapToSpeak,
  handsFree,
  blindfold,
}

enum VoiceConfirmPolicy {
  instant,
  uncertainOnly,
  always,
}

enum VoiceAnnouncementStyle {
  shortNotation,
  standard,
  detailed,
  hindi,
}

enum BlindfoldHideMode {
  hidePieces,
  hideBoard,
}

enum VoiceRecognitionEngine {
  vosk,
  android,
}

/// Complete persisted preferences for Voice Chess and Blindfold Chess.
class VoicePreferences {
  final VoiceMode mode;
  final VoiceRecognitionEngine recognitionEngine;
  final String language; // e.g., 'en-IN', 'en-US', 'hi-IN'
  final String? voiceName;
  final double speakingSpeed; // 0.5 .. 1.8 (1.0 normal)
  final double pitch; // 0.6 .. 1.5
  final double volume; // 0.0 .. 1.0
  final bool announceMyMoves;
  final bool announceOpponentMoves;
  final bool announceChecks;
  final bool announceCaptures;
  final bool announceTime;
  final VoiceAnnouncementStyle announcementStyle;
  final bool autoListenOnMyTurn;
  final VoiceConfirmPolicy confirmPolicy;
  final bool preferOnDeviceRecognition;
  final BlindfoldHideMode blindfoldHideMode;
  final bool boardRevealedTemporarily;

  const VoicePreferences({
    this.mode = VoiceMode.off,
    this.recognitionEngine = VoiceRecognitionEngine.vosk,
    this.language = 'en-IN',
    this.voiceName,
    this.speakingSpeed = 1.0,
    this.pitch = 1.0,
    this.volume = 0.9,
    this.announceMyMoves = false,
    this.announceOpponentMoves = true,
    this.announceChecks = true,
    this.announceCaptures = true,
    this.announceTime = false,
    this.announcementStyle = VoiceAnnouncementStyle.standard,
    this.autoListenOnMyTurn = false,
    this.confirmPolicy = VoiceConfirmPolicy.instant,
    this.preferOnDeviceRecognition = true,
    this.blindfoldHideMode = BlindfoldHideMode.hidePieces,
    this.boardRevealedTemporarily = false,
  });

  bool get isVoiceEnabled => mode != VoiceMode.off;
  bool get isBlindfold => mode == VoiceMode.blindfold && !boardRevealedTemporarily;
  bool get isHandsFree => mode == VoiceMode.handsFree || mode == VoiceMode.blindfold;
  bool get usesVosk =>
      recognitionEngine == VoiceRecognitionEngine.vosk &&
      !language.toLowerCase().startsWith('hi');

  VoicePreferences copyWith({
    VoiceMode? mode,
    VoiceRecognitionEngine? recognitionEngine,
    String? language,
    String? voiceName,
    bool clearVoiceName = false,
    double? speakingSpeed,
    double? pitch,
    double? volume,
    bool? announceMyMoves,
    bool? announceOpponentMoves,
    bool? announceChecks,
    bool? announceCaptures,
    bool? announceTime,
    VoiceAnnouncementStyle? announcementStyle,
    bool? autoListenOnMyTurn,
    VoiceConfirmPolicy? confirmPolicy,
    bool? preferOnDeviceRecognition,
    BlindfoldHideMode? blindfoldHideMode,
    bool? boardRevealedTemporarily,
  }) {
    return VoicePreferences(
      mode: mode ?? this.mode,
      recognitionEngine: recognitionEngine ?? this.recognitionEngine,
      language: language ?? this.language,
      voiceName: clearVoiceName ? null : (voiceName ?? this.voiceName),
      speakingSpeed: (speakingSpeed ?? this.speakingSpeed).clamp(0.5, 1.8),
      pitch: (pitch ?? this.pitch).clamp(0.6, 1.5),
      volume: (volume ?? this.volume).clamp(0.0, 1.0),
      announceMyMoves: announceMyMoves ?? this.announceMyMoves,
      announceOpponentMoves: announceOpponentMoves ?? this.announceOpponentMoves,
      announceChecks: announceChecks ?? this.announceChecks,
      announceCaptures: announceCaptures ?? this.announceCaptures,
      announceTime: announceTime ?? this.announceTime,
      announcementStyle: announcementStyle ?? this.announcementStyle,
      autoListenOnMyTurn: autoListenOnMyTurn ?? this.autoListenOnMyTurn,
      confirmPolicy: confirmPolicy ?? this.confirmPolicy,
      preferOnDeviceRecognition: preferOnDeviceRecognition ?? this.preferOnDeviceRecognition,
      blindfoldHideMode: blindfoldHideMode ?? this.blindfoldHideMode,
      boardRevealedTemporarily: boardRevealedTemporarily ?? this.boardRevealedTemporarily,
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'recognitionEngine': recognitionEngine.name,
        'language': language,
        'voiceName': voiceName,
        'speakingSpeed': speakingSpeed,
        'pitch': pitch,
        'volume': volume,
        'announceMyMoves': announceMyMoves,
        'announceOpponentMoves': announceOpponentMoves,
        'announceChecks': announceChecks,
        'announceCaptures': announceCaptures,
        'announceTime': announceTime,
        'announcementStyle': announcementStyle.name,
        'autoListenVersion': 2,
        'autoListenOnMyTurn': autoListenOnMyTurn,
        'confirmPolicyVersion': 2,
        'confirmPolicy': confirmPolicy.name,
        'preferOnDeviceRecognition': preferOnDeviceRecognition,
        'blindfoldHideMode': blindfoldHideMode.name,
      };

  static bool _readAutoListenOnMyTurn(Map<String, dynamic> json) {
    // Legacy saves defaulted autoListenOnMyTurn to true even when the user
    // never enabled it. Reset once on upgrade; preserve explicit v2 choices.
    if (json['autoListenVersion'] == null) {
      return false;
    }
    return json['autoListenOnMyTurn'] as bool? ?? false;
  }

  static VoiceConfirmPolicy _readConfirmPolicy(Map<String, dynamic> json) {
    final saved = json['confirmPolicy'];
    // Legacy saves wrote the old default even when the user never opened
    // settings. Keep Always Confirm and all choices saved from v2 onward.
    if (json['confirmPolicyVersion'] == null &&
        saved == VoiceConfirmPolicy.uncertainOnly.name) {
      return VoiceConfirmPolicy.instant;
    }
    return VoiceConfirmPolicy.values.firstWhere(
      (policy) => policy.name == saved,
      orElse: () => VoiceConfirmPolicy.instant,
    );
  }

  factory VoicePreferences.fromJson(Map<String, dynamic> j) => VoicePreferences(
        mode: VoiceMode.values.firstWhere(
          (m) => m.name == j['mode'],
          orElse: () => VoiceMode.off,
        ),
        recognitionEngine: VoiceRecognitionEngine.values.firstWhere(
          (e) => e.name == j['recognitionEngine'],
          orElse: () => VoiceRecognitionEngine.vosk,
        ),
        language: j['language'] as String? ?? 'en-IN',
        voiceName: j['voiceName'] as String?,
        speakingSpeed: (j['speakingSpeed'] as num?)?.toDouble() ?? 1.0,
        pitch: (j['pitch'] as num?)?.toDouble() ?? 1.0,
        volume: (j['volume'] as num?)?.toDouble() ?? 0.9,
        announceMyMoves: j['announceMyMoves'] as bool? ?? false,
        announceOpponentMoves: j['announceOpponentMoves'] as bool? ?? true,
        announceChecks: j['announceChecks'] as bool? ?? true,
        announceCaptures: j['announceCaptures'] as bool? ?? true,
        announceTime: j['announceTime'] as bool? ?? false,
        announcementStyle: VoiceAnnouncementStyle.values.firstWhere(
          (s) => s.name == j['announcementStyle'],
          orElse: () => VoiceAnnouncementStyle.standard,
        ),
        autoListenOnMyTurn: _readAutoListenOnMyTurn(j),
        confirmPolicy: _readConfirmPolicy(j),
        preferOnDeviceRecognition: j['preferOnDeviceRecognition'] as bool? ?? true,
        blindfoldHideMode: BlindfoldHideMode.values.firstWhere(
          (b) => b.name == j['blindfoldHideMode'],
          orElse: () => BlindfoldHideMode.hidePieces,
        ),
      );
}
