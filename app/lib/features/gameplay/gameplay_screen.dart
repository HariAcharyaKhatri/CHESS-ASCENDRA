import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../core/audio/sound_haptics_service.dart';
import '../../core/theme/app_theme.dart';
import '../../data/network/api_client.dart';
import '../../data/network/campaign_match_client.dart';
import '../../domain/ai/chess_ai_engine.dart';
import '../../domain/ai/bot_think_policy.dart';
import '../../domain/analysis/game_review_service.dart';
import '../../domain/chess/chess_game_controller.dart';
import '../../domain/services/premove_queue.dart';
import '../profile/settings_theme_picker.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/models/local_bot_roster.dart';
import '../../domain/models/local_bot_draft.dart';
import '../../domain/models/bot_stars.dart';
import '../../shared/widgets/local_bot_portrait.dart';
import '../../domain/models/game_history_entry.dart';
import '../history/game_history_body.dart';
import '../../domain/models/country_catalog.dart';
import '../../domain/progression/progression_engine.dart';
import '../../domain/relics/relic_system.dart';
import '../../domain/updates/app_update_service.dart';
import '../../domain/voice/voice_move_resolver.dart';
import '../../domain/voice/voice_preferences.dart';
import '../../domain/voice/voice_session_controller.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/chess_board_widget.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../shared/widgets/move_timeline_navigator.dart';
import '../../shared/widgets/piece_asset_widget.dart';
import '../../shared/widgets/post_game_result_modal.dart';
import '../../shared/widgets/post_game_actions.dart';
import '../../state/app_state.dart';
import '../armies/army_screens.dart';
import '../review/review_screen.dart';
import '../voice/voice_bar_widget.dart';
import '../voice/voice_settings_screen.dart';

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

Side resolveCampaignPlayerSide(String? serverColor, Side requestedSide) =>
    switch (serverColor) {
      'white' => Side.white,
      'black' => Side.black,
      _ => requestedSide,
    };

bool shouldContinueBotTurn({required bool hasBot, required bool gameOver,
  required Side turn, required Side playerSide}) =>
    hasBot && !gameOver && turn != playerSide;

class GameplayConfig {
  final GameModeType mode;
  final BotEntry? bot;
  final TimeControlPreset timeControl;
  final String? initialFen;
  final Side playerSide;
  final bool forcePracticeOnly;
  final bool practiceHints;
  final bool practiceTakebacks;
  final LocalBotDraft? resumeDraft;
  final Map<String, dynamic>? onlineAiOpponent;
  final WidgetBuilder? onlineNewGameBuilder;
  bool get isOnlineAi => onlineAiOpponent != null;

  const GameplayConfig({
    required this.mode,
    this.bot,
    this.timeControl = TimeControlPreset.untimed,
    this.initialFen,
    this.playerSide = Side.white,
    this.forcePracticeOnly = false,
    this.practiceHints = true,
    this.practiceTakebacks = true,
    this.resumeDraft,
    this.onlineAiOpponent,
    this.onlineNewGameBuilder,
  });

  bool get isPassAndPlay => mode == GameModeType.passAndPlay;
  bool get isPractice => mode == GameModeType.botPractice || forcePracticeOnly;
  bool get isRankedOnline => mode == GameModeType.rankedOnline;
  bool get isRewardEligibleConquest => mode == GameModeType.botCampaign && !forcePracticeOnly;
  bool get allowHints => practiceHints && !isOnlineAi && isPractice && !isRankedOnline && !isRewardEligibleConquest;
  bool get allowUndo => !isOnlineAi && (isPassAndPlay || (isPractice && practiceTakebacks)) && !isRankedOnline && !isRewardEligibleConquest;
}

class GameplayScreen extends ConsumerStatefulWidget {
  final GameplayConfig config;
  const GameplayScreen({super.key, required this.config});

  @override
  ConsumerState<GameplayScreen> createState() => _GameplayScreenState();
}

class _GameplayScreenState extends ConsumerState<GameplayScreen> with WidgetsBindingObserver {
  late ChessGameController _game;
  ChessGameController? _inspection;
  final _ai = const HybridChessAiOrchestrator();
  late String _matchId;
  late String _matchOwner;
  late String _matchPlayerName;
  late DateTime _localMatchStartedAt;
  StoredMatchSummary? _onlineAiSummary;
  bool _flipped = false;
  bool _aiThinking = false;
  bool _botEngineFailed = false;
  final _premoves = PremoveQueue();
  int _lastHumanThinkMs = 0;
  Timer? _ponderTimer;
  int _ponderGeneration = 0;
  final Stopwatch _humanTurnElapsed = Stopwatch();
  bool _resultShown = false;
  PostGameResultData? _lastResultData;
  StoredMatchSummary? _lastCompletedSummary;
  bool _lastHasNewJump = false;
  bool _resultAnimationPlayed = false;
  String? _hintText;
  int _botHints = 0;
  int _botTakebacks = 0;
  Timer? _clockTimer;
  final Stopwatch _clockElapsed = Stopwatch();
  final List<({int white, int black})> _clockBeforeMove = [];
  bool _resigning = false;
  bool _allowLeave = false;
  bool _savingDraft = false;
  bool get _isLocalBot => widget.config.isPractice && !widget.config.isOnlineAi && localBotForId(widget.config.bot?.id) != null;
  bool get _canResumeLocal => _isLocalBot && widget.config.initialFen == null;
  int _whiteMs = 0;
  int _blackMs = 0;
  bool _checkingDrawOffer = false;
  bool _serverAuthoritativeActive = false;
  bool _serverStarting = false;
  String? _serverMatchId;
  String? _serverStatusNote;
  ({String uci, int expectedPly, String idempotencyKey})? _pendingRetryMove;
  VoiceSessionController? _voice;
  bool _creatingVoice = false;
  bool _listenWhenReady = false;
  bool _showVoicePanel = false;
  bool _lowTimeWarnedWhite = false;
  bool _lowTimeWarnedBlack = false;
  Side? _resumedSide;
  Side get _playerSide => _resumedSide ?? widget.config.playerSide;

  String get _opponentRatingLabel => localBotForId(widget.config.bot?.id)?.isInfinityBoss == true ? '∞' : '$_opponentDisplayRating';
  int get _opponentDisplayRating => (widget.config.onlineAiOpponent?['rating'] as num?)?.round() ?? widget.config.bot?.targetElo ?? 1200;

  bool get _voiceEligible => isVoiceEligibleTimeControl(widget.config.timeControl);

  bool get _canUseServerCampaign {
    if (!widget.config.isRewardEligibleConquest || widget.config.bot == null) return false;
    final fen = widget.config.initialFen?.trim() ?? '';
    if (fen.isNotEmpty) return false;
    final app = ref.read(appStateProvider);
    return !app.isGuest && app.sessionActive;
  }

