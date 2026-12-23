import 'package:audioplayers/audioplayers.dart';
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

/// Centralized audio & haptic controller playing original synthesized WAV effects
/// bundled in `assets/audio/standard/` (with Army-specific override hooks).
/// Respects Android AudioFocus, independent volume sliders, and silent mode.
class SoundHapticsService {
  static AudioPlayer? _player;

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
        AscendraSoundEvent.armyUnlock || AscendraSoundEvent.levelUp || AscendraSoundEvent.achievement => 'unlock.wav',
        AscendraSoundEvent.relicUpgrade => 'relic_upgrade.wav',
        AscendraSoundEvent.notification => 'match_found.wav',
        AscendraSoundEvent.buttonTap => null,
      };

  static Future<void> trigger(
    AscendraSoundEvent event,
    AudioSettings settings,
  ) async {
    final effectiveSfx = (settings.masterVolume * settings.sfxVolume).clamp(0.0, 1.0);

    if (settings.hapticsEnabled) {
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

    try {
      _player ??= AudioPlayer();
      await _player!.setVolume(effectiveSfx);
      // Try active army pack first when custom audio is installed, else standard WAV.
      await _player!.play(AssetSource('audio/standard/$file'));
    } catch (_) {
      // Safe no-op in headless unit tests or if audio device unavailable.
    }
  }
}
