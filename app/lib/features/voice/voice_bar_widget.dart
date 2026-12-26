import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/voice/voice_move_resolver.dart';
import '../../domain/voice/voice_preferences.dart';
import '../../domain/voice/voice_session_controller.dart';

/// Compact, professional Voice Chess control & diagnostics panel.
///
/// - Hidden (0 px reserved) when Voice Chess is OFF.
/// - Always separates: (1) Recognizer heard transcript, (2) Parser interpretation,
///   and (3) Execution status badge (`Executed` / `Clarify` / `Confirm` / `Rejected`).
/// - Deduplicates clarification chips (never repeats `1 · D1`, `2 · D1` when one queen
///   has multiple destinations — shows `1 · Qe2`, `2 · Qf3`, etc.).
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
    final scheme = Theme.of(context).colorScheme;
    final isActive = ctrl != null && ctrl.sessionConsentActive;
    final st = ctrl?.state ?? VoiceSessionState.idle;
    final outcome = ctrl?.lastOutcomeStatus ?? VoiceOutcomeStatus.none;
    final isConfirm = isActive && ctrl.hasPendingConfirmation;
    final isWhichPiece = isActive && !isConfirm && ctrl.pendingClarificationMoves.isNotEmpty;
    final isListening = isActive && st == VoiceSessionState.listening;
    final isBusy = isActive &&
        (st == VoiceSessionState.starting ||
            st == VoiceSessionState.recognizing ||
            st == VoiceSessionState.resolving);
    final isSpeaking = isActive && st == VoiceSessionState.speaking;
    final allSameFrom = isWhichPiece &&
        !ctrl.awaitingPromotion &&
        VoiceMoveResolver.isSameSourceClarification(ctrl.pendingClarificationMoves);

    final Color accent;
    if (isListening || outcome == VoiceOutcomeStatus.executed) {
      accent = AscendraColors.success;
    } else if (isConfirm || isWhichPiece || outcome == VoiceOutcomeStatus.clarification) {
      accent = AscendraColors.warning;
    } else if (outcome == VoiceOutcomeStatus.rejected || outcome == VoiceOutcomeStatus.error) {
      accent = AscendraColors.danger;
    } else if (isSpeaking) {
      accent = AscendraColors.warning;
    } else if (isBusy) {
      accent = scheme.secondary;
    } else {
      accent = scheme.onSurfaceVariant;
    }

    final String statusText;
    if (isConfirm) {
      final mv = ctrl.pendingConfirmMove;
      statusText = mv != null ? 'Confirm ${mv.san}?' : (ctrl.statusMessage ?? 'Confirm?');
    } else if (isWhichPiece) {
      statusText = ctrl.awaitingPromotion
          ? 'Promote to?'
          : (ctrl.statusMessage ?? (allSameFrom ? 'Choose move:' : 'Which piece?'));
    } else if (isListening) {
      statusText = ctrl.partialText.isNotEmpty ? '"${ctrl.partialText}"' : 'Listening…';
    } else if (isBusy) {
      statusText = switch (st) {
        VoiceSessionState.starting => ctrl.statusMessage ?? 'Starting mic…',
        VoiceSessionState.recognizing => ctrl.partialText.isNotEmpty ? '"${ctrl.partialText}"' : 'Listening…',
        _ => 'Resolving…',
      };
    } else if (isSpeaking) {
      statusText = ctrl.statusMessage ?? 'Speaking…';
    } else if (!isActive) {
      statusText = 'Voice ready';
    } else if (ctrl.lastError != null && ctrl.lastError!.isNotEmpty) {
      statusText = ctrl.lastError!;
    } else {
      statusText = st == VoiceSessionState.waitingForOpponent
          ? 'Waiting for opponent'
          : 'Voice ready';
    }

    final String? badgeLabel = isListening
        ? 'LISTENING'
        : isConfirm
            ? 'CONFIRM'
            : isWhichPiece
                ? 'CLARIFY'
                : switch (outcome) {
                    VoiceOutcomeStatus.executed => 'EXECUTED',
                    VoiceOutcomeStatus.rejected => 'REJECTED',
                    VoiceOutcomeStatus.clarification => 'CLARIFY',
                    VoiceOutcomeStatus.confirmation => 'CONFIRM',
                    VoiceOutcomeStatus.error => 'ERROR',
                    _ => null,
                  };

    final heardText = ctrl?.lastRecognizedText ?? '';
    final parsedText = ctrl?.lastInterpretedMove ?? '';
    final showReadout = isActive && (heardText.isNotEmpty || parsedText.isNotEmpty);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          top: BorderSide(color: accent.withValues(alpha: isListening ? 0.8 : 0.4)),
          bottom: BorderSide(color: scheme.outline),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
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
                          : scheme.surfaceContainerHighest,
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
                    color: isListening ? AscendraColors.success : scheme.onSurface,
                  ),
                ),
              ),
              if (badgeLabel != null)
                Container(
                  margin: const EdgeInsets.only(left: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: accent.withValues(alpha: 0.5)),
                  ),
                  child: Text(
                    badgeLabel,
                    style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: accent),
                  ),
                ),
              if (prefs.mode == VoiceMode.blindfold && onToggleRevealBoard != null)
                IconButton(
                  tooltip: prefs.boardRevealedTemporarily ? 'Hide Board' : 'Reveal Board',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                  icon: Icon(
                    prefs.boardRevealedTemporarily ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                    size: 17,
                    color: scheme.secondary,
                  ),
                  onPressed: onToggleRevealBoard,
                ),
              IconButton(
                tooltip: 'Voice Settings',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                icon: Icon(Icons.settings_outlined, size: 17, color: scheme.onSurfaceVariant),
                onPressed: onOpenSettings,
              ),
              IconButton(
                tooltip: 'Turn off Voice Chess',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                icon: Icon(Icons.close, size: 17, color: scheme.onSurfaceVariant),
                onPressed: onMicTap,
              ),
            ],
          ),
          if (isActive)
            Text(
              '${ctrl.activeRecognitionEngineLabel} · Try “knight golf four”',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
            ),
          if (showReadout) ...[
            const SizedBox(height: 3),
            Row(
              children: [
                if (heardText.isNotEmpty)
                  Expanded(
                    child: Text(
                      'Heard: "$heardText"',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
                    ),
                  ),
                if (heardText.isNotEmpty && parsedText.isNotEmpty) const SizedBox(width: 8),
                if (parsedText.isNotEmpty)
                  Flexible(
                    child: Text(
                      'Parsed: $parsedText',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: accent),
                    ),
                  ),
              ],
            ),
          ],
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
                    ),
                    onPressed: ctrl.confirmPending,
                    child: const Text('Confirm', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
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
                        final label = VoiceMoveResolver.clarificationChipLabel(
                          mv,
                          index: index,
                          allSameFrom: allSameFrom,
                          awaitingPromotion: ctrl.awaitingPromotion,
                        );
                        return ActionChip(
                          visualDensity: VisualDensity.compact,
                          backgroundColor: scheme.surfaceContainerHighest,
                          side: BorderSide(color: scheme.primary),
                          label: Text(
                            label,
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurface),
                          ),
                          onPressed: () => ctrl.chooseClarificationCandidate(mv),
                        );
                      }(),
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      backgroundColor: scheme.surfaceContainerHighest,
                      side: const BorderSide(color: AscendraColors.danger),
                      label: const Text(
                        'Cancel',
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
