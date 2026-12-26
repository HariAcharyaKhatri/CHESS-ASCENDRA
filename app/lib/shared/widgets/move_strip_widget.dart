import 'package:material_ui/material_ui.dart';
import '../../domain/analysis/game_review_service.dart';
import '../../domain/chess/chess_game_controller.dart';

/// Crisp vector icon / bold symbol badge for every move classification tier.
/// Ensures consistent rendering across Android devices without tofu or emoji fallbacks.
class MoveQualityGlyph extends StatelessWidget {
  final MoveQuality quality;
  final double size;
  final Color color;

  const MoveQualityGlyph({
    super.key,
    required this.quality,
    this.size = 12,
    this.color = const Color(0xFF0A1218),
  });

  @override
  Widget build(BuildContext context) {
    final IconData? icon = switch (quality) {
      MoveQuality.best => Icons.star_rounded,
      MoveQuality.excellent => Icons.thumb_up_rounded,
      MoveQuality.good => Icons.check_rounded,
      MoveQuality.book => Icons.menu_book_rounded,
      MoveQuality.forced => Icons.arrow_forward_rounded,
      MoveQuality.missedOpportunity => Icons.close_rounded,
      _ => null,
    };
    if (icon != null) {
      return Icon(icon, size: size, color: color);
    }
    return Text(
      quality.badgeSymbol,
      style: TextStyle(
        fontSize: size * 0.9,
        fontWeight: FontWeight.w900,
        color: color,
        height: 1.0,
      ),
    );
  }
}

/// Compact Chess.com-style top move strip placed directly under the AppBar.
/// Supports proper FEN fullmove / black-to-move numbering, optional Game Review
/// quality badges, tap-to-jump, and smooth auto-scrolling to the active move.
class TopMoveStrip extends StatefulWidget {
  final List<MoveRecord> moves;
  final String Function(int index) labelAt;
  final int activeIndex; // -1 = none
  final List<AnalyzedMove>? analyzedMoves;
  final ValueChanged<int>? onTapMove;

  const TopMoveStrip({
    super.key,
    required this.moves,
    required this.labelAt,
    required this.activeIndex,
    this.analyzedMoves,
    this.onTapMove,
  });

  @override
  State<TopMoveStrip> createState() => _TopMoveStripState();
}

class _TopMoveStripState extends State<TopMoveStrip> {
  final _scrollCtrl = ScrollController();

  @override
  void didUpdateWidget(covariant TopMoveStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activeIndex != oldWidget.activeIndex || widget.moves.length != oldWidget.moves.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
    }
  }

  void _scrollToActive() {
    if (!mounted || !_scrollCtrl.hasClients || widget.moves.isEmpty) return;
    if (widget.activeIndex >= widget.moves.length - 1) {
      _scrollCtrl.animateTo(
        _scrollCtrl.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    } else if (widget.activeIndex >= 0) {
      final target = (widget.activeIndex * 62.0 - 90.0).clamp(0.0, _scrollCtrl.position.maxScrollExtent);
      _scrollCtrl.animateTo(
        target,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0A1721) : scheme.surfaceContainerHighest;

    return Container(
      height: 36,
      width: double.infinity,
      decoration: BoxDecoration(
        color: bg,
        border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: 0.55))),
      ),
      child: widget.moves.isEmpty
          ? Center(
              child: Text(
                'Make a move to begin',
                style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant.withValues(alpha: 0.65)),
              ),
            )
          : ListView.builder(
              controller: _scrollCtrl,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              itemCount: widget.moves.length,
              itemBuilder: (_, i) {
                final rawLabel = widget.labelAt(i);
                final isActive = i == widget.activeIndex;
                final analyzed = widget.analyzedMoves != null && i < widget.analyzedMoves!.length
                    ? widget.analyzedMoves![i]
                    : null;

                // Split move number prefix ("1. e4" -> "1." and "e4", "5... e5" -> "5..." and "e5")
                String? numPrefix;
                String sanText = rawLabel;
                final spaceIdx = rawLabel.indexOf(' ');
                if (spaceIdx > 0 && rawLabel.contains('.')) {
                  numPrefix = rawLabel.substring(0, spaceIdx);
                  sanText = rawLabel.substring(spaceIdx + 1);
                }

                final qualityColor = analyzed?.quality.badgeColor;
                final badgeSymbol = analyzed?.quality.badgeSymbol;

                return Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Center(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: widget.onTapMove != null ? () => widget.onTapMove!(i) : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: isActive
                                    ? (qualityColor ?? scheme.primary).withValues(alpha: 0.24)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(5),
                                border: isActive
                                    ? Border.all(color: (qualityColor ?? scheme.primary).withValues(alpha: 0.65))
                                    : null,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (numPrefix != null)
                                    Text.rich(
                                      TextSpan(
                                        children: [
                                          TextSpan(
                                            text: '$numPrefix ',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                              color: scheme.onSurfaceVariant.withValues(alpha: 0.62),
                                            ),
                                          ),
                                          TextSpan(
                                            text: sanText,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                                              color: isActive ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.88),
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  else
                                    Text(
                                      sanText,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                                        color: isActive ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.88),
                                      ),
                                    ),
                                  if (analyzed != null && badgeSymbol != null && analyzed.quality != MoveQuality.forced) ...[
                                    const SizedBox(width: 3),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 3.5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: qualityColor,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: MoveQualityGlyph(
                                        quality: analyzed.quality,
                                        size: 9.5,
                                        color: const Color(0xFF0A1218),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
