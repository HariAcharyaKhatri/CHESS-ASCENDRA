import 'dart:collection';
import 'package:audioplayers/audioplayers.dart';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/services.dart';
import '../../domain/services/asset_resolver.dart';

enum AscendraSoundEvent {
  buttonTap,
  pieceMove,
  pieceCapture,
  check,
  castle,
  promotion,
  illegalMove,
  matchFound,
  challengeAccepted,
  lowTimeWarning,
  victory,
  defeat,
  draw,
  armyUnlock,
  relicUpgrade,
  levelUp,
  achievement,
  notification,
}

class AudioSettings {
  final double masterVolume;
  final double musicVolume;
  final double sfxVolume;
  final bool gameplaySoundsEnabled;
  final bool notificationSoundsEnabled;
  final bool hapticsEnabled;
  final String activeSoundPackId;

  const AudioSettings({
    this.masterVolume = 0.8,
    this.musicVolume = 0.35,
    this.sfxVolume = 0.85,
    this.gameplaySoundsEnabled = true,
    this.notificationSoundsEnabled = true,
    this.hapticsEnabled = true,
    this.activeSoundPackId = 'starlight',
  });

  AudioSettings copyWith({
    double? masterVolume,
    double? musicVolume,
    double? sfxVolume,
    bool? gameplaySoundsEnabled,
    bool? notificationSoundsEnabled,
    bool? hapticsEnabled,
    String? activeSoundPackId,
  }) {
    return AudioSettings(
      masterVolume: masterVolume ?? this.masterVolume,
      musicVolume: musicVolume ?? this.musicVolume,
      sfxVolume: sfxVolume ?? this.sfxVolume,
      gameplaySoundsEnabled: gameplaySoundsEnabled ?? this.gameplaySoundsEnabled,
      notificationSoundsEnabled: notificationSoundsEnabled ?? this.notificationSoundsEnabled,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      activeSoundPackId: activeSoundPackId ?? this.activeSoundPackId,
    );
  }

  Map<String, dynamic> toJson() => {
        'masterVolume': masterVolume,
        'musicVolume': musicVolume,
        'sfxVolume': sfxVolume,
        'gameplaySoundsEnabled': gameplaySoundsEnabled,
        'notificationSoundsEnabled': notificationSoundsEnabled,
        'hapticsEnabled': hapticsEnabled,
        'activeSoundPackId': activeSoundPackId,
      };

  factory AudioSettings.fromJson(Map<String, dynamic> j) => AudioSettings(
        masterVolume: (j['masterVolume'] as num?)?.toDouble() ?? 0.8,
        musicVolume: (j['musicVolume'] as num?)?.toDouble() ?? 0.35,
        sfxVolume: (j['sfxVolume'] as num?)?.toDouble() ?? 0.85,
        gameplaySoundsEnabled: j['gameplaySoundsEnabled'] as bool? ?? true,
        notificationSoundsEnabled: j['notificationSoundsEnabled'] as bool? ?? true,
        hapticsEnabled: j['hapticsEnabled'] as bool? ?? true,
        activeSoundPackId: j['activeSoundPackId'] as String? ?? 'standard',
      );
}

class ResolvedMoveSoundPlan {
  final String? audioPlayerAssetKey; // ready for audioplayers AssetSource (no leading assets/)
  final String? cue; // 'K' | 'Q' | 'R' | 'B' | 'N' | 'P' | null (standard WAV)
  final AscendraSoundEvent hapticEvent;
  final String dedupeKey;
  final bool suppressedForCheckmate;

  const ResolvedMoveSoundPlan({
    required this.audioPlayerAssetKey,
    required this.cue,
    required this.hapticEvent,
    required this.dedupeKey,
    this.suppressedForCheckmate = false,
  });
}

/// Centralized audio & haptic controller supporting:
/// - Per-army individual MP3 sound clips from `kingdoms_v1/manifest.json` (`select`, `K`, `Q`, `R`, `B`, `N`, `P`)
/// - Standard WAV fallback & special events in `assets/audio/standard/`
/// - Exact single-`assets/`-prefix stripping for `audioplayers`' `AssetSource`
/// - `(matchId, ply, eventType)` deduplication so local/server/reconnect never replay clips
/// - Priority ordering so check/move clips never mask checkmate
/// - Immediate silence on mute/zero volume, keeping audio strictly off critical move/clock paths
class SoundHapticsService {
  static const int _maxDedupeKeys = 256;
  static AudioPlayer? _player;
  static final LinkedHashSet<String> _recentEventKeys = LinkedHashSet<String>();

