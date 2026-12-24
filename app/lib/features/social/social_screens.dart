import 'dart:async';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../state/app_state.dart';
import '../online/online_gameplay_screen.dart';

TimeCategory _timeCategoryFromSeconds(int initialSeconds) {
  if (initialSeconds <= 120) return TimeCategory.bullet;
  if (initialSeconds <= 300) return TimeCategory.blitz;
  if (initialSeconds <= 900) return TimeCategory.rapid;
  return TimeCategory.classical;
}

TimeControlPreset _presetFromMatchJson(Map<String, dynamic> match, List<TimeControlPreset> catalog) {
  final initialSeconds = (match['initialSeconds'] as num?)?.toInt() ?? 300;
  final incrementSeconds = (match['incrementSeconds'] as num?)?.toInt() ?? 0;
  final label = match['timeControlLabel']?.toString() ?? '${initialSeconds ~/ 60}+$incrementSeconds';
  for (final p in catalog) {
    if (p.label == label && p.initialSeconds == initialSeconds && p.incrementSeconds == incrementSeconds) {
      return p;
    }
  }
  return TimeControlPreset(
    label: label,
    category: _timeCategoryFromSeconds(initialSeconds),
    initialSeconds: initialSeconds,
    incrementSeconds: incrementSeconds,
  );
}

class SocialScreen extends ConsumerStatefulWidget {
  const SocialScreen({super.key});

  @override
  ConsumerState<SocialScreen> createState() => _SocialScreenState();
}

