import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../data/network/realtime_coordinator.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/models/game_history_entry.dart';
import '../history/game_history_body.dart';
import '../../domain/relics/relic_system.dart';
import '../../shared/widgets/ascendra_backdrop.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../state/app_state.dart';
import '../campaign/bot_picker_screen.dart';
import '../online/online_gameplay_screen.dart';
import '../online/private_room_screen.dart';
import '../play/play_setup_screens.dart';
import '../profile/human_profile_screen.dart';
import '../profile/ratings_stats_screen.dart';
import '../../shared/widgets/overall_rating_card.dart';
import '../review/review_screen.dart';

/// Home Screen — redesigned around the Chess.com mobile reference structure with
/// Ascendra's blue-dark identity.
/// Strict scope: NO Daily Puzzle, Lessons, Coach, Streaks, Clubs, Ads, or repeated Play menus.
class HomeScreen extends ConsumerStatefulWidget {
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
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  List<Map<String, dynamic>> _friends = const [];
  bool _loadingFriends = true;
  int _friendsRequest = 0;
  String? _friendsOwner;
  String? _friendsError;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadFriends);
  }

  Future<void> _loadFriends() async {
    if (!mounted) return;
    final notifier = ref.read(appStateProvider.notifier);
    final owner = notifier.localOwnerKey;
    final api = notifier.apiClient;
    final request = ++_friendsRequest;
    final guest = ref.read(appStateProvider).isGuest;
    setState(() {
      if (_friendsOwner != owner) _friends = const [];
      _friendsOwner = owner;
      _loadingFriends = true;
      _friendsError = null;
    });
    bool current() => mounted && request == _friendsRequest && notifier.localOwnerKey == owner;
    if (guest) {
      setState(() {
        _friends = const [];
        _loadingFriends = false;
      });
      return;
    }
    try {
      final tok = await api.loadToken();
      if (!current()) return;
      if (tok == null || tok.isEmpty) {
        setState(() {
          _loadingFriends = false;
          _friends = const [];
          if (!guest) _friendsError = 'Session unavailable. Sign in again.';
        });
        return;
      }
      final res = await api.getJson('/friends');
      if (!current()) return;
      final list = (res['friends'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
      widget.realtime?.seedPresenceFromList(list);
      setState(() {
        _friends = list;
        _loadingFriends = false;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loadingFriends = false;
        _friendsError = 'Could not load friends.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(appStateProvider, (previous, next) {
      if (_friendsOwner != ref.read(appStateProvider.notifier).localOwnerKey || previous?.isGuest != next.isGuest) _loadFriends();
    });
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final api = ref.read(appStateProvider.notifier).apiClient;
    final bots = boot.config.bots;
    final currentIdx = app.currentCampaignIndex(bots);
    final nextBot = bots[currentIdx.clamp(0, bots.length - 1)];
    final relic = RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers);
    final cleared = app.clearedCampaignCount(bots);
    final latestGame = app.matchHistory.isNotEmpty ? app.matchHistory.first : null;
    final latestEntry = latestGame == null ? null : GameHistoryEntry.local(latestGame, username: app.username, displayName: app.displayName);
    final scheme = Theme.of(context).colorScheme;
    final avUrl = app.isGuest ? null : api.avatarUrlForUser(api.authenticatedUserId, api.cachedAvatarVersion, thumb: true);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        leadingWidth: 54,
        leading: Padding(
          padding: const EdgeInsets.only(left: 10),
          child: Semantics(
            button: true,
            label: 'Open profile',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: widget.onOpenProfile,
              child: Center(
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    PlayerAvatarWidget(
                      resolver: boot.resolver,
                      armyId: app.cosmetics.avatarArmyId,
                      pieceColor: app.cosmetics.avatarPieceColor,
                      pieceRole: app.cosmetics.avatarPieceRole,
                      frameColor: AscendraColors.gold,
                      size: 34,
                      avatarUrl: avUrl,
                    ),
                    Positioned(
                      right: -4,
                      bottom: -3,
                      child: RelicBadgeWidget(tier: relic, size: 15),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AscendraLogoMark(size: 22),
            const SizedBox(width: 6),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text('Ascendra', style: AscendraTheme.serifStyle(context, fontSize: 20)),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Friends',
            onPressed: widget.onOpenSocial,
            icon: const Icon(Icons.groups_outlined, size: 22),
          ),
          IconButton(
            tooltip: 'Notifications',
            onPressed: widget.onOpenSocial,
            icon: Badge(
              isLabelVisible: app.notifications.isNotEmpty,
              label: Text('${app.notifications.length}'),
              child: const Icon(Icons.notifications_outlined, size: 22),
            ),
          ),
        ],
      ),
      body: LobbyBackground(
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  await ref.read(appStateProvider.notifier).refreshServerProfile();
                  await _loadFriends();
                  await widget.realtime?.reconcileState();
                },
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                  children: [
                    // Live presence / error banner (only shown when signed in and disconnected with an error)
                    if (widget.realtime != null)
                      ListenableBuilder(
                        listenable: widget.realtime!,
                        builder: (context, _) {
                          final rt = widget.realtime!;
                          final err = rt.lastError;
                          if (app.isGuest || rt.connected || err == null) return const SizedBox.shrink();
                          return Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: scheme.surface,
                              borderRadius: BorderRadius.circular(AscendraRadii.md),
                              border: Border.all(
                                color: (rt.authRejected ? AscendraColors.danger : AscendraColors.warning)
                                    .withValues(alpha: 0.7),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  rt.authRejected ? Icons.lock_outline : Icons.wifi_off,
                                  size: 16,
                                  color: rt.authRejected ? AscendraColors.danger : AscendraColors.warning,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    rt.authRejected ? err : 'Offline — $err',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () {
                                    if (rt.authRejected) {
                                      widget.onOpenProfile();
                                    } else {
                                      rt.setForeground(true);
                                    }
                                  },
                                  child: Text(rt.authRejected ? 'Sign In' : 'Retry', style: const TextStyle(fontSize: 12)),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    // Active-game recovery strip (only for eligible >=10 min games)
                    if (widget.realtime != null)
                      ListenableBuilder(
                        listenable: widget.realtime!,
                        builder: (context, _) {
                          final m = widget.realtime!.recoverableMatch;
                          final initSec = (m?['initialSeconds'] as num?)?.toInt() ?? 0;
                          if (m == null || initSec < 600) return const SizedBox.shrink();
                          final parts = m['participants'] as Map?;
                          final opp = (parts?['black'] is Map ? parts!['black'] : parts?['white']) as Map?;
                          final oppName = opp?['displayName']?.toString() ?? opp?['username']?.toString() ?? 'Opponent';
                          final tcLabel = m['timeControlLabel']?.toString() ?? '${initSec ~/ 60}+0';
                          return Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: scheme.surface,
                              borderRadius: BorderRadius.circular(AscendraRadii.lg),
                              border: Border.all(color: AscendraColors.success.withValues(alpha: 0.7)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.play_circle_outline_rounded, color: AscendraColors.success, size: 22),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text('Continue Game', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                                      Text('vs $oppName • $tcLabel', style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                                    ],
                                  ),
                                ),
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(minimumSize: const Size(74, 38), padding: const EdgeInsets.symmetric(horizontal: 12)),
                                  onPressed: widget.realtime!.openRecoverableMatch,
                                  child: const Text('Resume', style: TextStyle(fontSize: 13)),
                                ),
                              ],
                            ),
                          );
                        },
                      ),

                    // Compact horizontal highlight cards: Play Bots, Kingdom Progression, Latest Game Review
                    SizedBox(
                      height: 128,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _HighlightCard(
                            width: 152,
                            icon: Icons.smart_toy_rounded,
                            iconColor: scheme.primary,
                            eyebrow: 'PRACTICE',
                            title: 'Play Bots',
                            subtitle: '27 Kings & AI',
                            actionLabel: 'Choose Bot',
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const BotPickerScreen()),
                            ),
                          ),
                          const SizedBox(width: 10),
                          _HighlightCard(
                            width: 162,
                            icon: Icons.workspace_premium_rounded,
                            iconColor: AscendraColors.gold,
                            eyebrow: 'KINGDOMS · $cleared/27',
                            title: nextBot.kingName,
                            subtitle: '${nextBot.targetElo} Elo',
                            actionLabel: 'Continue',
                            onTap: () => widget.onOpenKingdoms(),
                          ),
                          const SizedBox(width: 10),
                          _HighlightCard(
                            width: 160,
                            icon: Icons.analytics_rounded,
                            iconColor: AscendraColors.success,
                            eyebrow: 'GAME REVIEW',
                            title: latestEntry == null ? 'No games yet' : (latestEntry.relativeResult == 'win' ? 'Victory' : (latestEntry.relativeResult == 'loss' ? 'Defeat' : latestEntry.relativeResult == 'draw' ? 'Draw' : latestEntry.score)),
                            subtitle: latestGame == null ? 'Play to review' : latestGame.mode,
                            actionLabel: latestGame == null ? 'History' : 'Review',
                            onTap: () {
                              if (latestGame == null) {
                                Navigator.push(context, MaterialPageRoute(builder: (_) => const GameHistoryScreen()));
                              } else {
                                Navigator.push(context, MaterialPageRoute(builder: (_) => GameReviewScreen(match: latestGame, playerSide: latestEntry?.playerSide)));
                              }
                            },
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),
                    _SectionHeader(title: 'Competitive ratings', actionText: 'View history',
                      onAction: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const RatingsStatsScreen()))),
                    const SizedBox(height: 8),
                    CompetitiveRatingGrid(ratings: app.ratings, peaks: app.highestRatings,
                      onCategory: (category) => Navigator.push(context, MaterialPageRoute(builder: (_) => RatingsStatsScreen(initialCategory: category)))),
                    const SizedBox(height: 18),
                    // Friends row with live presence
                    _SectionHeader(
                      title: 'Friends',
                      actionText: 'View All',
                      onAction: widget.onOpenSocial,
                    ),
                    const SizedBox(height: 8),
                    if (_loadingFriends && _friends.isEmpty)
                      Card(
                        child: ListTile(
                          dense: true,
                          leading: const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          title: Text(
                            'Loading friends…',
                            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                          ),
                        ),
                      )
                    else if (_friendsError != null)
                      Card(
                        child: ListTile(
                          dense: true,
                          leading: const Icon(Icons.error_outline, color: AscendraColors.danger),
                          title: Text(_friendsError!, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          trailing: TextButton(onPressed: _loadFriends, child: const Text('Retry')),
                        ),
                      )
                    else if (_friends.isEmpty)
                      Card(
                        child: ListTile(
                          dense: true,
                          leading: Icon(Icons.group_add_outlined, color: scheme.primary),
                          title: Text(app.isGuest ? 'Sign in to play with friends' : 'Add friends to play live 1v1', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                          trailing: TextButton(onPressed: widget.onOpenSocial, child: const Text('Find')),
                        ),
                      )
                    else
                      SizedBox(
                        height: 86,
                        child: widget.realtime == null
                            ? _buildFriendsStrip(api)
                            : ListenableBuilder(listenable: widget.realtime!, builder: (_, _) => _buildFriendsStrip(api)),
                      ),

                    const SizedBox(height: 18),
                    // Recent games list
                    _SectionHeader(
                      title: 'Recent Games',
                      actionText: 'View All',
                      onAction: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GameHistoryScreen())),
                    ),
                    const SizedBox(height: 8),
                    if (app.matchHistory.isEmpty)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(
                            app.isGuest ? 'No completed games saved on this device yet. Tap Play to start.'
                                : 'No games saved on this device yet. Open View All to check your account history.',
                            style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                          ),
                        ),
                      )
                    else
                      Card(
                        child: Column(
                          children: [
                            for (int i = 0; i < app.matchHistory.take(4).length; i++) ...[
                              () {
                                final m = app.matchHistory[i];
                                final entry = GameHistoryEntry.local(m, username: app.username, displayName: app.displayName);
                                final isWin = entry.relativeResult == 'win';
                                final isLoss = entry.relativeResult == 'loss';
                                final badgeColor = isWin
                                    ? AscendraColors.success
                                    : (isLoss ? AscendraColors.danger : scheme.onSurfaceVariant);
                                final badgeText = isWin ? 'W' : (isLoss ? 'L' : entry.relativeResult == 'draw' ? 'D' : '–');
                                return ListTile(
                                  dense: true,
                                  leading: Container(
                                    width: 28,
                                    height: 28,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: badgeColor.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      badgeText,
                                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5, color: badgeColor),
                                    ),
                                  ),
                                  title: Text(
                                    '${m.whiteName} vs ${m.blackName}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                                  ),
                                  subtitle: Text(
                                    [m.mode, entry.timeControl, entry.score, '${entry.fullMoves} moves'].whereType<String>().join(' • '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                                  ),
                                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GameHistoryDetail(
                                    entry: entry,
                                    owner: ref.read(appStateProvider.notifier).localOwnerKey,
                                    onReview: (review) => Navigator.push(context, MaterialPageRoute(builder: (_) => GameReviewScreen(match: review.match, playerSide: review.playerSide))),
                                  ))),
                                  trailing: TextButton(
                                    onPressed: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(builder: (_) => GameReviewScreen(match: m, playerSide: entry.playerSide)),
                                    ),
                                    child: const Text('Review', style: TextStyle(fontSize: 12)),
                                  ),
                                );
                              }(),
                              if (i < app.matchHistory.take(4).length - 1) const Divider(height: 1),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            // Large, clearly visible primary Play button anchored above bottom nav
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.sports_esports_rounded, size: 22),
                  label: const Text('Play', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  onPressed: widget.onOpenPlay,
                ),
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _buildFriendsStrip(dynamic api) {
    final scheme = Theme.of(context).colorScheme;
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: _friends.length,
      separatorBuilder: (_, _) => const SizedBox(width: 10),
      itemBuilder: (_, idx) {
        final f = _friends[idx];
        final uid = f['id']?.toString() ?? '';
        final uname = f['username']?.toString() ?? 'Friend';
        final cc = f['countryCode']?.toString() ?? 'UN';
        final avUrl = api.resolveAbsoluteUrl(f['avatarUrl']?.toString());
        final presence = widget.realtime?.presenceFor(
              uid,
              fallbackOnline: f['online'] == true,
              fallbackStatus: f['presenceStatus']?.toString(),
            ) ??
            PresenceInfo.fromMap(f);
        final dotColor = presence.status == 'in_game'
            ? AscendraColors.gold
            : (presence.online ? AscendraColors.success : scheme.onSurfaceVariant);

        return InkWell(
          borderRadius: BorderRadius.circular(AscendraRadii.md),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => HumanProfileScreen(userId: uid, fallbackUsername: uname)),
          ),
          child: SizedBox(
            width: 72,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: scheme.surfaceContainerHighest,
                      child: avUrl != null
                          ? ClipOval(
                              child: Image.network(
                                avUrl,
                                width: 44,
                                height: 44,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => const Icon(Icons.person, size: 20),
                              ),
                            )
                          : const Icon(Icons.person, size: 20),
                    ),
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                          border: Border.all(color: scheme.surface, width: 2),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CountryFlagWidget(countryCode: cc, width: 13, height: 9),
                    const SizedBox(width: 3),
                    Flexible(
                      child: Text(
                        uname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// New Game (Play) screen matching the Chess.com mobile New Game structure.
class PlayModeScreen extends ConsumerStatefulWidget {
  final RealtimeCoordinator? realtime;
  const PlayModeScreen({super.key, this.realtime});

  @override
  ConsumerState<PlayModeScreen> createState() => _PlayModeScreenState();
}

class _PlayModeScreenState extends ConsumerState<PlayModeScreen> {
  bool _humanOnly = false;
  bool _matchOptionsReady = false;

  @override
  void initState() {
    super.initState();
    _loadMatchOptions();
  }

  Future<void> _loadMatchOptions() async {
    try {
      final saved = await ref.read(bootstrapProvider).prefs.getHumanOnly();
      if (mounted) setState(() => _humanOnly = saved);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not load match options. Try again.')));
    } finally {
      if (mounted) setState(() => _matchOptionsReady = true);
    }
  }

  Future<void> _changeHumanOnly(bool value) async {
    final previous = _humanOnly;
    setState(() { _humanOnly = value; _matchOptionsReady = false; });
    try {
      await ref.read(bootstrapProvider).prefs.setHumanOnly(value);
    } catch (_) {
      if (mounted) {
        setState(() => _humanOnly = previous);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not save match options. Try again.')));
      }
    } finally {
      if (mounted) setState(() => _matchOptionsReady = true);
    }
  }

  Future<void> _showMatchOptions() async {
    final choice = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Match options'),
        content: const Text('Choose human opponents only, or allow automatic matchmaking.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true),
            child: Text(_humanOnly ? 'Human only ✓' : 'Human only')),
          FilledButton(onPressed: () => Navigator.pop(context, false),
            child: Text(!_humanOnly ? 'Automatic ✓' : 'Automatic')),
        ],
      ),
    );
    if (choice != null && mounted && choice != _humanOnly) await _changeHumanOnly(choice);
  }

  void _startOnline(BuildContext context, TimeControlPreset tc, String mode) {
    ref.read(appStateProvider.notifier).setOnlinePreferences(mode: mode, timeControlLabel: tc.label);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OnlineGameplayScreen(
          mode: mode,
          timeControl: tc,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final presets = boot.config.timeControls;
    final selectedTc = presets.where((t) => t.label == app.lastOnlineTimeControlLabel).firstOrNull ??
        presets.where((t) => t.label == '5+0').firstOrNull ??
        presets.first;
    final mode = app.lastOnlineMode == 'casual' ? 'casual' : 'ranked';
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('New Game'), actions: [
        IconButton(
          tooltip: _humanOnly ? 'Match options · Human only' : 'Match options',
          icon: Icon(_humanOnly ? Icons.person_outline : Icons.tune),
          onPressed: _matchOptionsReady ? _showMatchOptions : null,
        ),
      ]),
      body: LobbyBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
            children: [
            // Selected Time Control button
            Material(
              color: Theme.of(context).cardTheme.color,
              borderRadius: BorderRadius.circular(AscendraRadii.lg),
              child: InkWell(
                borderRadius: BorderRadius.circular(AscendraRadii.lg),
                onTap: () async {
                  final picked = await Navigator.push<TimeControlPreset>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => TimeControlSelectionScreen(presets: presets, selected: selectedTc),
                    ),
                  );
                  if (picked != null) {
                    ref.read(appStateProvider.notifier).setOnlinePreferences(mode: mode, timeControlLabel: picked.label);
                  }
                },
                child: Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AscendraRadii.lg),
                    border: Border.all(color: scheme.outline),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        selectedTc.category == TimeCategory.bullet
                            ? Icons.flash_on_rounded
                            : selectedTc.category == TimeCategory.blitz
                                ? Icons.bolt_rounded
                                : Icons.timer_outlined,
                        color: AscendraColors.gold,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          selectedTc.incrementSeconds == 0
                              ? '${selectedTc.initialSeconds ~/ 60} min (${selectedTc.category.name[0].toUpperCase()}${selectedTc.category.name.substring(1)})'
                              : '${selectedTc.label} (${selectedTc.category.name[0].toUpperCase()}${selectedTc.category.name.substring(1)})',
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: ChoiceChip(
                    label: const Center(child: Text('Ranked')),
                    selected: mode == 'ranked',
                    onSelected: (_) => ref
                        .read(appStateProvider.notifier)
                        .setOnlinePreferences(mode: 'ranked', timeControlLabel: selectedTc.label),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    label: const Center(child: Text('Casual')),
                    selected: mode == 'casual',
                    onSelected: (_) => ref
                        .read(appStateProvider.notifier)
                        .setOnlinePreferences(mode: 'casual', timeControlLabel: selectedTc.label),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 48,
              child: ElevatedButton(
                onPressed: _matchOptionsReady ? () => _startOnline(context, selectedTc, mode) : null,
                child: const Text('Start Game', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(height: 10),
            _ModeButton(
              icon: Icons.group_outlined,
              label: 'Play a Friend',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => PlayFriendScreen(realtime: widget.realtime)),
              ),
            ),
            const SizedBox(height: 6),
            _ModeButton(
              icon: Icons.smart_toy_outlined,
              label: 'Play Bots',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const BotPickerScreen()),
              ),
            ),
            const SizedBox(height: 6),
            _ModeButton(
              icon: Icons.meeting_room_outlined,
              label: 'Private Room',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => PrivateRoomScreen(initialTimeControl: selectedTc)),
              ),
            ),
            const SizedBox(height: 6),
            _ModeButton(
              icon: Icons.smartphone_rounded,
              label: 'Pass & Play',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PassAndPlaySetupScreen()),
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

