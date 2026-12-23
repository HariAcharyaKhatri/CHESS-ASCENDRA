import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../core/audio/sound_haptics_service.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/ai/chess_ai_engine.dart';
import '../../domain/chess/chess_game_controller.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/progression/progression_engine.dart';
import '../../domain/relics/relic_system.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/chess_board_widget.dart';
import '../../shared/widgets/piece_asset_widget.dart';
import '../../state/app_state.dart';
import '../armies/army_screens.dart';
import '../review/review_screen.dart';

const _uuid = Uuid();

/// Formats the exact computed bot draw-decline reason.
String formatBotDrawDeclineReason({
  required int fullmoves,
  required int whiteEvalCp,
}) {
  if (fullmoves <= 10) {
    return 'Too early to draw (move $fullmoves)';
  }
  final sideLabel = whiteEvalCp >= 0 ? 'White' : 'Black';
  final absCp = whiteEvalCp.abs();
  return 'Bot evaluated the position at +$absCp for $sideLabel';
}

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
  DateTime? _lastClockTickAt;
  int _whiteMs = 0;
  int _blackMs = 0;
  bool _checkingDrawOffer = false;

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
    _lastClockTickAt = DateTime.now();
    _checkingDrawOffer = false;
    _clockTimer?.cancel();
    if (widget.config.timeControl.initialSeconds > 0) {
      _clockTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (!mounted || _game.isGameOver) return;
        final now = DateTime.now();
        final elapsed = _lastClockTickAt != null
            ? now.difference(_lastClockTickAt!).inMilliseconds.clamp(0, 5000)
            : 200;
        _lastClockTickAt = now;
        setState(() {
          if (_game.turn == Side.white) {
            _whiteMs = (_whiteMs - elapsed).clamp(0, 999999999);
            if (_whiteMs == 0) _game.adjudicateTimeout(Side.white);
          } else {
            _blackMs = (_blackMs - elapsed).clamp(0, 999999999);
            if (_blackMs == 0) _game.adjudicateTimeout(Side.black);
          }
        });
        if (_game.isGameOver) _handleGameFinished();
      });
    }

    if (widget.config.bot != null && _game.turn != widget.config.playerSide && !_game.isGameOver) {
      Future.microtask(_triggerBotMove);
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  int _materialScore(Side side) {
    int sum = 0;
    for (final sq in Square.values) {
      final p = _game.board.pieceAt(sq);
      if (p == null || p.color != side) continue;
      sum += switch (p.role) {
        Role.pawn => 1,
        Role.knight || Role.bishop => 3,
        Role.rook => 5,
        Role.queen => 9,
        Role.king => 0,
      };
    }
    return sum;
  }

  String _resolvePlayerArmyId(AppState app) {
    final chosen = app.cosmetics.equippedPieceSetId;
    if (chosen == 'standard' || chosen == 'starlight' || app.ownedArmies.containsKey(chosen)) {
      return chosen;
    }
    return 'starlight';
  }

  ({String whiteArmyId, String blackArmyId}) _resolveArmies(AppState app) {
    final playerArmy = _resolvePlayerArmyId(app);
    if (widget.config.bot != null) {
      return (
        whiteArmyId: widget.config.playerSide == Side.white ? playerArmy : widget.config.bot!.armyId,
        blackArmyId: widget.config.playerSide == Side.black ? playerArmy : widget.config.bot!.armyId,
      );
    }
    return (whiteArmyId: playerArmy, blackArmyId: playerArmy);
  }

  void _playMoveFeedback() {
    final last = _game.lastMove;
    if (last == null) return;
    final app = ref.read(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final armies = _resolveArmies(app);
    final movingArmyId = last.movedBy == Side.white ? armies.whiteArmyId : armies.blackArmyId;
    notifier.playMoveCue(
      matchId: _matchId,
      ply: last.ply,
      armyId: movingArmyId,
      movingRoleBeforeMove: last.movedRole,
      isCapture: last.capturedRole != null,
      isCastle: last.isCastle,
      isPromotion: last.promotionRole != null,
      isCheck: _game.isCheck,
      isCheckmate: _game.termination == GameTermination.checkmate,
    );
  }

  void _onPlayerMove(Square from, Square to, Role? promotion) {
    if (_aiThinking || _game.isGameOver) return;
    if (widget.config.bot != null && _game.turn != widget.config.playerSide) return;

    final movingSide = _game.turn;
    final ok = _game.playSquares(from, to, promotion: promotion);
    if (!ok) {
      ref.read(appStateProvider.notifier).playSound(AscendraSoundEvent.illegalMove);
      return;
    }

    if (widget.config.timeControl.incrementSeconds > 0) {
      final incMs = widget.config.timeControl.incrementSeconds * 1000;
      if (movingSide == Side.white) _whiteMs += incMs;
      if (movingSide == Side.black) _blackMs += incMs;
    }
    _lastClockTickAt = DateTime.now();

    _playMoveFeedback();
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
      final botSide = _game.turn;
      if (_game.playUci(move.uci) && widget.config.timeControl.incrementSeconds > 0) {
        final incMs = widget.config.timeControl.incrementSeconds * 1000;
        if (botSide == Side.white) _whiteMs += incMs;
        if (botSide == Side.black) _blackMs += incMs;
      }
      _lastClockTickAt = DateTime.now();
      _playMoveFeedback();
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

  Future<void> _handleOfferDraw() async {
    if (_game.isGameOver || _checkingDrawOffer) return;
    if (widget.config.isPassAndPlay) {
      setState(() => _game.offerDraw(_game.turn));
      return;
    }
    final bot = widget.config.bot;
    if (bot == null) return;
    if (_game.position.fullmoves <= 10) {
      _game.declineDraw();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            formatBotDrawDeclineReason(fullmoves: _game.position.fullmoves, whiteEvalCp: 0),
          ),
        ),
      );
      return;
    }
    setState(() => _checkingDrawOffer = true);
    final sideToMoveEval = await evaluatePositionDepth3Async(
      _game.fen,
      personality: bot.personality,
    );
    if (!mounted || _game.isGameOver) return;
    final botSide = widget.config.playerSide.opposite;
    final botEvalCp = _game.turn == botSide ? sideToMoveEval : -sideToMoveEval;
    final whiteEvalCp = _game.turn == Side.white ? sideToMoveEval : -sideToMoveEval;
    setState(() => _checkingDrawOffer = false);

    if (botEvalCp.abs() <= 60) {
      _game.offerDraw(widget.config.playerSide);
      if (_game.acceptDraw(botSide)) {
        _handleGameFinished();
      }
    } else {
      _game.declineDraw();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            formatBotDrawDeclineReason(fullmoves: _game.position.fullmoves, whiteEvalCp: whiteEvalCp),
          ),
        ),
      );
    }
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
    String? unlockedArmyBanner;
    String? unlockedBotBanner;
    bool hasNewJump = false;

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
      notifier.playSound(
        resStr == 'win'
            ? AscendraSoundEvent.victory
            : resStr == 'draw'
                ? AscendraSoundEvent.draw
                : AscendraSoundEvent.defeat,
        dedupeKey: '$_matchId:end',
      );
      final armies = _resolveArmies(app);
      final outcome = notifier.recordBotMatchResult(
        matchId: _matchId,
        bot: widget.config.bot!,
        result: resStr,
        requestedPractice: widget.config.isPractice,
        terminationReason: _game.terminationLabel(),
        pgn: _game.exportPgn(whiteName: whiteName, blackName: blackName),
        initialFen: _game.initialFen,
        finalFen: _game.fen,
        uciMoves: _game.uciMoves,
        whiteArmyId: armies.whiteArmyId,
        blackArmyId: armies.blackArmyId,
        whiteName: whiteName,
        blackName: blackName,
      );
      if (outcome.isPracticeOnly) {
        rewardSummary = 'Practice Only — No XP, AP, conquest progress, or army unlock awarded.';
      } else {
        rewardSummary = '+${outcome.xp} XP • +${outcome.ap} AP (provisional offline)';
        unlockedBotBanner = outcome.unlockedBotName;
        unlockedArmyBanner = outcome.unlockedArmyName;
        hasNewJump = outcome.unlockedBotName != null || ref.read(appStateProvider).hasPendingCampaignJump;
      }
    } else if (widget.config.isPassAndPlay) {
      final resStr = _game.winner == null
          ? 'draw'
          : _game.winner == Side.white
              ? 'white_win'
              : 'black_win';
      final armies = _resolveArmies(app);
      notifier.recordPassAndPlayMatch(
        result: resStr,
        terminationReason: _game.terminationLabel(),
        pgn: _game.exportPgn(whiteName: whiteName, blackName: blackName),
        initialFen: _game.initialFen,
        finalFen: _game.fen,
        uciMoves: _game.uciMoves,
        whiteArmyId: armies.whiteArmyId,
        blackArmyId: armies.blackArmyId,
      );
      rewardSummary = 'Pass & Play — Offline local game (no rating, XP, AP, or Relic credit).';
    }

    final title = _game.winner == null
        ? 'Draw'
        : widget.config.bot != null
            ? (_game.winner == widget.config.playerSide ? 'Victory!' : 'Defeat')
            : (_game.winner == Side.white ? 'White Wins!' : 'Black Wins!');

    final reviewArmies = _resolveArmies(app);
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
      initialFen: _game.initialFen,
      finalFen: _game.fen,
      uciMoves: _game.uciMoves,
      botId: widget.config.bot?.id,
      whiteArmyId: reviewArmies.whiteArmyId,
      blackArmyId: reviewArmies.blackArmyId,
      playedAt: DateTime.now(),
    );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: AscendraTheme.serifStyle(ctx, fontSize: 24)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_game.terminationLabel(), style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(rewardSummary, style: TextStyle(color: Theme.of(ctx).colorScheme.onSurfaceVariant, fontSize: 13)),
            if (unlockedBotBanner != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AscendraColors.mint.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AscendraRadii.md),
                  border: Border.all(color: AscendraColors.mint.withValues(alpha: 0.45)),
                ),
                child: Text(
                  'Next King reached: $unlockedBotBanner',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
            if (unlockedArmyBanner != null) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AscendraColors.amber.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(AscendraRadii.md),
                  border: Border.all(color: AscendraColors.amber.withValues(alpha: 0.55)),
                ),
                child: Text(
                  'Collection reward: $unlockedArmyBanner unlocked!',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AscendraColors.amber),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => GameReviewScreen(match: matchForReview)),
              );
            },
            child: const Text('Review'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              setState(_initMatch);
            },
            child: const Text('Rematch'),
          ),
          if (hasNewJump)
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (_) => const KingdomsScreen(initialView: 1)),
                );
              },
              child: const Text('Continue'),
            )
          else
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

    // Campaign defaults to the challenged King's themed board (unless high-contrast override!)
    final boardThemeId = widget.config.bot != null && widget.config.mode == GameModeType.botCampaign
        ? widget.config.bot!.armyId
        : app.cosmetics.equippedBoardThemeId;
    final boardTheme = boot.config.themeFor(boardThemeId, highContrast: app.highContrast);

    final armies = _resolveArmies(app);
    final whiteArmyId = armies.whiteArmyId;
    final blackArmyId = armies.blackArmyId;

    final topSide = _flipped ? Side.white : Side.black;
    final bottomSide = _flipped ? Side.black : Side.white;
    final topIsBot = widget.config.bot != null && topSide != widget.config.playerSide;
    final bottomIsBot = widget.config.bot != null && bottomSide != widget.config.playerSide;
    final topDiff = _materialScore(topSide) - _materialScore(topSide.opposite);
    final bottomDiff = -topDiff;
    final playerRelic = RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers);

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
            _ModeBadge('PRACTICE ONLY', AscendraColors.warning)
          else if (widget.config.isRewardEligibleConquest)
            _ModeBadge('CONQUEST', AscendraColors.gold),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            _PlayerBar(
              name: topSide == Side.white
                  ? (widget.config.bot != null && widget.config.playerSide == Side.black
                      ? widget.config.bot!.kingName
                      : app.username)
                  : (widget.config.bot != null && widget.config.playerSide == Side.white
                      ? widget.config.bot!.kingName
                      : 'Black Player'),
              subtitle: _aiThinking && topIsBot && _game.turn == topSide
                  ? 'Thinking...'
                  : (topIsBot
                      ? widget.config.bot!.armyName
                      : (topSide == Side.white ? 'White' : 'Black')),
              useKingAvatar: topIsBot,
              avatarArmyId: topIsBot
                  ? widget.config.bot!.armyId
                  : app.cosmetics.avatarArmyId,
              avatarColor: topIsBot ? topSide : app.cosmetics.avatarPieceColor,
              avatarRole: topIsBot ? Role.king : app.cosmetics.avatarPieceRole,
              relic: !topIsBot && (widget.config.bot != null || topSide == Side.white) ? playerRelic : null,
              frameColor: boardTheme.accentColor,
              clockText: widget.config.timeControl.initialSeconds > 0
                  ? _formatClock(topSide == Side.white ? _whiteMs : _blackMs)
                  : null,
              isTurn: _game.turn == topSide && !_game.isGameOver,
              materialAdv: topDiff,
              captured: _game.capturedPiecesBy(topSide),
              resolver: resolver,
              capturedArmyId: topSide == Side.white ? blackArmyId : whiteArmyId,
              capturedColor: topSide.opposite,
            ),
            if (_hintText != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                color: AscendraColors.info.withValues(alpha: 0.14),
                child: Text(
                  _hintText!,
                  style: const TextStyle(fontSize: 12, color: AscendraColors.info, fontWeight: FontWeight.w600),
                ),
              ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: ChessBoardWidget(
                    board: _game.board,
                    sideToMove: _game.turn,
                    resolver: resolver,
                    whiteArmyId: whiteArmyId,
                    blackArmyId: blackArmyId,
                    boardTheme: boardTheme,
                    showCoordinates: app.showCoordinates,
                    showLegalHighlights: app.showLegalHighlights,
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
              subtitle: _aiThinking && bottomIsBot && _game.turn == bottomSide
                  ? 'Thinking...'
                  : (bottomIsBot
                      ? widget.config.bot!.armyName
                      : (bottomSide == Side.white ? 'White' : 'Black')),
              useKingAvatar: bottomIsBot,
              avatarArmyId: bottomIsBot ? widget.config.bot!.armyId : app.cosmetics.avatarArmyId,
              avatarColor: bottomIsBot ? bottomSide : app.cosmetics.avatarPieceColor,
              avatarRole: bottomIsBot ? Role.king : app.cosmetics.avatarPieceRole,
              relic: widget.config.bot != null && !bottomIsBot ? playerRelic : null,
              frameColor: boardTheme.accentColor,
              clockText: widget.config.timeControl.initialSeconds > 0
                  ? _formatClock(bottomSide == Side.white ? _whiteMs : _blackMs)
                  : null,
              isTurn: _game.turn == bottomSide && !_game.isGameOver,
              materialAdv: bottomDiff,
              captured: _game.capturedPiecesBy(bottomSide),
              resolver: resolver,
              capturedArmyId: bottomSide == Side.white ? blackArmyId : whiteArmyId,
              capturedColor: bottomSide.opposite,
            ),
            if (_game.pendingDrawOfferBy != null && widget.config.isPassAndPlay && !_game.isGameOver)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                color: AscendraColors.amber.withValues(alpha: 0.16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_game.pendingDrawOfferBy == Side.white ? "White" : "Black"} offered a draw',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _game.declineDraw()),
                      child: const Text('Decline'),
                    ),
                    const SizedBox(width: 4),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(64, 34),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      onPressed: () {
                        final responder = _game.pendingDrawOfferBy!.opposite;
                        if (_game.acceptDraw(responder)) {
                          setState(() {});
                          _handleGameFinished();
                        }
                      },
                      child: const Text('Accept'),
                    ),
                  ],
                ),
              ),
            Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              color: Theme.of(context).colorScheme.surface,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: _game.moves.length,
                itemBuilder: (ctx, i) {
                  final label = _game.moveLabelAt(i);
                  return Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Center(
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: i == _game.moves.length - 1 ? FontWeight.w700 : FontWeight.w400,
                          color: i == _game.moves.length - 1 ? AscendraColors.gold : null,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _ActionIconButton(icon: Icons.flip, label: 'Flip', onTap: () => setState(() => _flipped = !_flipped)),
                  if (widget.config.allowUndo) _ActionIconButton(icon: Icons.undo, label: 'Undo', onTap: _undo),
                  if (widget.config.allowHints)
                    _ActionIconButton(icon: Icons.lightbulb_outline, label: 'Hint', onTap: _showHint),
                  if ((_game.canClaimThreefoldRepetition || _game.canClaimFiftyMoveRule) &&
                      (widget.config.bot == null || _game.turn == widget.config.playerSide))
                    _ActionIconButton(
                      icon: Icons.handshake_outlined,
                      label: 'Claim Draw',
                      onTap: () {
                        final claimant = widget.config.bot != null ? widget.config.playerSide : _game.turn;
                        if (_game.claimDraw(bySide: claimant)) {
                          setState(() {});
                          _handleGameFinished();
                        }
                      },
                    )
                  else
                    _ActionIconButton(
                      icon: Icons.handshake_outlined,
                      label: _checkingDrawOffer ? 'Evaluating...' : 'Draw',
                      onTap: _handleOfferDraw,
                    ),
                  if (widget.config.isPractice || widget.config.isPassAndPlay)
                    _ActionIconButton(icon: Icons.refresh, label: 'Restart', onTap: () => setState(_initMatch)),
                  _ActionIconButton(icon: Icons.flag_outlined, label: 'Resign', color: AscendraColors.danger, onTap: _confirmResign),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeBadge extends StatelessWidget {
  final String text;
  final Color color;
  const _ModeBadge(this.text, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 12),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(AscendraRadii.pill),
        border: Border.all(color: color),
      ),
      child: Text(text, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: color)),
    );
  }
}

