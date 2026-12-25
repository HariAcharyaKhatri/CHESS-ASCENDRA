import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../data/network/realtime_coordinator.dart';
import '../../domain/relics/relic_system.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/chapter_scenery.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../shared/widgets/king_picker_widgets.dart';
import '../../state/app_state.dart';
import '../armies/army_screens.dart';
import '../campaign/bot_picker_screen.dart';
import '../online/private_room_screen.dart';
import '../review/review_screen.dart';

class HomeScreen extends ConsumerWidget {
  final VoidCallback onOpenPlay;
  final VoidCallback onOpenKingdoms;
  final VoidCallback onOpenSocial;
  final VoidCallback onOpenProfile;
  final RealtimeCoordinator? realtime;

  const HomeScreen({
    super.key,
    required this.onOpenPlay,
    required this.onOpenKingdoms,
    required this.onOpenSocial,
    required this.onOpenProfile,
    this.realtime,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final bots = boot.config.bots;
    final currentIdx = app.currentCampaignIndex(bots);
    final nextBot = bots[currentIdx.clamp(0, bots.length - 1)];
    final chapter = (currentIdx ~/ 9).clamp(0, 2);
    final pack = boot.config.kingdomsPack?.entryForArmy(nextBot.armyId);
    final relic = RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers);
    final cleared = app.clearedCampaignCount(bots);
    final ownedCount = app.ownedArmies.length;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 14,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.workspace_premium_rounded, color: scheme.secondary, size: 22),
            const SizedBox(width: 6),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text('Ascendra', style: AscendraTheme.serifStyle(context, fontSize: 24)),
              ),
            ),
          ],
        ),
        actions: [
          Tooltip(
            message: 'Level ${app.playerLevel}, ${app.totalXp}/${app.xpForNextLevel} XP',
            child: InkWell(
              borderRadius: BorderRadius.circular(AscendraRadii.pill),
              onTap: onOpenProfile,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                child: Text(
                  '${app.apBalance} AP',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.secondary),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Notifications',
            visualDensity: VisualDensity.compact,
            onPressed: onOpenSocial,
            icon: Badge(
              isLabelVisible: app.notifications.isNotEmpty,
              label: Text('${app.notifications.length}'),
              child: const Icon(Icons.notifications_outlined, size: 21),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Semantics(
              button: true,
              label: 'Open profile, ${app.username}, Level ${app.playerLevel}',
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onOpenProfile,
                child: SizedBox(
                  width: 44,
                  height: 48,
                  child: Center(
                    child: PlayerAvatarWidget(
                      resolver: boot.resolver,
                      armyId: app.cosmetics.avatarArmyId,
                      pieceColor: app.cosmetics.avatarPieceColor,
                      pieceRole: app.cosmetics.avatarPieceRole,
                      frameColor: scheme.secondary,
                      size: 32,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxHeight < 620;
            final heroH = (constraints.maxHeight * (compact ? 0.25 : 0.28)).clamp(140.0, 224.0);
            final body = Padding(
              padding: const EdgeInsets.symmetric(horizontal: AscendraSpace.sideMargin),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Primary Play online action with last used preset
                  _PrimaryOnlineButton(
                    tcLabel: app.lastOnlineTimeControlLabel,
                    modeLabel: app.lastOnlineMode == 'casual' ? 'Casual' : 'Ranked',
                    onTap: () => showOnlineSetupSheet(context, ref),
                  ),
                  if (realtime != null)
                    ListenableBuilder(
                      listenable: realtime!,
                      builder: (context, _) {
                        final m = realtime!.recoverableMatch;
                        final initSec = (m?['initialSeconds'] as num?)?.toInt() ?? 0;
                        // Phase 8: Active-game recovery card ONLY for >= 600s (10 min) base time!
                        if (m == null || initSec < 600) return const SizedBox.shrink();
                        final parts = m['participants'] as Map?;
                        final opp = (parts?['black'] is Map ? parts!['black'] : parts?['white']) as Map?;
                        final oppName = opp?['displayName']?.toString() ?? opp?['username']?.toString() ?? 'Opponent';
                        final oppCode = opp?['countryCode']?.toString() ?? 'UN';
                        final tcLabel = m['timeControlLabel']?.toString() ?? '${initSec ~/ 60}+0';
                        final wSec = ((m['whiteTimeMs'] as num?)?.toInt() ?? initSec * 1000) ~/ 1000;
                        final bSec = ((m['blackTimeMs'] as num?)?.toInt() ?? initSec * 1000) ~/ 1000;
                        return Container(
                          margin: const EdgeInsets.only(top: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF242C35),
                            borderRadius: BorderRadius.circular(AscendraRadii.md),
                            border: Border.all(color: const Color(0xFF70B58B).withValues(alpha: 0.65)),
                          ),
                          child: Row(
                            children: [
                              CountryFlagWidget(countryCode: oppCode, width: 20, height: 14),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Ongoing $tcLabel vs $oppName',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                                    ),
                                    Text(
                                      '${wSec ~/ 60}:${(wSec % 60).toString().padLeft(2, '0')} / ${bSec ~/ 60}:${(bSec % 60).toString().padLeft(2, '0')} • ${realtime!.connected ? "Connected" : "Reconnecting"}',
                                      style: const TextStyle(fontSize: 11, color: Color(0xFFA8B3C0)),
                                    ),
                                  ],
                                ),
                              ),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  minimumSize: const Size(0, 34),
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                ),
                                onPressed: realtime!.openRecoverableMatch,
                                child: const Text('Enter Game', style: TextStyle(fontSize: 12)),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  SizedBox(height: compact ? 10 : 14),

                  // Single illustrated Hero Next King banner
                  _HeroSceneryCard(
                    height: heroH,
                    chapterIndex: chapter,
                    highContrast: app.highContrast,
                    eyebrow: currentIdx >= bots.length ? 'ALL 27 CLEARED' : 'NEXT CHALLENGE · L${app.playerLevel}',
                    title: nextBot.kingName,
                    subtitle: '${nextBot.targetElo} Elo · ${pack?.kingdom ?? nextBot.armyName}',
                    trailingMedallions: [
                      KingMedallionAvatar(
                        resolver: boot.resolver,
                        armyId: nextBot.armyId,
                        size: (heroH * 0.56).clamp(70.0, 108.0),
                        state: MedallionState.current,
                        showStatusBadge: false,
                        ringOverride: Colors.transparent,
                      ),
                    ],
                    onTap: () => showKingDetailSheet(context, ref, bot: nextBot),
                  ),

                  const SizedBox(height: 8),
                  // Compact identity/XP/Relic strip without boxed card clutter
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        RelicBadgeWidget(tier: relic, size: 16),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Level ${app.playerLevel} · ${app.totalXp}/${app.xpForNextLevel} XP · ${app.backendOnline ? "Online ready" : "Offline"}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Compact 2x2 quick action buttons (zero-scroll, real working routes!)
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42), padding: const EdgeInsets.symmetric(horizontal: 8)),
                          icon: const Icon(Icons.smart_toy_outlined, size: 17),
                          label: const Text('Play Bots', style: TextStyle(fontSize: 12.5)),
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const BotPickerScreen(practiceMode: true)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42), padding: const EdgeInsets.symmetric(horizontal: 8)),
                          icon: const Icon(Icons.group_outlined, size: 17),
                          label: const Text('Play a Friend', style: TextStyle(fontSize: 12.5)),
                          onPressed: onOpenSocial,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42), padding: const EdgeInsets.symmetric(horizontal: 8)),
                          icon: const Icon(Icons.meeting_room_outlined, size: 17),
                          label: const Text('Private Room', style: TextStyle(fontSize: 12.5)),
                          onPressed: () {
                            final tcs = boot.config.timeControls;
                            final preset = tcs.where((t) => t.label == app.lastOnlineTimeControlLabel).firstOrNull ??
                                tcs.where((t) => t.label == '5+0').firstOrNull ??
                                tcs.first;
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => PrivateRoomScreen(initialTimeControl: preset)),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42), padding: const EdgeInsets.symmetric(horizontal: 8)),
                          icon: const Icon(Icons.smartphone_rounded, size: 17),
                          label: const Text('Pass & Play', style: TextStyle(fontSize: 12.5)),
                          onPressed: () => showPassAndPlaySetupSheet(context, ref),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // Compact full-width rows with clean separators
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _HubRow(
                          icon: Icons.map_outlined,
                          label: 'Kingdom journey',
                          trailingText: '$cleared / 27',
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const KingdomsScreen(initialView: 1)),
                          ),
                        ),
                        const Divider(height: 1),
                        _HubRow(
                          icon: Icons.shield_outlined,
                          label: 'Kingdoms collection',
                          trailingText: '$ownedCount / 27',
                          onTap: onOpenKingdoms,
                        ),
                        const Divider(height: 1),
                        _HubRow(
                          icon: Icons.history_rounded,
                          label: 'Recent games & review',
                          trailingText: app.matchHistory.isEmpty ? null : '${app.matchHistory.length}',
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const GameHistoryScreen()),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
              ),
            );

            // Allow scrolling ONLY on extreme heights or large text scales so zero content clips.
            final textScale = MediaQuery.textScalerOf(context).scale(1.0);
            if (constraints.maxHeight < 500 || textScale >= 1.45) {
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(child: body),
                ),
              );
            }
            return body;
          },
        ),
      ),
    );
  }
}

