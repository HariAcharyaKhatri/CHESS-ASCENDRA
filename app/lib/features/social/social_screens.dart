import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../shared/widgets/form_field_caption.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../data/network/realtime_coordinator.dart';
import '../../domain/models/bot_model.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../shared/widgets/friend_challenge_mode.dart';
import '../../state/app_state.dart';
import '../online/online_gameplay_screen.dart';
import '../profile/human_profile_screen.dart';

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
    category: classifyCompetitiveTimeControl(initialSeconds, incrementSeconds,
      serverCategory: match['timeCategory']?.toString()),
    initialSeconds: initialSeconds,
    incrementSeconds: incrementSeconds,
  );
}

class SocialScreen extends ConsumerStatefulWidget {
  final RealtimeCoordinator? realtime;
  const SocialScreen({super.key, this.realtime});

  @override
  ConsumerState<SocialScreen> createState() => _SocialScreenState();
}

class _SocialScreenState extends ConsumerState<SocialScreen> {
  final _searchCtrl = TextEditingController();
  String? _socialStatusNote;
  List<Map<String, dynamic>> _searchResults = [];
  bool _searchingUsers = false;
  bool _hasSearchedUsers = false;
  String? _searchError;
  int _searchRequest = 0;
  int _socialRequest = 0;
  int _blockedRequest = 0;
  String? _owner;
  bool _pollingChallenges = false;
  List<Map<String, dynamic>> _friends = [];
  List<Map<String,dynamic>> _serverNotifications = [];
  int _notificationsRequest = 0;
  bool _loadingNotifications = false;
  bool _hasLoadedNotifications = false;
  String? _notificationsError;
  int _socialRevision = 0;
  void _realtimeChanged() {
    final revision = widget.realtime?.socialRevision ?? 0;
    if (revision != _socialRevision) {
      _socialRevision = revision;
      if (mounted) unawaited(_loadSocialData(silent: true));
    }
  }
  List<Map<String, dynamic>> _blocked = [];
  bool _loadingBlocked = false;
  String? _blockedError;
  List<Map<String, dynamic>> _incomingRequests = [];
  final Set<String> _openedChallengeMatchIds = {};
  List<Map<String, dynamic>> _incomingChallenges = [];
  List<Map<String, dynamic>> _outgoingChallenges = [];
  List<Map<String, dynamic>> _recentlyAcceptedChallenges = [];
  Timer? _challengePollTimer;
  Timer? _challengeTickTimer;
  bool _loadingSocial = true;
  bool _hasLoadedSocial = false;
  String? _socialError;

  @override
  void initState() {
    super.initState();
    widget.realtime?.addListener(_realtimeChanged);
    Future.microtask(() {
      widget.realtime?.start();
      _loadSocialData();
    });
  }

