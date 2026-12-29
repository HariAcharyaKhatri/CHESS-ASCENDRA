import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart';
import '../chess/chess_game_controller.dart';
import 'chess_voice_command_parser.dart';
import 'speech_recognition_service.dart';
import 'voice_announcement_service.dart';
import 'voice_attempt_log.dart';
import 'voice_dictionary.dart';
import 'voice_move_resolver.dart';
import 'voice_permission_manager.dart';
import 'voice_preferences.dart';

/// Explicit high-level Phase 4 Voice Chess state machine.
enum VoiceFlowState {
  off,
  initializing,
  listening,
  processing,
  awaitingClarification,
  waitingForOpponent,
  error,
}

enum VoiceOutcomeStatus {
  none,
  listening,
  processing,
  executed,
  rejected,
  clarification,
  confirmation,
  waiting,
  error,
}

/// Voice chess session, from mic startup through move submission.
enum VoiceSessionState {
  idle,
  starting,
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
  final bool Function() onDeclineDraw;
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
  static const int maxQuietTurnRetries = 12;
  static const double uncertainConfidenceThreshold = 0.72;
  static const Duration clarificationTimeout = Duration(seconds: 15);
  static const Duration utilityConfirmationTimeout = Duration(seconds: 15);

  final SpeechRecognitionService speech;
  final VoicePermissionManager permissions;
  final ChessVoiceCommandParser parser;
  final VoiceMoveResolver resolver;
  final VoiceSessionCallbacks callbacks;
  final VoiceAttemptLog attemptLog;

  VoicePreferences _prefs;
  VoiceSessionState _state = VoiceSessionState.idle;
  String _partialText = '';
  String _lastRecognizedText = '';
  String _lastInterpretedMove = '';
  VoiceOutcomeStatus _lastOutcomeStatus = VoiceOutcomeStatus.none;
  String _lastOutcomeReason = '';
  String? _statusMessage;
  String? _lastError;
  String? _lastAnnouncement;
  bool _onDeviceAvailable = false;
  bool _headsetConnected = false;
  int _retryCount = 0;
  int _quietRetryCount = 0;
  bool _isSpeaking = false;
  int _listenEpoch = 0;
  bool _starting = false;
  bool _acceptSpeech = false;
  bool _paused = false;
  bool _manuallyStopped = false;
  bool _sessionConsentActive = false; // Phase 3: strictly ephemeral per-game manual consent!
  bool _checkingPermission = false;
  Completer<void>? _permissionResume;
  bool _preferSystem = false;
  bool _voskUnavailableForGame = false;
  bool _usingOffline = false;
  bool _usingVosk = false;
  bool _systemAvailable = false;
  bool _reopenMicOnce = false;
  Timer? _listenDeadline;
  Timer? _clarificationTimer;
  static const Duration fragmentTimeout = Duration(seconds: 4);
  Timer? _fragmentTimer;
  String? _fragmentPrefix;
  VoiceTurnSnapshot? _fragmentSnapshot;
  DateTime? _fragmentAt;
  bool _pendingClarificationNeedsConfirmation = false;

  String get activeRecognitionEngineLabel => _usingVosk
      ? 'Vosk (offline)'
      : _usingOffline ? 'Android (on-device)' : 'Android (system)';

  static final _unknownToken = RegExp(r'\[unk\]', caseSensitive: false);
  bool _isFragmentPrefix(String phrase) {
    final tokens = phrase.trim().toLowerCase().split(RegExp(r'\s+'));
    if (tokens.length > 2 || tokens.isEmpty) return false;
    final roles = resolver.dictionary.roleAliases.values.expand((v) => v)
        .map((v) => v.toLowerCase()).toSet();
    final files = resolver.dictionary.fileAliases.values.expand((v) => v)
        .map((v) => v.toLowerCase()).toSet()
        ..addAll(const ['a','b','c','d','e','f','g','h','alpha','bravo','charlie','delta','echo','foxtrot','golf','hotel']);
    return tokens.length == 1
        ? roles.contains(tokens.first) || files.contains(tokens.first)
        : roles.contains(tokens.first) && files.contains(tokens.last);
  }

  bool _isFragmentTail(String phrase) {
    final tokens = phrase.trim().toLowerCase().split(RegExp(r'\s+'));
    final files = resolver.dictionary.fileAliases.values.expand((v) => v)
        .map((v) => v.toLowerCase()).toSet()
        ..addAll(const ['a','b','c','d','e','f','g','h','alpha','bravo','charlie','delta','echo','foxtrot','golf','hotel']);
    final ranks = resolver.dictionary.rankAliases.values.expand((v) => v)
        .map((v) => v.toLowerCase()).toSet()
        ..addAll(const ['1','2','3','4','5','6','7','8','one','two','three','four','five','six','seven','eight']);
    return (tokens.length == 1 && (ranks.contains(tokens.first) || RegExp(r'^[a-h][1-8]$').hasMatch(tokens.first))) ||
        (tokens.length == 2 && files.contains(tokens.first) && ranks.contains(tokens.last));
  }

  void _clearFragment() {
    _fragmentTimer?.cancel();
    _fragmentPrefix = null;
    _fragmentSnapshot = null;
    _fragmentAt = null;
  }

  void _rememberFragment(String prefix, VoiceTurnSnapshot snapshot, {DateTime? startedAt}) {
    _clearFragment();
    _fragmentPrefix = prefix;
    _fragmentSnapshot = snapshot;
    _fragmentAt = startedAt ?? DateTime.now();
    final remaining = fragmentTimeout - DateTime.now().difference(_fragmentAt!);
    if (remaining <= Duration.zero) {
      _clearFragment();
      return;
    }
    _fragmentTimer = Timer(remaining, _clearFragment);
  }