class _PlayerBar extends StatelessWidget {
  final String name;
  final String subtitle;
  final bool useKingAvatar;
  final String avatarArmyId;
  final Side avatarColor;
  final Role avatarRole;
  final RelicTier? relic;
  final Color frameColor;
  final String? clockText;
  final bool isTurn;
  final int materialAdv;
  final List<Role> captured;
  final dynamic resolver;
  final String capturedArmyId;
  final Side capturedColor;

  const _PlayerBar({
    required this.name,
    required this.subtitle,
    this.useKingAvatar = false,
    required this.avatarArmyId,
    required this.avatarColor,
    required this.avatarRole,
    required this.relic,
    required this.frameColor,
    this.clockText,
    required this.isTurn,
    required this.materialAdv,
    required this.captured,
    required this.resolver,
    required this.capturedArmyId,
    required this.capturedColor,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Row(
        children: [
          if (useKingAvatar)
            KingAvatarWidget(
              resolver: resolver,
              armyId: avatarArmyId,
              fallbackColor: avatarColor,
              fallbackRole: avatarRole,
              frameColor: isTurn ? AscendraColors.gold : frameColor.withValues(alpha: 0.45),
              size: 40,
            )
          else
            PlayerAvatarWidget(
              resolver: resolver,
              armyId: avatarArmyId,
              pieceColor: avatarColor,
              pieceRole: avatarRole,
              frameColor: isTurn ? AscendraColors.gold : frameColor.withValues(alpha: 0.45),
              size: 40,
            ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                    ),
                    if (relic != null) ...[
                      const SizedBox(width: 5),
                      RelicBadgeWidget(tier: relic!, size: 16),
                    ],
                  ],
                ),
                Row(
                  children: [
                    Text(subtitle, style: const TextStyle(fontSize: 10.5, color: Colors.grey)),
                    const SizedBox(width: 6),
                    ...captured.take(7).map(
                          (r) => PieceAssetWidget(
                            resolver: resolver,
                            armyId: capturedArmyId,
                            color: capturedColor,
                            role: r,
                            size: 13,
                          ),
                        ),
                    if (materialAdv > 0) ...[
                      const SizedBox(width: 4),
                      Text('+$materialAdv', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: AscendraColors.gold)),
                    ],
                  ],
                ),
              ],
            ),
          ),
          if (clockText != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: isTurn ? AscendraColors.gold : Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(AscendraRadii.sm),
              ),
              child: Text(
                clockText!,
                style: TextStyle(
                  fontSize: 16,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w800,
                  color: isTurn ? const Color(0xFF141006) : null,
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

  const _ActionIconButton({required this.icon, required this.label, required this.onTap, this.color});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AscendraRadii.md),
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
