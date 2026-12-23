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
import '../../state/app_state.dart';

typedef ReviewStreamFactory = Stream<GameReviewProgress> Function({
  required String initialFen,
  required List<String> uciMoves,
  required bool isActiveRankedGame,
});

class GameHistoryScreen extends ConsumerWidget {
  const GameHistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(appStateProvider).matchHistory;
    return Scaffold(
      appBar: AppBar(title: const Text('Game History')),
      body: history.isEmpty
          ? const Center(
              child: Text('No games recorded yet. Play a campaign or Pass & Play match!'),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(14),
              itemCount: history.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (ctx, i) {
                final m = history[i];
                return InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => GameReviewScreen(match: m)),
                  ),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          const Icon(Icons.history, color: AscendraColors.gold),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${m.whiteName} vs ${m.blackName}',
                                    style: const TextStyle(fontWeight: FontWeight.w700)),
                                Text('${m.mode} • ${m.terminationReason} • ${m.uciMoves.length} plies',
                                    style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(m.result, style: const TextStyle(fontWeight: FontWeight.w800)),
                              Text(
                                m.isPracticeOnly ? 'Practice' : '+${m.xpDelta} XP',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: m.isPracticeOnly ? Colors.grey : AscendraColors.gold,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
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

  @override
  void dispose() {
    _reviewSub?.cancel();
    super.dispose();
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
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Text(
            report?.openingName ?? _openingPreview,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AscendraColors.gold),
          ),
          if (showProgress) ...[
            const SizedBox(height: 6),
            Card(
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
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(_error!, style: const TextStyle(color: AscendraColors.danger, fontSize: 12.5)),
            ),
          const SizedBox(height: 6),
          if (report != null)
            Row(
              children: [
                Expanded(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(
                        'White Accuracy: ${report.whiteAccuracy}%',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Text(
                        'Black Accuracy: ${report.blackAccuracy}%',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 10),
          // Win-probability evaluation graph (matches accuracy formula; mates reach the edges)
          SizedBox(
            height: 70,
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: CustomPaint(
                painter: _EvalGraphPainter(report?.evalGraphWinPercent ?? const []),
              ),
            ),
          ),
          const SizedBox(height: 10),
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
            showLegalHighlights: false,
            legalDestinationsFor: (_) => const {},
            isPromotionMove: (_, _) => false,
            arrows: arrows,
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.first_page),
                onPressed: () => setState(() => _cursor = -1),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_left),
                onPressed: _cursor >= 0 ? () => setState(() => _cursor--) : null,
              ),
              Text('${_cursor + 1} / $moveCount',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                onPressed: _cursor + 1 < moveCount ? () => setState(() => _cursor++) : null,
              ),
              IconButton(
                icon: const Icon(Icons.last_page),
                onPressed: moveCount > 0 ? () => setState(() => _cursor = moveCount - 1) : null,
              ),
            ],
          ),
          if (rawMoves.isNotEmpty)
            SizedBox(
              height: 36,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: rawMoves.length,
                itemBuilder: (_, idx) {
                  final active = idx == _cursor;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(_timeline.moveLabelAt(idx), style: const TextStyle(fontSize: 12)),
                      selected: active,
                      onSelected: (_) => setState(() => _cursor = idx),
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 8),
          if (analyzedMove != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Move ${analyzedMove.ply}: ${analyzedMove.san} — ${analyzedMove.quality.name.toUpperCase()}'
                      '${analyzedMove.moveAccuracy != null ? " (${analyzedMove.moveAccuracy}%)" : ""}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                    ),
                    const SizedBox(height: 4),
                    Text(analyzedMove.explanation, style: const TextStyle(fontSize: 13)),
                    if (analyzedMove.bestAlternativeSan != null && !isPlayedBest)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text('Best move: ${analyzedMove.bestAlternativeSan}',
                            style: const TextStyle(fontSize: 12, color: AscendraColors.success)),
                      ),
                  ],
                ),
              ),
            )
          else if (rawMove != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  'Move ${rawMove.ply}: ${_timeline.moveLabelAt(_cursor)}',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                ),
              ),
            ),
        ],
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