/// Mixin allowing child screens to switch bottom navigation tabs cleanly.
abstract class MainShellControllerMixin<T extends StatefulWidget> extends State<T> {
  void selectTab(int index);
}

class _HighlightCard extends StatelessWidget {
  final double width;
  final IconData icon;
  final Color iconColor;
  final String eyebrow;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onTap;

  const _HighlightCard({
    required this.width,
    required this.icon,
    required this.iconColor,
    required this.eyebrow,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: Material(
        color: Theme.of(context).cardTheme.color,
        borderRadius: BorderRadius.circular(AscendraRadii.lg),
        child: InkWell(
          borderRadius: BorderRadius.circular(AscendraRadii.lg),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AscendraRadii.lg),
              border: Border.all(color: scheme.outline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 18, color: iconColor),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        eyebrow,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: scheme.onSurfaceVariant, letterSpacing: 0.5),
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant)),
                const SizedBox(height: 8),
                Text(actionLabel, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.primary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final String actionText;
  final VoidCallback onAction;

  const _SectionHeader({required this.title, required this.actionText, required this.onAction});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800))),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 34), padding: const EdgeInsets.symmetric(horizontal: 8)),
          onPressed: onAction,
          child: Text(actionText, style: const TextStyle(fontSize: 12.5)),
        ),
      ],
    );
  }
}

class _ModeButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ModeButton({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(AscendraRadii.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AscendraRadii.lg),
        onTap: onTap,
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AscendraRadii.lg),
            border: Border.all(color: scheme.outline),
          ),
          child: Row(
            children: [
              Icon(icon, color: scheme.primary, size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Text(label, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
              ),
              Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
