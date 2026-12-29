import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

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
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color,
              border: Border.all(color: widget.accent.withValues(alpha: 0.65)),
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(width: 126, height: 13, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7))),
                const SizedBox(height: 6),
                Container(width: 80, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(5))),
              ],
            ),
          ),
        ],
      );

  Widget _board(double size, Color coordinateColor) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 20,
          height: size,
          child: Column(
            children: [
              for (var rank = 8; rank >= 1; rank--)
                Expanded(child: Center(child: Text('$rank', style: TextStyle(fontSize: 11, color: coordinateColor)))),
            ],
          ),
        ),
        Column(
          children: [
            SizedBox.square(
              dimension: size,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: widget.boardBorder, width: 1.4),
                ),
                position: DecorationPosition.foreground,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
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
            ),
            SizedBox(
              width: size,
              height: 20,
              child: Row(
                children: [
                  for (final file in 'abcdefgh'.split(''))
                    Expanded(child: Center(child: Text(file, style: TextStyle(fontSize: 11, color: coordinateColor)))),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final still = widget.reducedMotion || MediaQuery.disableAnimationsOf(context);
    final heading = !widget.connected
        ? 'Connecting to game server'
        : widget.unavailable ? 'Match unavailable'
        : widget.preparing ? 'Getting your game ready…' : 'Finding an opponent';

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, viewport) {
                  final contentWidth = math.max(44.0, math.min(500.0, viewport.maxWidth - 24));
                  final boardSize = math.max(24.0, math.min(contentWidth - 20, math.max(220.0, viewport.maxHeight - 190)));
                  final placeholder = Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 20, bottom: 10),
                        child: _opponentPlaceholder(Color.lerp(widget.darkSquare, widget.lightSquare, 0.35)!),
                      ),
                      _board(boardSize, colors.onSurfaceVariant),
                    ],
                  );

                  return SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                    child: Center(
                      child: SizedBox(
                        width: boardSize + 20,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Semantics(
                              liveRegion: true,
                              child: Wrap(
                                alignment: WrapAlignment.center,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                children: [
                                  Text(
                                    heading,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                                  ),
                                  if (widget.connected && !widget.preparing && !widget.unavailable)
                                    ExcludeSemantics(
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          for (final opacity in [1.0, 0.76, 0.42])
                                            Container(
                                              width: 6,
                                              height: 6,
                                              margin: const EdgeInsets.symmetric(horizontal: 2),
                                              decoration: BoxDecoration(
                                                color: widget.accent.withValues(alpha: opacity),
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.timer_outlined, color: widget.accent, size: 20),
                                const SizedBox(width: 7),
                                Semantics(
                                  label: 'Elapsed search time',
                                  child: Text(_elapsedText, style: TextStyle(color: widget.accent, fontSize: 17, fontWeight: FontWeight.w700, fontFamily: 'monospace')),
                                ),
                              ],
                            ),
                            const SizedBox(height: 19),
                            ExcludeSemantics(
                              child: RepaintBoundary(
                                child: still ? placeholder : AnimatedBuilder(
                                  animation: _shimmer,
                                  child: placeholder,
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
                            ),
                            const SizedBox(height: 18),
                            Padding(
                              padding: const EdgeInsets.only(left: 20),
                              child: Row(
                                children: [
                                  widget.playerAvatar,
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(widget.playerName, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                                            ),
                                            const SizedBox(width: 6),
                                            widget.relic,
                                          ],
                                        ),
                                        Text('You', style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13)),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!widget.connected || widget.unavailable) ...[
                              const SizedBox(height: 12),
                              Text(widget.connectionStatus, textAlign: TextAlign.center, style: TextStyle(color: colors.onSurfaceVariant)),
                              const SizedBox(height: 6),
                              TextButton.icon(onPressed: widget.onRetry, icon: const Icon(Icons.refresh), label: Text(widget.unavailable ? 'Retry search' : 'Retry connection')),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 18),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: widget.onCancel,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 48),
                        side: BorderSide(color: widget.accent, width: 1.4),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('Cancel search', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
