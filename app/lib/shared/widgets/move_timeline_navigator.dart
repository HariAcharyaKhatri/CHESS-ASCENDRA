import 'package:material_ui/material_ui.dart';

import '../../domain/chess/chess_game_controller.dart';

/// A bottom, horizontally scrollable move timeline shared by live local and
/// online games. Scrolling only inspects positions; it never submits a move.
class MoveTimelineNavigator extends StatefulWidget {
  final List<MoveRecord> moves;
  final String Function(int index) labelAt;
  final int activePly;
  final bool reducedMotion;
  final ValueChanged<int> onSelectPly;

  const MoveTimelineNavigator({
    super.key,
    required this.moves,
    required this.labelAt,
    required this.activePly,
    required this.onSelectPly,
    this.reducedMotion = false,
  });

  @override
  State<MoveTimelineNavigator> createState() => _MoveTimelineNavigatorState();
}

class _MoveTimelineNavigatorState extends State<MoveTimelineNavigator> {
  static const double _itemWidth = 66;
  final _controller = ScrollController();
  bool _dragging = false;
  int _lastSelected = 0;

  @override
  void initState() {
    super.initState();
    _lastSelected = widget.activePly;
    WidgetsBinding.instance.addPostFrameCallback((_) => _center(widget.activePly, animate: false));
  }

  @override
  void didUpdateWidget(covariant MoveTimelineNavigator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dragging && (oldWidget.activePly != widget.activePly ||
        oldWidget.moves.length != widget.moves.length)) {
      _lastSelected = widget.activePly;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_dragging) {
          _center(widget.activePly, animate: !widget.reducedMotion);
        }
      });
    }
  }

  void _center(int ply, {required bool animate}) {
    if (!mounted || !_controller.hasClients || !_controller.position.hasContentDimensions) return;
    final offset = (ply.clamp(0, widget.moves.length) * _itemWidth)
        .clamp(0.0, _controller.position.maxScrollExtent).toDouble();
    if ((_controller.offset - offset).abs() < 0.5) return;
    if (animate) {
      _controller.animateTo(offset, duration: const Duration(milliseconds: 160), curve: Curves.easeOut);
    } else {
      _controller.jumpTo(offset);
    }
  }

  void _select(int ply) {
    final next = ply.clamp(0, widget.moves.length).toInt();
    _lastSelected = next;
    if (next != widget.activePly) {
      widget.onSelectPly(next);
    }
    _center(next, animate: !widget.reducedMotion);
  }

  void _selectAtOffset(double offset) {
    final next = (offset / _itemWidth).round().clamp(0, widget.moves.length).toInt();
    if (next == _lastSelected) {
      return;
    }
    _lastSelected = next;
    widget.onSelectPly(next);
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0) {
      return false;
    }
    if (notification is ScrollStartNotification && notification.dragDetails != null) {
      _dragging = true;
    } else if (notification is ScrollUpdateNotification) {
      if (notification.dragDetails != null) {
        _dragging = true;
      }
      if (_dragging) {
        _selectAtOffset(notification.metrics.pixels);
      }
    } else if (notification is ScrollEndNotification && _dragging) {
      _selectAtOffset(notification.metrics.pixels);
      _dragging = false;
      final target = _lastSelected;
      WidgetsBinding.instance.addPostFrameCallback((_) => _center(target, animate: !widget.reducedMotion));
    }
    return false;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 44,
      child: Row(children: [
        IconButton(
          tooltip: 'Previous move',
          onPressed: widget.activePly > 0 ? () => _select(widget.activePly - 1) : null,
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(child: LayoutBuilder(builder: (context, constraints) {
          final inset = ((constraints.maxWidth - _itemWidth) / 2).clamp(0.0, double.infinity).toDouble();
          return NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: ListView.builder(
              controller: _controller,
              scrollDirection: Axis.horizontal,
              physics: const ClampingScrollPhysics(),
              padding: EdgeInsets.symmetric(horizontal: inset),
              itemExtent: _itemWidth,
              itemCount: widget.moves.length + 1,
              itemBuilder: (context, ply) {
                final selected = ply == widget.activePly;
                return Semantics(
                  selected: selected,
                  button: true,
                  child: InkWell(
                    onTap: () => _select(ply),
                    child: Center(child: Container(
                      padding: const EdgeInsets.only(left: 3, right: 3, bottom: 3),
                      decoration: BoxDecoration(border: selected
                          ? Border(bottom: BorderSide(color: colors.primary, width: 2))
                          : null),
                      child: FittedBox(fit: BoxFit.scaleDown, child: Text(
                        ply == 0 ? 'Start' : widget.labelAt(ply - 1),
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 13, fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                          color: selected ? colors.onSurface : colors.onSurfaceVariant,
                        ),
                      )),
                    )),
                  ),
                );
              },
            ),
          );
        })),
        IconButton(
          tooltip: 'Next move',
          onPressed: widget.activePly < widget.moves.length ? () => _select(widget.activePly + 1) : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ]),
    );
  }
}