  /// Optional test hook allowing unit tests to inspect exact `AssetSource` keys and volume
  /// without touching Android native audio channels.
  static void Function(String assetKey, double volume)? debugPlayHook;

  static String cueForRole(Role role) => switch (role) {
        Role.king => 'K',
        Role.queen => 'Q',
        Role.rook => 'R',
        Role.bishop => 'B',
        Role.knight => 'N',
        Role.pawn => 'P',
      };

  static String? _fileFor(AscendraSoundEvent event) => switch (event) {
        AscendraSoundEvent.pieceMove => 'move.wav',
        AscendraSoundEvent.pieceCapture => 'capture.wav',
        AscendraSoundEvent.check => 'check.wav',
        AscendraSoundEvent.castle => 'castle.wav',
        AscendraSoundEvent.promotion => 'promote.wav',
        AscendraSoundEvent.illegalMove => 'illegal.wav',
        AscendraSoundEvent.matchFound || AscendraSoundEvent.challengeAccepted => 'match_found.wav',
        AscendraSoundEvent.lowTimeWarning => 'low_time.wav',
        AscendraSoundEvent.victory => 'victory.wav',
        AscendraSoundEvent.defeat => 'defeat.wav',
        AscendraSoundEvent.draw => 'draw.wav',
        AscendraSoundEvent.armyUnlock ||
        AscendraSoundEvent.levelUp ||
        AscendraSoundEvent.achievement =>
          'unlock.wav',
        AscendraSoundEvent.relicUpgrade => 'relic_upgrade.wav',
        AscendraSoundEvent.notification => 'match_found.wav',
        AscendraSoundEvent.buttonTap => null,
      };

  static bool _markDedupe(String key) {
    if (_recentEventKeys.contains(key)) return false;
    _recentEventKeys.add(key);
    while (_recentEventKeys.length > _maxDedupeKeys) {
      _recentEventKeys.remove(_recentEventKeys.first);
    }
    return true;
  }

  static void clearDedupeCacheForTest() {
    _recentEventKeys.clear();
  }

