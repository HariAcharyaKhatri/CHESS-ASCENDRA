import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../state/app_state.dart';
import '../review/review_screen.dart';
import '../social/social_screens.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  const CircleAvatar(
                    radius: 28,
                    backgroundColor: AscendraColors.cardElevatedDark,
                    child: Icon(Icons.person_outline, color: AscendraColors.gold, size: 30),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(app.username, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                        Text('${app.playerCode} • ${app.isGuest ? "Guest" : "Account"}',
                            style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
                        const SizedBox(height: 4),
                        Text(
                          'Level ${app.playerLevel} (${app.totalXp} XP) • ${app.apBalance} AP',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AscendraColors.gold),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (app.titles.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              children: app.titles
                  .map((t) => Chip(label: Text(t), backgroundColor: AscendraColors.gold.withValues(alpha: 0.16)))
                  .toList(),
            ),
            const SizedBox(height: 10),
          ],
          const Text('Competitive Ratings (Glicko-2)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 8),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 2.3,
            children: [
              _StatBox('Bullet', '${app.ratings['bullet']?.round() ?? 1200}'),
              _StatBox('Blitz', '${app.ratings['blitz']?.round() ?? 1200}'),
              _StatBox('Rapid', '${app.ratings['rapid']?.round() ?? 1200}'),
              _StatBox('Classical', '${app.ratings['classical']?.round() ?? 1200}'),
              _StatBox('Puzzle Rating', '${app.puzzleRating}'),
              _StatBox('Highest Bot Defeated', '${app.highestDefeatedBotElo} ELO'),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Progression Counters', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 6),
                  Text('Total Recorded Games: ${app.matchHistory.length}'),
                  Text('Verified Ranked Games: ${app.counters.verifiedRankedGames}'),
                  Text('Verified Ranked Wins: ${app.counters.verifiedRankedWins}'),
                  Text('Draws / Losses: ${app.counters.draws} / ${app.counters.losses}'),
                  Text(
                    'Informational Win Rate: ${app.counters.informationalWinRatePercent.toStringAsFixed(1)}% (never used to lock armies)',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                  ),
                  Text('Armies Owned: ${app.ownedArmies.length} / 27'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: const Icon(Icons.login, color: AscendraColors.gold),
              title: Text(app.isGuest ? 'Sign In / Register Online Account' : 'Manage Account'),
              subtitle: const Text('Connect to authoritative backend for ranked play & sync'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AuthScreen()),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.history, color: AscendraColors.gold),
              title: const Text('Match History & Review'),
              subtitle: Text('${app.matchHistory.length} recorded matches'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const GameHistoryScreen()),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.gavel_outlined, color: AscendraColors.warning),
              title: const Text('Fair Play Report & Appeal'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const FairPlayScreen()),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late TextEditingController _urlCtrl;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: ref.read(appStateProvider).backendUrl);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          SwitchListTile(
            title: const Text('Dark Theme (Charcoal & Gold)'),
            value: app.darkMode,
            onChanged: (v) => notifier.setDarkMode(v),
          ),
          SwitchListTile(
            title: const Text('Auto-Rotate Board in Pass & Play'),
            value: app.autoRotatePassAndPlay,
            onChanged: (v) => notifier.setAutoRotatePassAndPlay(v),
          ),
          SwitchListTile(
            title: const Text('Sound Effects'),
            value: app.soundEnabled,
            onChanged: (v) => notifier.setSoundEnabled(v),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Local AI Search Depth Cap: ${app.aiDepthCap}',
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                Slider(
                  min: 1,
                  max: 3,
                  divisions: 2,
                  value: app.aiDepthCap.toDouble(),
                  label: '${app.aiDepthCap}',
                  onChanged: (v) => notifier.setAiDepthCap(v.round()),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _urlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Backend Server URL',
                    hintText: 'http://10.0.2.2:3000',
                  ),
                ),
                const SizedBox(height: 8),
                ElevatedButton(
                  onPressed: () async {
                    await notifier.setBackendUrl(_urlCtrl.text);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(ref.read(appStateProvider).backendStatusLabel)),
                      );
                    }
                  },
                  child: const Text('Save & Test Backend Connection'),
                ),
                const SizedBox(height: 16),
                const Text('Online Piece Visual Mode', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'classic', label: Text('Classic')),
                    ButtonSegment(value: 'fantasy', label: Text('Fantasy')),
                  ],
                  selected: {app.onlineVisualMode},
                  onSelectionChanged: (s) => notifier.setOnlineVisualMode(s.first),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  bool _isRegister = false;
  final _userCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  String? _error;
  bool _loading = false;

  @override
  void dispose() {
    _userCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notifier = ref.read(appStateProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: Text(_isRegister ? 'Create Account' : 'Sign In')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Chess Ascendra', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          const Text('Defeat. Unlock. Ascend.', style: TextStyle(color: AscendraColors.gold)),
          const SizedBox(height: 20),
          if (_isRegister) ...[
            TextField(
              controller: _userCtrl,
              decoration: const InputDecoration(labelText: 'Username (3-24 chars)'),
            ),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _emailCtrl,
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _passCtrl,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Password (min 8 chars)'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: AscendraColors.danger, fontSize: 12.5)),
          ],
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: _loading
                ? null
                : () async {
                    setState(() {
                      _loading = true;
                      _error = null;
                    });
                    final err = _isRegister
                        ? await notifier.registerWithBackend(
                            _userCtrl.text, _emailCtrl.text, _passCtrl.text)
                        : await notifier.loginWithBackend(_emailCtrl.text, _passCtrl.text);
                    if (!mounted) return;
                    setState(() {
                      _loading = false;
                      _error = err;
                    });
                    if (err == null && context.mounted) {
                      Navigator.pop(context);
                    }
                  },
            child: Text(_loading ? 'Connecting...' : (_isRegister ? 'Register' : 'Sign In')),
          ),
          TextButton(
            onPressed: () => setState(() => _isRegister = !_isRegister),
            child: Text(_isRegister ? 'Already have an account? Sign In' : 'New player? Create Account'),
          ),
          const Divider(height: 28),
          OutlinedButton(
            onPressed: () {
              notifier.continueAsLocalGuest();
              Navigator.pop(context);
            },
            child: const Text('Continue Offline as Guest'),
          ),
        ],
      ),
    );
  }
}

class _StatBox extends StatelessWidget {
  final String label;
  final String value;
  const _StatBox(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 11, color: Colors.grey.shade400)),
            const SizedBox(height: 2),
            Text(value, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AscendraColors.gold)),
          ],
        ),
      ),
    );
  }
}
