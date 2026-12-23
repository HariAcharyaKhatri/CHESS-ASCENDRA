import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart';
import '../chess/chess_game_controller.dart';
import 'chess_voice_command_parser.dart';
import 'speech_recognition_service.dart';
import 'voice_announcement_service.dart';
import 'voice_dictionary.dart';
import 'voice_move_resolver.dart';
import 'voice_permission_manager.dart';
import 'voice_preferences.dart';

/// Complete 11-state Voice Chess state machine.
enum VoiceSessionState {
  idle,
  listening,
  recognizing,
  resolving,
  awaitingClarification,
  awaitingConfirmation,
  submittingMove,
  waitingForOpponent,
  speaking,
  recovering,
  stopped,
}

class VoiceTurnSnapshot {
  final String gameId;
  final String fen;
  final int ply;
  final Side turn;

  const VoiceTurnSnapshot({
    required this.gameId,
    required this.fen,
    required this.ply,
    required this.turn,
  });

  bool matches(VoiceTurnSnapshot other) =>
      gameId == other.gameId &&
      fen == other.fen &&
      ply == other.ply &&
      turn == other.turn;
}

class VoiceSessionCallbacks {
  final VoiceTurnSnapshot Function() currentSnapshot;
  final ChessGameController Function() currentGame;
  final Side Function() playerSide;
  final bool Function() isMyTurn;
  final int Function() myTimeMs;
  final int Function() opponentTimeMs;
  final bool Function() canUndo;
  final bool Function() canRestart;
  final void Function(Square from, Square to, Role? promotion) submitMove;
  final void Function() onFlipBoard;
  final void Function() onOfferDraw;
  final void Function() onAcceptDraw;
  final void Function() onDeclineDraw;
  final void Function() onResign;
  final void Function() onUndo;
  final void Function() onRestart;

  const VoiceSessionCallbacks({
    required this.currentSnapshot,
    required this.currentGame,
    required this.playerSide,
    required this.isMyTurn,
    required this.myTimeMs,
    required this.opponentTimeMs,
    required this.canUndo,
    required this.canRestart,
    required this.submitMove,
    required this.onFlipBoard,
    required this.onOfferDraw,
    required this.onAcceptDraw,
    required this.onDeclineDraw,
    required this.onResign,
    required this.onUndo,
    required this.onRestart,
  });
}

/// Manages turn-scoped Voice Chess & Hands-Free Chess without EVER pausing chess clocks
/// or guessing moves via engine evaluation.
class VoiceSessionController extends ChangeNotifier {
  static const int maxAutoRetries = 3;
  static const double uncertainConfidenceThreshold = 0.72;

  final SpeechRecognitionService speech;
  final VoicePermissionManager permissions;
  final ChessVoiceCommandParser parser;
  final VoiceMoveResolver resolver;
  final VoiceSessionCallbacks callbacks;

  VoicePreferences _prefs;
  VoiceSessionState _state = VoiceSessionState.idle;
  String _partialText = '';
  String _lastRecognizedText = '';
  String? _statusMessage;
  String? _lastError;
  String? _lastAnnouncement;
  bool _onDeviceAvailable = false;
  bool _headsetConnected = false;
  int _retryCount = 0;
  bool _isSpeaking = false;
  bool _disposed = false;

  VoiceTurnSnapshot? _listenSnapshot;
  String? _lastFinalSignature;
  DateTime? _lastFinalAt;
  int? _lastSubmittedPly;

  ResolvedVoiceMove? _pendingConfirmMove;
  VoiceUtilityCommand? _pendingConfirmUtility;
  List<ResolvedVoiceMove> _pendingClarificationMoves = const [];
  bool _awaitingPromotion = false;
  String? _pendingUndoClarificationPrompt;

  StreamSubscription<VoicePlatformEvent>? _eventSub;
  Timer? _retryTimer;