  CampaignMatchClient get _campaignClient =>
      CampaignMatchClient(ref.read(appStateProvider.notifier).apiClient);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initMatch(resume: widget.config.resumeDraft);
    if (_isLocalBot) {
      unawaited(() async {
        try {
          final limit = await ref.read(bootstrapProvider).prefs.getPremoveLimit();
          if (mounted) {
            setState(() => _premoves.setLimit(limit));
          }
        } catch (_) { /* Keep the single-premove default. */ }
      }());
    }
    // Phase 3: NEVER auto-initialize or activate Voice Chess on game start!
    // Every new game starts with mic OFF, recognition OFF, and voice TTS silent.
  }

  void _cancelGmPonder() {
    _ponderGeneration++;
    _ponderTimer?.cancel();
    _ponderTimer = null;
  }

  void _scheduleGmPonder() {
    _cancelGmPonder();
    final bot = widget.config.bot;
    if (!_isLocalBot || bot == null || _game.isGameOver || _game.turn != _playerSide) return;
    final tc = widget.config.timeControl;
    final remaining = tc.initialSeconds <= 0 ? null :
        (_playerSide == Side.white ? _whiteMs : _blackMs);
    if (!canPonderGm(grandmaster: localBotForId(bot.id)?.isGrandmaster == true,
        initialSeconds: tc.initialSeconds, incrementSeconds: tc.incrementSeconds,
        remainingMs: remaining)) {
      return;
    }
    final generation = _ponderGeneration;
    final fen = _game.fen;
    _ponderTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted || generation != _ponderGeneration || _game.fen != fen) return;
      final commands = StockfishUciAdapter.buildUciCommands(fen: fen,
        uciHistory: _game.uciMoves, initialFen: _game.initialFen, bot: bot,
        moveTimeMs: 1800, gmMultiPv: 3);
      unawaited(SharedStockfishService.instance.searchUci(
        setOptions: commands.takeWhile((c) => !c.startsWith('position ')).toList(),
        positionCommand: commands[commands.length - 2], goCommand: commands.last,
        preserveHashOnCancel: true, timeout: const Duration(seconds: 6),
        isCancelled: () => !mounted || generation != _ponderGeneration ||
          _game.fen != fen || _game.turn != _playerSide,
      ).then<void>((_) {}, onError: (Object _) {}));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      // Phase 3: Entering background stops recording AND revokes active mic session consent.
      _voice?.deactivateSession();
      _cancelGmPonder();
      _humanTurnElapsed.stop();
      if (_showVoicePanel && mounted) {
        setState(() => _showVoicePanel = false);
      }
    }
    if (state == AppLifecycleState.resumed && mounted && !_game.isGameOver &&
        _game.turn == _playerSide && !_aiThinking) {
      _humanTurnElapsed.start();
      _scheduleGmPonder();
    }
    // Returning from background NEVER automatically reactivates the microphone.
  }

  Future<void> _ensureVoiceController({bool startListeningAfter = false}) async {
    if (!mounted || !_voiceEligible) return;
    _listenWhenReady |= startListeningAfter;
    if (_creatingVoice) return;
    if (_voice == null) {
      _creatingVoice = true;
      final prefs = ref.read(appStateProvider).voicePreferences;
      final ctrl = await VoiceSessionController.create(
        initialPreferences: prefs,
        initialSessionConsent: false,
        callbacks: VoiceSessionCallbacks(
          currentSnapshot: () => VoiceTurnSnapshot(
            gameId: _matchId,
            fen: _game.fen,
            ply: _game.moves.length,
            turn: _game.turn,
          ),
          currentGame: () => _game,
          playerSide: () => widget.config.isPassAndPlay ? _game.turn : _playerSide,
          isMyTurn: () =>
              _inspection == null && !_game.isGameOver &&
              !_aiThinking &&
              !_serverStarting &&
              !_checkingDrawOffer &&
              _pendingRetryMove == null &&
              (widget.config.bot == null || _game.turn == _playerSide),
          myTimeMs: () => (widget.config.isPassAndPlay ? _game.turn : _playerSide) == Side.white
              ? _whiteMs
              : _blackMs,
          opponentTimeMs: () => (widget.config.isPassAndPlay ? _game.turn : _playerSide) == Side.white
              ? _blackMs
              : _whiteMs,
          canUndo: () => widget.config.allowUndo,
          canRestart: () => !widget.config.isOnlineAi && (widget.config.isPractice || widget.config.isPassAndPlay),
          submitMove: _onPlayerMove,
          onFlipBoard: () => setState(() => _flipped = !_flipped),
          onOfferDraw: _handleOfferDraw,
          onAcceptDraw: () {
            if (_game.pendingDrawOfferBy != null &&
                _game.acceptDraw(_game.pendingDrawOfferBy!.opposite)) {
              setState(() {});
              _handleGameFinished();
            }
          },
          onDeclineDraw: () {
            final mySide = widget.config.isPassAndPlay ? _game.turn : _playerSide;
            if (_game.isGameOver || _game.pendingDrawOfferBy == null ||
                (!widget.config.isPassAndPlay && _game.pendingDrawOfferBy == mySide)) {
              return false;
            }
            setState(() => _game.declineDraw());
            return true;
          },
          onResign: () => unawaited(_resignCurrentGame()),
          onUndo: _undo,
          onRestart: () => _restartMatch(),
        ),
      ).whenComplete(() => _creatingVoice = false);
      if (!mounted) {
        ctrl.dispose();
        return;
      }
      setState(() => _voice = ctrl);
    }
    final voice = _voice!;
    final requested = _listenWhenReady;
    _listenWhenReady = false;
    final current = ref.read(appStateProvider).voicePreferences;
    voice.updatePreferences(current, autoStart: false);
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      await voice.deactivateSession();
    } else if (requested) {
      await voice.activateHandsFreeSession();
    }
  }

  Future<void> _openVoiceSettings() async {
    await _voice?.deactivateSession();
    if (!mounted) return;
    setState(() => _showVoicePanel = false);
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const VoiceChessSettingsScreen()));
  }

  Future<void> _toggleVoicePanel() async {
    if (!_voiceEligible) return;
    if (_showVoicePanel || (_voice?.sessionConsentActive ?? false)) {
      await _voice?.deactivateSession();
      if (!mounted) return;
      setState(() => _showVoicePanel = false);
      return;
    }
    setState(() => _showVoicePanel = true);
    if (_voice == null) {
      await _ensureVoiceController(startListeningAfter: true);
    } else {
      await _voice!.activateHandsFreeSession();
    }
  }

  Future<void> _toggleMic() async {
    await _toggleVoicePanel();
  }

  void _initMatch({LocalBotDraft? resume}) {
    _premoves.clear();
    _cancelGmPonder();
    AppUpdateService.setActiveGame(true, owner: this);
    _voice?.deactivateSession();
    _showVoicePanel = false;
    _matchId = _uuid.v4();
    _matchOwner = ref.read(appStateProvider.notifier).localOwnerKey;
    final player = ref.read(appStateProvider);
    _matchPlayerName = player.displayName.trim().isNotEmpty ? player.displayName : player.username;
    _localMatchStartedAt = DateTime.now().toUtc();
    _onlineAiSummary = null;
    _resumedSide = null;
    _inspection = null;
    _resultShown = false;
    _lastResultData = null;
    _lastCompletedSummary = null;
    _lastHasNewJump = false;
    _resultAnimationPlayed = false;
    _hintText = null;
    _botHints = 0;
    _botTakebacks = 0;
    _aiThinking = false;
    _botEngineFailed = false;
    _lastHumanThinkMs = 0;
    _humanTurnElapsed..stop()..reset();
    _game = ChessGameController(
      initialFen: widget.config.initialFen,
      allowUndo: widget.config.allowUndo,
      allowHints: widget.config.allowHints,
    );
    if (resume != null && _isLocalBot && resume.botId == widget.config.bot?.id) {
      final replay = ChessGameController(allowUndo: widget.config.allowUndo, allowHints: widget.config.allowHints);
      var valid = true;
      for (final uci in resume.moves) {
        if (!replay.playUci(uci)) { valid = false; break; }
      }
      if (valid && !replay.isGameOver) {
        _game = replay;
        _matchId = resume.id;
        _resumedSide = resume.side == 'black' ? Side.black : Side.white;
        _localMatchStartedAt = DateTime.parse(resume.startedAt).toUtc();
        _botHints = resume.hintsUsed;
        _botTakebacks = resume.takebacksUsed;
      }
    }
    _flipped = _playerSide == Side.black;
    if (_game.turn == _playerSide) _humanTurnElapsed.start();
    _whiteMs = widget.config.timeControl.initialSeconds * 1000;
    _blackMs = widget.config.timeControl.initialSeconds * 1000;
    _clockElapsed..reset()..start();
    _clockBeforeMove.clear();
    if (resume != null && _matchId == resume.id && _isLocalBot) {
      _whiteMs = resume.whiteMs;
      _blackMs = resume.blackMs;
      _clockBeforeMove.addAll(resume.clockHistory);
    }
    _checkingDrawOffer = false;
    _lowTimeWarnedWhite = false;
    _lowTimeWarnedBlack = false;
    _serverAuthoritativeActive = false;
    _resigning = false;
    _serverStarting = false;
    _serverMatchId = null;
    _serverStatusNote = null;
    _pendingRetryMove = null;
    if (_canUseServerCampaign) _clockElapsed.stop();
    _restartClockTimer();


    if (_canUseServerCampaign) {
      Future.microtask(_bootstrapServerCampaignMatch);
    } else if (widget.config.bot != null && _game.turn != _playerSide && !_game.isGameOver) {
      Future.microtask(_triggerBotMove);
    } else {
      _voice?.onTurnChanged();
      _scheduleGmPonder();
    }
  }

  void _restartClockTimer() {
    _clockTimer?.cancel();
    if (widget.config.timeControl.initialSeconds <= 0) return;
    _clockTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!mounted || _game.isGameOver || _serverStarting) return;
      final previous = _game.turn == Side.white ? _whiteMs : _blackMs;
      _settleClock();
      final remaining = _game.turn == Side.white ? _whiteMs : _blackMs;
      if (_game.isGameOver || (previous / 1000).ceil() != (remaining / 1000).ceil()) {
        setState(() {});
      }
      if (_game.isGameOver) _handleGameFinished();
    });
  }

  /// Deduct the entire elapsed interval from the side that actually owned it.
  /// A delayed callback does not grant extra time.
  void _settleClock() {
    if (widget.config.timeControl.initialSeconds <= 0 || !_clockElapsed.isRunning) return;
    final elapsed = _clockElapsed.elapsedMilliseconds;
    _clockElapsed.reset();
    if (_game.isGameOver) return;
    final side = _game.turn;
    if (side == Side.white) {
      _whiteMs = consumeClockMs(_whiteMs, elapsed);
      if (_whiteMs > 0 && _whiteMs <= 15000 && !_lowTimeWarnedWhite) {
        _lowTimeWarnedWhite = true;
        if (widget.config.bot == null || _playerSide == side) _voice?.announceLowTime(_whiteMs);
      }
      if (_whiteMs == 0) _game.adjudicateTimeout(side);
    } else {
      _blackMs = consumeClockMs(_blackMs, elapsed);
      if (_blackMs > 0 && _blackMs <= 15000 && !_lowTimeWarnedBlack) {
        _lowTimeWarnedBlack = true;
        if (widget.config.bot == null || _playerSide == side) _voice?.announceLowTime(_blackMs);
      }
      if (_blackMs == 0) _game.adjudicateTimeout(side);
    }
  }

  Future<void> _bootstrapServerCampaignMatch() async {
    final bot = widget.config.bot;
    if (bot == null || !mounted) return;
    setState(() {
      _serverStarting = true;
      _aiThinking = true;
      _serverStatusNote = 'Preparing match…';
    });
    try {
      final active = await _campaignClient.listActiveMatches(botId: bot.id);
      if (!mounted) return;
      final resumable = active
          .where((m) =>
              m['mode'] == 'bot_campaign' &&
              m['isCustomPosition'] != true &&
              m['status'] == 'active')
          .firstOrNull;
      if (resumable != null && resumable['id'] != null) {
        final sid = resumable['id'].toString();
        final pColor = resolveCampaignPlayerSide(resumable['playerColor']?.toString(), widget.config.playerSide);
        _matchId = sid;
        _serverMatchId = sid;
        _resumedSide = pColor;
        _flipped = pColor == Side.black;
        final rawMoves = (resumable['moves'] as List?) ?? const [];
        for (final mv in rawMoves) {
          if (mv is Map && mv['uci'] != null) {
            _game.playUci(mv['uci'].toString());
          }
        }
        setState(() {
          _serverAuthoritativeActive = true;
          _serverStarting = false;
          _aiThinking = false;
          _clockElapsed..reset()..start();
          _serverStatusNote = rawMoves.isNotEmpty
              ? 'Game resumed'
              : null;
        });
        _voice?.onTurnChanged();
        return;
      }

      final started = await _campaignClient.startMatch(
        botId: bot.id,
        mode: 'campaign',
        playerColor: _playerSide == Side.black ? 'black' : 'white',
      );
      if (!mounted) return;
      _matchId = started.matchId;
      _serverMatchId = started.matchId;
      if (started.openingBotMoveUci != null && started.openingBotMoveUci!.isNotEmpty) {
        _game.playUci(started.openingBotMoveUci!);
      }
      setState(() {
        _serverAuthoritativeActive = started.verificationLevel == 'server_authoritative' && !started.forcedPracticeOnly;
        _serverStarting = false;
        _aiThinking = false;
        _clockElapsed..reset()..start();
        _serverStatusNote = started.forcedPracticeOnly
            ? 'Practice game'
            : null;
      });
      _voice?.onTurnChanged();
    } catch (_) {
      if (!mounted) return;
      // Gracefully fall back to offline on-device engine (strictly provisional, zero server rewards).
      setState(() {
        _serverAuthoritativeActive = false;
        _serverStarting = false;
        _aiThinking = false;
        _clockElapsed..reset()..start();
        _serverStatusNote = 'Offline practice';
      });
      if (_game.turn != _playerSide && !_game.isGameOver) {
        unawaited(_triggerBotMove());
      } else {
        _voice?.onTurnChanged();
      }
    }
  }

  void _restartMatch() {
    if (_canResumeLocal) {
      final owner = _matchOwner, id = _matchId;
      unawaited(ref.read(appStateProvider.notifier).clearLocalBotDraft(owner, matchId: id));
    }
    setState(_initMatch);
  }

  Future<void> _leaveLocalGame() async {
    if (_savingDraft || !mounted) return;
    _cancelGmPonder();
    if (!_canResumeLocal || _game.isGameOver) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _savingDraft = true);
    final notifier = ref.read(appStateProvider.notifier);
    final owner = _matchOwner;
    try {
      _settleClock();
      if (_game.isGameOver) {
        setState(() {});
        unawaited(_handleGameFinished());
        return;
      }
      final draft = LocalBotDraft(id: _matchId, botId: widget.config.bot!.id,
        side: _playerSide == Side.white ? 'white' : 'black',
        startedAt: _localMatchStartedAt.toIso8601String(), moves: _game.uciMoves,
        time: widget.config.timeControl, hints: widget.config.practiceHints,
        takebacks: widget.config.practiceTakebacks, whiteMs: _whiteMs, blackMs: _blackMs,
        hintsUsed: _botHints, takebacksUsed: _botTakebacks, clockHistory: List.of(_clockBeforeMove));
      await notifier.saveLocalBotDraft(owner, draft);
      if (!mounted) return;
      setState(() => _allowLeave = true);
      Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save this game. Please try again.')));
      }
    } finally {
      if (mounted) {
        setState(() => _savingDraft = false);
        if (!_allowLeave && !_aiThinking && !_game.isGameOver && _game.turn != _playerSide) {
          unawaited(_triggerBotMove());
        }
      }
    }
  }

  @override
  void dispose() {
    AppUpdateService.setActiveGame(false, owner: this);
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _cancelGmPonder();
    _voice?.dispose();
    super.dispose();
  }

  int _materialScore(Side side, [ChessGameController? position]) {
    int sum = 0;
    for (final sq in Square.values) {
      final p = (position ?? _game).board.pieceAt(sq);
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

  String _resolvePieceSet(String chosen, AppState app) {
    if (chosen == 'standard' || chosen == 'starlight' || app.ownedArmies.containsKey(chosen)) {
      return chosen;
    }
    return 'standard';
  }

  /// Resolves player & opponent pieces strictly from equipped cosmetics (Standard default everywhere!).
  /// Never forces a Bot's fantasy army onto the chessboard simply because that Bot is challenged.
  ({String whiteArmyId, String blackArmyId}) _resolveArmies(AppState app) {
    final mySet = _resolvePieceSet(app.cosmetics.equippedPieceSetId, app);
    final oppSet = _resolvePieceSet(app.cosmetics.opponentPieceSetId, app);
    if (widget.config.bot != null) {
      return (
        whiteArmyId: _playerSide == Side.white ? mySet : oppSet,
        blackArmyId: _playerSide == Side.black ? mySet : oppSet,
      );
    }
    return (whiteArmyId: mySet, blackArmyId: oppSet);
  }

  void _playMoveFeedback() {
    final last = _game.lastMove;
    if (last == null) return;
    final app = ref.read(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final armies = _resolveArmies(app);
    final isPlayerSide = widget.config.bot == null || last.movedBy == _playerSide;
    final soundPack = isPlayerSide
        ? _resolvePieceSet(app.cosmetics.soundPackId, app)
        : (last.movedBy == Side.white ? armies.whiteArmyId : armies.blackArmyId);
    notifier.playMoveCue(
      matchId: _matchId,
      ply: last.ply,
      armyId: soundPack,
      movingRoleBeforeMove: last.movedRole,
      isCapture: last.capturedRole != null,
      isCastle: last.isCastle,
      isPromotion: last.promotionRole != null,
      isCheck: _game.isCheck,
      isCheckmate: _game.termination == GameTermination.checkmate,
    );
  }

  void _queueLocalPremove(Square from, Square to, Role? promotion) {
    if (!_isLocalBot || !_aiThinking || _game.isGameOver ||
        _game.turn == _playerSide || _inspection != null || _savingDraft) {
      return;
    }
    if (_premoves.enqueue(_game.board, _playerSide, QueuedPremove(from, to, promotion))) {
      setState(() {});
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_premoves.isFull
          ? 'Clear premoves to change your plan.'
          : 'That premove is not possible in the planned position.')));
    }
  }

  Future<void> _setLocalPremoveLimit(int limit) async {
    final previous = _premoves.limit;
    setState(() => _premoves.setLimit(limit));
    try {
      await ref.read(bootstrapProvider).prefs.setPremoveLimit(limit);
    } catch (_) {
      if (mounted) {
        setState(() => _premoves.setLimit(previous));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save premove preference.')));
      }
    }
  }

  void _onPlayerMove(Square from, Square to, Role? promotion, {bool fromPremove = false}) {
    if (_inspection != null) return;
    if (_aiThinking || _serverStarting || _checkingDrawOffer || _pendingRetryMove != null || _game.isGameOver) return;
    if (widget.config.bot != null && _game.turn != _playerSide) return;

    final humanThinkMs = _humanTurnElapsed.elapsedMilliseconds;
    _settleClock();
    if (_game.isGameOver) { setState(() {}); _handleGameFinished(); return; }
    final expectedPly = _game.moves.length;
    final movingSide = _game.turn;
    final clockBefore = (white: _whiteMs, black: _blackMs);
    final ok = _game.playSquares(from, to, promotion: promotion);
    if (!ok) {
      ref.read(appStateProvider.notifier).playSound(AscendraSoundEvent.illegalMove);
      return;
    }

    _cancelGmPonder();
    if (!fromPremove) {
      _premoves.clear();
    }
    _lastHumanThinkMs = humanThinkMs;
    _humanTurnElapsed.stop();
    if (widget.config.allowUndo) _clockBeforeMove.add(clockBefore);
    if (widget.config.timeControl.incrementSeconds > 0) {
      final incMs = widget.config.timeControl.incrementSeconds * 1000;
      if (movingSide == Side.white) _whiteMs += incMs;
      if (movingSide == Side.black) _blackMs += incMs;
    }
    _clockElapsed.reset();

    _playMoveFeedback();
    final playedRec = _game.lastMove;
    setState(() {
      _hintText = null;
      if (widget.config.isPassAndPlay && ref.read(appStateProvider).autoRotatePassAndPlay) {
        _flipped = _game.turn == Side.black;
      }
    });

    if (playedRec != null) {
      _voice?.announceMoveRecord(
        playedRec,
        isMyMove: widget.config.bot != null,
        isCheck: _game.isCheck,
        isCheckmate: _game.termination == GameTermination.checkmate,
      );
    }

    if (_serverAuthoritativeActive && _serverMatchId != null && widget.config.bot != null && playedRec != null) {
      final promoSuffix = playedRec.promotionRole == null
          ? ''
          : switch (playedRec.promotionRole!) {
              Role.queen => 'q',
              Role.rook => 'r',
              Role.bishop => 'b',
              Role.knight => 'n',
              _ => '',
            };
      final uci = '${playedRec.from.name}${playedRec.to.name}$promoSuffix';
      final key = CampaignMatchClient.buildMoveKey(
        matchId: _serverMatchId!,
        expectedPly: expectedPly,
        uci: uci,
      );
      unawaited(_submitAuthoritativeMove(uci: uci, expectedPly: expectedPly, idempotencyKey: key));
      return;
    }

    if (_game.isGameOver) {
      _handleGameFinished();
    } else if (widget.config.bot != null) {
      _voice?.onTurnChanged();
      _triggerBotMove();
    } else {
      _voice?.onTurnChanged();
    }
  }

  Future<void> _submitAuthoritativeMove({
    required String uci,
    required int expectedPly,
    required String idempotencyKey,
  }) async {
    final bot = widget.config.bot;
    final matchId = _serverMatchId;
    if (bot == null || matchId == null || !mounted) return;
    setState(() {
      _aiThinking = true;
      _pendingRetryMove = (uci: uci, expectedPly: expectedPly, idempotencyKey: idempotencyKey);
      _serverStatusNote = _game.isGameOver
          ? '${_game.terminationLabel()} — saving result…' : null;
    });
    try {
      final res = await _campaignClient.submitMove(
        botId: bot.id,
        matchId: matchId,
        uci: uci,
        expectedPly: expectedPly,
        idempotencyKey: idempotencyKey,
      );
      if (!mounted || _serverMatchId != matchId) return;
      // A duplicate may describe a former turn while its match snapshot has
      // already advanced on another device. Never play that old reply again.
      if (!res.duplicate && res.botMoveUci != null && res.botMoveUci!.isNotEmpty) {
        if (_game.playUci(res.botMoveUci!)) {
          _playMoveFeedback();
          final botRec = _game.lastMove;
          if (botRec != null) {
            _voice?.announceMoveRecord(
              botRec,
              isMyMove: false,
              isCheck: _game.isCheck,
              isCheckmate: _game.termination == GameTermination.checkmate,
            );
          }
        }
      }
      if (res.duplicate || _game.moves.length != res.ply || _game.fen != res.currentFen) {
        _applyCampaignSnapshot(res.matchJson);
      }
      if (res.status != 'active' && res.status != 'completed') {
        throw StateError('Campaign match is no longer active');
      }
      _pendingRetryMove = null;
      setState(() => _aiThinking = false);
      if (res.status == 'completed' || _game.isGameOver) {
        // A prior receipt may already be reflected in refreshed totals on
        // this device. Reconcile duplicates instead of adding XP again.
        final completion = !res.duplicate && res.receiptPly == res.ply
            ? res.completion : null;
        _handleGameFinished(serverCompletion: completion,
          reconciledServerResult: res.status == 'completed' && completion == null);
      } else {
        _voice?.onTurnChanged();
      }
    } on ApiException catch (e) {
      if (!mounted || _serverMatchId != matchId) return;
      if (e.statusCode == 409 && e.message.toLowerCase().contains('sequence')) {
        await _resyncServerBoard(bot.id, matchId);
      } else if (e.statusCode == 503 || e.statusCode >= 500) {
        setState(() {
          _aiThinking = false;
          _serverStatusNote = 'Connection busy · Retry';
        });
      } else {
        await _resyncServerBoard(bot.id, matchId);
        if (mounted && _serverMatchId == matchId && !_resultShown) {
          setState(() => _serverStatusNote = 'Could not complete the move. Try again.');
        }
      }
    } catch (_) {
      if (!mounted || _serverMatchId != matchId) return;
      setState(() {
        _aiThinking = false;
        _serverStatusNote = 'Connection interrupted · Retry';
      });
    }
  }

  void _applyCampaignSnapshot(Map match) {
    final moves = match['moves'] as List?;
    if (moves == null) throw StateError('Missing campaign move history');
    final rebuilt = ChessGameController(
      initialFen: match['initialFen']?.toString() ?? widget.config.initialFen,
      allowUndo: false,
      allowHints: false,
    );
    for (final mv in moves) {
      if (mv is! Map || mv['uci'] == null || !rebuilt.playUci(mv['uci'].toString())) {
        throw StateError('Invalid campaign move history');
      }
    }
    // Chess libraries can differ in how they serialize an impossible
    // en-passant target; compare every other FEN field after legal replay.
    String comparableFen(String fen) {
      final parts = fen.split(' ');
      if (parts.length == 6) parts[3] = '-';
      return parts.join(' ');
    }
    if (comparableFen(rebuilt.fen) != comparableFen(match['currentFen']?.toString() ?? '')) {
      throw StateError('Campaign snapshot position mismatch');
    }
    if (match['status'] == 'completed' && !rebuilt.isGameOver) {
      final outcome = match['outcome'];
      if (outcome == 'draw') {
        rebuilt.applyServerDraw(match['terminationReason']?.toString());
      } else if (outcome == 'white_win' || outcome == 'black_win') {
        rebuilt.resign(outcome == 'white_win' ? Side.black : Side.white);
      }
    }
    _game = rebuilt;
  }

  Future<void> _resyncServerBoard(String botId, String matchId) async {
    try {
      final snap = await _campaignClient.getSnapshot(botId: botId, matchId: matchId);
      if (!mounted || _serverMatchId != matchId) return;
      final match = (snap['match'] as Map?) ?? const {};
      _applyCampaignSnapshot(match);
      setState(() {
        _pendingRetryMove = null;
        _aiThinking = false;
        _serverStatusNote = 'Game resumed';
      });
      if (match['status'] == 'completed' || _game.isGameOver) {
        _handleGameFinished(reconciledServerResult: match['status'] == 'completed');
      } else {
        _voice?.onTurnChanged();
      }
    } catch (_) {
      if (!mounted || _serverMatchId != matchId) return;
      setState(() {
        _aiThinking = false;
        _serverStatusNote = 'Could not reconnect · Retry';
      });
    }
  }

  Future<void> _triggerBotMove() async {
    final bot = widget.config.bot;
    if (bot == null || _game.isGameOver || _aiThinking) {
      return;
    }
    setState(() { _aiThinking = true; _botEngineFailed = false; });
    final generation = _matchId;
    final startingFen = _game.fen;
    final previousPly = _game.moves.length;
    final previousTurn = _game.turn;
    final depthCap = ref.read(appStateProvider).aiDepthCap;
    EngineMoveSuggestion? move;
    try {
      move = await _ai.pickMove(
      fen: _game.fen,
      uciHistory: _game.uciMoves,
      sanHistory: _game.moves.map((m) => m.san).toList(),
      bot: bot,
      initialFen: _game.initialFen,
      depthCapOverride: bot.targetElo >= 2200 ? depthCap.clamp(2, 3) : null,
      simulateHumanDelay: true,
      timeControl: localBotForId(bot.id) != null ? widget.config.timeControl : null,
      humanThinkMs: _lastHumanThinkMs,
      remainingClockMs: widget.config.timeControl.initialSeconds > 0
          ? (_game.turn == Side.white ? _whiteMs : _blackMs) : null,
      );
    } catch (_) {
      move = null;
    }
    if (!mounted || _matchId != generation || _game.isGameOver || _game.fen != startingFen) return;
    if (_savingDraft) { _aiThinking = false; return; }
    _settleClock();
    if (_game.isGameOver) { setState(() => _aiThinking = false); _handleGameFinished(); return; }
    final botSide = _game.turn;
    final clockBefore = (white: _whiteMs, black: _blackMs);
    if (move == null || !_game.playUci(move.uci)) {
      _premoves.clear();
      setState(() {
        _aiThinking = false;
        _botEngineFailed = true;
        _serverStatusNote = 'Bot could not make its move. Please retry.';
      });
      return;
    }
    if (widget.config.allowUndo) {
      _clockBeforeMove.add(clockBefore);
    }
    if (widget.config.timeControl.incrementSeconds > 0) {
      final incMs = widget.config.timeControl.incrementSeconds * 1000;
      if (botSide == Side.white) { _whiteMs += incMs; }
      if (botSide == Side.black) { _blackMs += incMs; }
    }
    _clockElapsed.reset();
    _humanTurnElapsed..reset()..start();
    _playMoveFeedback();
    final botRec = _game.lastMove;
    if (botRec != null) {
      _voice?.announceMoveRecord(botRec, isMyMove: false, isCheck: _game.isCheck,
        isCheckmate: _game.termination == GameTermination.checkmate);
    }
    setState(() => _aiThinking = false);
    if (_game.isGameOver) {
      _premoves.clear();
      _handleGameFinished();
      return;
    }
    final next = _isLocalBot ? _premoves.takeForTurn(
      previousPly: previousPly, currentPly: _game.moves.length,
      previousTurn: previousTurn, currentTurn: _game.turn, mySide: _playerSide,
      active: !_savingDraft && _inspection == null,
      legal: (m) => _game.legalDestinationsFrom(m.from).contains(m.to),
    ) : null;
    if (next != null) {
      _onPlayerMove(next.from, next.to,
        _game.isPromotionMove(next.from, next.to) ? next.promotion ?? Role.queen : null,
        fromPremove: true);
      return;
    }
    _voice?.onTurnChanged();
    _scheduleGmPonder();
  }

  Future<void> _retryGmMove() async {
    if (!_botEngineFailed || _aiThinking) return;
    final id = _matchId;
    setState(() { _botEngineFailed = false; _aiThinking = false; _serverStatusNote = null; });
    await SharedStockfishService.instance.dispose();
    if (!mounted || _matchId != id || _game.isGameOver) return;
    await _triggerBotMove();
  }

  Future<void> _showHint() async {
    if (!widget.config.allowHints || _game.isGameOver) return;
    _cancelGmPonder();
    final hintFen = _game.fen;
    final helperBot = widget.config.bot ?? ref.read(bootstrapProvider).config.bots[10];
    final move = await _ai.pickMove(
      fen: _game.fen,
      uciHistory: _game.uciMoves,
      bot: helperBot,
      initialFen: _game.initialFen,
      depthCapOverride: 2,
      simulateHumanDelay: false,
    );
    if (!mounted || move == null || _game.fen != hintFen || _game.isGameOver) return;
    setState(() { _botHints++; _hintText = 'Hint: ${move.san} (${move.uci})'; });
  }

  void _undo() {
    _inspection = null;
    if (!widget.config.allowUndo || _aiThinking) return;
    final plies = widget.config.bot != null && _game.moves.length >= 2 ? 2 : 1;
    if (!_game.undoLastMove(plies: plies)) return;
    _cancelGmPonder();
    _premoves.clear();
    _lastHumanThinkMs = 0;
    _humanTurnElapsed..reset()..start();
    if (widget.config.bot != null) _botTakebacks++;
    AppUpdateService.setActiveGame(true, owner: this);
    setState(() {
      final restoredPly = _game.moves.length;
      if (_clockBeforeMove.length > restoredPly) {
        final clock = _clockBeforeMove[restoredPly];
        _whiteMs = clock.white;
        _blackMs = clock.black;
        _clockBeforeMove.removeRange(restoredPly, _clockBeforeMove.length);
      }
      if (widget.config.isPassAndPlay &&
          ref.read(appStateProvider).autoRotatePassAndPlay) {
        _flipped = _game.turn == Side.black;
      }
      _hintText = null;
      _resultShown = false;
      _lastResultData = null;
      _lastCompletedSummary = null;
      _clockElapsed..reset()..start();
      _lowTimeWarnedWhite = false;
      _lowTimeWarnedBlack = false;
    });
    _restartClockTimer();
    _voice?.onTurnChanged();
    if (shouldContinueBotTurn(hasBot: widget.config.bot != null, gameOver: _game.isGameOver,
        turn: _game.turn, playerSide: _playerSide)) {
      unawaited(_triggerBotMove());
    } else {
      _scheduleGmPonder();
    }
  }

  Future<void> _handleOfferDraw() async {
    if (_game.isGameOver || _checkingDrawOffer) return;
    if (widget.config.isPassAndPlay) {
      setState(() => _game.offerDraw(_game.turn));
      return;
    }
    final bot = widget.config.bot;
    if (bot == null) return;
    if (_serverAuthoritativeActive && _serverMatchId != null) {
      if (_aiThinking || _serverStarting || _pendingRetryMove != null) return;
      final matchId = _serverMatchId!;
      setState(() => _checkingDrawOffer = true);
      try {
        final res = await _campaignClient.offerDraw(botId: bot.id, matchId: matchId);
        if (!mounted || _serverMatchId != matchId) return;
        setState(() => _checkingDrawOffer = false);
        if (res['accepted'] == true) {
          setState(() {
            _game.applyServerDraw((res['match'] as Map?)?['terminationReason']?.toString());
          });
          _handleGameFinished(
            serverCompletion: res['completion'] is Map
                ? Map<String, dynamic>.from(res['completion'] as Map)
                : null,
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: const Text('Draw offer declined.')),
          );
        }
      } catch (_) {
        if (!mounted || _serverMatchId != matchId) return;
        setState(() => _checkingDrawOffer = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not send draw offer. Try again.')),
        );
      }
      return;
    }
    if (_game.position.fullmoves <= 10) {
      _game.declineDraw();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Draw offer declined. Try again later.',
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
    final botSide = _playerSide.opposite;
    final botEvalCp = _game.turn == botSide ? sideToMoveEval : -sideToMoveEval;
    setState(() => _checkingDrawOffer = false);

    if (botEvalCp.abs() <= 60) {
      _game.offerDraw(_playerSide);
      if (_game.acceptDraw(botSide)) {
        _handleGameFinished();
      }
    } else {
      _game.declineDraw();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Draw offer declined.',
          ),
        ),
      );
    }
  }

  Future<void> _confirmResign() async {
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
    if (confirmed == true && mounted) await _resignCurrentGame();
  }

  Future<void> _resignCurrentGame() async {
    if (!mounted || _game.isGameOver || _resigning || _serverStarting) return;
    if (_serverAuthoritativeActive && _serverMatchId != null && widget.config.bot != null) {
      if (_aiThinking || _pendingRetryMove != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Finish synchronizing the current move before resigning.')),
        );
        return;
      }
      _resigning = true;
      try {
        final gameId = _matchId;
        final res = await _campaignClient.resign(botId: widget.config.bot!.id, matchId: _serverMatchId!);
        if (!mounted || _matchId != gameId) return;
        setState(() => _game.resign(_playerSide));
        _handleGameFinished(serverCompletion: res['completion'] is Map
            ? Map<String, dynamic>.from(res['completion'] as Map) : null);
      } catch (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not reach server to resign — please retry.')),
        );
      } finally {
        _resigning = false;
      }
      return;
    }
    _settleClock();
    if (!_game.isGameOver) {
      setState(() => _game.resign(widget.config.isPassAndPlay ? _game.turn : _playerSide));
    }
    _handleGameFinished();
  }

  Future<void> _handleGameFinished({Map<String, dynamic>? serverCompletion, bool reconciledServerResult = false}) async {
    if (_resultShown) return;
    _resultShown = true;
    _clockTimer?.cancel();
    _clockElapsed.stop();
    final finishingMatchId = _matchId;
    if (_isLocalBot) {
      unawaited(ref.read(appStateProvider.notifier).clearLocalBotDraft(_matchOwner, matchId: _matchId));
    }
    final localBot = localBotForId(widget.config.bot?.id);
    if (widget.config.isPractice && !widget.config.isOnlineAi && localBot != null &&
        widget.config.initialFen == null) {
      final stars = earnedBotStars(won: _game.winner == _playerSide,
          hints: _botHints, takebacks: _botTakebacks);
      if (stars > 0) {
        final notifier = ref.read(appStateProvider.notifier);
        unawaited(notifier.saveLocalBotStars(notifier.localOwnerKey, widget.config.bot!.id, stars));
      }
    }
    if (mounted) setState(() => _serverStatusNote = '${_game.terminationLabel()} — preparing result…');
    // Paint the terminal board and status before history/progression work.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _matchId != finishingMatchId) return;
    _voice?.announceGameOutcome(
      _game.terminationLabel(),
      winnerName: _game.winner == null
          ? null
          : (widget.config.bot != null
              ? (_game.winner == _playerSide ? ref.read(appStateProvider).username : widget.config.bot!.kingName)
              : (_game.winner == Side.white ? 'White' : 'Black')),
    );

    final app = ref.read(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    int xpAwarded = 0;
    int apAwarded = 0;
    String? unlockedArmyBanner;
    String? unlockedBotBanner;
    bool hasNewJump = false;
    String reviewId = _matchId;
    StoredMatchSummary? localPassAndPlaySummary;
    final finishedId = _matchId;
    final localUnverifiedCampaign = !app.isGuest && serverCompletion == null && !reconciledServerResult && !widget.config.isOnlineAi;

    final whiteName = widget.config.bot != null
        ? (_playerSide == Side.white ? _matchPlayerName : widget.config.bot!.kingName)
        : 'White Player';
    final blackName = widget.config.bot != null
        ? (_playerSide == Side.black ? _matchPlayerName : widget.config.bot!.kingName)
        : 'Black Player';
    final pgn = _game.exportPgn(whiteName: whiteName, blackName: blackName,
      playedAt: _localMatchStartedAt, initialSeconds: widget.config.timeControl.initialSeconds,
      incrementSeconds: widget.config.timeControl.incrementSeconds);

    final myUserId = notifier.apiClient.authenticatedUserId;
    final historyMetadata = <String, dynamic>{
      if (!app.isGuest && !widget.config.isPassAndPlay && myUserId != null) ...{
        (_playerSide == Side.white ? 'whiteUserId' : 'blackUserId'): myUserId,
        (_playerSide == Side.white ? 'whiteAvatarVersion' : 'blackAvatarVersion'): notifier.apiClient.cachedAvatarVersion,
      },
      'createdAt': _localMatchStartedAt.toIso8601String(),
      'initialSeconds': widget.config.timeControl.initialSeconds,
      'incrementSeconds': widget.config.timeControl.incrementSeconds,
      if (widget.config.timeControl.initialSeconds > 0) 'whiteTimeMs': _whiteMs,
      if (widget.config.timeControl.initialSeconds > 0) 'blackTimeMs': _blackMs,
      'timeControlLabel': widget.config.timeControl.label,
      'timeCategory': widget.config.timeControl.category.name,
      if (!widget.config.isPassAndPlay) 'playerColor': _playerSide == Side.white ? 'white' : 'black',
      if (widget.config.bot != null)
        (_playerSide == Side.white ? 'blackRatingBefore' : 'whiteRatingBefore'): _opponentDisplayRating,
      if (_game.initialFen == Chess.initial.fen) 'openingName': GameReviewService.identifyOpening(_game.uciMoves),
      if (_game.initialFen == Chess.initial.fen) 'ecoCode': GameReviewService.identifyEcoCode(_game.uciMoves),
    };

    if (widget.config.isOnlineAi) {
      final result = _game.winner == null ? 'draw' : _game.winner == _playerSide ? 'win' : 'loss';
      // Legacy/local AI sessions can only preserve a local, unrated record.
      const Map<String, dynamic>? payload = null;
      final armies = _resolveArmies(app);
      final localSummary = StoredMatchSummary(
        id: finishedId, mode: 'Online AI Practice', whiteName: whiteName, blackName: blackName,
        result: result, terminationReason: _game.terminationLabel(),
        pgn: pgn,
        initialFen: _game.initialFen, finalFen: _game.fen, uciMoves: List<String>.of(_game.uciMoves),
        whiteArmyId: armies.whiteArmyId, blackArmyId: armies.blackArmyId,
        historyMetadata: historyMetadata,
        isPracticeOnly: true, playedAt: DateTime.now(),
      );
      try {
        _onlineAiSummary = await notifier.recordOnlineAiResult(
          owner: _matchOwner, summary: localSummary, payload: payload,
        );
        reviewId = _onlineAiSummary!.id;
      } catch (_) {
        // Do not claim a durable save when SQLite failed.
        _onlineAiSummary = localSummary.withAiSync('unrated');
      }
      if (!mounted || _matchId != finishedId || notifier.localOwnerKey != _matchOwner) return;
      notifier.playSound(result == 'win' ? AscendraSoundEvent.victory
          : result == 'loss' ? AscendraSoundEvent.defeat : AscendraSoundEvent.draw,
          dedupeKey: '$finishedId:end');
    } else if (reconciledServerResult) {
      // The match ended elsewhere. Only fetch canonical totals/history;
      // do not re-credit rewards or create a local unverified practice record.
      unawaited(notifier.refreshServerProfile());
    } else if (widget.config.bot != null) {
      final resStr = _game.winner == null
          ? 'draw'
          : _game.winner == _playerSide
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
      final isCustomFen = (widget.config.initialFen?.trim() ?? '').isNotEmpty;
      final outcome = serverCompletion != null
          ? notifier.recordServerAuthoritativeBotResult(
              matchId: _matchId,
              bot: widget.config.bot!,
              result: resStr,
              historyMetadata: historyMetadata,
              terminationReason: _game.terminationLabel(),
              pgn: pgn,
              initialFen: _game.initialFen,
              finalFen: _game.fen,
              uciMoves: _game.uciMoves,
              completion: serverCompletion,
              whiteArmyId: armies.whiteArmyId,
              blackArmyId: armies.blackArmyId,
              whiteName: whiteName,
              blackName: blackName,
            )
          : notifier.recordBotMatchResult(
              matchId: _matchId,
              bot: widget.config.bot!,
              result: resStr,
              requestedPractice: widget.config.isPractice || isCustomFen || !app.isGuest,
              historyMetadata: historyMetadata,
              terminationReason: _game.terminationLabel(),
              pgn: pgn,
              initialFen: _game.initialFen,
              finalFen: _game.fen,
              uciMoves: _game.uciMoves,
              whiteArmyId: armies.whiteArmyId,
              blackArmyId: armies.blackArmyId,
              whiteName: whiteName,
              blackName: blackName,
            );
      if (!outcome.isPracticeOnly && serverCompletion != null) {
        xpAwarded = outcome.xp;
        apAwarded = outcome.ap;
      }
      if (!outcome.isPracticeOnly && serverCompletion != null) {
        unlockedBotBanner = outcome.unlockedBotName;
        unlockedArmyBanner = outcome.unlockedArmyName;
        hasNewJump = outcome.unlockedBotName != null;
        if (outcome.unlockedArmyName != null) notifier.playSound(AscendraSoundEvent.armyUnlock, dedupeKey: "$finishedId:unlock");
      }
    } else if (widget.config.isPassAndPlay) {
      final resStr = _game.winner == null
          ? 'draw'
          : _game.winner == Side.white
              ? 'white_win'
              : 'black_win';
      final armies = _resolveArmies(app);
      localPassAndPlaySummary = notifier.recordPassAndPlayMatch(
        result: resStr,
        historyMetadata: historyMetadata,
              terminationReason: _game.terminationLabel(),
        pgn: pgn,
        initialFen: _game.initialFen,
        finalFen: _game.fen,
        uciMoves: _game.uciMoves,
        whiteArmyId: armies.whiteArmyId,
        blackArmyId: armies.blackArmyId,
      );
    }

    final title = _game.winner == null
        ? 'Draw'
        : widget.config.bot != null
            ? (_game.winner == _playerSide ? 'Victory' : 'Defeat')
            : (_game.winner == Side.white ? 'White Wins!' : 'Black Wins!');

    final reviewArmies = _resolveArmies(app);
    final matchForReview = _onlineAiSummary ?? localPassAndPlaySummary ?? StoredMatchSummary(
      id: reviewId,
      mode: widget.config.isOnlineAi ? 'Online AI Practice' : widget.config.isPassAndPlay
          ? 'Pass & Play'
          : (widget.config.isPractice || localUnverifiedCampaign)
              ? 'Bot Practice'
              : 'Campaign Conquest',
      whiteName: whiteName,
      blackName: blackName,
      result: _game.resultString(),
      terminationReason: _game.terminationLabel(),
      pgn: pgn,
      initialFen: _game.initialFen,
      finalFen: _game.fen,
      uciMoves: _game.uciMoves,
      botId: widget.config.bot?.id,
      whiteArmyId: reviewArmies.whiteArmyId,
      blackArmyId: reviewArmies.blackArmyId,
      historyMetadata: historyMetadata,
      playedAt: DateTime.now(),
    );

    final myFlag = CountryInfo.byCode(app.countryCode).flag;
    final aiFlag = widget.config.onlineAiOpponent?['countryFlag']?.toString() ?? '🤖';
    final aiCountry = widget.config.onlineAiOpponent?['countryCode']?.toString() ?? localBotForId(widget.config.bot?.id)?.countryCode ?? 'UN';
    final whiteFlag = widget.config.bot != null
        ? (_playerSide == Side.white ? myFlag : aiFlag)
        : '🏳️';
    final blackFlag = widget.config.bot != null
        ? (_playerSide == Side.black ? myFlag : aiFlag)
        : '🏳️';
    final myCode = app.countryCode;
    final whiteCode = widget.config.bot != null
        ? (_playerSide == Side.white ? myCode : aiCountry)
        : 'UN';
    final blackCode = widget.config.bot != null
        ? (_playerSide == Side.black ? myCode : aiCountry)
        : 'UN';
    final isDrawRes = _game.resultString() == '1/2-1/2';
    final isWinRes = !isDrawRes &&
        ((_game.resultString() == '1-0' && _playerSide == Side.white) ||
            (_game.resultString() == '0-1' && _playerSide == Side.black));
    final friendlyReason = formatTerminationReason(
      _game.terminationLabel(),
      isDraw: isDrawRes,
      isWin: isWinRes,
      neutral: widget.config.isPassAndPlay,
    );
    final api = ref.read(appStateProvider.notifier).apiClient;
    final myAvatarUrl = app.isGuest || widget.config.isPassAndPlay
        ? null : api.participantAvatarUrl(isCurrentPlayer: true, thumb: false);
    // The unlocked opponent and the army earned from the defeated opponent
    // are separate entitlements. Never use the defeated bot's art to depict
    // the newly unlocked king, or fabricate an unlock on a practice game.
    final boot = ref.read(bootstrapProvider);
    final nextBot = unlockedBotBanner == null ? null : boot.config.bots
        .where((bot) => bot.id == serverCompletion?['nextBotUnlocked']?.toString())
        .firstOrNull;
    Widget? resultBotAvatar() {
      final bot = widget.config.bot;
      if (bot == null || widget.config.isOnlineAi) return null;
      return KingAvatarWidget(resolver: boot.resolver, armyId: bot.armyId, size: 58);
    }
    final unlockArmyId = nextBot?.armyId ??
        (unlockedArmyBanner == null ? null : widget.config.bot?.armyId);
    final resultData = PostGameResultData(
      title: title,
      score: _game.resultString(),
      terminationReason: friendlyReason,
      matchClassification: widget.config.isOnlineAi ? 'Online practice' : widget.config.isPassAndPlay
          ? 'Pass & Play'
          : (widget.config.isPractice || localUnverifiedCampaign)
              ? 'Practice (Unrated)'
              : 'Campaign Conquest',
      whiteName: whiteName,
      blackName: blackName,
      whiteFlag: whiteFlag,
      blackFlag: blackFlag,
      whiteCountryCode: whiteCode,
      blackCountryCode: blackCode,
      whiteRelicBadge: !widget.config.isPassAndPlay && _playerSide == Side.white
          ? RelicBadgeWidget(tier: RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers), size: 15) : null,
      blackRelicBadge: !widget.config.isPassAndPlay && _playerSide == Side.black
          ? RelicBadgeWidget(tier: RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers), size: 15) : null,
      whiteAvatarUrl: _playerSide == Side.white ? myAvatarUrl : null,
      blackAvatarUrl: _playerSide == Side.black ? myAvatarUrl : null,
      whiteRatingText: widget.config.bot != null
          ? (_playerSide == Side.white ? null : '$_opponentRatingLabel Elo')
          : null,
      blackRatingText: widget.config.bot != null
          ? (_playerSide == Side.black ? null : '$_opponentRatingLabel Elo')
          : null,
      whiteIsAi: widget.config.bot != null && _playerSide == Side.black,
      blackIsAi: widget.config.bot != null && _playerSide == Side.white,
      whiteAvatar: _playerSide == Side.black ? resultBotAvatar() : null,
      blackAvatar: _playerSide == Side.white ? resultBotAvatar() : null,
      isVictory: isWinRes,
      isDraw: isDrawRes,
      neutral: widget.config.isPassAndPlay,
      isCampaign: widget.config.isRewardEligibleConquest,
      reducedMotion: app.reducedMotion,
      xpAwarded: xpAwarded,
      apAwarded: apAwarded,
      openingName: GameReviewService.identifyOpening(_game.uciMoves),
      totalMoves: (_game.moves.length / 2).ceil(),
      pgn: pgn,
      unlockedArmyName: unlockedArmyBanner,
      unlockedOpponentName: nextBot?.kingName ?? unlockedBotBanner,
      unlockedOpponentRating: nextBot?.targetElo,
      unlockArtwork: unlockArmyId == null ? null : PieceAssetWidget(
        resolver: boot.resolver,
        armyId: unlockArmyId,
        color: nextBot != null ? Side.black : Side.white,
        role: Role.king,
        size: 88,
      ),
      progression: unlockedArmyBanner != null ? 1.0 : null,
      progressionLabel: widget.config.isRewardEligibleConquest ? 'Conquest progress' : null,
    );

    AppUpdateService.setActiveGame(false, owner: this);
    setState(() {
      _serverStatusNote = null;
      _lastResultData = resultData;
      _lastCompletedSummary = matchForReview;
      _lastHasNewJump = hasNewJump;
    });
    _openResultModal();
  }

  StoredMatchSummary _currentAiSummary(AppState app, StoredMatchSummary original) {
    for (final match in app.matchHistory) {
      if (match.id == original.id || match.clientMatchId == (original.clientMatchId ?? original.id)) {
        return match;
      }
    }
    return original;
  }

  StoredMatchSummary? _completedReviewSummary() {
    final summary = _lastCompletedSummary;
    if (summary == null || !mounted || AppUpdateService.isInActiveGame ||
        ref.read(appStateProvider.notifier).localOwnerKey != _matchOwner) {
      return null;
    }
    return widget.config.isOnlineAi ? _currentAiSummary(ref.read(appStateProvider), summary) : summary;
  }

  void _openCompletedReview() {
    final summary = _completedReviewSummary();
    if (summary == null || summary.uciMoves.isEmpty) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => GameReviewScreen(
      match: summary, playerSide: widget.config.isPassAndPlay ? null : _playerSide,
    )));
  }

  void _openCompletedAnalysis() {
    final summary = _completedReviewSummary();
    if (summary == null || summary.uciMoves.isEmpty) return;
    final entry = GameHistoryEntry(summary, metadata: summary.historyMetadata,
      playerSide: widget.config.isPassAndPlay ? null : _playerSide);
    Navigator.push(context, MaterialPageRoute(builder: (_) => GameReplayScreen(
      entry: entry, owner: _matchOwner, startAnalysis: true,
      onReview: (_) => _openCompletedReview(),
    )));
  }

  void _openResultModal() {
    final resultData = _lastResultData;
    final matchForReview = _lastCompletedSummary;
    if (resultData == null || matchForReview == null) return;
    final skipAnimation = _resultAnimationPlayed;
    _resultAnimationPlayed = true;
    showPostGameResultModal(
      context,
      data: resultData,
      skipAnimation: skipAnimation,
      onGameReview: _openCompletedReview,
      completedMatch: _completedReviewSummary,
      matchOwner: _matchOwner,
      playerSide: widget.config.isPassAndPlay ? null : _playerSide,
      newGameLabel: 'New ${widget.config.timeControl.label}',
      onRematch: () => _restartMatch(),
      rematchLabel: resultData.isCampaign && resultData.isVictory != true ? 'Retry' : 'Rematch',
      continueLabel: _lastHasNewJump ? 'Next Opponent' : 'Kingdom Map',
      onContinue: resultData.isCampaign ? () => Navigator.pushReplacement(context,
        MaterialPageRoute(builder: (_) => const KingdomsScreen(initialView: 1))) : null,

      onNewGame: () {
        final builder = widget.config.onlineNewGameBuilder;
        if (builder != null) {
          Navigator.pushReplacement(context, MaterialPageRoute(builder: builder));
        } else {
          _restartMatch();
        }
      },
      onReturnHome: () => Navigator.of(context).popUntil((r) => r.isFirst),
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

    final completed = _game.isGameOver ? _completedReviewSummary() : null;
    if (completed != null) {
      final entry = GameHistoryEntry(completed, metadata: completed.historyMetadata,
        playerSide: widget.config.isPassAndPlay ? null : _playerSide);
      return GameReplayScreen(key: ValueKey('finished-${completed.id}'),
        entry: entry, owner: _matchOwner, startAtEnd: true, initialFlipped: _flipped,
        onReview: (_) => _openCompletedReview(), onResult: _openResultModal,
        onRematch: () => _restartMatch(),
        onUndo: widget.config.allowUndo ? _undo : null,
        onNewGame: () {
          final builder = widget.config.onlineNewGameBuilder;
          if (builder != null) {
            Navigator.pushReplacement(context, MaterialPageRoute(builder: builder));
          } else {
            _restartMatch();
          }
        });
    }

    final gate = !widget.config.isOnlineAi && widget.config.bot != null
        ? ProgressionEngine.evaluateGate(
            bot: widget.config.bot!,
            config: boot.config,
            verifiedRankedGames: app.counters.verifiedRankedGames,
          )
        : null;

    // Standard Classic board is default everywhere unless player equips an unlocked board theme.
    final boardTheme = boot.config.themeFor(app.cosmetics.equippedBoardThemeId, highContrast: app.highContrast);

    final armies = _resolveArmies(app);
    final whiteArmyId = armies.whiteArmyId;
    final blackArmyId = armies.blackArmyId;

    final topSide = _flipped ? Side.white : Side.black;
    final bottomSide = _flipped ? Side.black : Side.white;
    final topIsBot = widget.config.bot != null && topSide != _playerSide;
    final bottomIsBot = widget.config.bot != null && bottomSide != _playerSide;
    final visibleGame = _inspection ?? _game;
    final topDiff = _materialScore(topSide, visibleGame) - _materialScore(topSide.opposite, visibleGame);
    final bottomDiff = -topDiff;
    final playerRelic = RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers);
    final api = ref.read(appStateProvider.notifier).apiClient;
    final myAvatarUrl = app.isGuest || widget.config.isPassAndPlay ? null :
        api.participantAvatarUrl(isCurrentPlayer: true);
    String playerName(Side side, bool isBot) => isBot ? widget.config.bot!.kingName :
        widget.config.isPassAndPlay ? (side == Side.white ? 'White Player' : 'Black Player') :
        _matchPlayerName;

    final scaffold = Scaffold(
      appBar: AppBar(
        title: _isLocalBot ? null : Text(
          widget.config.isOnlineAi
              ? '${widget.config.timeControl.label} • Match'
              : widget.config.bot != null
              ? '${widget.config.bot!.kingName} • $_opponentRatingLabel'
              : widget.config.isPassAndPlay
                  ? 'Pass & Play'
                  : 'Match',
        ),
        actions: [
          if (_voiceEligible || _isLocalBot)
            IconButton(
              tooltip: !_voiceEligible ? 'Voice is available for untimed or longer games'
                : _showVoicePanel ? 'Hide Voice Controls' : 'Show Voice Controls',
              icon: Icon(
                _showVoicePanel ? Icons.mic : Icons.mic_off_outlined,
                size: 20,
                color: _showVoicePanel ? AscendraColors.success : null,
              ),
              onPressed: _voiceEligible ? _toggleVoicePanel : () {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                  content: Text('Voice controls are unavailable for this time control.')));
              },
            ),
          if (!_isLocalBot && !widget.config.isPassAndPlay && !widget.config.isOnlineAi && (widget.config.isPractice || (gate != null && gate.isPracticeOnly) ||
              (!app.isGuest && !_serverAuthoritativeActive && !_serverStarting)))
            _ModeBadge('PRACTICE ONLY', AscendraColors.warning)
          else if (widget.config.isRewardEligibleConquest)
            _ModeBadge('CONQUEST', AscendraColors.gold),
          if (_isLocalBot)
            PopupMenuButton<String>(
              tooltip: 'Game settings',
              onSelected: (action) async {
                switch (action) {
                  case 'flip': setState(() => _flipped = !_flipped); break;
                  case 'board':
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ThemePickerScreen()));
                    break;
                  case 'sound':
                    final settings = ref.read(appStateProvider).audioSettings;
                    ref.read(appStateProvider.notifier).updateAudioSettings(
                      settings.copyWith(gameplaySoundsEnabled: !settings.gameplaySoundsEnabled));
                    break;
                  case 'single': await _setLocalPremoveLimit(1); break;
                  case 'multiple': await _setLocalPremoveLimit(5); break;
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'flip', child: Text('Flip board')),
                const PopupMenuItem(value: 'board', child: Text('Board & pieces')),
                PopupMenuItem(value: 'sound', child: Text(app.audioSettings.gameplaySoundsEnabled ? 'Sound on' : 'Sound off')),
                CheckedPopupMenuItem(value: 'single', checked: _premoves.limit == 1, child: const Text('Single premove')),
                CheckedPopupMenuItem(value: 'multiple', checked: _premoves.limit == 5, child: const Text('Multiple premoves')),
              ],
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_serverStatusNote != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                color: (_pendingRetryMove != null ? AscendraColors.warning : AscendraColors.info)
                    .withValues(alpha: 0.14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _serverStatusNote!,
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (_botEngineFailed)
                      TextButton(onPressed: () => unawaited(_retryGmMove()), child: const Text('Retry')),
                    if (_pendingRetryMove != null)
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(52, 28),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: () {
                          final retry = _pendingRetryMove;
                          if (retry != null) {
                            unawaited(_submitAuthoritativeMove(
                              uci: retry.uci,
                              expectedPly: retry.expectedPly,
                              idempotencyKey: retry.idempotencyKey,
                            ));
                          }
                        },
                        child: const Text('Retry'),
                      ),
                  ],
                ),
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
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (_isLocalBot) Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      LocalBotPortrait(seed: localBotForId(widget.config.bot!.id)!.avatarSeed,
                        assetPath: localBotForId(widget.config.bot!.id)!.avatarAsset, size: 46),
                      const SizedBox(width: 9),
                      Expanded(child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest,
                          borderRadius: const BorderRadius.only(topLeft: Radius.circular(16),
                            topRight: Radius.circular(16), bottomRight: Radius.circular(16), bottomLeft: Radius.circular(4))),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text('${widget.config.bot!.kingName} · $_opponentRatingLabel',
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
                              color: Theme.of(context).colorScheme.onSurfaceVariant)),
                          const SizedBox(height: 3),
                          Text(_botDialogue(), maxLines: 3, overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w600)),
                        ]),
                      )),
                    ]),
                  ),
                  if (!_isLocalBot || !topIsBot) _PlayerBar(
                    name: playerName(topSide, topIsBot),
                    avatarUrl: topIsBot ? null : myAvatarUrl,
                    subtitle: _aiThinking && topIsBot && _game.turn == topSide
                        ? 'Thinking...'
                        : (topIsBot
                            ? (widget.config.isOnlineAi ? 'Rating $_opponentDisplayRating' : widget.config.bot!.armyName)
                            : (topSide == Side.white ? 'White' : 'Black')),
                    isAiOpponent: topIsBot && widget.config.isOnlineAi,
                    countryCode: topIsBot && localBotForId(widget.config.bot?.id) != null
                        ? localBotForId(widget.config.bot?.id)!.countryCode
                        : widget.config.isOnlineAi
                            ? (topIsBot ? CountryInfo.byCode(widget.config.onlineAiOpponent?['countryCode']?.toString()).code : app.countryCode)
                            : null,
                    localPortrait: topIsBot ? localBotForId(widget.config.bot?.id) : null,
                    useKingAvatar: topIsBot && !widget.config.isOnlineAi,
                    avatarArmyId: topIsBot
                        ? widget.config.bot!.armyId
                        : app.cosmetics.avatarArmyId,
                    avatarColor: topIsBot ? topSide : app.cosmetics.avatarPieceColor,
                    avatarRole: topIsBot ? Role.king : app.cosmetics.avatarPieceRole,
                    relic: !topIsBot && widget.config.bot != null ? playerRelic : null,
                    frameColor: boardTheme.accentColor,
                    clockText: widget.config.timeControl.initialSeconds > 0
                        ? _formatClock(topSide == Side.white ? _whiteMs : _blackMs)
                        : null,
                    isTurn: _game.turn == topSide && !_game.isGameOver,
                    materialAdv: topDiff,
                    captured: visibleGame.capturedPiecesBy(topSide),
                    resolver: resolver,
                    capturedArmyId: topSide == Side.white ? blackArmyId : whiteArmyId,
                    capturedColor: topSide.opposite,
                  ),
                  Flexible(
                    fit: FlexFit.loose,
                    child: () {
                    Widget buildBoard() {
                      final confirmMove = _voice?.pendingConfirmMove;
                      final clarifyMoves = (_voice != null && !_voice!.awaitingPromotion)
                          ? _voice!.pendingClarificationMoves
                          : const <ResolvedVoiceMove>[];
                      final sameSrcClarify = VoiceMoveResolver.isSameSourceClarification(clarifyMoves);
                      final numbered = <Square, int>{};
                      for (int i = 0; i < clarifyMoves.length; i++) {
                        final sq = sameSrcClarify ? clarifyMoves[i].to : clarifyMoves[i].from;
                        numbered.putIfAbsent(sq, () => i + 1);
                      }
                      final arrows = confirmMove != null
                          ? [BoardArrow(from: confirmMove.from, to: confirmMove.to, color: const Color(0xCC1ECAD3))]
                          : const <BoardArrow>[];
                      return ChessBoardWidget(
                        board: visibleGame.board,
                        sideToMove: visibleGame.turn,
                        resolver: resolver,
                        whiteArmyId: whiteArmyId,
                        blackArmyId: blackArmyId,
                        boardTheme: boardTheme,
                        showCoordinates: app.showCoordinates,
                        externalCoordinates: true,
                        showLegalHighlights: app.showLegalHighlights,
                        moveAnimationDuration: app.cosmetics.moveAnimationDuration(
                          reducedMotion: app.reducedMotion,
                          speedMultiplier: app.animationSpeed,
                        ),
                        reducedMotion: app.reducedMotion,
                        flipped: _flipped,
                        blindfoldHidePieces: app.voicePreferences.isBlindfold &&
                            app.voicePreferences.blindfoldHideMode == BlindfoldHideMode.hidePieces,
                        blindfoldHideBoard: app.voicePreferences.isBlindfold &&
                            app.voicePreferences.blindfoldHideMode == BlindfoldHideMode.hideBoard,
                        interactive: _inspection == null && !_game.isGameOver &&
                            !_checkingDrawOffer &&
                            !_aiThinking &&
                            !_serverStarting &&
                            _pendingRetryMove == null &&
                            (widget.config.bot == null || _game.turn == _playerSide),
                        allowPremove: _isLocalBot && _inspection == null &&
                            _aiThinking && !_game.isGameOver && _game.turn != _playerSide &&
                            !_savingDraft && !_serverStarting,
                        premoveBoard: _premoves.isNotEmpty ? _premoves.projected(_game.board, _playerSide) : null,
                        premoveSquares: {for (final m in _premoves.moves) ...[m.from, m.to]},
                        premoveDepths: {
                          for (int i = 0; i < _premoves.moves.length; i++) ...{
                            _premoves.moves[i].from: i, _premoves.moves[i].to: i,
                          },
                        },
                        latestPremoveTo: _premoves.isNotEmpty ? _premoves.moves.last.to : null,
                        onPremove: _queueLocalPremove,
                        onCancelPremove: () => setState(_premoves.clear),
                        lastFrom: visibleGame.lastMove?.from,
                        lastTo: visibleGame.lastMove?.to,
                        checkedKingSquare: visibleGame.checkedKingSquare,
                        confirmFrom: confirmMove?.from,
                        confirmTo: confirmMove?.to,
                        numberedSquares: numbered,
                        onNumberedSquareTap: (sq) {
                          final match = clarifyMoves
                              .where((m) => (sameSrcClarify ? m.to : m.from) == sq)
                              .firstOrNull;
                          if (match != null) {
                            _voice?.chooseClarificationCandidate(match);
                          }
                        },
                        arrows: arrows,
                        legalDestinationsFor: _game.legalDestinationsFrom,
                        isPromotionMove: _game.isPromotionMove,
                        onMove: _onPlayerMove,
                      );
                    }

                    final v = _voice;
                    return v == null
                        ? buildBoard()
                        : ListenableBuilder(listenable: v, builder: (_, _) => buildBoard());
                  }(),
                  ),
                  if (!_isLocalBot || !bottomIsBot) _PlayerBar(
                    name: playerName(bottomSide, bottomIsBot),
                    avatarUrl: bottomIsBot ? null : myAvatarUrl,
                    subtitle: _aiThinking && bottomIsBot && _game.turn == bottomSide
                        ? 'Thinking...'
                        : (bottomIsBot
                            ? (widget.config.isOnlineAi ? 'Rating $_opponentDisplayRating' : widget.config.bot!.armyName)
                            : (bottomSide == Side.white ? 'White' : 'Black')),
                    isAiOpponent: bottomIsBot && widget.config.isOnlineAi,
                    countryCode: bottomIsBot && localBotForId(widget.config.bot?.id) != null
                        ? localBotForId(widget.config.bot?.id)!.countryCode
                        : widget.config.isOnlineAi
                            ? (bottomIsBot ? CountryInfo.byCode(widget.config.onlineAiOpponent?['countryCode']?.toString()).code : app.countryCode)
                            : null,
                    localPortrait: bottomIsBot ? localBotForId(widget.config.bot?.id) : null,
                    useKingAvatar: bottomIsBot && !widget.config.isOnlineAi,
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
                    captured: visibleGame.capturedPiecesBy(bottomSide),
                    resolver: resolver,
                    capturedArmyId: bottomSide == Side.white ? blackArmyId : whiteArmyId,
                    capturedColor: bottomSide.opposite,
                  ),
                ],
              ),
            ),
            if (_isLocalBot && _premoves.isNotEmpty)
              Align(alignment: Alignment.centerRight, child: TextButton.icon(
                onPressed: () => setState(_premoves.clear),
                icon: const Icon(Icons.close, size: 16), label: const Text('Clear premoves'),
              )),
            MoveTimelineNavigator(
              moves: _game.moves, labelAt: _game.moveLabelAt,
              activePly: _inspection?.moves.length ?? _game.moves.length,
              reducedMotion: app.reducedMotion,
              onSelectPly: (ply) {
                if (_inspection == null && ply < _game.moves.length) {
                  _voice?.deactivateSession();
                }
                setState(() => _inspection = ply >= _game.moves.length ? null : _game.copyAtPly(ply));
              },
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
            if (_showVoicePanel)
              VoiceControlPanel(
                controller: _voice,
                prefs: app.voicePreferences,
                onMicTap: _toggleMic,
                onOpenSettings: _openVoiceSettings,
                onToggleRevealBoard: () => ref.read(appStateProvider.notifier).updateVoicePreferences(
                      app.voicePreferences.copyWith(
                        boardRevealedTemporarily: !app.voicePreferences.boardRevealedTemporarily,
                      ),
                    ),
              ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
              ),
              child: _game.isGameOver
                  ? PostGameActions(
                      onOptions: _lastResultData == null ? null : _openResultModal,
                      onReview: _lastCompletedSummary?.uciMoves.isNotEmpty == true ? _openCompletedReview : null,
                      onAnalysis: _lastCompletedSummary?.uciMoves.isNotEmpty == true ? _openCompletedAnalysis : null,
                    )
                  : _isLocalBot ? Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _ActionIconButton(icon: Icons.refresh, label: 'Restart', onTap: _restartMatch),
                  _ActionIconButton(icon: Icons.flag_outlined, label: 'Resign', onTap: _confirmResign),
                  if (widget.config.allowHints) _ActionIconButton(icon: Icons.lightbulb_outline, label: 'Hint', onTap: _showHint),
                  if (widget.config.allowUndo) _ActionIconButton(icon: Icons.undo, label: 'Undo', onTap: _undo),
                ],
              ) : Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _ActionIconButton(icon: Icons.flip, label: 'Flip', onTap: () => setState(() => _flipped = !_flipped)),
                  if (widget.config.allowUndo) _ActionIconButton(icon: Icons.undo, label: 'Undo', onTap: _undo),
                  if (widget.config.allowHints)
                    _ActionIconButton(icon: Icons.lightbulb_outline, label: 'Hint', onTap: _showHint),
                  if ((_game.canClaimThreefoldRepetition || _game.canClaimFiftyMoveRule) &&
                      (widget.config.bot == null || _game.turn == _playerSide))
                    _ActionIconButton(
                      icon: Icons.handshake_outlined,
                      label: 'Claim Draw',
                      onTap: () {
                        final claimant = widget.config.bot != null ? _playerSide : _game.turn;
                        if (_serverAuthoritativeActive && _serverMatchId != null && widget.config.bot != null) {
                          if (_checkingDrawOffer || _aiThinking || _serverStarting || _pendingRetryMove != null) return;
                          final messenger = ScaffoldMessenger.of(context);
                          final matchId = _serverMatchId!;
                          setState(() => _checkingDrawOffer = true);
                          unawaited(() async {
                            try {
                              final res = await _campaignClient.claimDraw(
                                botId: widget.config.bot!.id,
                                matchId: matchId,
                              );
                              if (!mounted || _serverMatchId != matchId) return;
                              setState(() {
                                _checkingDrawOffer = false;
                                _game.applyServerDraw((res['match'] as Map?)?['terminationReason']?.toString());
                              });
                              _handleGameFinished(
                                serverCompletion: res['completion'] is Map
                                    ? Map<String, dynamic>.from(res['completion'] as Map)
                                    : null,
                              );
                            } catch (_) {
                              if (!mounted || _serverMatchId != matchId) return;
                              setState(() => _checkingDrawOffer = false);
                              messenger.showSnackBar(
                                const SnackBar(content: Text('Could not claim draw on server.')),
                              );
                            }
                          }());
                        } else if (_game.claimDraw(bySide: claimant)) {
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
                  if (!widget.config.isOnlineAi && (widget.config.isPractice || widget.config.isPassAndPlay))
                    _ActionIconButton(icon: Icons.refresh, label: 'Restart', onTap: () => _restartMatch()),
                  _ActionIconButton(icon: Icons.flag_outlined, label: 'Resign', color: AscendraColors.danger, onTap: _confirmResign),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return _canResumeLocal ? PopScope(
      canPop: _allowLeave,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leaveLocalGame());
      },
      child: scaffold,
    ) : scaffold;
  }

  String _botDialogue() {
    final bot = localBotForId(widget.config.bot?.id);
    final ply = _game.moves.length;
    if (ply == 0) {
      return switch (bot?.style) {
      'Tactical' || 'Aggressive' => 'Ready for a sharp game?',
      'Defensive' => 'Let’s see how you break through.',
      'Positional' => 'Small advantages matter. Your move.',
      'Gambit-oriented' => 'Shall we try something bold?',
      _ => 'Ready to play? Your move.',
      };
    }
    if (_game.isGameOver) return 'Good game.';
    final last = _game.lastMove;
    if (last?.capturedRole != null) return 'That exchange changes the position.';
    if (_game.isCheck) return 'The king is in check.';
    if (last?.isCastle == true) return 'The king has found a safer home.';
    if (ply == 1) return 'An interesting first move. Let’s see the reply.';
    if (ply <= 4) return 'The opening is taking shape.';
    if (ply <= 12) return 'Development and central control matter here.';
    if (_materialScore(Side.white) + _materialScore(Side.black) <= 24) {
      return 'The endgame rewards active kings and precise moves.';
    }
    return switch (bot?.style) {
      'Tactical' || 'Aggressive' => 'Watch the tactical chances.',
      'Defensive' => 'King safety is important here.',
      'Positional' => 'Let’s improve the pieces.',
      _ => 'There are a few ideas in this position.',
    };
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
  final bool isAiOpponent;
  final String? countryCode;
  final LocalBotProfile? localPortrait;
  final String? avatarUrl;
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
    this.isAiOpponent = false,
    this.countryCode,
    this.localPortrait,
    this.avatarUrl,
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
          if (localPortrait != null)
            LocalBotPortrait(
              seed: localPortrait!.avatarSeed,
              assetPath: localPortrait!.avatarAsset,
              size: 40,
            )
          else if (useKingAvatar)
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
              avatarUrl: avatarUrl,
              displayName: name,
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
                    if (countryCode != null) ...[
                      const SizedBox(width: 5),
                      CountryFlagWidget(countryCode: countryCode, width: 18, height: 13),
                    ],
                    if (isAiOpponent) ...[
                      const SizedBox(width: 5),
                      const Tooltip(
                        message: 'AI opponent',
                        child: _ModeBadge('AI', AscendraColors.warning),
                      ),
                    ],
                    if (relic != null) ...[
                      const SizedBox(width: 5),
                      RelicBadgeWidget(tier: relic!, size: 16),
                    ],
                  ],
                ),
                Row(
                  children: [
                    Flexible(child: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: Theme.of(context).colorScheme.onSurfaceVariant))),
                    if (captured.isNotEmpty) ...[
                      const SizedBox(width: 4),
                      Flexible(child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(mainAxisSize: MainAxisSize.min, children: captured.take(7).map(
                          (r) => PieceAssetWidget(
                            resolver: resolver, armyId: capturedArmyId,
                            color: capturedColor, role: r, size: 13,
                          ),
                        ).toList()),
                      )),
                    ],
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
