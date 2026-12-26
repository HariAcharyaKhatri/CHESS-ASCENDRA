import '../models/bot_model.dart';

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
}

enum BlindfoldHideMode {
  hidePieces,
  hideBoard,
}

enum VoiceRecognitionEngine {
  vosk,
  android,
}

/// Phase 3 canonical Voice Chess time-control eligibility rule:
/// strictly initial base time > 10 minutes (> 600s) OR untimed (<= 0s).
/// Remaining clock falling below 10 min mid-game NEVER disables an eligible game.
bool isVoiceEligibleTimeControl(TimeControlPreset timeControl) =>
    timeControl.initialSeconds <= 0 || timeControl.initialSeconds > 600;

bool isVoiceEligibleInitialSeconds(int initialBaseTimeSeconds) =>
    initialBaseTimeSeconds <= 0 || initialBaseTimeSeconds > 600;

/// Complete persisted preferences for Voice Chess and Blindfold Chess.
///
/// NOTE (Phase 3): Persisted preferences NEVER grant active microphone consent!
/// Every new game, rematch, restart, navigation, or foreground resume starts with
/// the microphone OFF, recognition OFF, and voice TTS silent until the user
/// explicitly taps the microphone button in an eligible game.
class VoicePreferences {
  final VoiceMode mode;
  final VoiceRecognitionEngine recognitionEngine;
  final String language; // English locale: en-IN or en-US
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
    this.announceOpponentMoves = false,
    this.announceChecks = false,
    this.announceCaptures = false,
    this.announceTime = false,
    this.announcementStyle = VoiceAnnouncementStyle.standard,
    this.autoListenOnMyTurn = false,
    this.confirmPolicy = VoiceConfirmPolicy.uncertainOnly,
    this.preferOnDeviceRecognition = true,
    this.blindfoldHideMode = BlindfoldHideMode.hidePieces,
    this.boardRevealedTemporarily = false,
  });

  bool get isVoiceEnabled => mode != VoiceMode.off;
  bool get isBlindfold => mode == VoiceMode.blindfold && !boardRevealedTemporarily;
  bool get isHandsFree => mode == VoiceMode.handsFree || mode == VoiceMode.blindfold;
  bool get usesVosk => recognitionEngine == VoiceRecognitionEngine.vosk;

  static String _englishLocale(Object? requested) => requested == 'en-US' ? 'en-US' : 'en-IN';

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
      language: _englishLocale(language ?? this.language),
      voiceName: clearVoiceName || (language != null && language != this.language) ? null : (voiceName ?? this.voiceName),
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
        'language': _englishLocale(language),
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
        'autoListenVersion': 3,
        'autoListenOnMyTurn': autoListenOnMyTurn,
        'confirmPolicyVersion': 3,
        'confirmPolicy': confirmPolicy.name,
        'voiceSpeechDefaultsVersion': 3,
        'preferOnDeviceRecognition': preferOnDeviceRecognition,
        'blindfoldHideMode': blindfoldHideMode.name,
      };

  static bool _readAutoListenOnMyTurn(Map<String, dynamic> json) {
    final ver = (json['autoListenVersion'] as num?)?.toInt() ?? 0;
    if (ver < 3) return false;
    return json['autoListenOnMyTurn'] as bool? ?? false;
  }

  static bool _readAnnouncementFlag(Map<String, dynamic> json, String key) {
    // Phase 3: Legacy saves defaulted opponent/check/capture announcements to true.
    // Reset once on upgrade so Voice TTS is strictly silent until explicitly enabled.
    final ver = (json['voiceSpeechDefaultsVersion'] as num?)?.toInt() ?? 0;
    if (ver < 3) return false;
    return json[key] as bool? ?? false;
  }

  static VoiceConfirmPolicy _readConfirmPolicy(Map<String, dynamic> json) {
    final saved = json['confirmPolicy'];
    return VoiceConfirmPolicy.values.firstWhere(
      (policy) => policy.name == saved,
      orElse: () => VoiceConfirmPolicy.uncertainOnly,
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
        language: _englishLocale(j['language']),
        voiceName: j['language'] == 'en-IN' || j['language'] == 'en-US' ? j['voiceName'] as String? : null,
        speakingSpeed: (j['speakingSpeed'] as num?)?.toDouble() ?? 1.0,
        pitch: (j['pitch'] as num?)?.toDouble() ?? 1.0,
        volume: (j['volume'] as num?)?.toDouble() ?? 0.9,
        announceMyMoves: _readAnnouncementFlag(j, 'announceMyMoves'),
        announceOpponentMoves: _readAnnouncementFlag(j, 'announceOpponentMoves'),
        announceChecks: _readAnnouncementFlag(j, 'announceChecks'),
        announceCaptures: _readAnnouncementFlag(j, 'announceCaptures'),
        announceTime: _readAnnouncementFlag(j, 'announceTime'),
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
