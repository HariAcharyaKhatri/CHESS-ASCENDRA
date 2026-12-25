import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/analysis/game_review_service.dart';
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
                      final fullMoves = (m.uciMoves.length / 2).ceil();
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
                            '${m.mode} • ${m.terminationReason} • $fullMoves moves',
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
      _startReviewStream();
    }
  }

  void _startReviewStream() {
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
          setState(() {
            _progressDone = evt.done;
            _progressTotal = evt.total;
            if (evt.report != null) {
              _report = evt.report;
              ref.read(appStateProvider.notifier).recordReviewStats(
                    brilliant: evt.report!.totalBrilliant,
                    great: evt.report!.totalGreat,
                  );
              unawaited(_syncReviewToServer(evt.report!));
            }
          });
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
          'moveNumber': ((m.ply - 1) ~/ 2) + 1,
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
          if (m.moveAccuracy != null) 'accuracy': m.moveAccuracy,
          'isCritical': m.quality == MoveQuality.brilliant ||
              m.quality == MoveQuality.blunder ||
              m.quality == MoveQuality.missedOpportunity,
        };
      }).toList();

      final isStockfish = report.analysisSource.toLowerCase().contains('stockfish');
      await api.postJson('/matches/${widget.match.id}/review/submit', {
        'pgnHash': pgnHash,
        'analysisLevel': 'normal',
        'engineName': isStockfish ? 'Stockfish Light' : 'Hybrid Local Dart',
        'engineVersion': isStockfish ? 'multistockfish-light' : 'depth3-qsearch',
        'accuracyFormulaVersion': GameReviewService.accuracyFormulaVersion,
        'classificationFormulaVersion': GameReviewService.classificationFormulaVersion,
        'wdlModelVersion': GameReviewService.wdlModelVersion,
        'executionEnv': 'android_on_device',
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
                    child: Text(
                      '${m.quality.badgeSymbol} ${m.quality.displayLabel.toUpperCase()}',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFF0A1218)),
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
    final fen = analyzedMove?.fenAfter ?? rawMove?.fenAfter ?? _initialFen;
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

    final arrows = <BoardArrow>[];
    if (analyzedMove != null && analyzedMove.bestAlternativeUci != null && !isPlayedBest) {
      final alt = NormalMove.fromUci(analyzedMove.bestAlternativeUci!);
      arrows.add(BoardArrow(from: alt.from, to: alt.to, color: const Color(0xCC4CA873)));
    }

    final lastFrom = analyzedMove != null
        ? NormalMove.fromUci(analyzedMove.uci).from
        : rawMove?.from;
    final lastTo = analyzedMove != null
        ? NormalMove.fromUci(analyzedMove.uci).to
        : rawMove?.to;

    final moveCount = report?.moves.length ?? rawMoves.length;
    final showProgress = report == null && _error == null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Game Review'),
        actions: [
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
          IconButton(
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
        child: Column(
          children: [
            // Chess.com-style move strip at the TOP with per-move quality badges!
            TopMoveStrip(
              moves: rawMoves,
              labelAt: _timeline.moveLabelAt,
              activeIndex: _cursor,
              analyzedMoves: report?.moves,
              onTapMove: (idx) => setState(() => _cursor = idx),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(2, 6, 2, 12),
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      report?.openingName ?? _openingPreview,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: AscendraColors.gold),
                    ),
                  ),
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
                                'Reviewing move ${_progressDone == 0 && _progressTotal > 0 ? 1 : _progressDone} / $_progressTotal',
                                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
                              ),
                              const SizedBox(height: 6),
                              LinearProgressIndicator(
                                value: _progressTotal > 0
                                    ? (_progressDone / _progressTotal).clamp(0.0, 1.0)
                                    : null,
                                color: AscendraColors.gold,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      child: Text(_error!, style: const TextStyle(color: AscendraColors.danger, fontSize: 12.5)),
                    ),
                  if (report != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Card(
                              margin: EdgeInsets.zero,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                child: Text(
                                  'White Accuracy: ${report.whiteAccuracy}%',
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Card(
                              margin: EdgeInsets.zero,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                child: Text(
                                  'Black Accuracy: ${report.blackAccuracy}%',
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  // Compact win-probability evaluation graph (mates hit edges)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
                    child: SizedBox(
                      height: 48,
                      child: Card(
                        margin: EdgeInsets.zero,
                        clipBehavior: Clip.antiAlias,
                        child: CustomPaint(
                          painter: _EvalGraphPainter(report?.evalGraphWinPercent ?? const []),
                        ),
                      ),
                    ),
                  ),
                  // Maximum-width board with outside coordinates & floating quality badge!
                  ChessBoardWidget(
                    board: pos.board,
                    sideToMove: pos.turn,
                    resolver: boot.resolver,
                    whiteArmyId: whiteArmyId,
                    blackArmyId: blackArmyId,
                    interactive: false,
                    lastFrom: lastFrom,
                    lastTo: lastTo,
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
                    arrows: arrows,
                    squareBadgeBuilder: (sq, sqSize) {
                      if (analyzedMove == null || sq != lastTo) return null;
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
                          child: Text(
                            analyzedMove.quality.badgeSymbol,
                            style: TextStyle(
                              fontSize: badgeSize * 0.48,
                              fontWeight: FontWeight.w900,
                              color: const Color(0xFF0A1218),
                              height: 1.0,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  // Move classification coaching card (tap Brilliant/any move to inspect details!)
                  if (analyzedMove != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => _showMoveDetailSheet(context, analyzedMove, boot.resolver, whiteArmyId, blackArmyId, app.highContrast),
                        child: Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: analyzedMove.quality.badgeColor,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        '${analyzedMove.quality.badgeSymbol} ${analyzedMove.quality.displayLabel.toUpperCase()}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFF0A1218),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Move ${analyzedMove.ply}: ${analyzedMove.san}'
                                        '${analyzedMove.moveAccuracy != null ? " (${analyzedMove.moveAccuracy}%)" : ""}',
                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                                      ),
                                    ),
                                    const Icon(Icons.open_in_new, size: 15, color: Colors.grey),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(analyzedMove.explanation, style: const TextStyle(fontSize: 13)),
                                if (analyzedMove.bestAlternativeSan != null && !isPlayedBest)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Text(
                                      'Best move: ${analyzedMove.bestAlternativeSan}',
                                      style: const TextStyle(fontSize: 12, color: AscendraColors.success, fontWeight: FontWeight.w700),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    )
                  else if (rawMove != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                      child: Card(
                        margin: EdgeInsets.zero,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            'Move ${rawMove.ply}: ${_timeline.moveLabelAt(_cursor)}',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                        ),
                      ),
                    ),
                  // Chess.com-style Great / Best / Good / Book / Inaccuracy / Mistake / Blunder counts
                  if (report != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                      child: _QualitySummaryCard(report: report),
                    ),
                ],
              ),
            ),
            // Clean bottom navigation bar (First / Back / Cursor / Forward / Last)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    tooltip: 'Start',
                    icon: const Icon(Icons.first_page),
                    onPressed: () => setState(() => _cursor = -1),
                  ),
                  IconButton(
                    tooltip: 'Back',
                    icon: const Icon(Icons.chevron_left),
                    onPressed: _cursor >= 0 ? () => setState(() => _cursor--) : null,
                  ),
                  Text('${_cursor + 1} / $moveCount',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                  IconButton(
                    tooltip: 'Forward',
                    icon: const Icon(Icons.chevron_right),
                    onPressed: _cursor + 1 < moveCount ? () => setState(() => _cursor++) : null,
                  ),
                  IconButton(
                    tooltip: 'End',
                    icon: const Icon(Icons.last_page),
                    onPressed: moveCount > 0 ? () => setState(() => _cursor = moveCount - 1) : null,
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
                Expanded(child: Text('Move Classifications', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))),
                SizedBox(width: 44, child: Text('White', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
                SizedBox(width: 44, child: Text('Black', textAlign: TextAlign.center, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
              ],
            ),
            const SizedBox(height: 6),
            for (final q in _tiers)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2.5),
                child: Row(
                  children: [
                    Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: q.badgeColor,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        q.badgeSymbol,
                        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF0A1218)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(q.displayLabel, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${report.countFor(Side.white, q)}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${report.countFor(Side.black, q)}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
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

    final path = Path();
    for (int i = 0; i < winPercents.length; i++) {
      final x = (i / (winPercents.length - 1)) * size.width;
      final pct = winPercents[i].clamp(0.0, 100.0) / 100.0;
      final y = size.height * (1.0 - pct);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = AscendraColors.gold
        ..strokeWidth = 2.2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _EvalGraphPainter oldDelegate) => oldDelegate.winPercents != winPercents;
}