class _SocialScreenState extends ConsumerState<SocialScreen> {
  final _roomCodeCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  String? _socialStatusNote;
  String? _leaderboardStatusNote;
  String? _lastCreatedRoomCode;
  TimeControlPreset? _selectedRoomTc;
  List<Map<String, dynamic>> _leaderboard = [];
  List<Map<String, dynamic>> _searchResults = [];
  List<Map<String, dynamic>> _friends = [];
  List<Map<String, dynamic>> _incomingRequests = [];
  final Set<String> _openedChallengeMatchIds = {};
  List<Map<String, dynamic>> _incomingChallenges = [];
  List<Map<String, dynamic>> _outgoingChallenges = [];
  List<Map<String, dynamic>> _recentlyAcceptedChallenges = [];
  Timer? _challengePollTimer;
  String _selectedCat = 'blitz';
  bool _loadingSocial = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadSocialData);
  }

  @override
  void dispose() {
    _challengePollTimer?.cancel();
    _roomCodeCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  TimeControlPreset _currentTc(List<TimeControlPreset> presets) {
    if (_selectedRoomTc != null) return _selectedRoomTc!;
    for (final p in presets) {
      if (p.label == '5+0') return p;
    }
    return presets.isNotEmpty
        ? presets.first
        : const TimeControlPreset(
            label: '5+0',
            category: TimeCategory.blitz,
            initialSeconds: 300,
            incrementSeconds: 0,
          );
  }

  void _syncChallengePoll() {
    if (_outgoingChallenges.isEmpty) {
      _challengePollTimer?.cancel();
      _challengePollTimer = null;
      return;
    }
    _challengePollTimer ??= Timer.periodic(const Duration(seconds: 3), (_) async {
      if (!mounted || _outgoingChallenges.isEmpty) {
        _challengePollTimer?.cancel();
        _challengePollTimer = null;
        return;
      }
      final prevIds = _outgoingChallenges.map((c) => c['id']?.toString()).whereType<String>().toSet();
      await _loadSocialData(silent: true);
      if (!mounted) return;
      final stillPending = _outgoingChallenges.map((c) => c['id']?.toString()).whereType<String>().toSet();
      final resolvedIds = prevIds.difference(stillPending);
      if (resolvedIds.isNotEmpty) {
        await _checkAcceptedChallengeMatch(resolvedIds);
      }
    });
  }

  Future<void> _checkAcceptedChallengeMatch(Set<String> resolvedIds) async {
    for (final item in _recentlyAcceptedChallenges) {
      final challengeId = item['challengeId']?.toString();
      final match = item['match'];
      if (challengeId == null || !resolvedIds.contains(challengeId) || match is! Map<String, dynamic>) {
        continue;
      }
      final matchId = match['id']?.toString();
      if (matchId == null || _openedChallengeMatchIds.contains(matchId) || !mounted) continue;
      _openedChallengeMatchIds.add(matchId);
      final catalog = ref.read(bootstrapProvider).config.timeControls;
      final tc = _presetFromMatchJson(match, catalog);
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => OnlineGameplayScreen(
            mode: 'casual',
            timeControl: tc,
            existingMatchId: matchId,
            assignedColor: 'white',
            initialFen: match['currentFen']?.toString(),
          ),
        ),
      );
      return;
    }
  }

  Future<void> _loadSocialData({bool silent = false}) async {
    final api = ref.read(appStateProvider.notifier).apiClient;
    try {
      final token = await api.loadToken();
      if (token == null || token.isEmpty) return;
      if (!silent && mounted) setState(() => _loadingSocial = true);
      final results = await Future.wait([
        api.getJson('/friends'),
        api.getJson('/friends/requests'),
        api.getJson('/friends/challenges'),
      ]);
      if (!mounted) return;
      setState(() {
        _friends = (results[0]['friends'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
        _incomingRequests = (results[1]['incoming'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
        _incomingChallenges = (results[2]['incoming'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
        _outgoingChallenges = (results[2]['outgoing'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
        _recentlyAcceptedChallenges =
            (results[2]['recentlyAccepted'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
        _loadingSocial = false;
      });
      _syncChallengePoll();
    } catch (_) {
      if (!silent && mounted) setState(() => _loadingSocial = false);
    }
  }

  Future<void> _loadLeaderboard() async {
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.getJson('/leaderboards/$_selectedCat');
      if (!mounted) return;
      setState(() {
        _leaderboard = (res['entries'] as List<dynamic>).cast<Map<String, dynamic>>();
        _leaderboardStatusNote = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _leaderboardStatusNote = 'Backend unreachable — start the Node.js server to load live leaderboards.');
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
      if (!mounted) return;
      setState(() {
        _searchResults = (res['users'] as List<dynamic>).cast<Map<String, dynamic>>();
        _socialStatusNote = _searchResults.isEmpty ? 'No matching players found.' : null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _socialStatusNote = 'Search requires online sign-in: $e');
    }
  }

  Future<void> _createPrivateRoom(TimeControlPreset tc) async {
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.postJson('/rooms', {
        'timeControlLabel': tc.label,
        'initialSeconds': tc.initialSeconds,
        'incrementSeconds': tc.incrementSeconds,
      });
      final code = res['roomCode']?.toString() ?? '';
      if (!mounted) return;
      setState(() {
        _lastCreatedRoomCode = code;
        _socialStatusNote = 'Created casual Private Room ($code • ${tc.label})';
      });
      if (code.isNotEmpty) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => OnlineGameplayScreen(
              mode: 'casual',
              timeControl: tc,
              waitingRoomCode: code,
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _socialStatusNote = 'Sign in and connect to backend first: $e');
    }
  }

  Future<void> _joinPrivateRoom(List<TimeControlPreset> catalog) async {
    final code = _roomCodeCtrl.text.trim().toUpperCase();
    if (code.isEmpty) return;
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.postJson('/rooms/$code/join', {});
      final match = res['match'] as Map<String, dynamic>;
      final tc = _presetFromMatchJson(match, catalog);
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => OnlineGameplayScreen(
            mode: 'casual',
            timeControl: tc,
            existingMatchId: match['id']?.toString(),
            assignedColor: 'black',
            initialFen: match['currentFen']?.toString(),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _socialStatusNote = 'Unable to join room: $e');
    }
  }

  Future<void> _openChallengeSheet(Map<String, dynamic> friend, List<TimeControlPreset> presets) async {
    var chosen = _currentTc(presets);
    final confirmed = await showModalBottomSheet<TimeControlPreset>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final grouped = <TimeCategory, List<TimeControlPreset>>{
            TimeCategory.bullet: presets.where((p) => p.category == TimeCategory.bullet).toList(),
            TimeCategory.blitz: presets.where((p) => p.category == TimeCategory.blitz).toList(),
            TimeCategory.rapid: presets.where((p) => p.category == TimeCategory.rapid).toList(),
            TimeCategory.classical: presets.where((p) => p.category == TimeCategory.classical).toList(),
          };
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Challenge ${friend['username']}',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Casual 1v1 match — no ranked rating, AP, or Veteran progress.',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                  ),
                  const SizedBox(height: 12),
                  for (final entry in grouped.entries)
                    if (entry.value.isNotEmpty) ...[
                      Text(
                        entry.key.name[0].toUpperCase() + entry.key.name.substring(1),
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.grey.shade400),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: entry.value.map((p) {
                          return ChoiceChip(
                            label: Text(p.label),
                            selected: p.label == chosen.label,
                            onSelected: (_) => setSheetState(() => chosen = p),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 10),
                    ],
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.sports_esports),
                      label: Text('Send Challenge (${chosen.label})'),
                      onPressed: () => Navigator.pop(ctx, chosen),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (confirmed == null || !mounted) return;
    try {
      await ref.read(appStateProvider.notifier).apiClient.postJson(
        '/friends/${friend['id']}/challenge',
        {
          'timeControlLabel': confirmed.label,
          'initialSeconds': confirmed.initialSeconds,
          'incrementSeconds': confirmed.incrementSeconds,
        },
      );
      if (!mounted) return;
      setState(() {
        _selectedRoomTc = confirmed;
        _socialStatusNote = 'Challenge sent to ${friend['username']} (${confirmed.label}). Waiting for reply...';
      });
      await _loadSocialData(silent: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _socialStatusNote = 'Challenge failed: $e');
    }
  }

  Future<void> _respondFriendRequest(String requestId, bool accept) async {
    try {
      await ref.read(appStateProvider.notifier).apiClient.postJson(
        '/friends/requests/$requestId/respond',
        {'accept': accept},
      );
      if (!mounted) return;
      setState(() => _socialStatusNote = accept ? 'Friend request accepted!' : 'Friend request declined.');
      await _loadSocialData(silent: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _socialStatusNote = 'Failed to update request: $e');
    }
  }

  Future<void> _respondChallenge(Map<String, dynamic> challenge, bool accept, List<TimeControlPreset> catalog) async {
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.postJson(
        '/friends/challenges/${challenge['id']}/respond',
        {'accept': accept},
      );
      if (!mounted) return;
      if (accept && res['match'] is Map<String, dynamic>) {
        final match = res['match'] as Map<String, dynamic>;
        final tc = _presetFromMatchJson(match, catalog);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => OnlineGameplayScreen(
              mode: 'casual',
              timeControl: tc,
              existingMatchId: match['id']?.toString(),
              assignedColor: res['color']?.toString() ?? 'black',
              initialFen: match['currentFen']?.toString(),
            ),
          ),
        );
      } else {
        setState(() => _socialStatusNote = 'Challenge ${accept ? "accepted" : "updated"}.');
      }
      await _loadSocialData(silent: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _socialStatusNote = 'Challenge update failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final presets = boot.config.timeControls;
    final selectedTc = _currentTc(presets);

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
            isScrollable: false,
            labelPadding: EdgeInsets.symmetric(horizontal: 4),
            tabs: [
              Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text('Friends', maxLines: 1))),
              Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text('Ranks', maxLines: 1))),
              Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text('Challenges', maxLines: 1))),
              Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text('Alerts', maxLines: 1))),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // Friends & 1v1 Private Rooms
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
                          onPressed: () {
                            ref.read(appStateProvider.notifier).pingBackend();
                            _loadSocialData();
                          },
                          child: Text(_loadingSocial ? '...' : 'Refresh'),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_incomingChallenges.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Incoming Challenges', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                          const SizedBox(height: 6),
                          ..._incomingChallenges.map(
                            (ch) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('${ch['username']} (${ch['timeControlLabel']})'),
                              subtitle: const Text('Casual 1v1 friend match'),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextButton(
                                    onPressed: () => _respondChallenge(ch, false, presets),
                                    child: const Text('Decline'),
                                  ),
                                  ElevatedButton(
                                    onPressed: () => _respondChallenge(ch, true, presets),
                                    child: const Text('Accept'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (_incomingRequests.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Friend Requests', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                          const SizedBox(height: 6),
                          ..._incomingRequests.map(
                            (req) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(req['username'].toString()),
                              subtitle: Text(req['playerCode'].toString()),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextButton(
                                    onPressed: () => _respondFriendRequest(req['id'].toString(), false),
                                    child: const Text('Reject'),
                                  ),
                                  ElevatedButton(
                                    onPressed: () => _respondFriendRequest(req['id'].toString(), true),
                                    child: const Text('Accept'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text('Your Friends (1v1 Challenge)',
                                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                            ),
                            IconButton(
                              tooltip: 'Refresh friends',
                              icon: const Icon(Icons.refresh, size: 19),
                              onPressed: _loadSocialData,
                            ),
                          ],
                        ),
                        if (_friends.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              'No friends added yet. Search a player below to add them, or share a Private Room code.',
                              style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                            ),
                          )
                        else
                          ..._friends.map(
                            (f) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                Icons.circle,
                                size: 10,
                                color: f['online'] == true ? AscendraColors.success : Colors.grey,
                              ),
                              title: Text(f['username'].toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                              subtitle: Text('${f['playerCode']} • ${f['online'] == true ? "Online" : "Offline"}'),
                              trailing: ElevatedButton(
                                onPressed: () => _openChallengeSheet(f, presets),
                                child: const Text('Challenge'),
                              ),
                            ),
                          ),
                        if (_outgoingChallenges.isNotEmpty) ...[
                          const Divider(height: 14),
                          ..._outgoingChallenges.map(
                            (ch) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('Sent: ${ch['username']} (${ch['timeControlLabel']})'),
                              subtitle: const Text('Waiting for friend to accept...'),
                              trailing: TextButton(
                                onPressed: () => _respondChallenge(ch, false, presets),
                                child: const Text('Cancel'),
                              ),
                            ),
                          ),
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
                        const Text('Play with a Friend (Private 1v1 Room)',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        const SizedBox(height: 4),
                        Text(
                          'Private rooms and friend challenges are casual 1v1 games and cannot be used to farm ranked wins or AP.',
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          key: ValueKey('room_tc_${selectedTc.label}'),
                          initialValue: selectedTc.label,
                          decoration: const InputDecoration(
                            labelText: 'Time Control',
                            isDense: true,
                          ),
                          items: presets
                              .map(
                                (p) => DropdownMenuItem(
                                  value: p.label,
                                  child: Text('${p.label} (${p.category.name[0].toUpperCase()}${p.category.name.substring(1)})'),
                                ),
                              )
                              .toList(),
                          onChanged: (label) {
                            if (label == null) return;
                            final found = presets.where((p) => p.label == label).firstOrNull;
                            if (found != null) setState(() => _selectedRoomTc = found);
                          },
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            icon: const Icon(Icons.meeting_room_outlined),
                            label: Text('Create Private Room (${selectedTc.label})'),
                            onPressed: () => _createPrivateRoom(selectedTc),
                          ),
                        ),
                        if (_lastCreatedRoomCode != null && _lastCreatedRoomCode!.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Last Room Code: $_lastCreatedRoomCode',
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                                ),
                              ),
                              TextButton.icon(
                                icon: const Icon(Icons.copy, size: 16),
                                label: const Text('Copy'),
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: _lastCreatedRoomCode!));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('Copied room code $_lastCreatedRoomCode')),
                                  );
                                },
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _roomCodeCtrl,
                                textCapitalization: TextCapitalization.characters,
                                decoration: const InputDecoration(hintText: 'Enter Room Code', isDense: true),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: () => _joinPrivateRoom(presets),
                              child: const Text('Join'),
                            ),
                          ],
                        ),
                        if (_socialStatusNote != null) ...[
                          const SizedBox(height: 8),
                          Text(_socialStatusNote!, style: const TextStyle(color: AscendraColors.gold, fontSize: 12)),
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
                              trailing: Wrap(
                                spacing: 4,
                                children: [
                                  TextButton(
                                    onPressed: () => _openChallengeSheet(u, presets),
                                    child: const Text('Challenge'),
                                  ),
                                  TextButton(
                                    onPressed: () async {
                                      try {
                                        await ref
                                            .read(appStateProvider.notifier)
                                            .apiClient
                                            .postJson('/friends/requests', {'receiverId': u['id']});
                                        if (!mounted) return;
                                        setState(() => _socialStatusNote = 'Friend request sent to ${u['username']}!');
                                      } catch (e) {
                                        if (!mounted) return;
                                        setState(() => _socialStatusNote = 'Friend request failed: $e');
                                      }
                                    },
                                    child: const Text('Add'),
                                  ),
                                ],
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
                if (_leaderboardStatusNote != null)
                  Text(_leaderboardStatusNote!, style: const TextStyle(color: AscendraColors.warning, fontSize: 12.5)),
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
