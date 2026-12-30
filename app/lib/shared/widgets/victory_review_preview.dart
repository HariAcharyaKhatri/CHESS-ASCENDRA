import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../domain/analysis/game_review_service.dart';
import '../../domain/analysis/prepared_game_review.dart';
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
  final bool compact;
  final Side? playerSide;
  const VictoryReviewPreview({super.key, required this.match, required this.owner,
    required this.reducedMotion, this.compact = false, this.playerSide});
  @override
  ConsumerState<VictoryReviewPreview> createState() => _VictoryReviewPreviewState();
}

class _VictoryReviewPreviewState extends ConsumerState<VictoryReviewPreview> {
  Map<MoveQuality, (int, int)>? _counts;
  PreparedGameReview? _preparation;
  Timer? _timer;
  int _tick = 0;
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
          _detachPreparation();
          return;
        }
        if (!widget.reducedMotion && _counts == null && !_failed) {
          setState(() => _tick++);
        }
      });
      _load();
    });
  }

  void _load() {
    final notifier = ref.read(appStateProvider.notifier);
    final owner = widget.owner;
    final preparation = PreparedGameReview.acquire(
      match: widget.match, owner: owner, api: notifier.apiClient,
      database: ref.read(bootstrapProvider).database,
      ownerCurrent: () => notifier.localOwnerKey == owner,
      preview: true,
    );
    _preparation = preparation;
    preparation.addListener(_onPrepared);
    _onPrepared();
  }

  void _onPrepared() {
    final prep = _preparation;
    if (!_current() || prep == null) return;
    final report = prep.report;
    if (report != null) {
      _timer?.cancel();
      setState(() {
        _counts = {for (final q in MoveQuality.values) q: (
          report.countFor(Side.white, q), report.countFor(Side.black, q))};
        _estimate = report.analysisSource == GameReviewService.dartFallbackSource;
      });
    } else if (prep.failed) {
      _timer?.cancel();
      setState(() => _failed = true);
    }
  }

  void _detachPreparation() {
    final prep = _preparation;
    _preparation = null;
    prep?.removeListener(_onPrepared);
    prep?.release();
  }

  @override
  void dispose() {
    _cancelled = true;
    _timer?.cancel();
    _detachPreparation();
    super.dispose();
  }

  Widget _compactSummary(bool loading) {
    const muted = Color(0xFFB9CFCA);
    final counts = _counts;
    int count(MoveQuality q) {
      final c = counts?[q];
      if (c == null) return 0;
      return widget.playerSide == Side.white ? c.$1 : widget.playerSide == Side.black ? c.$2 : c.$1 + c.$2;
    }
    const strong = [MoveQuality.brilliant, MoveQuality.great, MoveQuality.best,
      MoveQuality.excellent, MoveQuality.good, MoveQuality.book];
    const errors = [MoveQuality.blunder, MoveQuality.missedOpportunity, MoveQuality.mistake, MoveQuality.inaccuracy];
    final positive = strong.where((q) => count(q) > 0).toList();
    final negative = errors.where((q) => count(q) > 0).toList();
    final featured = <MoveQuality>[...positive.take(2), ...negative.take(1)];
    for (final q in [...positive, ...negative, MoveQuality.forced, MoveQuality.checkmate, MoveQuality.best, MoveQuality.good, MoveQuality.blunder]) {
      if (featured.length >= 3) break;
      if (!featured.contains(q)) featured.add(q);
    }
    final subject = widget.playerSide == null ? 'This game' : 'Your moves';
    final message = _disabled ? 'Open Game Review to analyze your moves.'
        : _failed ? 'Review unavailable. Open Game Review to retry.'
        : loading ? 'Move highlights'
        : _estimate ? '$subject · local estimate'
        : '$subject · move highlights';
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        const Icon(Icons.insights_rounded, color: muted, size: 19),
        const SizedBox(width: 7),
        Expanded(child: Text(message, style: const TextStyle(color: muted,
          fontSize: 13, fontWeight: FontWeight.w700))),
      ]),
      const SizedBox(height: 7),
      Row(children: List.generate(3, (i) {
        final q = loading ? MoveQuality.values[(_tick + i * 4) % MoveQuality.values.length] : featured[i];
        final show = counts != null;
        final color = show || loading ? q.badgeColor : muted;
        return Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
          child: Container(padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 3),
            decoration: BoxDecoration(color: const Color(0xFF23322E), borderRadius: BorderRadius.circular(14),
              border: Border.all(color: color.withValues(alpha: show ? .36 : .10))),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(height: 27, child: Center(child: AnimatedSwitcher(
                duration: widget.reducedMotion ? Duration.zero : const Duration(milliseconds: 140),
                transitionBuilder: (child, anim) => SlideTransition(
                  position: Tween(begin: const Offset(0,.8), end: Offset.zero).animate(anim),
                  child: FadeTransition(opacity: anim, child: child)),
                child: FittedBox(key: ValueKey('${q.name}-$show'), fit: BoxFit.scaleDown,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Container(width: 25, height: 25, alignment: Alignment.center,
                    decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(7)),
                    child: Text(show || loading ? q.badgeSymbol : '—',
                      style: TextStyle(color: color, fontSize: 17, fontWeight: FontWeight.w900))),
                  if (show) ...[
                    const SizedBox(width: 5),
                    Text('${count(q)}', style: TextStyle(color: color, fontSize: 20, fontWeight: FontWeight.w900)),
                  ],
                ])),
              ))),
              const SizedBox(height: 3),
              SizedBox(height: 20, child: FittedBox(fit: BoxFit.scaleDown, child: Text(show ? q.displayLabel : ' ',
                maxLines: 1, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)))),
            ]),
          ),
        ));
      })),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appStateProvider);
    if (ref.read(appStateProvider.notifier).localOwnerKey != widget.owner) {
      return const SizedBox.shrink();
    }
    const text = Color(0xFFB9CFCA);
    final loading = _counts == null && !_failed && !_disabled;
    if (widget.compact) return _compactSummary(loading);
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
            : loading ? 'Move highlights'
            : _estimate ? 'Move summary · local estimate' : 'Move summary',
          style: const TextStyle(color: text, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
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
