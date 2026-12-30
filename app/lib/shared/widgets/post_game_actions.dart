import 'package:material_ui/material_ui.dart';

/// Terminal games have a single Result action and no live-game mutations.
class PostGameActions extends StatelessWidget {
  final VoidCallback? onResult;
  final VoidCallback? onReview;
  final VoidCallback? onAnalysis;
  const PostGameActions({super.key, this.onResult, this.onReview, this.onAnalysis});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      _action(context, 'Result', Icons.emoji_events_outlined, onResult),
      _action(context, 'Review', Icons.star_outline, onReview),
      _action(context, 'Analysis', Icons.analytics_outlined, onAnalysis),
    ],
  );

  Widget _action(BuildContext context, String label, IconData icon, VoidCallback? onPressed) =>
      Expanded(child: TextButton(
        key: ValueKey('post-game-${label.toLowerCase()}'),
        onPressed: onPressed,
        style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 19),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ]),
      ));
}
