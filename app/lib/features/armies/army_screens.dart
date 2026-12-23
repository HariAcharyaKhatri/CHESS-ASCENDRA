import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/progression/progression_engine.dart';
import '../../shared/widgets/piece_asset_widget.dart';
import '../../state/app_state.dart';

class ArmiesScreen extends ConsumerStatefulWidget {
  const ArmiesScreen({super.key});

  @override
  ConsumerState<ArmiesScreen> createState() => _ArmiesScreenState();
}

class _ArmiesScreenState extends ConsumerState<ArmiesScreen> {
  String _search = '';
  String _filter = 'all'; // 'all' | 'owned' | 'locked' | 'favorites'
  bool _sortDesc = false;

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final total = boot.config.bots.length;
    final ownedCount = app.ownedArmies.length;
    final pct = total > 0 ? ((ownedCount / total) * 100).round() : 0;

    final filtered = boot.config.bots.where((b) {
      final matchesSearch = _search.isEmpty ||
          b.armyName.toLowerCase().contains(_search.toLowerCase()) ||
          b.kingName.toLowerCase().contains(_search.toLowerCase());
      final isOwned = app.ownedArmies.containsKey(b.armyId);
      final isFav = app.favoriteArmyIds.contains(b.armyId);
      final matchesFilter = switch (_filter) {
        'owned' => isOwned,
        'locked' => !isOwned,
        'favorites' => isFav,
        _ => true,
      };
      return matchesSearch && matchesFilter;
    }).toList();

