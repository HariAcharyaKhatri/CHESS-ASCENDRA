import 'dart:math';
import '../../domain/models/local_bot_draft.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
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
  void initState() { super.initState(); _loadStars(); _loadDraft(); }
  Future<void> _loadDraft() async {
    final notifier = ref.read(appStateProvider.notifier);
    final owner = notifier.localOwnerKey;
    try {
      final draft = await notifier.loadLocalBotDraft();
      if (mounted && owner == notifier.localOwnerKey) setState(() { _draft = draft; _draftLoaded = true; });
    } catch (_) {
      if (mounted) setState(() { _draftLoaded = true; });
    }
  }
  Future<void> _loadStars() async {
    final generation = ++_loadGeneration;
    final notifier = ref.read(appStateProvider.notifier);
    final owner = notifier.localOwnerKey;
    final stars = await notifier.loadLocalBotStars();
    if (mounted && generation == _loadGeneration && owner == notifier.localOwnerKey) {
      setState(() => _stars = stars);
    }
  }
  String _colorChoice = 'white';
  LocalBotDraft? _draft;
  bool _draftLoaded = false;
  bool _launching = false;
  bool _allowHints = true;
  bool _allowTakebacks = true;
  TimeControlPreset _time = TimeControlPreset.untimed;

  static const _timeGroups = <String, List<TimeControlPreset>>{
    'Bullet': [
      TimeControlPreset(label: '1 min', category: TimeCategory.bullet, initialSeconds: 60, incrementSeconds: 0),
      TimeControlPreset(label: '1 + 1', category: TimeCategory.bullet, initialSeconds: 60, incrementSeconds: 1),
      TimeControlPreset(label: '2 + 1', category: TimeCategory.bullet, initialSeconds: 120, incrementSeconds: 1),
    ],
    'Blitz': [
      TimeControlPreset(label: '3 min', category: TimeCategory.blitz, initialSeconds: 180, incrementSeconds: 0),
      TimeControlPreset(label: '3 + 2', category: TimeCategory.blitz, initialSeconds: 180, incrementSeconds: 2),
      TimeControlPreset(label: '5 min', category: TimeCategory.blitz, initialSeconds: 300, incrementSeconds: 0),
      TimeControlPreset(label: '5 + 5', category: TimeCategory.blitz, initialSeconds: 300, incrementSeconds: 5),
    ],
    'Rapid': [
      TimeControlPreset(label: '10 min', category: TimeCategory.rapid, initialSeconds: 600, incrementSeconds: 0),
      TimeControlPreset(label: '15 + 10', category: TimeCategory.rapid, initialSeconds: 900, incrementSeconds: 10),
      TimeControlPreset(label: '30 min', category: TimeCategory.rapid, initialSeconds: 1800, incrementSeconds: 0),
      TimeControlPreset(label: '10 + 5', category: TimeCategory.rapid, initialSeconds: 600, incrementSeconds: 5),
      TimeControlPreset(label: '20 min', category: TimeCategory.rapid, initialSeconds: 1200, incrementSeconds: 0),
    ],
    'Classical': [
      TimeControlPreset(label: '60 min', category: TimeCategory.classical, initialSeconds: 3600, incrementSeconds: 0),
    ],
  };
  static const _tiers = localBotCategories;
  int _tier(LocalBotProfile bot) {
    final idx = _tiers.indexOf(bot.category);
    return idx >= 0 ? idx : 0;
  }
  String _greeting(LocalBotProfile bot) {
    if (bot.isInfinityBoss) return 'The final challenge. Ready to play?';
    if (bot.isGrandmaster) {
      return const ['Let’s find the best move.', 'Ready for a thoughtful game?',
        'Every position has a story.', 'Let’s play a precise game.'][bot.avatarSeed % 4];
    }
    final lines = switch (bot.style) {
      'Tactical' => const ['Watch out for tactics. Your move!', 'Ready for a sharp position?', 'Look for the forcing moves.'],
      'Aggressive' => const ['Ready for a sharp game?', 'Let’s open up the position.', 'I’m ready to attack!'],
      'Defensive' => const ['Can you break through?', 'I’ll keep my position solid.', 'Let’s see your attacking plan.'],
      'Positional' => const ['A little strategy goes a long way.', 'Let’s play a strategic game.', 'I’ll look for good squares.'],
      'Gambit-oriented' => const ['How about a bold opening?', 'Ready for a gambit?', 'Let’s make it interesting.'],
      _ => const ['Hi! Ready for a game?', 'Let’s play chess.', 'Good luck, have fun!'],
    };
    return lines[bot.avatarSeed % lines.length];
  }

  Widget _sideButton(String side, ColorScheme colors) {
    final selected = _colorChoice == side;
    final label = '${side[0].toUpperCase()}${side.substring(1)}';
    Widget king(String color, double size) => SvgPicture.asset(
      'assets/chess/standard/$color/king.svg', width: size, height: size);
    return Expanded(child: Semantics(button: true, selected: selected, label: label,
      child: Material(color: selected ? colors.primaryContainer : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8), child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _colorChoice = side),
          child: Padding(padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (side == 'random') SizedBox(width: 28, height: 25,
                child: Stack(children: [Positioned(left: 0, top: 0, child: king('white', 19)),
                  Positioned(right: 0, bottom: 0, child: king('black', 19))]))
              else king(side, 25),
              Text(label, style: TextStyle(fontSize: 11, fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                color: selected ? colors.onPrimaryContainer : colors.onSurfaceVariant)),
            ]))))));
  }

  Future<void> _play() async {
    if (_launching || !_draftLoaded) return;
    setState(() => _launching = true);
    final notifier = ref.read(appStateProvider.notifier);
    final owner = notifier.localOwnerKey;
    final bot = localBotRoster[_selected].toBot();
    final resume = _draft?.botId == bot.id ? _draft : null;
    try {
      // Selecting a different bot does not discard anything until Play is pressed.
      if (_draft != null && resume == null) await notifier.clearLocalBotDraft(owner, matchId: _draft!.id);
      if (!mounted || owner != notifier.localOwnerKey) return;
      final side = resume != null ? (resume.side == 'black' ? Side.black : Side.white)
          : _colorChoice == 'random' ? (Random().nextBool() ? Side.white : Side.black)
          : _colorChoice == 'black' ? Side.black : Side.white;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => GameplayScreen(config: GameplayConfig(
          mode: GameModeType.botPractice, bot: bot, forcePracticeOnly: true,
          timeControl: resume?.time ?? _time, playerSide: side, resumeDraft: resume,
          practiceHints: resume?.hints ?? _allowHints, practiceTakebacks: resume?.takebacks ?? _allowTakebacks,
        )),
      ));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not prepare the game. Please try again.')));
      }
    } finally {
      if (mounted) {
        setState(() => _launching = false);
        await _loadDraft();
        await _loadStars();
      }
    }
  }

  void _options() {
    showModalBottomSheet<void>(context: context, isScrollControlled: true, showDragHandle: true, builder: (context) =>
      StatefulBuilder(builder: (context, refresh) => SafeArea(
        child: SingleChildScrollView(child: Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Game options', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Text('Time control', style: Theme.of(context).textTheme.titleMedium),
            _timeTile(TimeControlPreset.untimed, refresh),
            for (final group in _timeGroups.entries) ...[
              Padding(padding: const EdgeInsets.only(top: 12, bottom: 6),
                child: Align(alignment: Alignment.centerLeft,
                  child: Text(group.key, style: const TextStyle(fontWeight: FontWeight.w700)))),
              LayoutBuilder(builder: (context, box) => Wrap(
                spacing: 8, runSpacing: 8,
                children: [for (final t in group.value)
                  SizedBox(width: (box.maxWidth - 16) / 3, child: _timeTile(t, refresh))],
              )),
            ],
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: [
              for (final color in const ['white', 'black', 'random'])
                ChoiceChip(label: Text('${color[0].toUpperCase()}${color.substring(1)}'),
                  selected: _colorChoice == color, onSelected: (_) { setState(() => _colorChoice = color); refresh(() {}); }),
            ]),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Hints'),
              value: _allowHints, onChanged: (v) { setState(() => _allowHints = v); refresh(() {}); }),
            SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Takebacks'),
              value: _allowTakebacks, onChanged: (v) { setState(() => _allowTakebacks = v); refresh(() {}); }),
            const SizedBox(height: 12),
            Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))),
          ]),
        )),
      )),
    );
  }

  Widget _timeTile(TimeControlPreset t, void Function(VoidCallback) refresh) =>
    ChoiceChip(label: Center(child: Text(t.label == 'Untimed' ? 'No Timer' : t.label)),
      selected: _time == t, onSelected: (_) { setState(() => _time = t); refresh(() {}); });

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
        Expanded(child: entries.isEmpty ? const Center(child: Text('No bots match your search.')) :
          LayoutBuilder(builder: (context, box) {
            final columns = box.maxWidth >= 700 ? 8 : box.maxWidth >= 440 ? 6 : 4;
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
                              child: LayoutBuilder(builder: (_, tile) {
                                final size = tile.maxWidth < tile.maxHeight ? tile.maxWidth : tile.maxHeight;
                                final earned = _stars[bot.toBot().id] ?? 0;
                                return Center(child: SizedBox.square(dimension: size,
                                  child: Stack(fit: StackFit.expand, children: [
                                    LocalBotPortrait(seed: bot.avatarSeed, assetPath: bot.avatarAsset, size: size),
                                    if (earned > 0) Positioned(
                                      left: 2, right: 2, bottom: 2,
                                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                                        for (int i = 0; i < earned; i++)
                                          Icon(Icons.star_rounded, size: size * .23,
                                            color: const Color(0xFFFFC857),
                                            shadows: const [Shadow(color: Colors.black, blurRadius: 3)]),
                                      ]),
                                    ),
                                  ])));
                              }),
                            ),
                          ),
                        );
                      },
                    )),
                ],
            ]);
          })),
        Container(padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: BoxDecoration(color: colors.surface, border: Border(top: BorderSide(color: colors.outlineVariant))),
          child: Column(children: [
            Row(children: [
              IconButton.outlined(tooltip: 'Game options', onPressed: _options, icon: const Icon(Icons.tune)),
              const SizedBox(width: 8),
              for (final side in const ['white', 'random', 'black']) ...[
                _sideButton(side, colors),
                if (side != 'black') const SizedBox(width: 5),
              ],
            ]),
            const SizedBox(height: 8),
            SizedBox(width: double.infinity, height: 48,
              child: FilledButton(onPressed: _draftLoaded && !_launching ? _play : null,
                child: Text(_draft?.botId == selected.toBot().id ? 'Resume Game' : 'Play',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)))),
          ]),
        ),
      ])),
    );
  }
}
