import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'online_match_geometry.dart';

/// A neutral game-search lobby. No opponent identity is shown until the
/// authoritative match has arrived. All state/cancel/retry actions are owned
/// by the game screen; this widget only displays the pending state.
class MatchmakingWaitingScreen extends StatefulWidget {
  const MatchmakingWaitingScreen({
    super.key,
    required this.lightSquare,
    required this.darkSquare,
    required this.accent,
    required this.boardBorder,
    required this.reducedMotion,
    required this.connected,
    required this.preparing,
    this.unavailable = false,
    required this.connectionStatus,
    required this.playerName,
    this.playerFlag,
    this.playerRating,
    this.showCoordinates = true,
    required this.playerAvatar,
    required this.relic,
    required this.onCancel,
    required this.onRetry,
  });

  final Color lightSquare;
  final Color darkSquare;
  final Color accent;
  final Color boardBorder;
  final bool reducedMotion;
  final bool connected;
  final bool preparing;
  final bool unavailable;
  final String connectionStatus;
  final String playerName;
  final Widget? playerFlag;
  final int? playerRating;
  final bool showCoordinates;
  final Widget playerAvatar;
  final Widget relic;
  final VoidCallback onCancel;
  final VoidCallback onRetry;

  @override
  State<MatchmakingWaitingScreen> createState() => _MatchmakingWaitingScreenState();
}

