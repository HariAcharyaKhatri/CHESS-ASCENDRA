import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../state/app_state.dart';
import '../online/online_gameplay_screen.dart';

class SocialScreen extends ConsumerStatefulWidget {
  const SocialScreen({super.key});

  @override
  ConsumerState<SocialScreen> createState() => _SocialScreenState();
}

class _SocialScreenState extends ConsumerState<SocialScreen> {
  final _roomCodeCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  String? _statusNote;
  List<Map<String, dynamic>> _leaderboard = [];
  List<Map<String, dynamic>> _searchResults = [];
  String _selectedCat = 'blitz';

  @override
  void dispose() {
    _roomCodeCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadLeaderboard() async {
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.getJson('/leaderboards/$_selectedCat');
      setState(() {
        _leaderboard = (res['entries'] as List<dynamic>).cast<Map<String, dynamic>>();
        _statusNote = null;
      });
    } catch (_) {
      setState(() => _statusNote = 'Backend unreachable — start the Node.js server to load live leaderboards.');
    }
  }

  Future<void> _searchUsers() async {
    final q = _searchCtrl.text.trim();
    if (q.length < 2) return;
    try {
      final res = await ref
          .read(appStateProvider.notifier)
          .apiClient
          .getJson('/users/search?q=${Uri.encodeComponent(q)}');
      setState(() {
        _searchResults = (res['users'] as List<dynamic>).cast<Map<String, dynamic>>();
        _statusNote = _searchResults.isEmpty ? 'No matching players found.' : null;
      });
    } catch (e) {
      setState(() => _statusNote = 'Search requires online sign-in: $e');
    }
  }