/// Zero-scroll Play Hub matching `Ascendra-Preview.html` — uses `SafeArea` + `LayoutBuilder`
/// on the exact remaining body height after the AppBar and bottom NavigationBar.
class PlayModeScreen extends ConsumerWidget {
  const PlayModeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final bots = boot.config.bots;
    final mochi = bots.first;
    final ignis = bots.length > 9 ? bots[9] : bots.last;

    return Scaffold(
      appBar: AppBar(
        title: Text('Play', style: AscendraTheme.serifStyle(context, fontSize: 28)),
        actions: [
          IconButton(
            tooltip: 'Preferences & Settings',
            icon: const Icon(Icons.tune_rounded, size: 22),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const _QuickSettingsJump(),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final h = constraints.maxHeight;
            final textScale = MediaQuery.textScalerOf(context).scale(1.0);

            // Minimum intrinsic height needed for 1 CTA + 1 hero + 5 rows (>= 48 dp tap targets!)
            final rowMinH = (48.0 * textScale).clamp(48.0, 74.0);
            final ctaH = (h * 0.088).clamp(48.0, 68.0);
            final gapH = h < 440 ? 4.0 : (h < 540 ? 8.0 : 14.0);
            final listGapTop = h < 440 ? 2.0 : 6.0;
            final listGapBottom = h < 440 ? 2.0 : 6.0;
            final dividerOverhead = 4.0;
            final remainingForHero = h - (ctaH + gapH + listGapTop + (5 * rowMinH) + dividerOverhead + listGapBottom);
            final heroH = h < 460
                ? remainingForHero.clamp(86.0, 140.0)
                : (h * 0.27).clamp(112.0, 214.0);
            final requiredMinH = ctaH + gapH + heroH + listGapTop + (5 * rowMinH) + dividerOverhead + listGapBottom;

            final needsScroll = h < requiredMinH - 0.5 || textScale > 1.25;
            final content = Padding(
              padding: const EdgeInsets.symmetric(horizontal: AscendraSpace.sideMargin),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: ctaH,
                    child: _PrimaryOnlineButton(
                      tcLabel: app.lastOnlineTimeControlLabel,
                      modeLabel: app.lastOnlineMode == 'casual' ? 'Casual' : 'Ranked',
                      onTap: () => showOnlineSetupSheet(context, ref),
                    ),
                  ),
                  SizedBox(height: gapH),
                  _HeroSceneryCard(
                    height: heroH,
                    chapterIndex: 0,
                    highContrast: app.highContrast,
                    eyebrow: 'RISE OF KINGS',
                    title: 'Play bots',
                    subtitle: 'Choose a King',
                    trailingMedallions: [
                      Positioned(
                        right: 10,
                        top: heroH * 0.09,
                        child: KingMedallionAvatar(
                          resolver: boot.resolver,
                          armyId: ignis.armyId,
                          size: (heroH * 0.36).clamp(38.0, 72.0),
                          state: MedallionState.current,
                          showStatusBadge: false,
                          ringOverride: Colors.transparent,
                        ),
                      ),
                      Positioned(
                        right: (heroH * 0.26).clamp(28.0, 56.0),
                        top: heroH * 0.26,
                        child: KingMedallionAvatar(
                          resolver: boot.resolver,
                          armyId: mochi.armyId,
                          size: (heroH * 0.56).clamp(56.0, 112.0),
                          state: MedallionState.current,
                          showStatusBadge: false,
                          ringOverride: Colors.transparent,
                        ),
                      ),
                    ],
                    usePositionedTrailing: true,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const BotPickerScreen()),
                    ),
                  ),
                  SizedBox(height: listGapTop),
                  if (!needsScroll)
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: _buildRows(context, ref, app, rowMinH),
                      ),
                    )
                  else
                    Column(
                      children: _buildRows(context, ref, app, rowMinH),
                    ),
                  SizedBox(height: listGapBottom),
                ],
              ),
            );

            if (needsScroll) {
              return SingleChildScrollView(
                child: content,
              );
            }
            return content;
          },
        ),
      ),
    );
  }

  List<Widget> _buildRows(BuildContext context, WidgetRef ref, AppState app, double minH) {
    return [
      _HubRow(
        icon: Icons.map_outlined,
        label: 'Kingdom journey',
        minHeight: minH,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const KingdomsScreen(initialView: 1)),
        ),
      ),
      const Divider(height: 1),
      _HubRow(
        icon: Icons.group_outlined,
        label: 'Play a friend',
        minHeight: minH,
        onTap: () {
          // Jump to Social tab cleanly via root ancestor if present, else push info route
          final nav = Navigator.of(context);
          final shell = context.findAncestorStateOfType<MainShellControllerMixin>();
          if (shell != null) {
            shell.selectTab(3);
          } else {
            nav.maybePop();
          }
        },
      ),
      const Divider(height: 1),
      _HubRow(
        icon: Icons.smartphone_rounded,
        label: 'Pass & Play',
        minHeight: minH,
        onTap: () => showPassAndPlaySetupSheet(context, ref),
      ),
      const Divider(height: 1),
      _HubRow(
        icon: Icons.track_changes_rounded,
        label: 'Practice',
        minHeight: minH,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const BotPickerScreen(practiceMode: true)),
        ),
      ),
      const Divider(height: 1),
      _HubRow(
        icon: Icons.meeting_room_outlined,
        label: 'Private Room',
        minHeight: minH,
        onTap: () {
          final tcs = ref.read(bootstrapProvider).config.timeControls;
          final preset = tcs.where((t) => t.label == app.lastOnlineTimeControlLabel).firstOrNull ??
              tcs.where((t) => t.label == '5+0').firstOrNull ??
              tcs.first;
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => PrivateRoomScreen(initialTimeControl: preset)),
          );
        },
      ),
    ];
  }
}

