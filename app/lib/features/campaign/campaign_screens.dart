import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/progression/progression_engine.dart';
import '../../state/app_state.dart';
import '../gameplay/gameplay_screen.dart';

class CampaignScreen extends ConsumerWidget {
  const CampaignScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Rise of Kings')),
      body: ListView.separated(
        padding: const EdgeInsets.all(14),
        itemCount: boot.config.bots.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (ctx, i) {
          final bot = boot.config.bots[i];
          final prog = app.botProgress[bot.id] ?? BotProgressState(botId: bot.id, unlocked: i == 0);
          final gate = ProgressionEngine.evaluateGate(
            bot: bot,
            config: boot.config,
            verifiedRankedGames: app.counters.verifiedRankedGames,
          );
          final owned = app.ownedArmies.containsKey(bot.armyId);

          return InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => BotDetailScreen(bot: bot)),
              );
            },
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        color: prog.unlocked
                            ? (bot.isFinalBoss
                                ? AscendraColors.gold.withValues(alpha: 0.25)
                                : AscendraColors.info.withValues(alpha: 0.14))
                            : Colors.grey.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: prog.unlocked
                              ? (bot.isFinalBoss ? AscendraColors.gold : AscendraColors.borderDark)
                              : Colors.transparent,
                        ),
                      ),
                      child: Center(
                        child: prog.unlocked
                            ? Text(
                                '${bot.targetElo}',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                  color: bot.isFinalBoss ? AscendraColors.gold : null,
                                ),
                              )
                            : const Icon(Icons.lock_outline, size: 20, color: Colors.grey),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                '${bot.order}. ${bot.kingName}',
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                              ),
                              if (bot.isFinalBoss) ...[
                                const SizedBox(width: 6),
                                const Icon(Icons.workspace_premium, size: 16, color: AscendraColors.gold),
                              ],
                              const Spacer(),
                              if (owned)
                                const Icon(Icons.check_circle, size: 16, color: AscendraColors.success),
                            ],
                          ),
                          Text(
                            '${bot.armyName} • ${bot.difficultyTier} • ${bot.personality}',
                            style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              _StatusChip(
                                label: !prog.unlocked
                                    ? 'Locked'
                                    : gate.isPracticeOnly
                                        ? 'Practice Only (${gate.remainingOnlineGames} ranked left)'
                                        : prog.defeatedOnce
                                            ? 'Defeated (${prog.conquestWins}/${bot.requiredConquestWins} Army)'
                                            : 'Conquest Ready',
                                color: !prog.unlocked
                                    ? Colors.grey
                                    : gate.isPracticeOnly
                                        ? AscendraColors.warning
                                        : prog.defeatedOnce
                                            ? AscendraColors.success
                                            : AscendraColors.gold,
                              ),
                            ],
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
    );
  }
}

class BotDetailScreen extends ConsumerStatefulWidget {
  final BotEntry bot;
  const BotDetailScreen({super.key, required this.bot});

  @override
  ConsumerState<BotDetailScreen> createState() => _BotDetailScreenState();
}

class _BotDetailScreenState extends ConsumerState<BotDetailScreen> {
  Side _side = Side.white;
  TimeControlPreset _tc = TimeControlPreset.untimed;
  final _fenController = TextEditingController();

  @override
  void dispose() {
    _fenController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bot = widget.bot;
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final prog = app.botProgress[bot.id] ?? BotProgressState(botId: bot.id, unlocked: bot.order == 1);
    final gate = ProgressionEngine.evaluateGate(
      bot: bot,
      config: boot.config,
      verifiedRankedGames: app.counters.verifiedRankedGames,
    );
    final owned = app.ownedArmies.containsKey(bot.armyId);

    return Scaffold(
      appBar: AppBar(title: Text('${bot.kingName} — ${bot.targetElo} ELO')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const CircleAvatar(
                        radius: 26,
                        backgroundColor: AscendraColors.cardElevatedDark,
                        child: Icon(Icons.person_outline, color: AscendraColors.gold),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(bot.kingName, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                            Text('${bot.armyName} • Target ELO ${bot.targetElo} • ${bot.difficultyTier}',
                                style: TextStyle(color: Colors.grey.shade400, fontSize: 12.5)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(bot.description, style: const TextStyle(fontSize: 13.5)),
                  const SizedBox(height: 8),
                  Text('Style (${bot.personality}): ${bot.playingStyle}',
                      style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400)),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _StatusChip(label: 'Conquest Wins: ${prog.conquestWins}/${bot.requiredConquestWins}', color: AscendraColors.gold),
                      _StatusChip(label: 'Draws: ${prog.drawCount}', color: Colors.grey),
                      _StatusChip(label: 'Losses: ${prog.lossCount}', color: Colors.grey),
                      _StatusChip(label: owned ? 'Army Owned' : 'Army Locked', color: owned ? AscendraColors.success : Colors.grey),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (!prog.unlocked)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(14),
                child: Row(
                  children: [
                    Icon(Icons.lock, color: AscendraColors.warning),
                    SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Defeat the previous campaign opponent sequentially to unlock this King. Purchasing an army never skips campaign order.',
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (gate.isPracticeOnly)
            Card(
              color: AscendraColors.warning.withValues(alpha: 0.12),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, color: AscendraColors.warning),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Online Gate: Requires ${gate.requiredOnlineGames} verified Ranked Online games (${gate.remainingOnlineGames} more needed). Practice games are available now, but award NO XP, AP, conquest wins, or unlocks retroactively.',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 14),
          const Text('Match Settings', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 8),
          SegmentedButton<Side>(
            segments: const [
              ButtonSegment(value: Side.white, label: Text('Play White')),
              ButtonSegment(value: Side.black, label: Text('Play Black')),
            ],
            selected: {_side},
            onSelectionChanged: (s) => setState(() => _side = s.first),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<TimeControlPreset>(
            initialValue: _tc,
            decoration: const InputDecoration(labelText: 'Practice Time Control'),
            items: [TimeControlPreset.untimed, ...boot.config.timeControls]
                .map((tc) => DropdownMenuItem(value: tc, child: Text('${tc.label} (${tc.category.name})')))
                .toList(),
            onChanged: (v) {
              if (v != null) setState(() => _tc = v);
            },
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _fenController,
            decoration: const InputDecoration(
              labelText: 'Optional Practice FEN (leave blank for standard start)',
            ),
          ),
          const SizedBox(height: 18),
          if (prog.unlocked && gate.isGateSatisfied) ...[
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.sports_martial_arts),
                label: const Text('Start Reward-Eligible Conquest'),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => GameplayScreen(
                        config: GameplayConfig(
                          mode: GameModeType.botCampaign,
                          bot: bot,
                          playerSide: _side,
                          timeControl: TimeControlPreset.untimed,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (prog.unlocked)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.school_outlined),
                label: Text(gate.isPracticeOnly ? 'Play Practice Only' : 'Open Computer Practice (Hints & Undo)'),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => GameplayScreen(
                        config: GameplayConfig(
                          mode: GameModeType.botPractice,
                          bot: bot,
                          playerSide: _side,
                          timeControl: _tc,
                          initialFen: _fenController.text.trim().isEmpty ? null : _fenController.text.trim(),
                          forcePracticeOnly: true,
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

class _StatusChip extends StatelessWidget {
  final String label;
  final Color color;
  const _StatusChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
    );
  }
}
