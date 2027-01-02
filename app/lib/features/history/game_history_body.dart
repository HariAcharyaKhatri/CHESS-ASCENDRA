import 'dart:async';

import 'package:dartchess/dartchess.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../shared/widgets/square_avatar.dart';

import '../../domain/models/game_history_entry.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/models/local_bot_roster.dart';
import '../../shared/widgets/local_bot_portrait.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../shared/widgets/chess_board_widget.dart';
import '../../shared/widgets/move_strip_widget.dart';
import '../../domain/chess/chess_game_controller.dart';
import '../../domain/updates/app_update_service.dart';
import '../../data/network/api_client.dart';
import '../../domain/analysis/game_review_service.dart';
import '../../domain/analysis/review_opening_graph.dart';
import '../../state/app_state.dart';
import '../profile/ai_profile_screen.dart';
import '../profile/human_profile_screen.dart';
import '../profile/settings_theme_picker.dart';
import '../home/home_and_play_screens.dart';
import '../settings/settings_screens.dart';
import '../../domain/relics/relic_system.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/friend_challenge_mode.dart';
import '../online/online_gameplay_screen.dart';
import '../gameplay/gameplay_screen.dart';
import '../review/review_screen.dart';
import '../../shared/widgets/post_game_actions.dart';
import '../../shared/widgets/post_game_result_modal.dart';

typedef OpenHistoryReview = void Function(GameHistoryEntry entry);

class GameHistoryBody extends ConsumerStatefulWidget {
  final OpenHistoryReview? onReview;
  final String? publicUserId;
  const GameHistoryBody({super.key, this.onReview, this.publicUserId});
  @override
  ConsumerState<GameHistoryBody> createState() => _GameHistoryBodyState();
}

class _GameHistoryBodyState extends ConsumerState<GameHistoryBody> {
  static const _pageSize = 50;
  String? _owner;
  int _generation = 0;
  int _reviewRefreshRevision = 0;
  int _localOffset = 0;
  int _serverPage = 1;
  bool _moreLocal = true;
  bool _moreServer = true;
  bool _loading = false;
  bool _scheduled = false;
  String? _error;
  String _result = 'all';
  String _mode = 'all';
  final _local = <GameHistoryEntry>[];
  final _remote = <GameHistoryEntry>[];

  @override
  void initState() {
    super.initState();
    Future.microtask(_reset);
  }

  Future<void> _reset() async {
    if (!mounted) return;
    final owner = ref.read(appStateProvider.notifier).localOwnerKey;
    setState(() {
      _owner = owner;
      _generation++;
      _local.clear();
      _remote.clear();
      _localOffset = 0;
      _serverPage = 1;
      _moreLocal = widget.publicUserId == null;
      _moreServer = true;
      _loading = false;
      _error = null;
    });
    await _loadMore();
  }

  Future<void> _loadMore() async {
    if (!mounted || _loading || (!_moreLocal && !_moreServer)) return;
    final notifier = ref.read(appStateProvider.notifier);
    final owner = notifier.localOwnerKey;
    if (owner != _owner) return;
    final app = ref.read(appStateProvider);
    final boot = ref.read(bootstrapProvider);
    final db = boot.database;
    final botNames = {for (final bot in boot.config.bots) bot.id: bot.kingName};
    final api = notifier.apiClient;
    final generation = _generation;
    bool current() =>
        mounted && _generation == generation && notifier.localOwnerKey == owner;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_moreLocal) {
        try {
          final rows = await db.loadMatches(
            ownerKey: owner,
            limit: _pageSize,
            offset: _localOffset,
          );
          if (!current()) return;
          _local.addAll(
            rows.map(
              (m) => GameHistoryEntry.local(
                m,
                username: app.username,
                displayName: app.displayName,
              ),
            ),
          );
          _localOffset += rows.length;
          _moreLocal = rows.length == _pageSize;
        } catch (_) {
          if (!current()) return;
          _error = 'Saved history could not load. Server games may still be available.';
        }
      }
      if (_moreServer) {
        final token = await api.loadToken();
        if (!current()) return;
        final revision = api.authRevision;
        final uid = api.authenticatedUserId;
        if (token == null || uid == null || owner != 'user:$uid') {
          _moreServer = false;
        } else {
          final target = widget.publicUserId ?? uid;
          final response = await api.getJson(
            '/profiles/${Uri.encodeComponent(target)}/matches?page=$_serverPage&limit=$_pageSize&historyOnly=true',
          );
          if (!current() || !api.isCurrentAuth(token, revision)) return;
          final rows = response['matches'];
          if (rows is! List) {
            throw const FormatException('Invalid server history response');
          }
          _remote.addAll(
            rows
                .whereType<Map>()
                .map(
                  (r) => GameHistoryEntry.fromServer(
                    r,
                    target,
                    botNames: botNames,
                  ),
                )
                .whereType<GameHistoryEntry>(),
          );
          final total = response['total'];
          _moreServer = total is num
              ? _serverPage * _pageSize < total
              : rows.length == _pageSize;
          _serverPage++;
        }
      }
    } catch (_) {
      if (current()) _error = 'Some history could not load. Saved games remain available; retry when connected.';
    } finally {
      if (current()) setState(() => _loading = false);
    }
  }

  bool _matches(GameHistoryEntry entry) {
    if (_result != 'all' && entry.relativeResult != _result) return false;
    final mode = entry.match.mode.toLowerCase();
    return switch (_mode) {
      'campaign' => mode.contains('campaign'),
      'practice' => mode.contains('practice'),
      'online' => mode.contains('online'),
      'local' => mode.contains('pass'),
      _ => true,
    };
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final owner = ref.read(appStateProvider.notifier).localOwnerKey;
    if (_owner != owner && !_scheduled) {
      _scheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        if (mounted) unawaited(_reset());
      });
    }
    // Do not show a previous account's local or server rows during account change.
    final visible = _owner == owner;
    final currentLocal = widget.publicUserId == null && visible
        ? app.matchHistory.map(
            (m) => GameHistoryEntry.local(
              m,
              username: app.username,
              displayName: app.displayName,
            ),
          )
        : const <GameHistoryEntry>[];
    final entries = mergeGameHistory([
      if (visible) ..._local,
      ...currentLocal,
    ], visible ? _remote : const []).where(_matches).toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Wrap(
            spacing: 6, runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final item in const [
                ('all', 'All'), ('win', 'Wins'), ('loss', 'Losses'), ('draw', 'Draws'),
              ])
                ChoiceChip(label: Text(item.$2), selected: _result == item.$1,
                  onSelected: (_) => setState(() => _result = item.$1)),
              PopupMenuButton<String>(
                tooltip: 'Filter game mode',
                initialValue: _mode,
                onSelected: (mode) => setState(() => _mode = mode),
                itemBuilder: (_) => [
                  for (final mode in const [
                    ('all', 'Any Mode'), ('online', 'Online'), ('campaign', 'Campaign'),
                    ('practice', 'Practice'), ('local', 'Pass & Play'),
                  ])
                    PopupMenuItem(value: mode.$1, child: Text(mode.$2)),
                ],
                child: Chip(label: Text(switch (_mode) {
                  'online' => 'Online', 'campaign' => 'Campaign',
                  'practice' => 'Practice', 'local' => 'Pass & Play', _ => 'Any Mode',
                }), avatar: const Icon(Icons.expand_more, size: 18)),
              ),
            ],
          ),
        ),
        Align(alignment: Alignment.centerRight, child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 20, 5),
          child: Text(widget.publicUserId == null ? 'Your accuracy' : 'Accuracy',
            style: TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        )),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _reset,
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
              itemCount: entries.length + 1,
              itemBuilder: (context, index) {
                if (index < entries.length) {
                  final entry = entries[index];
                  return Column(children: [
                    CompactGameHistoryRow(
                      key: ValueKey('history-game-${entry.match.id}'),
                      entry: entry,
                      owner: owner,
                      isOwn: widget.publicUserId == null,
                      refreshRevision: _reviewRefreshRevision,
                      onTap: () async {
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => GameReplayScreen(
                          entry: entry, owner: owner, isOwn: widget.publicUserId == null, startAtEnd: true,
                          onReview: widget.onReview,
                        )));
                        if (mounted) setState(() => _reviewRefreshRevision++);
                      },
                    ),
                    const Divider(height: 1),
                  ]);
                }
                return Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      if (_error != null)
                        Text(_error!, textAlign: TextAlign.center),
                      if (visible && entries.isEmpty && !_loading && _error == null && !_moreLocal && !_moreServer)
                        const Text(
                          'No completed games match the loaded history.',
                        ),
                      if (_loading)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 14),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2.2),
                              ),
                              SizedBox(width: 10),
                              Text('Loading games…'),
                            ],
                          ),
                        ),
                      if (!_loading && (_moreLocal || _moreServer))
                        OutlinedButton(
                          onPressed: _loadMore,
                          child: Text(
                            _error == null
                                ? 'Load more games'
                                : 'Retry / load more',
                          ),
                        ),
                      if (!_loading &&
                          !_moreLocal &&
                          !_moreServer &&
                          entries.isNotEmpty)
                        Text('${entries.length} games shown'),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

