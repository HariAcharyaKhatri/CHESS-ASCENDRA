import 'package:material_ui/material_ui.dart';

/// Server-confirmed competitive rating. Category mode uses a named category;
/// legacy deployments retain their historical Overall label.
class OverallRatingCard extends StatelessWidget {
  final num? rating;
  final bool isAi;
  final String? category;
  final VoidCallback? onTap;
  const OverallRatingCard({super.key, required this.rating, this.isAi = false, this.category, this.onTap});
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
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(isAi ? 'OPPONENT STRENGTH' : 'COMPETITIVE RATING',
                style: TextStyle(color: s.onSurfaceVariant, fontSize: 10, letterSpacing: 1.1, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(v == null ? '—' : '$v', style: TextStyle(fontSize: 34, height: 1, fontWeight: FontWeight.w800, color: s.primary)),
              const SizedBox(height: 7),
              Text(isAi ? 'Elo' : category != null ? '$category Elo · Ranked Human & AI' : 'Overall Elo · All ranked time controls', style: TextStyle(fontSize: 12, color: s.onSurfaceVariant)),
            ])),
            if (onTap != null) Icon(Icons.show_chart_rounded, color: s.primary, size: 30)
            else Icon(isAi ? Icons.smart_toy_outlined : Icons.leaderboard_outlined, color: s.primary, size: 30),
          ]),
        ),
      ),
    );
  }
}

/// Display only the record corresponding to the current rating card.
class OverallCompetitiveRecord extends StatelessWidget {
  final Map<String, int> stats;
  const OverallCompetitiveRecord({super.key, required this.stats});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!stats.containsKey('games')) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
      child: Wrap(alignment: WrapAlignment.spaceAround, spacing: 18, runSpacing: 8, children: [
        for (final entry in [('wins','Wins'), ('losses','Losses'), ('draws','Draws'), ('games','Matches')])
          Column(mainAxisSize: MainAxisSize.min, children: [
            Text('${stats[entry.$1] ?? 0}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20)),
            Text(entry.$2, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11)),
          ]),
      ]),
    );
  }
}

/// Canonical four-pool rating presentation. Missing server values are unknown,
/// not a copy of Rapid or an inferred initial Elo.
const competitiveCategories = ['bullet', 'blitz', 'rapid', 'classical'];
String categoryLabel(String category) =>
    category.isEmpty ? '' : '${category[0].toUpperCase()}${category.substring(1)}';

String formatAccountJoinDate(DateTime? date) {
  if (date == null) return '—';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final d = date.toLocal();
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

class CompetitiveRatingGrid extends StatelessWidget {
  final Map<String, num> ratings;
  final Map<String, num> peaks;
  final void Function(String)? onCategory;
  const CompetitiveRatingGrid({super.key, required this.ratings, this.peaks = const {}, this.onCategory});

  @override
  Widget build(BuildContext context) {
    if (!competitiveCategories.any(ratings.containsKey) && ratings.containsKey('overall')) {
      return OverallRatingCard(rating: ratings['overall'], onTap: onCategory == null ? null : () => onCategory!('overall'));
    }
    final scheme = Theme.of(context).colorScheme;
    final icons = [Icons.bolt, Icons.timer_outlined, Icons.speed, Icons.hourglass_bottom];
    return Column(children: [
      for (var row = 0; row < 2; row++)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [
            for (var col = 0; col < 2; col++) ...[
              if (col > 0) const SizedBox(width: 8),
              Expanded(child: Builder(builder: (context) {
                final i = row * 2 + col;
                final category = competitiveCategories[i];
                final rating = ratings[category];
                final peak = peaks[category];
                return Card(
                  margin: EdgeInsets.zero,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: onCategory == null ? null : () => onCategory!(category),
                    child: Padding(
                      padding: const EdgeInsets.all(13),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [Icon(icons[i], size: 17, color: scheme.primary), const SizedBox(width: 6), Flexible(child: Text(categoryLabel(category), style: TextStyle(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600)))]),
                        const SizedBox(height: 5),
                        Text(rating == null ? '—' : '${rating.round()}', key: ValueKey('rating-$category'), style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w800, fontSize: 26)),
                        Text(peak == null ? 'Highest —' : 'Highest ${peak.round()}', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant)),
                      ]),
                    ),
                  ),
                );
              })),
            ],
          ]),
        ),
    ]);
  }
}

class OnlineRecordCard extends StatelessWidget {
  final Map<String, int> stats;
  final Map<String, Map<String, int>> byCategory;
  final Map<String, Map<String, int>> bySide;
  const OnlineRecordCard({super.key, required this.stats, this.byCategory = const {}, this.bySide = const {}});

  @override
  Widget build(BuildContext context) {
    String record(Map<String, int>? raw) => raw == null || !raw.containsKey('games')
      ? '—'
      : '${raw['wins'] ?? 0}W · ${raw['draws'] ?? 0}D · ${raw['losses'] ?? 0}L';
    final count = stats['games'];
    final wins = stats['wins'];
    final pct = count == null || wins == null ? '—'
      : '${(count == 0 ? 0.0 : wins * 100 / count).toStringAsFixed(1)}%';
    final scheme = Theme.of(context).colorScheme;
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Online game statistics', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        const SizedBox(height: 4),
        Text('Human, friends and online AI • excludes offline and aborted games', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
        if (count == null) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('Statistics unavailable — refresh when connected.'))
        else OverallCompetitiveRecord(stats: stats),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('Win rate'), Text(pct, style: const TextStyle(fontWeight: FontWeight.w700))]),
        const Divider(height: 22),
        for (final c in competitiveCategories)
          Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(
            children: [Expanded(child: Text(categoryLabel(c))), Text(record(byCategory[c]))],
          )),
        if (bySide.isNotEmpty) ...[
          const Divider(height: 22),
          for (final side in ['white', 'black'])
            Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(
              children: [Expanded(child: Text('As ${categoryLabel(side)}')), Text(record(bySide[side]))],
            )),
        ],
      ],
    )));
  }
}
