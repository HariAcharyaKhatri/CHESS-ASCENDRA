import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/progression/progression_engine.dart';
import '../../domain/services/kingdoms_pack_manifest.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/journey_map_widget.dart';
import '../../shared/widgets/king_picker_widgets.dart';
import '../../shared/widgets/piece_asset_widget.dart';
import '../../state/app_state.dart';

/// Legacy route alias preserving deep links / tests that reference `ArmiesScreen`.
class ArmiesScreen extends StatelessWidget {
  const ArmiesScreen({super.key});

  @override
  Widget build(BuildContext context) => const KingdomsScreen();
}

/// Redesign "Kingdoms" hub with two views:
///  0. Collection — paged 3x3 portrait grid (ownership semantics) + separate Starlight starter bar
///  1. Journey — 3 original vector-scenery serpentine maps with single-shot jump animation
class KingdomsScreen extends ConsumerStatefulWidget {
  final int initialView; // 0 = Collection, 1 = Journey
  const KingdomsScreen({super.key, this.initialView = 0});

  @override
  ConsumerState<KingdomsScreen> createState() => _KingdomsScreenState();
}

class _KingdomsScreenState extends ConsumerState<KingdomsScreen> {
  late int _view; // 0 = Collection, 1 = Journey
  late PageController _pageCtrl;
  int _page = 0;
  bool _initialized = false;