(double?, double?)? validatedHistoryAccuracy(GameHistoryEntry entry, Map raw) {
    if (raw['source'] == GameReviewService.dartFallbackSource ||
        raw['accuracyFormulaVersion'] !=
            GameReviewService.accuracyFormulaVersion ||
        raw['positions'] is! List) {
      return null;
    }
    final recordedFen = entry.match.initialFen ?? Chess.initial.fen;
    if (raw['initialFen'] != null && raw['initialFen'] != recordedFen) return null;
    final rows = raw['positions'] as List;
    final moves = entry.match.uciMoves;
    if (moves.isEmpty || rows.length != moves.length) return null;
    final white = <double>[], black = <double>[];
    final fenParts =
        entry.match.initialFen?.split(' ') ?? const <String>[];
    final initialBlack = fenParts.length > 1 && fenParts[1] == 'b';
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final side = (i.isEven != initialBlack) ? 'w' : 'b';
      if (row is! Map ||
          row['playedUci'] != moves[i] ||
          row['side'] != side ||
          row['accuracy'] is! num) {
        return null;
      }
      final accuracy = (row['accuracy'] as num).toDouble();
      if (!accuracy.isFinite || accuracy < 0 || accuracy > 100) return null;
      final input = ReviewAccuracyInput.fromJson(row['accuracyInput']);
      if (input == null || row['depth'] != input.depth ||
          (input.accuracy - accuracy).abs() > 0.11) { return null; }
      (side == 'w' ? white : black).add(input.accuracy);
    }
    final w = GameReviewService.aggregateStandardAccuracy(white);
    final b = GameReviewService.aggregateStandardAccuracy(black);
    bool valid(Object? saved, double? value) => value == null
        ? saved == null
        : saved is num && saved.isFinite && (saved - value).abs() <= 0.11;
    if (!valid(raw['whiteAccuracy'], w) || !valid(raw['blackAccuracy'], b)) {
      return null;
    }
    return (w, b);
  }


/// The same compact row in Home (first four) and the paginated history.
/// No nested profile or Review buttons: tapping anywhere opens the game.
class CompactGameHistoryRow extends ConsumerStatefulWidget {
  final GameHistoryEntry entry;
  final String owner;
  final bool isOwn;
  final VoidCallback onTap;
  final int refreshRevision;
  const CompactGameHistoryRow({
    super.key, required this.entry, required this.owner, required this.onTap,
    this.isOwn = true, this.refreshRevision = 0,
  });

  @override
  ConsumerState<CompactGameHistoryRow> createState() => _CompactGameHistoryRowState();
}

class _CompactGameHistoryRowState extends ConsumerState<CompactGameHistoryRow> {
  double? _localAccuracy;
  int _request = 0;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadLocalAccuracy);
  }

  @override
  void didUpdateWidget(covariant CompactGameHistoryRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.owner != oldWidget.owner || widget.entry.match.id != oldWidget.entry.match.id ||
        widget.entry.playerSide != oldWidget.entry.playerSide ||
        widget.refreshRevision != oldWidget.refreshRevision ||
        widget.entry.playerAccuracy != oldWidget.entry.playerAccuracy ||
        widget.isOwn != oldWidget.isOwn) {
      _loadLocalAccuracy();
    }
  }

  Future<void> _loadLocalAccuracy() async {
    if (!mounted) return;
    final generation = ++_request;
    final owner = widget.owner;
    final entry = widget.entry;
    final notifier = ref.read(appStateProvider.notifier);
    bool current() => mounted && generation == _request && notifier.localOwnerKey == owner;
    if (!current()) return;
    final side = entry.playerSide;
    if (!widget.isOwn || side == null || entry.playerAccuracy != null) {
      setState(() { _localAccuracy = null; _loading = false; });
      return;
    }
    final id = owner.startsWith('user:') ? owner.substring(5) : null;
    final authenticated = notifier.apiClient.authenticatedUserId;
    if ((id == null && owner != 'guest') || (authenticated != null && authenticated != id)) return;
    setState(() { _localAccuracy = null; _loading = true; });
    double? accuracy;
    try {
      final db = ref.read(bootstrapProvider).database;
      final key = 'game-review-v4:${id ?? 'guest'}:${entry.match.id}';
      for (final suffix in [':full', '']) {
        final cache = await db.getJson('$key$suffix');
        if (!current()) return;
        if (cache == null) continue;
        final values = validatedHistoryAccuracy(entry, cache);
        if (values == null) continue;
        accuracy = side == Side.white ? values.$1 : values.$2;
        if (accuracy != null) break;
      }
    } catch (_) { /* Offline/unavailable cache is not an accuracy score. */ }
    if (current()) setState(() { _localAccuracy = accuracy; _loading = false; });
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final player = entry.playerSide;
    final opponent = player?.opposite;
    final scheme = Theme.of(context).colorScheme;
    final notifier = ref.read(appStateProvider.notifier);
    final visible = notifier.localOwnerKey == widget.owner;
    if (!visible) return const SizedBox.shrink();
    final category = entry.timeCategory?.toLowerCase();
    final (icon, categoryColor) = switch (category) {
      'bullet' => (Icons.rocket_launch_outlined, const Color(0xFFE6B54C)),
      'blitz' => (Icons.bolt, const Color(0xFFE6B54C)),
      'rapid' => (Icons.timer_outlined, const Color(0xFF64B985)),
      'classical' => (Icons.hourglass_bottom, const Color(0xFF81B3DF)),
      _ => (Icons.sports_esports_outlined, scheme.onSurfaceVariant),
    };
    final avatar = opponent == null ? null : entry.avatarFor(opponent);
    final url = avatar == null ? null : notifier.apiClient.participantAvatarUrl(
      userId: avatar.id, avatarUrl: avatar.url, avatarVersion: avatar.version, isAi: avatar.isAi,
    );
    final localBot = opponent == null ? null : localBotForId(entry.match.botId);
    final name = localBot?.name ?? (opponent == null ? '${entry.match.whiteName} vs ${entry.match.blackName}' :
        entry.participantUsername(opponent));
    final rating = opponent == null ? null : entry.participantRating(opponent);
    final country = opponent == null ? null : entry.value(opponent == Side.white ? 'whiteCountryCode' : 'blackCountryCode');
    final result = entry.relativeResult;
    final label = switch (result) { 'win' => 'W', 'loss' => 'L', 'draw' => 'D', _ => '–' };
    final color = switch (result) {
      'win' => const Color(0xFF65CE93), 'loss' => const Color(0xFFEF7078),
      _ => scheme.onSurfaceVariant,
    };
    final accuracy = entry.playerAccuracy ?? _localAccuracy;
    final accuracyLabel = accuracy?.toStringAsFixed(1);
    final isAi = avatar?.isAi == true || (opponent != null && entry.match.botId != null);
    final avatarFallback = Icon(isAi ? Icons.smart_toy_outlined : Icons.person_outline,
      size: 20, color: scheme.onSurfaceVariant);
    return Semantics(
      button: true,
      onTap: widget.onTap,
      excludeSemantics: true,
      label: 'Open game against $name${rating == null ? "" : " (${rating.round()})"}, ${result ?? entry.score}, ${accuracyLabel == null ? "accuracy not available" : "accuracy $accuracyLabel percent"}',
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(children: [
              Tooltip(message: entry.timeControl ?? entry.timeCategory ?? entry.match.mode,
                child: Icon(icon, color: categoryColor, size: 23)),
              const SizedBox(width: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: SizedBox(width: 34, height: 34,
                  child: ColoredBox(color: scheme.surfaceContainerHighest,
                    child: localBot != null ? LocalBotPortrait(seed: localBot.avatarSeed, assetPath: localBot.avatarAsset, size: 34) :
                      url == null ? (isAi ? avatarFallback : InitialAvatar(name: name, size: 34)) : Image.network(url,
                      key: ValueKey(url), fit: BoxFit.cover,
                      frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : (isAi ? avatarFallback : InitialAvatar(name: name, size: 34)),
                      errorBuilder: (_, _, _) => isAi ? avatarFallback : InitialAvatar(name: name, size: 34)))),
              ),
              const SizedBox(width: 8),
              Expanded(child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: name, style: const TextStyle(fontWeight: FontWeight.w800)),
                  if (rating != null) TextSpan(text: ' (${rating.round()})', style: TextStyle(color: scheme.onSurfaceVariant)),
                  if (country != null) WidgetSpan(alignment: PlaceholderAlignment.middle,
                    child: Padding(padding: const EdgeInsets.only(left: 4),
                      child: CountryFlagWidget(countryCode: country, width: 14, height: 10))),
                  if (isAi) TextSpan(text: ' · AI', style: TextStyle(color: scheme.onSurfaceVariant)),
                ]),
                key: const ValueKey('history-opponent-name'), maxLines: 2,
                overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13),
              )),
              const SizedBox(width: 5),
              Container(key: const ValueKey('history-result-badge'), width: 24, height: 24,
                alignment: Alignment.center, decoration: BoxDecoration(
                  color: color.withValues(alpha: .16), borderRadius: BorderRadius.circular(5)),
                child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w900, fontSize: 12))),
              const SizedBox(width: 7),
              SizedBox(width: 54, child: Center(child: accuracyLabel != null
                  ? Text(accuracyLabel, key: const ValueKey('history-own-accuracy'),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))
                  : _loading ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                  : Container(key: const ValueKey('history-review-indicator'),
                      width: 39, height: 36, alignment: Alignment.center,
                      decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(7)),
                      child: Icon(Icons.star_rounded, size: 21, color: scheme.onPrimaryContainer)))),
            ]),
          ),
        ),
      ),
    );
  }
}

