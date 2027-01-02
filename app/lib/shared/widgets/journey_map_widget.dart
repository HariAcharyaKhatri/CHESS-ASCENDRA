import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/progression/progression_engine.dart';
import '../../state/app_state.dart';
import 'chapter_scenery.dart';
import 'king_picker_widgets.dart';

/// Exact serpentine 9-node layout (bottom-left -> bottom-right -> mid-right -> mid-left -> top-left -> top-right).
const List<Offset> kSerpentineCoords = [
  Offset(0.17, 0.81),
  Offset(0.50, 0.81),
  Offset(0.83, 0.81),
  Offset(0.83, 0.51),
  Offset(0.50, 0.51),
  Offset(0.17, 0.51),
  Offset(0.17, 0.21),
  Offset(0.50, 0.21),
  Offset(0.83, 0.21),
];

/// Interactive 3-chapter serpentine Journey map with lightweight vector scenery
/// and single-shot arc jump animation triggered ONLY by `app.pendingCampaignJump`.
///
/// Replays, practice wins, invalid matches, army purchases, Veteran unlocks,
/// reconnects, and rebuilds NEVER trigger a jump!
class JourneyChapterMap extends ConsumerStatefulWidget {
  final int chapterIndex;
  final List<BotEntry> chapterBots; // exactly 9 bots
  final int currentGlobalIndex; // 0..27 (27 = all cleared)
  final ValueChanged<int>? onRequestChapterChange;
  final ValueChanged<BotEntry> onTapNode;

  const JourneyChapterMap({
    super.key,
    required this.chapterIndex,
    required this.chapterBots,
    required this.currentGlobalIndex,
    this.onRequestChapterChange,
    required this.onTapNode,
  });

  @override
  ConsumerState<JourneyChapterMap> createState() => _JourneyChapterMapState();
}

