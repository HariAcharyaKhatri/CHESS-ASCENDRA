import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/progression/progression_engine.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/piece_asset_widget.dart';
import '../../state/app_state.dart';

class ArmiesScreen extends ConsumerStatefulWidget {
  const ArmiesScreen({super.key});

  @override
  ConsumerState<ArmiesScreen> createState() => _ArmiesScreenState();
}

class _ArmiesScreenState extends ConsumerState<ArmiesScreen> {
  String _search = '';
  String _filter = 'all';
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
        title: const Text('Army Collection'),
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
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).cardTheme.color,
                borderRadius: BorderRadius.circular(AscendraRadii.lg),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Collection: $ownedCount / $total ($pct%)', style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text('${app.apBalance} AP', style: const TextStyle(fontWeight: FontWeight.w800, color: AscendraColors.gold)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: total > 0 ? ownedCount / total : 0,
                      backgroundColor: AscendraColors.borderDark,
                      color: AscendraColors.gold,
                      minHeight: 6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'All 27 themed boards & manifests ready. Standard piece placeholders shown until custom artwork arrives.',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade400),
                  ),
                ],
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
            height: 36,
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
                final equipped = app.cosmetics.equippedPieceSetId == bot.armyId;
                final fav = app.favoriteArmyIds.contains(bot.armyId);
                final theme = boot.config.themeFor(bot.armyId, highContrast: app.highContrast);
                final bp = app.botProgress[bot.id] ?? BotProgressState(botId: bot.id, unlocked: bot.order == 1);

                return InkWell(
                  borderRadius: BorderRadius.circular(AscendraRadii.lg),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ArmyDetailScreen(bot: bot))),
                  child: Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          theme.primaryColor.withValues(alpha: 0.25),
                          Theme.of(context).cardTheme.color!,
                        ],
                      ),
                      borderRadius: BorderRadius.circular(AscendraRadii.lg),
                      border: Border.all(
                        color: owned ? theme.accentColor.withValues(alpha: 0.7) : Theme.of(context).dividerColor,
                      ),
                    ),
                    child: Row(
                      children: [
                        MiniBoardPreview(
                          lightSquare: theme.lightSquare,
                          darkSquare: theme.darkSquare,
                          borderColor: theme.boardBorder,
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
                                    child: Text(bot.armyName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                                  ),
                                  if (fav) const Icon(Icons.star, size: 15, color: AscendraColors.gold),
                                  const SizedBox(width: 4),
                                  Text('${bot.targetElo}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: theme.accentColor)),
                                ],
                              ),
                              Text('King ${bot.kingName} • ${bot.difficultyTier}', style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400)),
                              const SizedBox(height: 3),
                              Text(
                                owned
                                    ? (equipped ? 'Owned • Equipped' : 'Owned — Tap to customize')
                                    : 'Conquest ${bp.conquestWins}/${bot.requiredConquestWins} • ${bot.pointsPrice} AP • Vet ${app.counters.verifiedRankedGames}/${bot.veteranGamesRequired}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: owned ? AscendraColors.success : Colors.grey.shade400,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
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

/// Tabbed Army Detail screen supporting previewing all 8 sections
/// (Overview, Pieces, King, Board, Avatar, Sounds, Anims, Unlock) without forcing equip.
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
    final fav = app.favoriteArmyIds.contains(bot.armyId);
    final theme = boot.config.themeFor(bot.armyId, highContrast: app.highContrast);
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

    return DefaultTabController(
      length: 8,
      child: Scaffold(
        appBar: AppBar(
          title: Text(bot.armyName),
          actions: [
            IconButton(
              tooltip: 'Favorite Army',
              icon: Icon(fav ? Icons.star : Icons.star_border, color: fav ? AscendraColors.gold : null),
              onPressed: () => notifier.toggleFavoriteArmy(bot.armyId),
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: 'Overview'),
              Tab(text: 'Pieces'),
              Tab(text: 'King'),
              Tab(text: 'Board'),
              Tab(text: 'Avatar'),
              Tab(text: 'Sounds'),
              Tab(text: 'Anims'),
              Tab(text: 'Unlock'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // 1. Overview
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [theme.primaryColor, theme.secondaryColor]),
                    borderRadius: BorderRadius.circular(AscendraRadii.lg),
                    border: Border.all(color: theme.accentColor),
                  ),
                  child: Row(
                    children: [
                      MiniBoardPreview(lightSquare: theme.lightSquare, darkSquare: theme.darkSquare, borderColor: theme.boardBorder, size: 64),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(bot.armyName, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white)),
                            Text('King ${bot.kingName} • ${bot.targetElo} ELO • ${bot.difficultyTier}',
                                style: const TextStyle(color: Color(0xFFDDE2EB), fontSize: 12)),
                            const SizedBox(height: 6),
                            Text(
                              owned ? 'Owned via ${ownership.unlockPath.toUpperCase()}' : 'Preview Only — Locked',
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: owned ? AscendraColors.success : theme.accentColor),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(bot.description, style: const TextStyle(fontSize: 13.5, height: 1.4)),
                const SizedBox(height: 10),
                Text('Custom pieces uploaded: $installed / 12 (standard SVG fallback active).',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
                if (owned) ...[
                  const SizedBox(height: 14),
                  ElevatedButton(
                    onPressed: () {
                      notifier.updateCosmetics(
                        app.cosmetics.copyWith(equippedPieceSetId: bot.armyId, equippedBoardThemeId: bot.armyId),
                      );
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Equipped ${bot.armyName} pieces & board theme!')),
                      );
                    },
                    child: const Text('Equip Piece Set & Board Theme'),
                  ),
                ],
              ],
            ),
            // 2. Pieces (White & Black 12 pieces)
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text('White Set (6 pieces)', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: Role.values
                      .map((r) => Column(
                            children: [
                              PieceAssetWidget(resolver: boot.resolver, armyId: bot.armyId, color: Side.white, role: r, size: 48),
                              Text(r.name, style: const TextStyle(fontSize: 11)),
                            ],
                          ))
                      .toList(),
                ),
                const SizedBox(height: 20),
                const Text('Black Set (6 pieces)', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: Role.values
                      .map((r) => Column(
                            children: [
                              PieceAssetWidget(resolver: boot.resolver, armyId: bot.armyId, color: Side.black, role: r, size: 48),
                              Text(r.name, style: const TextStyle(fontSize: 11)),
                            ],
                          ))
                      .toList(),
                ),
              ],
            ),
            // 3. King
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Center(
                  child: PlayerAvatarWidget(
                    resolver: boot.resolver,
                    armyId: bot.armyId,
                    pieceColor: Side.black,
                    pieceRole: Role.king,
                    frameColor: theme.accentColor,
                    backdropColor: theme.primaryColor,
                    size: 96,
                  ),
                ),
                const SizedBox(height: 12),
                Center(child: Text(bot.kingName, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
                Center(child: Text('${bot.personality} • ${bot.difficultyTier} • ${bot.targetElo} ELO', style: TextStyle(color: Colors.grey.shade400))),
                const SizedBox(height: 12),
                Text(bot.playingStyle, textAlign: TextAlign.center),
                const SizedBox(height: 10),
                Text('Portrait hook: ${theme.kingPortrait} (neutral placeholder until uploaded)',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
              ],
            ),
            // 4. Board theme preview
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Center(
                  child: MiniBoardPreview(
                    lightSquare: theme.lightSquare,
                    darkSquare: theme.darkSquare,
                    borderColor: theme.boardBorder,
                    size: 220,
                  ),
                ),
                const SizedBox(height: 14),
                Text('${bot.armyName} Battlefield Theme', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(height: 10),
                ElevatedButton(
                  onPressed: owned
                      ? () {
                          notifier.updateCosmetics(app.cosmetics.copyWith(equippedBoardThemeId: bot.armyId));
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${bot.armyName} board equipped!')));
                        }
                      : null,
                  child: Text(owned ? 'Equip Board Theme' : 'Unlock Army to Equip Board'),
                ),
              ],
            ),
            // 5. Profile Avatar Cosmetics (all 12 piece variants!)
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  owned
                      ? 'Tap any of the 12 piece variants to equip as your Profile Avatar.'
                      : 'Previewing all 12 avatar variants (unlock army to equip).',
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400),
                ),
                const SizedBox(height: 12),
                GridView.count(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisCount: 4,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  children: [
                    for (final c in Side.values)
                      for (final r in Role.values)
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: owned
                              ? () {
                                  notifier.updateCosmetics(
                                    app.cosmetics.copyWith(
                                      avatarArmyId: bot.armyId,
                                      avatarPieceColor: c,
                                      avatarPieceRole: r,
                                    ),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Avatar set: ${bot.armyName} ${c.name} ${r.name}!')),
                                  );
                                }
                              : null,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              PlayerAvatarWidget(
                                resolver: boot.resolver,
                                armyId: bot.armyId,
                                pieceColor: c,
                                pieceRole: r,
                                frameColor: theme.accentColor,
                                backdropColor: theme.primaryColor,
                                size: 48,
                              ),
                              const SizedBox(height: 2),
                              Text('${c == Side.white ? "W" : "B"} ${r.name}', style: const TextStyle(fontSize: 10)),
                            ],
                          ),
                        ),
                  ],
                ),
              ],
            ),
            // 6. Sounds manifest
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Sound Pack Manifest (${bot.armyId})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 8),
                _ManifestRow('Move', theme.moveSound),
                _ManifestRow('Capture', theme.captureSound),
                _ManifestRow('Check', theme.checkSound),
                _ManifestRow('Promotion', theme.promotionSound),
                _ManifestRow('Victory', theme.victorySound),
                _ManifestRow('Defeat', theme.defeatSound),
              ],
            ),
            // 7. Animations manifest
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Animation Manifest (${bot.armyId})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 8),
                _ManifestRow('Victory Animation', theme.victoryAnimation),
                _ManifestRow('Promotion Animation', theme.promotionAnimation),
                _ManifestRow('Unlock Animation', theme.unlockAnimation),
                const SizedBox(height: 10),
                Text('Animations remain lightweight vector effects and honor Reduced Motion settings.',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
              ],
            ),
            // 8. Unlock Requirements (all 3 paths!)
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (owned)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AscendraColors.success.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(AscendraRadii.lg),
                      border: Border.all(color: AscendraColors.success),
                    ),
                    child: Text('Owned permanently via ${ownership.unlockPath.toUpperCase()}.',
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AscendraColors.success)),
                  )
                else ...[
                  _UnlockCard(
                    title: 'Path A — Conquest${bot.isFinalBoss ? " (Godslayer)" : ""}',
                    subtitle: 'Defeat ${bot.kingName} ${bot.requiredConquestWins}x (${eval.conquestCurrent}/${eval.conquestRequired})',
                    progress: eval.conquestRequired > 0 ? (eval.conquestCurrent / eval.conquestRequired).clamp(0, 1) : 0,
                    note: eval.gate.isPracticeOnly ? 'Gate: ${eval.gate.remainingOnlineGames} more verified ranked games needed.' : 'Play via Rise of Kings campaign.',
                  ),
                  const SizedBox(height: 8),
                  _UnlockCard(
                    title: 'Path B — Ascendra Points${bot.isFinalBoss ? " (Ascendant)" : ""}',
                    subtitle: '${bot.pointsPrice} AP (Balance: ${app.apBalance} AP)',
                    progress: (app.apBalance / bot.pointsPrice).clamp(0, 1),
                    note: 'Never skips campaign opponents.',
                    actionLabel: 'Unlock with AP',
                    onAction: eval.currencyEligible
                        ? () {
                            final err = notifier.unlockArmyWithAp(bot);
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err ?? 'Unlocked ${bot.armyName}!')));
                          }
                        : null,
                  ),
                  const SizedBox(height: 8),
                  _UnlockCard(
                    title: 'Path C — Online Veteran${bot.isFinalBoss ? " (Eternal Veteran)" : ""}',
                    subtitle: '${eval.veteranGamesCurrent}/${eval.veteranGamesRequired} Games • ${eval.veteranWinsCurrent}/${eval.veteranWinsRequired} Wins',
                    progress: ((eval.veteranGamesCurrent / eval.veteranGamesRequired).clamp(0, 1) +
                            (eval.veteranWinsCurrent / eval.veteranWinsRequired).clamp(0, 1)) /
                        2,
                    note: 'Cumulative counts only. ZERO win-rate percentage rule.',
                    actionLabel: 'Claim Veteran Unlock',
                    onAction: eval.veteranEligible
                        ? () {
                            final err = notifier.unlockArmyWithVeteran(bot);
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err ?? 'Unlocked ${bot.armyName}!')));
                          }
                        : null,
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ManifestRow extends StatelessWidget {
  final String label;
  final String path;
  const _ManifestRow(this.label, this.path);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Theme.of(context).cardTheme.color,
          borderRadius: BorderRadius.circular(AscendraRadii.md),
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
            Text(path, style: TextStyle(fontSize: 11, color: Colors.grey.shade400)),
          ],
        ),
      ),
    );
  }
}

class _UnlockCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final double progress;
  final String note;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _UnlockCard({
    required this.title,
    required this.subtitle,
    required this.progress,
    required this.note,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Theme.of(context).cardTheme.color,
        borderRadius: BorderRadius.circular(AscendraRadii.lg),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
          const SizedBox(height: 3),
          Text(subtitle, style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: progress, color: AscendraColors.gold, backgroundColor: AscendraColors.borderDark, minHeight: 5),
          ),
          const SizedBox(height: 5),
          Text(note, style: TextStyle(fontSize: 11, color: Colors.grey.shade400)),
          if (actionLabel != null) ...[
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: ElevatedButton(onPressed: onAction, child: Text(actionLabel!))),
          ],
        ],
      ),
    );
  }
}