  VoiceSessionController({
    required this.speech,
    required this.permissions,
    required this.parser,
    required this.resolver,
    required this.callbacks,
    required VoicePreferences initialPreferences,
  }) : _prefs = initialPreferences {
    _eventSub = speech.events.listen(_handlePlatformEvent);
  }

  static Future<VoiceSessionController> create({
    required VoiceSessionCallbacks callbacks,
    required VoicePreferences initialPreferences,
    VoicePlatformBridge? bridge,
  }) async {
    final dict = await VoiceDictionary.loadFromAssets();
    final actualBridge = bridge ?? AndroidMethodChannelVoiceBridge();
    return VoiceSessionController(
      speech: SpeechRecognitionService(bridge: actualBridge),
      permissions: VoicePermissionManager(actualBridge),
      parser: ChessVoiceCommandParser(dict),
      resolver: VoiceMoveResolver(dict),
      callbacks: callbacks,
      initialPreferences: initialPreferences,
    );
  }

  VoicePreferences get preferences => _prefs;
  VoiceSessionState get state => _state;
  String get partialText => _partialText;
  String get lastRecognizedText => _lastRecognizedText;
  String? get statusMessage => _statusMessage;
  String? get lastError => _lastError;
  String? get lastAnnouncement => _lastAnnouncement;
  bool get onDeviceAvailable => _onDeviceAvailable;
  bool get headsetConnected => _headsetConnected;
  bool get isSpeaking => _isSpeaking;
  ResolvedVoiceMove? get pendingConfirmMove => _pendingConfirmMove;
  VoiceUtilityCommand? get pendingConfirmUtility => _pendingConfirmUtility;
  List<ResolvedVoiceMove> get pendingClarificationMoves => _pendingClarificationMoves;
  bool get awaitingPromotion => _awaitingPromotion;

  bool get hasPendingConfirmation =>
      _pendingConfirmMove != null || _pendingConfirmUtility != null;

  void updatePreferences(VoicePreferences next) {
    _prefs = next;
    if (!next.isVoiceEnabled) {
      stopSession();
    } else if (next.isHandsFree && next.autoListenOnMyTurn && callbacks.isMyTurn() && !_isSpeaking) {
      startListeningTurn();
    }
    _notify();
  }

  Future<void> startListeningTurn() async {
    if (_disposed || !_prefs.isVoiceEnabled) return;
    if (_isSpeaking) return;
    if (callbacks.currentGame().isGameOver) {
      _setState(VoiceSessionState.stopped, message: 'Game finished.');
      return;
    }
    if (!callbacks.isMyTurn()) {
      _setState(VoiceSessionState.waitingForOpponent, message: 'Waiting for opponent.');
      return;
    }

    _retryTimer?.cancel();
    final granted = await permissions.ensureMicrophonePermission();
    if (!granted) {
      _lastError = 'Microphone permission denied. Touch controls remain active.';
      _setState(VoiceSessionState.stopped, message: _lastError);
      return;
    }
    final status = await permissions.checkStatus();
    _onDeviceAvailable = status.onDeviceAvailable;
    _headsetConnected = status.headsetConnected;
    if (!status.speechServiceAvailable) {
      _lastError = 'Speech recognition service unavailable on this device.';
      _setState(VoiceSessionState.stopped, message: _lastError);
      return;
    }

    // Capture exact board snapshot so stale transcripts cannot execute after position changes!
    _listenSnapshot = callbacks.currentSnapshot();
    _partialText = '';
    _lastError = null;
    _setState(VoiceSessionState.listening, message: _prefs.preferOnDeviceRecognition && !_onDeviceAvailable
        ? 'Listening (network recognition may be used)...'
        : 'Listening...');

    final ok = await speech.startListening(
      locale: _prefs.language,
      preferOffline: _prefs.preferOnDeviceRecognition,
    );
    if (!ok) {
      _lastError = 'Could not start microphone listener.';
      _setState(VoiceSessionState.stopped, message: _lastError);
    }
  }