class GameHistoryCard extends StatelessWidget {
  final GameHistoryEntry entry;
  final VoidCallback? onTap;
  final bool isOwn;
  final ValueChanged<HistoryProfileTarget>? onOpenProfile;
  final AscendraApiClient? api;
  final String? currentPlayerCountryCode;
  const GameHistoryCard({
    super.key,
    required this.entry,
    this.onTap,
    this.isOwn = true,
    this.onOpenProfile,
    this.api,
    this.currentPlayerCountryCode,
  });

  @override
  Widget build(BuildContext context) {
    final match = entry.match;
    final date = match.playedAt.toLocal();
    final stamp =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    final delta = entry.ratingDelta;
    final ratingSystem = match.historyMetadata['ratingSystem'];
    final ratingLabel = ratingSystem == 'category_v2'
        ? '${entry.timeCategory ?? 'Category'} Elo'
        : ratingSystem == 'overall_v1' ? 'Elo' : 'Historical rating';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      [
                        match.mode,
                        entry.timeControl,
                        entry.timeCategory,
                      ].whereType<String>().join(' · '),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  Text(
                    entry.score,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (onTap != null) const Icon(Icons.chevron_right),
                ],
              ),
              const SizedBox(height: 5),
              HistoryPlayerLabel(entry: entry, side: Side.white, isOwn: isOwn,
                onOpenProfile: onOpenProfile, api: api, currentPlayerCountryCode: currentPlayerCountryCode),
              HistoryPlayerLabel(entry: entry, side: Side.black, isOwn: isOwn,
                onOpenProfile: onOpenProfile, api: api, currentPlayerCountryCode: currentPlayerCountryCode),
              const SizedBox(height: 5),
              Text(
                '${match.terminationReason} · ${entry.fullMoves} moves${delta == null ? "" : " · $ratingLabel ${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(1)}"}',
              ),
              if (entry.status == 'invalidated') const Text('Invalidated game · rating may not count'),
              if (entry.durationSeconds != null)
                Text(
                  'Duration: ${entry.durationSeconds! ~/ 60}m ${entry.durationSeconds! % 60}s',
                ),
              if (entry.opening != null)
                Text(
                  [entry.eco, entry.opening].whereType<String>().join(' · '),
                ),
              Text(stamp, style: const TextStyle(fontSize: 11)),
              if (match.aiSyncLabel != null || entry.reviewStatus != null)
                Text(
                  [
                    match.aiSyncLabel,
                    if (entry.reviewStatus != null)
                      'Review: ${entry.reviewStatus}',
                  ].whereType<String>().join(' · '),
                  style: const TextStyle(fontSize: 11),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Identity row inside replay and game details. Only these detail views link to
/// profiles; compact history rows always open the game.
class HistoryPlayerLabel extends StatelessWidget {
  final GameHistoryEntry entry;
  final Side side;
  final bool isOwn;
  final ValueChanged<HistoryProfileTarget>? onOpenProfile;
  final AscendraApiClient? api;
  final String? currentPlayerCountryCode;
  final bool compact;
  final Widget? trailingBadge;
  const HistoryPlayerLabel({super.key, required this.entry, required this.side,
    required this.isOwn, this.onOpenProfile, this.api, this.currentPlayerCountryCode,
    this.compact = false, this.trailingBadge});

  @override
  Widget build(BuildContext context) {
    final white = side == Side.white;
    final color = white ? 'White' : 'Black';
    final target = entry.profileTarget(side);
    final avatar = entry.avatarFor(side);
    // Own records can use the authenticated player's latest photo and flag;
    // public or ambiguous/opponent records must use only recorded metadata.
    final uid = api?.authenticatedUserId;
    final own = isOwn && entry.playerSide == side && !avatar.isAi &&
        uid != null && (avatar.id == null || avatar.id == uid);
    final url = api?.participantAvatarUrl(userId: avatar.id, avatarUrl: avatar.url,
      avatarVersion: avatar.version, isAi: avatar.isAi, isCurrentPlayer: own);
    final recordedCountry = entry.value('${white ? "white" : "black"}CountryCode');
    final country = own ? currentPlayerCountryCode ?? recordedCountry : recordedCountry;
    final scheme = Theme.of(context).colorScheme;
    final label = '$color: ${entry.playerLabel(side)}${isOwn && entry.playerSide == side ? " (You)" : ""}';
    final fallback = Icon(
      avatar.isAi ? Icons.smart_toy_outlined : Icons.person,
      size: 16,
      color: scheme.onSurfaceVariant,
    );
    final text = Row(children: [
      SquareAvatar(
        key: ValueKey('history-avatar-${white ? 'white' : 'black'}'),
        radius: compact ? 12 : 14,
        backgroundColor: scheme.surfaceContainerHighest,
        child: url == null ? fallback : ClipRRect(borderRadius: BorderRadius.circular(4),
          child: Image.network(
            url, key: ValueKey(url), width: compact ? 24 : 28, height: compact ? 24 : 28,
            fit: BoxFit.cover,
            frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : fallback,
            errorBuilder: (_, _, _) => fallback,
          ),
        ),
      ),
      const SizedBox(width: 5),
      Flexible(
        child: Text(
          compact ? '${entry.playerLabel(side)}${avatar.isAi ? " · AI" : ""}' : '$label${avatar.isAi ? " · AI" : ""}',
          softWrap: true,
          style: TextStyle(
            fontSize: compact ? 12.5 : null,
            fontWeight: FontWeight.w700,
            decoration: !compact && target != null ? TextDecoration.underline : null,
            color: !compact && target != null ? scheme.primary : null,
          ),
        ),
      ),
      const SizedBox(width: 5),
      CountryFlagWidget(
        key: ValueKey('history-country-${white ? 'white' : 'black'}'),
        countryCode: country,
        width: 18, height: 13,
      ),
      if (trailingBadge != null) ...[const SizedBox(width: 4), trailingBadge!],
    ]);
    if (target == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3), child: text,
      );
    }
    return Semantics(
      link: true,
      child: InkWell(
        key: ValueKey('history-profile-${white ? 'white' : 'black'}'),
        onTap: () {
          if (onOpenProfile != null) {
            onOpenProfile!(target);
            return;
          }
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => target.isAi
                  ? AiProfileScreen(aiIdentityId: target.id)
                  : HumanProfileScreen(userId: target.id),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: text,
        ),
      ),
    );
  }
}

