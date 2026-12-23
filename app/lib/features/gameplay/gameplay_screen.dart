import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/ai/chess_ai_engine.dart';
import '../../domain/chess/chess_game_controller.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/progression/progression_engine.dart';
import '../../shared/widgets/chess_board_widget.dart';
import '../../shared/widgets/piece_asset_widget.dart';
import '../../state/app_state.dart';
import '../review/review_screen.dart';

const _uuid = Uuid();

class GameplayConfig {
  final GameModeType mode;
  final BotEntry? bot;
  final TimeControlPreset timeControl;
  final String? initialFen;
  final Side playerSide;
  final bool forcePracticeOnly;

  const GameplayConfig({
    required this.mode,
    this.bot,
    this.timeControl = TimeControlPreset.untimed,
    this.initialFen,
    this.playerSide = Side.white,
    this.forcePracticeOnly = false,
  });

  bool get isPassAndPlay => mode == GameModeType.passAndPlay;
  bool get isPractice => mode == GameModeType.botPractice || forcePracticeOnly;
  bool get isRankedOnline => mode == GameModeType.rankedOnline;
  bool get isRewardEligibleConquest => mode == GameModeType.botCampaign && !forcePracticeOnly;
  bool get allowHints => isPractice && !isRankedOnline && !isRewardEligibleConquest;
  bool get allowUndo => (isPractice || isPassAndPlay) && !isRankedOnline && !isRewardEligibleConquest;
}

class GameplayScreen extends ConsumerStatefulWidget {
  final GameplayConfig config;
  const GameplayScreen({super.key, required this.config});

  @override
  ConsumerState<GameplayScreen> createState() => _GameplayScreenState();
}

class _GameplayScreenState extends ConsumerState<GameplayScreen> {
  late ChessGameController _game;
  final _ai = const HybridChessAiOrchestrator();
  late String _matchId;
  bool _flipped = false;
  bool _aiThinking = false;
  bool _resultShown = false;
  String? _hintText;
  Timer? _clockTimer;
  int _whiteMs = 0;
  int _blackMs = 0;

  @override
  void initState() {
    super.initState();
    _initMatch();
  }