  Future<void> stopSession() async {
    _retryTimer?.cancel();
    _pendingConfirmMove = null;
    _pendingConfirmUtility = null;
    _pendingClarificationMoves = const [];
    _awaitingPromotion = false;
    await speech.cancelListening();
    await speech.stopSpeaking();
    _isSpeaking = false;
    _setState(VoiceSessionState.stopped, message: 'Voice stopped.');
  }

  Future<void> pauseForBackground() async {
    _retryTimer?.cancel();
    await speech.cancelListening();
    await speech.stopSpeaking();
    _isSpeaking = false;
    if (_state != VoiceSessionState.stopped) {
      _setState(VoiceSessionState.idle, message: 'Paused in background.');
    }
  }

  void onTurnChanged() {
    if (_disposed || !_prefs.isVoiceEnabled) return;
    _pendingConfirmMove = null;
    _pendingClarificationMoves = const [];
    _awaitingPromotion = false;
    _retryCount = 0;

    if (callbacks.currentGame().isGameOver) {
      speech.cancelListening();
      _setState(VoiceSessionState.stopped);
      return;
    }

    if (callbacks.isMyTurn()) {
      if (_prefs.isHandsFree && _prefs.autoListenOnMyTurn && !_isSpeaking) {
        startListeningTurn();
      } else if (!_isSpeaking) {
        _setState(VoiceSessionState.idle, message: 'Your turn — tap mic to speak.');
      }
    } else {
      speech.cancelListening();
      _setState(VoiceSessionState.waitingForOpponent, message: 'Waiting for opponent...');
    }
  }

  Future<void> announceMoveRecord(MoveRecord record, {bool isMyMove = false, bool isCheck = false, bool isCheckmate = false}) async {
    if (_disposed || !_prefs.isVoiceEnabled) return;
    if (isMyMove && !_prefs.announceMyMoves) return;
    if (!isMyMove && !_prefs.announceOpponentMoves) return;

    final phrase = VoiceAnnouncementService.formatMove(
      style: _prefs.announcementStyle,
      movedBy: record.movedBy,
      movedRole: record.movedRole,
      from: record.from,
      to: record.to,
      capturedRole: record.capturedRole,
      isEnPassant: record.capturedRole == Role.pawn &&
          record.movedRole == Role.pawn &&
          record.from.file != record.to.file &&
          record.san.contains('x'),
      isCastle: record.isCastle,
      isCastleQueenside: record.isCastle && record.to.file == File.c,
      promotion: record.promotionRole,
      isCheck: isCheck,
      isCheckmate: isCheckmate,
      announceCaptures: _prefs.announceCaptures,
      announceChecks: _prefs.announceChecks,
    );
    await _speakInternal(phrase);
  }

  Future<void> announceGameOutcome(String label, {String? winnerName}) async {
    if (_disposed || !_prefs.isVoiceEnabled) return;
    final phrase = VoiceAnnouncementService.formatGameOutcome(
      style: _prefs.announcementStyle,
      outcomeLabel: label,
      winnerName: winnerName,
    );
    await _speakInternal(phrase);
  }

  Future<void> announceLowTime(int remainingMs) async {
    if (_disposed || !_prefs.isVoiceEnabled || !_prefs.announceTime) return;
    final phrase = VoiceAnnouncementService.formatLowTimeWarning(
      remainingMs,
      style: _prefs.announcementStyle,
    );
    await _speakInternal(phrase);
  }

