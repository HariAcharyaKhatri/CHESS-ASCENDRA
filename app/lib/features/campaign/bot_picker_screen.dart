import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../shared/widgets/king_picker_widgets.dart';
import '../../state/app_state.dart';
import '../armies/army_screens.dart';

/// Unified "Choose a King" / "Practice" paged 3x3 portrait picker.
/// Opens directly from Play -> Play bots (or Practice).
///
/// - 3 chapters derived strictly from the 27-bot registry (9 Kings per page):
///   `100 – 1400`, `1500 – 2300`, `2400 – 3200`.
/// - Swipeable PageView, starts on current chapter (or last selection).
/// - Search / filter / favorites / sort / optional list view preserved cleanly.
/// - Opening and closing a detail sheet preserves page, filter, and focus.
class BotPickerScreen extends ConsumerStatefulWidget {
  final bool practiceMode;
  const BotPickerScreen({super.key, this.practiceMode = false});

  @override
  ConsumerState<BotPickerScreen> createState() => _BotPickerScreenState();
}

class _BotPickerScreenState extends ConsumerState<BotPickerScreen> {
  late PageController _pageCtrl;
  int _page = 0;
  bool _showSearch = false;
  bool _listMode = false;
  bool _favoritesOnly = false;
  bool _sortDesc = false;
  String _query = '';
  bool _initialized = false;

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
    ref.read(appStateProvider.notifier).setLastBotPickerPage(safe);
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
    final currentBot = bots[currentIdx.clamp(0, bots.length - 1)];
    final currentChapter = (currentIdx ~/ 9).clamp(0, chapters.length - 1);

    _initPage(app.lastBotPickerPage ?? currentChapter);

    final isFiltering = _query.isNotEmpty || _favoritesOnly || _sortDesc;
    final filtered = bots.where((b) {
      final matchesQ = _query.isEmpty ||
          b.kingName.toLowerCase().contains(_query.toLowerCase()) ||
          b.armyName.toLowerCase().contains(_query.toLowerCase()) ||
          b.targetElo.toString().contains(_query);
      final matchesFav = !_favoritesOnly || app.favoriteArmyIds.contains(b.armyId);
      return matchesQ && matchesFav;
    }).toList();
    if (_sortDesc) {
      filtered.sort((a, b) => b.targetElo.compareTo(a.targetElo));
    }

    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.practiceMode ? 'Practice' : 'Choose a King'),
        actions: [
          IconButton(
            tooltip: _showSearch ? 'Hide search & filters' : 'Search & filter',
            icon: Icon(_showSearch ? Icons.close : Icons.search),
            onPressed: () => setState(() => _showSearch = !_showSearch),
          ),
          IconButton(
            tooltip: 'View Journey map',
            icon: const Icon(Icons.map_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const KingdomsScreen(initialView: 1)),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AscendraSpace.sideMargin),
          child: Column(
            children: [
              if (_showSearch) ...[
                TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search King, army, or Elo',
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _query = v.trim()),
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      FilterChip(
                        label: const Text('Favorites'),
                        selected: _favoritesOnly,
                        onSelected: (v) => setState(() => _favoritesOnly = v),
                      ),
                      const SizedBox(width: 8),
                      FilterChip(
                        label: const Text('High Elo first'),
                        selected: _sortDesc,
                        onSelected: (v) => setState(() => _sortDesc = v),
                      ),
                      const SizedBox(width: 8),
                      FilterChip(
                        label: const Text('List view'),
                        selected: _listMode,
                        onSelected: (v) => setState(() => _listMode = v),
                      ),
                      if (isFiltering || _listMode) ...[
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () => setState(() {
                            _query = '';
                            _favoritesOnly = false;
                            _sortDesc = false;
                            _listMode = false;
                          }),
                          child: const Text('Reset'),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 4),
              ],

              // Hide Elo chapter tabs when search/filters narrow the results
              if (!isFiltering && !_listMode)
                EloRangeTabs(
                  chapters: chapters,
                  activeIndex: _page.clamp(0, chapters.length - 1),
                  onSelect: _setPage,
                ),

              Expanded(
                child: _listMode || isFiltering
                    ? (filtered.isEmpty
                        ? Center(
                            child: Text(
                              'No Kings match your filter.',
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
                                  final bp = app.botProgress[b.id] ?? BotProgressState(botId: b.id, unlocked: b.order == 1);
                                  final mState = !bp.unlocked
                                      ? MedallionState.locked
                                      : bp.defeatedOnce
                                          ? MedallionState.defeated
                                          : MedallionState.current;
                                  return ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                    leading: KingMedallionAvatar(
                                      resolver: boot.resolver,
                                      armyId: b.armyId,
                                      size: 46,
                                      state: mState,
                                    ),
                                    title: Text(b.kingName, style: const TextStyle(fontWeight: FontWeight.w700)),
                                    subtitle: Text('${b.armyName} · ${b.targetElo} Elo'),
                                    trailing: const Icon(Icons.chevron_right),
                                    onTap: () => showKingDetailSheet(
                                      context,
                                      ref,
                                      bot: b,
                                      practiceOnlyMode: widget.practiceMode,
                                    ),
                                  );
                                },
                              )
                            : KingPortraitGrid(
                                bots: filtered,
                                isCollection: false,
                                resolver: boot.resolver,
                                app: app,
                                config: boot.config,
                                onTapBot: (b) => showKingDetailSheet(
                                  context,
                                  ref,
                                  bot: b,
                                  practiceOnlyMode: widget.practiceMode,
                                ),
                              ))
                    : PageView.builder(
                        controller: _pageCtrl,
                        itemCount: chapters.length,
                        onPageChanged: (i) {
                          setState(() => _page = i);
                          ref.read(appStateProvider.notifier).setLastBotPickerPage(i);
                        },
                        itemBuilder: (_, i) {
                          final range = chapters[i];
                          return KingPortraitGrid(
                            bots: bots.sublist(range.start, range.end),
                            isCollection: false,
                            resolver: boot.resolver,
                            app: app,
                            config: boot.config,
                            onTapBot: (b) => showKingDetailSheet(
                              context,
                              ref,
                              bot: b,
                              practiceOnlyMode: widget.practiceMode,
                            ),
                          );
                        },
                      ),
              ),

              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 10),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      backgroundColor: scheme.surface,
                      side: BorderSide(color: Theme.of(context).dividerColor),
                    ),
                    icon: const Icon(Icons.gps_fixed_rounded, size: 18),
                    label: Text('Current King · ${currentBot.kingName}'),
                    onPressed: () {
                      if (!isFiltering && !_listMode && _page != currentChapter) {
                        _setPage(currentChapter);
                      }
                      showKingDetailSheet(
                        context,
                        ref,
                        bot: currentBot,
                        practiceOnlyMode: widget.practiceMode,
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