    filtered.sort((a, b) => _sortDesc ? b.targetElo.compareTo(a.targetElo) : a.targetElo.compareTo(b.targetElo));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Armies'),
        actions: [
          IconButton(
            tooltip: 'Sort by ELO',
            icon: Icon(_sortDesc ? Icons.arrow_downward : Icons.arrow_upward),
            onPressed: () => setState(() => _sortDesc = !_sortDesc),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Collection: $ownedCount / $total ($pct%)',
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text('${app.apBalance} AP',
                            style: const TextStyle(fontWeight: FontWeight.w800, color: AscendraColors.gold)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: total > 0 ? ownedCount / total : 0,
                      backgroundColor: AscendraColors.borderDark,
                      color: AscendraColors.gold,
                      minHeight: 7,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Standard placeholder pieces shown until custom artwork is uploaded.',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade400),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search army or King name...',
                isDense: true,
              ),
              onChanged: (v) => setState(() => _search = v.trim()),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 38,
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              scrollDirection: Axis.horizontal,
              children: ['all', 'owned', 'locked', 'favorites'].map((f) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(f[0].toUpperCase() + f.substring(1)),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 18),
              itemCount: filtered.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, i) {
                final bot = filtered[i];
                final owned = app.ownedArmies.containsKey(bot.armyId);
                final equipped = app.equippedArmyId == bot.armyId;
                final fav = app.favoriteArmyIds.contains(bot.armyId);
                final bp = app.botProgress[bot.id] ?? BotProgressState(botId: bot.id, unlocked: bot.order == 1);
                final gate = ProgressionEngine.evaluateGate(
                  bot: bot,
                  config: boot.config,
                  verifiedRankedGames: app.counters.verifiedRankedGames,
                );

                return InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => ArmyDetailScreen(bot: bot)),
                    );
                  },
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          PieceAssetWidget(
                            resolver: boot.resolver,
                            armyId: bot.armyId,
                            color: Side.white,
                            role: Role.king,
                            size: 46,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        bot.armyName,
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                                      ),
                                    ),
                                    if (fav) const Icon(Icons.star, size: 16, color: AscendraColors.gold),
                                  ],
                                ),
                                Text(
                                  'King ${bot.kingName} • ${bot.targetElo} ELO',
                                  style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  owned
                                      ? (equipped ? 'Equipped' : 'Owned — Tap to equip')
                                      : 'Conquest ${bp.conquestWins}/${bot.requiredConquestWins} • ${bot.pointsPrice} AP • Vet ${app.counters.verifiedRankedGames}/${bot.veteranGamesRequired}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: owned ? AscendraColors.success : Colors.grey.shade400,
                                  ),
                                ),
                                if (!owned && !gate.isGateSatisfied)
                                  Text(
                                    'Online gate: ${gate.remainingOnlineGames} ranked games left',
                                    style: const TextStyle(fontSize: 10.5, color: AscendraColors.warning),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class ArmyDetailScreen extends ConsumerWidget {
  final BotEntry bot;
  const ArmyDetailScreen({super.key, required this.bot});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);

    final ownership = app.ownedArmies[bot.armyId];
    final owned = ownership != null;
    final equipped = app.equippedArmyId == bot.armyId;
    final fav = app.favoriteArmyIds.contains(bot.armyId);
    final bp = app.botProgress[bot.id] ?? BotProgressState(botId: bot.id, unlocked: bot.order == 1);
    final eval = ProgressionEngine.evaluateArmyUnlock(
      bot: bot,
      config: boot.config,
      botProgress: bp,
      counters: app.counters,
      apBalance: app.apBalance,
      owned: owned,
    );

    final installed = boot.resolver.countInstalledPieces(bot.armyId);

    return Scaffold(
      appBar: AppBar(
        title: Text(bot.armyName),
        actions: [
          IconButton(
            icon: Icon(fav ? Icons.star : Icons.star_border, color: fav ? AscendraColors.gold : null),
            onPressed: () => notifier.toggleFavoriteArmy(bot.armyId),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('King ${bot.kingName} • ${bot.targetElo} ELO • ${bot.difficultyTier}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 6),
                  Text('Custom assets installed: $installed / 12 (fallback to standard active)',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
                  const SizedBox(height: 12),
                  const Text('White Set Preview', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: Role.values
                        .map((r) => PieceAssetWidget(
                              resolver: boot.resolver,
                              armyId: bot.armyId,
                              color: Side.white,
                              role: r,
                              size: 40,
                            ))
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  const Text('Black Set Preview', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: Role.values
                        .map((r) => PieceAssetWidget(
                              resolver: boot.resolver,
                              armyId: bot.armyId,
                              color: Side.black,
                              role: r,
                              size: 40,
                            ))
                        .toList(),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (owned)
            Card(
              color: AscendraColors.success.withValues(alpha: 0.12),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Owned via ${ownership.unlockPath.toUpperCase()}',
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AscendraColors.success)),
                    Text('Acquired: ${ownership.acquiredAt.toLocal().toString().split(" ").first}',
                        style: const TextStyle(fontSize: 12)),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: equipped ? null : () => notifier.equipArmy(bot.armyId),
                        child: Text(equipped ? 'Currently Equipped' : 'Equip Army'),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            _UnlockPathCard(
              title: 'Path A — Conquest${bot.isFinalBoss ? " (Title: Godslayer)" : ""}',
              subtitle:
                  'Defeat ${bot.kingName} ${bot.requiredConquestWins}x in verified campaign games (${eval.conquestCurrent}/${eval.conquestRequired})',
              progress: eval.conquestRequired > 0 ? (eval.conquestCurrent / eval.conquestRequired).clamp(0, 1) : 0,
              note: eval.gate.isPracticeOnly
                  ? 'Requires ${eval.gate.remainingOnlineGames} more verified ranked games.'
                  : 'Complete via Rise of Kings campaign.',
            ),
            const SizedBox(height: 8),
            _UnlockPathCard(
              title: 'Path B — Ascendra Points${bot.isFinalBoss ? " (Title: Ascendant)" : ""}',
              subtitle: 'Spend ${bot.pointsPrice} AP (Current balance: ${app.apBalance} AP)',
              progress: (app.apBalance / bot.pointsPrice).clamp(0, 1),
              note: 'Does NOT mark the Bot defeated or skip campaign order.',
              actionLabel: 'Unlock with AP',
              onAction: eval.currencyEligible
                  ? () {
                      final err = notifier.unlockArmyWithAp(bot);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(err ?? 'Unlocked ${bot.armyName}!')),
                      );
                    }
                  : null,
            ),
            const SizedBox(height: 8),
            _UnlockPathCard(
              title: 'Path C — Online Veteran${bot.isFinalBoss ? " (Title: Eternal Veteran)" : ""}',
              subtitle:
                  '${eval.veteranGamesCurrent}/${eval.veteranGamesRequired} Ranked Games • ${eval.veteranWinsCurrent}/${eval.veteranWinsRequired} Ranked Wins',
              progress: ((eval.veteranGamesCurrent / eval.veteranGamesRequired).clamp(0, 1) +
                      (eval.veteranWinsCurrent / eval.veteranWinsRequired).clamp(0, 1)) /
                  2,
              note: 'No win-rate percentage required. Cumulative counts only.',
              actionLabel: 'Claim Veteran Unlock',
              onAction: eval.veteranEligible
                  ? () {
                      final err = notifier.unlockArmyWithVeteran(bot);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(err ?? 'Unlocked ${bot.armyName}!')),
                      );
                    }
                  : null,
            ),
          ],
        ],
      ),
    );
  }
}

class _UnlockPathCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final double progress;
  final String note;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _UnlockPathCard({
    required this.title,
    required this.subtitle,
    required this.progress,
    required this.note,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
            const SizedBox(height: 4),
            Text(subtitle, style: const TextStyle(fontSize: 12.5)),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: progress,
              color: AscendraColors.gold,
              backgroundColor: AscendraColors.borderDark,
              minHeight: 6,
              borderRadius: BorderRadius.circular(6),
            ),
            const SizedBox(height: 6),
            Text(note, style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400)),
            if (actionLabel != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(onPressed: onAction, child: Text(actionLabel!)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