/// Engine-free replay by default. Analysis supports independent legal variations
/// without changing the original record or its saved review.
class GameReplayScreen extends ConsumerStatefulWidget {
  final GameHistoryEntry entry;
  final String owner;
  final OpenHistoryReview? onReview;
  final bool isOwn;
  final bool startAnalysis;
  final bool startAtEnd;
  final bool? initialFlipped;
  final VoidCallback? onResult, onRematch, onNewGame, onUndo;
  final Future<List<MoveAlternative>> Function(String fen)? positionLineLoader;
  const GameReplayScreen({
    super.key,
    required this.entry,
    required this.owner,
    this.onReview,
    this.isOwn = true,
    this.startAnalysis = false,
    this.startAtEnd = false,
    this.initialFlipped, this.onResult, this.onRematch, this.onNewGame, this.onUndo,
    this.positionLineLoader,
  });

  @override
  ConsumerState<GameReplayScreen> createState() => _GameReplayScreenState();
}

class _GameReplayScreenState extends ConsumerState<GameReplayScreen> {
  ChessGameController? _timeline;
  ChessGameController? _branch;
  int _ply = 0, _branchPly = 0;
  late bool _flipped, _analysis;
  bool _running = false, _queued = false, _loadingLines = false;
  bool _rematchPending = false;
  int _generation = 0;
  Timer? _debounce;
  List<MoveAlternative> _lines = const [];
  String? _lineError;

  bool get _sameOwner => mounted &&
      ref.read(appStateProvider.notifier).localOwnerKey == widget.owner;
  bool get _canAnalyze => _sameOwner && !AppUpdateService.isInActiveGame;
  String get _fen {
    final branch = _branch;
    return branch == null
        ? _timeline!.fenHistory[_ply]
        : branch.fenHistory[_branchPly];
  }

