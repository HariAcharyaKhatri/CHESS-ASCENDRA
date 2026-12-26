import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/analysis/game_review_service.dart';
import '../../domain/analysis/review_variation.dart';
import '../../domain/updates/app_update_service.dart';
import '../../domain/chess/chess_game_controller.dart';
import '../../domain/models/bot_model.dart';
import '../../shared/widgets/chess_board_widget.dart';
import '../../shared/widgets/move_strip_widget.dart';
import '../../state/app_state.dart';

typedef ReviewStreamFactory = Stream<GameReviewProgress> Function({
  required String initialFen,
  required List<String> uciMoves,
  required bool isActiveRankedGame,
});

class GameHistoryScreen extends ConsumerStatefulWidget {
  const GameHistoryScreen({super.key});

  @override
  ConsumerState<GameHistoryScreen> createState() => _GameHistoryScreenState();
}

class _GameHistoryScreenState extends ConsumerState<GameHistoryScreen> {
  String _resultFilter = 'all'; // 'all' | 'win' | 'loss' | 'draw'
  String _modeFilter = 'all'; // 'all' | 'campaign' | 'practice' | 'online' | 'local'

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(appStateProvider).matchHistory;
    final history = all.where((m) {
      if (_resultFilter != 'all' && m.result != _resultFilter) return false;
      if (_modeFilter != 'all') {
        final lm = m.mode.toLowerCase();
        final matchMode = switch (_modeFilter) {
          'campaign' => lm.contains('campaign'),
          'practice' => lm.contains('practice') || m.isPracticeOnly,
          'online' => lm.contains('online') || lm.contains('ranked') || lm.contains('casual'),
          'local' => lm.contains('pass'),
          _ => true,
        };
        if (!matchMode) return false;
      }
      return true;
    }).toList();
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Game History')),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: Row(
              children: [
                for (final r in const [('all', 'All'), ('win', 'Wins'), ('loss', 'Losses'), ('draw', 'Draws')]) ...[
                  ChoiceChip(
                    label: Text(r.$2),
                    selected: _resultFilter == r.$1,
                    onSelected: (_) => setState(() => _resultFilter = r.$1),
                  ),
                  const SizedBox(width: 6),
                ],
                const SizedBox(width: 8),
                for (final fm in const [('all', 'Any Mode'), ('campaign', 'Campaign'), ('practice', 'Practice'), ('online', 'Online'), ('local', 'Pass & Play')]) ...[
                  ChoiceChip(
                    label: Text(fm.$2),
                    selected: _modeFilter == fm.$1,
                    onSelected: (_) => setState(() => _modeFilter = fm.$1),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          Expanded(
            child: history.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        all.isEmpty ? 'No completed games yet. Play a match to build your history!' : 'No games match your filters.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 20),
                    itemCount: history.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (ctx, i) {
                      final m = history[i];
                      final isWin = m.result == 'win';
                      final isLoss = m.result == 'loss';
                      final statusColor = isWin
                          ? AscendraColors.success
                          : (isLoss ? AscendraColors.danger : scheme.onSurfaceVariant);
                      final badge = isWin ? 'W' : (isLoss ? 'L' : 'D');
                      final fullMoves = (m.uciMoves.length + 1) ~/ 2;
                      return Card(
                        child: ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          leading: Container(
                            width: 34,
                            height: 34,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: statusColor.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: statusColor.withValues(alpha: 0.5)),
                            ),
                            child: Text(
                              badge,
                              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: statusColor),
                            ),
                          ),
                          title: Text(
                            '${m.whiteName} vs ${m.blackName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                          ),
                          subtitle: Text(
                            '${m.mode} • ${m.aiSyncLabel ?? m.terminationReason} • $fullMoves moves',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
                          ),
                          trailing: TextButton(
                            style: TextButton.styleFrom(minimumSize: const Size(64, 36)),
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => GameReviewScreen(match: m)),
                            ),
                            child: const Text('Review', style: TextStyle(fontSize: 12.5)),
                          ),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(builder: (_) => GameReviewScreen(match: m)),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class GameReviewScreen extends ConsumerStatefulWidget {
  final StoredMatchSummary match;
  final GameReviewReport? precomputedReport;
  final ReviewStreamFactory? reviewStreamFactory;

  const GameReviewScreen({
    super.key,
    required this.match,
    this.precomputedReport,
    this.reviewStreamFactory,
  });

  @override
  ConsumerState<GameReviewScreen> createState() => _GameReviewScreenState();
}

class _GameReviewScreenState extends ConsumerState<GameReviewScreen> {
  late final ChessGameController _timeline;
  late final String _openingPreview;
  GameReviewReport? _report;
  StreamSubscription<GameReviewProgress>? _reviewSub;
  int _progressDone = 0;
  int _progressTotal = 0;
  String? _error;
  int _cursor = -1; // -1 = initial position
  bool _showSummary = true;
  ReviewVariation? _variation;
  int _variationPly = 0; // zero = analyzed root, distinct from the main game cursor
  final Map<int, List<MoveAlternative>> _exploredLines = {};
  int? _loadingLinesAt;
  String? _lineError;
  final ScrollController _reviewScroll = ScrollController();
  final GlobalKey _linesKey = GlobalKey();
  bool get _analysisBlocked => AppUpdateService.isInActiveGame;

  Future<void> _revealLines() async {
    if (_showSummary) {
      setState(() => _showSummary = false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (!_reviewScroll.hasClients) return;
    // ListView estimates max extent until the tail is built, so reveal in passes.
    for (int i = 0; i < 3 && mounted; i++) {
      final target = _linesKey.currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(target, duration: const Duration(milliseconds: 180));
        return;
      }
      await _reviewScroll.animateTo(_reviewScroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
    }
  }

  void _setMainCursor(int cursor, {bool openReview = true}) {
    if (_report == null) return;
    final last = _report!.moves.length - 1;
    setState(() {
      _cursor = cursor.clamp(-1, last);
      if (openReview) _showSummary = false;
      _variation = null;
      _variationPly = 0;
      _lineError = null;
    });
  }

  void _openVariation(ReviewVariation line) {
    setState(() {
      _variation = line;
      _variationPly = 1; // show first move immediately
    });
    if (_reviewScroll.hasClients) {
      _reviewScroll.animateTo(0, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
    }
  }

  Future<void> _searchLines(AnalyzedMove move) async {
    if (_loadingLinesAt != null || _analysisBlocked) return;
    final index = _cursor;
    setState(() { _loadingLinesAt = index; _lineError = null; });
    try {
      final lines = await GameReviewService.analyzePositionLines(
        fen: move.fenBefore, isActiveRankedGame: _analysisBlocked,
      );
      if (!mounted) return;
      setState(() {
        if (lines.isNotEmpty) {
          _exploredLines[index] = lines;
        } else if (_cursor == index) {
          _lineError = 'No extra engine lines available. Saved review is unchanged.';
        }
      });
    } catch (_) {
      if (mounted && _cursor == index) setState(() => _lineError = 'Unable to analyze this position.');
    } finally {
      if (mounted) setState(() => _loadingLinesAt = null);
    }
  }

  Widget _analysisLinesCard(AnalyzedMove move) {
    final savedLines = ReviewVariation.fromMove(move);
    final extraLines = _exploredLines[_cursor] == null
        ? <ReviewVariation>[]
        : ReviewVariation.fromMove(move, extra: _exploredLines[_cursor])
            .where((line) => line.source.contains('new position search')).toList();
    final lines = [...savedLines, ...extraLines];
    final activeGame = _analysisBlocked;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Expanded(child: Text('Engine lines', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14))),
              if (_exploredLines[_cursor] == null && savedLines.length < 3) TextButton.icon(
                icon: const Icon(Icons.insights_outlined, size: 16),
                label: Text(_loadingLinesAt == _cursor ? 'Loading…' : 'More lines'),
                onPressed: _loadingLinesAt != null || activeGame ? null : () => _searchLines(move),
              ),
            ]),
            const Text('Position before the selected move · evaluation from White’s perspective', style: TextStyle(fontSize: 11.5, color: Colors.grey)),
            if (activeGame)
              const Text('Extra engine search available after leaving the active game.', style: TextStyle(fontSize: 11.5, color: Colors.grey)),
            if (_lineError != null) Text(_lineError!, style: const TextStyle(fontSize: 12, color: Colors.grey)),
            if (lines.isEmpty)
              const Text('No saved engine lines for this move.', style: TextStyle(fontSize: 12)),
            for (final line in lines) ...[
              if (line == lines.first || (extraLines.isNotEmpty && line == extraLines.first))
                Padding(padding: const EdgeInsets.only(top: 6), child: Text(extraLines.contains(line) ? 'New position search' : 'Saved review lines', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                selected: identical(line, _variation) || (_variation?.ucis.join(' ') == line.ucis.join(' ')),
                title: Text('${line.label}  ${line.evaluation}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                subtitle: Text('${line.sans.join(' ')}\n${line.depth == null ? 'Depth unrecorded' : 'Depth ${line.depth}'} · ${line.source}', style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openVariation(line),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String get _initialFen => widget.match.initialFen ?? Chess.initial.fen;

  @override
  void initState() {
    super.initState();
    // Paint board & move list immediately before depth-3 numbers arrive.
    _timeline = ChessGameController(initialFen: _initialFen, allowUndo: false, allowHints: false);
    for (final uci in widget.match.uciMoves) {
      if (!_timeline.playUci(uci)) break;
    }
    _openingPreview = GameReviewService.identifyOpening(widget.match.uciMoves);
    _progressTotal = _timeline.moves.length;
    if (_timeline.moves.isNotEmpty) {
      _cursor = _timeline.moves.length - 1;
    }

    if (widget.precomputedReport != null) {
      _report = widget.precomputedReport;
      _progressDone = _report!.moves.length;
      _progressTotal = _report!.moves.length;
      if (_report!.moves.isNotEmpty) _cursor = _report!.moves.length - 1;
    } else {
      unawaited(_loadCachedOrAnalyze());
    }
  }

  String? get _reviewCacheKey {
    final app = ref.read(appStateProvider);
    final id = ref.read(appStateProvider.notifier).apiClient.authenticatedUserId;
    if (!app.isGuest && id == null) return null;
    return 'game-review-v2:${id ?? 'guest'}:${widget.match.id}';
  }

  Future<void> _loadCachedOrAnalyze() async {
    if (widget.reviewStreamFactory != null) {
      if (mounted) _startReviewStream();
      return;
    }
    final cacheKey = _reviewCacheKey;
    if (widget.match.mode.toLowerCase().contains('online')) {
      try {
        final api = ref.read(appStateProvider.notifier).apiClient;
        final token = await api.loadToken();
        if (token != null && token.isNotEmpty) {
          final response = await api.getJson('/matches/${widget.match.id}/review')
              .timeout(const Duration(seconds: 5));
          if (!mounted) return;
          for (final entry in [response['full'], response['preferred'], response['normal']]) {
            if (entry is! Map) continue;
            final report = _decodeCachedReview(entry);
            if (report != null) {
              if (cacheKey != _reviewCacheKey) return;
              _completeReview(report);
              unawaited(_saveLocalReview(report, cacheKey));
              return;
            }
          }
        }
      } catch (_) { /* use saved on-device analysis */ }
    }
    if (cacheKey != null && mounted) {
      try {
        final cached = await ref.read(bootstrapProvider).database.getJson(cacheKey);
        if (!mounted) return;
        if (cached != null && cached['initialFen'] == _initialFen) {
          final report = _decodeCachedReview(cached);
          if (report != null) {
            if (cacheKey == _reviewCacheKey) _completeReview(report);
            return;
          }
        }
      } catch (_) { /* incompatible cache is never executed */ }
    }
    if (mounted) _startReviewStream();
  }

  void _completeReview(GameReviewReport report) {
    if (!mounted) return;
    setState(() {
      _report = report;
      _progressDone = report.moves.length;
      _progressTotal = report.moves.length;
      _cursor = report.moves.length - 1;
      _showSummary = true;
      _variation = null;
      _variationPly = 0;
      _error = null;
    });
    _recordOwnReviewStats(report);
  }

  Future<void> _saveLocalReview(GameReviewReport report, String? key) async {
    if (key == null || !mounted || key != _reviewCacheKey || widget.reviewStreamFactory != null) return;
    try {
      await ref.read(bootstrapProvider).database.putJson(key, {
        'initialFen': _initialFen, 'openingName': report.openingName,
        'source': report.analysisSource, 'accuracyFormulaVersion': report.accuracyVersion,
        'whiteAccuracy': report.whiteAccuracy, 'blackAccuracy': report.blackAccuracy,
        'positions': report.moves.map((m) => {
          'ply': m.ply, 'playedUci': m.uci, 'side': m.playedBy == Side.white ? 'w' : 'b',
          'evalBeforeCp': m.evalBeforeCp, 'evalAfterCp': m.evalAfterCp,
          'classification': m.quality.name, 'accuracy': m.moveAccuracy, 'depth': m.actualDepth,
          'bestUci': m.bestAlternativeUci, 'bestSan': m.bestAlternativeSan,
          'pvSan': m.principalVariationSan, 'explanation': m.explanation,
          'alternatives': m.alternatives.map((a) => {
            'uci': a.uci, 'san': a.san, 'evalWhiteCp': a.evalWhiteCp,
            'pvUci': a.pvUci, 'depth': a.depth, 'mateInWhite': a.mateInWhite,
          }).toList(),
        }).toList(),
      });
    } catch (_) {}
  }

  GameReviewReport? _decodeCachedReview(Map raw) {
    final positions = raw['positions'];
    final timeline = _timeline.moves;
    final source = raw['source']?.toString() ?? 'Saved ${raw['engineName'] ?? 'server'} ${raw['analysisLevel'] ?? 'game'} review';
    if (positions is! List || positions.isEmpty ||
        positions.length != timeline.length ||
        timeline.length != widget.match.uciMoves.length) {
      return null;
    }
    final whiteAccuracy = raw['whiteAccuracy'];
    final blackAccuracy = raw['blackAccuracy'];
    if ((whiteAccuracy != null && whiteAccuracy is! num) || (blackAccuracy != null && blackAccuracy is! num)) return null;
    final moves = <AnalyzedMove>[];
    final graph = <int>[];
    final graphWin = <double>[];
    for (int i = 0; i < positions.length; i++) {
      final row = positions[i];
      final move = timeline[i];
      if (row is! Map || row['ply'] != i + 1 ||
          row['playedUci'] != move.uci ||
          row['side'] != (move.movedBy == Side.white ? 'w' : 'b')) {
        return null;
      }
      final before = row['evalBeforeCp'];
      final after = row['evalAfterCp'];
      if (before is! num || after is! num) return null;
      final classification = row['classification'].toString().toLowerCase()
          .replaceAll(RegExp(r'[^a-z]'), '');
      final quality = MoveQuality.values.where((q) =>
          q.name.toLowerCase() == classification ||
          q.displayLabel.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '') == classification).firstOrNull;
      if (quality == null) return null;
      final beforeCp = before.toInt();
      final afterCp = after.toInt();
      final moverDelta = move.movedBy == Side.white ? beforeCp - afterCp : afterCp - beforeCp;
      final win = GameReviewService.winPercentFromCp(afterCp);
      if (i == 0) {
        graph.add(beforeCp);
        graphWin.add(GameReviewService.winPercentFromCp(beforeCp));
      }
      graph.add(afterCp);
      graphWin.add(win);
      moves.add(AnalyzedMove(
        ply: i + 1,
        san: move.san,
        uci: move.uci,
        fenBefore: i == 0 ? _initialFen : timeline[i - 1].fenAfter,
        fenAfter: move.fenAfter,
        playedBy: move.movedBy,
        evalBeforeCp: beforeCp,
        evalAfterCp: afterCp,
        winPercentAfter: win,
        moveAccuracy: (row['accuracy'] as num?)?.toDouble(),
        cpLoss: moverDelta < 0 ? 0 : moverDelta,
        isBookMove: quality == MoveQuality.book,
        principalVariationSan: (row['pvSan'] is List)
            ? (row['pvSan'] as List).map((e) => e.toString()).toList()
            : const [],
        bestAlternativeUci: row['bestUci']?.toString(),
        bestAlternativeSan: row['bestSan']?.toString(),
        actualDepth: (row['depth'] as num?)?.toInt(),
        quality: quality,
        alternatives: row['alternatives'] is List
            ? (row['alternatives'] as List).whereType<Map>().where((a) => a['uci'] is String && a['san'] is String && a['evalWhiteCp'] is num).map((a) => MoveAlternative(
                uci: a['uci'] as String, san: a['san'] as String, evalWhiteCp: (a['evalWhiteCp'] as num).toInt(),
                pvUci: (a['pvUci'] as List?)?.whereType<String>().toList() ?? const [],
                depth: (a['depth'] as num?)?.toInt(), mateInWhite: (a['mateInWhite'] as num?)?.toInt(),
              )).toList() : const [],
        explanation: row['explanation']?.toString() ?? 'Saved review · ${quality.displayLabel}',
        analysisSource: source,
      ));
    }
    return GameReviewReport(
      openingName: raw['openingName']?.toString() ?? _openingPreview,
      evalGraphCp: graph,
      evalGraphWinPercent: graphWin,
      moves: moves,
      whiteAccuracy: (whiteAccuracy as num?)?.toDouble(),
      blackAccuracy: (blackAccuracy as num?)?.toDouble(),
      accuracyVersion: raw['accuracyFormulaVersion']?.toString() ?? 'unversioned',
      analysisSource: source,
    );
  }

  void _startReviewStream() {
    if (_analysisBlocked) {
      setState(() => _error = 'Game analysis is unavailable while another game is active.');
      return;
    }
    unawaited(_reviewSub?.cancel() ?? Future<void>.value());
    final cacheKey = _reviewCacheKey;
    final factory = widget.reviewStreamFactory ?? GameReviewService.analyzeGameStream;
    try {
      final stream = factory(
        initialFen: _initialFen,
        uciMoves: widget.match.uciMoves,
        isActiveRankedGame: false,
      );
      _reviewSub = stream.listen(
        (evt) {
          if (!mounted) return;
          if (_report != null) return;
          if (widget.reviewStreamFactory == null && cacheKey != _reviewCacheKey) {
            setState(() => _error = 'Account changed. Reopen Game Review.');
            return;
          }
          if (evt.report != null) {
            _completeReview(evt.report!);
            unawaited(_saveLocalReview(evt.report!, cacheKey));
            unawaited(_syncReviewToServer(evt.report!));
          } else {
            setState(() {
              _progressDone = evt.done;
              _progressTotal = evt.total;
            });
          }
        },
        onDone: () {
          if (mounted && _report == null && _error == null) {
            setState(() => _error = 'Analysis ended without a complete report. Try again.');
          }
        },
        onError: (Object e) {
          if (!mounted) return;
          setState(() => _error = e.toString());
        },
      );
    } catch (e) {
      _error = e.toString();
    }
  }

  void _recordOwnReviewStats(GameReviewReport report) {
    final app = ref.read(appStateProvider);
    final names = {app.username.trim().toLowerCase(), app.displayName.trim().toLowerCase()}
        .where((name) => name.isNotEmpty).toSet();
    if (widget.match.mode.toLowerCase().contains('pass')) return;
    final isWhite = names.contains(widget.match.whiteName.trim().toLowerCase());
    final isBlack = names.contains(widget.match.blackName.trim().toLowerCase());
    if (isWhite == isBlack) return; // Never guess someone's side.
    final side = isWhite ? Side.white : Side.black;
    ref.read(appStateProvider.notifier).recordReviewStats(
      matchId: widget.match.id,
      brilliant: report.countFor(side, MoveQuality.brilliant),
      great: report.countFor(side, MoveQuality.great),
    );
  }

  /// Best-effort sync of completed on-device review into PostgreSQL shared cache.
  /// Strictly skipped for offline/local-only matches; never marks client data as verified.
  Future<void> _syncReviewToServer(GameReviewReport report) async {
    final mode = widget.match.mode.toLowerCase();
    if (!mode.contains('online')) return;
    final api = ref.read(appStateProvider.notifier).apiClient;
    try {
      final token = await api.loadToken();
      if (token == null || token.isEmpty) return;
      final existing = await api.getJson('/matches/${widget.match.id}/review');
      final jobs = existing['jobs'] as List<dynamic>? ?? const [];
      String? pgnHash;
      if (jobs.isNotEmpty && jobs.first is Map) {
        pgnHash = (jobs.first as Map)['pgnHash']?.toString();
      }
      if (pgnHash == null || pgnHash.length < 32) return;
      if (existing['full'] != null) return; // Never overwrite an existing completed full review.

      final positions = report.moves.map((m) {
        final wdl = GameReviewService.computeWdlPercentages(m.evalAfterCp);
        return {
          'ply': m.ply,
          'moveNumber': _timeline.initialFullmoveNumber + ((m.ply - 1 + (_timeline.initialSideToMove == Side.black ? 1 : 0)) ~/ 2),
          'side': m.playedBy == Side.white ? 'w' : 'b',
          'playedUci': m.uci,
          'playedSan': m.san,
          if (m.bestAlternativeUci != null) 'bestUci': m.bestAlternativeUci,
          if (m.bestAlternativeSan != null) 'bestSan': m.bestAlternativeSan,
          'evalBeforeCp': m.evalBeforeCp.clamp(-30000, 30000),
          'evalAfterCp': m.evalAfterCp.clamp(-30000, 30000),
          'pvSan': m.principalVariationSan.take(12).toList(),
          'wdl': {'white': wdl.white, 'draw': wdl.draw, 'black': wdl.black},
          'classification': m.quality.name,
          if (m.actualDepth != null) 'depth': m.actualDepth,
          if (m.moveAccuracy != null) 'accuracy': m.moveAccuracy,
          'isCritical': m.quality == MoveQuality.brilliant ||
              m.quality == MoveQuality.blunder ||
              m.quality == MoveQuality.missedOpportunity,
        };
      }).toList();

      final isStockfish = report.analysisSource.toLowerCase().contains('stockfish');
      final depths = report.moves.map((m) => m.actualDepth).whereType<int>().toList()..sort();
      await api.postJson('/matches/${widget.match.id}/review/submit', {
        'pgnHash': pgnHash,
        'analysisLevel': 'normal',
        'engineName': isStockfish ? 'Stockfish Light' : 'Hybrid Local Dart',
        'engineVersion': isStockfish ? 'multistockfish-light' : 'depth3-qsearch',
        'accuracyFormulaVersion': report.accuracyVersion,
        'classificationFormulaVersion': GameReviewService.classificationFormulaVersion,
        'wdlModelVersion': GameReviewService.wdlModelVersion,
        'executionEnv': 'android_on_device',
        if (depths.isNotEmpty) 'actualMinDepth': depths.first,
        if (depths.isNotEmpty) 'actualMaxDepth': depths.last,
        if (depths.isNotEmpty) 'actualAvgDepth': depths.reduce((a, b) => a + b) / depths.length,
        'whiteAccuracy': report.whiteAccuracy,
        'blackAccuracy': report.blackAccuracy,
        'openingName': report.openingName,
        'ecoCode': GameReviewService.identifyEcoCode(widget.match.uciMoves),
        'positions': positions,
      });
    } catch (_) {
      // Offline/unreachable cache sync must never disrupt reading the completed local review.
    }
  }

  @override
  void dispose() {
    _reviewSub?.cancel();
    _reviewScroll.dispose();
    super.dispose();
  }

  void _showMoveDetailSheet(
    BuildContext context,
    AnalyzedMove m,
    dynamic resolver,
    String whiteArmyId,
    String blackArmyId,
    bool highContrast,
  ) {
    final beforePos = Chess.fromSetup(Setup.parseFen(m.fenBefore));
    final parsed = NormalMove.fromUci(m.uci);
    String fmtCp(int cp) => cp >= 25000
        ? 'M+'
        : cp <= -25000
            ? 'M-'
            : '${cp >= 0 ? "+" : ""}${(cp / 100.0).toStringAsFixed(2)}';

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: m.quality.badgeColor,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MoveQualityGlyph(quality: m.quality, size: 13),
                        const SizedBox(width: 4),
                        Text(
                          m.quality.displayLabel.toUpperCase(),
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFF0A1218)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Move ${m.ply}: ${m.san}',
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Center(
                child: SizedBox(
                  width: 210,
                  height: 210,
                  child: ChessBoardWidget(
                    board: beforePos.board,
                    sideToMove: beforePos.turn,
                    resolver: resolver,
                    whiteArmyId: whiteArmyId,
                    blackArmyId: blackArmyId,
                    interactive: false,
                    showCoordinates: true,
                    externalCoordinates: true,
                    showLegalHighlights: false,
                    arrows: [BoardArrow(from: parsed.from, to: parsed.to, color: m.quality.badgeColor.withValues(alpha: 0.85))],
                    legalDestinationsFor: (_) => const {},
                    isPromotionMove: (_, _) => false,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(m.explanation, style: const TextStyle(fontSize: 13.5)),
              const SizedBox(height: 8),
              Text(
                'Evaluation: ${fmtCp(m.evalBeforeCp)} → ${fmtCp(m.evalAfterCp)} • Source: ${m.analysisSource}',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
              if (m.materialSacrificeCp > 0) ...[
                const SizedBox(height: 4),
                Text(
                  'Material sacrificed / offered: ${(m.materialSacrificeCp / 100.0).toStringAsFixed(1)} pawns (${m.materialSacrificeCp} cp)',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF1ECAD3)),
                ),
              ],
              if (m.principalVariationSan.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text('Continuation: ${m.principalVariationSan.join(" ")}',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              ],
              if (m.alternatives.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('Top Alternatives', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                const SizedBox(height: 4),
                for (final alt in m.alternatives)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text('${alt.san}  (${fmtCp(alt.evalWhiteCp)})', style: const TextStyle(fontSize: 12)),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final report = _report;
    final rawMoves = _timeline.moves;
    final analyzedMove = report != null && _cursor >= 0 && _cursor < report.moves.length
        ? report.moves[_cursor]
        : null;
    final rawMove = _cursor >= 0 && _cursor < rawMoves.length ? rawMoves[_cursor] : null;
    final variation = _variation;
    final inVariation = variation != null;
    final summaryBoard = report != null && _showSummary && !inVariation;
    final fen = inVariation ? variation.positions[_variationPly].fen
        : summaryBoard ? (rawMoves.isEmpty ? _initialFen : rawMoves.last.fenAfter)
        : analyzedMove?.fenAfter ?? rawMove?.fenAfter ?? _initialFen;
    final pos = Chess.fromSetup(Setup.parseFen(fen));

    final bot = widget.match.botId != null ? boot.config.botById(widget.match.botId!) : null;
    final fallbackPlayerArmy = app.cosmetics.equippedPieceSetId;
    final whiteArmyId = widget.match.whiteArmyId ??
        (bot != null && widget.match.whiteName == bot.kingName ? bot.armyId : fallbackPlayerArmy);
    final blackArmyId = widget.match.blackArmyId ??
        (bot != null && widget.match.blackName == bot.kingName ? bot.armyId : fallbackPlayerArmy);

    final isPlayedBest = analyzedMove != null &&
        analyzedMove.bestAlternativeUci != null &&
        analyzedMove.bestAlternativeUci == analyzedMove.uci;

    // A best move belongs to fenBefore, not the already-played position.
    // Its independent variation is opened explicitly instead of drawing an
    // impossible arrow on the resulting game board.
    final arrows = <BoardArrow>[];

    final branchLast = inVariation && _variationPly > 0 ? NormalMove.fromUci(variation.ucis[_variationPly - 1]) : null;
    final lastFrom = inVariation ? branchLast?.from : analyzedMove != null
        ? NormalMove.fromUci(analyzedMove.uci).from
        : rawMove?.from;
    final lastTo = inVariation ? branchLast?.to : analyzedMove != null
        ? NormalMove.fromUci(analyzedMove.uci).to
        : rawMove?.to;

    final moveCount = report?.moves.length ?? rawMoves.length;
    final showProgress = report == null && _error == null;
    final isSummaryMode = report != null && _showSummary && !inVariation;
    final currentEvalCp = inVariation
        ? variation.evalWhiteCp
        : isSummaryMode
            ? report.evalGraphCp.lastOrNull
            : analyzedMove?.evalAfterCp ?? report?.evalGraphCp.firstOrNull;
    final bestLine = analyzedMove == null || analyzedMove.bestAlternativeUci == null
        ? null
        : ReviewVariation.fromMove(analyzedMove).where((line) =>
            line.ucis.first == analyzedMove.bestAlternativeUci).firstOrNull ??
            ReviewVariation.fromLine(rootFen: analyzedMove.fenBefore,
              label: 'Saved best move', source: analyzedMove.analysisSource,
              uci: [analyzedMove.bestAlternativeUci!], evalWhiteCp: analyzedMove.evalBeforeCp,
              depth: analyzedMove.actualDepth);
    String numberedMove(int index) {
      if (index < 0 || index >= rawMoves.length) return 'Starting position';
      final n = _timeline.initialFullmoveNumber + ((index + (_timeline.initialSideToMove == Side.black ? 1 : 0)) ~/ 2);
      return '$n${rawMoves[index].movedBy == Side.white ? "." : "..."} ${rawMoves[index].san}';
    }

    Widget buildCoachCard() {
      if (!inVariation && analyzedMove != null) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _showMoveDetailSheet(context, analyzedMove, boot.resolver, whiteArmyId, blackArmyId, app.highContrast),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(
                    color: Color(0xFF5D9948),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: const Icon(Icons.lightbulb_outline, size: 22, color: Colors.white),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF4F6F8),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.black12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: analyzedMove.quality.badgeColor,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: (analyzedMove.quality == MoveQuality.brilliant ||
                                      analyzedMove.quality == MoveQuality.great ||
                                      analyzedMove.quality == MoveQuality.inaccuracy ||
                                      analyzedMove.quality == MoveQuality.mistake ||
                                      analyzedMove.quality == MoveQuality.blunder ||
                                      analyzedMove.quality == MoveQuality.checkmate)
                                  ? Text(
                                      '${analyzedMove.quality.badgeSymbol} ${analyzedMove.quality.displayLabel.toUpperCase()}',
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w900,
                                        color: Color(0xFF0A1218),
                                      ),
                                    )
                                  : Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        MoveQualityGlyph(quality: analyzedMove.quality, size: 11.5),
                                        const SizedBox(width: 3),
                                        Text(
                                          analyzedMove.quality.displayLabel.toUpperCase(),
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w900,
                                            color: Color(0xFF0A1218),
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                '${numberedMove(_cursor)}${analyzedMove.moveAccuracy != null ? " (${analyzedMove.moveAccuracy}%)" : ""}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: Color(0xFF171C22)),
                              ),
                            ),
                            const Icon(Icons.open_in_new, size: 14, color: Color(0xFF5B6775)),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          analyzedMove.explanation,
                          style: const TextStyle(fontSize: 12.5, height: 1.3, color: Color(0xFF36414D)),
                        ),
                        if (bestLine != null && !isPlayedBest)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Row(children: [
                              Expanded(child: Text('Best: ${analyzedMove.bestAlternativeSan ?? bestLine.sans.first}',
                                style: const TextStyle(fontSize: 12, color: Color(0xFF3C7A42), fontWeight: FontWeight.w800))),
                              TextButton(onPressed: () => _openVariation(bestLine), child: const Text('Show best move')),
                            ]),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }
      if (!inVariation && rawMove != null) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
          child: Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(11),
              child: Text(
                numberedMove(_cursor),
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
            ),
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(11),
            child: Text(
              inVariation
                  ? 'Exploring ${variation.label} · ${variation.evaluation}'
                  : 'Starting position — tap Next to step through your game.',
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
        ),
      );
    }

    Widget buildBoardWidget() => ChessBoardWidget(
          board: pos.board,
          sideToMove: pos.turn,
          resolver: boot.resolver,
          whiteArmyId: whiteArmyId,
          blackArmyId: blackArmyId,
          interactive: false,
          lastFrom: summaryBoard ? rawMoves.lastOrNull?.from : lastFrom,
          lastTo: summaryBoard ? rawMoves.lastOrNull?.to : lastTo,
          checkedKingSquare: pos.isCheck ? pos.board.kingOf(pos.turn) : null,
          showCoordinates: app.showCoordinates,
          externalCoordinates: true,
          showLegalHighlights: false,
          moveAnimationDuration: Duration(
            milliseconds: (240 / app.animationSpeed).round().clamp(90, 480),
          ),
          reducedMotion: app.reducedMotion,
          legalDestinationsFor: (_) => const {},
          isPromotionMove: (_, _) => false,
          arrows: isSummaryMode ? const [] : arrows,
          squareBadgeBuilder: (sq, sqSize) {
            if (isSummaryMode || inVariation || analyzedMove == null || sq != lastTo) return null;
            final badgeSize = (sqSize * 0.42).clamp(16.0, 22.0);
            return Container(
              width: badgeSize,
              height: badgeSize,
              decoration: BoxDecoration(
                color: analyzedMove.quality.badgeColor,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.4),
              ),
              child: Center(
                child: MoveQualityGlyph(
                  quality: analyzedMove.quality,
                  size: badgeSize * 0.58,
                  color: const Color(0xFF0A1218),
                ),
              ),
            );
          },
        );

    Widget buildEvalGraph() => Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
          child: SizedBox(
            height: 64,
            child: Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: LayoutBuilder(
                builder: (ctx, c) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (details) {
                    final pts = report?.evalGraphWinPercent ?? const [];
                    if (pts.length < 2 || moveCount <= 0) return;
                    final ratio = (details.localPosition.dx / c.maxWidth).clamp(0.0, 1.0);
                    final targetIdx = (ratio * moveCount).round() - 1;
                    _setMainCursor(targetIdx);
                  },
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: _EvalGraphPainter(report?.evalGraphWinPercent ?? const []),
                  ),
                ),
              ),
            ),
          ),
        );

    Widget buildProgressOrError() => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showProgress)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
                child: Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _progressTotal <= 0
                              ? 'Preparing engine…'
                              : _progressDone >= _progressTotal
                                  ? 'Finishing your review…'
                                  : 'Analyzing move ${_progressDone ~/ 2 + 1} of ${(_progressTotal + 1) ~/ 2} · ${(_progressDone * 100 / _progressTotal).floor()}%',
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: _progressTotal > 0
                              ? (_progressDone / _progressTotal).clamp(0.0, 0.99)
                              : null,
                          color: const Color(0xFF5D9948),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(_error!, style: const TextStyle(color: AscendraColors.danger, fontSize: 12.5)),
                        ),
                        TextButton(
                          onPressed: () {
                            setState(() {
                              _error = null;
                              _progressDone = 0;
                            });
                            unawaited(_loadCachedOrAnalyze());
                          },
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );

    Widget buildAccuracyBoxes() => report == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      children: [
                        Text(
                          widget.match.whiteName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'White Accuracy: ${report.whiteAccuracy == null ? 'N/A' : '${report.whiteAccuracy}%'}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: Color(0xFF0F172A)),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1B2026),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Column(
                      children: [
                        Text(
                          widget.match.blackName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white70),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Black Accuracy: ${report.blackAccuracy == null ? 'N/A' : '${report.blackAccuracy}%'}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );

    Widget buildSummaryFooter() => Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
          ),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF5D9948),
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 48),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: moveCount > 0 ? () => _setMainCursor(0, openReview: true) : null,
              icon: const Icon(Icons.chevron_right, size: 20),
              label: const Text(
                'Start Review',
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15.5),
              ),
            ),
          ),
        );

    Widget buildVariationCard() {
      final v = variation;
      if (v == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Exploring ${v.label} · ${v.evaluation}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _setMainCursor(_cursor),
                      child: const Text('Return to game'),
                    ),
                  ],
                ),
                Text(_variationPly == 0 ? 'Root position' : v.sans.take(_variationPly).join(' ')),
                const Text(
                  'Original game is unchanged. Line evaluation refers to its root, not the current replay move.',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final canGoNext = inVariation ? _variationPly < variation.ucis.length : _cursor + 1 < moveCount;
    final canGoPrev = inVariation ? _variationPly > 0 : _cursor >= 0;

    Widget buildBottomNavBar() => Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(inVariation
                ? 'Line step $_variationPly / ${variation.ucis.length}'
                : '${numberedMove(_cursor)}  ·  Move ${(_cursor + 2) ~/ 2} of ${(moveCount + 1) ~/ 2}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            Row(children: [
              IconButton(
                tooltip: inVariation ? 'Line start' : 'Start',
                icon: const Icon(Icons.first_page),
                onPressed: inVariation ? () => setState(() => _variationPly = 0) : () => _setMainCursor(-1),
              ),
              IconButton(
                tooltip: inVariation ? 'Previous line move' : 'Back',
                icon: const Icon(Icons.chevron_left),
                onPressed: canGoPrev
                    ? (inVariation ? () => setState(() => _variationPly--) : () => _setMainCursor(_cursor - 1))
                    : null,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Tooltip(
                  message: inVariation ? 'Next line move' : 'Next',
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF5D9948),
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 44),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: canGoNext
                        ? (inVariation
                            ? () => setState(() => _variationPly++)
                            : () => _setMainCursor(_cursor + 1))
                        : null,
                    icon: const Icon(Icons.chevron_right, size: 18),
                    label: Text(
                      inVariation
                          ? 'Next ($_variationPly/${variation.ucis.length})'
                          : 'Next',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: inVariation ? 'Line end' : 'End',
                icon: const Icon(Icons.last_page),
                onPressed: inVariation
                    ? () => setState(() => _variationPly = variation.ucis.length)
                    : (moveCount > 0 ? () => _setMainCursor(moveCount - 1) : null),
              ),
            ]),
          ]),
        );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Game Review'),
        actions: [
          if (report != null && !isSummaryMode && !inVariation)
            TextButton(
              onPressed: () => setState(() => _showSummary = true),
              child: const Text('Summary'),
            ),
          if (analyzedMove != null && !isSummaryMode && !inVariation)
            IconButton(
              tooltip: 'Engine lines',
              icon: const Icon(Icons.insights_outlined),
              onPressed: _revealLines,
            ),
          if (inVariation)
            IconButton(
              tooltip: 'Return to game',
              icon: const Icon(Icons.undo),
              onPressed: () => _setMainCursor(_cursor),
            ),
          IconButton(
            tooltip: 'Copy PGN',
            icon: const Icon(Icons.copy_all),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: widget.match.pgn));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('PGN copied to clipboard')),
              );
            },
          ),
          if (report != null) IconButton(
            tooltip: 'Copy FEN',
            icon: const Icon(Icons.code),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: fen));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('FEN copied to clipboard')),
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (report == null) {
              return Center(child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.insights_outlined, size: 52),
                    const SizedBox(height: 16),
                    Text(_error == null ? 'Preparing Game Review' : 'Review unavailable',
                      style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 8),
                    Text('${widget.match.whiteName} vs ${widget.match.blackName}', textAlign: TextAlign.center),
                    Text(_openingPreview, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    buildProgressOrError(),
                  ]),
                ),
              ));
            }
            final isWide = constraints.maxWidth >= 820 && constraints.maxHeight >= 360;
            if (isWide) {
              // Laptop / tablet landscape: board + vertical eval bar beside Summary or Review panel.
              final boardSize = (constraints.maxHeight - 24).clamp(280.0, (constraints.maxWidth - 465).clamp(280.0, 620.0));
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: SizedBox(
                          height: boardSize,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (currentEvalCp != null) ...[
                                _EvalBarVertical(evalCp: currentEvalCp),
                                const SizedBox(width: 8),
                              ],
                              SizedBox(
                                width: boardSize,
                                height: boardSize,
                                child: buildBoardWidget(),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 400,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        border: Border(left: BorderSide(color: Theme.of(context).dividerColor)),
                      ),
                      child: Column(
                        children: [
                          if (!isSummaryMode && !inVariation)
                            _PairedReviewStrip(
                              moves: rawMoves,
                              initialMoveNumber: _timeline.initialFullmoveNumber,
                              startsBlack: _timeline.initialSideToMove == Side.black,
                              activeIndex: _cursor,
                              analyzedMoves: report.moves,
                              onTapMove: _setMainCursor,
                            ),
                          Expanded(
                            child: ListView(
                              controller: _reviewScroll,
                              padding: const EdgeInsets.fromLTRB(2, 6, 2, 12),
                              children: isSummaryMode
                                  ? [
                                      buildEvalGraph(),
                                      buildAccuracyBoxes(),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                                        child: _QualitySummaryCard(report: report),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                                        child: Text(
                                          '${report.openingName} · ${(moveCount + 1) ~/ 2} moves\n${report.analysisSource} · ${report.accuracyVersion}',
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(fontSize: 11, color: Colors.grey),
                                        ),
                                      ),
                                    ]
                                  : [
                                      buildProgressOrError(),
                                      buildCoachCard(),
                                      if (inVariation) buildVariationCard(),
                                      buildEvalGraph(),
                                      if (analyzedMove != null && !inVariation)
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                                          child: KeyedSubtree(key: _linesKey, child: _analysisLinesCard(analyzedMove)),
                                        ),
                                    ],
                            ),
                          ),
                          isSummaryMode ? buildSummaryFooter() : buildBottomNavBar(),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            }

            // Mobile portrait:
            // Summary mode ("Game Review Now On Mobile Apps"): Board -> Accuracy -> Classifications -> Eval graph -> Start Review
            // Review mode ("Game Review Now With New Features"): Move strip -> Coach bubble ABOVE board -> Eval bar -> Board -> Next bar
            if (isSummaryMode) {
              return Column(
                children: [
                  Expanded(
                    child: ListView(
                      controller: _reviewScroll,
                      padding: const EdgeInsets.fromLTRB(2, 6, 2, 12),
                      children: [
                        buildBoardWidget(),
                        buildAccuracyBoxes(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                          child: _QualitySummaryCard(report: report),
                        ),
                        buildEvalGraph(),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text(
                            '${report.openingName} · ${(moveCount + 1) ~/ 2} moves\n${report.analysisSource} · ${report.accuracyVersion}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                        ),
                      ],
                    ),
                  ),
                  buildSummaryFooter(),
                ],
              );
            }

            return Column(
              children: [
                if (!inVariation) _PairedReviewStrip(
                  moves: rawMoves,
                  initialMoveNumber: _timeline.initialFullmoveNumber,
                  startsBlack: _timeline.initialSideToMove == Side.black,
                  activeIndex: _cursor,
                  analyzedMoves: report.moves,
                  onTapMove: _setMainCursor,
                ),
                Expanded(
                  child: ListView(
                    controller: _reviewScroll,
                    padding: const EdgeInsets.fromLTRB(2, 4, 2, 12),
                    children: [
                      buildProgressOrError(),
                      buildCoachCard(),
                      if (currentEvalCp != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
                          child: _EvalBarHorizontal(evalCp: currentEvalCp),
                        ),
                      if (inVariation)
                        Padding(padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Text('Line root evaluation · ${variation.evaluation}', style: const TextStyle(fontSize: 12))),

                      buildBoardWidget(),
                      if (inVariation) buildVariationCard(),
                      if (analyzedMove != null && !inVariation)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                          child: KeyedSubtree(key: _linesKey, child: _analysisLinesCard(analyzedMove)),
                        ),
                    ],
                  ),
                ),
                buildBottomNavBar(),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _EvalBarVertical extends StatelessWidget {
  final int evalCp;
  const _EvalBarVertical({required this.evalCp});

  @override
  Widget build(BuildContext context) {
    final whitePct = evalCp >= 25000
        ? 0.96
        : evalCp <= -25000
            ? 0.04
            : (0.5 + (evalCp.clamp(-1000, 1000) / 2000.0)).clamp(0.04, 0.96);
    final label = evalCp >= 25000
        ? 'M+'
        : evalCp <= -25000
            ? 'M-'
            : (evalCp.abs() / 100.0).toStringAsFixed(evalCp.abs() >= 1000 ? 0 : 1);
    final whiteWinning = whitePct >= 0.5;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: 24,
        color: const Color(0xFF23272C),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Align(
              alignment: Alignment.bottomCenter,
              child: FractionallySizedBox(
                heightFactor: whitePct,
                widthFactor: 1,
                child: const ColoredBox(color: Color(0xFFEEF1F5)),
              ),
            ),
            Align(
              alignment: whiteWinning ? Alignment.bottomCenter : Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: whiteWinning ? const Color(0xFF161B22) : const Color(0xFFEEF1F5),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EvalBarHorizontal extends StatelessWidget {
  final int evalCp;
  const _EvalBarHorizontal({required this.evalCp});

  @override
  Widget build(BuildContext context) {
    final whitePct = evalCp >= 25000
        ? 0.96
        : evalCp <= -25000
            ? 0.04
            : (0.5 + (evalCp.clamp(-1000, 1000) / 2000.0)).clamp(0.04, 0.96);
    final label = evalCp >= 25000
        ? 'M+'
        : evalCp <= -25000
            ? 'M-'
            : '${evalCp >= 0 ? '+' : ''}${(evalCp / 100.0).toStringAsFixed(1)}';
    return ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: Container(
        height: 11,
        color: const Color(0xFF23272C),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: whitePct,
                heightFactor: 1,
                child: const ColoredBox(color: Color(0xFFEEF1F5)),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 8.5,
                    height: 1,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFEEF1F5),
                    shadows: [Shadow(color: Colors.black87, blurRadius: 2)],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QualitySummaryCard extends StatelessWidget {
  final GameReviewReport report;
  const _QualitySummaryCard({required this.report});

  static const _tiers = [
    MoveQuality.brilliant,
    MoveQuality.great,
    MoveQuality.best,
    MoveQuality.excellent,
    MoveQuality.good,
    MoveQuality.book,
    MoveQuality.inaccuracy,
    MoveQuality.mistake,
    MoveQuality.blunder,
    MoveQuality.missedOpportunity,
    MoveQuality.forced,
  ];

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                SizedBox(width: 44, child: Text('White', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
                Expanded(child: Text('Move Classifications', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
                SizedBox(width: 44, child: Text('Black', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
              ],
            ),
            const SizedBox(height: 6),
            for (final q in _tiers)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2.5),
                child: Row(
                  children: [
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${report.countFor(Side.white, q)}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                      ),
                    ),
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 20,
                            height: 20,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: q.badgeColor,
                              shape: BoxShape.circle,
                            ),
                            child: MoveQualityGlyph(
                              quality: q,
                              size: 12.5,
                              color: const Color(0xFF0A1218),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              q.displayLabel,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${report.countFor(Side.black, q)}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EvalGraphPainter extends CustomPainter {
  final List<double> winPercents;
  const _EvalGraphPainter(this.winPercents);

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    canvas.drawLine(
      Offset(0, midY),
      Offset(size.width, midY),
      Paint()..color = Colors.grey.withValues(alpha: 0.4),
    );
    if (winPercents.length < 2) return;

    final fillWhite = Path()..moveTo(0, size.height);
    final linePath = Path();
    for (int i = 0; i < winPercents.length; i++) {
      final x = (i / (winPercents.length - 1)) * size.width;
      final pct = winPercents[i].clamp(0.0, 100.0) / 100.0;
      final y = size.height * (1.0 - pct);
      if (i == 0) {
        linePath.moveTo(x, y);
        fillWhite.lineTo(x, y);
      } else {
        linePath.lineTo(x, y);
        fillWhite.lineTo(x, y);
      }
    }
    fillWhite.lineTo(size.width, size.height);
    fillWhite.close();
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF23272C));
    canvas.drawPath(fillWhite, Paint()..color = const Color(0xFFEEF1F5));
    canvas.drawLine(
      Offset(0, midY),
      Offset(size.width, midY),
      Paint()..color = Colors.grey.withValues(alpha: 0.55),
    );
    canvas.drawPath(
      linePath,
      Paint()
        ..color = const Color(0xFF5D9948)
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _EvalGraphPainter oldDelegate) => oldDelegate.winPercents != winPercents;
}

/// Every row of chess notation is one numbered turn with White and Black half-moves.
/// Fixed pair widths make jumping to a move precise, including custom Black-to-move FENs.
class _PairedReviewStrip extends StatefulWidget {
  final List<MoveRecord> moves;
  final int initialMoveNumber;
  final bool startsBlack;
  final int activeIndex;
  final List<AnalyzedMove>? analyzedMoves;
  final ValueChanged<int> onTapMove;
  const _PairedReviewStrip({required this.moves, required this.initialMoveNumber,
    required this.startsBlack, required this.activeIndex, this.analyzedMoves, required this.onTapMove});
  @override
  State<_PairedReviewStrip> createState() => _PairedReviewStripState();
}

class _PairedReviewStripState extends State<_PairedReviewStrip> {
  static const double pairWidth = 154;
  final _controller = ScrollController();
  int get _offset => widget.startsBlack ? 1 : 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollActive());
  }
  @override
  void didUpdateWidget(covariant _PairedReviewStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeIndex != widget.activeIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollActive());
    }
  }
  void _scrollActive() {
    if (!mounted || !_controller.hasClients) return;
    final pair = widget.activeIndex < 0 ? 0 : (widget.activeIndex + _offset) ~/ 2;
    final viewport = _controller.position.viewportDimension;
    final target = (pair * pairWidth - (viewport - pairWidth) / 2).clamp(0.0, _controller.position.maxScrollExtent);
    _controller.animateTo(target, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
  }
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget cell(int index, String side) {
      if (index < 0 || index >= widget.moves.length) {
        return const Expanded(child: Center(child: Text('–')));
      }
      final active = index == widget.activeIndex;
      final quality = (widget.analyzedMoves != null && index < widget.analyzedMoves!.length)
          ? widget.analyzedMoves![index].quality : null;
      return Expanded(child: Material(
        color: active ? colors.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          key: ValueKey('review-ply-$index'),
          borderRadius: BorderRadius.circular(6),
          onTap: () => widget.onTapMove(index),
          child: Semantics(label: '$side ${widget.moves[index].san}', selected: active,
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 7),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Flexible(child: Text(widget.moves[index].san, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: active ? FontWeight.w800 : FontWeight.w500))),
                if (quality != null) ...[
                  const SizedBox(width: 2),
                  MoveQualityGlyph(quality: quality, color: quality.badgeColor, size: 10),
                ],
              ])),
          ),
        ),
      ));
    }
    final pairs = (widget.moves.length + _offset + 1) ~/ 2;
    return SizedBox(height: 44,
      child: ListView.builder(controller: _controller, scrollDirection: Axis.horizontal,
        itemExtent: pairWidth, itemCount: pairs,
        itemBuilder: (context, pair) {
          final whiteIndex = pair * 2 - _offset;
          return Container(padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(border: Border(right: BorderSide(color: colors.outlineVariant))),
            child: Row(children: [
              SizedBox(width: 26, child: Text('${widget.initialMoveNumber + pair}.',
                textAlign: TextAlign.center, style: TextStyle(color: colors.onSurfaceVariant, fontSize: 11))),
              cell(whiteIndex, 'White'), cell(whiteIndex + 1, 'Black'),
            ]),
          );
        }),
    );
  }
}
