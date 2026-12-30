import 'package:material_ui/material_ui.dart';

/// Server-confirmed competitive rating. Category mode uses a named category;
/// legacy deployments retain their historical Overall label.
class OverallRatingCard extends StatelessWidget {
  final num? rating;
  final bool isAi;
  final String? category;
  final VoidCallback? onTap;
  const OverallRatingCard({
    super.key,
    required this.rating,
    this.isAi = false,
    this.category,
    this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final v = rating?.round();
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isAi ? 'OPPONENT STRENGTH' : 'COMPETITIVE RATING',
                      style: TextStyle(
                        color: s.onSurfaceVariant,
                        fontSize: 10,
                        letterSpacing: 1.1,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      v == null ? '—' : '$v',
                      style: TextStyle(
                        fontSize: 34,
                        height: 1,
                        fontWeight: FontWeight.w800,
                        color: s.primary,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      isAi
                          ? 'Elo'
                          : category != null
                          ? '$category Elo · Ranked Human & AI'
                          : 'Overall Elo · All ranked time controls',
                      style: TextStyle(fontSize: 12, color: s.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (onTap != null)
                Icon(Icons.show_chart_rounded, color: s.primary, size: 30)
              else
                Icon(
                  isAi ? Icons.smart_toy_outlined : Icons.leaderboard_outlined,
                  color: s.primary,
                  size: 30,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared inset surface for profile data, leaving visual emphasis to the values.
class ProfilePanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const ProfilePanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
  });

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: s.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: s.outlineVariant),
      ),
      child: child,
    );
  }
}

Color _winColor(ColorScheme s) => s.brightness == Brightness.dark
    ? const Color(0xFF77DCA6)
    : const Color(0xFF237348);
Color _lossColor(ColorScheme s) => s.brightness == Brightness.dark
    ? const Color(0xFFF09CA1)
    : const Color(0xFFAE3440);

