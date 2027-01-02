import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../domain/models/bot_model.dart';
import '../../state/app_state.dart';
import 'king_picker_widgets.dart';

/// One vertically scrolling route. Level one is at the bottom; each cleared
/// kingdom unlocks the next without changing the underlying progression rules.
class VerticalKingdomJourney extends ConsumerStatefulWidget {
  final List<BotEntry> bots;
  final int currentIndex;
  final ValueChanged<BotEntry> onTapBot;
  const VerticalKingdomJourney({super.key, required this.bots,
    required this.currentIndex, required this.onTapBot});

  @override
  ConsumerState<VerticalKingdomJourney> createState() => _VerticalKingdomJourneyState();
}

class _VerticalKingdomJourneyState extends ConsumerState<VerticalKingdomJourney> {
  final _scroll = ScrollController();
  bool _focused = false;
  String? _handledJump;
  static const double step = 112;

  @override
  void dispose() { _scroll.dispose(); super.dispose(); }

  void _focus(double height, {bool animate = false, String? jump}) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final index = widget.currentIndex.clamp(0, widget.bots.length - 1);
      final target = (height - (index + 0.5) * step - position.viewportDimension * .60)
          .clamp(0.0, position.maxScrollExtent);
      _focused = true;
      if (animate && !ref.read(appStateProvider).reducedMotion) {
        await _scroll.animateTo(target, duration: const Duration(milliseconds: 600), curve: Curves.easeOutCubic);
      } else {
        _scroll.jumpTo(target);
      }
      if (!mounted || jump == null) return;
      final state = ref.read(appStateProvider);
      if ('${state.pendingCampaignJumpFromOrder}:${state.pendingCampaignJumpToOrder}' == jump) {
        ref.read(appStateProvider.notifier).consumePendingCampaignJump();
        if (widget.currentIndex >= widget.bots.length && !state.campaignCompletedCelebrated) {
          ref.read(appStateProvider.notifier).markCampaignCompletedCelebrated();
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Journey complete!')));
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final colors = Theme.of(context).colorScheme;
    if (widget.bots.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, box) {
      final height = math.max(box.maxHeight, widget.bots.length * step);
      final jump = app.hasPendingCampaignJump
          ? '${app.pendingCampaignJumpFromOrder}:${app.pendingCampaignJumpToOrder}' : null;
      if (jump != null && jump != _handledJump) {
        _handledJump = jump;
        _focus(height, animate: true, jump: jump);
      } else if (!_focused) {
        _focus(height);
      }
      final width = box.maxWidth;
      double xAt(int i) => width * (.5 + .24 * math.sin(i * math.pi / 2));
      double yAt(int i) => height - (i + .5) * step;
      return SingleChildScrollView(controller: _scroll, child: SizedBox(
        width: width, height: height,
        child: Stack(children: [
          Positioned.fill(child: RepaintBoundary(child: CustomPaint(
            painter: _JourneyRoutePainter(count: widget.bots.length, step: step,
              completed: widget.currentIndex, routeColor: colors.primary, surface: colors.surface),
          ))),
          for (int i = 0; i < widget.bots.length; i++)
            Positioned(
              left: xAt(i) - 32, top: yAt(i) - 32,
              width: 64, height: 64,
              child: Semantics(button: true, label: '${widget.bots[i].kingName}, level ${i + 1}',
                child: InkWell(customBorder: const CircleBorder(), onTap: () => widget.onTapBot(widget.bots[i]),
                  child: KingMedallionAvatar(resolver: boot.resolver, armyId: widget.bots[i].armyId,
                    size: 64, state: i < widget.currentIndex ? MedallionState.defeated
                      : i == widget.currentIndex ? MedallionState.current : MedallionState.locked))),
            ),
          for (int i = 0; i < widget.bots.length; i++)
            Positioned(
              left: xAt(i) > width / 2 ? 8 : xAt(i) + 36,
              width: xAt(i) > width / 2 ? xAt(i) - 44 : width - xAt(i) - 44,
              top: yAt(i) - 25,
              child: IgnorePointer(child: Column(
                crossAxisAlignment: xAt(i) > width / 2 ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  Text(widget.bots[i].kingName, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                  Text('${widget.bots[i].targetElo} Elo', style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant)),
                ],
              )),
            ),
        ]),
      ));
    });
  }
}

class _JourneyRoutePainter extends CustomPainter {
  final int count, completed;
  final double step;
  final Color routeColor, surface;
  const _JourneyRoutePainter({required this.count, required this.completed,
    required this.step, required this.routeColor, required this.surface});
  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..shader = LinearGradient(begin: Alignment.bottomLeft, end: Alignment.topRight,
      colors: [surface, Color.lerp(surface, routeColor, .12)!]).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bg);
    final paint = Paint()..style = PaintingStyle.stroke..strokeCap = StrokeCap.round;
    Offset point(int i) => Offset(size.width * (.5 + .24 * math.sin(i * math.pi / 2)), size.height - (i + .5) * step);
    for (int i = 0; i < count - 1; i++) {
      final a = point(i), b = point(i + 1);
      final path = Path()..moveTo(a.dx, a.dy)
        ..cubicTo(a.dx, a.dy - step * .5, b.dx, b.dy + step * .5, b.dx, b.dy);
      paint..color = Color.lerp(surface, routeColor, .22)!..strokeWidth = 10;
      canvas.drawPath(path, paint);
      paint..color = Color.lerp(surface, routeColor, i < completed ? .95 : .48)!..strokeWidth = 5;
      canvas.drawPath(path, paint);
    }
  }
  @override
  bool shouldRepaint(covariant _JourneyRoutePainter old) =>
    old.count != count || old.completed != completed || old.step != step ||
      old.routeColor != routeColor || old.surface != surface;
}
