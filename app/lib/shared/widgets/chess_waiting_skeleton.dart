import 'package:material_ui/material_ui.dart';

/// Decorative, fixed-size chessboard placeholder. The surrounding screen keeps
/// the real status text, retry/cancel controls and authoritative game state.
class ChessWaitingSkeleton extends StatelessWidget {
  const ChessWaitingSkeleton({
    super.key,
    this.compact = false,
    this.reducedMotion = false,
  });

  final bool compact;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final still = reducedMotion || MediaQuery.disableAnimationsOf(context);
    final size = compact ? 24.0 : 100.0;
    final board = SizedBox.square(
      dimension: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(compact ? 4 : 8),
        child: Column(
          children: [
            for (var row = 0; row < 4; row++)
              Expanded(
                child: Row(
                  children: [
                    for (var col = 0; col < 4; col++)
                      Expanded(
                        child: ColoredBox(
                          color: (row + col).isEven
                              ? colors.primary.withValues(alpha: 0.36)
                              : colors.surfaceContainerHighest,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );

    Widget playerStrip(bool reverse) {
      final avatar = Container(
        width: 21, height: 21,
        decoration: BoxDecoration(
          color: colors.primary.withValues(alpha: 0.25),
          borderRadius: BorderRadius.circular(6),
        ),
      );
      final line = Expanded(
        child: Align(
          alignment: reverse ? Alignment.centerRight : Alignment.centerLeft,
          child: FractionallySizedBox(
            widthFactor: 0.7,
            child: Container(
              height: 8,
              decoration: BoxDecoration(
                color: colors.onSurfaceVariant.withValues(alpha: 0.20),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
        ),
      );
      return Row(
        children: [
          if (reverse) line else avatar,
          const SizedBox(width: 7),
          if (reverse) avatar else line,
        ],
      );
    }

    final skeleton = compact
        ? board
        : Container(
            width: 132,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 15),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                playerStrip(false),
                const SizedBox(height: 7),
                board,
                const SizedBox(height: 7),
                playerStrip(true),
              ],
            ),
          );

    return ExcludeSemantics(
      child: RepaintBoundary(
        child: still
            ? skeleton
            : TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.50, end: 1.0),
                duration: const Duration(milliseconds: 750),
                curve: Curves.easeOut,
                child: skeleton,
                builder: (_, opacity, child) => Opacity(
                  opacity: opacity,
                  child: child,
                ),
              ),
      ),
    );
  }
}