  /// Pure planner enforcing all sound mapping and priority rules from ANTIGRAVITY.md §5.
  static ResolvedMoveSoundPlan resolveMoveSoundPlan({
    required PieceAssetResolver resolver,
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
    final eventType = isCheckmate ? 'checkmate' : (isCheck ? 'check' : 'move');
    final dedupeKey = '$matchId:$ply:$eventType';

    // Checkmate special event cue is played by the game-over handler so nothing masks it.
    if (isCheckmate) {
      return ResolvedMoveSoundPlan(
        audioPlayerAssetKey: null,
        cue: null,
        hapticEvent: AscendraSoundEvent.check,
        dedupeKey: dedupeKey,
        suppressedForCheckmate: true,
      );
    }

    final haptic = isCheck
        ? AscendraSoundEvent.check
        : isCastle
            ? AscendraSoundEvent.castle
            : isPromotion
                ? AscendraSoundEvent.promotion
                : isCapture
                    ? AscendraSoundEvent.pieceCapture
                    : AscendraSoundEvent.pieceMove;

    // Special event cue: check takes priority over regular move clip (no stacking).
    if (isCheck) {
      return ResolvedMoveSoundPlan(
        audioPlayerAssetKey: 'audio/standard/check.wav',
        cue: null,
        hapticEvent: haptic,
        dedupeKey: dedupeKey,
      );
    }

    // Castling -> K once; Promotion -> P (subsequent moves use promoted role); Capture/EP -> moving piece.
    final effectiveRole = isCastle
        ? Role.king
        : isPromotion
            ? Role.pawn
            : movingRoleBeforeMove;
    final cue = cueForRole(effectiveRole);

    final packClip = armyId == 'standard' ? null : resolver.resolveSoundClip(armyId, cue);
    if (packClip != null) {
      return ResolvedMoveSoundPlan(
        audioPlayerAssetKey: PieceAssetResolver.toAudioPlayersAssetKey(packClip),
        cue: cue,
        hapticEvent: haptic,
        dedupeKey: dedupeKey,
      );
    }

    // Fallback to standard WAV when army is 'standard' or clip is missing/corrupt.
    final fallbackFile = isCastle
        ? 'castle.wav'
        : isPromotion
            ? 'promote.wav'
            : isCapture
                ? 'capture.wav'
                : 'move.wav';
    return ResolvedMoveSoundPlan(
      audioPlayerAssetKey: 'audio/standard/$fallbackFile',
      cue: null,
      hapticEvent: haptic,
      dedupeKey: dedupeKey,
    );
  }

  static Future<void> _playAssetKey(String assetKey, double volume) async {
    if (debugPlayHook != null) {
      debugPlayHook!(assetKey, volume);
      return;
    }
    try {
      _player ??= AudioPlayer();
      await _player!.setVolume(volume);
      await _player!.play(AssetSource(assetKey));
    } catch (_) {
      // Safe no-op in headless tests or if audio device unavailable.
    }
  }

  static Future<void> stopAll() async {
    try {
      await _player?.stop();
    } catch (_) {}
  }

  static Future<void> _fireHaptic(AscendraSoundEvent event, AudioSettings settings) async {
    if (!settings.hapticsEnabled) return;
    try {
      switch (event) {
        case AscendraSoundEvent.pieceMove:
          await HapticFeedback.selectionClick();
        case AscendraSoundEvent.pieceCapture:
        case AscendraSoundEvent.castle:
        case AscendraSoundEvent.promotion:
          await HapticFeedback.lightImpact();
        case AscendraSoundEvent.check:
        case AscendraSoundEvent.victory:
        case AscendraSoundEvent.armyUnlock:
        case AscendraSoundEvent.relicUpgrade:
        case AscendraSoundEvent.levelUp:
        case AscendraSoundEvent.achievement:
          await HapticFeedback.mediumImpact();
        case AscendraSoundEvent.illegalMove:
        case AscendraSoundEvent.lowTimeWarning:
          await HapticFeedback.heavyImpact();
        default:
          break;
      }
    } catch (_) {}
  }

  /// Plays the moving piece's official army MP3 (or fallback WAV) once per `(matchId, ply, eventType)`.
  static Future<void> playMoveCue({
    required PieceAssetResolver resolver,
    required AudioSettings settings,
    required String matchId,
    required int ply,
    required String armyId,
    required Role movingRoleBeforeMove,
    required bool isCapture,
    required bool isCastle,
    required bool isPromotion,
    required bool isCheck,
    required bool isCheckmate,
  }) async {
    final plan = resolveMoveSoundPlan(
      resolver: resolver,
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

    if (!_markDedupe(plan.dedupeKey)) return;
    await _fireHaptic(plan.hapticEvent, settings);

    if (plan.suppressedForCheckmate || plan.audioPlayerAssetKey == null) return;
    final effectiveSfx = (settings.masterVolume * settings.sfxVolume).clamp(0.0, 1.0);
    if (!settings.gameplaySoundsEnabled || effectiveSfx <= 0.01) return;

    await _playAssetKey(plan.audioPlayerAssetKey!, effectiveSfx);
  }

  /// Plays an explicit army cue (`select`, `K`, `Q`, `R`, `B`, `N`, `P`) on intentional user action
  /// (army selection, challenge preview open, or Listen button). Never call from `build()` or scroll!
  static Future<bool> playArmyClip({
    required PieceAssetResolver resolver,
    required AudioSettings settings,
    required String armyId,
    required String cue,
  }) async {
    final effectiveSfx = (settings.masterVolume * settings.sfxVolume).clamp(0.0, 1.0);
    if (!settings.gameplaySoundsEnabled || effectiveSfx <= 0.01) return false;

    final fullPath = armyId == 'standard' ? null : resolver.resolveSoundClip(armyId, cue);
    if (fullPath != null) {
      await _playAssetKey(PieceAssetResolver.toAudioPlayersAssetKey(fullPath), effectiveSfx);
      return true;
    }
    if (cue == 'select') {
      await _playAssetKey('audio/standard/match_found.wav', effectiveSfx);
      return true;
    }
    return false;
  }

  static Future<void> trigger(
    AscendraSoundEvent event,
    AudioSettings settings, {
    String? dedupeKey,
  }) async {
    if (dedupeKey != null && !_markDedupe(dedupeKey)) return;
    await _fireHaptic(event, settings);

    final effectiveSfx = (settings.masterVolume * settings.sfxVolume).clamp(0.0, 1.0);
    if (effectiveSfx <= 0.01) return;

    final isNotif = event == AscendraSoundEvent.notification ||
        event == AscendraSoundEvent.achievement ||
        event == AscendraSoundEvent.matchFound;
    if (isNotif && !settings.notificationSoundsEnabled) return;
    if (!isNotif && !settings.gameplaySoundsEnabled) return;

    if (event == AscendraSoundEvent.buttonTap) {
      try {
        await SystemSound.play(SystemSoundType.click);
      } catch (_) {}
      return;
    }

    final file = _fileFor(event);
    if (file == null) return;
    await _playAssetKey('audio/standard/$file', effectiveSfx);
  }
}
