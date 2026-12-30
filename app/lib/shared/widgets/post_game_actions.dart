import 'package:material_ui/material_ui.dart';

/// One action style on finished games, replay and analysis.
class GameActionButton extends StatelessWidget {
  final String label;
  final String? tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool emphasized;
  const GameActionButton({
    super.key, required this.label, required this.icon, this.tooltip,
    this.onPressed, this.emphasized = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = TextButton.styleFrom(
      foregroundColor: emphasized ? scheme.onPrimary : scheme.onSurfaceVariant,
      backgroundColor: emphasized && onPressed != null ? scheme.primary : null,
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Tooltip(
          message: tooltip ?? label,
          child: TextButton(
            onPressed: onPressed,
            style: style,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 20),
              const SizedBox(height: 2),
              FittedBox(fit: BoxFit.scaleDown,
                child: Text(label, maxLines: 1, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Terminal games have a single Result action and no live-game mutations.
class PostGameActions extends StatelessWidget {
  final VoidCallback? onResult;
  final VoidCallback? onReview;
  final VoidCallback? onAnalysis;
  const PostGameActions({super.key, this.onResult, this.onReview, this.onAnalysis});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      GameActionButton(key: const ValueKey('post-game-result'), label: 'Result', icon: Icons.emoji_events_outlined, onPressed: onResult),
      GameActionButton(key: const ValueKey('post-game-review'), label: 'Game Review', icon: Icons.star_rounded, onPressed: onReview, emphasized: true),
      GameActionButton(key: const ValueKey('post-game-analysis'), label: 'Analysis', icon: Icons.analytics_outlined, onPressed: onAnalysis),
    ],
  );
}