  void _handlePlatformEvent(VoicePlatformEvent evt) {
    if (_disposed) return;
    switch (evt.type) {
      case 'status':
        if (evt.status == 'listening') {
          _setState(VoiceSessionState.listening);
        } else if (evt.status == 'recognizing') {
          _setState(VoiceSessionState.recognizing);
        }
      case 'partial':
        // NEVER execute partial recognition results!
        _partialText = evt.text ?? '';
        _notify();
      case 'final':
        if (_isSpeaking) {
          // Echo prevention guard: discard any speech result captured during TTS output.
          return;
        }
        final text = (evt.text ?? '').trim();
        if (text.isEmpty) {
          _scheduleRetryIfHandsFree('Did not catch that.');
          return;
        }
        _handleFinalTranscript(text, confidence: evt.confidence);
      case 'tts_start':
        _isSpeaking = true;
        speech.cancelListening();
        _setState(VoiceSessionState.speaking);
      case 'tts_done':
      case 'tts_error':
        _isSpeaking = false;
        final needsReply = hasPendingConfirmation || _pendingClarificationMoves.isNotEmpty;
        final nextIdleState = hasPendingConfirmation
            ? VoiceSessionState.awaitingConfirmation
            : (_pendingClarificationMoves.isNotEmpty
                ? VoiceSessionState.awaitingClarification
                : (callbacks.isMyTurn() ? VoiceSessionState.idle : VoiceSessionState.waitingForOpponent));
        if (!callbacks.currentGame().isGameOver &&
            callbacks.isMyTurn() &&
            _prefs.isHandsFree &&
            (_prefs.autoListenOnMyTurn || needsReply) &&
            _state != VoiceSessionState.stopped) {
          _setState(nextIdleState);
          _retryTimer?.cancel();
          _retryTimer = Timer(const Duration(milliseconds: 220), () {
            if (!_disposed && !_isSpeaking && callbacks.isMyTurn()) {
              startListeningTurn();
            }
          });
        } else if (_state == VoiceSessionState.speaking) {
          _setState(nextIdleState);
        }
      case 'error':
        final code = evt.errorMessage ?? 'speech_error';
        if (code == 'permission_denied' || code == 'speech_unavailable') {
          _lastError = 'Voice error: $code. Using touch controls.';
          _setState(VoiceSessionState.stopped, message: _lastError);
        } else {
          _scheduleRetryIfHandsFree(code);
        }
    }
  }

  /// Exposed cleanly for unit tests & UI manual transcript testing.
  Future<void> processTranscript(
    String transcript, {
    double confidence = 0.9,
    VoiceTurnSnapshot? snapshotOverride,
  }) async {
    if (_isSpeaking) return; // Echo guard!
    if (snapshotOverride != null) {
      _listenSnapshot = snapshotOverride;
    } else {
      _listenSnapshot ??= callbacks.currentSnapshot();
    }
    await _handleFinalTranscript(transcript, confidence: confidence);
  }

  Future<void> _handleFinalTranscript(String text, {required double confidence}) async {
    // Duplicate callback suppression within 1.5s on the exact same ply.
    final now = DateTime.now();
    final curSnap = callbacks.currentSnapshot();
    final sig = '${curSnap.gameId}:${curSnap.ply}:${text.toLowerCase()}';
    if (_lastFinalSignature == sig &&
        _lastFinalAt != null &&
        now.difference(_lastFinalAt!) < const Duration(milliseconds: 1500)) {
      return;
    }
    _lastFinalSignature = sig;
    _lastFinalAt = now;

    // Stale board position check!
    if (_listenSnapshot != null && !_listenSnapshot!.matches(curSnap)) {
      _pendingConfirmMove = null;
      _pendingClarificationMoves = const [];
      _awaitingPromotion = false;
      _lastError = 'Board changed while listening. Ignored stale command.';
      _setState(VoiceSessionState.idle, message: _lastError);
      await _speakInternal('Board changed. Please repeat your move.');
      return;
    }

    _retryCount = 0;
    _lastRecognizedText = text;
    _partialText = '';
    _setState(VoiceSessionState.resolving, message: 'Resolving "$text"...');

    final parsed = parser.parse(
      text,
      awaitingClarification: _pendingClarificationMoves.isNotEmpty,
      awaitingPromotion: _awaitingPromotion,
    );

    if (parsed is ParsedUtilityCommand) {
      await _handleUtility(parsed.command);
      return;
    }

    if (parsed is ParsedClarificationSource) {
      final res = _awaitingPromotion
          ? (parsed.promotion != null
              ? resolver.resolvePromotionChoice(
                  pending: _pendingClarificationMoves,
                  promotion: parsed.promotion!,
                )
              : VoiceMoveResolution(
                  status: VoiceMoveResolutionStatus.needsPromotionChoice,
                  candidates: _pendingClarificationMoves,
                  message: 'Please say Queen, Rook, Bishop, or Knight.',
                ))
          : resolver.resolveClarification(
              pending: _pendingClarificationMoves,
              clarification: parsed,
            );
      await _applyResolution(res, confidence: confidence, wasClarified: true);
      return;
    }

    if (parsed is ParsedUnrecognized) {
      _lastError = parsed.reason;
      _setState(VoiceSessionState.idle, message: parsed.reason);
      await _speakInternal('Move not understood. Please repeat.');
      return;
    }

    if (parsed is ParsedMoveCommand) {
      if (!callbacks.isMyTurn()) {
        _setState(VoiceSessionState.waitingForOpponent, message: 'It is not your turn.');
        await _speakInternal('It is not your turn.');
        return;
      }
      final res = resolver.resolve(pos: callbacks.currentGame().position, command: parsed);
      await _applyResolution(res, confidence: confidence, wasClarified: false);
    }
  }

