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
  final ValueChanged<VoiceMode>? onSelectMode;
  final VoidCallback onOpenSettings;
  final VoidCallback? onClose;

  const VoiceStatusBar({
    super.key,
    required this.controller,
    required this.prefs,
    required this.onToggleListen,
    this.onToggleRevealBoard,
    this.onSelectMode,
    required this.onOpenSettings,
    this.onClose,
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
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
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.tune, color: Color(0xFFB5C4D8)),
                      onPressed: onOpenSettings,
                    ),
                    if (onClose != null)
                      IconButton(
                        tooltip: 'Close Voice Chess',
                        iconSize: 18,
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                        padding: EdgeInsets.zero,
                        icon: const Icon(Icons.close, color: Color(0xFFB5C4D8)),
                        onPressed: onClose,
                      ),
                  ],
                ],
              ),
              if (onSelectMode != null) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    _QuickModePill(
                      label: 'Hands-Free',
                      selected: prefs.mode == VoiceMode.handsFree && prefs.autoListenOnMyTurn,
                      onTap: () => onSelectMode!(VoiceMode.handsFree),
                    ),
                    const SizedBox(width: 6),
                    _QuickModePill(
                      label: 'Tap',
                      selected: prefs.mode == VoiceMode.tapToSpeak,
                      onTap: () => onSelectMode!(VoiceMode.tapToSpeak),
                    ),
                    const SizedBox(width: 6),
                    _QuickModePill(
                      label: 'Blindfold',
                      selected: prefs.mode == VoiceMode.blindfold,
                      onTap: () => onSelectMode!(VoiceMode.blindfold),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _QuickModePill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _QuickModePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(
          color: selected
              ? AscendraColors.mint.withValues(alpha: 0.2)
              : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? AscendraColors.mint
                : Colors.white.withValues(alpha: 0.14),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? AscendraColors.mint : const Color(0xFFB5C4D8),
          ),
        ),
      ),
    );
  }
}
