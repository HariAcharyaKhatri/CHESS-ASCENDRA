import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../state/app_state.dart';
import '../campaign/campaign_screens.dart';
import '../gameplay/gameplay_screen.dart';
import '../puzzles/puzzles_screen.dart';
import '../review/review_screen.dart';

class HomeScreen extends ConsumerWidget {
  final VoidCallback onOpenPlay;
  final VoidCallback onOpenArmies;
  const HomeScreen({super.key, required this.onOpenPlay, required this.onOpenArmies});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);

    // Find next unbeaten unlocked campaign bot
    final nextBot = boot.config.bots.firstWhere(
      (b) => (app.botProgress[b.id]?.unlocked ?? false) && !(app.botProgress[b.id]?.defeatedOnce ?? false),
      orElse: () => boot.config.bots.last,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Chess Ascendra'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AscendraColors.gold.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AscendraColors.goldMuted),
                ),
                child: Text(
                  '${app.apBalance} AP',
                  style: const TextStyle(color: AscendraColors.gold, fontWeight: FontWeight.w800, fontSize: 12.5),
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          // Tagline & Level Banner
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Defeat. Unlock. Ascend.',
                      style: TextStyle(color: AscendraColors.gold, fontWeight: FontWeight.w800, fontSize: 13)),
                  const SizedBox(height: 6),
                  Text('Welcome back, ${app.username}',
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text(
                    'Level ${app.playerLevel} (${app.totalXp} XP) • ${app.ownedArmies.length}/27 Armies • Blitz ${app.ratings['blitz']?.round() ?? 1200}',
                    style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        app.backendOnline ? Icons.verified_outlined : Icons.offline_bolt_outlined,
                        size: 14,
                        color: app.backendOnline ? AscendraColors.success : AscendraColors.warning,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          app.backendStatusLabel,
                          style: TextStyle(
                            fontSize: 11,
                            color: app.backendOnline ? AscendraColors.success : AscendraColors.warning,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Next Campaign Target Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('NEXT CAMPAIGN CHALLENGER',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AscendraColors.gold)),
                  const SizedBox(height: 4),
                  Text('${nextBot.kingName} — ${nextBot.armyName} (${nextBot.targetElo} ELO)',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(nextBot.playingStyle, style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400)),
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
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const CampaignScreen()),
                        ),
                        child: const Text('All 27'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Quick actions grid
          Row(
            children: [
              Expanded(
                child: _QuickTile(
                  icon: Icons.people_outline,
                  title: 'Pass & Play',
                  subtitle: 'Offline 2P',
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
              const SizedBox(width: 10),
              Expanded(
                child: _QuickTile(
                  icon: Icons.extension_outlined,
                  title: 'Puzzles',
                  subtitle: 'Rating ${app.puzzleRating}',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const PuzzlesScreen()),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _QuickTile(
                  icon: Icons.shield_outlined,
                  title: 'Armies',
                  subtitle: '${app.ownedArmies.length} / 27 owned',
                  onTap: onOpenArmies,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _QuickTile(
                  icon: Icons.history,
                  title: 'History',
                  subtitle: '${app.matchHistory.length} games',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const GameHistoryScreen()),
                  ),
                ),
              ),
            ],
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
            subtitle: 'Defeat 27 Kings sequentially from Mochi (100) to Aetherion (3200).',
            badge: 'MAIN MODE',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CampaignScreen()),
            ),
          ),
          const SizedBox(height: 10),
          _ModeCard(
            icon: Icons.school_outlined,
            title: 'Computer Practice',
            subtitle: 'Adjustable clocks, hints, undo, restart, and FEN setup. No rewards.',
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
                ? 'Ready for ${tc.label} (${tc.category.name}) matchmaking.'
                : 'Backend offline — start server to enter real-time ranked matchmaking.',
            badge: app.backendOnline ? 'ONLINE' : 'SERVER OFFLINE',
            onTap: () => _showOnlineDialog(context, tc, ranked: true),
          ),
          const SizedBox(height: 10),
          _ModeCard(
            icon: Icons.sports_esports_outlined,
            title: 'Casual Online',
            subtitle: 'Unrated games with real players. Does not count toward Veteran unlock.',
            onTap: () => _showOnlineDialog(context, tc, ranked: false),
          ),
          const SizedBox(height: 10),
          _ModeCard(
            icon: Icons.people_outline,
            title: 'Pass & Play (Local 2P)',
            subtitle: 'Fully offline on one device. No ratings, XP, AP, or Veteran progress.',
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
          const Text('Time Control Preset', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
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
            subtitle: 'Validated daily puzzles, checkmate patterns, and beginner lessons.',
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
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ranked ? 'Ranked Matchmaking (${tc.label})' : 'Casual Matchmaking (${tc.label})'),
        content: Text(
          app.backendOnline
              ? 'Server is reachable at ${app.backendUrl}. Sign in with an account in Profile to join the live Socket.IO queue (active ranked games strictly disable hints & evaluation).'
              : 'The authoritative backend at ${app.backendUrl} is currently unreachable.\n\nStart the backend with `npm run dev` in `backend/` (or update Backend URL in Settings), then retry.',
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

class _QuickTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  const _QuickTile({required this.icon, required this.title, required this.subtitle, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: AscendraColors.gold),
              const SizedBox(height: 8),
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              Text(subtitle, style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400)),
            ],
          ),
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
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(icon, color: AscendraColors.gold, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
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
                    const SizedBox(height: 4),
                    Text(subtitle, style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Colors.grey),
            ],
          ),
        ),
      ),
    );
  }
}