class _MatchmakingWaitingScreenState extends State<MatchmakingWaitingScreen>
    with SingleTickerProviderStateMixin {
  final _elapsed = Stopwatch()..start();
  late final AnimationController _shimmer;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _shimmer = AnimationController(vsync: this, duration: const Duration(milliseconds: 2300));
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateMotion();
  }

  @override
  void didUpdateWidget(covariant MatchmakingWaitingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reducedMotion != widget.reducedMotion) _updateMotion();
  }

  void _updateMotion() {
    final still = widget.reducedMotion || MediaQuery.disableAnimationsOf(context);
    if (still) {
      _shimmer.stop();
    } else if (!_shimmer.isAnimating) {
      _shimmer.repeat();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _elapsed.stop();
    _shimmer.dispose();
    super.dispose();
  }

  String get _elapsedText {
    final seconds = _elapsed.elapsed.inSeconds;
    return '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  Widget _opponentPlaceholder(Color color) => Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color,
              border: Border.all(color: widget.accent.withValues(alpha: 0.65)),
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(width: 126, height: 13, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7))),
                const SizedBox(height: 6),
                Container(width: 80, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(5))),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            width: 58,
            height: 31,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
          ),
        ],
      );

  Widget _board(double size, Color coordinateColor) {
    final gutter = OnlineMatchGeometry.coordinateGutter;
    final grid = SizedBox.square(
      key: const ValueKey('chess-board-grid'),
      dimension: size,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: widget.boardBorder, width: 2),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: Column(
            children: [
              for (var rank = 0; rank < 8; rank++)
                Expanded(
                  child: Row(
                    children: [
                      for (var file = 0; file < 8; file++)
                        Expanded(
                          child: ColoredBox(
                            key: ValueKey('waiting-square-$rank-$file'),
                            color: (rank + file).isEven ? widget.lightSquare : widget.darkSquare,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (!widget.showCoordinates) return grid;
    final labelStyle = TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: coordinateColor.withValues(alpha: 0.78));
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: gutter,
              height: size,
              child: Column(
                children: [
                  for (var rank = 8; rank >= 1; rank--)
                    Expanded(child: Center(child: Text('$rank', style: labelStyle))),
                ],
              ),
            ),
            grid,
          ],
        ),
        Padding(
          padding: EdgeInsets.only(left: gutter),
          child: SizedBox(
            width: size,
            height: gutter,
            child: Row(
              children: [
                for (final file in 'abcdefgh'.split(''))
                  Expanded(child: Center(child: Text(file, style: labelStyle))),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _shimmering(Widget child, bool still) => ExcludeSemantics(
    child: RepaintBoundary(
      child: still ? child : AnimatedBuilder(
        animation: _shimmer,
        child: child,
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment(-2.4 + 4.8 * _shimmer.value, 1),
            end: Alignment(-0.8 + 4.8 * _shimmer.value, -1),
            colors: [Colors.transparent, widget.accent.withValues(alpha: 0.36), Colors.transparent],
          ).createShader(rect),
          child: child,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final still = widget.reducedMotion || MediaQuery.disableAnimationsOf(context);
    final heading = !widget.connected
        ? 'Connecting to game server'
        : widget.unavailable ? 'Match unavailable'
        : widget.preparing ? 'Getting your game ready…' : 'Finding an opponent';

    // Same fixed-height header, move-strip, player and control slots as
    // the live online match. Expanded board gets identical constraints.
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: OnlineMatchGeometry.headerHeight,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(heading, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                          if (widget.connected && !widget.preparing && !widget.unavailable) ...[
                            const SizedBox(width: 8),
                            ExcludeSemantics(
                              child: Row(
                                children: [
                                  for (final opacity in [1.0, 0.76, 0.42])
                                    Container(
                                      width: 6, height: 6,
                                      margin: const EdgeInsets.symmetric(horizontal: 2),
                                      decoration: BoxDecoration(color: widget.accent.withValues(alpha: opacity), shape: BoxShape.circle),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              height: OnlineMatchGeometry.stripHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.timer_outlined, color: widget.accent, size: 18),
                    const SizedBox(width: 6),
                    Semantics(
                      label: 'Elapsed search time',
                      child: Text(_elapsedText, style: TextStyle(color: widget.accent, fontSize: 15, fontWeight: FontWeight.w700, fontFamily: 'monospace')),
                    ),
                    if (!widget.connected || widget.unavailable) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Tooltip(
                          message: widget.connectionStatus,
                          child: TextButton(
                            onPressed: widget.onRetry,
                            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4), minimumSize: const Size(0, 30)),
                            child: Text(widget.unavailable ? 'Retry search' : 'Retry connection', maxLines: 1, overflow: TextOverflow.ellipsis),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            SizedBox(
              key: const ValueKey('waiting-opponent-row'),
              height: OnlineMatchGeometry.playerHeight(context),
              child: Padding(
                padding: OnlineMatchGeometry.playerPadding,
                child: _shimmering(_opponentPlaceholder(Color.lerp(widget.darkSquare, widget.lightSquare, 0.35)!), still),
              ),
            ),
            Expanded(
              child: Center(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final boardSize = onlineBoardSide(constraints, coordinates: widget.showCoordinates);
                    return _shimmering(_board(boardSize, colors.onSurfaceVariant), still);
                  },
                ),
              ),
            ),
            SizedBox(
              key: const ValueKey('waiting-current-player-row'),
              height: OnlineMatchGeometry.playerHeight(context),
              child: Padding(
                padding: OnlineMatchGeometry.playerPadding,
                child: Row(
                  children: [
                    widget.playerAvatar,
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              if (widget.playerFlag != null) ...[widget.playerFlag!, const SizedBox(width: 5)],
                              Flexible(child: Text(widget.playerName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700))),
                              if (widget.playerRating != null) ...[
                                const SizedBox(width: 5),
                                Text('(${widget.playerRating})', style: TextStyle(fontSize: 11.5, color: colors.onSurfaceVariant)),
                              ],
                              const SizedBox(width: 5),
                              widget.relic,
                            ],
                          ),
                          Text('You', style: TextStyle(color: colors.onSurfaceVariant, fontSize: 10.5)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      width: 58,
                      height: 31,
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SizedBox(
              height: OnlineMatchGeometry.footerHeight(context),
              child: Padding(
                padding: OnlineMatchGeometry.footerPadding,
                child: OutlinedButton(
                  onPressed: widget.onCancel,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: widget.accent, width: 1.4),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Cancel search', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