  // Optional Collection filters (hidden until toggled)
  bool _showSearch = false;
  bool _listMode = false;
  String _filter = 'all'; // all | owned | locked | favorites
  bool _sortDesc = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _view = widget.initialView.clamp(0, 1);
  }

  @override
  void dispose() {
    if (_initialized) _pageCtrl.dispose();
    super.dispose();
  }

  void _initPage(int initialPage) {
    if (_initialized) return;
    _initialized = true;
    _page = initialPage.clamp(0, 2);
    _pageCtrl = PageController(initialPage: _page);
  }

  void _setPage(int next) {
    final safe = next.clamp(0, 2);
    setState(() => _page = safe);
    if (_pageCtrl.hasClients) {
      _pageCtrl.animateToPage(
        safe,
        duration: ref.read(appStateProvider).animationPolicy.normal,
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final bots = boot.config.bots;
    final chapters = deriveEloChapters(bots);
    final currentIdx = app.currentCampaignIndex(bots);
    final currentChapter = (currentIdx ~/ 9).clamp(0, chapters.length - 1);
    final cleared = app.clearedCampaignCount(bots);
    final ownedCount = app.ownedArmies.length;
    final isJourney = _view == 1;
    final scheme = Theme.of(context).colorScheme;

    // When a genuine pending campaign jump awaits animation on Journey, start on the source chapter!
    final jumpStartChapter = isJourney && app.hasPendingCampaignJump
        ? ((app.pendingCampaignJumpFromOrder! - 1) ~/ 9).clamp(0, chapters.length - 1)
        : currentChapter;
    _initPage(jumpStartChapter);

    final isFiltering = _query.isNotEmpty || _filter != 'all' || _sortDesc;
    final filtered = bots.where((b) {
      final matchesQ = _query.isEmpty ||
          b.armyName.toLowerCase().contains(_query.toLowerCase()) ||
          b.kingName.toLowerCase().contains(_query.toLowerCase()) ||
          b.targetElo.toString().contains(_query);
      final owned = app.ownedArmies.containsKey(b.armyId);
      final fav = app.favoriteArmyIds.contains(b.armyId);
      final matchesF = switch (_filter) {
        'owned' => owned,
        'locked' => !owned,
        'favorites' => fav,
        _ => true,
      };
      return matchesQ && matchesF;
    }).toList();
    if (_sortDesc) {
      filtered.sort((a, b) => b.targetElo.compareTo(a.targetElo));
    }

    final starter = boot.config.kingdomsPack?.playerStarter;
    final currentBot = bots[currentIdx.clamp(0, bots.length - 1)];

    return Scaffold(
      appBar: AppBar(
        title: Text('Kingdoms', style: AscendraTheme.serifStyle(context, fontSize: 28)),
        actions: [
          if (!isJourney)
            IconButton(
              tooltip: _showSearch ? 'Hide filters' : 'Search & filter collection',
              icon: Icon(_showSearch ? Icons.close : Icons.search, size: 22),
              onPressed: () => setState(() => _showSearch = !_showSearch),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                isJourney ? '$cleared / 27 cleared' : '$ownedCount / 27 owned',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: scheme.secondary,
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AscendraSpace.sideMargin),
          child: Column(
            children: [
              // 2-way Collection | Journey switch
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, icon: Icon(Icons.grid_view_rounded, size: 17), label: Text('Collection')),
                    ButtonSegment(value: 1, icon: Icon(Icons.map_outlined, size: 17), label: Text('Journey')),
                  ],
                  selected: {_view},
                  onSelectionChanged: (s) {
                    setState(() {
                      _view = s.first;
                      if (_view == 1) _showSearch = false;
                    });
                  },
                ),
              ),

              if (!isJourney && _showSearch) ...[
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search army, King, or Elo',
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _query = v.trim()),
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final f in const ['all', 'owned', 'locked', 'favorites'])
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(f[0].toUpperCase() + f.substring(1)),
                            selected: _filter == f,
                            onSelected: (_) => setState(() => _filter = f),
                          ),
                        ),
                      FilterChip(
                        label: const Text('High Elo'),
                        selected: _sortDesc,
                        onSelected: (v) => setState(() => _sortDesc = v),
                      ),
                      const SizedBox(width: 6),
                      FilterChip(
                        label: const Text('List'),
                        selected: _listMode,
                        onSelected: (v) => setState(() => _listMode = v),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
              ],

              // Hide Elo chapter tabs when collection filter/list narrows results
              if (isJourney || (!isFiltering && !_listMode))
                EloRangeTabs(
                  chapters: chapters,
                  activeIndex: _page.clamp(0, chapters.length - 1),
                  onSelect: _setPage,
                ),

              Expanded(
                child: isJourney
                    ? Padding(
                        padding: const EdgeInsets.only(top: 10, bottom: 6),
                        child: PageView.builder(
                          controller: _pageCtrl,
                          itemCount: chapters.length,
                          onPageChanged: (i) => setState(() => _page = i),
                          itemBuilder: (_, i) {
                            final range = chapters[i];
                            return JourneyChapterMap(
                              chapterIndex: i,
                              chapterBots: bots.sublist(range.start, range.end),
                              currentGlobalIndex: currentIdx,
                              onRequestChapterChange: _setPage,
                              onTapNode: (b) => showKingDetailSheet(context, ref, bot: b),
                            );
                          },
                        ),
                      )
                    : (_listMode || isFiltering
                        ? (filtered.isEmpty
                            ? Center(
                                child: Text(
                                  'No armies match your filter.',
                                  style: TextStyle(color: scheme.onSurfaceVariant),
                                ),
                              )
                            : _listMode
                                ? ListView.separated(
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                    itemCount: filtered.length,
                                    separatorBuilder: (_, _) => const Divider(height: 1),
                                    itemBuilder: (_, i) {
                                      final b = filtered[i];
                                      final owned = app.ownedArmies.containsKey(b.armyId);
                                      return ListTile(
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                        leading: KingMedallionAvatar(
                                          resolver: boot.resolver,
                                          armyId: b.armyId,
                                          size: 44,
                                          state: owned ? MedallionState.owned : MedallionState.locked,
                                        ),
                                        title: Text(b.armyName, style: const TextStyle(fontWeight: FontWeight.w700)),
                                        subtitle: Text('King ${b.kingName} · ${b.targetElo} Elo'),
                                        trailing: Text(
                                          owned ? 'Owned' : '${b.pointsPrice} AP',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: owned ? AscendraColors.success : scheme.onSurfaceVariant,
                                          ),
                                        ),
                                        onTap: () => showKingDetailSheet(context, ref, bot: b, isCollection: true),
                                      );
                                    },
                                  )
                                : KingPortraitGrid(
                                    bots: filtered,
                                    isCollection: true,
                                    resolver: boot.resolver,
                                    app: app,
                                    config: boot.config,
                                    onTapBot: (b) => showKingDetailSheet(context, ref, bot: b, isCollection: true),
                                  ))
                        : PageView.builder(
                            controller: _pageCtrl,
                            itemCount: chapters.length,
                            onPageChanged: (i) => setState(() => _page = i),
                            itemBuilder: (_, i) {
                              final range = chapters[i];
                              return KingPortraitGrid(
                                bots: bots.sublist(range.start, range.end),
                                isCollection: true,
                                resolver: boot.resolver,
                                app: app,
                                config: boot.config,
                                onTapBot: (b) => showKingDetailSheet(context, ref, bot: b, isCollection: true),
                              );
                            },
                          )),
              ),

              // Bottom contextual control: Starlight Starter (Collection) or Jump-to-Current (Journey)
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 10),
                child: isJourney
                    ? SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          icon: const Icon(Icons.my_location_rounded, size: 18),
                          label: Text(
                            currentIdx >= bots.length
                                ? 'All 27 Kings conquered'
                                : _page == currentChapter
                                    ? 'Challenge ${currentBot.kingName}'
                                    : 'Go to ${currentBot.kingName} (${currentBot.targetElo} Elo)',
                          ),
                          onPressed: () {
                            if (currentIdx >= bots.length) {
                              _setPage(2);
                              return;
                            }
                            if (_page != currentChapter) {
                              _setPage(currentChapter);
                            } else {
                              showKingDetailSheet(context, ref, bot: currentBot);
                            }
                          },
                        ),
                      )
                    : (starter == null
                        ? const SizedBox.shrink()
                        : SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                backgroundColor: scheme.surface,
                                side: BorderSide(color: Theme.of(context).dividerColor),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                minimumSize: const Size(48, 50),
                              ),
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(builder: (_) => StarlightDetailScreen(entry: starter)),
                              ),
                              child: Row(
                                children: [
                                  KingMedallionAvatar(
                                    resolver: boot.resolver,
                                    armyId: starter.armyId,
                                    size: 32,
                                    state: MedallionState.owned,
                                    showStatusBadge: false,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      starter.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                                    ),
                                  ),
                                  Text(
                                    'Starter set',
                                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(Icons.chevron_right_rounded, size: 19, color: scheme.onSurfaceVariant),
                                ],
                              ),
                            ),
                          )),
              ),
            ],
          ),
        ),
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
    final completedPaths = (app.appPreferences['aetherionCompletedPaths'] is List ? app.appPreferences['aetherionCompletedPaths'] as List : const []).toSet();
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
              icon: Icon(fav ? Icons.star : Icons.star_border, color: fav ? AscendraColors.amber : null),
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
            // 2. Pieces (White & Black 12 pieces in royal order)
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
                      color: Theme.of(context).colorScheme.surfaceContainerLow,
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
                if (owned && !bot.isFinalBoss)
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
                    note: eval.gate.isPracticeOnly
                        ? 'Gate: ${eval.gate.remainingOnlineGames} more verified ranked ${eval.gate.remainingOnlineGames == 1 ? "game" : "games"} needed for XP, AP, conquest & achievements.'
                        : 'Play via Rise of Kings campaign.',
                  ),
                  const SizedBox(height: 8),
                  _UnlockCard(
                    title: 'Path B — Ascendra Points${bot.isFinalBoss ? " (Ascendant)" : ""}',
                    subtitle: '${bot.pointsPrice} AP (Balance: ${app.apBalance} AP)',
                    progress: (app.apBalance / bot.pointsPrice).clamp(0, 1),
                    note: 'Never skips campaign opponents.',
                    actionLabel: 'Unlock with AP',
                    onAction: eval.currencyEligible && !(bot.isFinalBoss && completedPaths.contains('currency'))
                        ? () async {
                            final err = await notifier.unlockArmyAuthoritative(bot, veteran: false);
                            if (!context.mounted) return;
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
                    onAction: eval.veteranEligible && !(bot.isFinalBoss && completedPaths.contains('veteran'))
                        ? () async {
                            final err = await notifier.unlockArmyAuthoritative(bot, veteran: true);
                            if (!context.mounted) return;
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
          color: Theme.of(context).colorScheme.surfaceContainerLow,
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
              icon: const Icon(Icons.volume_up, color: AscendraColors.amber),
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
          color: Theme.of(context).colorScheme.surfaceContainerLow,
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
        color: Theme.of(context).colorScheme.surfaceContainerLow,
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
            child: LinearProgressIndicator(
              value: progress,
              color: AscendraColors.amber,
              backgroundColor: AscendraColors.borderDark,
              minHeight: 5,
            ),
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
