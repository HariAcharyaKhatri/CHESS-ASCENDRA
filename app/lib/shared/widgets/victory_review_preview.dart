import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../domain/analysis/game_review_service.dart';
import '../../domain/analysis/review_variation.dart';
import '../../domain/analysis/shared_review_client.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/updates/app_update_service.dart';
import '../../state/app_state.dart';

/// Only completed reports with the exact recorded moves may supply counts.
/// A rotating placeholder is never interpreted as a count.
Map<MoveQuality, (int, int)>? victoryReviewCounts(
  StoredMatchSummary match, Map raw,
) {
  final fen = match.initialFen ?? Chess.initial.fen;
  if (raw['accuracyFormulaVersion'] != GameReviewService.accuracyFormulaVersion ||
      (raw['classificationFormulaVersion'] != GameReviewService.classificationFormulaVersion &&
       !(raw['verificationStatus'] == 'verified' && raw['executionEnv'] == 'server_stockfish_v1' &&
         raw['classificationFormulaVersion'] == 'ascendra-shared-v2')) ||
      (raw['initialFen'] != null && raw['initialFen'] != fen)) {
    return null;
  }
  final rows = raw['positions'];
  if (rows is! List || rows.isEmpty || rows.length != match.uciMoves.length) return null;
  final fields = fen.split(' ');
  if (fields.length != 6) return null;
  final startsBlack = fields[1] == 'b';
  final counts = {for (final quality in MoveQuality.values) quality: (0, 0)};
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    final white = i.isEven != startsBlack;
    if (row is! Map || row['playedUci'] != match.uciMoves[i] ||
        row['side'] != (white ? 'w' : 'b')) {
      return null;
    }
    final label = row['classification'].toString().toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    final quality = MoveQuality.values.where((q) => q.name.toLowerCase() == label ||
      q.displayLabel.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '') == label ||
      (q == MoveQuality.missedOpportunity && label == 'missedwin')).firstOrNull;
    if (quality == null) return null;
    final count = counts[quality]!;
    counts[quality] = white ? (count.$1 + 1, count.$2) : (count.$1, count.$2 + 1);
  }
  return counts;
}

class VictoryReviewPreview extends ConsumerStatefulWidget {
  final StoredMatchSummary match;
  final String owner;
  final bool reducedMotion;
  const VictoryReviewPreview({super.key, required this.match, required this.owner,
    required this.reducedMotion});
  @override
  ConsumerState<VictoryReviewPreview> createState() => _VictoryReviewPreviewState();
}