class _JourneyChapterMapState extends ConsumerState<JourneyChapterMap>
    with SingleTickerProviderStateMixin {
  late final AnimationController _jumpCtrl;
  int? _animFromLocal;
  int? _animToLocal;
  bool _animCrossingOut = false;
  bool _showBurst = false;
  int? _burstLocalIndex;
  bool _jumpHandled = false;

  @override
  void initState() {
    super.initState();
    _jumpCtrl = AnimationController(
      vsync: this,
      duration: AscendraDurations.journeyJump,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _onJumpComplete();
        }
      });
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeStartPendingJump());
  }

  @override
  void didUpdateWidget(covariant JourneyChapterMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chapterIndex != widget.chapterIndex) {
      _jumpHandled = false;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeStartPendingJump());
  }

  @override
  void dispose() {
    _jumpCtrl.dispose();
    super.dispose();
  }

  void _maybeStartPendingJump() {
    if (!mounted || _jumpHandled || _jumpCtrl.isAnimating) return;
    final app = ref.read(appStateProvider);
    if (!app.hasPendingCampaignJump) return;

    final fromIdx = app.pendingCampaignJumpFromOrder! - 1; // 0..26
    final toIdx = app.pendingCampaignJumpToOrder! - 1; // 1..27
    final fromChapter = (fromIdx ~/ 9).clamp(0, 2);

    if (widget.chapterIndex != fromChapter) {
      widget.onRequestChapterChange?.call(fromChapter);
      return;
    }

    _jumpHandled = true;
    final fromLocal = fromIdx % 9;
    final crossingOut = toIdx >= 27 || (toIdx ~/ 9) != fromChapter;
    final toLocal = crossingOut ? 9 : (toIdx % 9);

    if (app.reducedMotion) {
      ref.read(appStateProvider.notifier).consumePendingCampaignJump();
      if (toIdx >= 27 && !app.campaignCompletedCelebrated) {
        ref.read(appStateProvider.notifier).markCampaignCompletedCelebrated();
        _showCompletionBanner();
      } else if (toIdx < 27) {
        final nextChapter = (toIdx ~/ 9).clamp(0, 2);
        if (nextChapter != widget.chapterIndex) {
          widget.onRequestChapterChange?.call(nextChapter);
        }
        setState(() {
          _showBurst = true;
          _burstLocalIndex = toIdx % 9;
        });
      }
      return;
    }

    setState(() {
      _animFromLocal = fromLocal;
      _animToLocal = toLocal;
      _animCrossingOut = crossingOut;
      _showBurst = false;
    });
    _jumpCtrl.duration = const Duration(milliseconds: 650);
    _jumpCtrl.forward(from: 0.0);
  }

  void _onJumpComplete() {
    if (!mounted) return;
    final app = ref.read(appStateProvider);
    final toIdx = (app.pendingCampaignJumpToOrder ?? 0) - 1;
    final wasCrossing = _animCrossingOut;
    final targetLocal = _animToLocal;

    ref.read(appStateProvider.notifier).consumePendingCampaignJump();
    setState(() {
      _animFromLocal = null;
      _animToLocal = null;
      _animCrossingOut = false;
      if (!wasCrossing && targetLocal != null && targetLocal < 9) {
        _showBurst = true;
        _burstLocalIndex = targetLocal;
      }
    });

    if (toIdx >= 27) {
      if (!app.campaignCompletedCelebrated) {
        ref.read(appStateProvider.notifier).markCampaignCompletedCelebrated();
        _showCompletionBanner();
      }
    } else {
      final nextChapter = (toIdx ~/ 9).clamp(0, 2);
      if (nextChapter != widget.chapterIndex) {
        widget.onRequestChapterChange?.call(nextChapter);
      }
    }
  }

  void _skipJump() {
    if (!_jumpCtrl.isAnimating) return;
    _jumpCtrl.stop();
    _onJumpComplete();
  }

  void _showCompletionBanner() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Journey complete — all 27 Kings conquered!'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final scheme = Theme.of(context).colorScheme;
    final chapterStart = widget.chapterIndex * 9;
    final activeLocal = widget.currentGlobalIndex - chapterStart;

    return GestureDetector(
      onTap: _jumpCtrl.isAnimating ? _skipJump : null,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            final h = constraints.maxHeight;
            final nodeSize = (math.min(w * 0.165, h * 0.145)).clamp(44.0, 68.0);
            final tokenSize = (nodeSize * 0.56).clamp(26.0, 38.0);

            return Stack(
              children: [
                // Static layered vector scenery isolated inside RepaintBoundary
                Positioned.fill(
                  child: ChapterSceneryView(
                    chapterIndex: widget.chapterIndex,
                    isMap: true,
                    highContrast: app.highContrast,
                  ),
                ),

                // Serpentine route painter (solid amber completed, dashed mint upcoming)
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _SerpentineRoutePainter(
                        completedEdges: activeLocal.clamp(0, 8),
                        highContrast: app.highContrast,
                      ),
                    ),
                  ),
                ),

                // 9 semantic tappable King medallion nodes
                for (int n = 0; n < widget.chapterBots.length && n < 9; n++)
                  _buildNode(
                    context: context,
                    bot: widget.chapterBots[n],
                    localIndex: n,
                    globalIndex: chapterStart + n,
                    w: w,
                    h: h,
                    nodeSize: nodeSize,
                    app: app,
                    boot: boot,
                    scheme: scheme,
                  ),

                // Single lightweight player token transformed independently of scenery
                if (_animFromLocal != null || (activeLocal >= 0 && activeLocal < 9))
                  AnimatedBuilder(
                    animation: _jumpCtrl,
                    builder: (context, child) {
                      final double p = _jumpCtrl.isAnimating
                          ? Curves.easeInOut.transform(_jumpCtrl.value)
                          : 0.0;
                      Offset pos;
                      double scale = 1.0;
                      if (_animFromLocal != null && _animToLocal != null) {
                        final start = kSerpentineCoords[_animFromLocal!.clamp(0, 8)];
                        final end = _animToLocal! >= 9
                            ? const Offset(1.03, 0.04)
                            : kSerpentineCoords[_animToLocal!.clamp(0, 8)];
                        final lx = start.dx + (end.dx - start.dx) * p;
                        final ly = start.dy + (end.dy - start.dy) * p - 0.14 * 4 * p * (1 - p);
                        pos = Offset(lx * w, ly * h);
                        scale = 1.0 + 0.45 * math.sin(p * math.pi);
                      } else {
                        final c = kSerpentineCoords[activeLocal.clamp(0, 8)];
                        pos = Offset(c.dx * w, c.dy * h);
                      }

                      return Positioned(
                        left: pos.dx - nodeSize * 0.44 - tokenSize * 0.5,
                        top: pos.dy - nodeSize * 0.48 - tokenSize * 0.5,
                        child: IgnorePointer(
                          child: Transform.scale(
                            scale: scale,
                            child: child,
                          ),
                        ),
                      );
                    },
                    child: SizedBox(
                      width: tokenSize,
                      height: tokenSize,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: AscendraColors.amber, width: 2),
                          boxShadow: const [
                            BoxShadow(color: Color(0x9908141E), blurRadius: 6, offset: Offset(0, 3)),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Image.asset(
                            boot.resolver.resolveAvatar(app.cosmetics.avatarArmyId) ??
                                'assets/chess/armies/kingdoms_v1/avatars/starlight.png',
                            cacheWidth: 96,
                            cacheHeight: 96,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const ColoredBox(
                              color: AscendraColors.mint,
                              child: Icon(Icons.star, size: 16, color: AscendraColors.onMint),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                // Subtle skip pill while jumping
                if (_jumpCtrl.isAnimating)
                  Positioned(
                    right: 10,
                    top: 10,
                    child: Material(
                      color: const Color(0xCC0D1D29),
                      borderRadius: BorderRadius.circular(AscendraRadii.pill),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(AscendraRadii.pill),
                        onTap: _skipJump,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          child: Text('Skip', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AscendraColors.ivory)),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildNode({
    required BuildContext context,
    required BotEntry bot,
    required int localIndex,
    required int globalIndex,
    required double w,
    required double h,
    required double nodeSize,
    required AppState app,
    required AppBootstrapData boot,
    required ColorScheme scheme,
  }) {
    final coord = kSerpentineCoords[localIndex];
    final cx = coord.dx * w;
    final cy = coord.dy * h;
    final bp = app.botProgress[bot.id] ?? BotProgressState(botId: bot.id, unlocked: bot.order == 1);
    final gate = ProgressionEngine.evaluateGate(
      bot: bot,
      config: boot.config,
      verifiedRankedGames: app.counters.verifiedRankedGames,
    );

    final MedallionState mState;
    final String statusText;
    if (!bp.unlocked) {
      mState = MedallionState.locked;
      statusText = 'locked';
    } else if (bp.defeatedOnce) {
      mState = MedallionState.defeated;
      statusText = 'defeated';
    } else if (gate.isPracticeOnly) {
      mState = MedallionState.practiceOnly;
      statusText = 'practice only, ${gate.remainingOnlineGames} ranked ${gate.remainingOnlineGames == 1 ? "game" : "games"} needed';
    } else {
      mState = MedallionState.current;
      statusText = 'current opponent';
    }

    final isCurrent = globalIndex == widget.currentGlobalIndex;
    final boxW = math.max(96.0, w * 0.30);
    final boxH = nodeSize + 28.0;

    return Positioned(
      left: (cx - boxW / 2).clamp(0.0, math.max(0.0, w - boxW)),
      top: (cy - boxH / 2).clamp(0.0, math.max(0.0, h - boxH)),
      width: boxW,
      height: boxH,
      child: Semantics(
        button: true,
        label: '${bot.order}. ${bot.kingName}, ${bot.targetElo} Elo, $statusText',
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => widget.onTapNode(bot),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (_showBurst && _burstLocalIndex == localIndex)
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0.55, end: 1.45),
                  duration: const Duration(milliseconds: 650),
                  onEnd: () {
                    if (mounted) setState(() => _showBurst = false);
                  },
                  builder: (_, val, _) => Opacity(
                    opacity: (1.45 - val).clamp(0.0, 1.0),
                    child: Container(
                      width: nodeSize * val,
                      height: nodeSize * val,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: AscendraColors.amber, width: 3),
                      ),
                    ),
                  ),
                ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  KingMedallionAvatar(
                    resolver: boot.resolver,
                    armyId: bot.armyId,
                    size: nodeSize,
                    state: mState,
                    ringOverride: isCurrent ? AscendraColors.amber : null,
                  ),
                  const SizedBox(height: 3),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: isCurrent ? AscendraColors.mint : const Color(0xDF0B2031),
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      '${bot.order} · ${bot.kingName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        height: 1.15,
                        color: isCurrent ? const Color(0xFF062422) : AscendraColors.ivory,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SerpentineRoutePainter extends CustomPainter {
  final int completedEdges;
  final bool highContrast;

  const _SerpentineRoutePainter({
    required this.completedEdges,
    required this.highContrast,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width;
    final h = size.height;

    final shadowPaint = Paint()
      ..color = highContrast ? Colors.black : const Color(0xFF123745)
      ..strokeWidth = 7.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final donePaint = Paint()
      ..color = highContrast ? AscendraColors.hcGold : AscendraColors.amber
      ..strokeWidth = 4.2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final todoPaint = Paint()
      ..color = highContrast ? Colors.white : const Color(0xFF8FBAB1)
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    for (int i = 0; i < 8; i++) {
      final a = Offset(kSerpentineCoords[i].dx * w, kSerpentineCoords[i].dy * h);
      final b = Offset(kSerpentineCoords[i + 1].dx * w, kSerpentineCoords[i + 1].dy * h);
      final path = Path()..moveTo(a.dx, a.dy);
      if ((a.dx - b.dx).abs() < 2) {
        final ctrlX = a.dx + (a.dx > w * 0.5 ? w * 0.095 : -w * 0.095);
        path.cubicTo(ctrlX, a.dy, ctrlX, b.dy, b.dx, b.dy);
      } else {
        final midX = (a.dx + b.dx) * 0.5;
        final bendY = a.dy + (i.isOdd ? h * 0.08 : -h * 0.08);
        path.quadraticBezierTo(midX, bendY, b.dx, b.dy);
      }
      canvas.drawPath(path, shadowPaint);
      if (i < completedEdges) {
        canvas.drawPath(path, donePaint);
      } else {
        _drawDashed(canvas, path, todoPaint, dashLen: 5.5, gapLen: 9.0);
      }
    }
  }

  void _drawDashed(Canvas canvas, Path path, Paint paint, {required double dashLen, required double gapLen}) {
    for (final metric in path.computeMetrics()) {
      double d = 0.0;
      while (d < metric.length) {
        final end = math.min(d + dashLen, metric.length);
        canvas.drawPath(metric.extractPath(d, end), paint);
        d += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SerpentineRoutePainter old) =>
      old.completedEdges != completedEdges || old.highContrast != highContrast;
}
