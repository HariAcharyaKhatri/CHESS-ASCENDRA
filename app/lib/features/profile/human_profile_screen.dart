import 'dart:async';
import '../../data/network/realtime_coordinator.dart';
import '../../shared/widgets/overall_rating_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../shared/widgets/square_avatar.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/models/game_history_entry.dart';
import '../../domain/models/country_catalog.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../shared/widgets/friend_challenge_mode.dart';
import '../../state/app_state.dart';
import '../online/online_gameplay_screen.dart';
import '../history/game_history_body.dart';
import '../play/play_setup_screens.dart';
import '../social/social_screens.dart';
import 'ratings_stats_screen.dart';

/// Public human player profile viewer respecting server-enforced privacy settings.
class HumanProfileScreen extends ConsumerStatefulWidget {
  final String userId;
  final String? fallbackUsername;

  const HumanProfileScreen({
    super.key,
    required this.userId,
    this.fallbackUsername,
  });

  @override
  ConsumerState<HumanProfileScreen> createState() => _HumanProfileScreenState();
}

class _HumanProfileScreenState extends ConsumerState<HumanProfileScreen> {
  Map<String, dynamic>? _profile;
  List<Map<String, dynamic>> _matches = [];
  bool _loading = true;
  bool _matchesLoading = false;
  String? _error;
  String? _matchesError;
  int _request = 0;
  String? _owner;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  @override
  void didUpdateWidget(covariant HumanProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId) _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final notifier = ref.read(appStateProvider.notifier);
    final owner = notifier.localOwnerKey;
    final userId = widget.userId;
    final request = ++_request;
    _owner = owner;
    setState(() {
      _loading = true;
      _error = null;
      _matchesError = null;
      _matchesLoading = false;
      _profile = null;
      _matches = [];
    });
    bool current() => mounted && request == _request &&
        notifier.localOwnerKey == owner && widget.userId == userId;
    final api = notifier.apiClient;
    try {
      final p = await api.getJson('/profiles/$userId');
      if (!current()) return;
      setState(() {
        _profile = p;
        _loading = false;
        _matchesLoading = p['canViewRecentGames'] == true;
      });
      if (p['canViewRecentGames'] == true) {
        unawaited(_loadMatches(userId, owner, request));
      }
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loading = false;
        _error = 'Could not load player profile.';
      });
    }
  }

  Future<void> _loadMatches(String userId, String owner, int request) async {
    final notifier = ref.read(appStateProvider.notifier);
    bool current() => mounted && request == _request &&
        notifier.localOwnerKey == owner && widget.userId == userId;
    if (!current()) return;
    setState(() { _matchesLoading = true; _matchesError = null; });
    try {
      final mh = await notifier.apiClient.getJson('/profiles/${Uri.encodeComponent(userId)}/matches?page=1&limit=4&historyOnly=true');
      if (!current()) return;
      setState(() {
        _matches = (mh['matches'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
        _matchesLoading = false;
      });
    } catch (_) {
      if (!current()) return;
      setState(() { _matchesLoading = false; _matchesError = 'Could not load recent games.'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(appStateProvider, (_, _) {
      if (_owner != ref.read(appStateProvider.notifier).localOwnerKey) _load();
    });
    final p = _profile;
    final profileMap = p?['profile'] as Map<String, dynamic>?;
    final ratings = p?['ratings'] as Map<String, dynamic>?;
    final categoryRatings = p?['ratingSystem'] == 'category_v2';
    final ratingValues = <String, num>{
      for (final key in categoryRatings ? competitiveCategories : ['overall'])
        if (ratings?[key] is Map && (ratings?[key] as Map)['rating'] is num)
          key: (ratings?[key] as Map)['rating'] as num,
    };
    final record = p?['onlineStats'];
    final prog = p?['onlineProgression'] as Map<String, dynamic>?;
    final country = CountryInfo.byCode(profileMap?['countryCode']?.toString());
    final displayName = profileMap?['displayName']?.toString() ??
        p?['username']?.toString() ??
        widget.fallbackUsername ??
        'Player';
    final online = p?['online'] == true;
    final presenceStatus = p?['presenceStatus']?.toString() ?? (online ? 'online' : 'offline');
    final isSelf = ref.read(appStateProvider.notifier).apiClient.authenticatedUserId == widget.userId;
    final isFriend = p?['isFriend'] == true;
    final isPending = p?['hasPendingRequest'] == true;
    final isBlocked = p?['isBlocked'] == true;
    final api = ref.read(appStateProvider.notifier).apiClient;
    final avUrl = api.participantAvatarUrl(userId: widget.userId,
      avatarUrl: p?['avatarUrl']?.toString() ?? profileMap?['avatarUrl']?.toString(),
      avatarVersion: (p?['avatarVersion'] as num?)?.toInt() ?? (profileMap?['avatarVersion'] as num?)?.toInt(),
      isCurrentPlayer: isSelf, thumb: false);

    return Scaffold(
      appBar: AppBar(title: Text(displayName)),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AscendraColors.gold))
          : _error != null && p == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.error_outline, color: AscendraColors.danger, size: 32),
                            const SizedBox(height: 10),
                            Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13)),
                            const SizedBox(height: 12),
                            ElevatedButton(onPressed: _load, child: const Text('Retry')),
                          ],
                        ),
                      ),
                    ),
                  ),
                )
              : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        SquareAvatar(
                          radius: 28,
                          backgroundColor: AscendraColors.gold.withValues(alpha: 0.16),
                          child: avUrl != null
                              ? ClipRRect(borderRadius: BorderRadius.circular(4),
                                  child: Image.network(
                                    avUrl,
                                    width: 56,
                                    height: 56,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => CountryFlagWidget(countryCode: country.code, countryName: country.name, width: 30, height: 22),
                                  ),
                                )
                              : CountryFlagWidget(countryCode: country.code, countryName: country.name, width: 30, height: 22),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      displayName,
                                      softWrap: true,
                                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Icon(
                                    Icons.circle,
                                    size: 10,
                                    color: online ? AscendraColors.success : Colors.grey,
                                  ),
                                ],
                              ),
                              Text(
                                '${p?['playerCode'] ?? ''} • ${country.name} • ${presenceStatus == 'in_game' ? 'In Game' : (online ? 'Online' : 'Offline')}',
                                style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                              ),
                              if (parseServerJoinDate(p?['createdAt']) != null)
                                Text('Joined ${formatAccountJoinDate(parseServerJoinDate(p?['createdAt']))}', style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                              if ((profileMap?['bio']?.toString() ?? p?['bio']?.toString() ?? '').trim().isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    (profileMap?['bio']?.toString() ?? p?['bio']?.toString() ?? '').trim(),
                                    style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurface),
                                  ),
                                ),
                              if ((profileMap?['favoriteOpening']?.toString() ?? '').isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Favorite Opening: ${profileMap!['favoriteOpening']}',
                                    style: const TextStyle(fontSize: 12),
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
                if (!isSelf) ...[
                  Row(
                    children: [
                      if (!isFriend)
                        Expanded(
                          child: ElevatedButton.icon(
                            icon: Icon(isPending ? Icons.schedule : Icons.person_add_outlined, size: 17),
                            label: Text(isPending ? 'Requested' : 'Add Friend'),
                            onPressed: isPending || isBlocked
                                ? null
                                : () async {
                                    try {
                                      await api.postJson('/friends/requests', {'receiverId': widget.userId});
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Friend request sent to $displayName.')),
                                      );
                                      await _load();
                                    } catch (e) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                                      }
                                    }
                                  },
                          ),
                        )
                      else ...[
                        Expanded(
                          child: ElevatedButton.icon(
                            icon: const Icon(Icons.sports_esports_outlined, size: 17),
                            label: const Text('Challenge'),
                            onPressed: () async {
                              final boot = ref.read(bootstrapProvider);
                              final tc = await Navigator.push<TimeControlPreset>(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => TimeControlSelectionScreen(
                                    presets: boot.config.timeControls,
                                    selected: boot.config.timeControls.where((t) => t.label == '5+0').firstOrNull ?? boot.config.timeControls.first,
                                  ),
                                ),
                              );
                              if (tc == null || !context.mounted) return;
                              final challengeMode = await chooseFriendChallengeMode(context);
                              if (challengeMode == null || !context.mounted) return;
                              try {
                                final res = await api.postJson('/friends/${widget.userId}/challenge', {
                                  'timeControlLabel': tc.label,
                                  'initialSeconds': tc.initialSeconds,
                                  'incrementSeconds': tc.incrementSeconds,
                                  'mode': challengeMode,
                                });
                                if (!context.mounted) return;
                                RealtimeCoordinator.current?.outgoingChallengeSent();
                                if (res['match'] is Map && RealtimeCoordinator.current != null) {
                                  RealtimeCoordinator.current!.openAcceptedChallenge(res);
                                } else if (res['match'] is Map) {
                                  final m = Map<String, dynamic>.from(res['match'] as Map);
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => OnlineGameplayScreen(
                                        mode: m['mode'] == 'ranked_online' ? 'ranked' : 'casual',
                                        timeControl: tc,
                                        existingMatchId: m['id']?.toString(),
                                        initialFen: m['currentFen']?.toString(),
                                      ),
                                    ),
                                  );
                                } else {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text('${res['mode'] == 'ranked' ? 'Rated' : 'Casual'} challenge pending for $displayName (${res['timeControlLabel'] ?? tc.label}).')),
                                  );
                                }
                              } catch (e) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                                }
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () async {
                            try {
                              await api.deleteJson('/friends/${widget.userId}');
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Friend removed.')));
                                await _load();
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                              }
                            }
                          },
                          child: const Text('Remove'),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.block, size: 16),
                          label: Text(isBlocked ? 'Unblock' : 'Block'),
                          onPressed: () async {
                            try {
                              if (isBlocked) {
                                await api.deleteJson('/users/${widget.userId}/block');
                              } else {
                                await api.postJson('/users/${widget.userId}/block', {});
                              }
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(isBlocked ? 'Player unblocked.' : 'Player blocked.')));
                                await _load();
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                              }
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.flag_outlined, size: 16),
                          label: const Text('Report'),
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => const FairPlayScreen()),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                CompetitiveRatingGrid(
                  ratings: ratingValues,
                  peaks: {for (final key in competitiveCategories) if ((p?['highestRatings'] as Map?)?[key] is num) key: (p!['highestRatings'] as Map)[key] as num},
                  onCategory: (category) => Navigator.push(context, MaterialPageRoute(builder: (_) => RatingsStatsScreen(userId: widget.userId, initialCategory: category))),
                ),
                OnlineRecordCard(
                  stats: {if (record is Map) for (final e in record.entries) if (e.value is num) e.key.toString(): (e.value as num).toInt()},
                  byCategory: readStatsByCategory(p?['onlineStatsByCategory']),
                  bySide: readStatsBySide(p?['sideStats']),
                  legacyUnverifiedGames: (p?['legacyUnverifiedGames'] as num?)?.toInt() ?? 0,
                ),

                if (prog != null) ...[
                  const SizedBox(height: 10),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Verified Online Record', style: TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          Text(
                            'Games: ${prog['verifiedRankedGames'] ?? 0} • Wins: ${prog['verifiedRankedWins'] ?? 0} • Draws: ${prog['draws'] ?? 0} • Losses: ${prog['losses'] ?? 0}',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(children: [
                  const Expanded(child: Text('Recent Games', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14))),
                  if (p?['canViewRecentGames'] == true)
                    TextButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => Scaffold(
                      appBar: AppBar(title: Text('$displayName · Game History')),
                      body: GameHistoryBody(publicUserId: widget.userId),
                    ))), child: const Text('See more')),
                ]),
                const SizedBox(height: 6),
                if (p?['canViewRecentGames'] == false)
                  Text('This player keeps recent games private.', style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant))
                else if (p?['canViewRecentGames'] != true)
                  Text('Recent games unavailable.', style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant))
                else if (_matchesLoading)
                  Semantics(label: 'Loading recent games', child: const LinearProgressIndicator())
                else if (_matchesError != null)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.error_outline, color: AscendraColors.danger),
                      title: Text(_matchesError!, style: const TextStyle(fontSize: 12.5)),
                      trailing: TextButton(onPressed: () => _loadMatches(widget.userId, _owner!, _request), child: const Text('Retry')),
                    ),
                  )
                else if (_matches.isEmpty)
                  Text('No completed public games yet.', style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant))
                else
                  ..._matches.map((m) {
                    final entry = GameHistoryEntry.fromServer(m, widget.userId);
                    final owner = _owner;
                    if (entry == null || owner == null) return const SizedBox.shrink();
                    return Column(children: [
                      CompactGameHistoryRow(
                        key: ValueKey('public-history-${entry.match.id}'),
                        entry: entry, owner: owner, isOwn: isSelf,
                        onTap: () {
                          if (owner != ref.read(appStateProvider.notifier).localOwnerKey) return;
                          Navigator.push(context, MaterialPageRoute(builder: (_) =>
                            GameReplayScreen(entry: entry, owner: owner, isOwn: isSelf, startAtEnd: true)));
                        },
                      ),
                      const Divider(height: 1),
                    ]);
                  }),
              ],
            ),
    );
  }
}
