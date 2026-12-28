import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/progression/progression_engine.dart';
import '../../domain/services/asset_resolver.dart';
import '../../features/armies/army_screens.dart';
import '../../features/campaign/campaign_screens.dart';
import '../../features/gameplay/gameplay_screen.dart';
import '../../features/online/online_gameplay_screen.dart';
import '../../state/app_state.dart';
import 'ascendra_logo.dart';
import 'piece_asset_widget.dart';

/// Derives the three 9-King Elo chapter ranges strictly from the official 27-bot registry.
List<({int start, int end, String label})> deriveEloChapters(List<BotEntry> bots) {
  if (bots.length < 27) {
    return [
      (start: 0, end: bots.length, label: bots.isEmpty ? 'All' : '${bots.first.targetElo} – ${bots.last.targetElo}'),
    ];
  }
  return [
    (start: 0, end: 9, label: '${bots[0].targetElo} – ${bots[8].targetElo}'),
    (start: 9, end: 18, label: '${bots[9].targetElo} – ${bots[17].targetElo}'),
    (start: 18, end: 27, label: '${bots[18].targetElo} – ${bots[26].targetElo}'),
  ];
}

enum MedallionState { defeated, current, practiceOnly, locked, owned }

/// Circular King/Starter medallion using the supplied 320x320 PNG avatar unchanged,
/// decoded near its physical pixel size to stay memory-light across scrolling and grids.
class KingMedallionAvatar extends StatelessWidget {
  final PieceAssetResolver resolver;
  final String armyId;
  final double size;
  final MedallionState state;
  final bool showStatusBadge;
  final Color? ringOverride;

  const KingMedallionAvatar({
    super.key,
    required this.resolver,
    required this.armyId,
    required this.size,
    required this.state,
    this.showStatusBadge = true,
    this.ringOverride,
  });

  @override
  Widget build(BuildContext context) {
    final avatarPath = resolver.resolveAvatar(armyId);
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final decodePx = (size * dpr).round().clamp(48, 320);
    final isClosed = state == MedallionState.locked;
    final isNow = state == MedallionState.current;
    final isEarned = state == MedallionState.defeated || state == MedallionState.owned;
    final isPractice = state == MedallionState.practiceOnly;

    final scheme = Theme.of(context).colorScheme;
    final bg = Theme.of(context).scaffoldBackgroundColor;

    final badgeBg = isNow
        ? scheme.primary
        : isEarned
            ? scheme.secondary
            : isPractice
                ? AscendraColors.amber
                : const Color(0xFF263F50);
    final badgeFg = isNow
        ? scheme.onPrimary
        : isEarned
            ? scheme.onSecondary
            : isPractice
                ? AscendraColors.onAmber
                : const Color(0xFFDBE5EE);
    final badgeIcon = switch (state) {
      MedallionState.defeated => Icons.check_rounded,
      MedallionState.owned => Icons.workspace_premium_rounded,
      MedallionState.current => Icons.bolt_rounded,
      MedallionState.practiceOnly => Icons.schedule_rounded,
      MedallionState.locked => Icons.lock_outline_rounded,
    };

    Widget image;
    if (avatarPath != null) {
      image = Image.asset(
        avatarPath,
        width: size,
        height: size,
        cacheWidth: decodePx,
        cacheHeight: decodePx,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => PieceAssetWidget(
          resolver: resolver,
          armyId: armyId,
          color: Side.black,
          role: Role.king,
          size: size * 0.72,
        ),
      );
    } else {
      image = PieceAssetWidget(
        resolver: resolver,
        armyId: armyId,
        color: Side.black,
        role: Role.king,
        size: size * 0.72,
      );
    }

    if (isClosed) {
      image = ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          0.62, 0.20, 0.06, 0, 0,
          0.16, 0.65, 0.06, 0, 0,
          0.12, 0.20, 0.56, 0, 0,
          0, 0, 0, 0.90, 0,
        ]),
        child: image,
      );
    }

    final ringColor = ringOverride ??
        (isNow
            ? scheme.primary
            : isPractice
                ? AscendraColors.amber
                : Colors.transparent);
    final showRing = ringColor != Colors.transparent;
    final badgeSize = (size * 0.29).clamp(16.0, 26.0);

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: showRing ? Border.all(color: ringColor, width: 2.2) : null,
            ),
            padding: showRing ? const EdgeInsets.all(2) : EdgeInsets.zero,
            child: ClipOval(child: image),
          ),
          if (showStatusBadge)
            Positioned(
              right: -1,
              bottom: 0,
              child: Container(
                width: badgeSize,
                height: badgeSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: badgeBg,
                  border: Border.all(color: bg, width: 2),
                ),
                child: Icon(badgeIcon, size: badgeSize * 0.58, color: badgeFg),
              ),
            ),
        ],
      ),
    );
  }
}

