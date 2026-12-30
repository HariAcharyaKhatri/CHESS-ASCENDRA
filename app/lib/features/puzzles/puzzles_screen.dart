import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/chess/chess_game_controller.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/puzzles/puzzle_repository.dart';
import '../../shared/widgets/chess_board_widget.dart';
import '../../state/app_state.dart';
import '../gameplay/gameplay_screen.dart';

class PuzzlesScreen extends ConsumerStatefulWidget {
  const PuzzlesScreen({super.key});

  @override
  ConsumerState<PuzzlesScreen> createState() => _PuzzlesScreenState();
}

class _PuzzlesScreenState extends ConsumerState<PuzzlesScreen> {
  int _index = 0;
  late ChessGameController _game;
  String _feedback = '';
  bool _solved = false;
  bool _hintUsed = false;

  @override
  void initState() {
    super.initState();
    _loadPuzzle(0);
  }

  void _loadPuzzle(int idx) {
    _index = idx % PuzzleRepository.puzzles.length;
    final p = PuzzleRepository.puzzles[_index];
    _game = ChessGameController(initialFen: p.fen, allowUndo: true, allowHints: true);
    final app = ref.read(appStateProvider);
    _solved = false;
    _hintUsed = app.hintedPuzzleIds.contains(p.id);
    final practiceOnly = _hintUsed || app.solvedPuzzleIds.contains(p.id) ||
        app.failedPuzzleIds.contains(p.id);
    _feedback = practiceOnly ? '${p.description} Practice only — no rating credit.' : p.description;
  }

  void _onMove(Square from, Square to, Role? promotion) {
    if (_solved) return;
    final p = PuzzleRepository.puzzles[_index];
    final app = ref.read(appStateProvider);
    final replay = app.solvedPuzzleIds.contains(p.id);
    _hintUsed |= app.hintedPuzzleIds.contains(p.id);
    final expectedUci = p.solutionUci.first;
    final attemptedUci = '${from.name}${to.name}${promotion?.letter ?? ''}';
    final ok = _game.playSquares(from, to, promotion: promotion);
    if (!ok) return;

    if (attemptedUci == expectedUci || _game.termination == GameTermination.checkmate) {
      ref.read(appStateProvider.notifier).recordPuzzleResult(puzzleId: p.id, solved: true, assisted: _hintUsed);
      setState(() {
        _solved = true;
        _feedback = replay || _hintUsed || app.failedPuzzleIds.contains(p.id)
            ? 'Solved! Practice only — no rating or streak credit.'
            : 'Solved! Excellent tactical vision.';
      });
    } else {
      ref.read(appStateProvider.notifier).recordPuzzleResult(puzzleId: p.id, solved: false, assisted: _hintUsed);
      setState(() {
        _game.undoLastMove(plies: 1);
        _feedback = 'Not the best move — try again in practice. No further rating change.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final p = PuzzleRepository.puzzles[_index];

    return Scaffold(
      appBar: AppBar(title: const Text('Puzzles & Training')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Row(
            children: [
              Expanded(child: _MiniStat('Puzzle Rating', '${app.puzzleRating}')),
              const SizedBox(width: 8),
              Expanded(child: _MiniStat('Streak', '${app.puzzleStreak} (Best ${app.puzzleBestStreak})')),
              const SizedBox(width: 8),
              Expanded(child: _MiniStat('Solved', '${app.solvedPuzzleIds.length}/${PuzzleRepository.puzzles.length}')),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${p.title} • ${p.rating}',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 4),
                  Text(_feedback,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: _solved ? AscendraColors.success : Colors.grey.shade300,
                      )),
                  const SizedBox(height: 10),
                  ChessBoardWidget(
                    board: _game.board,
                    sideToMove: _game.turn,
                    resolver: boot.resolver,
                    whiteArmyId: app.cosmetics.equippedPieceSetId,
                    blackArmyId: app.cosmetics.opponentPieceSetId,
                    boardTheme: boot.config.themeFor(app.cosmetics.equippedBoardThemeId, highContrast: app.highContrast),
                    showCoordinates: app.showCoordinates,
                    externalCoordinates: true,
                    moveAnimationDuration: app.cosmetics.moveAnimationDuration(
                      reducedMotion: app.reducedMotion,
                      speedMultiplier: app.animationSpeed,
                    ),
                    reducedMotion: app.reducedMotion,
                    interactive: !_solved,
                    lastFrom: _game.lastMove?.from,
                    lastTo: _game.lastMove?.to,
                    checkedKingSquare: _game.checkedKingSquare,
                    legalDestinationsFor: _game.legalDestinationsFrom,
                    isPromotionMove: _game.isPromotionMove,
                    onMove: _onMove,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton.icon(
                        icon: const Icon(Icons.lightbulb_outline),
                        label: const Text('Hint'),
                        onPressed: _solved ? null : () {
                          ref.read(appStateProvider.notifier).recordPuzzleHint(p.id);
                          setState(() {
                            _hintUsed = true;
                            _feedback = 'Hint: play ${p.solutionUci.first}. Practice only — no rating credit.';
                          });
                        },
                      ),
                      ElevatedButton(
                        onPressed: () => setState(() => _loadPuzzle(_index + 1)),
                        child: const Text('Next Puzzle'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Beginner Tutorials & Drills',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 8),
          ...PuzzleRepository.beginnerTutorials.map(
            (lesson) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: ListTile(
                  leading: const Icon(Icons.menu_book_outlined, color: AscendraColors.gold),
                  title: Text(lesson.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(lesson.summary, style: const TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.play_arrow),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => GameplayScreen(
                          config: GameplayConfig(
                            mode: GameModeType.botPractice,
                            initialFen: lesson.sampleFen,
                            forcePracticeOnly: true,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final String value;
  const _MiniStat(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        child: Column(
          children: [
            Text(value, style: const TextStyle(fontWeight: FontWeight.w800, color: AscendraColors.gold)),
            Text(label, style: const TextStyle(fontSize: 10.5, color: Colors.grey)),
          ],
        ),
      ),
    );
  }
}