/// Display only the record corresponding to the current rating card.
class OverallCompetitiveRecord extends StatelessWidget {
  final Map<String, int> stats;
  const OverallCompetitiveRecord({super.key, required this.stats});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!stats.containsKey('games')) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          for (final entry in [
            ('wins', 'Wins', _winColor(scheme)),
            ('draws', 'Draws', scheme.onSurfaceVariant),
            ('losses', 'Losses', _lossColor(scheme)),
            ('games', 'Matches', scheme.onSurface),
          ])
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    stats.containsKey(entry.$1) ? '${stats[entry.$1]}' : '—',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 20,
                      color: entry.$3,
                    ),
                  ),
                  Text(
                    entry.$2,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 10.5,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Canonical four-pool rating presentation. Missing server values are unknown,
/// not a copy of Rapid or an inferred initial Elo.
const competitiveCategories = ['bullet', 'blitz', 'rapid', 'classical'];
String categoryLabel(String category) => category.isEmpty
    ? ''
    : '${category[0].toUpperCase()}${category.substring(1)}';

String formatAccountJoinDate(DateTime? date) {
  if (date == null) return '—';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final d = date.toLocal();
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

class CompetitiveRatingGrid extends StatelessWidget {
  final Map<String, num> ratings;
  final Map<String, num> peaks;
  final void Function(String)? onCategory;
  final bool showHeading;
  const CompetitiveRatingGrid({
    super.key,
    required this.ratings,
    this.peaks = const {},
    this.onCategory,
    this.showHeading = true,
  });

  @override
  Widget build(BuildContext context) {
    if (!competitiveCategories.any(ratings.containsKey) &&
        ratings.containsKey('overall')) {
      return OverallRatingCard(
        rating: ratings['overall'],
        onTap: onCategory == null ? null : () => onCategory!('overall'),
      );
    }
    final s = Theme.of(context).colorScheme;
    final icons = [
      Icons.bolt_rounded,
      Icons.timer_outlined,
      Icons.speed_rounded,
      Icons.hourglass_bottom_rounded,
    ];
    return ProfilePanel(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showHeading) Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Rating pools',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                ),
                Text(
                  'ELO',
                  style: TextStyle(
                    color: s.onSurfaceVariant,
                    letterSpacing: 1,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < competitiveCategories.length; i++) ...[
            if (i > 0) Divider(height: 1, color: s.outlineVariant),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onCategory == null
                  ? null
                  : () => onCategory!(competitiveCategories[i]),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 3),
                child: Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: s.primary.withValues(alpha: .11),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(icons[i], color: s.primary, size: 18),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        categoryLabel(competitiveCategories[i]),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          ratings[competitiveCategories[i]] == null
                              ? '—'
                              : '${ratings[competitiveCategories[i]]!.round()}',
                          key: ValueKey('rating-${competitiveCategories[i]}'),
                          style: TextStyle(
                            color: s.onSurface,
                            fontSize: 20,
                            height: 1.05,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          peaks[competitiveCategories[i]] == null
                              ? 'Highest —'
                              : 'Highest ${peaks[competitiveCategories[i]]!.round()}',
                          style: TextStyle(
                            color: s.onSurfaceVariant,
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ),
                    if (onCategory != null) ...[
                      const SizedBox(width: 7),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: s.onSurfaceVariant,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _recordPercent(Map<String, int>? stats) {
  final games = stats?['games'];
  final wins = stats?['wins'];
  if (games == null || wins == null || games <= 0) return '—';
  return '${(wins * 100 / games).toStringAsFixed(1)}%';
}

class OnlineRecordCard extends StatelessWidget {
  final Map<String, int> stats;
  final Map<String, Map<String, int>> byCategory;
  final Map<String, Map<String, int>> bySide;
  final int legacyUnverifiedGames;
  const OnlineRecordCard({
    super.key,
    required this.stats,
    this.byCategory = const {},
    this.bySide = const {},
    this.legacyUnverifiedGames = 0,
  });

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final count = stats['games'];
    return ProfilePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Online game statistics',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          ),
          const SizedBox(height: 2),
          Text(
            'Human, friends & online AI · completed games only',
            style: TextStyle(fontSize: 10.5, color: s.onSurfaceVariant),
          ),
          if (count == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Statistics unavailable — refresh when connected.'),
            )
          else ...[
            OverallCompetitiveRecord(stats: stats),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Win rate',
                    style: TextStyle(fontSize: 12, color: s.onSurfaceVariant),
                  ),
                ),
                Text(
                  _recordPercent(stats),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: _winColor(s),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            _WdlBar(stats: stats),
            if (legacyUnverifiedGames > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '$legacyUnverifiedGames legacy unverified games · not rated',
                  style: TextStyle(fontSize: 10.5, color: s.onSurfaceVariant),
                ),
              ),
          ],
          const SizedBox(height: 12),
          _RecordTable(
            title: 'Time control',
            rows: [
              for (final c in competitiveCategories)
                (categoryLabel(c), byCategory[c]),
            ],
          ),
          if (bySide.isNotEmpty) ...[
            const SizedBox(height: 10),
            _RecordTable(
              title: 'Playing side',
              rows: [
                ('As White', bySide['white']),
                ('As Black', bySide['black']),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _WdlBar extends StatelessWidget {
  final Map<String, int> stats;
  const _WdlBar({required this.stats});

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final data = [
      (stats['wins'], _winColor(s)),
      (stats['draws'], s.onSurfaceVariant),
      (stats['losses'], _lossColor(s)),
    ];
    final known = data.every((item) => item.$1 != null && item.$1! >= 0);
    final complete =
        known && data.fold(0, (sum, item) => sum + item.$1!) == stats['games'];
    final segments = known && complete
        ? data.where((item) => item.$1! > 0).toList()
        : <(int?, Color)>[];
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        height: 6,
        child: segments.isEmpty
            ? ColoredBox(color: s.outlineVariant)
            : Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final segment in segments)
                    Expanded(
                      flex: segment.$1!,
                      child: ColoredBox(color: segment.$2),
                    ),
                ],
              ),
      ),
    );
  }
}

class _RecordTable extends StatelessWidget {
  final String title;
  final List<(String, Map<String, int>?)> rows;
  const _RecordTable({required this.title, required this.rows});

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    Widget cell(
      String value, {
      int flex = 1,
      Color? color,
      bool leading = false,
      bool header = false,
    }) => Expanded(
      flex: flex,
      child: Text(
        value,
        textAlign: leading ? TextAlign.start : TextAlign.center,
        style: TextStyle(
          fontSize: header ? 10.5 : 12,
          height: 1.1,
          fontWeight: header ? FontWeight.w600 : FontWeight.w700,
          color: color ?? (header ? s.onSurfaceVariant : s.onSurface),
        ),
      ),
    );
    return Column(
      children: [
        Row(
          children: [
            cell(title, flex: 3, leading: true, header: true),
            cell('W', header: true, color: _winColor(s)),
            cell('D', header: true),
            cell('L', header: true, color: _lossColor(s)),
            cell('Win %', flex: 2, header: true),
          ],
        ),
        const SizedBox(height: 5),
        for (final row in rows) ...[
          Divider(height: 1, color: s.outlineVariant),
          Padding(
            key: ValueKey('record-row-${row.$1}'),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                cell(row.$1, flex: 3, leading: true),
                for (final entry in [
                  ('wins', _winColor(s)),
                  ('draws', s.onSurfaceVariant),
                  ('losses', _lossColor(s)),
                ])
                  cell(row.$2?[entry.$1]?.toString() ?? '—', color: entry.$2),
                cell(_recordPercent(row.$2), flex: 2),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
