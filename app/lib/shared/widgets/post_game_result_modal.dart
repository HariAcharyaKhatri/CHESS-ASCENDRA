import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';

class PostGameResultData {
  final String title; // Victory / Defeat / Draw
  final String score; // 1-0 / 0-1 / 1/2-1/2
  final String terminationReason;
  final String matchClassification;
  final String whiteName;
  final String blackName;
  final String whiteFlag;
  final String blackFlag;
  final bool opponentIsAi;
  final String? ratingLabel;
  final String? rewardSummary;
  final String? openingName;
  final int totalMoves;
  final String? durationText;
  final String pgn;
  final String? extraUnlockedBanner;

  const PostGameResultData({
    required this.title,
    required this.score,
    required this.terminationReason,
    required this.matchClassification,
    required this.whiteName,
    required this.blackName,
    this.whiteFlag = '🏳️',
    this.blackFlag = '🏳️',
    this.opponentIsAi = false,
    this.ratingLabel,
    this.rewardSummary,
    this.openingName,
    required this.totalMoves,
    this.durationText,
    required this.pgn,
    this.extraUnlockedBanner,
  });
}

/// Compact, Chess.com-inspired original Chess Ascendra post-game result sheet.
/// Dismissible to inspect the final chessboard, and exposes all key actions cleanly.
Future<void> showPostGameResultModal(
  BuildContext context, {
  required PostGameResultData data,
  required VoidCallback onGameReview,
  required VoidCallback onRematch,
  required VoidCallback onNewGame,
  required VoidCallback onReturnHome,
  VoidCallback? onViewOpponentProfile,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(data.title, style: AscendraTheme.serifStyle(ctx, fontSize: 24)),
                        Text(
                          data.terminationReason,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${data.score} • ${data.matchClassification}',
                          style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  if (data.opponentIsAi)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AscendraColors.mint.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AscendraColors.mint.withValues(alpha: 0.5)),
                      ),
                      child: const Text('AI', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AscendraColors.mint)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: Text('${data.whiteFlag} ${data.whiteName}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('vs', style: TextStyle(color: Colors.grey))),
                  Expanded(child: Text('${data.blackFlag} ${data.blackName}', textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _MiniMeta('Moves: ${data.totalMoves}'),
                  if (data.durationText != null) _MiniMeta(data.durationText!),
                  if (data.openingName != null && data.openingName!.isNotEmpty) _MiniMeta(data.openingName!),
                  if (data.ratingLabel != null) _MiniMeta(data.ratingLabel!),
                ],
              ),
              if (data.rewardSummary != null && data.rewardSummary!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(data.rewardSummary!, style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
              ],
              if (data.extraUnlockedBanner != null && data.extraUnlockedBanner!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AscendraColors.gold.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AscendraColors.gold.withValues(alpha: 0.5)),
                  ),
                  child: Text(data.extraUnlockedBanner!, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: AscendraColors.gold)),
                ),
              ],
              const SizedBox(height: 14),
              ElevatedButton.icon(
                icon: const Icon(Icons.auto_graph),
                label: const Text('Game Review'),
                onPressed: () {
                  Navigator.pop(ctx);
                  onGameReview();
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('Rematch'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        onRematch();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.add_circle_outline, size: 18),
                      label: const Text('New Game'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        onNewGame();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.spaceEvenly,
                spacing: 4,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Copy PGN'),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: data.pgn));
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(content: Text('PGN copied to clipboard')),
                      );
                    },
                  ),
                  if (onViewOpponentProfile != null)
                    TextButton.icon(
                      icon: const Icon(Icons.person_outline, size: 16),
                      label: const Text('Opponent'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        onViewOpponentProfile();
                      },
                    ),
                  TextButton.icon(
                    icon: const Icon(Icons.home_outlined, size: 16),
                    label: const Text('Home'),
                    onPressed: () {
                      Navigator.pop(ctx);
                      onReturnHome();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _MiniMeta extends StatelessWidget {
  final String text;
  const _MiniMeta(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(text, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
    );
  }
}
