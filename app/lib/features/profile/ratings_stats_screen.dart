import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_state.dart';

/// Real Ratings & Statistics screen with separate Official Human vs AI Practice ratings.
/// Graphs render ONLY when genuine persisted rating history exists; otherwise shows honest provisional state.
class RatingsStatsScreen extends ConsumerStatefulWidget {
  final String? userId;
  const RatingsStatsScreen({super.key, this.userId});

  @override
  ConsumerState<RatingsStatsScreen> createState() => _RatingsStatsScreenState();
}

class _RatingsStatsScreenState extends ConsumerState<RatingsStatsScreen> {
  Map<String, dynamic>? _history;
  bool _loading = true;
  String _selectedCat = 'rapid';

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    final api = ref.read(appStateProvider.notifier).apiClient;
    final uid = widget.userId ?? api.authenticatedUserId;
    if (uid == null || uid.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final res = await api.getJson('/profiles/$uid/rating-history');
      if (mounted) {
        setState(() {
          _history = res;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final scheme = Theme.of(context).colorScheme;
    final seriesMap = (_history?['series'] as Map<String, dynamic>?) ?? const {};
    final rawPoints = (seriesMap[_selectedCat] as List<dynamic>?) ?? const [];
    final points = rawPoints
        .whereType<Map>()
        .map((m) => (rating: (m['rating'] as num?)?.toDouble() ?? 1200.0, delta: (m['delta'] as num?)?.round() ?? 0))
        .toList();

    final cats = <(String key, String label, IconData icon, Color color, double rating)>[
      ('bullet', 'Bullet', Icons.flash_on_rounded, const Color(0xFFE0B35F), app.ratings['bullet'] ?? 1200),
      ('blitz', 'Blitz', Icons.bolt_rounded, AscendraColors.gold, app.ratings['blitz'] ?? 1200),
      ('rapid', 'Rapid', Icons.timer_outlined, AscendraColors.success, app.ratings['rapid'] ?? 1200),
      ('classical', 'Classical', Icons.hourglass_bottom_rounded, AscendraColors.mint, app.ratings['classical'] ?? 1200),
      for (final category in ['bullet', 'blitz', 'rapid', 'classical'])
        ('ai_$category', 'AI ${category[0].toUpperCase()}${category.substring(1)}', Icons.smart_toy_outlined,
            scheme.onSurfaceVariant, app.aiPracticeRatings[category] ?? 1200),
    ];

    final peak = points.isEmpty
        ? null
        : points.map((p) => p.rating).reduce((a, b) => a > b ? a : b).round();

    return Scaffold(
      appBar: AppBar(title: const Text('Ratings & Statistics')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 2.35,
            children: cats.map((c) {
              final selected = _selectedCat == c.$1;
              return InkWell(
                borderRadius: BorderRadius.circular(AscendraRadii.lg),
                onTap: () => setState(() => _selectedCat = c.$1),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: selected ? scheme.primary.withValues(alpha: 0.16) : Theme.of(context).cardTheme.color,
                    borderRadius: BorderRadius.circular(AscendraRadii.lg),
                    border: Border.all(
                      color: selected ? scheme.primary : scheme.outline,
                      width: selected ? 1.6 : 1.0,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Icon(c.$3, size: 15, color: c.$4),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              c.$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${c.$5.round()}',
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '${cats.firstWhere((c) => c.$1 == _selectedCat).$2} History',
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                      ),
                      const Spacer(),
                      if (peak != null)
                        Text('Peak: $peak', style: const TextStyle(fontSize: 12, color: AscendraColors.gold, fontWeight: FontWeight.w700)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_loading)
                    const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()))
                  else if (points.length < 2)
                    SizedBox(
                      height: 110,
                      child: Center(
                        child: Text(
                          points.isEmpty
                              ? 'Provisional — play rated games in this category to build rating history.'
                              : '1 rated game recorded (${points.first.rating.round()}). Play one more for a trend graph.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  else
                    SizedBox(
                      height: 130,
                      width: double.infinity,
                      child: CustomPaint(
                        painter: _RatingLinePainter(
                          values: points.map((p) => p.rating).toList(),
                          lineColor: _selectedCat.startsWith('ai_') ? scheme.onSurfaceVariant : scheme.primary,
                          gridColor: scheme.outline.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Official Human Competitive Record', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                  const SizedBox(height: 8),
                  _kvRow('Rated Games', '${app.counters.verifiedRankedGames}'),
                  _kvRow('Wins', '${app.counters.verifiedRankedWins}', color: AscendraColors.success),
                  _kvRow('Draws', '${app.counters.draws}', color: scheme.onSurfaceVariant),
                  _kvRow('Losses', '${app.counters.losses}', color: AscendraColors.danger),
                  _kvRow('Win Rate', '${app.counters.informationalWinRatePercent.toStringAsFixed(1)}%'),
                  const Divider(height: 18),
                  const Text('Separate Progression', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                  const SizedBox(height: 6),
                  for (final category in ['bullet', 'blitz', 'rapid', 'classical'])
                    _kvRow('AI ${category[0].toUpperCase()}${category.substring(1)}', '${(app.aiPracticeRatings[category] ?? 1200).round()}'),
                  _kvRow('Kingdoms Owned', '${app.ownedArmies.length} / 27', color: AscendraColors.gold),
                  _kvRow('Highest Bot Defeated', '${app.highestDefeatedBotElo} Elo'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _kvRow(String label, String value, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
          Text(value, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: color)),
        ],
      ),
    );
  }
}

class _RatingLinePainter extends CustomPainter {
  final List<double> values;
  final Color lineColor;
  final Color gridColor;

  _RatingLinePainter({required this.values, required this.lineColor, required this.gridColor});

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final minV = values.reduce((a, b) => a < b ? a : b);
    final maxV = values.reduce((a, b) => a > b ? a : b);
    final span = (maxV - minV).clamp(20.0, double.infinity);

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 0.8;
    for (int i = 0; i <= 3; i++) {
      final y = size.height * (i / 3);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final path = Path();
    for (int i = 0; i < values.length; i++) {
      final x = size.width * (i / (values.length - 1));
      final norm = (values[i] - minV) / span;
      final y = size.height - (norm * (size.height - 16)) - 8;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final linePaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, linePaint);

    final lastX = size.width;
    final lastY = size.height - (((values.last - minV) / span) * (size.height - 16)) - 8;
    canvas.drawCircle(Offset(lastX, lastY), 4, Paint()..color = lineColor);
  }

  @override
  bool shouldRepaint(covariant _RatingLinePainter old) =>
      old.values != values || old.lineColor != lineColor;
}
