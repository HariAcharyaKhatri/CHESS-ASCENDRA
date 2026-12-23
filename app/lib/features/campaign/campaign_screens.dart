import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/progression/progression_engine.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/piece_asset_widget.dart';
import '../../state/app_state.dart';
import '../gameplay/gameplay_screen.dart';

class CampaignScreen extends ConsumerStatefulWidget {
  const CampaignScreen({super.key});

  @override
  ConsumerState<CampaignScreen> createState() => _CampaignScreenState();
}

class _CampaignScreenState extends ConsumerState<CampaignScreen> {
  final _scrollCtrl = ScrollController();
  bool _compactList = false;

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToCurrentKing(int currentIndex) {
    final estOffset = (currentIndex * (_compactList ? 82.0 : 108.0)).clamp(
      0.0,
      _scrollCtrl.position.maxScrollExtent,
    );
    _scrollCtrl.animateTo(
      estOffset,
      duration: ref.read(appStateProvider).animationPolicy.normal,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);

    int currentIdx = boot.config.bots.indexWhere(
      (b) => (app.botProgress[b.id]?.unlocked ?? false) && !(app.botProgress[b.id]?.defeatedOnce ?? false),
    );
    if (currentIdx < 0) currentIdx = 0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Rise of Kings'),
        actions: [
          IconButton(
            tooltip: _compactList ? 'Map View' : 'Compact List',
            icon: Icon(_compactList ? Icons.timeline : Icons.view_list_outlined),
            onPressed: () => setState(() => _compactList = !_compactList),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.small(
        tooltip: 'Jump to Current King',
        backgroundColor: AscendraColors.gold,
        foregroundColor: const Color(0xFF141006),
        onPressed: () => _scrollToCurrentKing(currentIdx),
        child: const Icon(Icons.my_location),
      ),
      body: ListView.builder(
        controller: _scrollCtrl,
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 80),
        itemCount: boot.config.bots.length,
        itemBuilder: (ctx, i) {
          final bot = boot.config.bots[i];
          final prog = app.botProgress[bot.id] ?? BotProgressState(botId: bot.id, unlocked: i == 0);
          final gate = ProgressionEngine.evaluateGate(
            bot: bot,
            config: boot.config,
            verifiedRankedGames: app.counters.verifiedRankedGames,
          );
          final owned = app.ownedArmies.containsKey(bot.armyId);
          final theme = boot.config.themeFor(bot.armyId, highContrast: app.highContrast);
          final isCurrent = i == currentIdx;

          if (_compactList) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InkWell(
                borderRadius: BorderRadius.circular(AscendraRadii.md),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => BotDetailScreen(bot: bot))),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: Theme.of(context).cardTheme.color,
                    borderRadius: BorderRadius.circular(AscendraRadii.md),
                    border: Border.all(
                      color: isCurrent ? AscendraColors.gold : Theme.of(context).dividerColor,
                      width: isCurrent ? 1.5 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      KingAvatarWidget(
                        resolver: boot.resolver,
                        armyId: bot.armyId,
                        frameColor: prog.unlocked ? theme.accentColor : Colors.grey.shade700,
                        backdropColor: theme.secondaryColor,
                        size: 32,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${bot.order}. ${bot.kingName} — ${bot.armyName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                        ),
                      ),
                      Text('${bot.targetElo}', style: TextStyle(fontWeight: FontWeight.w800, color: theme.accentColor, fontSize: 12.5)),
                      const SizedBox(width: 8),
                      Icon(
                        !prog.unlocked
                            ? Icons.lock_outline
                            : prog.defeatedOnce
                                ? Icons.check_circle
                                : Icons.play_arrow,
                        size: 18,
                        color: !prog.unlocked
                            ? Colors.grey
                            : prog.defeatedOnce
                                ? AscendraColors.success
                                : AscendraColors.gold,
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          // Campaign Map node view
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 34,
                  child: Column(
                    children: [
                      Expanded(
                        child: Container(
                          width: 2,
                          color: i == 0 ? Colors.transparent : (prog.unlocked ? AscendraColors.gold : AscendraColors.borderDark),
                        ),
                      ),
                      Container(
                        width: isCurrent ? 20 : 14,
                        height: isCurrent ? 20 : 14,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: !prog.unlocked
                              ? AscendraColors.cardElevatedDark
                              : prog.defeatedOnce
                                  ? AscendraColors.success
                                  : AscendraColors.gold,
                          border: Border.all(
                            color: isCurrent ? Colors.white : theme.accentColor,
                            width: isCurrent ? 2 : 1,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Container(
                          width: 2,
                          color: i == boot.config.bots.length - 1
                              ? Colors.transparent
                              : (prog.defeatedOnce ? AscendraColors.gold : AscendraColors.borderDark),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AscendraRadii.lg),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => BotDetailScreen(bot: bot))),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          gradient: prog.unlocked
                              ? LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [
                                    theme.primaryColor.withValues(alpha: isCurrent ? 0.55 : 0.28),
                                    Theme.of(context).cardTheme.color ?? Theme.of(context).colorScheme.surfaceContainerLow,
                                  ],
                                )
                              : null,
                          color: prog.unlocked ? null : Theme.of(context).cardTheme.color,
                          borderRadius: BorderRadius.circular(AscendraRadii.lg),
                          border: Border.all(
                            color: isCurrent
                                ? AscendraColors.gold
                                : (bot.isFinalBoss ? AscendraColors.goldMuted : Theme.of(context).dividerColor),
                            width: isCurrent ? 1.6 : 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            KingAvatarWidget(
                              resolver: boot.resolver,
                              armyId: bot.armyId,
                              fallbackColor: Side.black,
                              fallbackRole: Role.king,
                              frameColor: prog.unlocked ? theme.accentColor : Colors.grey.shade700,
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
                                        child: Text(
                                          '${bot.order}. ${bot.kingName}',
                                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                        ),
                                      ),
                                      Text(
                                        '${bot.targetElo}',
                                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: theme.accentColor),
                                      ),
                                    ],
                                  ),
                                  Text(
                                    '${bot.armyName} • ${bot.difficultyTier}',
                                    style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400),
                                  ),
                                  const SizedBox(height: 5),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      _StatusChip(
                                        label: !prog.unlocked
                                            ? 'Locked'
                                            : gate.isPracticeOnly
                                                ? 'Practice Only (${gate.remainingOnlineGames} ranked left)'
                                                : prog.defeatedOnce
                                                    ? 'Defeated ${prog.conquestWins}/${bot.requiredConquestWins}'
                                                    : 'Conquest Ready',
                                        color: !prog.unlocked
                                            ? Colors.grey
                                            : gate.isPracticeOnly
                                                ? AscendraColors.warning
                                                : prog.defeatedOnce
                                                    ? AscendraColors.success
                                                    : AscendraColors.gold,
                                      ),
                                      if (owned)
                                        const _StatusChip(label: 'Army Owned', color: AscendraColors.success),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Dedicated King Challenge Screen with full-width procedural themed backdrop,
/// official King avatar, kingdom lore, piece names, board preview, sound preview,
/// and skippable battle VS intro before starting gameplay.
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

  Future<void> _launchWithBattleIntro(GameplayConfig config) async {
    final app = ref.read(appStateProvider);
    ref.read(appStateProvider.notifier).playArmyClip(widget.bot.armyId, 'select');
    if (!app.reducedMotion) {
      await showDialog(
        context: context,
        barrierDismissible: true,
        builder: (ctx) {
          Future.delayed(const Duration(milliseconds: 900), () {
            if (ctx.mounted && Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
          });
          final boot = ref.read(bootstrapProvider);
          final theme = boot.config.themeFor(widget.bot.armyId);
          final packEntry = boot.config.kingdomsPack?.entryForArmy(widget.bot.armyId);
          return GestureDetector(
            onTap: () {
              if (ctx.mounted && Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
            },
            child: Dialog(
              backgroundColor: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [theme.primaryColor, theme.secondaryColor]),
                  borderRadius: BorderRadius.circular(AscendraRadii.xl),
                  border: Border.all(color: theme.accentColor, width: 1.5),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        PlayerAvatarWidget(
                          resolver: boot.resolver,
                          armyId: app.cosmetics.avatarArmyId,
                          pieceColor: app.cosmetics.avatarPieceColor,
                          pieceRole: app.cosmetics.avatarPieceRole,
                          frameColor: AscendraColors.gold,
                          size: 56,
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 14),
                          child: Text(
                            'VS',
                            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, color: AscendraColors.gold),
                          ),
                        ),
                        KingAvatarWidget(
                          resolver: boot.resolver,
                          armyId: widget.bot.armyId,
                          frameColor: theme.accentColor,
                          backdropColor: theme.primaryColor,
                          size: 56,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '${app.username}  VS  ${widget.bot.kingName}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: Colors.white),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${widget.bot.armyName} • ${widget.bot.targetElo} ELO'
                      '${packEntry?.kingdom != null ? "\n${packEntry!.kingdom}" : ""}',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: theme.accentColor, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 10),
                    const Text('Tap anywhere to skip', style: TextStyle(fontSize: 11, color: Colors.white60)),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }
    if (!mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => GameplayScreen(config: config)));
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
    final theme = boot.config.themeFor(bot.armyId, highContrast: app.highContrast);
    final packEntry = boot.config.kingdomsPack?.entryForArmy(bot.armyId);
    final isHindiLocale = Localizations.localeOf(context).languageCode.toLowerCase() == 'hi';

    final estReward = ProgressionEngine.computeProvisionalBotReward(
      bot: bot,
      result: 'win',
      isPracticeOnly: gate.isPracticeOnly,
      isFirstDefeat: !prog.defeatedOnce,
      alreadyOwnsArmy: owned,
      rewardWinsPostOwnership: prog.rewardEligibleWinsPostOwnership,
    );

    return Scaffold(
      appBar: AppBar(title: Text('${bot.kingName} — ${bot.targetElo} ELO')),
      body: ListView(
        children: [
          // Full-width procedural themed King banner
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [theme.primaryColor, theme.secondaryColor],
              ),
              border: Border(bottom: BorderSide(color: theme.accentColor.withValues(alpha: 0.6))),
            ),
            child: Row(
              children: [
                KingAvatarWidget(
                  resolver: boot.resolver,
                  armyId: bot.armyId,
                  fallbackColor: Side.black,
                  fallbackRole: Role.king,
                  frameColor: theme.accentColor,
                  backdropColor: theme.primaryColor,
                  size: 78,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${bot.difficultyTier.toUpperCase()} • ${bot.personality.toUpperCase()}',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: theme.accentColor, letterSpacing: 0.8),
                      ),
                      Text(bot.kingName, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Colors.white)),
                      Text(
                        '${bot.armyName} • Target ELO ${bot.targetElo}',
                        style: const TextStyle(color: Color(0xFFDDE2EB), fontSize: 12.5),
                      ),
                      if (packEntry?.kingdom != null)
                        Text(
                          packEntry!.kingdom!,
                          style: TextStyle(color: theme.accentColor, fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                    ],
                  ),
                ),
                MiniBoardPreview(
                  lightSquare: theme.lightSquare,
                  darkSquare: theme.darkSquare,
                  borderColor: theme.boardBorder,
                  size: 56,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHindiLocale && (packEntry?.loreHi?.story.isNotEmpty ?? false)
                      ? packEntry!.loreHi!.story
                      : bot.description,
                  style: const TextStyle(fontSize: 13.5, height: 1.4),
                ),
                const SizedBox(height: 6),
                Text(
                  'Playing style: ${isHindiLocale && (packEntry?.loreHi?.style.isNotEmpty ?? false) ? packEntry!.loreHi!.style : bot.playingStyle}',
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400),
                ),
                if (packEntry?.loreHi != null && packEntry!.loreHi!.taunt.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: theme.primaryColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(AscendraRadii.md),
                      border: Border.all(color: theme.accentColor.withValues(alpha: 0.35)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '“${packEntry.loreHi!.taunt}”',
                          style: const TextStyle(fontSize: 12.5, fontStyle: FontStyle.italic, height: 1.35),
                        ),
                        if (!isHindiLocale && packEntry.loreHi!.story.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            packEntry.loreHi!.story,
                            style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400, height: 1.35),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                // Army Piece Preview strip with official names and explicit sound preview button
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context).cardTheme.color,
                    borderRadius: BorderRadius.circular(AscendraRadii.lg),
                    border: Border.all(color: Theme.of(context).dividerColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${bot.armyName} Preview',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (packEntry != null && packEntry.soundName.isNotEmpty)
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              ),
                              icon: const Icon(Icons.volume_up, size: 16),
                              label: Text(packEntry.soundName, style: const TextStyle(fontSize: 11)),
                              onPressed: () => ref.read(appStateProvider.notifier).playArmyClip(bot.armyId, 'select'),
                            ),
                          const SizedBox(width: 6),
                          Text(
                            owned ? 'OWNED' : '${prog.conquestWins}/${bot.requiredConquestWins} wins',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: owned ? AscendraColors.success : AscendraColors.gold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: const [Role.king, Role.queen, Role.rook, Role.bishop, Role.knight, Role.pawn].map((r) {
                          final roleCode = switch (r) {
                            Role.king => 'K',
                            Role.queen => 'Q',
                            Role.rook => 'R',
                            Role.bishop => 'B',
                            Role.knight => 'N',
                            Role.pawn => 'P',
                          };
                          final label = packEntry?.pieceNameForRoleCode(roleCode) ?? r.name;
                          return Expanded(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => ref.read(appStateProvider.notifier).playArmyClip(bot.armyId, roleCode),
                              child: Column(
                                children: [
                                  PieceAssetWidget(
                                    resolver: boot.resolver,
                                    armyId: bot.armyId,
                                    color: Side.white,
                                    role: r,
                                    size: 36,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    label,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 9.5, color: Colors.grey.shade400),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _StatusChip(label: 'Conquest: ${prog.conquestWins}/${bot.requiredConquestWins}', color: AscendraColors.gold),
                    _StatusChip(label: 'Est. Win Reward: +${estReward.xp} XP / +${estReward.ap} AP', color: AscendraColors.info),
                    _StatusChip(label: 'D/L: ${prog.drawCount}/${prog.lossCount}', color: Colors.grey),
                  ],
                ),
                const SizedBox(height: 12),
                if (!prog.unlocked)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AscendraColors.warning.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(AscendraRadii.md),
                      border: Border.all(color: AscendraColors.warning.withValues(alpha: 0.5)),
                    ),
                    child: const Text(
                      'Locked: Defeat the previous campaign opponent sequentially to unlock this King. Purchasing an army never skips campaign order.',
                      style: TextStyle(fontSize: 12.5),
                    ),
                  )
                else if (gate.isPracticeOnly)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AscendraColors.warning.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(AscendraRadii.md),
                      border: Border.all(color: AscendraColors.warning.withValues(alpha: 0.5)),
                    ),
                    child: Text(
                      'Online Gate: Requires ${gate.requiredOnlineGames} verified Ranked Online games (${gate.remainingOnlineGames} more needed). Practice games are available now, with NO XP, AP, conquest wins, or retroactive credit.',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                const SizedBox(height: 14),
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
                    labelText: 'Optional Practice FEN',
                  ),
                ),
                const SizedBox(height: 16),
                if (prog.unlocked && gate.isGateSatisfied) ...[
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.sports_martial_arts),
                      label: const Text('Start Reward-Eligible Conquest'),
                      onPressed: () => _launchWithBattleIntro(
                        GameplayConfig(
                          mode: GameModeType.botCampaign,
                          bot: bot,
                          playerSide: _side,
                          timeControl: TimeControlPreset.untimed,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (prog.unlocked)
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.school_outlined),
                      label: Text(gate.isPracticeOnly ? 'Play Practice Only' : 'Practice Battle (Hints & Undo)'),
                      onPressed: () => Navigator.push(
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
                      ),
                    ),
                  ),
              ],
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
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color)),
    );
  }
}
