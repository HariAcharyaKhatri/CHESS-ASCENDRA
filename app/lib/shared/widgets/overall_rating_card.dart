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