  Future<void> _applyResolution(
    VoiceMoveResolution res, {
    required double confidence,
    required bool wasClarified,
  }) async {
    switch (res.status) {
      case VoiceMoveResolutionStatus.notFound:
        _pendingClarificationMoves = const [];
        _awaitingPromotion = false;
        _lastError = res.message;
        _setState(VoiceSessionState.idle, message: res.message);
        await _speakInternal('Illegal move or not understood. Please repeat.');
      case VoiceMoveResolutionStatus.needsPromotionChoice:
        _pendingClarificationMoves = res.candidates;
        _awaitingPromotion = true;
        _setState(VoiceSessionState.awaitingClarification, message: res.message);
        await _speakInternal(res.message);
      case VoiceMoveResolutionStatus.ambiguous:
        _pendingClarificationMoves = res.candidates;
        _awaitingPromotion = false;
        _setState(VoiceSessionState.awaitingClarification, message: res.message);
        await _speakInternal(res.message);
      case VoiceMoveResolutionStatus.resolved:
        final mv = res.singleMove!;
        _pendingClarificationMoves = const [];
        _awaitingPromotion = false;
        final needsConfirm = switch (_prefs.confirmPolicy) {
          VoiceConfirmPolicy.always => true,
          VoiceConfirmPolicy.uncertainOnly =>
            confidence < uncertainConfidenceThreshold || mv.fromMultiInterpretation || wasClarified,
          VoiceConfirmPolicy.instant => false,
        };
        if (needsConfirm) {
          _pendingConfirmMove = mv;
          _pendingConfirmUtility = null;
          final phrase = VoiceAnnouncementService.formatMove(
            style: _prefs.announcementStyle,
            movedBy: mv.movedBy,
            movedRole: mv.movedRole,
            from: mv.from,
            to: mv.to,
            capturedRole: mv.capturedRole,
            isEnPassant: mv.isEnPassant,
            isCastle: mv.isCastle,
            isCastleQueenside: mv.isCastleQueenside,
            promotion: mv.promotion,
            isCheck: mv.isCheck,
            isCheckmate: mv.isCheckmate,
          );
          _setState(VoiceSessionState.awaitingConfirmation, message: 'Confirm $phrase?');
          await _speakInternal('Confirm $phrase? Say confirm or cancel.');
        } else {
          await _submitResolvedMove(mv);
        }
    }
  }

