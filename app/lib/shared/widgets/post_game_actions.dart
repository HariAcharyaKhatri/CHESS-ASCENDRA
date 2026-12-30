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

/// Shared five-action toolbar for terminal gameplay, replay and analysis.
class PostGameActions extends StatelessWidget {
  final VoidCallback? onOptions, onReview, onAnalysis, onBack, onForward;
  final bool analyzing;
  const PostGameActions({super.key, this.onOptions, this.onReview,
    this.onAnalysis, this.onBack, this.onForward, this.analyzing = false});

  @override
  Widget build(BuildContext context) => Row(children: [
    GameActionButton(key: const ValueKey('post-game-options'), label: 'Options',
      icon: Icons.list, onPressed: onOptions),
    GameActionButton(key: const ValueKey('post-game-review'), label: 'Game Review',
      icon: Icons.star_rounded, onPressed: onReview, emphasized: true),
    GameActionButton(key: const ValueKey('post-game-analysis'),
      label: analyzing ? 'Replay' : 'Analysis',
      icon: analyzing ? Icons.grid_on : Icons.analytics_outlined, onPressed: onAnalysis),
    GameActionButton(key: const ValueKey('post-game-back'), label: 'Back',
      tooltip: 'Previous move', icon: Icons.chevron_left, onPressed: onBack),
    GameActionButton(key: const ValueKey('post-game-forward'), label: 'Forward',
      tooltip: 'Next move', icon: Icons.chevron_right, onPressed: onForward),
  ]);
}