  void _rearmAfterIncomplete(String message) {
    _lastError = null;
    _setState(VoiceSessionState.recovering, message: message);
    final snapshot = callbacks.currentSnapshot();
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(milliseconds: 250), () {
      if (!_disposed && !_paused && !_manuallyStopped && _sessionConsentActive &&
          callbacks.isMyTurn() && !callbacks.currentGame().isGameOver &&
          snapshot.matches(callbacks.currentSnapshot())) {
        unawaited(startListeningTurn());
      }
    });
  }

  Timer? _utilityConfirmationTimer;
  VoiceTurnSnapshot? _utilityConfirmationSnapshot;
  DateTime? _utilityConfirmationDeadline;

  void _clearUtilityConfirmation() {
    _utilityConfirmationTimer?.cancel();
    _utilityConfirmationTimer = null;
    _utilityConfirmationSnapshot = null;
    _utilityConfirmationDeadline = null;
    _pendingConfirmUtility = null;
  }

  // Start the response window only when TTS finishes (or its watchdog fires).
  void _armUtilityConfirmationWindow() {
    if (_pendingConfirmUtility == null || _utilityConfirmationDeadline != null) return;
    _utilityConfirmationDeadline = DateTime.now().add(utilityConfirmationTimeout);
    _utilityConfirmationTimer = Timer(utilityConfirmationTimeout, () {
      if (_disposed || _pendingConfirmUtility == null) return;
      _clearUtilityConfirmation();
      _lastOutcomeStatus = VoiceOutcomeStatus.rejected;
      _lastOutcomeReason = 'Confirmation expired.';
      _setState(
        callbacks.isMyTurn() ? VoiceSessionState.idle : VoiceSessionState.waitingForOpponent,
        message: 'Confirmation expired. Speak the command again.',
      );
    });
  }
  DateTime? _micTapAt;
  DateTime? _finalHeardAt;
  DateTime? _moveSubmittedAt;
  int? _lastActivationLatencyMs;
  int? _lastSpeechToMoveLatencyMs;
  int? _lastRearmLatencyMs;

  bool get micActive => _starting || _acceptSpeech;
  bool get sessionConsentActive => _sessionConsentActive;
  int? get lastActivationLatencyMs => _lastActivationLatencyMs;
  int? get lastSpeechToMoveLatencyMs => _lastSpeechToMoveLatencyMs;
  int? get lastRearmLatencyMs => _lastRearmLatencyMs;

  VoiceFlowState get flowState {
    if (!_sessionConsentActive || !_prefs.isVoiceEnabled) return VoiceFlowState.off;
    if (_pendingClarificationMoves.isNotEmpty || _awaitingPromotion) {
      return VoiceFlowState.awaitingClarification;
    }
    return switch (_state) {
      VoiceSessionState.starting || VoiceSessionState.recovering => VoiceFlowState.initializing,
      VoiceSessionState.listening || VoiceSessionState.recognizing => VoiceFlowState.listening,
      VoiceSessionState.resolving || VoiceSessionState.submittingMove => VoiceFlowState.processing,
      VoiceSessionState.awaitingClarification || VoiceSessionState.awaitingConfirmation => VoiceFlowState.awaitingClarification,
      VoiceSessionState.waitingForOpponent => VoiceFlowState.waitingForOpponent,
      VoiceSessionState.stopped => _lastError != null ? VoiceFlowState.error : VoiceFlowState.off,
      VoiceSessionState.speaking => VoiceFlowState.listening,
      VoiceSessionState.idle => _lastError != null ? VoiceFlowState.error : VoiceFlowState.listening,
    };
  }

  bool _disposed = false;

  void _armClarificationTimer() {
    _clarificationTimer?.cancel();
    _clarificationTimer = Timer(clarificationTimeout, () {
      if (_disposed || !_sessionConsentActive) return;
      if (_pendingClarificationMoves.isEmpty && !_awaitingPromotion && _pendingConfirmMove == null) return;
      _pendingClarificationMoves = const [];
      _awaitingPromotion = false;
      _pendingClarificationNeedsConfirmation = false;
      _pendingConfirmMove = null;
      _clearUtilityConfirmation();
      _lastError = null;
      _setState(
        callbacks.isMyTurn() ? VoiceSessionState.idle : VoiceSessionState.waitingForOpponent,
        message: 'Selection cleared — listening for a new move.',
      );
      if (_prefs.isHandsFree && _prefs.autoListenOnMyTurn && !_paused && !_manuallyStopped && callbacks.isMyTurn()) {
        unawaited(startListeningTurn());
      }
    });
  }

  void _clearClarificationState({bool clearTimer = true}) {
    if (clearTimer) _clarificationTimer?.cancel();
    _pendingClarificationMoves = const [];
    _awaitingPromotion = false;
    _pendingClarificationNeedsConfirmation = false;
    _clearFragment();
    _pendingConfirmMove = null;
    _clearUtilityConfirmation();
    _pendingUndoClarificationPrompt = null;
  }

  /// Explicitly activates Hands-Free Voice Chess for the CURRENT eligible game only.
  /// Never persisted across games, rematches, restarts, navigation, or background resume.
  Future<void> activateHandsFreeSession() async {
    if (_disposed) return;
    _paused = false;
    _manuallyStopped = false;
    _sessionConsentActive = true;
    _retryCount = 0;
    _quietRetryCount = 0;
    _prefs = _prefs.copyWith(
      mode: _prefs.mode == VoiceMode.blindfold ? VoiceMode.blindfold : VoiceMode.handsFree,
      autoListenOnMyTurn: true,
    );
    if (callbacks.isMyTurn() && !callbacks.currentGame().isGameOver) {
      await startListeningTurn(userInitiated: true);
    } else {
      _setState(VoiceSessionState.waitingForOpponent, message: 'Voice ready — waiting for your turn.');
    }
  }

  /// Completely stops recording, recognition, TTS, callbacks, and highlights for this game.
  Future<void> deactivateSession() async {
    _sessionConsentActive = false;
    await stopSession();
  }

  VoiceTurnSnapshot? _listenSnapshot;
  String? _lastFinalSignature;
  DateTime? _lastFinalAt;
  String? _lastSubmittedMoveKey;

  ResolvedVoiceMove? _pendingConfirmMove;
  VoiceUtilityCommand? _pendingConfirmUtility;
  List<ResolvedVoiceMove> _pendingClarificationMoves = const [];
  bool _awaitingPromotion = false;
  String? _pendingUndoClarificationPrompt;

  StreamSubscription<VoicePlatformEvent>? _eventSub;
  Timer? _retryTimer;
  Timer? _ttsWatchdog;
  int _ttsEpoch = 0;
  Duration _ttsDeadline = const Duration(seconds: 12);

  VoiceSessionController({
    required this.speech,
    required this.permissions,
    required this.parser,
    required this.resolver,
    required this.callbacks,
    required VoicePreferences initialPreferences,
    bool initialSessionConsent = false,
    VoiceAttemptLog? attemptLog,
  })  : _prefs = initialPreferences,
        _sessionConsentActive = initialSessionConsent,
        attemptLog = attemptLog ?? VoiceAttemptLog.instance {
    _eventSub = speech.events.listen(
      _handlePlatformEvent,
      onError: (Object error) {
        if (_acceptSpeech) _listenFailed('service_error');
      },
    );
  }

  static Future<VoiceSessionController> create({
    required VoiceSessionCallbacks callbacks,
    required VoicePreferences initialPreferences,
    bool initialSessionConsent = false,
    VoicePlatformBridge? bridge,
    VoiceAttemptLog? attemptLog,
  }) async {
    final dict = await VoiceDictionary.loadFromAssets();
    final actualBridge = bridge ?? AndroidMethodChannelVoiceBridge();
    final log = attemptLog ?? VoiceAttemptLog.instance;
    unawaited(log.load());
    return VoiceSessionController(
      speech: SpeechRecognitionService(bridge: actualBridge),
      permissions: VoicePermissionManager(actualBridge),
      parser: ChessVoiceCommandParser(dict),
      resolver: VoiceMoveResolver(dict),
      callbacks: callbacks,
      initialPreferences: initialPreferences,
      initialSessionConsent: initialSessionConsent,
      attemptLog: log,
    );
  }

  VoicePreferences get preferences => _prefs;
  VoiceSessionState get state => _state;
  String get partialText => _partialText;
  String get lastRecognizedText => _lastRecognizedText;
  String get lastInterpretedMove => _lastInterpretedMove;
  VoiceOutcomeStatus get lastOutcomeStatus => _lastOutcomeStatus;
  String get lastOutcomeReason => _lastOutcomeReason;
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

  void updatePreferences(VoicePreferences next, {bool autoStart = true}) {
    final changed = next.language != _prefs.language ||
        next.preferOnDeviceRecognition != _prefs.preferOnDeviceRecognition ||
        next.recognitionEngine != _prefs.recognitionEngine;
    if (changed) {
      _preferSystem = false;
      _voskUnavailableForGame = false;
    }
    if (changed || next.mode != _prefs.mode) {
      _manuallyStopped = false;
      _clearClarificationState();
      _endListen(cancelNative: true);
      _setState(VoiceSessionState.idle);
    }
    _prefs = next;
    if (!next.isVoiceEnabled) {
      stopSession();
    } else if (autoStart && next.isHandsFree && next.autoListenOnMyTurn && callbacks.isMyTurn()) {
      startListeningTurn();
    }
    _notify();
  }

  // Invalidates awaited permission checks, queued retries and native callbacks.
  void _endListen({bool cancelNative = false}) {
    _listenEpoch++;
    _checkingPermission = false;
    _permissionResume?.complete();
    _permissionResume = null;
    _listenDeadline?.cancel();
    _retryTimer?.cancel();
    _starting = false;
    _partialText = '';
    final wasListening = _acceptSpeech;
    _acceptSpeech = false;
    if (cancelNative && wasListening) unawaited(speech.cancelListening());
  }

  void _armListenDeadline(Duration duration, String reason) {
    final epoch = _listenEpoch;
    _listenDeadline?.cancel();
    _listenDeadline = Timer(duration, () {
      if (!_disposed && epoch == _listenEpoch && _acceptSpeech) _listenFailed(reason);
    });
  }

  Future<void> startListeningTurn({bool userInitiated = false}) async {
    if (_disposed || _paused || !_sessionConsentActive || !_prefs.isVoiceEnabled || micActive) return;
    if (userInitiated) {
      _manuallyStopped = false;
      _retryCount = 0;
      _quietRetryCount = 0;
    } else if (_manuallyStopped || _isSpeaking) {
      return;
    }
    if (callbacks.currentGame().isGameOver) {
      _setState(VoiceSessionState.stopped, message: 'Game finished.');
      return;
    }
    if (!callbacks.isMyTurn()) {
      _setState(VoiceSessionState.waitingForOpponent, message: 'Waiting for opponent.');
      return;
    }

    final epoch = ++_listenEpoch;
    _micTapAt = DateTime.now();
    if (_moveSubmittedAt != null) {
      _lastRearmLatencyMs = _micTapAt!.difference(_moveSubmittedAt!).inMilliseconds;
    }
    _starting = true;
    _retryTimer?.cancel();
    _lastError = null;
    _partialText = '';
    _setState(VoiceSessionState.starting, message: 'Starting microphone…');
    try {
      if (_isSpeaking) {
        _ttsWatchdog?.cancel();
        _ttsEpoch++;
        _isSpeaking = false;
        _armUtilityConfirmationWindow();
        await speech.stopSpeaking();
        if (epoch != _listenEpoch) return;
      }
      _checkingPermission = true;
      final granted = await permissions.ensureMicrophonePermission();
      // Android may resume the activity either before or after delivering
      // the permission result. Keep one request and wait for both events.
      while (epoch == _listenEpoch && _paused && _permissionResume != null) {
        await _permissionResume!.future;
      }
      if (epoch != _listenEpoch) return;
      _checkingPermission = false;
      if (!granted) {
        _listenFailed('permission_denied');
        return;
      }
      final status = await permissions.checkStatus();
      if (epoch != _listenEpoch) return;
      _onDeviceAvailable = status.onDeviceAvailable;
      _headsetConnected = status.headsetConnected;
      _systemAvailable = status.speechServiceAvailable;
      if (!_systemAvailable && !_onDeviceAvailable &&
          !(_prefs.usesVosk && !_voskUnavailableForGame && !_preferSystem)) {
        _listenFailed('speech_unavailable');
        return;
      }
      if (!callbacks.isMyTurn() || callbacks.currentGame().isGameOver) {
        _endListen();
        _setState(VoiceSessionState.waitingForOpponent);
        return;
      }

      _usingVosk = _prefs.usesVosk && !_voskUnavailableForGame && !_preferSystem;
      _usingOffline = _usingVosk ||
          (_onDeviceAvailable &&
              (!_systemAvailable || (_prefs.preferOnDeviceRecognition && !_preferSystem)));
      _listenSnapshot = callbacks.currentSnapshot();
      _acceptSpeech = true;
      _starting = false;
      // A successful platform call queues the request. Only a recognizer
      // callback means that Android is ready to capture speech.
      _armListenDeadline(
        _usingVosk ? const Duration(seconds: 15) : const Duration(seconds: 5),
        'ready_timeout',
      );
      final legalHints = VoiceMoveResolver.buildBiasingStrings(callbacks.currentGame().position);
      // Phase 4: NEVER shrink biasing vocabulary during clarification or confirmation!
      // Users must stay free to abandon a pending prompt and speak any legal chess move.
      final priorityHints = <String>{
        if (_awaitingPromotion) ...const ['queen', 'rook', 'bishop', 'knight'],
        if (hasPendingConfirmation || _pendingClarificationMoves.isNotEmpty)
          ...const ['confirm', 'cancel', 'yes', 'no', 'option one', 'option two', 'kingside', 'queenside'],
      };
      final biasingStrings = <String>{
        ...priorityHints,
        ...legalHints,
      }.take(100).toList(growable: false);
      final grammar = _usingVosk
          ? VoiceMoveResolver.buildVoskGrammar(callbacks.currentGame().position)
          : const <String>[];
      final ok = await speech.startListening(
        locale: _prefs.language,
        preferOffline: _usingOffline,
        biasingStrings: biasingStrings,
        engine: _usingVosk ? 'vosk' : 'android',
        grammar: grammar,
      );
      if (epoch == _listenEpoch && !ok) _listenFailed('start_failed');
    } catch (_) {
      if (epoch == _listenEpoch) _listenFailed('start_failed');
    }
  }

  void _listenFailed(String reason) {
    final started = _acceptSpeech;
    final engineLabel = _usingVosk ? 'vosk' : 'android';
    _endListen(cancelNative: true);
    if (_disposed || _paused || _isSpeaking || _manuallyStopped) return;
    if (reason == 'incomplete_command') {
      _clearFragment();
      _rearmAfterIncomplete('Incomplete move. Please repeat.');
      return;
    }
    attemptLog.record(
      engine: engineLabel,
      alternatives: const [],
      result: 'error: $reason',
    );
    final message = switch (reason) {
      'model_not_ready' => 'Vosk model is not ready. Prepare the offline model in Voice Settings, then tap mic.',
      'permission_denied' => 'Microphone permission denied. Allow it in app settings.',
      'mic_muted' => 'Microphone muted. Turn on Android mic access.',
      'speech_unavailable' => 'Enable an Android speech recognition service.',
      'language_not_supported' || 'language_unavailable' =>
        'Speech unavailable for ${_prefs.language}. Change language or install its voice pack.',
      'audio_error' => 'Mic unavailable. Check mic access and close other recording apps.',
      _ => null,
    };
    // A device may have an offline service but lack a model for this
    // language. Try the system recognizer once, then keep it for this game.
    final fallback = switch (reason) {
      'language_not_supported' || 'language_unavailable' || 'start_failed' ||
      'ready_timeout' || 'result_timeout' || 'client_error' ||
      'server_disconnected' || 'service_error' => true,
      'speech_timeout' || 'no_match' => _quietRetryCount >= 1,
      _ => false,
    };
    if (started && _usingVosk && _systemAvailable &&
        (reason == 'vosk_unavailable' || reason == 'model_download_failed' || reason == 'ready_timeout' || reason == 'start_failed')) {
      _voskUnavailableForGame = true;
      _usingVosk = false;
      _setState(VoiceSessionState.recovering, message: 'Offline model unavailable — using Android speech…');
      _retryTimer = Timer(const Duration(milliseconds: 300), startListeningTurn);
    } else if (started && _usingOffline && _systemAvailable && fallback && callbacks.isMyTurn()) {
      _preferSystem = true;
      _setState(VoiceSessionState.recovering, message: 'Trying Android speech service (may use network)…');
      _retryTimer = Timer(const Duration(milliseconds: 400), startListeningTurn);
    } else if (message != null) {
      _lastError = message;
      _setState(VoiceSessionState.stopped, message: message);
    } else {
      _scheduleRetryIfHandsFree(reason);
    }
  }

  Future<void> stopSession() async {
    _manuallyStopped = true;
    _reopenMicOnce = false;
    _endListen(cancelNative: true);
    _ttsWatchdog?.cancel();
    _ttsEpoch++;
    _clearClarificationState();
    _isSpeaking = false;
    _setState(VoiceSessionState.stopped, message: 'Voice stopped.');
    await speech.stopSpeaking();
  }

  Future<void> pauseForBackground() async {
    if (_paused || _disposed) return;
    _paused = true;
    _clearClarificationState();
    _reopenMicOnce = false;
    if (_checkingPermission) {
      // There is no active recorder yet. Do not open another permission dialog.
      _permissionResume = Completer<void>();
    } else {
      _endListen(cancelNative: true);
    }
    _ttsWatchdog?.cancel();
    _ttsEpoch++;
    _isSpeaking = false;
    _setState(VoiceSessionState.idle, message: 'Voice paused.');
    await speech.stopSpeaking();
  }

  void resumeFromBackground() {
    if (!_paused || _disposed) return;
    _paused = false;
    if (_permissionResume != null) {
      _permissionResume!.complete();
      _permissionResume = null;
      _setState(VoiceSessionState.starting, message: 'Starting microphone…');
      return;
    }
    if (!_prefs.isVoiceEnabled || _manuallyStopped) return;
    if (_prefs.isHandsFree && _prefs.autoListenOnMyTurn && callbacks.isMyTurn()) {
      startListeningTurn();
    } else {
      _setState(VoiceSessionState.idle, message: 'Tap mic to speak.');
    }
  }

  void onTurnChanged() {
    if (_disposed || !_sessionConsentActive || !_prefs.isVoiceEnabled) return;
    _reopenMicOnce = false;
    _endListen(cancelNative: true);
    _clearClarificationState();
    _retryCount = 0;
    _quietRetryCount = 0;
    // Allow re-speaking a move cleanly on every turn change, Undo, or Restart.
    // In-flight duplicates before `onTurnChanged()` remain blocked by `_lastSubmittedMoveKey`.
    _lastSubmittedMoveKey = null;
    if (_prefs.usesVosk && !_voskUnavailableForGame && !_preferSystem) {
      unawaited(
        speech.updateGrammar(VoiceMoveResolver.buildVoskGrammar(callbacks.currentGame().position)),
      );
    }
    if (_paused || _manuallyStopped) return;

    if (callbacks.currentGame().isGameOver) {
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
      _setState(VoiceSessionState.waitingForOpponent, message: 'Waiting for opponent...');
    }
  }

  Future<void> announceMoveRecord(MoveRecord record, {bool isMyMove = false, bool isCheck = false, bool isCheckmate = false}) async {
    if (_disposed || !_sessionConsentActive || !_prefs.isVoiceEnabled) return;
    if (isMyMove && !_prefs.announceMyMoves) return;
    if (!isMyMove && !_prefs.announceOpponentMoves) return;

    await _speakInternal(_formatRecordedMove(
      record,
      isCheck: isCheck,
      isCheckmate: isCheckmate,
    ));
  }

  String _formatRecordedMove(
    MoveRecord record, {
    required bool isCheck,
    required bool isCheckmate,
  }) {
    return VoiceAnnouncementService.formatMove(
      style: _prefs.announcementStyle,
      movedBy: record.movedBy,
      movedRole: record.movedRole,
      from: record.from,
      to: record.to,
      capturedRole: record.capturedRole,
      isEnPassant: record.isEnPassant,
      isCastle: record.isCastle,
      isCastleQueenside: record.isCastle && record.to.file == File.c,
      promotion: record.promotionRole,
      isCheck: isCheck,
      isCheckmate: isCheckmate,
      announceCaptures: _prefs.announceCaptures,
      announceChecks: _prefs.announceChecks,
    );
  }

  Future<void> announceGameOutcome(String label, {String? winnerName}) async {
    if (_disposed) return;
    _manuallyStopped = true;
    _reopenMicOnce = false;
    _endListen(cancelNative: true);
    _clearClarificationState();
    _retryTimer?.cancel();
    if (!_sessionConsentActive || !_prefs.isVoiceEnabled) {
      _setState(VoiceSessionState.stopped);
      return;
    }
    final phrase = VoiceAnnouncementService.formatGameOutcome(
      style: _prefs.announcementStyle,
      outcomeLabel: label,
      winnerName: winnerName,
    );
    await _speakInternal(phrase);
  }

  Future<void> announceLowTime(int remainingMs) async {
    if (_disposed || !_sessionConsentActive || !_prefs.isVoiceEnabled || !_prefs.announceTime) return;
    final phrase = VoiceAnnouncementService.formatLowTimeWarning(
      remainingMs,
      style: _prefs.announcementStyle,
    );
    await _speakInternal(phrase);
  }

  void _speechBegan() {
    if (_state != VoiceSessionState.starting && _state != VoiceSessionState.listening) return;
    _armListenDeadline(const Duration(seconds: 15), 'result_timeout');
    _setState(VoiceSessionState.recognizing, message: 'Hearing speech…');
  }

  void _handlePlatformEvent(VoicePlatformEvent evt) {
    if (_disposed || _paused || !_prefs.isVoiceEnabled) return;
    if (evt.type == 'model_status') {
      // A model status update never starts recording without a new mic action.
      _notify();
      return;
    }
    if (!evt.type.startsWith('tts_') && (!_acceptSpeech || _isSpeaking)) return;
    switch (evt.type) {
      case 'status':
        if (evt.status == 'listening' && _state == VoiceSessionState.starting) {
          if (_micTapAt != null) {
            _lastActivationLatencyMs = DateTime.now().difference(_micTapAt!).inMilliseconds;
          }
          _armListenDeadline(const Duration(seconds: 12), 'speech_timeout');
          _setState(VoiceSessionState.listening, message: 'Speak now');
        } else if (evt.status == 'downloading') {
          _armListenDeadline(const Duration(seconds: 90), 'model_download_failed');
          _setState(
            VoiceSessionState.starting,
            message: evt.errorMessage ?? 'Downloading offline chess model…',
          );
        } else if (evt.status == 'recognizing') {
          _speechBegan();
        } else if (evt.status == 'processing' && _state != VoiceSessionState.resolving) {
          _armListenDeadline(const Duration(seconds: 5), 'result_timeout');
          _setState(VoiceSessionState.resolving, message: 'Processing…');
        }
      case 'partial':
        // Show live text, but only final results may execute moves.
        if (evt.text?.trim().isNotEmpty == true) {
          _partialText = evt.text!;
          _speechBegan();
          _notify();
        }
      case 'final':
        _endListen();
        final text = (evt.text ?? '').trim();
        if (text.isEmpty && evt.alternatives.isEmpty) {
          _scheduleRetryIfHandsFree('no_match');
          return;
        }
        _handleFinalTranscript(
          text,
          alternatives: evt.alternatives,
          confidence: evt.confidence,
          alternativeConfidences: evt.alternativeConfidences,
          joinedFragment: evt.joinedFragment,
        );
      case 'tts_start':
        _endListen(cancelNative: true);
        _isSpeaking = true;
        _armTtsWatchdog();
        _setState(VoiceSessionState.speaking);
      case 'tts_done':
      case 'tts_error':
        if (!_isSpeaking) return;
        _ttsWatchdog?.cancel();
        _ttsEpoch++;
        _isSpeaking = false;
        _armUtilityConfirmationWindow();
        final reopenOnce = _reopenMicOnce;
        _reopenMicOnce = false;
        final nextIdleState = hasPendingConfirmation
            ? VoiceSessionState.awaitingConfirmation
            : (_pendingClarificationMoves.isNotEmpty
                ? VoiceSessionState.awaitingClarification
                : (callbacks.isMyTurn() ? VoiceSessionState.idle : VoiceSessionState.waitingForOpponent));
        final shouldReopen =
            (_prefs.isHandsFree && _prefs.autoListenOnMyTurn) || reopenOnce;
        if (!callbacks.currentGame().isGameOver &&
            callbacks.isMyTurn() &&
            shouldReopen &&
            !_manuallyStopped &&
            _state != VoiceSessionState.stopped) {
          _setState(nextIdleState);
          _retryTimer?.cancel();
          _retryTimer = Timer(const Duration(milliseconds: 350), () {
            if (!_disposed && !_paused && !_manuallyStopped && !_isSpeaking && callbacks.isMyTurn()) {
              startListeningTurn();
            }
          });
        } else if (_state == VoiceSessionState.speaking) {
          _setState(nextIdleState);
        }
      case 'error':
        _listenFailed(evt.errorMessage ?? 'speech_error');
    }
  }

  /// Exposed cleanly for unit tests & UI manual transcript testing.
  Future<void> processTranscript(
    String transcript, {
    List<String> alternatives = const [],
    double confidence = 0.9,
    List<double?> alternativeConfidences = const [],
    VoiceTurnSnapshot? snapshotOverride,
  }) async {
    if (_isSpeaking || _paused || _disposed) return; // Echo guard!
    _endListen(cancelNative: true);
    if (snapshotOverride != null) {
      _listenSnapshot = snapshotOverride;
    } else {
      _listenSnapshot ??= callbacks.currentSnapshot();
    }
    await _handleFinalTranscript(
      transcript,
      alternatives: alternatives,
      confidence: confidence,
      alternativeConfidences: alternativeConfidences,
    );
  }

  Future<void> _handleFinalTranscript(
    String text, {
    List<String> alternatives = const [],
    required double confidence,
    List<double?> alternativeConfidences = const [],
    bool joinedFragment = false,
  }) async {
    final activeEngineLabel = _usingVosk ? 'vosk' : 'android';
    final rawAlts = <String>[
      if (text.trim().isNotEmpty) text.trim(),
      for (final a in alternatives)
        if (a.trim().isNotEmpty && a.trim().toLowerCase() != text.trim().toLowerCase()) a.trim(),
    ];
    // Keep raw transcripts in the diagnostic log while only stripping the
    // recognizer's explicit unknown marker from a candidate we can safely ask about.
    final allCandidates = <String>[];
    final candidateConfidence = <String, double?>{};
    final tainted = <String>{};
    void addCandidate(String raw, double? score) {
      final cleaned = raw.replaceAll(_unknownToken, ' ').trim().replaceAll(RegExp(r'\s+'), ' ');
      if (cleaned.isEmpty) return;
      final key = cleaned.toLowerCase();
      if (!candidateConfidence.containsKey(key)) {
        allCandidates.add(cleaned);
        candidateConfidence[key] = score != null && score > 0 && score <= 1 ? score : null;
      }
      if (_unknownToken.hasMatch(raw)) tainted.add(key);
    }
    addCandidate(text, confidence);
    for (int i = 0; i < alternatives.length; i++) {
      addCandidate(alternatives[i], i < alternativeConfidences.length ? alternativeConfidences[i] : null);
    }
    final hasUnknownMarker = rawAlts.any(_unknownToken.hasMatch);
    if (allCandidates.isEmpty) {
      if (hasUnknownMarker) {
        _lastRecognizedText = '[unk]';
        attemptLog.record(engine: activeEngineLabel, alternatives: rawAlts, result: 'unk_rejected');
        _rearmAfterIncomplete('Unrecognized speech — microphone retrying.');
        return;
      }
      attemptLog.record(engine: activeEngineLabel, alternatives: rawAlts, result: 'no_match');
      _scheduleRetryIfHandsFree('no_match');
      return;
    }
    // A piece/file fragment is scoped to exactly this position and four seconds.
    // Only join it with a coordinate/rank fragment, never a new command or a utility.
    final snap = callbacks.currentSnapshot();
    final prefix = _fragmentPrefix;
    if (!joinedFragment && !hasUnknownMarker && prefix != null &&
        _fragmentSnapshot?.matches(snap) == true && _fragmentAt != null &&
        DateTime.now().difference(_fragmentAt!) < fragmentTimeout) {
      if (allCandidates.every(_isFragmentTail)) {
        final tails = allCandidates.toList();
        final tailScores = Map<String, double?>.from(candidateConfidence);
        allCandidates.clear();
        candidateConfidence.clear();
        for (final tail in tails) {
          addCandidate('$prefix $tail', tailScores[tail.toLowerCase()]);
        }
      } else if (allCandidates.length == 1 && _isFragmentPrefix('$prefix ${allCandidates.first}')) {
        _rememberFragment('$prefix ${allCandidates.first}', snap, startedAt: _fragmentAt);
        _rearmAfterIncomplete('Listening for the rest of the move…');
        return;
      }
    }
    _clearFragment();
    if (!hasUnknownMarker && !joinedFragment && allCandidates.length == 1 &&
        _pendingClarificationMoves.isEmpty && !_awaitingPromotion && !hasPendingConfirmation &&
        _isFragmentPrefix(allCandidates.first) && callbacks.isMyTurn() &&
        (_listenSnapshot == null || _listenSnapshot!.matches(snap))) {
      _lastRecognizedText = allCandidates.first;
      _rememberFragment(allCandidates.first, snap);
      _rearmAfterIncomplete('Listening for the rest of the move…');
      return;
    }
    final primary = allCandidates.first;
    bool uncertain(String candidate) => hasUnknownMarker || tainted.contains(candidate.toLowerCase()) ||
        candidateConfidence[candidate.toLowerCase()] == null;
    double scoreOf(String candidate) => candidateConfidence[candidate.toLowerCase()] ?? 0;
    // Duplicate callback suppression within 1.5s on the exact same ply.
    final now = DateTime.now();
    final curSnap = callbacks.currentSnapshot();
    final sig = '${curSnap.gameId}:${curSnap.ply}:${primary.toLowerCase()}';
    if (_lastFinalSignature == sig &&
        _lastFinalAt != null &&
        now.difference(_lastFinalAt!) < const Duration(milliseconds: 1500)) {
      attemptLog.record(
        engine: activeEngineLabel,
        alternatives: rawAlts,
        result: 'duplicate_ignored',
      );
      if (_state == VoiceSessionState.listening || _state == VoiceSessionState.recognizing ||
          _state == VoiceSessionState.starting || _state == VoiceSessionState.resolving) {
        _scheduleRetryIfHandsFree('no_match');
      }
      return;
    }
    _lastFinalSignature = sig;
    _lastFinalAt = now;

    // Stale board position check!
    if (_listenSnapshot != null && !_listenSnapshot!.matches(curSnap)) {
      _clearClarificationState();
      _lastError = 'Board changed while listening. Ignored stale command.';
      attemptLog.record(
        engine: activeEngineLabel,
        alternatives: rawAlts,
        result: 'stale_ignored',
      );
      _setState(VoiceSessionState.idle, message: _lastError);
      await _speakInternal('Board changed. Please repeat your move.');
      return;
    }

    _retryCount = 0;
    _quietRetryCount = 0;
    _finalHeardAt = DateTime.now();
    _lastRecognizedText = primary;
    _partialText = '';
    _setState(VoiceSessionState.resolving, message: 'Resolving "$primary"...');

    // Check Android n-best hypotheses strictly against the parser + legal move list (zero engine eval!).
    // Compare ALL speech alternatives before moving:
    //  tier 3 = clear piece word / explicit coordinates / capture / castling
    //  tier 2 = uncertain fuzzy alias (always confirms)
    //  tier 1 = bare square (implicit pawn, only known fillers)
    //  tier 0 = unknown word + clear square (never auto-plays; asks using legal moves to that square)
    final moveMatches = <({
      String candidate,
      VoiceMoveResolution res,
      int tier,
      bool forceConfirm,
      bool hasUnknownWord,
      bool allowPromoSplit,
      bool wasClarified,
      double confidence,
    })>[];

    final hadPendingClarification = _pendingClarificationMoves.isNotEmpty || _awaitingPromotion;

    // A fresh complete move escapes an old clarification, but all its legal
    // n-best alternatives must still be compared before executing anything.
    for (int i = 0; i < allCandidates.length; i++) {
      final candidate = allCandidates[i];
      var fresh = parser.parse(candidate, awaitingClarification: false, awaitingPromotion: false);
      // Unknown audio before a bare target means a piece name may have been
      // missed. Resolve without the implicit pawn assumption so the possible
      // knight/pawn/etc. moves can be clarified, not guessed.
      if (hasUnknownMarker && fresh is ParsedMoveCommand &&
          fresh.interpretations.every((it) => !it.hasExplicitPieceWord && it.sourceSquare == null)) {
        final unknown = parser.parse('unknown $candidate');
        if (unknown is ParsedMoveCommand) fresh = unknown;
      }
      final freshComplete = fresh is ParsedMoveCommand &&
          !RegExp(r'\bfrom\b').hasMatch(candidate.toLowerCase()) &&
          fresh.interpretations.any((it) => it.isCastleKingside || it.isCastleQueenside ||
              it.isCastleAny || it.isEnPassantOnly || (it.hasExplicitPieceWord && it.targetSquare != null));
      ParsedVoiceInput parsed = hadPendingClarification && !freshComplete
          ? parser.parse(candidate, awaitingClarification: true, awaitingPromotion: _awaitingPromotion)
          : fresh;

      if (parsed is ParsedUtilityCommand) {
        if (i != 0 || hasUnknownMarker) continue; // Never execute a damaged or secondary utility.
        _lastRecognizedText = candidate;
        _lastInterpretedMove = 'Command: ${parsed.command.name}';
        _lastOutcomeStatus = parsed.command.requiresConfirmation
            ? VoiceOutcomeStatus.confirmation
            : VoiceOutcomeStatus.executed;
        _lastOutcomeReason = 'Command: ${parsed.command.name}';
        attemptLog.record(
          engine: activeEngineLabel,
          alternatives: rawAlts,
          chosenMove: parsed.command.name,
          result: parsed.command.requiresConfirmation ? 'confirm_utility' : 'utility',
        );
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
                : null)
            : resolver.resolveClarification(
                pending: _pendingClarificationMoves,
                clarification: parsed,
              );
        if (res != null && res.status != VoiceMoveResolutionStatus.notFound) {
          moveMatches.add((
            candidate: candidate,
            res: res,
            tier: 3,
            forceConfirm: _pendingClarificationNeedsConfirmation || uncertain(candidate),
            hasUnknownWord: hasUnknownMarker,
            allowPromoSplit: false,
            wasClarified: true,
            confidence: scoreOf(candidate),
          ));
          continue;
        }
        // Re-parse cleanly as a normal move so nothing stays trapped in clarification.
        parsed = parser.parse(
          candidate,
          awaitingClarification: false,
          awaitingPromotion: false,
        );
        if (parsed is ParsedUtilityCommand) {
          if (i != 0 || hasUnknownMarker) continue;
          _lastRecognizedText = candidate;
          _lastInterpretedMove = 'Command: ${parsed.command.name}';
          await _handleUtility(parsed.command);
          return;
        }
      }

      if (parsed is ParsedMoveCommand) {
        if (!callbacks.isMyTurn()) {
          _lastInterpretedMove = _describeInterpretation(parsed);
          _lastOutcomeStatus = VoiceOutcomeStatus.waiting;
          _lastOutcomeReason = 'Not your turn';
          attemptLog.record(
            engine: activeEngineLabel,
            alternatives: rawAlts,
            result: 'not_my_turn',
          );
          _setState(VoiceSessionState.waitingForOpponent, message: 'It is not your turn.');
          await _speakInternal('It is not your turn.');
          return;
        }
        final res = resolver.resolve(pos: callbacks.currentGame().position, command: parsed);
        final hasUnknown = parsed.interpretations.any((it) => it.hasUnknownWord);
        final usedUncertain = parsed.interpretations.any((it) => it.usedUncertainAlias);
        final hasExplicit = parsed.interpretations.any((it) => it.hasExplicitPieceWord);
        final int tier;
        if (hasUnknown) {
          tier = 0;
        } else if (usedUncertain) {
          tier = 2;
        } else if (hasExplicit) {
          tier = 3;
        } else {
          tier = 1;
        }
        if (i == 0 && tier == 3 && res.status == VoiceMoveResolutionStatus.notFound) {
          _clearClarificationState();
          _lastRecognizedText = candidate;
          _lastInterpretedMove = _describeInterpretation(parsed);
          _lastOutcomeStatus = VoiceOutcomeStatus.rejected;
          _lastOutcomeReason = res.message;
          _lastError = res.message;
          attemptLog.record(
            engine: activeEngineLabel,
            alternatives: rawAlts,
            result: 'explicit_piece_illegal',
          );
          _setState(VoiceSessionState.idle, message: res.message);
          await _speakInternal(res.message, reopenMicOnce: true);
          return;
        }
        if (res.status != VoiceMoveResolutionStatus.notFound) {
          moveMatches.add((
            candidate: candidate,
            res: res,
            tier: tier,
            forceConfirm: hasUnknown || usedUncertain || uncertain(candidate),
            hasUnknownWord: hasUnknown,
            allowPromoSplit: parsed.interpretations.any((it) => it.promotion == null),
            wasClarified: false,
            confidence: scoreOf(candidate),
          ));
        }
      }
    }

    if (moveMatches.isEmpty) {
      _lastRecognizedText = primary;
      final parsedPrimary = parser.parse(primary);
      _lastInterpretedMove = parsedPrimary is ParsedMoveCommand
          ? _describeInterpretation(parsedPrimary)
          : 'Unrecognized';
      _lastOutcomeStatus = VoiceOutcomeStatus.rejected;
      _lastOutcomeReason = 'No legal move matched "$primary"';
      _lastError = 'Could not match a legal move from "$primary".';
      attemptLog.record(
        engine: activeEngineLabel,
        alternatives: rawAlts,
        result: 'unrecognized',
      );
      _setState(VoiceSessionState.idle, message: _lastError);
      await _speakInternal('Move not understood. Please repeat.');
      return;
    }

    final maxTier = moveMatches.map((m) => m.tier).reduce((a, b) => a > b ? a : b);
    // All different legal hypotheses are evidence of ambiguity. Do not let a
    // more specific alternate silently override a different legal move.
    final selected = moveMatches;

    final merged = <ResolvedVoiceMove>[];
    final seenIds = <String>{};
    for (final m in selected) {
      for (final mv in m.res.candidates) {
        if (seenIds.add(mv.identityKey)) merged.add(mv);
      }
    }
    final combinedRes = resolver.finalizeCandidates(
      merged,
      allowMissingPromotionSplit: selected.any((m) => m.allowPromoSplit),
    );
    final forceConfirm = hasUnknownMarker || selected.first.forceConfirm || selected.any((m) => m.hasUnknownWord);
    final unknownPromptOnly = selected.any((m) => m.hasUnknownWord) && maxTier < 3;
    _clearClarificationState();
    _lastRecognizedText = selected.first.candidate;
    await _applyResolution(
      combinedRes,
      confidence: selected.first.confidence,
      wasClarified: selected.any((m) => m.wasClarified),
      forceConfirm: forceConfirm,
      shortQuestionPrompt: unknownPromptOnly,
      logEngine: activeEngineLabel,
      logAlternatives: rawAlts,
    );
  }

  Future<void> _applyResolution(
    VoiceMoveResolution res, {
    required double confidence,
    required bool wasClarified,
    bool forceConfirm = false,
    bool shortQuestionPrompt = false,
    String? logEngine,
    List<String> logAlternatives = const [],
  }) async {
    final engineLabel = logEngine ?? (_usingVosk ? 'vosk' : 'android');
    switch (res.status) {
      case VoiceMoveResolutionStatus.notFound:
        _clearClarificationState();
        _lastOutcomeStatus = VoiceOutcomeStatus.rejected;
        _lastOutcomeReason = res.message;
        _lastError = res.message;
        attemptLog.record(
          engine: engineLabel,
          alternatives: logAlternatives,
          result: 'illegal_or_not_found',
        );
        _setState(VoiceSessionState.idle, message: res.message);
        await _speakInternal('Illegal move or not understood. Please repeat.');
      case VoiceMoveResolutionStatus.needsPromotionChoice:
        _pendingClarificationMoves = res.candidates;
        _pendingClarificationNeedsConfirmation = forceConfirm;
        _awaitingPromotion = true;
        _lastInterpretedMove = res.candidates.isNotEmpty
            ? 'Promotion → ${res.candidates.first.to.name.toUpperCase()}'
            : 'Promotion';
        _lastOutcomeStatus = VoiceOutcomeStatus.clarification;
        _lastOutcomeReason = 'Choose promotion piece';
        _armClarificationTimer();
        attemptLog.record(
          engine: engineLabel,
          alternatives: logAlternatives,
          chosenMove: res.candidates.isNotEmpty
              ? '${res.candidates.first.from.name}${res.candidates.first.to.name}'
              : null,
          result: 'promotion_prompt',
        );
        _setState(VoiceSessionState.awaitingClarification, message: res.message);
        await _speakInternal(res.message, reopenMicOnce: true);
      case VoiceMoveResolutionStatus.ambiguous:
        _pendingClarificationMoves = res.candidates;
        _pendingClarificationNeedsConfirmation = forceConfirm;
        _awaitingPromotion = false;
        _lastInterpretedMove = res.candidates.isNotEmpty
            ? '${_capitalizedRoleName(res.candidates.first.movedRole)} (${res.candidates.length} options)'
            : 'Ambiguous move';
        _lastOutcomeStatus = VoiceOutcomeStatus.clarification;
        _lastOutcomeReason = res.message;
        _armClarificationTimer();
        attemptLog.record(
          engine: engineLabel,
          alternatives: logAlternatives,
          chosenMove: res.candidates.map((c) => c.san).join(' / '),
          result: 'clarify',
        );
        _setState(VoiceSessionState.awaitingClarification, message: res.message);
        await _speakInternal(res.message, reopenMicOnce: true);
      case VoiceMoveResolutionStatus.resolved:
        final mv = res.singleMove!;
        _lastInterpretedMove = '${mv.san} (${mv.uci})';
        _clearClarificationState();
        final needsConfirm = forceConfirm ||
            switch (_prefs.confirmPolicy) {
              VoiceConfirmPolicy.always => true,
              VoiceConfirmPolicy.uncertainOnly =>
                confidence < uncertainConfidenceThreshold || mv.fromMultiInterpretation || wasClarified,
              VoiceConfirmPolicy.instant => false,
            };
        if (needsConfirm) {
          _lastOutcomeStatus = VoiceOutcomeStatus.confirmation;
          _lastOutcomeReason = 'Confirm ${mv.san}';
          attemptLog.record(
            engine: engineLabel,
            alternatives: logAlternatives,
            chosenMove: '${mv.san} (${mv.uci})',
            result: 'confirm_prompt',
          );
          _pendingConfirmMove = mv;
          _clearUtilityConfirmation();
          _armClarificationTimer();
          if (shortQuestionPrompt) {
            final shortName = '${_capitalizedRoleName(mv.movedRole)} ${mv.to.name}?';
            _setState(VoiceSessionState.awaitingConfirmation, message: shortName);
            await _speakInternal(shortName, reopenMicOnce: true);
          } else {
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
            await _speakInternal('Confirm $phrase? Say confirm or cancel.', reopenMicOnce: true);
          }
        } else {
          _lastOutcomeStatus = VoiceOutcomeStatus.executed;
          _lastOutcomeReason = 'Executed ${mv.san}';
          attemptLog.record(
            engine: engineLabel,
            alternatives: logAlternatives,
            chosenMove: '${mv.san} (${mv.uci})',
            result: 'played',
          );
          await _submitResolvedMove(mv);
        }
    }
  }

  static String _describeInterpretation(ParsedMoveCommand cmd) {
    if (cmd.interpretations.isEmpty) return 'None';
    final it = cmd.interpretations.first;
    if (it.isCastleQueenside) return 'Castle queenside (O-O-O)';
    if (it.isCastleKingside) return 'Castle kingside (O-O)';
    if (it.isCastleAny) return 'Castle';
    if (it.isEnPassantOnly) return 'En passant';
    final role = it.role != null ? _capitalizedRoleName(it.role!) : 'Piece';
    final src = it.sourceSquare?.name.toUpperCase() ?? (it.sourceFile?.toUpperCase() ?? '');
    final dst = it.targetSquare?.name.toUpperCase() ?? '';
    final cap = it.requiresCapture ? 'x' : '→ ';
    if (src.isNotEmpty && dst.isNotEmpty) return '$role $src $cap$dst';
    if (dst.isNotEmpty) return '$role $cap$dst';
    return role;
  }

  static String _capitalizedRoleName(Role role) => switch (role) {
        Role.king => 'King',
        Role.queen => 'Queen',
        Role.rook => 'Rook',
        Role.bishop => 'Bishop',
        Role.knight => 'Knight',
        Role.pawn => 'Pawn',
      };

  Future<void> chooseClarificationCandidate(ResolvedVoiceMove move) async {
    final exists = _pendingClarificationMoves.any((m) => m.identityKey == move.identityKey);
    if (!exists) return;
    _reopenMicOnce = false;
    _clarificationTimer?.cancel();
    _endListen(cancelNative: true);
    _pendingClarificationMoves = const [];
    _awaitingPromotion = false;
    attemptLog.record(
      engine: 'tap',
      alternatives: const [],
      chosenMove: '${move.san} (${move.uci})',
      result: 'clarified_tap_played',
    );
    await _submitResolvedMove(move);
  }

  Future<void> confirmPending() async {
    _reopenMicOnce = false;
    _clarificationTimer?.cancel();
    _endListen(cancelNative: true);
    if (_pendingConfirmUtility != null) {
      final cmd = _pendingConfirmUtility!;
      final snapshot = _utilityConfirmationSnapshot;
      final deadline = _utilityConfirmationDeadline;
      _clearUtilityConfirmation();
      if (_disposed || _paused || !_sessionConsentActive ||
          callbacks.currentGame().isGameOver ||
          snapshot == null || !snapshot.matches(callbacks.currentSnapshot()) ||
          (deadline != null && !DateTime.now().isBefore(deadline)) ||
          (cmd == VoiceUtilityCommand.restart && !callbacks.canRestart())) {
        if (!_disposed) {
          _lastOutcomeStatus = VoiceOutcomeStatus.rejected;
          _lastOutcomeReason = 'Confirmation expired or game changed.';
          _setState(VoiceSessionState.idle, message: 'Confirmation expired or game changed. Speak the command again.');
        }
        return;
      }
      _setState(VoiceSessionState.idle);
      switch (cmd) {
        case VoiceUtilityCommand.resign:
          callbacks.onResign();
        case VoiceUtilityCommand.acceptDraw:
          callbacks.onAcceptDraw();
        case VoiceUtilityCommand.restart:
          _lastSubmittedMoveKey = null;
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
      return;
    }
    _lastOutcomeStatus = VoiceOutcomeStatus.rejected;
    _lastOutcomeReason = 'No pending confirmation.';
    _setState(VoiceSessionState.idle, message: 'No pending confirmation. Speak the command again.');
  }

  void cancelPending() {
    _reopenMicOnce = false;
    _endListen(cancelNative: true);
    _clearClarificationState();
    _setState(VoiceSessionState.idle, message: 'Selection cancelled.');
  }

  /// Compact UI "Cancel Selection" action: clears unresolved candidates without
  /// turning off the microphone, and rearms listening if Hands-Free is active.
  Future<void> cancelSelectionAndResume() async {
    _clearClarificationState();
    _lastError = null;
    if (_sessionConsentActive && _prefs.isHandsFree && _prefs.autoListenOnMyTurn && !_paused && !_manuallyStopped && callbacks.isMyTurn()) {
      await startListeningTurn(userInitiated: true);
    } else {
      _setState(VoiceSessionState.idle, message: 'Selection cancelled.');
    }
  }

  Future<void> _submitResolvedMove(ResolvedVoiceMove mv) async {
    final snap = callbacks.currentSnapshot();
    if (_listenSnapshot != null && !_listenSnapshot!.matches(snap)) {
      _lastError = 'Position changed before move could be submitted.';
      _setState(VoiceSessionState.idle, message: _lastError);
      return;
    }
    final moveKey = '${snap.gameId}:${snap.ply}:${snap.fen}';
    if (_lastSubmittedMoveKey == moveKey) {
      // Duplicate move submission guard scoped to exact gameId + ply + FEN.
      return;
    }
    _moveSubmittedAt = DateTime.now();
    if (_finalHeardAt != null) {
      _lastSpeechToMoveLatencyMs = _moveSubmittedAt!.difference(_finalHeardAt!).inMilliseconds;
    }
    _lastSubmittedMoveKey = moveKey;
    _setState(VoiceSessionState.submittingMove, message: 'Playing ${mv.san}...');
    callbacks.submitMove(mv.from, mv.to, mv.promotion);
    _listenSnapshot = null;
    _pendingUndoClarificationPrompt = null;
    if (!micActive && !_isSpeaking && !callbacks.currentGame().isGameOver) {
      _setState(
        callbacks.isMyTurn() ? VoiceSessionState.idle : VoiceSessionState.waitingForOpponent,
      );
    }
  }

  Future<void> _handleUtility(VoiceUtilityCommand cmd) async {
    final game = callbacks.currentGame();
    final style = _prefs.announcementStyle;
    if (cmd != VoiceUtilityCommand.confirm && cmd != VoiceUtilityCommand.cancel &&
        cmd != VoiceUtilityCommand.repeat) {
      _clearClarificationState();
    }
    switch (cmd) {
      case VoiceUtilityCommand.confirm:
        await confirmPending();
      case VoiceUtilityCommand.cancel:
        cancelPending();
        await _speakInternal('Cancelled.', reopenMicOnce: true);
      case VoiceUtilityCommand.stopListening:
        await stopSession();
      case VoiceUtilityCommand.repeat:
        await _speakInternal(_lastAnnouncement ?? _pendingUndoClarificationPrompt ?? 'Nothing to repeat.');
      case VoiceUtilityCommand.lastMove:
        final lm = game.lastMove;
        if (lm == null) {
          await _speakInternal('No moves played yet.');
        } else {
          await _speakInternal(_formatRecordedMove(
            lm,
            isCheck: game.isCheck,
            isCheckmate: game.termination == GameTermination.checkmate,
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
        final declined = callbacks.onDeclineDraw();
        _lastOutcomeStatus = declined ? VoiceOutcomeStatus.executed : VoiceOutcomeStatus.rejected;
        _lastOutcomeReason = declined ? 'Draw declined.' : 'No active incoming draw offer.';
        await _speakInternal(_lastOutcomeReason);
      case VoiceUtilityCommand.undo:
        if (!callbacks.canUndo()) {
          await _speakInternal('Undo is disabled in this mode.');
        } else {
          _lastSubmittedMoveKey = null;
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
        _clearClarificationState();
        _pendingConfirmUtility = cmd;
        _utilityConfirmationSnapshot = callbacks.currentSnapshot();
        final label = switch (cmd) {
          VoiceUtilityCommand.resign => 'resign this game',
          VoiceUtilityCommand.acceptDraw => 'accept the draw',
          _ => 'restart this game',
        };
        _setState(VoiceSessionState.awaitingConfirmation, message: 'Confirm $label?');
        await _speakInternal('Confirm $label? Say confirm or cancel.', reopenMicOnce: true);
    }
  }

  // Allow time for long board descriptions even at the slowest speech rate.
  // The native engine's completion event still advances the session immediately.
  static Duration _speechDeadline(String text, double rate) {
    final safeRate = rate.isFinite ? rate.clamp(0.5, 1.8) : 1.0;
    final words = text.trim().split(RegExp(r'\s+')).length;
    final estimatedMs = 6000 + (words * 750 / safeRate).ceil();
    return Duration(milliseconds: estimatedMs.clamp(12000, 180000).toInt());
  }

  void _armTtsWatchdog() {
    _ttsWatchdog?.cancel();
    final epoch = _ttsEpoch;
    _ttsWatchdog = Timer(_ttsDeadline, () async {
      if (_disposed || _paused || !_isSpeaking || epoch != _ttsEpoch) return;
      // A missing native completion must not open the mic over live speech.
      try {
        await speech.stopSpeaking().timeout(const Duration(seconds: 2));
      } catch (_) {
        if (_disposed || _paused || !_isSpeaking || epoch != _ttsEpoch) return;
        _isSpeaking = false;
        _reopenMicOnce = false;
        _manuallyStopped = true;
        _setState(VoiceSessionState.stopped, message: 'Voice timed out. Tap mic to retry.');
        return;
      }
      if (_disposed || _paused || !_isSpeaking || epoch != _ttsEpoch) return;
      _handlePlatformEvent(const VoicePlatformEvent(type: 'tts_error'));
    });
  }

  Future<void> _speakInternal(String text, {bool reopenMicOnce = false}) async {
    if (_disposed || _paused || !_sessionConsentActive) return;
    _endListen(cancelNative: true);
    _reopenMicOnce = reopenMicOnce;
    _lastAnnouncement = text;
    final epoch = ++_ttsEpoch;
    _ttsDeadline = _speechDeadline(text, _prefs.speakingSpeed);
    _isSpeaking = true;
    _armTtsWatchdog();
    _setState(VoiceSessionState.speaking, message: text);
    final ok = await speech.speak(
      text: text,
      locale: _prefs.language,
      voiceName: _prefs.voiceName,
      rate: _prefs.speakingSpeed,
      pitch: _prefs.pitch,
      volume: _prefs.volume,
    );
    if (!ok && _isSpeaking && epoch == _ttsEpoch) {
      _handlePlatformEvent(const VoicePlatformEvent(type: 'tts_error'));
    }
  }

  void _scheduleRetryIfHandsFree(String reason) {
    if (!_prefs.isHandsFree || !_prefs.autoListenOnMyTurn || !callbacks.isMyTurn()) {
      _lastError = switch (reason) {
        'no_match' || 'speech_timeout' => 'No speech heard. Tap mic and try again.',
        'ready_timeout' || 'start_failed' => 'Mic did not start. Check speech settings and retry.',
        'result_timeout' => 'No speech result. Tap mic and repeat.',
        _ => 'Voice error: $reason. Tap mic to retry.',
      };
      _setState(VoiceSessionState.idle, message: _lastError);
      return;
    }
    final isQuiet = reason == 'no_match' || reason == 'speech_timeout';
    if (isQuiet) {
      if (_quietRetryCount >= maxQuietTurnRetries) {
        _lastError = 'Mic paused after quiet wait. Tap mic to resume.';
        _setState(VoiceSessionState.idle, message: _lastError);
        return;
      }
      _quietRetryCount++;
      _setState(VoiceSessionState.recovering, message: 'No speech heard. Retrying…');
      _retryTimer?.cancel();
      _retryTimer = Timer(const Duration(milliseconds: 550), () {
        if (!_disposed && callbacks.isMyTurn() && !_isSpeaking) {
          startListeningTurn();
        }
      });
      return;
    }
    if (_retryCount >= maxAutoRetries) {
      _lastError = 'Paused after $maxAutoRetries retries ($reason). Tap mic to resume.';
      _setState(VoiceSessionState.idle, message: _lastError);
      return;
    }
    _retryCount++;
    final delayMs = 500 * _retryCount;
    _setState(VoiceSessionState.recovering, message: 'Reconnecting mic ($_retryCount/$maxAutoRetries)...');
    _retryTimer?.cancel();
    _retryTimer = Timer(Duration(milliseconds: delayMs), () {
      if (!_disposed && callbacks.isMyTurn() && !_isSpeaking) {
        startListeningTurn();
      }
    });
  }

  void _setState(VoiceSessionState next, {String? message}) {
    _state = next;
    _statusMessage = message;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _reopenMicOnce = false;
    _endListen();
    _clarificationTimer?.cancel();
    _clearFragment();
    _clearUtilityConfirmation();
    _ttsWatchdog?.cancel();
    _ttsEpoch++;
    _eventSub?.cancel();
    speech.release();
    super.dispose();
  }
}
