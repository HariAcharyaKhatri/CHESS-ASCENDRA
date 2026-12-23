import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/progression/progression_engine.dart';
import '../../domain/services/kingdoms_pack_manifest.dart';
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
                    '27 collectible kingdoms + free starter Starlight — Jelly Slimes. Installing art never bypasses unlocks.',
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
              itemCount: filtered.length + (boot.config.kingdomsPack != null && _filter != 'locked' && _filter != 'favorites' ? 1 : 0),
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, i) {
                final showStarter = boot.config.kingdomsPack != null && _filter != 'locked' && _filter != 'favorites';
                if (showStarter && i == 0) {
                  final starter = boot.config.kingdomsPack!.playerStarter;
                  final starterEquipped = app.cosmetics.equippedPieceSetId == starter.armyId;
                  final starterColor = parseHexColor(starter.accentHex);
                  return InkWell(
                    borderRadius: BorderRadius.circular(AscendraRadii.lg),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => StarlightDetailScreen(entry: starter)),
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [
                            starterColor.withValues(alpha: 0.28),
                            Theme.of(context).cardTheme.color ?? Theme.of(context).colorScheme.surfaceContainerLow,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(AscendraRadii.lg),
                        border: Border.all(
                          color: starterEquipped ? starterColor : Theme.of(context).dividerColor,
                          width: starterEquipped ? 1.5 : 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          KingAvatarWidget(
                            resolver: boot.resolver,
                            armyId: starter.armyId,
                            frameColor: starterColor,
                            backdropColor: const Color(0xFF282040),
                            size: 48,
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
                                        '${starter.name} — ${starter.armyName}',
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                                      ),
                                    ),
                                    Text(
                                      'STARTER',
                                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: starterColor),
                                    ),
                                  ],
                                ),
                                Text(
                                  'Free player appearance • Does NOT count toward 0/27',
                                  style: TextStyle(fontSize: 11, color: Colors.grey.shade400),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  starterEquipped
                                      ? 'Equipped • Tap to view pieces, avatars & sounds'
                                      : 'Available • Tap to equip or preview',
                                  style: const TextStyle(fontSize: 10.5, color: AscendraColors.success),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final bot = filtered[showStarter ? i - 1 : i];
                final owned = app.ownedArmies.containsKey(bot.armyId);
                final equipped = app.cosmetics.equippedPieceSetId == bot.armyId;
                final fav = app.favoriteArmyIds.contains(bot.armyId);
                final theme = boot.config.themeFor(bot.armyId, highContrast: app.highContrast);
                final packEntry = boot.config.kingdomsPack?.entryForArmy(bot.armyId);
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
                          Theme.of(context).cardTheme.color ?? Theme.of(context).colorScheme.surfaceContainerLow,
                        ],
                      ),
                      borderRadius: BorderRadius.circular(AscendraRadii.lg),
                      border: Border.all(
                        color: owned ? theme.accentColor.withValues(alpha: 0.7) : Theme.of(context).dividerColor,
                      ),
                    ),
                    child: Row(
                      children: [
                        KingAvatarWidget(
                          resolver: boot.resolver,
                          armyId: bot.armyId,
                          frameColor: owned ? theme.accentColor : theme.boardBorder,
                          backdropColor: theme.secondaryColor,
                          size: 48,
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
                              Text(
                                'King ${bot.kingName} • ${bot.difficultyTier}'
                                '${packEntry?.kingdom != null ? " • ${packEntry!.kingdom}" : ""}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400),
                              ),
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
    final packEntry = boot.config.kingdomsPack?.entryForArmy(bot.armyId);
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
    String roleCode(Role r) => switch (r) {
          Role.king => 'K',
          Role.queen => 'Q',
          Role.rook => 'R',
          Role.bishop => 'B',
          Role.knight => 'N',
          Role.pawn => 'P',
        };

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
                      KingAvatarWidget(
                        resolver: boot.resolver,
                        armyId: bot.armyId,
                        frameColor: theme.accentColor,
                        backdropColor: theme.primaryColor,
                        size: 64,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(bot.armyName, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white)),
                            Text(
                              'King ${bot.kingName} • ${bot.targetElo} ELO • ${bot.difficultyTier}'
                              '${packEntry?.kingdom != null ? "\n${packEntry!.kingdom}" : ""}',
                              style: const TextStyle(color: Color(0xFFDDE2EB), fontSize: 12),
                            ),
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
                Text(
                  installed == 12
                      ? 'Artwork status: $installed / 12 official fantasy pieces installed offline.'
                      : 'Artwork status: $installed / 12 installed (standard SVG fallback active for missing entries).',
                  style: TextStyle(fontSize: 12, color: installed == 12 ? AscendraColors.success : Colors.grey.shade400),
                ),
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
                  runSpacing: 14,
                  children: const [Role.king, Role.queen, Role.rook, Role.bishop, Role.knight, Role.pawn]
                      .map((r) => SizedBox(
                            width: 96,
                            child: Column(
                              children: [
                                PieceAssetWidget(resolver: boot.resolver, armyId: bot.armyId, color: Side.white, role: r, size: 54),
                                const SizedBox(height: 4),
                                Text(
                                  packEntry?.pieceNameForRoleCode(roleCode(r)) ?? r.name,
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                ),
                                Text(r.name, style: TextStyle(fontSize: 10, color: Colors.grey.shade400)),
                              ],
                            ),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 20),
                const Text('Black Set (6 pieces)', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 14,
                  children: const [Role.king, Role.queen, Role.rook, Role.bishop, Role.knight, Role.pawn]
                      .map((r) => SizedBox(
                            width: 96,
                            child: Column(
                              children: [
                                PieceAssetWidget(resolver: boot.resolver, armyId: bot.armyId, color: Side.black, role: r, size: 54),
                                const SizedBox(height: 4),
                                Text(
                                  packEntry?.pieceNameForRoleCode(roleCode(r)) ?? r.name,
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                ),
                                Text(r.name, style: TextStyle(fontSize: 10, color: Colors.grey.shade400)),
                              ],
                            ),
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
                  child: KingAvatarWidget(
                    resolver: boot.resolver,
                    armyId: bot.armyId,
                    frameColor: theme.accentColor,
                    backdropColor: theme.primaryColor,
                    size: 112,
                  ),
                ),
                const SizedBox(height: 12),
                Center(child: Text(bot.kingName, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
                if (packEntry?.kingdom != null)
                  Center(child: Text(packEntry!.kingdom!, style: TextStyle(color: theme.accentColor, fontWeight: FontWeight.w700))),
                const SizedBox(height: 4),
                Center(child: Text('${bot.personality} • ${bot.difficultyTier} • ${bot.targetElo} ELO', style: TextStyle(color: Colors.grey.shade400))),
                const SizedBox(height: 12),
                Text(bot.playingStyle, textAlign: TextAlign.center),
                if (packEntry?.loreHi != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).cardTheme.color,
                      borderRadius: BorderRadius.circular(AscendraRadii.md),
                      border: Border.all(color: theme.accentColor.withValues(alpha: 0.4)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Kingdom Lore (हिंदी)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: theme.accentColor)),
                        const SizedBox(height: 6),
                        if (packEntry!.loreHi!.personality.isNotEmpty)
                          Text('व्यक्तित्व: ${packEntry.loreHi!.personality}', style: const TextStyle(fontSize: 12.5, height: 1.35)),
                        if (packEntry.loreHi!.style.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text('शैली: ${packEntry.loreHi!.style}', style: const TextStyle(fontSize: 12.5, height: 1.35)),
                          ),
                        if (packEntry.loreHi!.story.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(packEntry.loreHi!.story, style: const TextStyle(fontSize: 12.5, height: 1.4)),
                          ),
                        if (packEntry.loreHi!.taunt.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text('“${packEntry.loreHi!.taunt}”',
                                style: TextStyle(fontSize: 12.5, fontStyle: FontStyle.italic, color: theme.accentColor)),
                          ),
                      ],
                    ),
                  ),
                ],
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
            // 6. Sounds (real supplied MP3 cues with explicit Listen buttons)
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  packEntry != null && packEntry.soundName.isNotEmpty
                      ? '${packEntry.soundName} Sound Pack'
                      : '${bot.armyName} Sound Pack',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5),
                ),
                if (packEntry != null && packEntry.soundLabelHi.isNotEmpty)
                  Text(packEntry.soundLabelHi, style: TextStyle(fontSize: 12.5, color: theme.accentColor)),
                const SizedBox(height: 10),
                for (final cue in const ['select', 'K', 'Q', 'R', 'B', 'N', 'P'])
                  _SoundPreviewRow(
                    title: cue == 'select'
                        ? 'Army Selection (${packEntry?.soundName ?? "Select"})'
                        : '${packEntry?.pieceNameForRoleCode(cue) ?? cue} ($cue)',
                    durationMs: packEntry?.soundClips[cue]?.durationMs,
                    available: boot.resolver.resolveSoundClip(bot.armyId, cue) != null,
                    onPlay: () => notifier.playArmyClip(bot.armyId, cue),
                  ),
                const SizedBox(height: 6),
                Text(
                  'Both White and Black share each role clip. Special events (check, checkmate, victory, defeat) use standard WAV cues without masking checkmate.',
                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400),
                ),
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

