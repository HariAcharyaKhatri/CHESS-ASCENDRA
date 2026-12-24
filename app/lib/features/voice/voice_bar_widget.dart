import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/voice/voice_move_resolver.dart';
import '../../domain/voice/voice_preferences.dart';
import '../../domain/voice/voice_session_controller.dart';

/// Fixed-height voice control panel rendered between the player's bar and toolbar
/// on both local and online gameplay screens.
///
/// Features a 72dp mic button, 15-20sp text, >=48dp action buttons, and four
/// clear states: ready, speak now, confirm, and which piece.
/// Mode choices live in Voice Settings.
class VoiceControlPanel extends StatelessWidget {
  static const double panelHeight = 112.0;
  static const double micButtonSize = 72.0;
  static const double minActionButtonHeight = 48.0;

  final VoiceSessionController? controller;
  final VoicePreferences prefs;
  final VoidCallback onMicTap;
  final VoidCallback onOpenSettings;
  final VoidCallback? onToggleRevealBoard;

  const VoiceControlPanel({
    super.key,
    required this.controller,
    required this.prefs,
    required this.onMicTap,
    required this.onOpenSettings,
    this.onToggleRevealBoard,
  });

  @override
  Widget build(BuildContext context) {
    final ctrl = controller;
    if (ctrl == null) {
      return _buildPanel(context, null);
    }
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) => _buildPanel(context, ctrl),
    );
  }

  Widget _buildPanel(BuildContext context, VoiceSessionController? ctrl) {
    final isOff = !prefs.isVoiceEnabled || ctrl == null;
    final st = ctrl?.state ?? VoiceSessionState.idle;
    final isConfirm = !isOff && ctrl.hasPendingConfirmation;
    final isWhichPiece = !isOff && !isConfirm && ctrl.pendingClarificationMoves.isNotEmpty;
    final isSpeakNow = !isOff && st == VoiceSessionState.listening;
    final isStartingOrActive = !isOff &&
        (st == VoiceSessionState.starting ||
            st == VoiceSessionState.listening ||
            st == VoiceSessionState.recognizing ||
            st == VoiceSessionState.resolving);
    final isSpeaking = !isOff && st == VoiceSessionState.speaking;

    const cyan = Color(0xFF1ECAD3);
    final Color accent;
    if (isSpeakNow) {
      accent = AscendraColors.mint;
    } else if (isConfirm || isWhichPiece) {
      accent = cyan;
    } else if (isSpeaking) {
      accent = AscendraColors.amber;
    } else if (isStartingOrActive) {
      accent = AscendraColors.gold;
    } else {
      accent = const Color(0xFF9FB0C8);
    }

    final String headline;
    if (isConfirm) {
      final mv = ctrl.pendingConfirmMove;
      headline = mv != null
          ? 'Confirm ${mv.san}?'
          : (ctrl.statusMessage ?? 'Confirm?');
    } else if (isWhichPiece) {
      headline = ctrl.awaitingPromotion ? 'Promote to?' : 'Which piece?';
    } else if (isSpeakNow) {
      headline = 'Speak now';
    } else if (isStartingOrActive) {
      headline = switch (st) {
        VoiceSessionState.starting => ctrl.statusMessage ?? 'Starting mic…',
        VoiceSessionState.recognizing => 'Hearing speech…',
        _ => 'Checking move…',
      };
    } else if (isSpeaking) {
      headline = 'Speaking…';
    } else if (isOff) {
      headline = 'Voice ready';
    } else {
      headline = ctrl.lastError ?? ctrl.statusMessage ?? 'Tap mic to speak';
    }

    final String subline;
    if (isOff) {
      subline = 'Tap mic for Tap to Speak';
    } else if (isSpeakNow) {
      subline = ctrl.partialText.isNotEmpty ? '"${ctrl.partialText}"' : 'Say your chess move';
    } else if (ctrl.partialText.isNotEmpty) {
      subline = '"${ctrl.partialText}"';
    } else if (ctrl.lastRecognizedText.isNotEmpty) {
      subline = 'Heard: "${ctrl.lastRecognizedText}"';
    } else {
      subline = st == VoiceSessionState.waitingForOpponent
          ? 'Waiting for opponent'
          : 'Tap mic to speak';
    }

    return Container(
      height: panelHeight,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF0E1828),
        border: Border(
          top: BorderSide(color: accent.withValues(alpha: isSpeakNow ? 0.85 : 0.35)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onMicTap,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: micButtonSize,
                height: micButtonSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSpeakNow
                      ? AscendraColors.mint.withValues(alpha: 0.24)
                      : isStartingOrActive
                          ? AscendraColors.gold.withValues(alpha: 0.16)
                          : Colors.white.withValues(alpha: 0.08),
                  border: Border.all(
                    color: accent,
                    width: isSpeakNow ? 3.0 : 2.0,
                  ),
                ),
                child: Icon(
                  isSpeakNow
                      ? Icons.mic
                      : isSpeaking
                          ? Icons.volume_up
                          : isStartingOrActive
                              ? Icons.hearing
                              : Icons.mic_none,
                  size: 32,
                  color: accent,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        headline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: isSpeakNow ? 19.0 : 16.5,
                          fontWeight: FontWeight.w800,
                          color: isSpeakNow ? AscendraColors.mint : const Color(0xFFF0F4FA),
                        ),
                      ),
                    ),
                    if (prefs.mode == VoiceMode.blindfold && onToggleRevealBoard != null)
                      IconButton(
                        tooltip: prefs.boardRevealedTemporarily ? 'Hide Board' : 'Reveal Board',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                        icon: Icon(
                          prefs.boardRevealedTemporarily ? Icons.visibility_off : Icons.visibility,
                          size: 20,
                          color: AscendraColors.amber,
                        ),
                        onPressed: onToggleRevealBoard,
                      ),
                    IconButton(
                      tooltip: 'Voice Settings',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                      icon: const Icon(Icons.settings_outlined, size: 20, color: Color(0xFFB5C4D8)),
                      onPressed: onOpenSettings,
                    ),
                  ],
                ),
                if (isConfirm) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, minActionButtonHeight),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            side: const BorderSide(color: AscendraColors.danger),
                          ),
                          onPressed: ctrl.cancelPending,
                          child: const Text(
                            'Cancel',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: AscendraColors.danger,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(0, minActionButtonHeight),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            backgroundColor: AscendraColors.mint,
                          ),
                          onPressed: ctrl.confirmPending,
                          child: const Text(
                            'Confirm',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0A141E),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ] else if (isWhichPiece) ...[
                  const SizedBox(height: 6),
                  SizedBox(
                    height: minActionButtonHeight,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: ctrl.pendingClarificationMoves.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (context, index) {
                        final ResolvedVoiceMove mv = ctrl.pendingClarificationMoves[index];
                        final label = ctrl.awaitingPromotion && mv.promotion != null
                            ? '${index + 1} · ${mv.promotion!.name[0].toUpperCase()}${mv.promotion!.name.substring(1)}'
                            : '${index + 1} · ${mv.from.name.toUpperCase()}';
                        return ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(68, minActionButtonHeight),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            backgroundColor: cyan.withValues(alpha: 0.22),
                            side: const BorderSide(color: cyan),
                          ),
                          onPressed: () => ctrl.chooseClarificationCandidate(mv),
                          child: Text(
                            label,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFF0F4FA),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: 4),
                  Text(
                    subline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15.0,
                      color: Color(0xFFB5C4D8),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
