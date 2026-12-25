import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/updates/app_update_service.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../state/app_state.dart';
import '../legal/legal_documents_screen.dart';
import '../profile/ai_profile_screen.dart';
import '../profile/human_profile_screen.dart';
import '../profile/profile_and_settings_screens.dart';
import '../profile/ratings_stats_screen.dart';
import '../profile/settings_theme_picker.dart';
import '../review/review_screen.dart';
import '../settings/settings_screens.dart';
import '../updates/update_dialog.dart';

/// More screen — single clean secondary hub matching the mobile reference structure.
/// Zero unsupported items (no Premium, Watch, ChessTV, News, Forums, Clubs, Lessons, Puzzles, Coach).
class MoreScreen extends ConsumerWidget {
  final VoidCallback onOpenProfile;
  final VoidCallback onOpenSocial;

  const MoreScreen({
    super.key,
    required this.onOpenProfile,
    required this.onOpenSocial,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('More')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
        children: [
          _sectionHeader(context, 'ACCOUNT'),
          _group(context, [
            _row(context, Icons.person_outline, 'Profile', onTap: onOpenProfile),
            _row(
              context,
              Icons.bar_chart_rounded,
              'Statistics',
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const RatingsStatsScreen())),
            ),
            _row(
              context,
              Icons.palette_outlined,
              'Theme',
              trailing: app.appThemeId.displayName,
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ThemePickerScreen())),
            ),
            _row(
              context,
              Icons.workspace_premium_outlined,
              'Awards / Relics',
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const RelicShowcaseScreen())),
            ),
            _row(
              context,
              Icons.settings_outlined,
              'Settings',
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsHomeScreen())),
            ),
          ]),
          _sectionHeader(context, 'CHESS'),
          _group(context, [
            _row(
              context,
              Icons.history_rounded,
              'Game History',
              trailing: app.matchHistory.isEmpty ? null : '${app.matchHistory.length}',
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GameHistoryScreen())),
            ),
            _row(
              context,
              Icons.analytics_outlined,
              'Game Review',
              onTap: () {
                if (app.matchHistory.isEmpty) {
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const GameHistoryScreen()));
                } else {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => GameReviewScreen(match: app.matchHistory.first)),
                  );
                }
              },
            ),
          ]),
          _sectionHeader(context, 'COMMUNITY'),
          _group(context, [
            _row(
              context,
              Icons.leaderboard_outlined,
              'Leaderboard',
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LeaderboardScreen())),
            ),
            _row(context, Icons.groups_outlined, 'Friends', onTap: onOpenSocial),
          ]),
          _sectionHeader(context, 'SUPPORT'),
          _group(context, [
            _row(
              context,
              Icons.help_outline_rounded,
              'Help & Support',
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HelpSupportScreen())),
            ),
            _row(
              context,
              Icons.policy_outlined,
              'Legal & Privacy',
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const LegalDocumentsScreen())),
            ),
            _row(
              context,
              Icons.system_update_rounded,
              'Check for Updates',
              onTap: () async {
                final updater = AppUpdateService();
                final res = await updater.checkForUpdates();
                if (!context.mounted) return;
                if (res == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Could not reach update server right now.')),
                  );
                } else if (!res.hasUpdate) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('You are up to date (v${res.installed.versionName}).')),
                  );
                } else {
                  await showUpdateDialog(context, update: res, service: updater);
                }
              },
            ),
            _row(
              context,
              Icons.info_outline_rounded,
              'About Ascendra',
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AboutAscendraScreen())),
            ),
          ]),
          const SizedBox(height: 14),
          Center(
            child: Text(
              'Defeat. Unlock. Ascend.',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, letterSpacing: 0.4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.0,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _group(BuildContext context, List<Widget> rows) {
    return Card(
      child: Column(
        children: [
          for (int i = 0; i < rows.length; i++) ...[
            rows[i],
            if (i < rows.length - 1) const Divider(height: 1, indent: 48),
          ],
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    IconData icon,
    String title, {
    String? trailing,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      minVerticalPadding: 12,
      leading: Icon(icon, size: 22, color: scheme.primary),
      title: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (trailing != null) ...[
            Text(trailing, style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant)),
            const SizedBox(width: 4),
          ],
          Icon(Icons.chevron_right_rounded, size: 20, color: scheme.onSurfaceVariant),
        ],
      ),
      onTap: onTap,
    );
  }
}

/// Authoritative Leaderboard screen (accessible via More → Leaderboard).
class LeaderboardScreen extends ConsumerStatefulWidget {
  const LeaderboardScreen({super.key});

  @override
  ConsumerState<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends ConsumerState<LeaderboardScreen> {
  String _category = 'humans'; // 'humans' | 'ai_competitive' | 'ai'
  String _timeCat = 'blitz'; // 'bullet' | 'blitz' | 'rapid' | 'classical'
  List<Map<String, dynamic>> _entries = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ref
          .read(appStateProvider.notifier)
          .apiClient
          .getJson('/leaderboards/$_timeCat?category=$_category');
      if (!mounted) return;
      setState(() {
        _entries = (res['entries'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load rankings right now. Check connection and retry.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Leaderboard'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _load),
        ],
      ),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: Row(
              children: [
                for (final item in const [
                  ('humans', 'Human Competitive'),
                  ('ai_competitive', 'AI Competitive'),
                  ('ai', 'AI Opponents (Fixed)'),
                ]) ...[
                  ChoiceChip(
                    label: Text(item.$2),
                    selected: _category == item.$1,
                    onSelected: (_) {
                      setState(() => _category = item.$1);
                      _load();
                    },
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 2, 14, 10),
            child: Row(
              children: [
                for (final tc in const ['bullet', 'blitz', 'rapid', 'classical']) ...[
                  ChoiceChip(
                    label: Text(tc[0].toUpperCase() + tc.substring(1)),
                    selected: _timeCat == tc,
                    onSelected: (_) {
                      setState(() => _timeCat = tc);
                      _load();
                    },
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text(_error!, style: TextStyle(color: scheme.onSurfaceVariant)))
                    : _entries.isEmpty
                        ? Center(child: Text('No entries yet.', style: TextStyle(color: scheme.onSurfaceVariant)))
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
                            itemCount: _entries.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 6),
                            itemBuilder: (_, idx) {
                              final e = _entries[idx];
                              final rank = e['rank'] ?? (idx + 1);
                              final isAi = e['isAi'] == true || _category == 'ai';
                              final name = e['displayName']?.toString() ?? e['username']?.toString() ?? 'Player';
                              final rating = (e['rating'] as num?)?.round() ?? 1200;
                              final cc = e['countryCode']?.toString() ?? 'UN';
                              final fixed = e['fixedRating'] == true || _category == 'ai';
                              return Card(
                                child: ListTile(
                                  leading: SizedBox(
                                    width: 34,
                                    child: Text(
                                      '#$rank',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: idx < 3 ? AscendraColors.gold : scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  title: Row(
                                    children: [
                                      CountryFlagWidget(countryCode: cc, width: 18, height: 13),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                                      ),
                                      if (fixed)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: AscendraColors.gold.withValues(alpha: 0.16),
                                            borderRadius: BorderRadius.circular(5),
                                          ),
                                          child: const Text('AI · Fixed', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: AscendraColors.gold)),
                                        ),
                                    ],
                                  ),
                                  trailing: Text('$rating', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: scheme.primary)),
                                  onTap: () {
                                    final id = e['id']?.toString() ?? e['userId']?.toString() ?? e['aiId']?.toString() ?? '';
                                    if (id.isEmpty) return;
                                    if (isAi) {
                                      Navigator.push(context, MaterialPageRoute(builder: (_) => AiProfileScreen(aiId: id, fallbackName: name)));
                                    } else {
                                      Navigator.push(context, MaterialPageRoute(builder: (_) => HumanProfileScreen(userId: id, fallbackUsername: name)));
                                    }
                                  },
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

class HelpSupportScreen extends StatelessWidget {
  const HelpSupportScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Help & Support')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: const [
          Card(
            child: ListTile(
              leading: Icon(Icons.sports_esports_outlined, color: AscendraColors.mint),
              title: Text('Human-First Matchmaking'),
              subtitle: Text('Online matchmaking searches for real players first. If no opponent joins inside the search window, an AI opponent can be offered automatically.'),
            ),
          ),
          SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: Icon(Icons.mic_off_outlined, color: AscendraColors.mint),
              title: Text('Voice Chess Safety'),
              subtitle: Text('The microphone stays OFF by default. Voice Chess is available only in untimed games or games with base time greater than 10 minutes.'),
            ),
          ),
          SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: Icon(Icons.verified_outlined, color: AscendraColors.gold),
              title: Text('Campaign & Cosmetics'),
              subtitle: Text('All 27 Kingdoms use standard rules and unlockable armies. Standard classic pieces remain available across every mode.'),
            ),
          ),
          SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: Icon(Icons.mail_outline_rounded),
              title: Text('Official Support Contact'),
              subtitle: Text('Owner support email is pending confirmation in the draft Terms of Service.'),
            ),
          ),
        ],
      ),
    );
  }
}

class AboutAscendraScreen extends StatelessWidget {
  const AboutAscendraScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('About Ascendra')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: Column(
              children: [
                const SizedBox(height: 12),
                const AscendraLogoMark(size: 64),
                const SizedBox(height: 10),
                Text('Chess Ascendra', style: AscendraTheme.serifStyle(context, fontSize: 24)),
                const SizedBox(height: 4),
                Text('Defeat. Unlock. Ascend.', style: TextStyle(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Card(
            child: Column(
              children: const [
                ListTile(title: Text('Kingdoms Campaign'), trailing: Text('27 Kings & Armies')),
                Divider(height: 1),
                ListTile(title: Text('Game Review'), trailing: Text('Free · Ad-Free')),
                Divider(height: 1),
                ListTile(title: Text('Package ID'), trailing: Text('com.haryx.chessascendra', style: TextStyle(fontSize: 12))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