/// Mixin allowing child hub screens to switch bottom navigation tabs cleanly without tight coupling.
abstract class MainShellControllerMixin<T extends StatefulWidget> extends State<T> {
  void selectTab(int index);
}

class _QuickSettingsJump extends StatelessWidget {
  const _QuickSettingsJump();

  @override
  Widget build(BuildContext context) {
    // Re-uses the app's existing Settings route cleanly.
    return const SettingsRouteProxy();
  }
}

/// Thin proxy to avoid circular imports while keeping Settings as a single canonical widget.
class SettingsRouteProxy extends ConsumerWidget {
  const SettingsRouteProxy({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shell = context.findAncestorStateOfType<MainShellControllerMixin>();
    final app = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: Text('Preferences', style: AscendraTheme.serifStyle(context, fontSize: 24))),
      body: ListView(
        padding: const EdgeInsets.all(AscendraSpace.sideMargin),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Dark theme'),
            value: app.darkMode,
            onChanged: notifier.setDarkMode,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Sound effects'),
            value: app.audioSettings.gameplaySoundsEnabled,
            onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(gameplaySoundsEnabled: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Reduce motion'),
            value: app.reducedMotion,
            onChanged: notifier.setReducedMotion,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('High contrast'),
            value: app.highContrast,
            onChanged: notifier.setHighContrast,
          ),
          const Divider(height: 24),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.settings_outlined),
            title: const Text('All settings & server diagnostics'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              Navigator.pop(context);
              shell?.selectTab(4);
            },
          ),
        ],
      ),
    );
  }
}

