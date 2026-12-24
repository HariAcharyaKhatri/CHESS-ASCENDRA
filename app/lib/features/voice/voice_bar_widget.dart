import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/voice/voice_move_resolver.dart';
import '../../domain/voice/voice_preferences.dart';
import '../../domain/voice/voice_session_controller.dart';

/// Compact, professional Phase 3 Voice Chess status strip.
///
/// - Shown ONLY when the user has explicitly activated Voice Chess on an eligible game
///   (`isUntimed || initialBaseTimeSeconds > 600`).
/// - Completely hidden (0 px reserved) when Voice Chess is OFF.
/// - Displays recognition state, heard phrase, compact clarification chips (supports >2
///   candidates with clean horizontal wrap/scroll), Settings gear, and explicit Mic-Off button.
class VoiceControlPanel extends StatelessWidget {
  static const double panelHeight = 56.0;
  static const double minActionButtonHeight = 36.0;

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
      return _buildStrip(context, null);
    }
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) => _buildStrip(context, ctrl),
    );
  }

  Widget _buildStrip(BuildContext context, VoiceSessionController? ctrl) {
    final isActive = ctrl != null && ctrl.sessionConsentActive;
    final st = ctrl?.state ?? VoiceSessionState.idle;
    final isConfirm = isActive && ctrl.hasPendingConfirmation;
    final isWhichPiece = isActive && !isConfirm && ctrl.pendingClarificationMoves.isNotEmpty;
    final isListening = isActive && st == VoiceSessionState.listening;
    final isBusy = isActive &&
        (st == VoiceSessionState.starting ||
            st == VoiceSessionState.recognizing ||
            st == VoiceSessionState.resolving);
    final isSpeaking = isActive && st == VoiceSessionState.speaking;

    final Color accent;
    if (isListening) {
      accent = AscendraColors.success;
    } else if (isConfirm || isWhichPiece) {
      accent = AscendraColors.sage;
    } else if (isSpeaking) {
      accent = AscendraColors.warning;
    } else if (isBusy) {
      accent = AscendraColors.gold;
    } else {
      accent = AscendraColors.slate;
    }

    final String statusText;
    if (isConfirm) {
      final mv = ctrl.pendingConfirmMove;
      statusText = mv != null ? 'Confirm ${mv.san}?' : (ctrl.statusMessage ?? 'Confirm?');
    } else if (isWhichPiece) {
      statusText = ctrl.awaitingPromotion
          ? 'Promote to?'
          : (ctrl.statusMessage ?? 'Which piece?');
    } else if (isListening) {
      statusText = ctrl.partialText.isNotEmpty ? 'Heard: "${ctrl.partialText}"' : 'Listening…';
    } else if (isBusy) {
      statusText = switch (st) {
        VoiceSessionState.starting => ctrl.statusMessage ?? 'Starting mic…',
        VoiceSessionState.recognizing => ctrl.partialText.isNotEmpty ? '"${ctrl.partialText}"' : 'Processing…',
        _ => 'Processing…',
      };
    } else if (isSpeaking) {
      statusText = ctrl.statusMessage ?? 'Speaking…';
    } else if (!isActive) {
      statusText = 'Voice ready';
    } else if (ctrl.lastError != null && ctrl.lastError!.isNotEmpty) {
      statusText = ctrl.lastError!;
    } else if (ctrl.lastRecognizedText.isNotEmpty) {
      statusText = 'Heard: ${ctrl.lastRecognizedText}';
    } else {
      statusText = st == VoiceSessionState.waitingForOpponent
          ? 'Hands-Free · Waiting'
          : 'Voice ready';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AscendraColors.surfaceDark,
        border: Border(
          top: BorderSide(color: accent.withValues(alpha: isListening ? 0.75 : 0.35)),
          bottom: const BorderSide(color: AscendraColors.borderDark),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Semantics(
                button: true,
                label: isActive ? 'Turn microphone off' : 'Activate voice chess',
                child: InkWell(
                  borderRadius: BorderRadius.circular(AscendraRadii.pill),
                  onTap: onMicTap,
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isListening
                          ? AscendraColors.success.withValues(alpha: 0.2)
                          : AscendraColors.cardElevatedDark,
                      border: Border.all(color: accent, width: 1.5),
                    ),
                    child: Icon(
                      isListening
                          ? Icons.mic
                          : isSpeaking
                              ? Icons.volume_up_rounded
                              : isBusy
                                  ? Icons.hearing
                                  : isActive
                                      ? Icons.mic_none
                                      : Icons.mic_off_outlined,
                      size: 18,
                      color: accent,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: isListening || isConfirm || isWhichPiece ? FontWeight.w700 : FontWeight.w600,
                    color: isListening ? AscendraColors.success : AscendraColors.ivory,
                  ),
                ),
              ),
              if (prefs.mode == VoiceMode.blindfold && onToggleRevealBoard != null)
                IconButton(
                  tooltip: prefs.boardRevealedTemporarily ? 'Hide Board' : 'Reveal Board',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  icon: Icon(
                    prefs.boardRevealedTemporarily ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                    size: 18,
                    color: AscendraColors.amber,
                  ),
                  onPressed: onToggleRevealBoard,
                ),
              IconButton(
                tooltip: 'Voice Settings',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                icon: const Icon(Icons.settings_outlined, size: 18, color: AscendraColors.slate),
                onPressed: onOpenSettings,
              ),
              IconButton(
                tooltip: 'Turn off Voice Chess',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                icon: const Icon(Icons.close, size: 18, color: AscendraColors.slate),
                onPressed: onMicTap,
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
                    child: const Text('Cancel', style: TextStyle(fontSize: 12.5, color: AscendraColors.danger)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size(0, minActionButtonHeight),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      backgroundColor: AscendraColors.sageButton,
                    ),
                    onPressed: ctrl.confirmPending,
                    child: const Text('Confirm', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AscendraColors.ivory)),
                  ),
                ),
              ],
            ),
          ] else if (isWhichPiece) ...[
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 82),
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (int index = 0; index < ctrl.pendingClarificationMoves.length; index++)
                      () {
                        final ResolvedVoiceMove mv = ctrl.pendingClarificationMoves[index];
                        final label = ctrl.awaitingPromotion && mv.promotion != null
                            ? '${index + 1} · ${mv.promotion!.name[0].toUpperCase()}${mv.promotion!.name.substring(1)}'
                            : (mv.isCastle
                                ? (mv.isCastleQueenside ? '${index + 1} · O-O-O' : '${index + 1} · O-O')
                                : '${index + 1} · ${mv.from.name.toUpperCase()}');
                        return ActionChip(
                          visualDensity: VisualDensity.compact,
                          backgroundColor: AscendraColors.cardElevatedDark,
                          side: const BorderSide(color: AscendraColors.sage),
                          label: Text(
                            label,
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AscendraColors.ivory),
                          ),
                          onPressed: () => ctrl.chooseClarificationCandidate(mv),
                        );
                      }(),
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: AscendraColors.cardElevatedDark,
                      side: const BorderSide(color: AscendraColors.danger),
                      label: const Text(
                        'Cancel Selection',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AscendraColors.danger),
                      ),
                      onPressed: () => ctrl.cancelSelectionAndResume(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
