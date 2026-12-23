import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/voice/voice_preferences.dart';
import '../../domain/voice/voice_session_controller.dart';

/// Compact non-obstructive Voice Chess status & control bar shown during active gameplay
/// when Voice Mode or Blindfold Mode is enabled. Uses the existing Deep Blue / Mint / Amber palette.
class VoiceStatusBar extends StatelessWidget {
  final VoiceSessionController controller;
  final VoicePreferences prefs;
  final VoidCallback onToggleListen;
  final VoidCallback? onToggleRevealBoard;
  final VoidCallback onOpenSettings;

  const VoiceStatusBar({
    super.key,
    required this.controller,
    required this.prefs,
    required this.onToggleListen,
    this.onToggleRevealBoard,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final st = controller.state;
        final isListening = st == VoiceSessionState.listening || st == VoiceSessionState.recognizing;
        final isSpeaking = st == VoiceSessionState.speaking;
        final accent = isListening
            ? AscendraColors.mint
            : isSpeaking
                ? AscendraColors.amber
                : controller.hasPendingConfirmation || st == VoiceSessionState.awaitingClarification
                    ? const Color(0xFF1ECAD3)
                    : Theme.of(context).colorScheme.onSurfaceVariant;

        final headline = controller.partialText.isNotEmpty
            ? '"${controller.partialText}"'
            : (controller.statusMessage ??
                (isListening
                    ? 'Listening...'
                    : isSpeaking
                        ? 'Speaking...'
                        : 'Voice ready'));

        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: const Color(0xFF0E1828),
            borderRadius: BorderRadius.circular(AscendraRadii.md),
            border: Border.all(color: accent.withValues(alpha: isListening ? 0.85 : 0.4)),
          ),
          child: Row(
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: onToggleListen,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isListening
                        ? AscendraColors.mint.withValues(alpha: 0.25)
                        : Colors.white.withValues(alpha: 0.08),
                    border: Border.all(color: accent),
                  ),
                  child: Icon(
                    isListening
                        ? Icons.mic
                        : isSpeaking
                            ? Icons.volume_up
                            : Icons.mic_none,
                    size: 17,
                    color: accent,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      headline,
                      maxLines: controller.lastError == null ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFE6ECF5),
                      ),
                    ),
                    if (controller.lastRecognizedText.isNotEmpty && controller.partialText.isEmpty)
                      Text(
                        'Heard: "${controller.lastRecognizedText}"',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10, color: Color(0xFF9FB0C8)),
                      ),
                  ],
                ),
              ),
              if (controller.hasPendingConfirmation) ...[
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(42, 28),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  onPressed: controller.cancelPending,
                  child: const Text('Cancel', style: TextStyle(fontSize: 11, color: AscendraColors.danger)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(52, 28),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    backgroundColor: AscendraColors.mint,
                  ),
                  onPressed: controller.confirmPending,
                  child: const Text('Confirm', style: TextStyle(fontSize: 11, color: Color(0xFF0A141E))),
                ),
              ] else ...[
                if (prefs.mode == VoiceMode.blindfold && onToggleRevealBoard != null)
                  IconButton(
                    tooltip: prefs.boardRevealedTemporarily ? 'Hide Board' : 'Reveal Board',
                    iconSize: 18,
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      prefs.boardRevealedTemporarily ? Icons.visibility_off : Icons.visibility,
                      color: AscendraColors.amber,
                    ),
                    onPressed: onToggleRevealBoard,
                  ),
                IconButton(
                  tooltip: 'Voice Settings',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.tune, color: Color(0xFFB5C4D8)),
                  onPressed: onOpenSettings,
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