class _PrimaryOnlineButton extends StatelessWidget {
  final String tcLabel;
  final String modeLabel;
  final VoidCallback onTap;

  const _PrimaryOnlineButton({
    required this.tcLabel,
    required this.modeLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.primary,
      borderRadius: BorderRadius.circular(AscendraRadii.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AscendraRadii.lg),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            child: Row(
              children: [
                Icon(Icons.public_rounded, color: scheme.onPrimary, size: 23),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Play online',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      color: scheme.onPrimary,
                    ),
                  ),
                ),
                Text(
                  tcLabel,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: scheme.onPrimary.withValues(alpha: 0.78),
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.chevron_right_rounded, color: scheme.onPrimary, size: 21),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroSceneryCard extends StatelessWidget {
  final double height;
  final int chapterIndex;
  final bool highContrast;
  final String eyebrow;
  final String title;
  final String subtitle;
  final List<Widget> trailingMedallions;
  final bool usePositionedTrailing;
  final VoidCallback onTap;

  const _HeroSceneryCard({
    required this.height,
    required this.chapterIndex,
    required this.highContrast,
    required this.eyebrow,
    required this.title,
    required this.subtitle,
    required this.trailingMedallions,
    this.usePositionedTrailing = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final effectiveH = textScale > 1.3 ? height + 24 : height;
    return ClipRRect(
      borderRadius: BorderRadius.circular(AscendraRadii.xl),
      child: Material(
        color: const Color(0xFF154650),
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: effectiveH,
            child: Stack(
              children: [
                Positioned.fill(
                  child: ChapterSceneryView(
                    chapterIndex: chapterIndex,
                    isMap: false,
                    highContrast: highContrast,
                  ),
                ),
                // Left scrim for effortless ivory/mint readability across all 3 chapter palettes
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          const Color(0xEC0B2A35),
                          const Color(0xA60F3343),
                          const Color(0x00162637),
                        ],
                        stops: const [0.0, 0.45, 0.80],
                      ),
                    ),
                  ),
                ),
                if (usePositionedTrailing) ...trailingMedallions,
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: effectiveH < 120 ? 8 : 14,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                eyebrow,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.4,
                                  color: Color(0xFFACFBEA),
                                ),
                              ),
                              SizedBox(height: effectiveH < 120 ? 2 : 4),
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AscendraTheme.serifStyle(
                                  context,
                                  fontSize: effectiveH < 120 ? 22 : (effectiveH < 150 ? 24 : 30),
                                  color: AscendraColors.ivory,
                                ),
                              ),
                              SizedBox(height: effectiveH < 120 ? 4 : 8),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: AscendraColors.ivory,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  const Icon(Icons.arrow_forward_rounded, size: 16, color: AscendraColors.ivory),
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (!usePositionedTrailing && trailingMedallions.isNotEmpty) ...[
                          const SizedBox(width: 10),
                          ...trailingMedallions,
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HubRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String? trailingText;
  final double minHeight;
  final VoidCallback onTap;

  const _HubRow({
    required this.icon,
    required this.label,
    this.trailingText,
    this.minHeight = 48,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(AscendraRadii.md),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            children: [
              Icon(icon, color: scheme.primary, size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              if (trailingText != null) ...[
                Text(
                  trailingText!,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(width: 6),
              ],
              Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}