  @override
  void initState() {
    super.initState();
    _flipped = widget.initialFlipped ?? (widget.entry.playerSide == Side.black);
    _analysis = widget.startAnalysis;
    try {
      final match = widget.entry.match;
      var initialFen = match.initialFen ?? Chess.initial.fen;
      var ucis = match.uciMoves;
      // Some old records retained a PGN but no UCI array. Recover only the
      // legal recorded mainline, never invent missing moves.
      if (ucis.isEmpty && match.pgn.trim().isNotEmpty) {
        final pgn = PgnGame.parsePgn(match.pgn);
        Position position = match.initialFen?.isNotEmpty == true
            ? Chess.fromSetup(Setup.parseFen(initialFen)) : PgnGame.startingPosition(pgn.headers);
        initialFen = position.fen;
        final recovered = <String>[];
        for (final node in pgn.moves.mainline()) {
          final move = position.parseSan(node.san);
          if (move is! NormalMove || !position.isLegal(move)) {
            throw const FormatException('Illegal recorded PGN move');
          }
          recovered.add(ChessGameController.toStandardUci(position, move));
          position = position.playUnchecked(move);
        }
        ucis = recovered;
      }
      final game = ChessGameController(initialFen: initialFen);
      for (final uci in ucis) {
        if (!game.playUci(uci)) throw const FormatException('Illegal recorded move');
      }
      final recordedPlies = widget.entry.number('totalPlies')?.toInt();
      if ((recordedPlies != null && game.moves.length != recordedPlies) ||
          (game.moves.isEmpty && widget.entry.score != '*' && match.pgn.trim().isEmpty)) {
        throw const FormatException('Incomplete replay');
      }
      _timeline = game;
      _ply = widget.startAtEnd ? game.moves.length : 0;
    } catch (_) {
      _timeline = null;
    }
    if (_analysis && _timeline != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scheduleAnalysis();
      });
    }
  }

  void _scheduleAnalysis() {
    _debounce?.cancel();
    _queued = false;
    final generation = ++_generation;
    if (!_analysis || !_canAnalyze || _timeline == null) {
      setState(() {
        _lines = const [];
        _loadingLines = false;
        _lineError = _analysis ? 'Analysis is unavailable during an active game.' : null;
      });
      return;
    }
    final fen = _fen;
    final position = Chess.fromSetup(Setup.parseFen(fen));
    setState(() {
      _lines = const [];
      _lineError = null;
      _loadingLines = !position.isGameOver;
    });
    if (position.isGameOver) return;
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || generation != _generation) return;
      if (_running) {
        _queued = true;
        return;
      }
      unawaited(_loadLines(fen, generation));
    });
  }

  Future<void> _loadLines(String fen, int generation) async {
    if (!_canAnalyze || !_analysis || generation != _generation) {
      if (mounted && generation == _generation) {
        setState(() => _loadingLines = false);
      }
      return;
    }
    _running = true;
    bool current() => _canAnalyze && _analysis && generation == _generation && _fen == fen;
    try {
      final load = widget.positionLineLoader;
      final lines = await (load != null ? load(fen) : GameReviewService.analyzePositionLines(
        fen: fen, isActiveRankedGame: AppUpdateService.isInActiveGame, lineCount: 2,
      ));
      if (current()) {
        setState(() {
          _lines = lines;
          _lineError = lines.isEmpty ? 'Engine lines unavailable. Tap Retry.' : null;
        });
      }
    } catch (_) {
      if (current()) setState(() => _lineError = 'Could not analyze this position. Tap Retry.');
    } finally {
      _running = false;
      if (current()) setState(() => _loadingLines = false);
      if (_queued && mounted) {
        _queued = false;
        _scheduleAnalysis();
      }
    }
  }

  void _seek(int ply) {
    final timeline = _timeline;
    if (timeline == null) return;
    setState(() {
      _branch = null;
      _ply = ply.clamp(0, timeline.moves.length);
    });
    if (_analysis) _scheduleAnalysis();
  }

  void _step(int delta) {
    final branch = _branch;
    if (branch == null) {
      _seek(_ply + delta);
      return;
    }
    setState(() => _branchPly = (_branchPly + delta).clamp(0, branch.moves.length));
    _scheduleAnalysis();
  }

  void _explore(MoveAlternative alternative) {
    if (!_analysis || !_canAnalyze) return;
    final prefix = _branchPlyOrZero;
    final branch = _variationPrefix();
    if (branch == null) return;
    for (final uci in alternative.pvUci.isEmpty ? [alternative.uci] : alternative.pvUci) {
      if (!branch.playUci(uci)) break;
    }
    if (branch.moves.length == prefix) return;
    setState(() {
      _branch = branch;
      _branchPly = prefix + 1;
    });
    _scheduleAnalysis();
  }

  int get _branchPlyOrZero => _branch == null ? 0 : _branchPly;

  ChessGameController? _variationPrefix() {
    try {
      final previous = _branch;
      final branch = ChessGameController(initialFen: previous?.initialFen ?? _fen);
      if (previous != null) {
        for (final uci in previous.uciMoves.take(_branchPly)) {
          if (!branch.playUci(uci)) return null;
        }
      }
      return branch;
    } catch (_) {
      return null;
    }
  }

  void _playVariation(Square from, Square to, Role? promotion) {
    if (!_analysis || !_canAnalyze || _timeline == null) return;
    final branch = _variationPrefix();
    if (branch == null || !branch.playSquares(from, to, promotion: promotion)) return;
    setState(() {
      _branch = branch;
      _branchPly = branch.moves.length;
    });
    _scheduleAnalysis();
  }

  String _lineLabel(MoveAlternative line) {
    if (line.mateInWhite != null) return 'M${line.mateInWhite}';
    return '${line.evalWhiteCp >= 0 ? '+' : ''}${(line.evalWhiteCp / 100).toStringAsFixed(2)}';
  }

  String _lineMoves(MoveAlternative line) {
    final game = ChessGameController(initialFen: _fen);
    for (final uci in line.pvUci.isEmpty ? [line.uci] : line.pvUci) {
      if (!game.playUci(uci)) break;
    }
    return List.generate(game.moves.length, game.moveLabelAt).join('  ');
  }

  Future<void> _copyPgn() async {
    final pgn = widget.entry.exportPgn;
    if (pgn == null || !_sameOwner) return;
    await Clipboard.setData(ClipboardData(text: pgn));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('PGN copied')));
    }
  }

  void _openDetails() {
    Navigator.push(context, MaterialPageRoute(builder: (_) => GameHistoryDetail(
      entry: widget.entry, owner: widget.owner, isOwn: widget.isOwn,
      onReview: widget.onReview, showReplayActions: false,
    )));
  }

  bool get _canRematch {
    final entry = widget.entry;
    final age = DateTime.now().difference(entry.match.playedAt);
    return widget.isOwn && entry.playerSide != null && entry.match.isVerifiedServer &&
        entry.match.mode.toLowerCase().contains('online') &&
        const {'1-0', '0-1', '1/2-1/2'}.contains(entry.score) && entry.plies >= 2 &&
        (entry.number('initialSeconds') ?? 0) > 0 &&
        !age.isNegative && age <= const Duration(minutes: 10) &&
        !_rematchPending && _canAnalyze;
  }

  Future<void> _rematch() async {
    if (!_canRematch) return;
    setState(() => _rematchPending = true);
    final api = ref.read(appStateProvider.notifier).apiClient;
    String? token;
    var revision = api.authRevision;
    bool current() => _canAnalyze && token != null && api.isCurrentAuth(token, revision);
    try {
      token = await api.loadToken();
      revision = api.authRevision;
      if (!mounted || !current()) return;
      final mode = await chooseFriendChallengeMode(context, title: 'Rematch',
        initialMode: widget.entry.match.mode.toLowerCase().contains('ranked') ? 'ranked' : 'casual');
      if (!mounted || mode == null || !current()) return;
      final result = await api.postJson('/matches/${Uri.encodeComponent(widget.entry.match.id)}/rematch', {'mode': mode});
      if (!mounted || !current()) return;
      if (result['kind'] == 'requested') {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Rematch requested. Waiting for opponent consent.')));
      } else if (result['kind'] == 'matched') {
        final match = result['match'];
        final matchId = result['matchId']?.toString();
        if (match is! Map || matchId == null) throw const FormatException('Incomplete rematch');
        final base = (match['initialSeconds'] as num).toInt();
        final increment = (match['incrementSeconds'] as num).toInt();
        final tc = TimeControlPreset(label: match['timeControlLabel']?.toString() ?? widget.entry.timeControl ?? 'Custom',
          category: classifyCompetitiveTimeControl(base, increment, serverCategory: match['timeCategory']?.toString()),
          initialSeconds: base, incrementSeconds: increment);
        final participants = result['participants'] ?? match['participants'];
        if (mounted) {
          Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => OnlineGameplayScreen(
          mode: mode, timeControl: tc, existingMatchId: matchId,
          assignedColor: result['color']?.toString(), initialFen: match['initialFen']?.toString(),
          initialParticipants: participants is Map ? Map<String, dynamic>.from(participants) : null,
          )));
        }
      } else {
        throw const FormatException('Invalid rematch response');
      }
    } on ApiException catch (error) {
      if (mounted && current()) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (mounted && current()) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Rematch could not start. Try again.')));
    } finally {
      if (mounted) setState(() => _rematchPending = false);
    }
  }

  Future<void> _shareGame() async {
    final pgn = widget.entry.exportPgn;
    if (pgn == null || !_sameOwner) return;
    await shareCompletedGame(context, pgn, widget.entry.match, widget.owner);
  }

  Future<void> _openExplorer() async {
    if (!_canAnalyze || _timeline == null) {
      return;
    }
    final fen = _fen;
    final position = Chess.fromSetup(Setup.parseFen(fen));
    final selected = await showDialog<String>(context: context, builder: (ctx) => Dialog(
      child: Padding(padding: const EdgeInsets.all(16), child: FutureBuilder<ReviewOpeningGraph?>(
        future: ReviewOpeningGraph.load(),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox(height: 100, child: Center(child: CircularProgressIndicator()));
          }
          final graph = snapshot.data;
          if (graph == null) {
            return const Text('Opening catalogue unavailable. Close and try again.');
          }
          final moves = graph.continuations(position);
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Opening Explorer', style: Theme.of(context).textTheme.titleLarge),
            if (graph.nameAt(position) != null) Text(graph.nameAt(position)!),
            const SizedBox(height: 8),
            if (moves.isEmpty) const Text('No catalogue continuations for this position.'),
            ConstrainedBox(constraints: const BoxConstraints(maxHeight: 300),
              child: ListView(shrinkWrap: true, children: [
                for (final move in moves) ListTile(title: Text(move.san),
                  onTap: () => Navigator.pop(ctx, move.uci)),
              ])),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ]);
        },
      )),
    ));
    if (!mounted || selected == null || !_canAnalyze || _fen != fen) {
      return;
    }
    final branch = _variationPrefix();
    if (branch == null || !branch.playUci(selected)) {
      return;
    }
    setState(() {
      _analysis = true;
      _branch = branch;
      _branchPly = branch.moves.length;
    });
    _scheduleAnalysis();
  }

  Future<void> _exportPgn() async {
    final pgn = widget.entry.exportPgn;
    if (pgn == null || !_sameOwner) {
      return;
    }
    try {
      final saved = await const MethodChannel('com.haryx.chessascendra/media')
          .invokeMethod<bool>('exportPgn', {'pgn': pgn});
      if (mounted && saved == true) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('PGN exported')));
      }
    } on MissingPluginException {
      // Older Android hosts can still copy the portable PGN.
      await _copyPgn();
    } catch (_) {
      if (mounted && _sameOwner) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not export PGN. Try again.')));
      }
    }
  }

  Future<void> _finishVsComputer() async {
    if (!_canAnalyze || _timeline == null) return;
    var fen = _fen;
    if (Chess.fromSetup(Setup.parseFen(fen)).isGameOver) {
      final ply = _branch == null ? _ply : _branchPly;
      final line = _branch ?? _timeline!;
      if (ply <= 0 || ply >= line.fenHistory.length) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Select an earlier playable position first.')));
        return;
      }
      final usePrevious = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('This position has ended'),
        content: const Text('Play from the previous position instead?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Use previous position')),
        ],
      ));
      if (!mounted || usePrevious != true || !_canAnalyze) {
        return;
      }
      fen = line.fenHistory[ply - 1];
    }
    final bots = ref.read(bootstrapProvider).config.bots;
    final bot = await showDialog<BotEntry>(context: context, builder: (ctx) => Dialog(
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Padding(padding: EdgeInsets.all(16), child: Text('Choose practice opponent', style: TextStyle(fontWeight: FontWeight.bold))),
        for (final bot in bots) ListTile(title: Text(bot.kingName), subtitle: Text('${bot.targetElo} Elo'),
          onTap: () => Navigator.pop(ctx, bot)),
      ])),
    ));
    if (!mounted || bot == null || !_canAnalyze) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => GameplayScreen(config: GameplayConfig(
      mode: GameModeType.botPractice, bot: bot, initialFen: fen,
      playerSide: widget.entry.playerSide ?? Chess.fromSetup(Setup.parseFen(fen)).turn,
      forcePracticeOnly: true,
    ))));
    if (mounted && _analysis) _scheduleAnalysis();
  }

  bool get _canRepeatTimeControl => widget.isOwn && widget.entry.match.isVerifiedServer &&
      widget.entry.match.mode.toLowerCase().contains('online') &&
      (widget.entry.number('initialSeconds') ?? 0) > 0;

  Future<void> _newRecordedGame() async {
    if (!_canAnalyze) return;
    if (widget.onNewGame != null) {
      widget.onNewGame!();
      return;
    }
    if (_canRepeatTimeControl) {
      final entry = widget.entry;
      final base = entry.number('initialSeconds')!.toInt();
      final increment = (entry.number('incrementSeconds') ?? 0).toInt();
      final tc = TimeControlPreset(label: entry.timeControl ?? 'Custom',
        category: classifyCompetitiveTimeControl(base, increment, serverCategory: entry.timeCategory),
        initialSeconds: base, incrementSeconds: increment);
      await Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) =>
        OnlineGameplayScreen(mode: entry.match.mode.toLowerCase().contains('ranked') ? 'ranked' : 'casual',
          timeControl: tc)));
    } else {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const PlayModeScreen()));
      if (mounted && _analysis) _scheduleAnalysis();
    }
  }

  void _openReview() {
    if (!_canAnalyze || !widget.isOwn && widget.onReview == null) return;
    if (widget.onReview != null) {
      widget.onReview!(widget.entry);
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) =>
      GameReviewScreen(match: widget.entry.match, playerSide: widget.entry.playerSide)));
  }

  void _openRecordedResult() {
    if (!_sameOwner || AppUpdateService.isInActiveGame) return;
    if (widget.onResult != null) {
      widget.onResult!();
      return;
    }
    final entry = widget.entry;
    final own = widget.isOwn;
    final side = own ? entry.playerSide : null;
    final match = entry.match;
    final won = side != null && entry.relativeResult == 'win';
    final lost = side != null && entry.relativeResult == 'loss';
    final draw = entry.score == '1/2-1/2';
    final abort = entry.score == '*';
    final api = ref.read(appStateProvider.notifier).apiClient;
    final app = ref.read(appStateProvider);
    String? avatar(Side color) {
      final a = entry.avatarFor(color);
      final self = own && side == color && api.authenticatedUserId != null &&
          (a.id == null || a.id == api.authenticatedUserId);
      return api.participantAvatarUrl(userId: a.id, avatarUrl: a.url,
        avatarVersion: a.version, isAi: a.isAi, isCurrentPlayer: self);
    }
    final boot = ref.read(bootstrapProvider);
    Widget? relic(Side color) => own && side == color
        ? RelicBadgeWidget(tier: RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers), size: 15)
        : null;
    final prefix = side == Side.white ? 'white' : 'black';
    final before = side == null ? null : entry.number('${prefix}RatingBefore')?.round();
    final after = side == null ? null : entry.number('${prefix}RatingAfter')?.round();
    final data = PostGameResultData(
      title: abort ? 'Game aborted' : draw ? 'Draw' : won ? 'Victory' : lost ? 'Defeat' : 'Game completed',
      score: entry.score, terminationReason: formatTerminationReason(match.terminationReason,
        isDraw: draw, isWin: won, isAbort: abort, neutral: side == null),
      matchClassification: [match.mode, entry.timeControl].whereType<String>().join(' · '),
      whiteName: entry.participantUsername(Side.white), blackName: entry.participantUsername(Side.black),
      whiteCountryCode: own && side == Side.white && api.authenticatedUserId != null
          ? app.countryCode : entry.value('whiteCountryCode') ?? 'UN',
      blackCountryCode: own && side == Side.black && api.authenticatedUserId != null
          ? app.countryCode : entry.value('blackCountryCode') ?? 'UN',
      whiteAvatarUrl: avatar(Side.white), blackAvatarUrl: avatar(Side.black),
      whiteRelicBadge: relic(Side.white), blackRelicBadge: relic(Side.black),
      whiteRatingText: entry.participantRating(Side.white)?.round().toString(),
      blackRatingText: entry.participantRating(Side.black)?.round().toString(),
      whiteIsAi: entry.profileTarget(Side.white)?.isAi == true,
      blackIsAi: entry.profileTarget(Side.black)?.isAi == true,
      isVictory: won, isDraw: draw, isAbort: abort, neutral: side == null,
      ratingBefore: before, ratingAfter: after, ratingCategory: entry.timeCategory,
      xpAwarded: own ? match.xpDelta : 0, apAwarded: own ? match.apDelta : 0,
      openingName: entry.opening, totalMoves: entry.fullMoves, pgn: entry.exportPgn ?? '',
      reducedMotion: app.reducedMotion,
    );
    final opponentSide = side?.opposite;
    final opponent = opponentSide == null ? null : entry.profileTarget(opponentSide);
    final opponentName = opponentSide == null ? null : entry.participantUsername(opponentSide);
    unawaited(showPostGameResultModal(context, data: data, matchOwner: widget.owner,
      completedMatch: own ? () => match : null, playerSide: side,
      opponentIsWhite: opponentSide == Side.white,
      onViewOpponentProfile: opponent == null ? null : () {
        if (!_sameOwner || AppUpdateService.isInActiveGame) return;
        Navigator.push(context, MaterialPageRoute(builder: (_) => opponent.isAi
          ? AiProfileScreen(aiIdentityId: opponent.id)
          : HumanProfileScreen(userId: opponent.id, fallbackUsername: opponentName)));
      },
      reviewAvailable: widget.isOwn || widget.onReview != null,
      onGameReview: _openReview,
      onRematch: widget.onRematch ?? (_canRematch ? () => unawaited(_rematch()) : null),
      onNewGame: () => unawaited(_newRecordedGame()),
      onReturnHome: () => Navigator.of(context).popUntil((r) => r.isFirst),
      newGameLabel: _canRepeatTimeControl && entry.timeControl != null ? 'New ${entry.timeControl}' : 'New Game',
    ));
  }

  Future<void> _openOptions() async {
    final canExport = widget.entry.exportPgn != null;
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: SingleChildScrollView(child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final item in [
              if (_canAnalyze) ('new', 'New Game'),
              ('flip', 'Flip Board'),
              if (canExport) ('share', 'Share Game'),
              if (canExport) ('pgn', 'Export PGN'),
              if (_canAnalyze && _timeline != null) ('explorer', 'Explorer'),
              if (_canAnalyze && _timeline != null) ('computer', 'Finish vs Computer'),
              ('settings', 'Settings'),
              ('theme', 'Theme'),
              if (_canAnalyze) ('result', 'Result'),
              if (_canRematch || widget.onRematch != null) ('rematch', 'Rematch'),
              if (widget.onUndo != null && _canAnalyze) ('undo', 'Undo'),
              ('details', 'Game details'),
            ])
              ListTile(title: Text(item.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
                onTap: () => Navigator.pop(dialogContext, item.$1)),
          ]),
        )),
      ),
    );
    if (!mounted || !_sameOwner) return;
    switch (action) {
      case 'new':
        await _newRecordedGame();
        break;
      case 'result': _openRecordedResult(); break;
      case 'undo': if (_canAnalyze) widget.onUndo?.call(); break;
      case 'rematch':
        if (!_canAnalyze) break;
        if (widget.onRematch != null) { widget.onRematch!(); } else { await _rematch(); }
        break;
      case 'share': await _shareGame(); break;
      case 'computer': await _finishVsComputer(); break;
      case 'details': _openDetails(); break;
      case 'pgn': await _exportPgn(); break;
      case 'explorer': await _openExplorer(); break;
      case 'theme':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const ThemePickerScreen()));
        break;
      case 'flip': setState(() => _flipped = !_flipped); break;
      case 'settings':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsHomeScreen()));
        break;
      default: break;
    }
  }

  @override
  void dispose() {
    _generation++;
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    if (!_sameOwner) return const Scaffold(body: Center(child: Text('Account changed. Reopen game history.')));
    final entry = widget.entry;
    final timeline = _timeline;
    final scheme = Theme.of(context).colorScheme;
    final mayAnalyze = _canAnalyze && timeline != null;
    final canReview = mayAnalyze && entry.match.uciMoves.isNotEmpty;
    final branch = _branch;
    final index = branch == null ? _ply : _branchPly;
    final moves = branch?.moves ?? timeline?.moves ?? const <MoveRecord>[];
    final last = index > 0 ? moves[index - 1] : null;
    final positionController = timeline == null ? null : ChessGameController(initialFen: _fen);
    final pos = positionController?.position;
    final terminalWinner = !_analysis && branch == null && index == timeline?.moves.length
        ? entry.score == '1-0' ? Side.white : entry.score == '0-1' ? Side.black : null
        : null;
    Widget? outcomeBadge(Square sq, double size) {
      final winner = terminalWinner;
      if (winner == null || pos == null) return null;
      final won = sq == pos.board.kingOf(winner);
      final lost = sq == pos.board.kingOf(winner.opposite);
      if (!won && !lost) return null;
      final raw = entry.match.terminationReason.toLowerCase();
      final reason = raw.contains('timeout') || raw.contains('time') ? 'Timeout'
          : raw.contains('resign') ? 'Resigned' : raw.contains('mate') ? 'Checkmate' : 'Game ended';
      final label = won ? 'Winner' : reason;
      return Tooltip(message: label, child: Semantics(label: label, child: Container(
        key: ValueKey(won ? 'terminal-winner-badge' : 'terminal-loser-badge'),
        width: (size * .46).clamp(13.0, 24.0).toDouble(),
        height: (size * .46).clamp(13.0, 24.0).toDouble(),
        decoration: BoxDecoration(shape: BoxShape.circle,
          color: won ? const Color(0xFF248853) : const Color(0xFFCB515B)),
        child: Icon(won ? Icons.emoji_events_rounded : raw.contains('time') ? Icons.timer_off_outlined : Icons.flag_rounded,
          color: Colors.white, size: (size * .32).clamp(9.0, 17.0).toDouble()))));
    }
    final theme = boot.config.themeFor(app.cosmetics.equippedBoardThemeId, highContrast: app.highContrast);
    final bot = entry.match.botId == null ? null : boot.config.botById(entry.match.botId!);
    final fallback = app.cosmetics.equippedPieceSetId;
    final bottom = _flipped ? Side.black : Side.white;
    Widget player(Side side) {
      final initial = entry.number('initialSeconds');
      final clockMs = branch != null || initial == null || initial <= 0
          ? null
          : index == 0 ? initial * 1000
          : index == timeline?.moves.length
              ? entry.number(side == Side.white ? 'whiteTimeMs' : 'blackTimeMs')
              : null;
      final seconds = clockMs == null ? null : (clockMs / 1000).ceil().clamp(0, 86400);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(children: [
          Expanded(child: HistoryPlayerLabel(entry: entry, side: side, isOwn: widget.isOwn,
            api: ref.read(appStateProvider.notifier).apiClient, compact: true,
            currentPlayerCountryCode: app.isGuest ? null : app.countryCode,
            trailingBadge: widget.isOwn && entry.playerSide == side
                ? RelicBadgeWidget(tier: RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers), size: 14)
                : null)),
          if (initial != null && initial > 0) Container(
            width: 72,
            alignment: Alignment.center,
            margin: const EdgeInsets.only(left: 8),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
            decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(6)),
            child: Text(seconds == null ? '—' : '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
              maxLines: 1, overflow: TextOverflow.ellipsis,
              semanticsLabel: seconds == null ? 'Clock not recorded for this move' : null,
              style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(_analysis ? 'Analysis' : 'Game replay'),
      ),
      body: SafeArea(child: timeline == null || pos == null
          ? Column(children: [
              Expanded(child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Text('Full replay unavailable for this game.'),
                TextButton(onPressed: _openDetails, child: const Text('Game details')),
              ]))),
              Padding(padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
                child: PostGameActions(onOptions: _openOptions)),
            ])
          : LayoutBuilder(builder: (context, constraints) {
            final controls = positionController!;
            final boardSize = (constraints.maxHeight - (_analysis ? 278.0 : 180.0))
                .clamp(0.0, constraints.maxWidth).toDouble();
            return Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 3, 12, 3),
                child: InkWell(onTap: _canAnalyze ? _openRecordedResult : null,
                  child: Text('${entry.match.mode} · ${entry.timeControl ?? "Unknown time control"} · ${entry.score}',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant))),
              ),
              if (_analysis)
                SizedBox(height: 102, child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: !mayAnalyze ? const Center(child: Text('Analysis is disabled during an active game.'))
                    : _loadingLines ? const Center(child: Text('Analyzing position…'))
                    : _lineError != null ? Center(child: TextButton(onPressed: _scheduleAnalysis, child: Text(_lineError!)))
                    : _lines.isEmpty ? Center(child: Text(pos.isCheckmate ? 'Checkmate' : 'No further lines'))
                    : Column(children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: LayoutBuilder(builder: (_, box) {
                            final best = _lines.first;
                            final white = best.mateInWhite != null
                                ? (best.mateInWhite! > 0 ? 1.0 : 0.0)
                                : (0.5 + best.evalWhiteCp / 2000.0).clamp(.04, .96);
                            return Semantics(label: 'White evaluation ${_lineLabel(best)}',
                              child: Container(height: 20, decoration: BoxDecoration(
                                color: const Color(0xff363a3c), borderRadius: BorderRadius.circular(4)),
                                clipBehavior: Clip.antiAlias,
                                child: Stack(children: [
                                  Align(alignment: _flipped ? Alignment.centerRight : Alignment.centerLeft,
                                    child: Container(width: box.maxWidth * white, color: Colors.white)),
                                  Center(child: Container(color: scheme.surface, padding: const EdgeInsets.symmetric(horizontal: 5),
                                    child: Text(_lineLabel(best), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)))),
                                ]),
                              ),
                            );
                          }),
                        ),
                        for (final line in _lines.take(2))
                          Expanded(child: InkWell(
                            onTap: mayAnalyze ? () => _explore(line) : null,
                            child: Row(children: [
                              SizedBox(width: 55, child: Text(_lineLabel(line), style: const TextStyle(fontWeight: FontWeight.bold))),
                              Expanded(child: Text(_lineMoves(line), maxLines: 1, overflow: TextOverflow.ellipsis)),
                            ]),
                          )),
                      ]),
                ))
              else
                TopMoveStrip(moves: timeline.moves, labelAt: timeline.moveLabelAt,
                  activeIndex: _ply - 1, onTapMove: (i) => _seek(i + 1)),
              Expanded(child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  player(bottom.opposite),
                  Flexible(child: Center(heightFactor: 1, child: SizedBox(
                    key: const ValueKey('history-replay-board'),
                    width: boardSize, height: boardSize,
                    child: ChessBoardWidget(
                      board: pos.board, sideToMove: pos.turn, resolver: boot.resolver,
                      whiteArmyId: entry.match.whiteArmyId ?? (bot != null && entry.match.whiteName == bot.kingName ? bot.armyId : fallback),
                      blackArmyId: entry.match.blackArmyId ?? (bot != null && entry.match.blackName == bot.kingName ? bot.armyId : fallback),
                      boardTheme: theme, flipped: _flipped,
                      interactive: _analysis && mayAnalyze && !pos.isGameOver,
                      showCoordinates: app.showCoordinates, externalCoordinates: true,
                      reducedMotion: app.reducedMotion, showLegalHighlights: _analysis,
                      lastFrom: last?.from, lastTo: last?.to,
                      checkedKingSquare: pos.isCheck ? pos.board.kingOf(pos.turn) : null,
                       squareBadgeBuilder: terminalWinner == null ? null : outcomeBadge,
                      legalDestinationsFor: controls.legalDestinationsFrom,
                      isPromotionMove: controls.isPromotionMove, onMove: _playVariation,
                    ),
                  ))),
                  player(bottom),
                ],
              )),
              if (_analysis)
                SizedBox(height: 34, child: Center(child: branch != null
                  ? TextButton(onPressed: () => _seek(_ply), child: const Text('Return to recorded game'))
                  : Text('Try any legal move', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)))),
              if (_analysis)
                TopMoveStrip(moves: moves, labelAt: branch?.moveLabelAt ?? timeline.moveLabelAt,
                  activeIndex: index - 1, onTapMove: (i) {
                    if (branch == null) { _seek(i + 1); }
                    else { setState(() => _branchPly = i + 1); _scheduleAnalysis(); }
                  }),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
                child: PostGameActions(
                  analyzing: _analysis, onOptions: _openOptions,
                  onReview: canReview && (widget.isOwn || widget.onReview != null) ? _openReview : null,
                  onAnalysis: mayAnalyze || _analysis ? () {
                    setState(() { _analysis = !_analysis; _branch = null; });
                    _scheduleAnalysis();
                  } : null,
                  onBack: index > 0 ? () => _step(-1) : null,
                  onForward: index < moves.length ? () => _step(1) : null,
                ),
              ),
            ]);
          })),
    );
  }
}

