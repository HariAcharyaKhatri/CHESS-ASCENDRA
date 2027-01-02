import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../domain/models/local_bot_roster.dart';
import '../../state/app_state.dart';
import '../../domain/models/bot_model.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../shared/widgets/local_bot_portrait.dart';
import '../gameplay/gameplay_screen.dart';

/// Local practice opponents; Kingdom progression remains a separate journey.
class BotPickerScreen extends ConsumerStatefulWidget {
  final bool practiceMode;
  const BotPickerScreen({super.key, this.practiceMode = false});
  @override
  ConsumerState<BotPickerScreen> createState() => _BotPickerScreenState();
}

class _BotPickerScreenState extends ConsumerState<BotPickerScreen> {
  int _selected = 0;
  Map<String, int> _stars = {};
  int _loadGeneration = 0;
  @override
  void initState() { super.initState(); _loadStars(); }
  Future<void> _loadStars() async {
    final generation = ++_loadGeneration;
    final notifier = ref.read(appStateProvider.notifier);
    final owner = notifier.localOwnerKey;
    final stars = await notifier.loadLocalBotStars();
    if (mounted && generation == _loadGeneration && owner == notifier.localOwnerKey) {
      setState(() => _stars = stars);
    }
  }
  bool _white = true;
  TimeControlPreset _time = TimeControlPreset.untimed;

  static const _times = [
    TimeControlPreset.untimed,
    TimeControlPreset(label: '3+0', category: TimeCategory.blitz, initialSeconds: 180, incrementSeconds: 0),
    TimeControlPreset(label: '5+0', category: TimeCategory.blitz, initialSeconds: 300, incrementSeconds: 0),
    TimeControlPreset(label: '10+0', category: TimeCategory.rapid, initialSeconds: 600, incrementSeconds: 0),
    TimeControlPreset(label: '15+10', category: TimeCategory.rapid, initialSeconds: 900, incrementSeconds: 10),
  ];
  static const _tiers = localBotCategories;
  int _tier(LocalBotProfile bot) {
    final idx = _tiers.indexOf(bot.category);
    return idx >= 0 ? idx : 0;
  }
  String _greeting(LocalBotProfile bot) {
    if (bot.isInfinityBoss) return 'The final challenge. Ready to play?';
    if (bot.isGrandmaster && bot.peakLabel != null) {
      return 'Peak classical ${bot.rating} (${bot.peakLabel}). Ready to play?';
    }
    return switch (bot.style) {
      'Tactical' => 'Watch out for tactics. Your move!',
      'Aggressive' => 'Ready for a sharp game?',
      'Defensive' => 'Let’s see if you can break through.',
      'Positional' => 'A little strategy goes a long way.',
      'Gambit-oriented' => 'How about a bold opening?',
      _ => 'Hi! Ready for a game?',
    };
  }

