import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/analysis/game_review_service.dart';
import '../../domain/models/bot_model.dart';
import '../../shared/widgets/chess_board_widget.dart';
import '../../state/app_state.dart';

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
  const GameReviewScreen({super.key, required this.match});

  @override
  ConsumerState<GameReviewScreen> createState() => _GameReviewScreenState();
}

class _GameReviewScreenState extends ConsumerState<GameReviewScreen> {
  late final GameReviewReport _report;
  int _cursor = -1; // -1 = initial position

  @override
  void initState() {
    super.initState();
    _report = GameReviewService.analyzeGame(
      initialFen: Chess.initial.fen,
      uciMoves: widget.match.uciMoves,
      isActiveRankedGame: false,
    );
    if (_report.moves.isNotEmpty) {
      _cursor = _report.moves.length - 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final currentMove = _cursor >= 0 && _cursor < _report.moves.length ? _report.moves[_cursor] : null;
    final fen = currentMove?.fenAfter ?? Chess.initial.fen;
    final pos = Chess.fromSetup(Setup.parseFen(fen));
    final bot = widget.match.botId != null ? boot.config.botById(widget.match.botId!) : null;
    final fallbackPlayerArmy = app.cosmetics.equippedPieceSetId;
    final whiteArmyId = widget.match.whiteArmyId ??
        (bot != null && widget.match.whiteName == bot.kingName ? bot.armyId : fallbackPlayerArmy);
    final blackArmyId = widget.match.blackArmyId ??
        (bot != null && widget.match.blackName == bot.kingName ? bot.armyId : fallbackPlayerArmy);

    final arrows = <BoardArrow>[];
    if (currentMove != null && currentMove.bestAlternativeUci != null && currentMove.bestAlternativeUci != currentMove.uci) {
      final alt = NormalMove.fromUci(currentMove.bestAlternativeUci!);
      arrows.add(BoardArrow(from: alt.from, to: alt.to, color: const Color(0xCC4CA873)));
    }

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
          Text(_report.openingName,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: AscendraColors.gold)),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text('White Accuracy: ${_report.whiteAccuracy}%',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text('Black Accuracy: ${_report.blackAccuracy}%',
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Evaluation graph
          SizedBox(
            height: 70,
            child: Card(
              child: CustomPaint(
                painter: _EvalGraphPainter(_report.evalGraphCp),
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
              Text('${_cursor + 1} / ${_report.moves.length}',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                onPressed: _cursor + 1 < _report.moves.length ? () => setState(() => _cursor++) : null,
              ),
              IconButton(
                icon: const Icon(Icons.last_page),
                onPressed: _report.moves.isNotEmpty
                    ? () => setState(() => _cursor = _report.moves.length - 1)
                    : null,
              ),
            ],
          ),
          if (currentMove != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Move ${currentMove.ply}: ${currentMove.san} — ${currentMove.quality.name.toUpperCase()}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
                    ),
                    const SizedBox(height: 4),
                    Text(currentMove.explanation, style: const TextStyle(fontSize: 13)),
                    if (currentMove.bestAlternativeSan != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text('Heuristic best candidate: ${currentMove.bestAlternativeSan}',
                            style: const TextStyle(fontSize: 12, color: AscendraColors.success)),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EvalGraphPainter extends CustomPainter {
  final List<int> evals;
  const _EvalGraphPainter(this.evals);

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    canvas.drawLine(
      Offset(0, midY),
      Offset(size.width, midY),
      Paint()..color = Colors.grey.withValues(alpha: 0.4),
    );
    if (evals.length < 2) return;

    final path = Path();
    for (int i = 0; i < evals.length; i++) {
      final x = (i / (evals.length - 1)) * size.width;
      final clamped = evals[i].clamp(-800, 800) / 800.0;
      final y = midY - clamped * (size.height * 0.42);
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
  bool shouldRepaint(covariant _EvalGraphPainter oldDelegate) => oldDelegate.evals != evals;
}