class _VictoryReviewPreviewState extends ConsumerState<VictoryReviewPreview> {
  Map<MoveQuality, (int, int)>? _counts;
  StreamSubscription<GameReviewProgress>? _subscription;
  Timer? _timer;
  int _tick = 0, _done = 0, _total = 0;
  bool _failed = false, _disabled = false, _estimate = false, _cancelled = false;
  bool _current() => mounted && !_cancelled && !AppUpdateService.isInActiveGame &&
      ModalRoute.of(context)?.isActive != false &&
      ref.read(appStateProvider.notifier).localOwnerKey == widget.owner;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_current()) return;
      if (ref.read(appStateProvider).appPreferences['reviewAutoStart'] == false) {
        setState(() => _disabled = true);
        return;
      }
      _timer = Timer.periodic(const Duration(milliseconds: 180), (_) {
        if (!_current()) {
          _cancelled = true;
          _timer?.cancel();
          unawaited(_subscription?.cancel() ?? Future<void>.value());
          return;
        }
        if (!widget.reducedMotion && _counts == null && !_failed) {
          setState(() => _tick++);
        }
      });
      unawaited(_load());
    });
  }

  void _progress(int done, int total) {
    if (_current() && total > 0 && done >= 0 && done <= total) {
      setState(() { _done = done; _total = total; });
    }
  }

  bool _accept(Map raw, {bool estimate = false}) {
    if (!_current()) return false;
    final counts = victoryReviewCounts(widget.match, raw);
    if (counts == null) return false;
    setState(() { _counts = counts; _estimate = estimate; });
    _timer?.cancel();
    return true;
  }

  Future<void> _load() async {
    final notifier = ref.read(appStateProvider.notifier);
    final api = notifier.apiClient;
    final match = widget.match;
    final fen = match.initialFen ?? Chess.initial.fen;
    final uid = api.authenticatedUserId;
    final cacheKey = 'game-review-v4:${uid ?? 'guest'}:${match.id}';
    final cacheAllowed = widget.owner == 'guest' || uid != null && widget.owner == 'user:$uid';
    final database = ref.read(bootstrapProvider).database;
    try {
      if (cacheAllowed) {
        for (final suffix in [':full', '']) {
          final cached = await database.getJson('$cacheKey$suffix');
          if (!_current()) return;
          if (cached != null && _accept(cached)) return;
        }
      }
      if (match.isVerifiedServer && match.mode.toLowerCase().contains('online')) {
        final token = await api.loadToken();
        final revision = api.authRevision;
        final base = api.baseUrl;
        bool current() => _current() && api.isCurrentAuth(token, revision) && api.baseUrl == base;
        if (token != null && current()) {
          // Prefer previously completed shared work, preserving server access checks.
          try {
            final response = await api.getJson('/matches/${match.id}/review')
                .timeout(const Duration(seconds: 4));
            if (!current()) return;
            for (final entry in [response['full'], response['preferred'], response['normal']]) {
              if (entry is Map && entry['verificationStatus'] == 'verified' &&
                  entry['executionEnv'] == 'server_stockfish_v1' && _accept(entry)) {
                return;
              }
            }
          } catch (_) { /* Try shared worker or local analysis. */ }
          if (!current()) return;
          final shared = await requestSharedReview(api, match.id, isCurrent: current,
            onProgress: _progress);
          if (!current()) return;
          if (shared != null && _accept(shared)) return;
        }
      }
    } catch (_) { /* A cache/network failure does not block local analysis. */ }
    if (!_current()) return;
    try {
      _subscription = GameReviewService.analyzeGameStream(
        initialFen: fen, uciMoves: match.uciMoves, isActiveRankedGame: false,
      ).listen((event) {
        if (!_current()) return;
        if (event.report == null) {
          _progress(event.done, event.total);
          return;
        }
        final report = event.report!;
        final estimate = report.analysisSource == GameReviewService.dartFallbackSource;
        // Same owner-scoped cache schema as Game Review; the review screen will
        // validate the replay and reuse it instead of starting over.
        final raw = <String, dynamic>{
          'initialFen': fen, 'openingName': report.openingName,
          'source': report.analysisSource, 'accuracyFormulaVersion': report.accuracyVersion,
          'classificationFormulaVersion': GameReviewService.classificationFormulaVersion,
          'whiteAccuracy': report.whiteAccuracy, 'blackAccuracy': report.blackAccuracy,
          'positions': report.moves.map((m) => {
            'ply': m.ply, 'playedUci': m.uci, 'side': m.playedBy == Side.white ? 'w' : 'b',
            'evalBeforeCp': m.evalBeforeCp, 'evalAfterCp': m.evalAfterCp,
            'classification': m.quality.name, 'accuracy': m.moveAccuracy, 'depth': m.actualDepth,
            if (m.accuracyInput != null) 'accuracyInput': m.accuracyInput!.toJson(),
            'bestUci': m.bestAlternativeUci, 'bestSan': m.bestAlternativeSan,
            'pvSan': m.principalVariationSan, 'explanation': m.explanation,
            'alternatives': ReviewVariation.alternativesPayload(m),
          }).toList(),
        };
        if (_accept(raw, estimate: estimate) && cacheAllowed && !estimate) {
          unawaited(database.putJson(cacheKey, raw).catchError((_) {}));
        }
      }, onError: (Object _) => _fail(), onDone: () {
        if (_counts == null) _fail();
      });
    } catch (_) { _fail(); }
  }

  void _fail() {
    if (!_current()) return;
    _timer?.cancel();
    setState(() => _failed = true);
  }

  @override
  void dispose() {
    _cancelled = true;
    _timer?.cancel();
    unawaited(_subscription?.cancel() ?? Future<void>.value());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appStateProvider);
    if (ref.read(appStateProvider.notifier).localOwnerKey != widget.owner) {
      return const SizedBox.shrink();
    }
    const text = Color(0xFFB9CFCA);
    final loading = _counts == null && !_failed && !_disabled;
    Widget countCell(MoveQuality quality, bool white) {
      final count = _counts?[quality];
      final value = count == null ? '—' : '${white ? count.$1 : count.$2}';
      final placeholder = loading && !widget.reducedMotion
          ? ['·', '••', '···'][(_tick + quality.index + (white ? 0 : 1)) % 3]
          : value;
      return SizedBox(width: 36, height: 25,
        child: Center(child: AnimatedSwitcher(
          duration: widget.reducedMotion ? Duration.zero : const Duration(milliseconds: 140),
          transitionBuilder: (child, animation) => SlideTransition(
            position: Tween(begin: const Offset(0, .6), end: Offset.zero).animate(animation),
            child: FadeTransition(opacity: animation, child: child)),
          child: Text(placeholder, key: ValueKey(placeholder),
            style: TextStyle(color: count == null ? text : Colors.white, fontWeight: FontWeight.bold)),
        )));
    }
    return DecoratedBox(decoration: BoxDecoration(
      color: const Color(0xFF182825), borderRadius: BorderRadius.circular(13)),
      child: Padding(padding: const EdgeInsets.all(12), child: Column(children: [
        Text(_disabled ? 'Open Game Review to analyze' : _failed ? 'Review unavailable · Open Game Review to retry'
            : loading ? 'Analyzing moves${_total > 0 ? ' · $_done/$_total' : '…'}'
            : _estimate ? 'Move summary · local estimate' : 'Move summary',
          style: const TextStyle(color: text, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        if (loading && _total > 0)
          LinearProgressIndicator(value: _done / _total, minHeight: 3),
        const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Row(children: [
          SizedBox(width: 36, child: Text('W', textAlign: TextAlign.center, style: TextStyle(color: text))),
          Expanded(child: Text('Move quality', textAlign: TextAlign.center, style: TextStyle(color: text))),
          SizedBox(width: 36, child: Text('B', textAlign: TextAlign.center, style: TextStyle(color: text))),
        ])),
        for (final q in [MoveQuality.brilliant, MoveQuality.great, MoveQuality.best,
            MoveQuality.excellent, MoveQuality.good, MoveQuality.book, MoveQuality.inaccuracy,
            MoveQuality.mistake, MoveQuality.missedOpportunity, MoveQuality.blunder,
            MoveQuality.forced, MoveQuality.checkmate])
          Row(children: [
            countCell(q, true),
            Expanded(child: Text('${q.badgeSymbol}  ${q.displayLabel}', textAlign: TextAlign.center,
                style: TextStyle(color: q.badgeColor, fontSize: 12))),
            countCell(q, false),
          ]),
      ])));
  }
}