  Future<void> _createPrivateRoom() async {
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.postJson('/rooms', {
        'timeControlLabel': '5+0',
        'initialSeconds': 300,
        'incrementSeconds': 0,
      });
      setState(() => _statusNote = 'Created casual Private Room Code: ${res['roomCode']}');
    } catch (e) {
      setState(() => _statusNote = 'Sign in and connect to backend first: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);

    final dailyChallenges = [
      ('Daily Check', 'Win 1 campaign or ranked game today', '0/1', '+50 XP • +20 AP'),
      ('Tactical Warmup', 'Solve 3 validated chess puzzles', '${app.solvedPuzzleIds.length.clamp(0, 3)}/3', '+40 XP • +15 AP'),
      ('Weekly Climb', 'Complete 5 ranked online games', '${app.counters.verifiedRankedGames.clamp(0, 5)}/5', '+120 XP • +50 AP'),
      ('Monthly Veteran', 'Record 25 verified ranked games', '${app.counters.verifiedRankedGames.clamp(0, 25)}/25', '+300 XP • +150 AP'),
    ];

    final achievements = [
      ('First Step', 'Defeat Mochi (100 ELO)', app.botProgress['bot_mochi_100']?.defeatedOnce ?? false),
      ('Offline Master', 'Defeat Ignis (1500 ELO)', app.botProgress['bot_ignis_1500']?.defeatedOnce ?? false),
      ('Army Collector', 'Unlock 5 Fantasy Armies', app.ownedArmies.length >= 5),
      ('Godslayer', 'Conquer Aetherion 3x', app.titles.contains('Godslayer')),
      ('Eternal Veteran', '10,000 ranked games & 4,000 wins', app.titles.contains('Eternal Veteran')),
    ];

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Social'),
          bottom: const TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: 'Friends & Rooms'),
              Tab(text: 'Leaderboards'),
              Tab(text: 'Challenges'),
              Tab(text: 'Alerts'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // Friends & Private Rooms
            ListView(
              padding: const EdgeInsets.all(14),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Icon(
                          app.backendOnline ? Icons.cloud_done : Icons.cloud_off,
                          color: app.backendOnline ? AscendraColors.success : AscendraColors.warning,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Your ID: ${app.playerCode}\n${app.backendOnline ? "Online connected" : "Offline right now"}',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                        TextButton(
                          onPressed: () => ref.read(appStateProvider.notifier).pingBackend(),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Play with Friends (Private Room)',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        const SizedBox(height: 4),
                        Text(
                          'Private rooms are casual by default and cannot be used to farm ranked wins or AP.',
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            icon: const Icon(Icons.meeting_room_outlined),
                            label: const Text('Create Private Room (5+0)'),
                            onPressed: _createPrivateRoom,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _roomCodeCtrl,
                                decoration: const InputDecoration(hintText: 'Enter Room Code', isDense: true),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: () async {
                                final code = _roomCodeCtrl.text.trim();
                                if (code.isEmpty) return;
                                try {
                                  final res = await ref
                                      .read(appStateProvider.notifier)
                                      .apiClient
                                      .postJson('/rooms/$code/join', {});
                                  final match = res['match'] as Map<String, dynamic>;
                                  if (context.mounted) {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => OnlineGameplayScreen(
                                          mode: 'casual',
                                          timeControl: const TimeControlPreset(
                                            label: '5+0',
                                            category: TimeCategory.blitz,
                                            initialSeconds: 300,
                                            incrementSeconds: 0,
                                          ),
                                          existingMatchId: match['id']?.toString(),
                                          assignedColor: 'black',
                                          initialFen: match['currentFen']?.toString(),
                                        ),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  setState(() => _statusNote = 'Unable to join room: $e');
                                }
                              },
                              child: const Text('Join'),
                            ),
                          ],
                        ),
                        if (_statusNote != null) ...[
                          const SizedBox(height: 8),
                          Text(_statusNote!, style: const TextStyle(color: AscendraColors.gold, fontSize: 12)),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Find Friends', style: TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _searchCtrl,
                                decoration: const InputDecoration(
                                  prefixIcon: Icon(Icons.search),
                                  hintText: 'Username or ASC-XXXXXX ID',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: _searchUsers,
                              child: const Text('Search'),
                            ),
                          ],
                        ),
                        if (_searchResults.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          ..._searchResults.map(
                            (u) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(u['username'].toString()),
                              subtitle: Text(u['playerCode'].toString()),
                              trailing: TextButton(
                                onPressed: () async {
                                  try {
                                    await ref
                                        .read(appStateProvider.notifier)
                                        .apiClient
                                        .postJson('/friends/requests', {'receiverId': u['id']});
                                    setState(() => _statusNote = 'Friend request sent to ${u['username']}!');
                                  } catch (e) {
                                    setState(() => _statusNote = 'Friend request failed: $e');
                                  }
                                },
                                child: const Text('Add'),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        Text(
                          'Requires backend connection & authenticated account to search online users.',
                          style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.gavel_outlined, color: AscendraColors.warning),
                    title: const Text('Fair Play Report & Appeal'),
                    subtitle: const Text('Report suspected engine abuse or appeal a sanction'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const FairPlayScreen()),
                    ),
                  ),
                ),
              ],
            ),
            // Leaderboards
            ListView(
              padding: const EdgeInsets.all(14),
              children: [
                Wrap(
                  spacing: 8,
                  children: ['bullet', 'blitz', 'rapid', 'classical'].map((c) {
                    return ChoiceChip(
                      label: Text(c[0].toUpperCase() + c.substring(1)),
                      selected: _selectedCat == c,
                      onSelected: (_) {
                        setState(() => _selectedCat = c);
                        _loadLeaderboard();
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 10),
                ElevatedButton(onPressed: _loadLeaderboard, child: const Text('Refresh Live Leaderboard')),
                const SizedBox(height: 10),
                if (_statusNote != null)
                  Text(_statusNote!, style: const TextStyle(color: AscendraColors.warning, fontSize: 12.5)),
                if (_leaderboard.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(18),
                    child: Center(
                      child: Text('No ranked leaderboard entries loaded yet (banned accounts are excluded server-side).'),
                    ),
                  )
                else
                  ..._leaderboard.asMap().entries.map(
                        (e) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: Text('#${e.key + 1}', style: const TextStyle(fontWeight: FontWeight.w800)),
                            title: Text(e.value['username'].toString()),
                            subtitle: Text('${e.value['playerCode']} • ${e.value['gamesPlayed']} games'),
                            trailing: Text('${e.value['rating']}', style: const TextStyle(color: AscendraColors.gold, fontWeight: FontWeight.w800)),
                          ),
                        ),
                      ),
              ],
            ),
            // Challenges & Achievements
            ListView(
              padding: const EdgeInsets.all(14),
              children: [
                const Text('Challenges (Verified Gameplay Only)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 8),
                ...dailyChallenges.map((c) => Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: const Icon(Icons.flag_circle_outlined, color: AscendraColors.gold),
                        title: Text(c.$1, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text('${c.$2} • ${c.$4}', style: const TextStyle(fontSize: 12)),
                        trailing: Text(c.$3, style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    )),
                const SizedBox(height: 14),
                const Text('Achievements', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 8),
                ...achievements.map((a) => Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Icon(
                          a.$3 ? Icons.emoji_events : Icons.emoji_events_outlined,
                          color: a.$3 ? AscendraColors.gold : Colors.grey,
                        ),
                        title: Text(a.$1, style: const TextStyle(fontWeight: FontWeight.w700)),
                        subtitle: Text(a.$2, style: const TextStyle(fontSize: 12)),
                      ),
                    )),
                const SizedBox(height: 8),
                Text('Official registry version: ${boot.config.registryVersion}',
                    style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
              ],
            ),
            // Notifications
            ListView.separated(
              padding: const EdgeInsets.all(14),
              itemCount: app.notifications.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, i) => Card(
                child: ListTile(
                  leading: const Icon(Icons.notifications_outlined, color: AscendraColors.gold),
                  title: Text(app.notifications[i], style: const TextStyle(fontSize: 13)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class FairPlayScreen extends ConsumerStatefulWidget {
  const FairPlayScreen({super.key});

  @override
  ConsumerState<FairPlayScreen> createState() => _FairPlayScreenState();
}

class _FairPlayScreenState extends ConsumerState<FairPlayScreen> {
  final _userIdCtrl = TextEditingController();
  final _detailsCtrl = TextEditingController();
  final _sanctionIdCtrl = TextEditingController();
  final _appealCtrl = TextEditingController();
  String _category = 'engine_assistance';
  String? _message;

  @override
  void dispose() {
    _userIdCtrl.dispose();
    _detailsCtrl.dispose();
    _sanctionIdCtrl.dispose();
    _appealCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Fair Play & Appeals')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Chess Ascendra uses multi-signal statistical Fair Play screening. No account is banned solely from one strong game or high accuracy. Confirmed engine cheating results in a permanent ban, revocation of fraudulent XP/AP/armies, rating rollbacks, and opponent compensation.',
                style: TextStyle(fontSize: 12.5),
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Text('Submit Fair Play Report', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 8),
          TextField(
            controller: _userIdCtrl,
            decoration: const InputDecoration(labelText: 'Reported User UUID'),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _category,
            decoration: const InputDecoration(labelText: 'Category'),
            items: const [
              DropdownMenuItem(value: 'engine_assistance', child: Text('Engine Assistance')),
              DropdownMenuItem(value: 'collusion', child: Text('Collusion / Match Fixing')),
              DropdownMenuItem(value: 'sandbagging', child: Text('Sandbagging')),
              DropdownMenuItem(value: 'abuse', child: Text('Abuse')),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _category = v);
            },
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _detailsCtrl,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Evidence / Details'),
          ),
          const SizedBox(height: 10),
          ElevatedButton(
            onPressed: () async {
              try {
                await ref.read(appStateProvider.notifier).apiClient.postJson('/fair-play/reports', {
                  'reportedUserId': _userIdCtrl.text.trim(),
                  'category': _category,
                  'details': _detailsCtrl.text.trim(),
                });
                setState(() => _message = 'Fair Play report submitted to server.');
              } catch (e) {
                setState(() => _message = 'Failed to submit report (ensure signed in & backend online): $e');
              }
            },
            child: const Text('Submit Report'),
          ),
          const SizedBox(height: 20),
          const Text('Account Appeal', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 8),
          TextField(
            controller: _sanctionIdCtrl,
            decoration: const InputDecoration(labelText: 'Sanction UUID'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _appealCtrl,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Appeal Statement (min 10 chars)'),
          ),
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: () async {
              try {
                await ref.read(appStateProvider.notifier).apiClient.postJson('/fair-play/appeals', {
                  'sanctionId': _sanctionIdCtrl.text.trim(),
                  'statement': _appealCtrl.text.trim(),
                });
                setState(() => _message = 'Appeal submitted for review.');
              } catch (e) {
                setState(() => _message = 'Failed to submit appeal: $e');
              }
            },
            child: const Text('Submit Appeal'),
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(_message!, style: const TextStyle(color: AscendraColors.gold)),
          ],
        ],
      ),
    );
  }
}
