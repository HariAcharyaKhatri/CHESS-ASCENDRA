import 'dart:async';

import 'package:dartchess/dartchess.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/models/game_history_entry.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../data/network/api_client.dart';
import '../../domain/analysis/game_review_service.dart';
import '../../state/app_state.dart';
import '../profile/ai_profile_screen.dart';
import '../profile/human_profile_screen.dart';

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
            '/profiles/${Uri.encodeComponent(target)}/matches?page=$_serverPage&limit=$_pageSize',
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
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              for (final item in const [
                ('all', 'All'),
                ('win', 'Wins'),
                ('loss', 'Losses'),
                ('draw', 'Draws'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(item.$2),
                    selected: _result == item.$1,
                    onSelected: (_) => setState(() => _result = item.$1),
                  ),
                ),
              for (final item in const [
                ('all', 'Any Mode'),
                ('online', 'Online'),
                ('campaign', 'Campaign'),
                ('practice', 'Practice'),
                ('local', 'Pass & Play'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(item.$2),
                    selected: _mode == item.$1,
                    onSelected: (_) => setState(() => _mode = item.$1),
                  ),
                ),
            ],
          ),
        ),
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
                  return GameHistoryCard(
                    api: ref.read(appStateProvider.notifier).apiClient,
                    entry: entry,
                    isOwn: widget.publicUserId == null,
                    currentPlayerCountryCode: app.isGuest ? null : app.countryCode,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => GameHistoryDetail(
                          entry: entry,
                          owner: owner,
                          isOwn: widget.publicUserId == null,
                          onReview: widget.onReview,
                        ),
                      ),
                    ),
                  );
                }
                return Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      if (_error != null)
                        Text(_error!, textAlign: TextAlign.center),
                      if (entries.isEmpty && !_loading)
                        const Text(
                          'No completed games match the loaded history.',
                        ),
                      if (_loading) const CircularProgressIndicator(),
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

/// Shared identity row for Recent Games and full history. Profile links use
/// recorded IDs, never a guess from a display name.
class HistoryPlayerLabel extends StatelessWidget {
  final GameHistoryEntry entry;
  final Side side;
  final bool isOwn;
  final ValueChanged<HistoryProfileTarget>? onOpenProfile;
  final AscendraApiClient? api;
  final String? currentPlayerCountryCode;
  final bool compact;
  const HistoryPlayerLabel({super.key, required this.entry, required this.side,
    required this.isOwn, this.onOpenProfile, this.api, this.currentPlayerCountryCode,
    this.compact = false});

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
      CircleAvatar(
        key: ValueKey('history-avatar-${white ? 'white' : 'black'}'),
        radius: compact ? 12 : 14,
        backgroundColor: scheme.surfaceContainerHighest,
        child: url == null ? fallback : ClipOval(
          child: Image.network(
            url, key: ValueKey(url), width: compact ? 24 : 28, height: compact ? 24 : 28,
            fit: BoxFit.cover,
            frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : fallback,
            errorBuilder: (_, _, _) => fallback,
          ),
        ),
      ),
      const SizedBox(width: 5),
      CountryFlagWidget(
        key: ValueKey('history-country-${white ? 'white' : 'black'}'),
        countryCode: country,
        width: 18, height: 13,
      ),
      const SizedBox(width: 5),
      Expanded(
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

class GameHistoryDetail extends ConsumerStatefulWidget {
  final GameHistoryEntry entry;
  final String owner;
  final OpenHistoryReview? onReview;
  final bool isOwn;
  const GameHistoryDetail({
    super.key,
    required this.entry,
    required this.owner,
    this.onReview,
    this.isOwn = true,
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

  (double?, double?)? _validatedAccuracy(Map raw) {
    if (raw['source'] == GameReviewService.dartFallbackSource ||
        raw['accuracyFormulaVersion'] !=
            GameReviewService.accuracyFormulaVersion ||
        raw['positions'] is! List) {
      return null;
    }
    final rows = raw['positions'] as List;
    final moves = widget.entry.match.uciMoves;
    if (moves.isEmpty || rows.length != moves.length) return null;
    final white = <double>[], black = <double>[];
    final fenParts =
        widget.entry.match.initialFen?.split(' ') ?? const <String>[];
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
          final valid = _validatedAccuracy(cached);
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
            final valid = _validatedAccuracy(review);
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
                  if (widget.onReview != null &&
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
                  if (pgn != null) ...[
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
