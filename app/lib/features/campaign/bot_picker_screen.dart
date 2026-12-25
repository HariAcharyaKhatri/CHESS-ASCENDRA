import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/progression/progression_engine.dart';
import '../../shared/widgets/king_picker_widgets.dart';
import '../../state/app_state.dart';
import '../armies/army_screens.dart';
import '../gameplay/gameplay_screen.dart';

/// Play Bots screen inspired by the Chess.com mobile Bots reference:
/// - Selected bot header (large portrait, name, rating, difficulty, personality — zero auto speech!)
/// - Compact 4-column responsive avatar grid grouped by difficulty/rating
/// - Bottom sticky `New Game` button (keeps Campaign progression & Practice cleanly separated!)
class BotPickerScreen extends ConsumerStatefulWidget {
  final bool practiceMode;
  const BotPickerScreen({super.key, this.practiceMode = false});

  @override
  ConsumerState<BotPickerScreen> createState() => _BotPickerScreenState();
}

class _BotPickerScreenState extends ConsumerState<BotPickerScreen> {
  String? _selectedBotId;
  bool _practiceToggle = false;
  bool _showSearch = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _practiceToggle = widget.practiceMode;
  }

  String _tierLabel(int elo) {
    if (elo <= 900) return 'Beginner (100–900)';
    if (elo <= 1700) return 'Intermediate (1000–1700)';
    if (elo <= 2500) return 'Advanced (1800–2500)';
    return 'Master (2600–3200)';
  }

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final bots = boot.config.bots;
    final defaultIdx = app.currentCampaignIndex(bots).clamp(0, bots.length - 1);
    final selectedBot = _selectedBotId == null
        ? bots[defaultIdx]
        : (bots.where((b) => b.id == _selectedBotId).firstOrNull ?? bots[defaultIdx]);
    final bp = app.botProgress[selectedBot.id] ?? BotProgressState(botId: selectedBot.id, unlocked: selectedBot.order == 1);
    final gate = ProgressionEngine.evaluateGate(
      bot: selectedBot,
      config: boot.config,
      verifiedRankedGames: app.counters.verifiedRankedGames,
    );
    final effectivePractice = _practiceToggle || !gate.isGateSatisfied;
    final scheme = Theme.of(context).colorScheme;

    final filtered = _query.isEmpty
        ? bots
        : bots
            .where((b) =>
                b.kingName.toLowerCase().contains(_query.toLowerCase()) ||
                b.armyName.toLowerCase().contains(_query.toLowerCase()) ||
                b.targetElo.toString().contains(_query))
            .toList();

    final groups = <String, List<BotEntry>>{};
    for (final b in filtered) {
      groups.putIfAbsent(_tierLabel(b.targetElo), () => []).add(b);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Play Bots'),
        actions: [
          IconButton(
            tooltip: _showSearch ? 'Close search' : 'Search bots',
            icon: Icon(_showSearch ? Icons.close : Icons.search),
            onPressed: () => setState(() {
              _showSearch = !_showSearch;
              if (!_showSearch) _query = '';
            }),
          ),
          IconButton(
            tooltip: 'Kingdom Journey Map',
            icon: const Icon(Icons.map_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const KingdomsScreen(initialView: 1)),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Selected Bot Header
            Container(
              margin: const EdgeInsets.fromLTRB(14, 10, 14, 8),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).cardTheme.color,
                borderRadius: BorderRadius.circular(AscendraRadii.xl),
                border: Border.all(color: scheme.outline),
              ),
              child: Row(
                children: [
                  KingMedallionAvatar(
                    resolver: boot.resolver,
                    armyId: selectedBot.armyId,
                    size: 72,
                    state: !bp.unlocked
                        ? MedallionState.locked
                        : (bp.defeatedOnce ? MedallionState.defeated : MedallionState.current),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                selectedBot.kingName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: AscendraColors.gold.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${selectedBot.targetElo}',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AscendraColors.gold),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          '${selectedBot.armyName} • ${selectedBot.difficultyTier}',
                          style: TextStyle(fontSize: 12, color: scheme.primary, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          selectedBot.personality,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            if (_showSearch)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search King, army, or Elo',
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _query = v.trim()),
                ),
              ),

            // Mode separator: Campaign Conquest vs Practice
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('Campaign'),
                    selected: !_practiceToggle,
                    onSelected: (_) => setState(() => _practiceToggle = false),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('Practice'),
                    selected: _practiceToggle,
                    onSelected: (_) => setState(() => _practiceToggle = true),
                  ),
                  const Spacer(),
                  if (!gate.isGateSatisfied)
                    Text(
                      'Practice only',
                      style: TextStyle(fontSize: 11, color: AscendraColors.gold, fontWeight: FontWeight.w700),
                    ),
                ],
              ),
            ),

            // Grouped 4-column avatar grid
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                children: groups.entries.map((entry) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 10, bottom: 8),
                        child: Text(
                          entry.key,
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: scheme.onSurfaceVariant, letterSpacing: 0.4),
                        ),
                      ),
                      LayoutBuilder(
                        builder: (context, c) {
                          final cols = c.maxWidth >= 380 ? 5 : 4;
                          return GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: cols,
                              crossAxisSpacing: 8,
                              mainAxisSpacing: 10,
                              childAspectRatio: 0.78,
                            ),
                            itemCount: entry.value.length,
                            itemBuilder: (_, idx) {
                              final b = entry.value[idx];
                              final bProg = app.botProgress[b.id] ?? BotProgressState(botId: b.id, unlocked: b.order == 1);
                              final isSelected = b.id == selectedBot.id;
                              return InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => setState(() => _selectedBotId = b.id),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                                  decoration: BoxDecoration(
                                    color: isSelected ? scheme.primary.withValues(alpha: 0.16) : Colors.transparent,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isSelected ? scheme.primary : Colors.transparent,
                                      width: 1.8,
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      KingMedallionAvatar(
                                        resolver: boot.resolver,
                                        armyId: b.armyId,
                                        size: 50,
                                        state: !bProg.unlocked
                                            ? MedallionState.locked
                                            : (bProg.defeatedOnce ? MedallionState.defeated : MedallionState.current),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        b.kingName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700),
                                      ),
                                      Text(
                                        '${b.targetElo}',
                                        style: TextStyle(fontSize: 9.5, color: scheme.onSurfaceVariant),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),

            // Bottom sticky action bar
            Container(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
              decoration: BoxDecoration(
                color: Theme.of(context).navigationBarTheme.backgroundColor,
                border: Border(top: BorderSide(color: scheme.outline)),
              ),
              child: Row(
                children: [
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(minimumSize: const Size(82, 48)),
                    onPressed: () => showKingDetailSheet(
                      context,
                      ref,
                      bot: selectedBot,
                      practiceOnlyMode: effectivePractice,
                    ),
                    child: const Text('Details'),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        onPressed: () {
                          final lockedCampaign = !effectivePractice && !bp.unlocked;
                          final mode = lockedCampaign || effectivePractice
                              ? GameModeType.botPractice
                              : GameModeType.botCampaign;
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => GameplayScreen(
                                config: GameplayConfig(
                                  mode: mode,
                                  bot: selectedBot,
                                  forcePracticeOnly: lockedCampaign || effectivePractice,
                                ),
                              ),
                            ),
                          );
                        },
                        child: Text(
                          effectivePractice || !bp.unlocked
                              ? 'Practice ${selectedBot.kingName}'
                              : 'New Game vs ${selectedBot.kingName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
