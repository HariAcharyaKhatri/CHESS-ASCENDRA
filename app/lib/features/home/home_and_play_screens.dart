import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/relics/relic_system.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../state/app_state.dart';
import '../campaign/campaign_screens.dart';
import '../gameplay/gameplay_screen.dart';
import '../online/online_gameplay_screen.dart';
import '../puzzles/puzzles_screen.dart';
import '../review/review_screen.dart';

class HomeScreen extends ConsumerWidget {
  final VoidCallback onOpenPlay;
  final VoidCallback onOpenArmies;
  final VoidCallback onOpenSocial;
  final VoidCallback onOpenProfile;

  const HomeScreen({
    super.key,
    required this.onOpenPlay,
    required this.onOpenArmies,
    required this.onOpenSocial,
    required this.onOpenProfile,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);

    final nextBot = boot.config.bots.firstWhere(
      (b) => (app.botProgress[b.id]?.unlocked ?? false) && !(app.botProgress[b.id]?.defeatedOnce ?? false),
      orElse: () => boot.config.bots.last,
    );
    final nextTheme = boot.config.themeFor(nextBot.armyId, highContrast: app.highContrast);
    final nextPack = boot.config.kingdomsPack?.entryForArmy(nextBot.armyId);
    final relic = RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers);
    final ownedCount = app.ownedArmies.length;

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AscendraLogoMark(size: 28),
            SizedBox(width: 9),
            Text('Chess Ascendra'),
          ],
        ),
        actions: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 12),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: AscendraColors.gold.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AscendraRadii.pill),
              border: Border.all(color: AscendraColors.goldMuted),
            ),
            child: Center(
              child: Text(
                '${app.apBalance} AP',
                style: const TextStyle(color: AscendraColors.gold, fontWeight: FontWeight.w800, fontSize: 12),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Notifications',
            onPressed: onOpenSocial,
            icon: Badge(
              isLabelVisible: app.notifications.isNotEmpty,
              label: Text('${app.notifications.length}'),
              child: const Icon(Icons.notifications_outlined, size: 22),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 20),
        children: [
          // Compact Player Identity Header with Relic + Level/XP Progress
          InkWell(
            borderRadius: BorderRadius.circular(AscendraRadii.lg),
            onTap: onOpenProfile,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).cardTheme.color,
                borderRadius: BorderRadius.circular(AscendraRadii.lg),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
              child: Row(
                children: [
                  PlayerAvatarWidget(
                    resolver: boot.resolver,
                    armyId: app.cosmetics.avatarArmyId,
                    pieceColor: app.cosmetics.avatarPieceColor,
                    pieceRole: app.cosmetics.avatarPieceRole,
                    frameColor: AscendraColors.gold,
                    size: 48,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                app.username,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                              ),
                            ),
                            const SizedBox(width: 6),
                            RelicBadgeWidget(tier: relic, size: 18),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Level ${app.playerLevel}  •  ${app.totalXp}/${app.xpForNextLevel} XP  •  Blitz ${app.ratings['blitz']?.round() ?? 1200}',
                          style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400),
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: app.levelProgress,
                            minHeight: 5,
                            backgroundColor: AscendraColors.borderDark,
                            color: AscendraColors.gold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Hero Current King Challenge Banner (procedural army-themed gradient + mini board!)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  nextTheme.primaryColor.withValues(alpha: 0.72),
                  nextTheme.secondaryColor,
                ],
              ),
              borderRadius: BorderRadius.circular(AscendraRadii.lg),
              border: Border.all(color: nextTheme.accentColor.withValues(alpha: 0.55)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    KingAvatarWidget(
                      resolver: boot.resolver,
                      armyId: nextBot.armyId,
                      fallbackColor: Side.black,
                      fallbackRole: Role.king,
                      frameColor: nextTheme.accentColor,
                      backdropColor: nextTheme.primaryColor,
                      size: 56,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'CONTINUE CAMPAIGN • ${nextBot.order}/27',
                            style: TextStyle(
                              fontSize: 10.5,
                              letterSpacing: 0.8,
                              fontWeight: FontWeight.w800,
                              color: nextTheme.accentColor,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            nextBot.kingName,
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white),
                          ),
                          Text(
                            '${nextBot.armyName} • ${nextBot.targetElo} ELO'
                            '${nextPack?.kingdom != null ? " • ${nextPack!.kingdom}" : ""}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: Color(0xFFDDE2EB)),
                          ),
                        ],
                      ),
                    ),
                    MiniBoardPreview(
                      lightSquare: nextTheme.lightSquare,
                      darkSquare: nextTheme.darkSquare,
                      borderColor: nextTheme.boardBorder,
                      size: 46,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => BotDetailScreen(bot: nextBot)),
                        ),
                        child: const Text('Challenge King'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                      ),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const CampaignScreen()),
                      ),
                      child: const Text('Map (27)'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Primary Quick Play row
          Row(
            children: [
              Expanded(
                child: _LobbyActionTile(
                  icon: Icons.public,
                  title: 'Quick Online',
                  subtitle: app.backendOnline ? 'Server live' : 'Offline mode',
                  accent: app.backendOnline ? AscendraColors.success : AscendraColors.warning,
                  onTap: onOpenPlay,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _LobbyActionTile(
                  icon: Icons.group_add_outlined,
                  title: 'Friends',
                  subtitle: 'Private rooms',
                  accent: AscendraColors.gold,
                  onTap: onOpenSocial,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _LobbyActionTile(
                  icon: Icons.extension_outlined,
                  title: 'Daily Challenge',
                  subtitle: 'Puzzle rating ${app.puzzleRating}',
                  accent: AscendraColors.info,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const PuzzlesScreen()),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _LobbyActionTile(
                  icon: Icons.people_outline,
                  title: 'Pass & Play',
                  subtitle: 'Local 2P offline',
                  accent: AscendraColors.goldSoft,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const GameplayScreen(
                        config: GameplayConfig(mode: GameModeType.passAndPlay),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Army Collection Progress Strip
          InkWell(
            borderRadius: BorderRadius.circular(AscendraRadii.lg),
            onTap: onOpenArmies,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).cardTheme.color,
                borderRadius: BorderRadius.circular(AscendraRadii.lg),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
              child: Row(
                children: [
                  const Icon(Icons.shield_outlined, color: AscendraColors.gold, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Army Collection', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                            Text('$ownedCount / 27', style: const TextStyle(fontWeight: FontWeight.w800, color: AscendraColors.gold, fontSize: 12.5)),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: ownedCount / 27.0,
                            minHeight: 5,
                            backgroundColor: AscendraColors.borderDark,
                            color: AscendraColors.gold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Recent Games section
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Recent Games', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const GameHistoryScreen()),
                ),
                child: const Text('See All'),
              ),
            ],
          ),
          if (app.matchHistory.isEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).cardTheme.color,
                borderRadius: BorderRadius.circular(AscendraRadii.lg),
                border: Border.all(color: Theme.of(context).dividerColor),
              ),
              child: Text(
                'No matches yet. Challenge Mochi or start a Pass & Play game!',
                style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400),
              ),
            )
          else
            ...app.matchHistory.take(3).map(
                  (m) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AscendraRadii.md),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => GameReviewScreen(match: m)),
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                                  Text('${m.whiteName} vs ${m.blackName}',
                                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                  Text('${m.mode} • ${m.terminationReason}',
                                      style: TextStyle(fontSize: 11, color: Colors.grey.shade400)),
                                ],
                              ),
                            ),
                            Text(m.result, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
        ],
      ),
    );
  }
}