class GameHistoryDetail extends ConsumerStatefulWidget {
  final GameHistoryEntry entry;
  final String owner;
  final OpenHistoryReview? onReview;
  final bool isOwn;
  final bool showReplayActions;
  const GameHistoryDetail({
    super.key,
    required this.entry,
    required this.owner,
    this.onReview,
    this.isOwn = true,
    this.showReplayActions = true,
  });
  @override
  ConsumerState<GameHistoryDetail> createState() => _GameHistoryDetailState();
}

class _GameHistoryDetailState extends ConsumerState<GameHistoryDetail> {
  num? _whiteAccuracy, _blackAccuracy;
  bool _loading = true;
  @override
  void initState() {
    super.initState();
    Future.microtask(_loadAccuracy);
  }


  Future<void> _loadAccuracy() async {
    final notifier = ref.read(appStateProvider.notifier);
    bool current() => mounted && notifier.localOwnerKey == widget.owner;
    if (!current()) return;
    // Listing metadata may refer to a legacy formula. Only a validated v4
    // completed review provides an accuracy percentage.
    num? w, b;
    try {
      final uid = notifier.apiClient.authenticatedUserId;
      if (widget.onReview != null &&
          (uid == null
              ? widget.owner == 'guest'
              : widget.owner == 'user:$uid')) {
        final cached = await ref
            .read(bootstrapProvider)
            .database
            .getJson(
              'game-review-v4:${uid ?? 'guest'}:${widget.entry.match.id}',
            );
        if (cached != null) {
          final valid = validatedHistoryAccuracy(widget.entry, cached);
          if (valid != null) {
            w = valid.$1;
            b = valid.$2;
          }
        }
        if (!current()) return;
        if (uid != null && widget.entry.reviewStatus == 'completed') {
          final token = await notifier.apiClient.loadToken();
          final revision = notifier.apiClient.authRevision;
          if (!current() || token == null) return;
          final res = await notifier.apiClient.getJson(
            '/matches/${Uri.encodeComponent(widget.entry.match.id)}/review',
          );
          if (!current() || !notifier.apiClient.isCurrentAuth(token, revision)) {
            return;
          }
          final review = res['preferred'] ?? res['full'] ?? res['normal'];
          if (review is Map) {
            final valid = validatedHistoryAccuracy(widget.entry, review);
            if (valid != null) {
              w = valid.$1;
              b = valid.$2;
            }
          }
        }
      }
    } catch (_) {}
    if (current()) {
      setState(() {
        _whiteAccuracy = w != null && w.isFinite && w >= 0 && w <= 100
            ? w
            : null;
        _blackAccuracy = b != null && b.isFinite && b >= 0 && b <= 100
            ? b
            : null;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appStateProvider);
    if (ref.read(appStateProvider.notifier).localOwnerKey != widget.owner) {
      return const Scaffold(
        body: Center(child: Text('Account changed. Reopen game history.')),
      );
    }
    final entry = widget.entry;
    final moves = entry.moveLabels;
    final pgn = entry.exportPgn;
    return Scaffold(
      appBar: AppBar(title: const Text('Game Details')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          GameHistoryCard(entry: entry, isOwn: widget.isOwn, api: ref.read(appStateProvider.notifier).apiClient,
            currentPlayerCountryCode: ref.read(appStateProvider).countryCode),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Accuracy',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    _loading
                        ? 'Loading saved analysis…'
                        : 'White: ${_whiteAccuracy == null ? "Not available" : "${_whiteAccuracy!.toStringAsFixed(1)}%"} · Black: ${_blackAccuracy == null ? "Not available" : "${_blackAccuracy!.toStringAsFixed(1)}%"}',
                  ),
                  if (widget.showReplayActions && widget.onReview != null &&
                      moves.length == entry.plies &&
                      moves.isNotEmpty)
                    FilledButton.icon(
                      onPressed: () => widget.onReview!(entry),
                      icon: const Icon(Icons.analytics_outlined),
                      label: const Text('Open Game Review'),
                    ),
                ],
              ),
            ),
          ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Moves (${entry.fullMoves})',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (moves.isEmpty)
                    const Text('Move list not available.')
                  else
                    SelectableText(moves.join('  ')),
                  if (moves.length < entry.plies)
                    const Text('Full replay unavailable for this record.'),
                  if (widget.showReplayActions && pgn != null) ...[
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy PGN'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: pgn));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('PGN copied')),
                          );
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