/// Horizontal Elo range selector tabs (`100 – 1400`, `1500 – 2300`, `2400 – 3200`).
class EloRangeTabs extends StatelessWidget {
  final List<({int start, int end, String label})> chapters;
  final int activeIndex;
  final ValueChanged<int> onSelect;

  const EloRangeTabs({
    super.key,
    required this.chapters,
    required this.activeIndex,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final divider = Theme.of(context).dividerColor;

    return Row(
      children: List.generate(chapters.length, (i) {
        final on = i == activeIndex;
        return Expanded(
          child: Semantics(
            selected: on,
            button: true,
            label: 'Elo ${chapters[i].label}',
            child: InkWell(
              onTap: () => onSelect(i),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: on ? scheme.primary : divider,
                        width: on ? 2.2 : 1.0,
                      ),
                    ),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        chapters[i].label,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                          color: on ? scheme.primary : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }
}

/// Shared 3x3 portrait grid used by BOTH `BotPickerScreen` (campaign status semantics)
/// and `KingdomsScreen` Collection tab (ownership semantics — never conflated!).
///
/// Adapts gracefully to short heights, landscape, split-screen, and 1.3x / 2.0x text scaling
/// without shrinking text globally, clamping text scale, or hiding content behind ClipRect.
class KingPortraitGrid extends StatelessWidget {
  final List<BotEntry> bots;
  final bool isCollection;
  final PieceAssetResolver resolver;
  final AppState app;
  final dynamic config;
  final ValueChanged<BotEntry> onTapBot;

  const KingPortraitGrid({
    super.key,
    required this.bots,
    required this.isCollection,
    required this.resolver,
    required this.app,
    required this.config,
    required this.onTapBot,
  });

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final scheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        final rows = (bots.length / 3).ceil().clamp(1, 3);
        final colW = w / 3.0;
        final targetRowH = h / rows;
        final estTextH = (16 * 1.2 + 13 * 1.2 + 6) * textScale;
        final minTileH = (48.0 + estTextH).clamp(92.0, 220.0);

        final fitsWithoutScroll = h >= (minTileH * rows) && textScale <= 1.25;

        Widget buildTile(BotEntry bot, double tileH, double tileW) {
          final bp = app.botProgress[bot.id] ?? BotProgressState(botId: bot.id, unlocked: bot.order == 1);
          final gate = ProgressionEngine.evaluateGate(
            bot: bot,
            config: config,
            verifiedRankedGames: app.counters.verifiedRankedGames,
          );
          final owned = app.ownedArmies.containsKey(bot.armyId);

          final MedallionState mState;
          final String statusWord;
          if (isCollection) {
            mState = owned ? MedallionState.owned : MedallionState.locked;
            statusWord = owned ? 'collected' : 'locked';
          } else {
            if (!bp.unlocked) {
              mState = MedallionState.locked;
              statusWord = 'locked';
            } else if (bp.defeatedOnce) {
              mState = MedallionState.defeated;
              statusWord = 'defeated';
            } else if (gate.isPracticeOnly) {
              mState = MedallionState.practiceOnly;
              statusWord = 'practice only, ${gate.remainingOnlineGames} ranked games remaining';
            } else {
              mState = MedallionState.current;
              statusWord = 'current opponent';
            }
          }

          final maxAvatarByH = (tileH - estTextH - 10).clamp(44.0, 96.0);
          final maxAvatarByW = (tileW * 0.72).clamp(44.0, 96.0);
          final avatarSize = maxAvatarByH < maxAvatarByW ? maxAvatarByH : maxAvatarByW;
          final nameHighlight = !isCollection && mState == MedallionState.current;

          return Semantics(
            button: true,
            label: '${bot.kingName}, ${bot.targetElo} Elo, $statusWord',
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(AscendraRadii.lg),
              onTap: () => onTapBot(bot),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    KingMedallionAvatar(
                      resolver: resolver,
                      armyId: bot.armyId,
                      size: avatarSize,
                      state: mState,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      bot.kingName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: nameHighlight ? FontWeight.w800 : FontWeight.w600,
                        height: 1.15,
                        color: nameHighlight ? scheme.primary : scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '${bot.targetElo} Elo',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.15,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        if (fitsWithoutScroll) {
          return Column(
            children: List.generate(rows, (r) {
              return Expanded(
                child: Row(
                  children: List.generate(3, (c) {
                    final idx = r * 3 + c;
                    if (idx >= bots.length) return const Expanded(child: SizedBox());
                    return Expanded(child: buildTile(bots[idx], targetRowH, colW));
                  }),
                ),
              );
            }),
          );
        }

        // Adaptive fallback for large text / narrow split-screen / short landscape:
        // keep every tile readable and reachable without shrinking text or clipping.
        final crossAxisCount = w < 330 && textScale >= 1.6 ? 2 : 3;
        final adaptiveTileH = (minTileH + 8).clamp(112.0, 230.0);
        return GridView.builder(
          padding: const EdgeInsets.symmetric(vertical: 6),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            mainAxisExtent: adaptiveTileH,
            crossAxisSpacing: 6,
            mainAxisSpacing: 6,
          ),
          itemCount: bots.length,
          itemBuilder: (_, idx) => buildTile(bots[idx], adaptiveTileH, w / crossAxisCount),
        );
      },
    );
  }
}

/// Focused Online Matchmaking setup sheet — keeps every existing timed preset
/// grouped by speed, persists Ranked/Casual & preset choice, and NEVER hits the
/// network just from opening the sheet!
Future<void> showOnlineSetupSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _OnlineSetupSheetBody(),
  );
}

class _OnlineSetupSheetBody extends ConsumerStatefulWidget {
  const _OnlineSetupSheetBody();

  @override
  ConsumerState<_OnlineSetupSheetBody> createState() => _OnlineSetupSheetBodyState();
}

class _OnlineSetupSheetBodyState extends ConsumerState<_OnlineSetupSheetBody> {
  late String _mode;
  late String _selectedLabel;

  @override
  void initState() {
    super.initState();
    final app = ref.read(appStateProvider);
    _mode = app.lastOnlineMode;
    _selectedLabel = app.lastOnlineTimeControlLabel;
  }

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final scheme = Theme.of(context).colorScheme;
    final presets = boot.config.timeControls;
    final chosen = presets.firstWhere(
      (p) => p.label == _selectedLabel,
      orElse: () => presets.firstWhere((p) => p.label == '5+0', orElse: () => presets.first),
    );

    final grouped = <TimeCategory, List<TimeControlPreset>>{
      TimeCategory.bullet: presets.where((p) => p.category == TimeCategory.bullet).toList(),
      TimeCategory.blitz: presets.where((p) => p.category == TimeCategory.blitz).toList(),
      TimeCategory.rapid: presets.where((p) => p.category == TimeCategory.rapid).toList(),
      TimeCategory.classical: presets.where((p) => p.category == TimeCategory.classical).toList(),
    };

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AscendraSpace.sideMargin, 0, AscendraSpace.sideMargin, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('ONLINE CHESS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.4, color: scheme.primary)),
            const SizedBox(height: 2),
            Text('Play online', style: AscendraTheme.serifStyle(context, fontSize: 28)),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'ranked', label: Text('Ranked')),
                ButtonSegment(value: 'casual', label: Text('Casual')),
              ],
              selected: {_mode},
              onSelectionChanged: (s) => setState(() => _mode = s.first),
            ),
            const SizedBox(height: 14),
            for (final entry in grouped.entries)
              if (entry.value.isNotEmpty) ...[
                Text(
                  entry.key.name[0].toUpperCase() + entry.key.name.substring(1),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: entry.value.map((p) {
                    final on = p.label == chosen.label;
                    return ChoiceChip(
                      label: Text(p.label),
                      selected: on,
                      onSelected: (_) => setState(() => _selectedLabel = p.label),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
              ],
            Row(
              children: [
                Icon(
                  app.backendOnline ? Icons.circle : Icons.circle_outlined,
                  size: 10,
                  color: app.backendOnline ? AscendraColors.success : AscendraColors.amber,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    app.backendOnline
                        ? 'Online server connected'
                        : 'Offline right now — you can still save your preference or retry in Settings.',
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  ref.read(appStateProvider.notifier).setOnlinePreferences(
                        mode: _mode,
                        timeControlLabel: chosen.label,
                      );
                  Navigator.pop(context);
                  if (app.backendOnline && chosen.initialSeconds > 0) {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => OnlineGameplayScreen(mode: _mode, timeControl: chosen),
                      ),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Saved $_mode · ${chosen.label}. Connect online under Settings to start a live match.'),
                      ),
                    );
                  }
                },
                child: Text(
                  app.backendOnline
                      ? 'Start ${_mode == 'ranked' ? 'ranked' : 'casual'} · ${chosen.label}'
                      : 'Save ${_mode == 'ranked' ? 'ranked' : 'casual'} · ${chosen.label}',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Focused Pass & Play sheet with Untimed + all time presets and board rotation option.
Future<void> showPassAndPlaySetupSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _PassAndPlaySheetBody(),
  );
}

class _PassAndPlaySheetBody extends ConsumerStatefulWidget {
  const _PassAndPlaySheetBody();

  @override
  ConsumerState<_PassAndPlaySheetBody> createState() => _PassAndPlaySheetBodyState();
}

class _PassAndPlaySheetBodyState extends ConsumerState<_PassAndPlaySheetBody> {
  late String _label;

  @override
  void initState() {
    super.initState();
    _label = ref.read(appStateProvider).lastPassAndPlayTimeControlLabel;
  }

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final all = [TimeControlPreset.untimed, ...boot.config.timeControls];
    final chosen = all.firstWhere((p) => p.label == _label, orElse: () => TimeControlPreset.untimed);
    final scheme = Theme.of(context).colorScheme;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AscendraSpace.sideMargin, 0, AscendraSpace.sideMargin, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('OFFLINE TWO-PLAYER', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.4, color: scheme.primary)),
            const SizedBox(height: 2),
            Text('Pass & Play', style: AscendraTheme.serifStyle(context, fontSize: 28)),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Auto-rotate board between turns'),
              value: app.autoRotatePassAndPlay,
              onChanged: (v) => ref.read(appStateProvider.notifier).setAutoRotatePassAndPlay(v),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: all.map((p) {
                return ChoiceChip(
                  label: Text(p.label),
                  selected: p.label == chosen.label,
                  onSelected: (_) => setState(() => _label = p.label),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  ref.read(appStateProvider.notifier).setPassAndPlayTimeControl(chosen.label);
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => GameplayScreen(
                        config: GameplayConfig(
                          mode: GameModeType.passAndPlay,
                          timeControl: chosen,
                        ),
                      ),
                    ),
                  );
                },
                child: Text('Start Pass & Play · ${chosen.label}'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Themed King Detail Bottom Sheet used from Play bots picker, Journey map, and Collection.
/// Preserves picker page, filter, and focus when opened/closed. Never auto-plays sound!
Future<void> showKingDetailSheet(
  BuildContext context,
  WidgetRef ref, {
  required BotEntry bot,
  bool isCollection = false,
  bool practiceOnlyMode = false,
  int initialTab = 0,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _KingDetailSheetBody(
      bot: bot,
      isCollection: isCollection,
      practiceOnlyMode: practiceOnlyMode,
      initialTab: initialTab,
    ),
  );
}

class _KingDetailSheetBody extends ConsumerStatefulWidget {
  final BotEntry bot;
  final bool isCollection;
  final bool practiceOnlyMode;
  final int initialTab;

  const _KingDetailSheetBody({
    required this.bot,
    required this.isCollection,
    required this.practiceOnlyMode,
    required this.initialTab,
  });

  @override
  ConsumerState<_KingDetailSheetBody> createState() => _KingDetailSheetBodyState();
}

class _KingDetailSheetBodyState extends ConsumerState<_KingDetailSheetBody> {
  late int _tab;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab.clamp(0, 2);
  }

  @override
  Widget build(BuildContext context) {
    final bot = widget.bot;
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final pack = boot.config.kingdomsPack?.entryForArmy(bot.armyId);
    final theme = boot.config.themeFor(bot.armyId, highContrast: app.highContrast);
    final bp = app.botProgress[bot.id] ?? BotProgressState(botId: bot.id, unlocked: bot.order == 1);
    final owned = app.ownedArmies.containsKey(bot.armyId);
    final equipped = app.cosmetics.equippedPieceSetId == bot.armyId;
    final eval = ProgressionEngine.evaluateArmyUnlock(
      bot: bot,
      config: boot.config,
      botProgress: bp,
      counters: app.counters,
      apBalance: app.apBalance,
      owned: owned,
    );
    final gate = eval.gate;
    final prevBot = bot.order >= 2 ? boot.config.bots[bot.order - 2] : null;
    final isHindi = Localizations.localeOf(context).languageCode.toLowerCase() == 'hi';

    final mState = widget.isCollection
        ? (owned ? MedallionState.owned : MedallionState.locked)
        : !bp.unlocked
            ? MedallionState.locked
            : bp.defeatedOnce
                ? MedallionState.defeated
                : gate.isPracticeOnly
                    ? MedallionState.practiceOnly
                    : MedallionState.current;

    Widget actionRow;
    if (widget.isCollection) {
      if (owned) {
        actionRow = SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: equipped
                ? null
                : () {
                    notifier.updateCosmetics(
                      app.cosmetics.copyWith(
                        equippedPieceSetId: bot.armyId,
                        equippedBoardThemeId: bot.armyId,
                        soundPackId: bot.armyId,
                      ),
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Equipped ${bot.armyName}')),
                    );
                  },
            child: Text(equipped ? 'Equipped' : 'Equip set'),
          ),
        );
      } else {
        actionRow = SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: eval.currencyEligible
                ? () async {
                    final err = await notifier.unlockArmyAuthoritative(bot, veteran: false);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(err ?? 'Unlocked ${bot.armyName}')),
                    );
                  }
                : eval.veteranEligible
                    ? () async {
                        final err = await notifier.unlockArmyAuthoritative(bot, veteran: true);
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(err ?? 'Claimed ${bot.armyName}')),
                        );
                      }
                    : null,
            child: Text(
              eval.currencyEligible
                  ? 'Buy · ${bot.pointsPrice} AP'
                  : eval.veteranEligible
                      ? 'Claim Veteran'
                      : 'Locked · Preview only',
            ),
          ),
        );
      }
    } else if (!bp.unlocked && prevBot != null) {
      actionRow = SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: () {
            Navigator.pop(context);
            showKingDetailSheet(context, ref, bot: prevBot);
          },
          child: Text('View ${prevBot.kingName} first'),
        ),
      );
    } else if (widget.practiceOnlyMode) {
      actionRow = SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: () {
            Navigator.pop(context);
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => GameplayScreen(
                  config: GameplayConfig(
                    mode: GameModeType.botPractice,
                    bot: bot,
                    forcePracticeOnly: true,
                  ),
                ),
              ),
            );
          },
          child: const Text('Start Practice'),
        ),
      );
    } else {
      actionRow = Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () {
                Navigator.pop(context);
                if (gate.isPracticeOnly) {
                  showOnlineSetupSheet(context, ref);
                } else {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => GameplayScreen(
                        config: GameplayConfig(
                          mode: GameModeType.botPractice,
                          bot: bot,
                          forcePracticeOnly: true,
                        ),
                      ),
                    ),
                  );
                }
              },
              child: Text(gate.isPracticeOnly ? 'Play online' : 'Practice'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => GameplayScreen(
                      config: gate.isPracticeOnly
                          ? GameplayConfig(
                              mode: GameModeType.botPractice,
                              bot: bot,
                              forcePracticeOnly: true,
                            )
                          : GameplayConfig(
                              mode: GameModeType.botCampaign,
                              bot: bot,
                            ),
                    ),
                  ),
                );
              },
              child: Text(gate.isPracticeOnly ? 'Play (No Rewards)' : 'Challenge'),
            ),
          ),
        ],
      );
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AscendraSpace.sideMargin, 0, AscendraSpace.sideMargin, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${pack?.kingdom ?? bot.difficultyTier} · ${bot.targetElo} Elo',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.2, color: scheme.primary),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => widget.isCollection
                            ? ArmyDetailScreen(bot: bot)
                            : BotDetailScreen(bot: bot),
                      ),
                    );
                  },
                  child: const Text('Full details'),
                ),
              ],
            ),
            Row(
              children: [
                KingMedallionAvatar(
                  resolver: boot.resolver,
                  armyId: bot.armyId,
                  size: 74,
                  state: mState,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(bot.kingName, style: AscendraTheme.serifStyle(context, fontSize: 28)),
                      Text(bot.armyName, style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ),
                MiniBoardPreview(
                  lightSquare: theme.lightSquare,
                  darkSquare: theme.darkSquare,
                  borderColor: theme.boardBorder,
                  size: 46,
                ),
              ],
            ),
            const SizedBox(height: 12),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('King')),
                ButtonSegment(value: 1, label: Text('Pieces')),
                ButtonSegment(value: 2, label: Text('Unlock')),
              ],
              selected: {_tab},
              onSelectionChanged: (s) => setState(() => _tab = s.first),
            ),
            const SizedBox(height: 12),
            if (_tab == 0) ...[
              Text(
                isHindi && (pack?.loreHi?.story.isNotEmpty ?? false)
                    ? pack!.loreHi!.story
                    : bot.description,
                style: TextStyle(fontSize: 14.5, height: 1.45, color: scheme.onSurface),
              ),
              const SizedBox(height: 8),
              if (pack != null && pack.soundName.isNotEmpty)
                InkWell(
                  borderRadius: BorderRadius.circular(AscendraRadii.md),
                  onTap: () => notifier.playArmyClip(bot.armyId, 'select'),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(
                      children: [
                        Icon(Icons.volume_up_rounded, color: scheme.secondary, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          'Listen · ${pack.soundName}',
                          style: TextStyle(color: scheme.secondary, fontWeight: FontWeight.w600, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                !bp.unlocked && prevBot != null
                    ? 'Defeat ${prevBot.kingName} to reach this King.'
                    : gate.isPracticeOnly
                        ? 'You can play now, but XP, AP, conquest wins & achievements unlock after ${gate.requiredOnlineGames} verified Ranked Online ${gate.requiredOnlineGames == 1 ? "game" : "games"} (${gate.remainingOnlineGames} more needed).'
                        : bp.defeatedOnce
                            ? 'Already defeated · Replay available (${bp.conquestWins}/${bot.requiredConquestWins} army wins).'
                            : 'Current opponent · ${bot.requiredConquestWins} win${bot.requiredConquestWins == 1 ? "" : "s"} to collect army.',
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
              ),
            ] else if (_tab == 1) ...[
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 2,
                childAspectRatio: 4.0,
                children: const ['K', 'Q', 'R', 'B', 'N', 'P'].map((code) {
                  return Row(
                    children: [
                      SizedBox(
                        width: 22,
                        child: Text(code, style: TextStyle(fontWeight: FontWeight.w800, color: scheme.secondary)),
                      ),
                      Expanded(
                        child: Text(
                          pack?.pieceNameForRoleCode(code) ?? code,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5),
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
              Text(
                owned ? 'Available in your collection.' : 'Locked · You can preview these pieces.',
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
            ] else ...[
              _StatRow('Conquest wins', '${bp.conquestWins} / ${bot.requiredConquestWins}'),
              _StatRow('Purchase', '${bot.pointsPrice} AP'),
              _StatRow('Veteran games', '${app.counters.verifiedRankedGames} / ${bot.veteranGamesRequired}'),
              _StatRow('Veteran wins', '${app.counters.verifiedRankedWins} / ${bot.veteranWinsRequired}'),
              const SizedBox(height: 6),
              Text(
                owned
                    ? 'Collected permanently.'
                    : bot.requiredOnlineGamesGate > 0
                        ? 'Conquest and AP require ${bot.requiredOnlineGamesGate} verified ranked ${bot.requiredOnlineGamesGate == 1 ? "game" : "games"}. Veteran uses cumulative counts only (no win-rate rule).'
                        : 'Choose any one path to collect this army.',
                style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 16),
            actionRow,
          ],
        ),
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  final String label;
  final String value;
  const _StatRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13.5)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
        ],
      ),
    );
  }
}