class PlayModeScreen extends ConsumerStatefulWidget {
  const PlayModeScreen({super.key});

  @override
  ConsumerState<PlayModeScreen> createState() => _PlayModeScreenState();
}

class _PlayModeScreenState extends ConsumerState<PlayModeScreen> {
  TimeControlPreset? _selectedTc;

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final tc = _selectedTc ?? boot.config.timeControls.firstWhere((e) => e.label == '5+0');

    return Scaffold(
      appBar: AppBar(title: const Text('Play')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          _ModeCard(
            icon: Icons.workspace_premium_outlined,
            title: 'Rise of Kings (Campaign)',
            subtitle: 'Defeat 27 Kings sequentially on themed battlefields.',
            badge: 'MAIN',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CampaignScreen()),
            ),
          ),
          const SizedBox(height: 10),
          _ModeCard(
            icon: Icons.public,
            title: 'Ranked Online (Glicko-2)',
            subtitle: app.backendOnline
                ? 'Live server matchmaking • ${tc.label} (${tc.category.name})'
                : 'Backend offline — start server or update URL in Settings.',
            badge: app.backendOnline ? 'LIVE' : 'OFFLINE',
            onTap: () => _showOnlineDialog(context, tc, ranked: true),
          ),
          const SizedBox(height: 10),
          _ModeCard(
            icon: Icons.sports_esports_outlined,
            title: 'Casual Online',
            subtitle: 'Unrated human matches. Does not count toward Relics or Veteran.',
            onTap: () => _showOnlineDialog(context, tc, ranked: false),
          ),
          const SizedBox(height: 10),
          _ModeCard(
            icon: Icons.school_outlined,
            title: 'Computer Practice',
            subtitle: 'Hints, undo, restart, clocks, and FEN setup. No rewards.',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CampaignScreen()),
            ),
          ),
          const SizedBox(height: 10),
          _ModeCard(
            icon: Icons.people_outline,
            title: 'Pass & Play (Local 2P)',
            subtitle: 'Fully offline on one device. No rating, XP, AP, or Relic progress.',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => GameplayScreen(
                  config: GameplayConfig(mode: GameModeType.passAndPlay, timeControl: tc),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Text('Time Control', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [TimeControlPreset.untimed, ...boot.config.timeControls].map((preset) {
              return ChoiceChip(
                label: Text(preset.label),
                selected: tc.label == preset.label,
                onSelected: (_) => setState(() => _selectedTc = preset),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          _ModeCard(
            icon: Icons.extension_outlined,
            title: 'Puzzles & Training',
            subtitle: 'Validated tactical puzzles, checkmate patterns, and lessons.',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PuzzlesScreen()),
            ),
          ),
        ],
      ),
    );
  }

  void _showOnlineDialog(BuildContext context, TimeControlPreset tc, {required bool ranked}) {
    final app = ref.read(appStateProvider);
    if (app.backendOnline && tc.initialSeconds > 0) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => OnlineGameplayScreen(
            mode: ranked ? 'ranked' : 'casual',
            timeControl: tc,
          ),
        ),
      );
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ranked ? 'Ranked Matchmaking (${tc.label})' : 'Casual Matchmaking (${tc.label})'),
        content: Text(
          tc.initialSeconds == 0
              ? 'Select a timed control preset (Bullet, Blitz, Rapid, or Classical) for online matchmaking.'
              : 'The authoritative backend at ${app.backendUrl} is currently unreachable.\n\nFor a USB-connected phone with `adb reverse tcp:3000 tcp:3000`, set Backend URL in Settings to `http://127.0.0.1:3000`.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ElevatedButton(
            onPressed: () async {
              await ref.read(appStateProvider.notifier).pingBackend();
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Retry Server'),
          ),
        ],
      ),
    );
  }
}

class _LobbyActionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;

  const _LobbyActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AscendraRadii.lg),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: Theme.of(context).cardTheme.color,
          borderRadius: BorderRadius.circular(AscendraRadii.lg),
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(AscendraRadii.md),
              ),
              child: Icon(icon, color: accent, size: 19),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: Colors.grey.shade400)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? badge;
  final VoidCallback onTap;

  const _ModeCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AscendraRadii.lg),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Theme.of(context).cardTheme.color,
          borderRadius: BorderRadius.circular(AscendraRadii.lg),
          border: Border.all(color: Theme.of(context).dividerColor),
        ),
        child: Row(
          children: [
            Icon(icon, color: AscendraColors.gold, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5))),
                      if (badge != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AscendraColors.gold.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(badge!, style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: AscendraColors.gold)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(subtitle, style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: Colors.grey, size: 20),
          ],
        ),
      ),
    );
  }
}