  Future<void> confirmPending() async {
    if (_pendingConfirmUtility != null) {
      final cmd = _pendingConfirmUtility!;
      _pendingConfirmUtility = null;
      _setState(VoiceSessionState.idle);
      switch (cmd) {
        case VoiceUtilityCommand.resign:
          callbacks.onResign();
        case VoiceUtilityCommand.acceptDraw:
          callbacks.onAcceptDraw();
        case VoiceUtilityCommand.restart:
          callbacks.onRestart();
        default:
          break;
      }
      return;
    }
    if (_pendingConfirmMove != null) {
      final mv = _pendingConfirmMove!;
      _pendingConfirmMove = null;
      await _submitResolvedMove(mv);
    }
  }

  void cancelPending() {
    _pendingConfirmMove = null;
    _pendingConfirmUtility = null;
    _pendingClarificationMoves = const [];
    _awaitingPromotion = false;
    _pendingUndoClarificationPrompt = null;
    _setState(VoiceSessionState.idle, message: 'Cancelled.');
  }

  Future<void> _submitResolvedMove(ResolvedVoiceMove mv) async {
    final snap = callbacks.currentSnapshot();
    if (_listenSnapshot != null && !_listenSnapshot!.matches(snap)) {
      _lastError = 'Position changed before move could be submitted.';
      _setState(VoiceSessionState.idle, message: _lastError);
      return;
    }
    if (_lastSubmittedPly == snap.ply) {
      // Duplicate move submission guard.
      return;
    }
    _lastSubmittedPly = snap.ply;
    _setState(VoiceSessionState.submittingMove, message: 'Playing ${mv.san}...');
    callbacks.submitMove(mv.from, mv.to, mv.promotion);
    _listenSnapshot = null;
    _pendingUndoClarificationPrompt = null;
    if (!callbacks.currentGame().isGameOver) {
      _setState(
        callbacks.isMyTurn() ? VoiceSessionState.idle : VoiceSessionState.waitingForOpponent,
      );
    }
  }

  Future<void> _handleUtility(VoiceUtilityCommand cmd) async {
    final game = callbacks.currentGame();
    final style = _prefs.announcementStyle;
    switch (cmd) {
      case VoiceUtilityCommand.confirm:
        await confirmPending();
      case VoiceUtilityCommand.cancel:
        cancelPending();
        await _speakInternal('Cancelled.');
      case VoiceUtilityCommand.stopListening:
        await stopSession();
      case VoiceUtilityCommand.repeat:
        await _speakInternal(_lastAnnouncement ?? _pendingUndoClarificationPrompt ?? 'Nothing to repeat.');
      case VoiceUtilityCommand.lastMove:
        final lm = game.lastMove;
        if (lm == null) {
          await _speakInternal('No moves played yet.');
        } else {
          await _speakInternal(VoiceAnnouncementService.formatMove(
            style: style,
            movedBy: lm.movedBy,
            movedRole: lm.movedRole,
            from: lm.from,
            to: lm.to,
            capturedRole: lm.capturedRole,
            isCastle: lm.isCastle,
            isCastleQueenside: lm.isCastle && lm.to.file == File.c,
            promotion: lm.promotionRole,
          ));
        }
      case VoiceUtilityCommand.myTime:
        await _speakInternal(
          'Your time: ${VoiceAnnouncementService.formatClockSeconds(callbacks.myTimeMs(), style: style)}',
        );
      case VoiceUtilityCommand.opponentTime:
        await _speakInternal(
          'Opponent time: ${VoiceAnnouncementService.formatClockSeconds(callbacks.opponentTimeMs(), style: style)}',
        );
      case VoiceUtilityCommand.whoseTurn:
        await _speakInternal(VoiceAnnouncementService.describeWhoseTurn(game.turn, style: style));
      case VoiceUtilityCommand.readBoard:
        final w = VoiceAnnouncementService.describePiecesForSide(game.board, Side.white, style: style);
        final b = VoiceAnnouncementService.describePiecesForSide(game.board, Side.black, style: style);
        await _speakInternal('$w. $b');
      case VoiceUtilityCommand.readWhitePieces:
        await _speakInternal(VoiceAnnouncementService.describePiecesForSide(game.board, Side.white, style: style));
      case VoiceUtilityCommand.readBlackPieces:
        await _speakInternal(VoiceAnnouncementService.describePiecesForSide(game.board, Side.black, style: style));
      case VoiceUtilityCommand.whereIsMyKing:
        await _speakInternal(VoiceAnnouncementService.describeKingSquare(game.board, callbacks.playerSide(), style: style));
      case VoiceUtilityCommand.flipBoard:
        callbacks.onFlipBoard();
        await _speakInternal('Board flipped.');
      case VoiceUtilityCommand.offerDraw:
        callbacks.onOfferDraw();
        await _speakInternal('Draw offered.');
      case VoiceUtilityCommand.declineDraw:
        callbacks.onDeclineDraw();
        await _speakInternal('Draw declined.');
      case VoiceUtilityCommand.undo:
        if (!callbacks.canUndo()) {
          await _speakInternal('Undo is disabled in this mode.');
        } else {
          callbacks.onUndo();
          await _speakInternal('Undid last move.');
        }
      case VoiceUtilityCommand.resign:
      case VoiceUtilityCommand.acceptDraw:
      case VoiceUtilityCommand.restart:
        if (cmd == VoiceUtilityCommand.restart && !callbacks.canRestart()) {
          await _speakInternal('Restart is disabled in this mode.');
          return;
        }
        _pendingConfirmUtility = cmd;
        _pendingConfirmMove = null;
        final label = switch (cmd) {
          VoiceUtilityCommand.resign => 'resign this game',
          VoiceUtilityCommand.acceptDraw => 'accept the draw',
          _ => 'restart this game',
        };
        _setState(VoiceSessionState.awaitingConfirmation, message: 'Confirm $label?');
        await _speakInternal('Confirm $label? Say confirm or cancel.');
    }
  }

