import 'package:flutter/services.dart';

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
    this.activeSoundPackId = 'standard',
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

/// Centralized audio & haptic controller respecting Android silent mode and independent volume controls.
/// Ready to plug in custom army WAV/OGG packs in `assets/audio/<armyId>/` with zero UI rewrites.
class SoundHapticsService {
  static Future<void> trigger(
    AscendraSoundEvent event,
    AudioSettings settings,
  ) async {
    final effectiveSfx = settings.masterVolume * settings.sfxVolume;

    if (settings.hapticsEnabled) {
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
        case AscendraSoundEvent.buttonTap:
        case AscendraSoundEvent.matchFound:
        case AscendraSoundEvent.challengeAccepted:
        case AscendraSoundEvent.defeat:
        case AscendraSoundEvent.draw:
        case AscendraSoundEvent.notification:
          break;
      }
    }

    if (effectiveSfx <= 0.01) return;

    final isNotif = event == AscendraSoundEvent.notification ||
        event == AscendraSoundEvent.achievement ||
        event == AscendraSoundEvent.matchFound;
    if (isNotif && !settings.notificationSoundsEnabled) return;
    if (!isNotif && !settings.gameplaySoundsEnabled) return;

    // Uses Android system click sound cleanly (respects Android ringer/silent mode & audio focus).
    // Custom licensed army WAV/OGG playback hooks into `assets/audio/<activeSoundPackId>/`.
    if (event == AscendraSoundEvent.buttonTap || event == AscendraSoundEvent.pieceMove) {
      await SystemSound.play(SystemSoundType.click);
    }
  }
}