  void _initMatch() {
    _matchId = _uuid.v4();
    _resultShown = false;
    _hintText = null;
    _aiThinking = false;
    _game = ChessGameController(
      initialFen: widget.config.initialFen,
      allowUndo: widget.config.allowUndo,
      allowHints: widget.config.allowHints,
    );
    _flipped = widget.config.playerSide == Side.black;
    _whiteMs = widget.config.timeControl.initialSeconds * 1000;
    _blackMs = widget.config.timeControl.initialSeconds * 1000;
    _clockTimer?.cancel();
    if (widget.config.timeControl.initialSeconds > 0) {
      _clockTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (!mounted || _game.isGameOver || _game.moves.length < 2) return;
        setState(() {
          if (_game.turn == Side.white) {
            _whiteMs = (_whiteMs - 200).clamp(0, 999999999);
            if (_whiteMs == 0) _game.adjudicateTimeout(Side.white);
          } else {
            _blackMs = (_blackMs - 200).clamp(0, 999999999);
            if (_blackMs == 0) _game.adjudicateTimeout(Side.black);
          }
        });
        if (_game.isGameOver) _handleGameFinished();
      });
    }

    // If playing black against bot, trigger bot's first move
    if (widget.config.bot != null && _game.turn != widget.config.playerSide && !_game.isGameOver) {
      Future.microtask(_triggerBotMove);
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  void _onPlayerMove(Square from, Square to, Role? promotion) {
    if (_aiThinking || _game.isGameOver) return;
    if (widget.config.bot != null && _game.turn != widget.config.playerSide) return;

    final movingSide = _game.turn;
    final ok = _game.playSquares(from, to, promotion: promotion);
    if (!ok) return;

    if (widget.config.timeControl.incrementSeconds > 0 && _game.moves.length > 2) {
      final incMs = widget.config.timeControl.incrementSeconds * 1000;
      if (movingSide == Side.white) _whiteMs += incMs;
      if (movingSide == Side.black) _blackMs += incMs;
    }

    setState(() {
      _hintText = null;
      if (widget.config.isPassAndPlay && ref.read(appStateProvider).autoRotatePassAndPlay) {
        _flipped = _game.turn == Side.black;
      }
    });

    if (_game.isGameOver) {
      _handleGameFinished();
    } else if (widget.config.bot != null) {
      _triggerBotMove();
    }
  }

  Future<void> _triggerBotMove() async {
    final bot = widget.config.bot;
    if (bot == null || _game.isGameOver) return;
    setState(() => _aiThinking = true);
    final depthCap = ref.read(appStateProvider).aiDepthCap;
    final move = await _ai.pickMove(
      fen: _game.fen,
      uciHistory: _game.uciMoves,
      bot: bot,
      depthCapOverride: bot.targetElo >= 2200 ? depthCap.clamp(2, 3) : null,
      simulateHumanDelay: true,
    );
    if (!mounted || _game.isGameOver) return;
    if (move != null) {
      _game.playUci(move.uci);
    }
    setState(() => _aiThinking = false);
    if (_game.isGameOver) _handleGameFinished();
  }

  Future<void> _showHint() async {
    if (!widget.config.allowHints || _game.isGameOver) return;
    final helperBot = widget.config.bot ?? ref.read(bootstrapProvider).config.bots[10];
    final move = await _ai.pickMove(
      fen: _game.fen,
      uciHistory: _game.uciMoves,
      bot: helperBot,
      depthCapOverride: 2,
      simulateHumanDelay: false,
    );
    if (!mounted || move == null) return;
    setState(() => _hintText = 'Practice Hint: ${move.san} (${move.uci})');
  }

  void _undo() {
    if (!widget.config.allowUndo || _aiThinking) return;
    final plies = widget.config.bot != null && _game.moves.length >= 2 ? 2 : 1;
    setState(() {
      _game.undoLastMove(plies: plies);
      _hintText = null;
      _resultShown = false;
    });
  }

  void _confirmResign() async {
    if (_game.isGameOver) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Resign Game?'),
        content: const Text('Are you sure you want to resign this match?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AscendraColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Resign', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      setState(() => _game.resign(widget.config.isPassAndPlay ? _game.turn : widget.config.playerSide));
      _handleGameFinished();
    }
  }

  void _handleGameFinished() {
    if (_resultShown) return;
    _resultShown = true;
    _clockTimer?.cancel();

    final app = ref.read(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    String rewardSummary = '';

    final whiteName = widget.config.bot != null
        ? (widget.config.playerSide == Side.white ? app.username : widget.config.bot!.kingName)
        : 'White Player';
    final blackName = widget.config.bot != null
        ? (widget.config.playerSide == Side.black ? app.username : widget.config.bot!.kingName)
        : 'Black Player';

    if (widget.config.bot != null) {
      final resStr = _game.winner == null
          ? 'draw'
          : _game.winner == widget.config.playerSide
              ? 'win'
              : 'loss';
      final outcome = notifier.recordBotMatchResult(
        matchId: _matchId,
        bot: widget.config.bot!,
        result: resStr,
        requestedPractice: widget.config.isPractice,
        terminationReason: _game.terminationLabel(),
        pgn: _game.exportPgn(whiteName: whiteName, blackName: blackName),
        finalFen: _game.fen,
        uciMoves: _game.uciMoves,
        whiteName: whiteName,
        blackName: blackName,
      );
      if (outcome.isPracticeOnly) {
        rewardSummary = 'Practice Only — No XP, AP, conquest progress, or army unlock awarded.';
      } else {
        rewardSummary =
            '+${outcome.xp} XP • +${outcome.ap} AP (provisional offline)'
            '${outcome.unlockedBotName != null ? '\nNext Opponent Unlocked: ${outcome.unlockedBotName}' : ''}'
            '${outcome.unlockedArmyName != null ? '\nArmy Unlocked: ${outcome.unlockedArmyName}' : ''}';
      }
    } else if (widget.config.isPassAndPlay) {
      final resStr = _game.winner == null
          ? 'draw'
          : _game.winner == Side.white
              ? 'white_win'
              : 'black_win';
      notifier.recordPassAndPlayMatch(
        result: resStr,
        terminationReason: _game.terminationLabel(),
        pgn: _game.exportPgn(whiteName: whiteName, blackName: blackName),
        finalFen: _game.fen,
        uciMoves: _game.uciMoves,
      );
      rewardSummary = 'Pass & Play — Offline local game (no rating, XP, AP, or veteran credit).';
    }

    final title = _game.winner == null
        ? 'Draw'
        : widget.config.bot != null
            ? (_game.winner == widget.config.playerSide ? 'Victory!' : 'Defeat')
            : (_game.winner == Side.white ? 'White Wins!' : 'Black Wins!');

    final matchForReview = StoredMatchSummary(
      id: _matchId,
      mode: widget.config.isPassAndPlay
          ? 'Pass & Play'
          : widget.config.isPractice
              ? 'Bot Practice'
              : 'Campaign Conquest',
      whiteName: whiteName,
      blackName: blackName,
      result: _game.resultString(),
      terminationReason: _game.terminationLabel(),
      pgn: _game.exportPgn(whiteName: whiteName, blackName: blackName),
      finalFen: _game.fen,
      uciMoves: _game.uciMoves,
      playedAt: DateTime.now(),
    );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_game.terminationLabel(), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(rewardSummary, style: TextStyle(color: Colors.grey.shade400, fontSize: 13)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => GameReviewScreen(match: matchForReview),
                ),
              );
            },
            child: const Text('Review Game'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              setState(_initMatch);
            },
            child: const Text('Rematch'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pop(context);
            },
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  String _formatClock(int ms) {
    final totalSec = (ms / 1000).ceil();
    final min = totalSec ~/ 60;
    final sec = totalSec % 60;
    return '${min.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final resolver = boot.resolver;

    final gate = widget.config.bot != null
        ? ProgressionEngine.evaluateGate(
            bot: widget.config.bot!,
            config: boot.config,
            verifiedRankedGames: app.counters.verifiedRankedGames,
          )
        : null;

    final whiteArmyId = widget.config.bot != null
        ? (widget.config.playerSide == Side.white ? app.equippedArmyId : widget.config.bot!.armyId)
        : app.equippedArmyId;
    final blackArmyId = widget.config.bot != null
        ? (widget.config.playerSide == Side.black ? app.equippedArmyId : widget.config.bot!.armyId)
        : 'standard';

    final topSide = _flipped ? Side.white : Side.black;
    final bottomSide = _flipped ? Side.black : Side.white;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.config.bot != null
              ? '${widget.config.bot!.kingName} • ${widget.config.bot!.targetElo}'
              : widget.config.isPassAndPlay
                  ? 'Pass & Play'
                  : 'Match',
        ),
        actions: [
          if (widget.config.isPractice || (gate != null && gate.isPracticeOnly))
            Container(
              margin: const EdgeInsets.only(right: 12),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AscendraColors.warning.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AscendraColors.warning),
              ),
              child: const Text(
                'PRACTICE ONLY',
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AscendraColors.warning),
              ),
            )
          else if (widget.config.isRewardEligibleConquest)
            Container(
              margin: const EdgeInsets.only(right: 12),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AscendraColors.gold.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AscendraColors.gold),
              ),
              child: const Text(
                'CONQUEST',
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AscendraColors.gold),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            _PlayerBar(
              name: topSide == Side.white
                  ? (widget.config.bot != null && widget.config.playerSide == Side.black
                      ? '${widget.config.bot!.kingName} (${widget.config.bot!.armyName})'
                      : app.username)
                  : (widget.config.bot != null && widget.config.playerSide == Side.white
                      ? '${widget.config.bot!.kingName} (${widget.config.bot!.armyName})'
                      : 'Black'),
              subtitle: _aiThinking && widget.config.bot != null && _game.turn == topSide
                  ? 'Thinking...'
                  : (topSide == Side.white ? 'White' : 'Black'),
              clockText: widget.config.timeControl.initialSeconds > 0
                  ? _formatClock(topSide == Side.white ? _whiteMs : _blackMs)
                  : null,
              isTurn: _game.turn == topSide && !_game.isGameOver,
              captured: _game.capturedPiecesBy(topSide),
              resolver: resolver,
              capturedArmyId: topSide == Side.white ? blackArmyId : whiteArmyId,
              capturedColor: topSide.opposite,
            ),
            if (_hintText != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                color: AscendraColors.info.withValues(alpha: 0.15),
                child: Text(
                  _hintText!,
                  style: const TextStyle(fontSize: 12.5, color: AscendraColors.info, fontWeight: FontWeight.w600),
                ),
              ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: ChessBoardWidget(
                    board: _game.board,
                    sideToMove: _game.turn,
                    resolver: resolver,
                    whiteArmyId: whiteArmyId,
                    blackArmyId: blackArmyId,
                    flipped: _flipped,
                    interactive: !_game.isGameOver &&
                        !_aiThinking &&
                        (widget.config.bot == null || _game.turn == widget.config.playerSide),
                    lastFrom: _game.lastMove?.from,
                    lastTo: _game.lastMove?.to,
                    checkedKingSquare: _game.checkedKingSquare,
                    legalDestinationsFor: _game.legalDestinationsFrom,
                    isPromotionMove: _game.isPromotionMove,
                    onMove: _onPlayerMove,
                  ),
                ),
              ),
            ),
            _PlayerBar(
              name: bottomSide == Side.white
                  ? (widget.config.bot != null && widget.config.playerSide == Side.black
                      ? widget.config.bot!.kingName
                      : app.username)
                  : (widget.config.bot != null && widget.config.playerSide == Side.white
                      ? widget.config.bot!.kingName
                      : (widget.config.isPassAndPlay ? 'Black Player' : app.username)),
              subtitle: bottomSide == Side.white ? 'White' : 'Black',
              clockText: widget.config.timeControl.initialSeconds > 0
                  ? _formatClock(bottomSide == Side.white ? _whiteMs : _blackMs)
                  : null,
              isTurn: _game.turn == bottomSide && !_game.isGameOver,
              captured: _game.capturedPiecesBy(bottomSide),
              resolver: resolver,
              capturedArmyId: bottomSide == Side.white ? blackArmyId : whiteArmyId,
              capturedColor: bottomSide.opposite,
            ),
            // Compact move tape
            Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              color: Theme.of(context).colorScheme.surface,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: _game.moves.length,
                itemBuilder: (ctx, i) {
                  final mv = _game.moves[i];
                  final label = i % 2 == 0 ? '${(i ~/ 2) + 1}. ${mv.san}' : mv.san;
                  return Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Center(
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: i == _game.moves.length - 1 ? FontWeight.w700 : FontWeight.w400,
                          color: i == _game.moves.length - 1 ? AscendraColors.gold : null,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            // Active gameplay action bar (zero nav clutter)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _ActionIconButton(
                    icon: Icons.flip,
                    label: 'Flip',
                    onTap: () => setState(() => _flipped = !_flipped),
                  ),
                  if (widget.config.allowUndo)
                    _ActionIconButton(icon: Icons.undo, label: 'Undo', onTap: _undo),
                  if (widget.config.allowHints)
                    _ActionIconButton(icon: Icons.lightbulb_outline, label: 'Hint', onTap: _showHint),
                  if (_game.canClaimThreefoldRepetition || _game.canClaimFiftyMoveRule)
                    _ActionIconButton(
                      icon: Icons.handshake_outlined,
                      label: 'Claim Draw',
                      onTap: () {
                        if (_game.claimDraw()) _handleGameFinished();
                      },
                    )
                  else
                    _ActionIconButton(
                      icon: Icons.handshake_outlined,
                      label: 'Draw',
                      onTap: () {
                        if (_game.isGameOver) return;
                        _game.offerDraw(_game.turn);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              widget.config.isPassAndPlay
                                  ? 'Draw offered! Tap again or accept via dialog.'
                                  : 'Bots evaluate draws based on position — draw declined in opening/unequal positions.',
                            ),
                          ),
                        );
                      },
                    ),
                  if (widget.config.isPractice || widget.config.isPassAndPlay)
                    _ActionIconButton(
                      icon: Icons.refresh,
                      label: 'Restart',
                      onTap: () => setState(_initMatch),
                    ),
                  _ActionIconButton(
                    icon: Icons.flag_outlined,
                    label: 'Resign',
                    color: AscendraColors.danger,
                    onTap: _confirmResign,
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

class _PlayerBar extends StatelessWidget {
  final String name;
  final String subtitle;
  final String? clockText;
  final bool isTurn;
  final List<Role> captured;
  final dynamic resolver;
  final String capturedArmyId;
  final Side capturedColor;

  const _PlayerBar({
    required this.name,
    required this.subtitle,
    this.clockText,
    required this.isTurn,
    required this.captured,
    required this.resolver,
    required this.capturedArmyId,
    required this.capturedColor,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: isTurn ? AscendraColors.gold.withValues(alpha: 0.2) : Colors.grey.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: isTurn ? AscendraColors.gold : Colors.transparent),
            ),
            child: Icon(Icons.shield_outlined, size: 18, color: isTurn ? AscendraColors.gold : Colors.grey),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                Row(
                  children: [
                    Text(subtitle, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                    const SizedBox(width: 6),
                    ...captured.take(8).map(
                          (r) => PieceAssetWidget(
                            resolver: resolver,
                            armyId: capturedArmyId,
                            color: capturedColor,
                            role: r,
                            size: 14,
                          ),
                        ),
                  ],
                ),
              ],
            ),
          ),
          if (clockText != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: isTurn ? AscendraColors.gold : Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                clockText!,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w800,
                  color: isTurn ? const Color(0xFF141108) : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ActionIconButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  const _ActionIconButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 10.5, color: color)),
          ],
        ),
      ),
    );
  }
}