  Future<void> _speakInternal(String text) async {
    _lastAnnouncement = text;
    _isSpeaking = true;
    await speech.cancelListening();
    _setState(VoiceSessionState.speaking, message: text);
    final ok = await speech.speak(
      text: text,
      locale: _prefs.announcementStyle == VoiceAnnouncementStyle.hindi ? 'hi-IN' : _prefs.language,
      voiceName: _prefs.voiceName,
      rate: _prefs.speakingSpeed,
      pitch: _prefs.pitch,
      volume: _prefs.volume,
    );
    if (!ok) {
      // Fallback cleanly when TTS engine isn't initialized (e.g., headless tests or missing TTS voice)
      _isSpeaking = false;
      _setState(callbacks.isMyTurn() ? VoiceSessionState.idle : VoiceSessionState.waitingForOpponent);
    }
  }

  void _scheduleRetryIfHandsFree(String reason) {
    if (!_prefs.isHandsFree || !_prefs.autoListenOnMyTurn || !callbacks.isMyTurn()) {
      _lastError = reason;
      _setState(VoiceSessionState.idle, message: reason);
      return;
    }
    if (_retryCount >= maxAutoRetries) {
      _lastError = 'Paused after $maxAutoRetries retries ($reason). Tap mic to resume.';
      _setState(VoiceSessionState.idle, message: _lastError);
      return;
    }
    _retryCount++;
    final delayMs = 400 * _retryCount;
    _setState(VoiceSessionState.recovering, message: 'Retrying mic ($_retryCount/$maxAutoRetries)...');
    _retryTimer?.cancel();
    _retryTimer = Timer(Duration(milliseconds: delayMs), () {
      if (!_disposed && callbacks.isMyTurn() && !_isSpeaking) {
        startListeningTurn();
      }
    });
  }

  void _setState(VoiceSessionState next, {String? message}) {
    _state = next;
    if (message != null) _statusMessage = message;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _eventSub?.cancel();
    speech.release();
    super.dispose();
  }
}