  @override
  void dispose() {
    _challengePollTimer?.cancel();
    _challengeTickTimer?.cancel();
    widget.realtime?.removeListener(_realtimeChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _dedupeAndPruneChallenges(
    List<Map<String, dynamic>> raw, {
    required bool incoming,
  }) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final seenIds = <String>{};
    final seenPairs = <String>{};
    final out = <Map<String, dynamic>>[];
    for (var ch in raw) {
      if (ch['status']?.toString() != null && ch['status'].toString() != 'pending') continue;
      final id = ch['id']?.toString() ?? '';
      if (id.isEmpty || seenIds.contains(id)) continue;
      final rawExpiry = DateTime.tryParse(ch['expiresAt']?.toString() ?? '');
      final serverNow = (ch['serverTimestampMs'] as num?)?.toInt();
      if (rawExpiry != null && serverNow != null && !ch.containsKey('localExpiryMs')) {
        ch = {...ch, 'localExpiryMs': nowMs + rawExpiry.millisecondsSinceEpoch - serverNow};
      }
      final expRaw = ch['expiresAt']?.toString();
      if (expRaw != null && expRaw.isNotEmpty) {
        final exp = (ch['localExpiryMs'] as num?)?.toInt() ?? DateTime.tryParse(expRaw)?.millisecondsSinceEpoch;
        if (exp != null && nowMs >= exp) continue;
      }
      final pairKey = incoming
          ? (ch['challengerId']?.toString() ?? ch['username']?.toString() ?? id)
          : (ch['opponentId']?.toString() ?? ch['username']?.toString() ?? id);
      if (seenPairs.contains(pairKey)) continue;
      seenIds.add(id);
      seenPairs.add(pairKey);
      out.add(ch);
    }
    return out;
  }

  int _remainingSeconds(Map<String, dynamic> ch) {
    final exp = DateTime.tryParse(ch['expiresAt']?.toString() ?? '');
    if (exp == null) return 0;
    return ((((ch['localExpiryMs'] as num?)?.toInt() ?? exp.millisecondsSinceEpoch) - DateTime.now().millisecondsSinceEpoch) / 1000).ceil().clamp(0, 999);
  }

  void _syncChallengeTicker() {
    final activeAny = _incomingChallenges.isNotEmpty || _outgoingChallenges.isNotEmpty;
    if (!activeAny) {
      _challengeTickTimer?.cancel();
      _challengeTickTimer = null;
      return;
    }
    _challengeTickTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final nextIn = _dedupeAndPruneChallenges(_incomingChallenges, incoming: true);
      final nextOut = _dedupeAndPruneChallenges(_outgoingChallenges, incoming: false);
      setState(() {
        _incomingChallenges = nextIn;
        _outgoingChallenges = nextOut;
      });
      if (nextIn.isEmpty && nextOut.isEmpty) {
        _challengeTickTimer?.cancel();
        _challengeTickTimer = null;
      }
    });
  }

  void _syncChallengePoll() {
    if (_outgoingChallenges.isEmpty) {
      _challengePollTimer?.cancel();
      _challengePollTimer = null;
      return;
    }
    _challengePollTimer ??= Timer.periodic(const Duration(seconds: 3), (_) async {
      if (_pollingChallenges) return;
      if (!mounted || _outgoingChallenges.isEmpty) {
        _challengePollTimer?.cancel();
        _challengePollTimer = null;
        return;
      }
      _pollingChallenges = true;
      final owner = _owner;
      try {
      final prevIds = _outgoingChallenges.map((c) => c['id']?.toString()).whereType<String>().toSet();
      await _loadSocialData(silent: true);
      if (!mounted || _owner != owner || _socialError != null) return;
      final stillPending = _outgoingChallenges.map((c) => c['id']?.toString()).whereType<String>().toSet();
      final resolvedIds = prevIds.difference(stillPending);
      if (resolvedIds.isNotEmpty) {
        await _checkAcceptedChallengeMatch(resolvedIds);
      }
      } finally {
        _pollingChallenges = false;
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
      if (widget.realtime != null) {
        widget.realtime!.openAcceptedChallenge(item);
        return;
      }
      _openedChallengeMatchIds.add(matchId);
      final catalog = ref.read(bootstrapProvider).config.timeControls;
      final tc = _presetFromMatchJson(match, catalog);
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => OnlineGameplayScreen(
            mode: match['mode'] == 'ranked_online' ? 'ranked' : 'casual',
            timeControl: tc,
            existingMatchId: matchId,
            assignedColor: null,
            initialFen: match['currentFen']?.toString(),
          ),
        ),
      );
      return;
    }
  }

  void _resetForOwner(String owner) {
    _owner = owner;
    ++_searchRequest;
    ++_blockedRequest;
    _challengePollTimer?.cancel();
    _challengePollTimer = null;
    _challengeTickTimer?.cancel();
    _challengeTickTimer = null;
    _openedChallengeMatchIds.clear();
    _friends = [];
    _serverNotifications = [];
    ++_notificationsRequest;
    _loadingNotifications = false;
    _hasLoadedNotifications = false;
    _notificationsError = null;
    _blocked = [];
    _incomingRequests = [];
    _incomingChallenges = [];
    _outgoingChallenges = [];
    _recentlyAcceptedChallenges = [];
    _searchResults = [];
    _searchingUsers = false;
    _hasSearchedUsers = false;
    _searchError = null;
    _socialStatusNote = null;
    _blockedError = null;
    _loadingBlocked = false;
    _hasLoadedSocial = false;
    _searchCtrl.clear();
  }

  Future<void> _loadBlocked() async {
    if (!mounted) return;
    final notifier = ref.read(appStateProvider.notifier);
    final owner = notifier.localOwnerKey;
    final request = ++_blockedRequest;
    bool current() => mounted && request == _blockedRequest && notifier.localOwnerKey == owner;
    setState(() {
      _loadingBlocked = true;
      _blockedError = null;
    });
    try {
      final result = await notifier.apiClient.getJson('/users/me/blocked');
      if (!current()) return;
      setState(() {
        _blocked = (result['users'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
        _loadingBlocked = false;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loadingBlocked = false;
        _blockedError = 'Could not load blocked players.';
      });
    }
  }

  Future<void> _loadNotifications({bool silent = false}) async {
    if (!mounted || (silent && _loadingNotifications)) return;
    final notifier = ref.read(appStateProvider.notifier);
    final owner = notifier.localOwnerKey;
    final request = ++_notificationsRequest;
    bool current() => mounted && request == _notificationsRequest &&
        _owner == owner && notifier.localOwnerKey == owner;
    if (ref.read(appStateProvider).isGuest) {
      setState(() {
        _serverNotifications = [];
        _hasLoadedNotifications = false;
        _loadingNotifications = false;
        _notificationsError = null;
      });
      return;
    }
    setState(() {
      _loadingNotifications = true;
      _notificationsError = null;
    });
    try {
      final token = await notifier.apiClient.loadToken();
      if (!current()) return;
      if (token == null || token.isEmpty) {
        setState(() {
          _loadingNotifications = false;
          _notificationsError = 'Session unavailable. Sign in again.';
        });
        return;
      }
      final result = await notifier.apiClient.getJson('/notifications');
      if (!current()) return;
      final entries = result['notifications'];
      if (entries is! List) {
        throw const FormatException('Missing notifications');
      }
      setState(() {
        _serverNotifications = entries.whereType<Map>()
            .map((v) => Map<String, dynamic>.from(v)).toList();
        _hasLoadedNotifications = true;
        _loadingNotifications = false;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loadingNotifications = false;
        _notificationsError = 'Could not load alerts.';
      });
    }
  }

  Future<void> _loadSocialData({bool silent = false}) async {
    if (!mounted) return;
    final notifier = ref.read(appStateProvider.notifier);
    final owner = notifier.localOwnerKey;
    final api = notifier.apiClient;
    final guest = ref.read(appStateProvider).isGuest;
    final request = ++_socialRequest;
    setState(() {
      if (_owner != owner) _resetForOwner(owner);
      if (!silent || !_hasLoadedSocial) _loadingSocial = true;
      _socialError = null;
    });
    unawaited(_loadNotifications(silent: silent));
    bool current() => mounted && request == _socialRequest && notifier.localOwnerKey == owner;
    if (guest) {
      setState(() {
        _loadingSocial = false;
        _socialError = 'Sign in to use friends and challenges.';
      });
      return;
    }
    try {
      final token = await api.loadToken();
      if (!current()) return;
      if (token == null || token.isEmpty) {
        setState(() {
          _loadingSocial = false;
          _socialError = guest ? 'Sign in to use friends and challenges.' : 'Session unavailable. Sign in again.';
        });
        return;
      }
      final results = await Future.wait([
        api.getJson('/friends'),
        api.getJson('/friends/requests'),
        api.getJson('/friends/challenges'),
      ]);
      if (!current()) return;
      final friendsList = (results[0]['friends'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
      widget.realtime?.seedPresenceFromList(friendsList);
      setState(() {
        _friends = friendsList;
        _incomingRequests = (results[1]['incoming'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
        _incomingChallenges = _dedupeAndPruneChallenges(
          (results[2]['incoming'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>(),
          incoming: true,
        );
        _outgoingChallenges = _dedupeAndPruneChallenges(
          (results[2]['outgoing'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>(),
          incoming: false,
        );
        _recentlyAcceptedChallenges =
            (results[2]['recentlyAccepted'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
        _loadingSocial = false;
        _hasLoadedSocial = true;
        _socialError = null;
      });
      _syncChallengePoll();
      _syncChallengeTicker();
      if (!silent) unawaited(_loadBlocked());
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loadingSocial = false;
        _socialError = 'Could not load social data.';
      });
    }
  }

  void _searchChanged(String _) {
    setState(() {
      ++_searchRequest;
      _searchResults = [];
      _searchingUsers = false;
      _hasSearchedUsers = false;
      _searchError = null;
    });
  }

  Future<void> _searchUsers() async {
    final q = _searchCtrl.text.trim();
    if (q.length < 2) {
      setState(() => _searchError = 'Enter at least two characters.');
      return;
    }
    final notifier = ref.read(appStateProvider.notifier);
    final owner = notifier.localOwnerKey;
    final request = ++_searchRequest;
    bool current() => mounted && request == _searchRequest &&
        notifier.localOwnerKey == owner && _searchCtrl.text.trim() == q;
    setState(() {
      _searchingUsers = true;
      _hasSearchedUsers = false;
      _searchResults = [];
      _searchError = null;
      _socialStatusNote = null;
    });
    try {
      final res = await notifier.apiClient.getJson('/users/search?q=${Uri.encodeComponent(q)}');
      if (!current()) return;
      setState(() {
        _searchResults = (res['users'] as List<dynamic>).cast<Map<String, dynamic>>();
        _searchingUsers = false;
        _hasSearchedUsers = true;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        _searchingUsers = false;
        _searchError = 'Search unavailable. Check your connection or sign in.';
      });
    }
  }

  Future<void> _openChallengeSheet(Map<String, dynamic> friend, List<TimeControlPreset> presets) async {
    if (_outgoingChallenges.any((c) => c['opponentId']?.toString() == friend['id']?.toString())) {
      setState(() => _socialStatusNote = 'A challenge is already pending for this friend.');
      return;
    }
    var challengeMode = defaultFriendChallengeMode;
    var chosen = presets.where((p) => p.label == '5+0').firstOrNull ?? presets.first;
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
                    '1v1 challenge — expires in 30 seconds.',
                    style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  FriendChallengeModeSelector(mode: challengeMode, onChanged: (mode) => setSheetState(() => challengeMode = mode)),
                  const SizedBox(height: 12),
                  for (final entry in grouped.entries)
                    if (entry.value.isNotEmpty) ...[
                      Text(
                        entry.key.name[0].toUpperCase() + entry.key.name.substring(1),
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurfaceVariant),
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
                      label: Text('Send ${challengeMode == 'ranked' ? 'Rated' : 'Casual'} Challenge (${chosen.label})'),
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
      final pending = await ref.read(appStateProvider.notifier).apiClient.postJson(
        '/friends/${friend['id']}/challenge',
        {
          'timeControlLabel': confirmed.label,
          'initialSeconds': confirmed.initialSeconds,
          'incrementSeconds': confirmed.incrementSeconds,
          'mode': challengeMode,
        },
      );
      if (!mounted) return;
      widget.realtime?.outgoingChallengeSent();
      setState(() {
        _socialStatusNote = '${pending['mode'] == 'ranked' ? 'Rated' : 'Casual'} challenge pending for ${friend['username']} (${pending['timeControlLabel'] ?? confirmed.label}). Waiting for reply until expiry.';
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
    if (widget.realtime != null) {
      await widget.realtime!.respondChallenge(challenge['id'].toString(), accept, ranked: challenge['mode'] == 'ranked');
      if (mounted) await _loadSocialData(silent: true);
      return;
    }
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.postJson(
        '/friends/challenges/${challenge['id']}/respond',
        {'accept': accept, if (accept && challenge['mode'] == 'ranked') 'mode': 'ranked'},
      );
      if (!mounted) return;
      if (accept && res['match'] is Map<String, dynamic>) {
        final match = res['match'] as Map<String, dynamic>;
        final tc = _presetFromMatchJson(match, catalog);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => OnlineGameplayScreen(
              mode: match['mode'] == 'ranked_online' ? 'ranked' : 'casual',
              timeControl: tc,
              existingMatchId: match['id']?.toString(),
              assignedColor: null,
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
    ref.listen(appStateProvider, (previous, next) {
      if (_owner != ref.read(appStateProvider.notifier).localOwnerKey || previous?.isGuest != next.isGuest) _loadSocialData();
    });
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final presets = boot.config.timeControls;

    final achievements = [
      ('First Step', 'Defeat Mochi (100 ELO)', app.botProgress['bot_mochi_100']?.defeatedOnce ?? false),
      ('Offline Master', 'Defeat Ignis (1500 ELO)', app.botProgress['bot_ignis_1500']?.defeatedOnce ?? false),
      ('Army Collector', 'Unlock 5 Fantasy Armies', app.ownedArmies.length >= 5),
      ('Godslayer', 'Conquer Aetherion 3x', app.titles.contains('Godslayer')),
      ('Eternal Veteran', '10,000 ranked games & 4,000 wins', app.titles.contains('Eternal Veteran')),
    ];

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Social'),
          bottom: const TabBar(
            isScrollable: false,
            labelPadding: EdgeInsets.symmetric(horizontal: 4),
            tabs: [
              Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text('Friends', maxLines: 1))),
              Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text('Challenges', maxLines: 1))),
              Tab(child: FittedBox(fit: BoxFit.scaleDown, child: Text('Alerts', maxLines: 1))),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // Friends (strictly social — no duplicate Play menu or Ranks tab!)
            ListView(
              padding: const EdgeInsets.all(14),
              children: [
                if (widget.realtime != null)
                  ListenableBuilder(
                    listenable: widget.realtime!,
                    builder: (_, _) {
                      final status = widget.realtime!.myPresenceStatus;
                      final isOnline = status == 'online' || status == 'in_game';
                      final isReconn = status == 'reconnecting';
                      final color = isOnline
                          ? AscendraColors.success
                          : (isReconn ? AscendraColors.warning : Theme.of(context).colorScheme.onSurfaceVariant);
                      final lastErr = widget.realtime!.lastError;
                      final label = switch (status) {
                        'in_game' => 'In Game (connected)',
                        'online' => 'Online (connected)',
                        'reconnecting' => 'Reconnecting…',
                        _ => app.isGuest
                            ? 'Offline (guest mode)'
                            : (widget.realtime!.authRejected
                                ? 'Offline — session expired, sign in again'
                                : (lastErr ?? 'Offline (server unreachable)')),
                      };
                      return Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Icon(Icons.circle, size: 10, color: color),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'ID: ${app.playerCode} • $label',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                                ),
                              ),
                              TextButton(
                                onPressed: () {
                                  ref.read(appStateProvider.notifier).pingBackend();
                                  widget.realtime?.retryConnection();
                                  _loadSocialData();
                                },
                                child: Text(_loadingSocial ? 'Loading' : 'Refresh'),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  )
                else
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Icon(
                            app.backendOnline ? Icons.cloud_done : Icons.cloud_off,
                            color: app.backendOnline ? AscendraColors.success : AscendraColors.warning,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'ID: ${app.playerCode} • ${app.backendOnline ? "Online" : "Offline"}',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              ref.read(appStateProvider.notifier).pingBackend();
                              _loadSocialData();
                            },
                            child: Text(_loadingSocial ? 'Loading' : 'Refresh'),
                          ),
                        ],
                      ),
                    ),
                  ),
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
                            (req) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: _SocialActionsRow(
                                details: Column(crossAxisAlignment: CrossAxisAlignment.start,children: [
                                  Text(req['username'].toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                                  Text(req['playerCode'].toString(), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                                ]),
                                actions: [
                                  TextButton(onPressed: () => _respondFriendRequest(req['id'].toString(), false),
                                    child: const Text('Decline')),
                                  ElevatedButton(onPressed: () => _respondFriendRequest(req['id'].toString(), true),
                                    child: const Text('Accept')),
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
                            Expanded(
                              child: Text(
                                !_hasLoadedSocial ? 'Friends' : 'Friends (${_friends.length})',
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Refresh friends',
                              icon: const Icon(Icons.refresh, size: 19),
                              onPressed: _loadSocialData,
                            ),
                          ],
                        ),
                        if (_loadingSocial && _friends.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                                const SizedBox(width: 10),
                                Text(
                                  'Loading friends…',
                                  style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          )
                        else if (_socialError != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(_socialError!, style: const TextStyle(fontSize: 12.5, color: AscendraColors.danger)),
                                ),
                                TextButton(onPressed: _loadSocialData, child: const Text('Retry')),
                              ],
                            ),
                          )
                        else if (_friends.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              'No friends added yet. Search by username below to send a request.',
                              style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                            ),
                          )
                        else
                          ..._friends.map(
                            (f) {
                              final uid = f['id']?.toString() ?? '';
                              final uname = f['username']?.toString() ?? 'Friend';
                              final dname = f['displayName']?.toString() ?? uname;
                              final cc = f['countryCode']?.toString() ?? 'UN';
                              final presence = widget.realtime?.presenceFor(
                                    uid,
                                    fallbackOnline: f['online'] == true,
                                    fallbackStatus: f['presenceStatus']?.toString(),
                                  ) ??
                                  PresenceInfo.fromMap(f);
                              final dotColor = presence.status == 'in_game'
                                  ? AscendraColors.gold
                                  : (presence.online ? AscendraColors.success : Colors.grey);
                              final stLabel = switch (presence.status) {
                                'in_game' => 'In Game',
                                'reconnecting' => 'Reconnecting',
                                _ => presence.online ? 'Online' : 'Offline',
                              };
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                child: _SocialActionsRow(
                                  details: InkWell(
                                    onTap: () => Navigator.push(context,
                                      MaterialPageRoute(builder: (_) => HumanProfileScreen(userId: uid, fallbackUsername: uname))),
                                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      Padding(padding: const EdgeInsets.only(top: 4),
                                        child: Icon(Icons.circle,size: 10,color: dotColor)),
                                      const SizedBox(width: 8),
                                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                        Row(children: [
                                          Expanded(child: Text(dname,softWrap: true,style: const TextStyle(fontWeight: FontWeight.w700))),
                                          const SizedBox(width: 6),
                                          CountryFlagWidget(countryCode: cc,width: 15,height: 11),
                                        ]),
                                        Text('@$uname · $stLabel',softWrap: true,
                                          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                                      ])),
                                    ]),
                                  ),
                                  actions: [
                                    ElevatedButton(
                                      style: ElevatedButton.styleFrom(minimumSize: const Size(82, 38),padding: const EdgeInsets.symmetric(horizontal: 10)),
                                      onPressed: () => _openChallengeSheet(f,presets),
                                      child: const Text('Challenge',style: TextStyle(fontSize: 12)),
                                    ),
                                  ],
                                ),
                              );
                            },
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
                        const Text('Find Friends', style: TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _searchCtrl,
                                textInputAction: TextInputAction.search,
                                onSubmitted: (_) => _searchUsers(),
                                onChanged: _searchChanged,
                                decoration: const InputDecoration(
                                  prefixIcon: Icon(Icons.search),
                                  hintText: 'Username / player ID',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            OutlinedButton(
                              onPressed: _searchingUsers ? null : _searchUsers,
                              child: _searchingUsers ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Search'),
                            ),
                          ],
                        ),
                        if (_searchError != null)
                          Row(children: [
                            Expanded(child: Text(_searchError!, style: const TextStyle(fontSize: 13))),
                            TextButton(onPressed: _searchCtrl.text.trim().length < 2 ? null : _searchUsers, child: const Text('Retry')),
                          ]),
                        if (_hasSearchedUsers && !_searchingUsers && _searchResults.isEmpty && _socialStatusNote == null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              'No matching players found.',
                              style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                            ),
                          ),
                        if (_searchResults.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          ..._searchResults.map(
                            (u) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => HumanProfileScreen(
                                    userId: u['id'].toString(),
                                    fallbackUsername: u['username'].toString(),
                                  ),
                                ),
                              ),
                              title: Text(u['username'].toString()),
                              subtitle: Text(u['playerCode'].toString()),
                              trailing: TextButton(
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
                            ),
                          ),
                        ],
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
                  child: ExpansionTile(
                    leading: const Icon(Icons.block),
                    title: const Text('Blocked players'),
                    subtitle: const Text('Unblocking does not restore friendship'),
                    onExpansionChanged: (open) { if (open) unawaited(_loadBlocked()); },
                    children: [
                      if (_loadingBlocked && _blocked.isEmpty)
                        const ListTile(
                          leading: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                          title: Text('Loading blocked players…'),
                        ),
                      if (!_loadingBlocked && _blockedError != null)
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Expanded(child: Text(_blockedError!)),
                              TextButton(onPressed: _loadBlocked, child: const Text('Retry')),
                            ],
                          ),
                        ),
                      if (!_loadingBlocked && _blockedError == null && _blocked.isEmpty)
                        const ListTile(title: Text('No blocked players')),
                      ..._blocked.map((player) => ListTile(
                        title: Text(player['displayName']?.toString() ?? player['username'].toString()),
                        trailing: TextButton(
                          child: const Text('Unblock'),
                          onPressed: () async {
                            try {
                              await ref.read(appStateProvider.notifier).apiClient.deleteJson('/users/${player['id']}/block');
                              await _loadBlocked();
                            } catch (e) {
                              if (mounted) setState(() => _blockedError = '$e');
                            }
                          },
                        ),
                      )),
                    ],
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
            // Challenges tab: Live Friend Challenges (deduped, unexpired only!) + Daily Quests & Achievements
            ListView(
              padding: const EdgeInsets.all(14),
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('Live 1v1 Challenges', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Refresh'),
                      onPressed: _loadSocialData,
                    ),
                  ],
                ),
                if (_loadingSocial && _incomingChallenges.isEmpty && _outgoingChallenges.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                          const SizedBox(width: 10),
                          Text(
                            'Loading challenges…',
                            style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (_socialError != null)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.error_outline, color: AscendraColors.danger),
                      title: Text(_socialError!, style: const TextStyle(fontSize: 12.5)),
                      trailing: TextButton(onPressed: _loadSocialData, child: const Text('Retry')),
                    ),
                  )
                else if (_incomingChallenges.isEmpty && _outgoingChallenges.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        'No active friend challenges right now. Expired challenges are automatically removed.',
                        style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant),
                      ),
                    ),
                  )
                else ...[
                  ..._incomingChallenges.map((ch) {
                    final secs = _remainingSeconds(ch);
                    final ranked = ch['mode'] == 'ranked';
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: _SocialActionsRow(
                          details: Row(children: [
                            CountryFlagWidget(countryCode: ch['countryCode']?.toString() ?? 'UN', width: 18, height: 13),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${ch['displayName'] ?? ch['username']} · ${ch['timeControlLabel']}${ch['rematchOfMatchId'] != null ? ' · Rematch' : ''}',
                                    softWrap: true,
                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                                  ),
                                  Text(
                                    'Incoming • ${ranked ? 'Ranked · Elo may change' : 'Casual'} • ${secs}s left',
                                    style: TextStyle(fontSize: 12.5, color: secs <= 8 ? AscendraColors.warning : Theme.of(context).colorScheme.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                          ]),
                          actions: [
                            TextButton(
                              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                              onPressed: () => _respondChallenge(ch, false, presets),
                              child: const Text('Decline', style: TextStyle(fontSize: 12)),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                backgroundColor: Theme.of(context).colorScheme.primary,
                                foregroundColor: Theme.of(context).colorScheme.onPrimary,
                              ),
                              onPressed: () => _respondChallenge(ch, true, presets),
                              child: Text(ranked ? 'Accept rated' : 'Accept',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                  ..._outgoingChallenges.map((ch) {
                    final secs = _remainingSeconds(ch);
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: _SocialActionsRow(
                          details: Row(children: [
                            const Icon(Icons.schedule, size: 17, color: AscendraColors.gold),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${ch['rematchOfMatchId'] != null ? 'Rematch' : 'Sent'} to ${ch['username']} · ${ch['timeControlLabel']}',
                                    softWrap: true,
                                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                                  ),
                                  Text('Waiting • ${ch['mode'] == 'ranked' ? 'Ranked' : 'Casual'} • ${secs}s left', style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                                ],
                              ),
                            ),
                          ]),
                          actions: [
                            TextButton(
                              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                              onPressed: () => _respondChallenge(ch, false, presets),
                              child: const Text('Cancel', style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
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
            ListView(
              padding: const EdgeInsets.all(14),
              children: [
                if (app.isGuest)
                  const Card(child: Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('Sign in to receive online alerts.'),
                  ))
                else if (_loadingNotifications || (!_hasLoadedNotifications && _notificationsError == null))
                  const Card(child: Padding(
                    padding: EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Loading alerts…'),
                        SizedBox(height: 8),
                        LinearProgressIndicator(semanticsLabel: 'Loading alerts'),
                      ],
                    ),
                  ))
                else if (_notificationsError != null)
                  Card(child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_notificationsError!),
                        if (_hasLoadedNotifications)
                          const Text('Showing previously loaded alerts.'),
                        TextButton(
                          onPressed: () => _loadNotifications(),
                          child: const Text('Retry alerts'),
                        ),
                      ],
                    ),
                  ))
                else if (_serverNotifications.isEmpty && app.notifications.isEmpty)
                  const Card(child: Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('No alerts yet.'),
                  )),
                for (final notice in _serverNotifications)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: const Icon(Icons.notifications_outlined, color: AscendraColors.gold),
                      title: Text('${notice['title'] ?? ''}: ${notice['body'] ?? ''}', style: const TextStyle(fontSize: 13)),
                    ),
                  ),
                for (final notice in app.notifications)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: const Icon(Icons.notifications_outlined, color: AscendraColors.gold),
                      title: Text(notice, style: const TextStyle(fontSize: 13)),
                    ),
                  ),
              ],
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
          FormFieldCaption(label: 'Reported User UUID', child: TextField(
            controller: _userIdCtrl,
            decoration: const InputDecoration(),
          )),
          const SizedBox(height: 8),
          FormFieldCaption(label: 'Category', child: DropdownButtonFormField<String>(
            isExpanded: true,
            itemHeight: null,
            initialValue: _category,
            decoration: const InputDecoration(),
            items: const [
              DropdownMenuItem(value: 'engine_assistance', child: Text('Engine Assistance')),
              DropdownMenuItem(value: 'collusion', child: Text('Collusion / Match Fixing')),
              DropdownMenuItem(value: 'sandbagging', child: Text('Sandbagging')),
              DropdownMenuItem(value: 'abuse', child: Text('Abuse')),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _category = v);
            },
          )),
          const SizedBox(height: 8),
          FormFieldCaption(label: 'Evidence / Details', child: TextField(
            controller: _detailsCtrl,
            maxLines: 3,
            decoration: const InputDecoration(),
          )),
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
          FormFieldCaption(label: 'Sanction UUID', child: TextField(
            controller: _sanctionIdCtrl,
            decoration: const InputDecoration(),
          )),
          const SizedBox(height: 8),
          FormFieldCaption(label: 'Appeal Statement (min 10 chars)', child: TextField(
            controller: _appealCtrl,
            maxLines: 3,
            decoration: const InputDecoration(),
          )),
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

/// Long social names and multiple actions should never compete for the same
/// narrow row. Reflow the controls beneath the full identity on small screens.
class _SocialActionsRow extends StatelessWidget {
  final Widget details;
  final List<Widget> actions;
  const _SocialActionsRow({required this.details, required this.actions});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final buttons = Wrap(alignment: WrapAlignment.end,spacing: 6,runSpacing: 4,children: actions);
    if (constraints.maxWidth / scale < 280) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        details, const SizedBox(height: 6), buttons,
      ]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(child: details), const SizedBox(width: 8), buttons,
    ]);
  });
}