class StarlightDetailScreen extends ConsumerWidget {
  final KingdomEntry entry;
  const StarlightDetailScreen({super.key, required this.entry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final accent = parseHexColor(entry.accentHex);
    final equipped = app.cosmetics.equippedPieceSetId == entry.armyId;
    final installed = boot.resolver.countInstalledPieces(entry.armyId);

    String roleCode(Role r) => switch (r) {
          Role.king => 'K',
          Role.queen => 'Q',
          Role.rook => 'R',
          Role.bishop => 'B',
          Role.knight => 'N',
          Role.pawn => 'P',
        };

    return Scaffold(
      appBar: AppBar(title: Text('${entry.name} — ${entry.armyName}')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [accent.withValues(alpha: 0.55), const Color(0xFF1A1629)]),
              borderRadius: BorderRadius.circular(AscendraRadii.lg),
              border: Border.all(color: accent),
            ),
            child: Row(
              children: [
                KingAvatarWidget(resolver: boot.resolver, armyId: entry.armyId, frameColor: accent, size: 68),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${entry.name} — ${entry.armyName}',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white)),
                      const Text('Free Player Starter • Separate from Mochi (does NOT count toward 0/27)',
                          style: TextStyle(fontSize: 11.5, color: Color(0xFFDDE2EB))),
                      const SizedBox(height: 4),
                      Text('$installed / 12 starter PNG pieces installed offline',
                          style: TextStyle(fontSize: 11, color: accent, fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: equipped
                ? null
                : () {
                    notifier.updateCosmetics(
                      app.cosmetics.copyWith(equippedPieceSetId: entry.armyId, soundPackId: entry.armyId),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Equipped Starlight — Jelly Slimes starter set!')),
                    );
                  },
            child: Text(equipped ? 'Currently Equipped' : 'Equip Starlight Starter Set'),
          ),
          const SizedBox(height: 16),
          const Text('White Pieces', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: const [Role.king, Role.queen, Role.rook, Role.bishop, Role.knight, Role.pawn]
                .map((r) => SizedBox(
                      width: 96,
                      child: Column(
                        children: [
                          PieceAssetWidget(resolver: boot.resolver, armyId: entry.armyId, color: Side.white, role: r, size: 54),
                          Text(entry.pieceNameForRoleCode(roleCode(r)), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11)),
                        ],
                      ),
                    ))
                .toList(),
          ),
          const SizedBox(height: 16),
          const Text('Black Pieces', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: const [Role.king, Role.queen, Role.rook, Role.bishop, Role.knight, Role.pawn]
                .map((r) => SizedBox(
                      width: 96,
                      child: Column(
                        children: [
                          PieceAssetWidget(resolver: boot.resolver, armyId: entry.armyId, color: Side.black, role: r, size: 54),
                          Text(entry.pieceNameForRoleCode(roleCode(r)), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11)),
                        ],
                      ),
                    ))
                .toList(),
          ),
          const SizedBox(height: 16),
          Text('${entry.soundName} (${entry.soundLabelHi})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 8),
          for (final cue in const ['select', 'K', 'Q', 'R', 'B', 'N', 'P'])
            _SoundPreviewRow(
              title: cue == 'select' ? 'Army Selection (${entry.soundName})' : '${entry.pieceNameForRoleCode(cue)} ($cue)',
              durationMs: entry.soundClips[cue]?.durationMs,
              available: boot.resolver.resolveSoundClip(entry.armyId, cue) != null,
              onPlay: () => notifier.playArmyClip(entry.armyId, cue),
            ),
        ],
      ),
    );
  }
}

class _SoundPreviewRow extends StatelessWidget {
  final String title;
  final int? durationMs;
  final bool available;
  final VoidCallback onPlay;

  const _SoundPreviewRow({
    required this.title,
    this.durationMs,
    required this.available,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).cardTheme.color,
          borderRadius: BorderRadius.circular(AscendraRadii.md),
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                  Text(
                    available
                        ? 'MP3 bundled offline${durationMs != null ? " • ${durationMs}ms" : ""}'
                        : 'Fallback standard cue',
                    style: TextStyle(fontSize: 11, color: available ? AscendraColors.success : Colors.grey.shade400),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Listen',
              icon: const Icon(Icons.volume_up, color: AscendraColors.gold),
              onPressed: onPlay,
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