  Future<void> _play() async {
    final bot = localBotRoster[_selected].toBot();
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => GameplayScreen(config: GameplayConfig(
        mode: GameModeType.botPractice, bot: bot, forcePracticeOnly: true,
        timeControl: _time, playerSide: _white ? Side.white : Side.black,
      )),
    ));
    if (mounted) await _loadStars();
  }

  void _options() {
    showModalBottomSheet<void>(context: context, showDragHandle: true, builder: (context) =>
      StatefulBuilder(builder: (context, refresh) => SafeArea(
        child: Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Game options', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            const Text('Time control'),
            Wrap(spacing: 8, children: _times.map((t) => ChoiceChip(label: Text(t.label),
              selected: _time == t, onSelected: (_) { setState(() => _time = t); refresh(() {}); })).toList()),
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: [
              ChoiceChip(label: const Text('White'), selected: _white, onSelected: (_) { setState(() => _white = true); refresh(() {}); }),
              ChoiceChip(label: const Text('Black'), selected: !_white, onSelected: (_) { setState(() => _white = false); refresh(() {}); }),
            ]),
            const SizedBox(height: 12),
            Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))),
          ]),
        ),
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final selected = localBotRoster[_selected];
    final entries = localBotRoster;
    return Scaffold(
      appBar: AppBar(centerTitle: true, title: const Text('Play Bots')),
      body: SafeArea(child: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              LocalBotPortrait(seed: selected.avatarSeed, assetPath: selected.avatarAsset, size: 76),
              const SizedBox(width: 12),
              Expanded(child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(color: colors.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
                child: Text(_greeting(selected), style: TextStyle(color: colors.onSurface, fontWeight: FontWeight.w600)),
              )),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 9, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (selected.isGrandmaster)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0x30E6B54C),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: const Color(0x99E6B54C)),
                  ),
                  child: const Text('GM', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFFE6B54C))),
                ),
              Text(selected.name, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800)),
              if (selected.hasCrown) const Icon(Icons.workspace_premium, size: 20, color: Color(0xFFE6B54C)),
              Text('${selected.ratingLabel} Elo', style: TextStyle(fontSize: 17, color: colors.onSurfaceVariant)),
              CountryFlagWidget(countryCode: selected.countryCode, width: 24, height: 16),
            ]),
            if (selected.isGrandmaster && selected.peakLabel != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Historical FIDE classical peak: ${selected.peakElo ?? selected.rating} (${selected.peakLabel}) · engine strength varies',
                  style: TextStyle(fontSize: 11.5, color: colors.onSurfaceVariant),
                ),
              ),
          ],
        )),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('Win without hints or takebacks for 3 stars.',
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13))),
        Expanded(child: entries.isEmpty ? const Center(child: Text('No bots match your search.')) :
          LayoutBuilder(builder: (context, box) {
            final columns = box.maxWidth >= 700 ? 8 : box.maxWidth >= 440 ? 6 : 5;
            return CustomScrollView(slivers: [
              for (int tier = 0; tier < _tiers.length; tier++)
                if (entries.any((b) => _tier(b) == tier)) ...[
                  SliverToBoxAdapter(child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Text('${_tiers[tier]}  ${entries.where((b) => _tier(b) == tier).length}',
                      style: TextStyle(fontWeight: FontWeight.w700, color: colors.onSurfaceVariant)))),
                  SliverPadding(padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns, crossAxisSpacing: 8, mainAxisSpacing: 8),
                      itemCount: entries.where((b) => _tier(b) == tier).length,
                      itemBuilder: (context, i) {
                        final bot = entries.where((b) => _tier(b) == tier).elementAt(i);
                        final index = localBotRoster.indexOf(bot);
                        final active = index == _selected;
                        return Semantics(button: true, selected: active, label: '${bot.name}, ${bot.ratingLabel} Elo',
                          child: InkWell(onTap: () => setState(() => _selected = index),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(padding: const EdgeInsets.all(3), decoration: BoxDecoration(
                              color: colors.surfaceContainerHighest, borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: active ? colors.primary : colors.outlineVariant, width: active ? 2.5 : 1)),
                              child: Column(children: [
                                Expanded(child: LayoutBuilder(builder: (_, tile) => Center(child: LocalBotPortrait(
                                  seed: bot.avatarSeed, assetPath: bot.avatarAsset,
                                  size: tile.maxWidth < tile.maxHeight ? tile.maxWidth : tile.maxHeight)))),
                                Text('${'★' * (_stars[bot.toBot().id] ?? 0)}${'☆' * (3 - (_stars[bot.toBot().id] ?? 0))}',
                                  style: const TextStyle(color: Color(0xFFE6B54C), fontSize: 10, height: 1.1)),
                              ]),
                            ),
                          ),
                        );
                      },
                    )),
                ],
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
                  child: Text(
                    'All 250 portraits are AI illustrations. GM peak ratings reflect historical FIDE classical snapshots; no endorsement is implied.',
                    style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
                  ),
                ),
              ),
            ]);
          })),
        Container(padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: BoxDecoration(color: colors.surface, border: Border(top: BorderSide(color: colors.outlineVariant))),
          child: Column(children: [
            Row(children: [
              Expanded(child: OutlinedButton.icon(onPressed: _options, icon: const Icon(Icons.tune), label: const Text('Options'))),
              const SizedBox(width: 8),
              ChoiceChip(label: const Text('White'), selected: _white, onSelected: (_) => setState(() => _white = true)),
              const SizedBox(width: 4),
              ChoiceChip(label: const Text('Black'), selected: !_white, onSelected: (_) => setState(() => _white = false)),
            ]),
            const SizedBox(height: 8),
            SizedBox(width: double.infinity, height: 48,
              child: FilledButton(onPressed: _play, child: const Text('Play', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)))),
          ]),
        ),
      ])),
    );
  }
}
