import '../../shared/widgets/overall_rating_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_state.dart';

/// Server-confirmed rating history for all competitive categories.
/// Graphs render ONLY when genuine persisted rating history exists; otherwise shows honest provisional state.
class RatingsStatsScreen extends ConsumerStatefulWidget {
  final String? userId;
  final String initialCategory;
  const RatingsStatsScreen({super.key, this.userId, this.initialCategory = 'rapid'});

  @override
  ConsumerState<RatingsStatsScreen> createState() => _RatingsStatsScreenState();
}

class _RatingsStatsScreenState extends ConsumerState<RatingsStatsScreen> {
  Map<String, dynamic>? _history;
  bool _loading = true;
  String? _error;
  String? _owner;
  String? _target;
  int? _authRevision;
  int _request = 0;
  late String _selectedCategory;

  @override
  void initState() {
    super.initState();
    _selectedCategory = widget.initialCategory;
    Future.microtask(_load);
  }

  @override
  void didUpdateWidget(covariant RatingsStatsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) {
      _selectedCategory = widget.initialCategory;
      _load();
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    final notifier = ref.read(appStateProvider.notifier);
    final api = notifier.apiClient;
    final uid = widget.userId ?? api.authenticatedUserId;
    final owner = notifier.localOwnerKey;
    final authRevision = api.authRevision;
    final request = ++_request;
    final sameOwner = _owner == owner && _target == uid && _authRevision == authRevision;
    _owner = owner;
    _target = uid;
    _authRevision = authRevision;
    setState(() {
      _loading = true;
      _error = null;
      if (!sameOwner) _history = null;
    });
    bool current() => mounted && request == _request &&
        notifier.localOwnerKey == owner && api.authRevision == authRevision &&
        (widget.userId ?? api.authenticatedUserId) == uid;
    if (uid == null || uid.isEmpty) {
      if (current()) {
        setState(() {
          _loading = false;
          _error = 'Sign in to load your rating history.';
        });
      }
      return;
    }
    try {
      final res = await api.getJson('/profiles/$uid/rating-history');
      if (!current()) return;
      if (res['userId'] != uid || res['series'] is! Map) {
        throw const FormatException('Invalid rating history response');
      }
      setState(() {
        _history = res;
        _loading = false;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loading = false;
        _error = 'Could not load rating history.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(appStateProvider, (_, _) {
      final notifier = ref.read(appStateProvider.notifier);
      final api = notifier.apiClient;
      if (_owner != notifier.localOwnerKey ||
          _authRevision != api.authRevision ||
          _target != (widget.userId ?? api.authenticatedUserId)) {
        _load();
      }
    });
    final app = ref.watch(appStateProvider);
    final scheme = Theme.of(context).colorScheme;
    final categoryRatings = _history?['ratingSystem'] == 'category_v2' ||
        (widget.userId == null && app.hasCategoryRatings);
    final category = categoryRatings
        ? (competitiveCategories.contains(_selectedCategory) ? _selectedCategory : 'rapid')
        : 'overall';
    final seriesMap = (_history?['series'] as Map<String, dynamic>?) ?? const {};
    final rawPoints = (seriesMap[category] as List<dynamic>?) ?? const [];
    final points = rawPoints
        .whereType<Map>()
        .where((m) => m['rating'] is num && (m['rating'] as num).isFinite)
        .map((m) => (rating: (m['rating'] as num).toDouble(), delta: (m['delta'] as num?)?.round() ?? 0))
        .toList();

    final confirmedCurrent = (_history?['currentRatings'] as Map?)?[category];
    final current = confirmedCurrent is num ? confirmedCurrent
        : (widget.userId == null ? app.ratings[category] : null) ?? (points.isEmpty ? null : points.last.rating);
    final confirmedPeak = (_history?['highestRatings'] as Map?)?[category];
    final peak = confirmedPeak is num ? confirmedPeak.round()
        : (widget.userId == null ? app.highestRatings[category] : null) ??
          (points.isEmpty ? null : points.map((p) => p.rating).reduce((a, b) => a > b ? a : b).round());

    return Scaffold(
      appBar: AppBar(title: const Text('Ratings & Statistics')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (categoryRatings)
            Wrap(spacing: 7, runSpacing: 4, children: [
              for (final item in competitiveCategories)
                ChoiceChip(label: Text(categoryLabel(item)), selected: category == item,
                  onSelected: (_) => setState(() => _selectedCategory = item)),
            ]),
          OverallRatingCard(
            rating: current,
            category: categoryRatings ? categoryLabel(category) : null,
          ),
          if (widget.userId == null)
            OverallCompetitiveRecord(stats: categoryRatings
              ? app.competitiveStatsByCategory[category] ?? const {}
              : app.competitiveStats),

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
                        categoryRatings ? '${categoryLabel(category)} Elo History' : 'Overall Elo History',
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
                  else if (_error != null)
                    Column(
                      children: [
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ),
                        TextButton(onPressed: _load, child: const Text('Retry rating history')),
                        if (_history != null)
                          const Text('Previously loaded rating data is retained but may be outdated.'),
                      ],
                    )
                  else if (points.length < 2)
                    SizedBox(
                      height: 110,
                      child: Center(
                        child: Text(
                          points.isEmpty
                              ? 'Play ranked games to build your rating history.'
                              : '1 rating point recorded (${points.first.rating.round()}). More history is needed for a trend graph.',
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
                          lineColor: scheme.primary,
                          gridColor: scheme.outline.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (widget.userId == null) ...[
            const SizedBox(height: 12),
            OnlineRecordCard(stats: app.onlineStats, byCategory: app.onlineStatsByCategory, bySide: app.onlineStatsBySide, legacyUnverifiedGames: app.legacyUnverifiedGames),
          ],
          if (widget.userId == null) const SizedBox(height: 12),
          if (widget.userId == null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Kingdom and relic eligibility', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                  const SizedBox(height: 8),
                  _kvRow('Verified human ranked games', '${app.counters.verifiedRankedGames}'),
                  _kvRow('Wins', '${app.counters.verifiedRankedWins}', color: AscendraColors.success),
                  _kvRow('Draws', '${app.counters.draws}', color: scheme.onSurfaceVariant),
                  _kvRow('Losses', '${app.counters.losses}', color: AscendraColors.danger),
                  _kvRow('Win Rate', '${app.counters.informationalWinRatePercent.toStringAsFixed(1)}%'),
                  const Divider(height: 18),
                  const Text('Kingdom Progression', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                  const SizedBox(height: 6),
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
