import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' as foundation;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../core/audio/sound_haptics_service.dart';
import '../../core/theme/app_theme.dart';
import '../../data/network/api_client.dart';
import '../../domain/analysis/game_review_service.dart';
import '../../domain/chess/chess_game_controller.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/models/game_history_entry.dart';
import '../../domain/models/country_catalog.dart';
import '../../domain/services/ai_fallback_offer.dart';
import '../../domain/services/premove_queue.dart';
import '../../domain/services/online_clock_snapshot.dart';
import '../../domain/relics/relic_system.dart';
import '../../domain/updates/app_update_service.dart';
import '../../domain/voice/voice_move_resolver.dart';
import '../../domain/voice/voice_preferences.dart';
import '../../domain/voice/voice_session_controller.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/chess_board_widget.dart';
import '../../shared/widgets/chess_waiting_skeleton.dart';
import '../../shared/widgets/matchmaking_waiting_screen.dart';
import '../../shared/widgets/online_match_geometry.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../shared/widgets/friend_challenge_mode.dart';
import '../../shared/widgets/move_timeline_navigator.dart';
import '../../shared/widgets/piece_asset_widget.dart';
import '../../shared/widgets/post_game_result_modal.dart';
import '../../shared/widgets/post_game_actions.dart';
import '../history/game_history_body.dart';
import '../../state/app_state.dart';
import '../profile/ai_profile_screen.dart';
import '../profile/human_profile_screen.dart';
import '../profile/profile_and_settings_screens.dart';
import '../review/review_screen.dart';
import '../voice/voice_bar_widget.dart';
import '../voice/voice_settings_screen.dart';

/// Public participant metadata returned by the authoritative server.
class MatchParticipant {
  final String? id;
  final String username;
  final String displayName;
  final String countryCode;
  final String countryFlag;
  final int? rating;
  final int avatarVersion;
  final String? avatarUrl;
  final bool isAi;
  final bool online;

  const MatchParticipant({
    this.id,
    required this.username,
    required this.displayName,
    this.countryCode = 'UN',
    this.countryFlag = '🏳️',
    this.rating,
    this.avatarVersion = 0,
    this.avatarUrl,
    this.isAi = false,
    this.online = true,
  });

  factory MatchParticipant.fromJson(Map raw) {
    final code = raw['countryCode']?.toString() ?? 'UN';
    final info = CountryInfo.byCode(code);
    final uname = raw['username']?.toString().trim();
    final dname = raw['displayName']?.toString().trim();
    final safeName = (dname != null && dname.isNotEmpty)
        ? dname
        : (uname != null && uname.isNotEmpty ? uname : 'Player');
    return MatchParticipant(
      id: raw['id']?.toString() ?? raw['userId']?.toString(),
      username: (uname != null && uname.isNotEmpty) ? uname : safeName,
      displayName: safeName,
      countryCode: info.code,
      countryFlag: raw['countryFlag']?.toString() ?? info.flag,
      rating: (raw['rating'] as num?)?.round(),
      avatarVersion: (raw['avatarVersion'] as num?)?.toInt() ?? 0,
      avatarUrl: raw['avatarUrl']?.toString(),
      isAi: raw['isAi'] == true,
      online: raw['online'] != false,
    );
  }
}

/// Pure PGN normalization on a background isolate, not the rendering isolate.
String normalizeOnlineResultPgn(({StoredMatchSummary match, Map<String, dynamic> metadata, Side side}) input) =>
    GameHistoryEntry(input.match, metadata: input.metadata, playerSide: input.side).exportPgn ?? '';

ChessGameController? rebuildOnlineResultTimeline(({String initialFen, String finalFen, List<String> moves}) input) {
  try {
    final rebuilt = ChessGameController(initialFen: input.initialFen, allowUndo: false, allowHints: false);
    for (final uci in input.moves) {
      if (!rebuilt.playUci(uci)) return null;
    }
    return rebuilt.fen == input.finalFen ? rebuilt : null;
  } catch (_) {
    return null;
  }
}

/// A harmless board-only prediction for immediate visual feedback. The
/// authoritative controller, clock, history, and rewards are never mutated
/// until the server acknowledges the exact position.
ChessGameController? onlineMovePreview(ChessGameController authoritative, String uci) {
  final preview = ChessGameController(initialFen: authoritative.fen, allowUndo: false, allowHints: false);
  return preview.playUci(uci) ? preview : null;
}

/// A REST snapshot may arrive after a newer Socket.IO move. Treat both
/// revision and authoritative ply as monotonic for nonterminal snapshots.
bool onlineSnapshotIsStale(Map data, int lastRevision, int lastPly) {
  if (data['status'] == 'completed' || data['status'] == 'aborted') return false;
  final revision = (data['revision'] as num?)?.toInt() ?? 0;
  final moves = data['moves'];
  final ply = (data['plyCount'] as num?)?.toInt() ??
      (data['ply'] as num?)?.toInt() ??
      (moves is List ? moves.length : null);
  return (revision > 0 && revision < lastRevision) ||
      (ply != null && ply < lastPly);
}

/// A validated active snapshot (including a move) proves readiness completed,
/// even if match:started arrived late or was lost. Never roll back to waiting.
bool? onlineReadinessFromSnapshot(Map snapshot, {
  required bool activeSeen, required int lastRevision, required int lastPly,
}) {
  if (onlineSnapshotIsStale(snapshot, lastRevision, lastPly)) return null;
  if (snapshot['status'] == 'active') return false;
  if (snapshot['status'] == 'waiting_for_players' && !activeSeen) return true;
  return null;
}

/// Reject delayed draw events before they can overwrite current state.
Map<String, dynamic>? onlineDrawSnapshot(
  Map data, {
  required String matchId,
  required int lastRevision,
  required int lastPly,
  required bool terminal,
  required bool offered,
}) {
  if (terminal || data['status'] == 'completed' ||
      data['status'] == 'aborted' || data['status'] == 'settling') {
    return null;
  }
  final match = data['match'];
  final nested = match is Map ? match : const {};
  final eventMatchId = data['matchId'] ?? nested['id'];
  if (eventMatchId != null && eventMatchId.toString() != matchId) return null;
  if (nested['status'] == 'completed' || nested['status'] == 'aborted' ||
      nested['status'] == 'settling') {
    return null;
  }
  final revision = (data['revision'] as num?)?.toInt() ??
      (nested['revision'] as num?)?.toInt() ?? 0;
  final snapshot = <String, dynamic>{
    'revision': revision,
    if (data['plyCount'] != null || nested['plyCount'] != null)
      'plyCount': data['plyCount'] ?? nested['plyCount'],
    'drawOfferedBy': data.containsKey('drawOfferedBy')
        ? data['drawOfferedBy']
        : nested.containsKey('drawOfferedBy')
            ? nested['drawOfferedBy']
            : offered ? data['by'] : null,
  };
  if (onlineSnapshotIsStale(snapshot, lastRevision, lastPly)) return null;
  return snapshot;
}

/// Real-time server-authoritative Online Chessboard powered by Socket.IO.
/// STRICT FAIR PLAY: Zero hints, zero undo, zero evaluation, zero coaching during active games.
///
/// Phase 2 P0 hardening:
/// - Tracks and removes EVERY Socket.IO listener in `dispose()` so duplicate events never leak.
/// - Guards handlers against mismatched `matchId`, duplicate plies, null payloads, and disposed state.
/// - Displays real opponent & current player names, avatars, country flags, ratings, clocks & status.
/// - Resignation uses confirmation + REST fallback so matches always terminate cleanly.
/// - Opens dismissible & reopenable `PostGameResultModal` on match termination.
class OnlineGameplayScreen extends ConsumerStatefulWidget {
  final String mode; // 'ranked' | 'casual'
  final TimeControlPreset timeControl;
  final String? existingMatchId;
  final String? assignedColor; // 'white' | 'black'
  final String? initialFen;
  final String? waitingRoomCode;
  final Map<String, dynamic>? initialParticipants;

  const OnlineGameplayScreen({
    super.key,
    required this.mode,
    required this.timeControl,
    this.existingMatchId,
    this.assignedColor,
    this.initialFen,
    this.waitingRoomCode,
    this.initialParticipants,
  });

  @override
  ConsumerState<OnlineGameplayScreen> createState() => _OnlineGameplayScreenState();
}

class _OnlineGameplayScreenState extends ConsumerState<OnlineGameplayScreen> with WidgetsBindingObserver {
  final _chatMessages = foundation.ValueNotifier<List<String>>([]);
  bool _chatOpen = false;
  io.Socket? _socket;
  ChessGameController _game = ChessGameController(allowUndo: false, allowHints: false);
  ChessGameController? _inspection;
  String? _inspectionMatchId;
  ChessGameController? get _currentInspection => _inspectionMatchId == _matchId ? _inspection : null;
  String? _matchId;
  Side _mySide = Side.white;
  String? _whiteUserId;
  String? _blackUserId;
  bool _identityConfirmed = false;
  int _lastRevision = 0;
  late TimeControlPreset _activeTc;
  String? _serverMatchMode;
  String _status = 'Connecting to game server…';
  bool _searching = false;
  bool _connected = false;
  bool _flipped = false;
  int _whiteMs = 0;
  int _blackMs = 0;
  int _lastProcessedPly = 0;
  Timer? _clockTimer;
  Timer? _roomPollTimer;
  Timer? _searchTimer;
  Timer? _resignFallbackTimer;
  final Stopwatch _clockElapsed = Stopwatch();
  DateTime? _matchStartedAt;
  bool _timeoutClaimSent = false;
  String? _drawClaimReason;
  bool _drawOfferedByMe = false;
  bool _drawRequestPending = false;
  Timer? _drawRequestTimer;
  bool _drawOfferedByOpponent = false;
  bool _resignInFlight = false;
  bool _resignDialogOpen = false;
  bool _waitingForPlayers = false;
  String? _readySentForMatchId;
  String? _readyAckedMatchId;
  Timer? _readinessRecoveryTimer;
  bool _readinessFetchPending = false;
  bool _activeSeen = false;
  bool _leavingRoute = false;
  int? _opponentDiscSeconds;
  Timer? _discTimer;
  String? _endedBanner;
  bool _settlingResult = false;
  bool _processingFinalResult = false;
  Timer? _resultRecoveryTimer;
  PostGameResultData? _lastResultData;
  StoredMatchSummary? _lastCompletedSummary;
  final _liveResult = foundation.ValueNotifier<PostGameResultData?>(null);
  bool _resultModalVisible = false;
  bool _resultModalPresented = false;
  MatchParticipant? _whiteParticipant;
  MatchParticipant? _blackParticipant;
  double? _ratingDeltaWhite;
  double? _ratingDeltaBlack;
  final _premoves = PremoveQueue();
  int? _pendingMovePly;
  ChessGameController? _pendingVisualGame;
  Timer? _moveConfirmTimer;
  bool _boardSyncing = true;

  bool get _canInteract => _connected && _socket?.connected == true &&
      !_boardSyncing && !_resignInFlight && !_settlingResult && _endedBanner == null &&
      _identityConfirmed && !_waitingForPlayers && _matchId != null &&
      !_game.isGameOver && _pendingMovePly == null;

  void _clearMovePlan() {
    _premoves.clear();
    _pendingMovePly = null;
    _pendingVisualGame = null;
    _moveConfirmTimer?.cancel();
  }

  void _sendReadyIfConnected(String id) {
    final socket = _socket;
    if (_leavingRoute || !_waitingForPlayers || !_identityConfirmed || socket?.connected != true ||
        _readySentForMatchId == id || _readyAckedMatchId == id || _matchId != id) { return; }
    _readySentForMatchId = id;
    socket!.emitWithAck('match:ready', {'matchId': id, 'revision': _lastRevision}, ack: (response) {
      if (!mounted || _leavingRoute || _matchId != id || !_waitingForPlayers) return;
      if (response is Map && response['ok'] == true) {
        _readyAckedMatchId = id;
        if (response['status'] == 'active') {
          // ACK confirms the server began, but a full snapshot must still
          // supply the exact board and clocks before enabling interaction.
          _socket?.emit('match:join', {'matchId': id});
          unawaited(_fetchMatchParticipantsIfNeeded(id));
        }
      } else {
        _readySentForMatchId = null;
      }
    });
  }

  void _stopReadinessRecovery() {
    _readinessRecoveryTimer?.cancel();
    _readinessRecoveryTimer = null;
  }

  void _watchReadiness(String id) {
    if (_readinessRecoveryTimer?.isActive == true || !_waitingForPlayers) return;
    _readinessRecoveryTimer = Timer.periodic(const Duration(seconds: 3), (timer) async {
      if (!mounted || _leavingRoute || _matchId != id || !_waitingForPlayers ||
          _endedBanner != null || _settlingResult) {
        _stopReadinessRecovery();
        return;
      }
      if (_socket?.connected != true || _readinessFetchPending) return;
      // A lost ready ACK must not permanently suppress an idempotent retry.
      if (_readyAckedMatchId != id) {
        _readySentForMatchId = null;
        _sendReadyIfConnected(id);
      }
      _socket?.emit('match:join', {'matchId': id});
      _readinessFetchPending = true;
      try {
        await _fetchMatchParticipantsIfNeeded(id);
      } finally {
        _readinessFetchPending = false;
      }
    });
  }

  Future<void> _setPremoveLimit(int limit) async {
    final previous = _premoves.limit;
    setState(() => _premoves.setLimit(limit));
    try {
      await ref.read(bootstrapProvider).prefs.setPremoveLimit(limit);
    } catch (_) {
      if (mounted) {
        setState(() => _premoves.setLimit(previous));
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not save premove preference.')));
      }
    }
  }

  void _queuePremove(Square from, Square to, Role? promo) {
    if (!_canInteract || _game.turn == _mySide) return;
    final ok = _premoves.enqueue(_game.board, _mySide, QueuedPremove(from,to,promo));
    if (ok) {
      setState(() {});
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_premoves.isFull ? 'Clear premoves to change your plan.' : 'That premove is not possible in the planned position.')));
    }
  }

  int _xpAwardedMe = 0;
  int _apAwardedMe = 0;
  String? _matchOpeningName;
  late final String _historyOwner;
  int _searchSeconds = 0;
  Map<String, dynamic>? _aiFallbackOffer;
  String? _pendingAiOfferId;
  Timer? _aiAcceptanceTimeout;
  VoiceSessionController? _voice;
  bool _creatingVoice = false;
  bool _listenWhenReady = false;
  bool _showVoicePanel = false;
  final List<(String event, dynamic handler)> _socketListeners = [];
  final List<(String event, dynamic handler)> _managerListeners = [];
  bool _queueDispatchedForConnection = false;

  bool get _voiceEligible => isVoiceEligibleTimeControl(_activeTc);

  @override
  void initState() {
    super.initState();
    _historyOwner = ref.read(appStateProvider.notifier).localOwnerKey;
    WidgetsBinding.instance.addObserver(this);
    AppUpdateService.setActiveGame(true, owner: this);
    _activeTc = widget.timeControl;
    _matchId = widget.existingMatchId;
    if (widget.assignedColor == 'black') {
      _mySide = Side.black;
      _flipped = true;
    }
    if (widget.initialFen != null && widget.initialFen!.isNotEmpty) {
      try {
        _game = ChessGameController(
          initialFen: widget.initialFen,
          allowUndo: false,
          allowHints: false,
        );
      } catch (_) {
        _game = ChessGameController(allowUndo: false, allowHints: false);
      }
    }
    _applyParticipantsMap(widget.initialParticipants);
    _whiteMs = _activeTc.initialSeconds * 1000;
    _blackMs = _activeTc.initialSeconds * 1000;
    Future.microtask(() async {
      try {
        final limit = await ref.read(bootstrapProvider).prefs.getPremoveLimit();
        if (mounted) setState(() => _premoves.setLimit(limit));
      } catch (_) {}
      if (mounted) await _connect();
    });
    // Phase 3: NEVER auto-initialize or activate Voice Chess on match start!
  }

  void _applyServerClocks(Map data) {
    final clocks = onlineClockSnapshot(
      whiteMs: (data['whiteTimeMs'] as num?)?.toInt() ?? _whiteMs,
      blackMs: (data['blackTimeMs'] as num?)?.toInt() ?? _blackMs,
      whiteTurn: (data['currentFen']?.toString().split(' ').elementAtOrNull(1) ??
          (_game.turn == Side.white ? 'w' : 'b')) == 'w',
      running: data['status'] == 'active',
      serverTimestampMs: data['serverTimestampMs'] as num?,
      lastMoveAtMs: data['lastMoveAtMs'] as num?,
    );
    _whiteMs = clocks.white;
    _blackMs = clocks.black;
  }

  void _startOpponentDisconnectCountdown(int? seconds) {
    _discTimer?.cancel();
    _opponentDiscSeconds = seconds;
    if (seconds == null || seconds <= 0) return;
    final elapsed = Stopwatch()..start();
    _discTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _opponentDiscSeconds == null) {
        timer.cancel();
        return;
      }
      final remaining = (seconds - elapsed.elapsed.inSeconds).clamp(0, 120);
      setState(() => _opponentDiscSeconds = remaining);
      if (remaining == 0) timer.cancel();
    });
  }

  void _applyDisconnectSnapshot(Map data) {
    if (!_identityConfirmed) return;
    final key = _mySide == Side.white ? 'disconnectedBlackAtMs' : 'disconnectedWhiteAtMs';
    if (!data.containsKey(key)) return;
    final disconnectedAt = data[key] as num?;
    if (disconnectedAt == null || data['status'] != 'active') {
      _startOpponentDisconnectCountdown(null);
      return;
    }
    final grace = (data['disconnectGraceSeconds'] as num?)?.toInt() ?? 120;
    final serverNow = (data['serverTimestampMs'] as num?)?.toInt();
    final seconds = serverNow == null ? grace : ((disconnectedAt + grace * 1000 - serverNow) / 1000).ceil();
    _startOpponentDisconnectCountdown(seconds.clamp(0, grace));
  }

  void _applyDrawOfferSnapshot(Map data) {
    if (_endedBanner != null || _settlingResult) return;
    if (data.containsKey('drawClaimReason')) {
      _drawClaimReason = data['drawClaimReason']?.toString();
    }
    if (!data.containsKey('drawOfferedBy')) return;
    _drawRequestPending = false;
    _drawRequestTimer?.cancel();
    final offeredBy = data['drawOfferedBy']?.toString();
    final me = ref.read(appStateProvider.notifier).apiClient.authenticatedUserId;
    _drawOfferedByMe = offeredBy != null && me != null && offeredBy == me;
    _drawOfferedByOpponent = offeredBy != null && me != null && offeredBy != me;
  }

  bool _applyDrawEvent(Map data, {required bool offered}) {
    final id = _matchId;
    if (!mounted || id == null) return false;
    final snapshot = onlineDrawSnapshot(data,
      matchId: id, lastRevision: _lastRevision, lastPly: _lastProcessedPly,
      terminal: _endedBanner != null || _settlingResult, offered: offered);
    if (snapshot == null) return false;
    setState(() {
      final revision = snapshot['revision'] as int;
      if (revision > _lastRevision) _lastRevision = revision;
      _applyDrawOfferSnapshot(snapshot);
    });
    // Recover any position not yet seen by this client, rather than silently
    // dropping a delayed move whose revision predates the draw event.
    final ply = (snapshot['plyCount'] as num?)?.toInt();
    if (ply != null && ply > _lastProcessedPly) {
      _socket?.emit('match:join', {'matchId': id});
    }
    return true;
  }

  /// Derives authoritative player color strictly from server whitePlayerId/blackPlayerId
  /// compared against the authenticated JWT `sub`. Never falls back to White!
  void _syncIdentityAndTimeControl(Map matchMap) {
    _serverMatchMode = matchMap['mode']?.toString() ?? _serverMatchMode;
    final initSec = (matchMap['initialSeconds'] as num?)?.toInt();
    final incSec = (matchMap['incrementSeconds'] as num?)?.toInt();
    final tcLabel = matchMap['timeControlLabel']?.toString();
    if (initSec != null && initSec >= 0) {
      final cat = classifyCompetitiveTimeControl(initSec, incSec ?? 0,
        serverCategory: matchMap['timeCategory']?.toString());
      _activeTc = TimeControlPreset(
        label: (tcLabel != null && tcLabel.isNotEmpty) ? tcLabel : '${initSec ~/ 60}+${incSec ?? 0}',
        category: cat,
        initialSeconds: initSec,
        incrementSeconds: incSec ?? 0,
      );
    }

    final wId = matchMap['whitePlayerId']?.toString() ??
        matchMap['whiteUserId']?.toString() ??
        _whiteParticipant?.id;
    final bId = matchMap['blackPlayerId']?.toString() ??
        matchMap['blackUserId']?.toString() ??
        _blackParticipant?.id;
    if (wId != null && wId.isNotEmpty) _whiteUserId = wId;
    if (bId != null && bId.isNotEmpty) _blackUserId = bId;

    final myId = ref.read(appStateProvider.notifier).apiClient.authenticatedUserId;
    if (myId != null && myId.isNotEmpty) {
      if (_whiteUserId == myId) {
        _mySide = Side.white;
        _flipped = false;
        _identityConfirmed = true;
      } else if (_blackUserId == myId) {
        _mySide = Side.black;
        _flipped = true;
        _identityConfirmed = true;
      }
    }
  }

  void _applyParticipantsMap(dynamic raw) {
    if (raw is! Map) return;
    if (raw['white'] is Map) {
      _whiteParticipant = MatchParticipant.fromJson(raw['white'] as Map);
    }
    if (raw['black'] is Map) {
      _blackParticipant = MatchParticipant.fromJson(raw['black'] as Map);
    }
  }

  void _bind(io.Socket sock, String event, dynamic Function(dynamic) handler) {
    _socketListeners.add((event, handler));
    sock.on(event, handler);
  }

  void _bindManager(io.Socket sock, String event, dynamic Function(dynamic) handler) {
    _managerListeners.add((event, handler));
    sock.io.on(event, handler);
  }

  void _unbindAll() {
    final sock = _socket;
    if (sock != null) {
      for (final (event, handler) in _socketListeners) {
        try {
          sock.off(event, handler);
        } catch (_) {}
      }
      for (final (event, handler) in _managerListeners) {
        try {
          sock.io.off(event, handler);
        } catch (_) {}
      }
    }
    _socketListeners.clear();
    _managerListeners.clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _voice?.deactivateSession();
      if (mounted) {
        setState(() {
          _showVoicePanel = false;
          _boardSyncing = true;
          _clearMovePlan();
        });
      }
    } else if (state == AppLifecycleState.resumed && ModalRoute.of(context)?.isCurrent == true) {
      final s = _socket;
      if (s != null && !s.connected) {
        s.connect();
      } else if (_matchId != null && _endedBanner == null) {
        s?.emit('match:join', {'matchId': _matchId});
        if (_waitingForPlayers && _identityConfirmed && _readySentForMatchId != _matchId) {
          _sendReadyIfConnected(_matchId!);
        }
      }
    }
  }

  void _applyMatchState(Map data) {
    if (!mounted || _leavingRoute || ref.read(appStateProvider.notifier).localOwnerKey != _historyOwner) return;
    final stateMatchId = (data['id'] ?? data['matchId'])?.toString();
    if (stateMatchId == null || _matchId == null || stateMatchId != _matchId) return;
    if (data['status'] == 'settling') {
      _handleTerminalPreview(data);
      return;
    }
    if (_settlingResult && data['status'] == 'active') return;
    try {
      final rev = (data['revision'] as num?)?.toInt() ?? 0;
      if (_endedBanner != null ||
          onlineSnapshotIsStale(data, _lastRevision, _lastProcessedPly)) {
        return;
      }
      // The terminal handler reveals the result before reconstructing history.
      if (data['status'] == 'completed' || data['status'] == 'aborted') {
        _syncIdentityAndTimeControl(data);
        _handleMatchEnded(data);
        return;
      }
      final waiting = onlineReadinessFromSnapshot(data, activeSeen: _activeSeen,
        lastRevision: _lastRevision, lastPly: _lastProcessedPly);
      if (waiting == null) return;
      _applyParticipantsMap(data['participants']);
      _syncIdentityAndTimeControl(data);
      final fen = data['currentFen']?.toString();
      final serverMoves = data['moves'];
      if (fen != null && fen.isNotEmpty) {
        final rebuilt = _rebuildGameFromPayload(
          initialFen: data['initialFen']?.toString(),
          currentFen: fen,
          rawMoves: serverMoves,
        );
        if (rebuilt.fen != fen) throw const FormatException('Invalid authoritative position');
        final previousPly = _lastProcessedPly;
        final previousTurn = _game.turn;
        final oldMoves = _game.uciMoves;
        final newMoves = rebuilt.uciMoves;
        var extendsOnePly = oldMoves.length == previousPly &&
            newMoves.length == previousPly + 1 && rebuilt.initialFen == _game.initialFen;
        if (extendsOnePly) {
          for (var i = 0; i < oldMoves.length; i++) {
            if (oldMoves[i] != newMoves[i]) {
              extendsOnePly = false;
              break;
            }
          }
        }
        final action = classifyPremoveSnapshot(
          syncing: _boardSyncing, active: !waiting && data['status'] == 'active',
          samePosition: _game.fen == rebuilt.fen && newMoves.length == previousPly,
          extendsOnePly: extendsOnePly, previousTurn: previousTurn,
          currentTurn: rebuilt.turn, mySide: _mySide, previousPly: previousPly,
          pendingPly: _pendingMovePly, pendingPositionMatches: _pendingVisualGame?.fen == rebuilt.fen,
        );
        setState(() {
          if (action == PremoveSnapshotAction.clear) {
            _clearMovePlan();
          } else if (action == PremoveSnapshotAction.confirmPending) {
            _pendingMovePly = null;
            _pendingVisualGame = null;
            _moveConfirmTimer?.cancel();
          }
          _game = rebuilt;
          _boardSyncing = false;
          _lastProcessedPly = (data['plyCount'] as num?)?.toInt() ??
              (data['ply'] as num?)?.toInt() ?? rebuilt.moves.length;
          _applyServerClocks(data);
          _timeoutClaimSent = false;
          _waitingForPlayers = waiting;
          if (!waiting) _activeSeen = true;
          if (rev > _lastRevision) _lastRevision = rev;
          _applyDrawOfferSnapshot(data);
          _applyDisconnectSnapshot(data);
          if (!waiting) {
            _clockElapsed..reset()..start();
            _matchStartedAt ??= DateTime.now();
          }
          if (waiting) {
            _status = 'Getting your game ready — clocks paused';
          } else if (data['status'] == 'active') {
            _status = 'Match live — ${_mySide == Side.white ? "White" : "Black"}';
          }
        });
        if (waiting) {
          _watchReadiness(stateMatchId);
          if (_identityConfirmed) _sendReadyIfConnected(stateMatchId);
        } else {
          _stopReadinessRecovery();
          _startClock();
          _voice?.onTurnChanged();
          // Some transports deliver match:state before match:moved. Consume
          // only a verified contiguous opponent ply; the later duplicate is
          // ignored by the moved handler's ply guard.
          if (action == PremoveSnapshotAction.consume) {
            final next = _premoves.takeForTurn(previousPly: previousPly,
              currentPly: _lastProcessedPly, previousTurn: previousTurn,
              currentTurn: _game.turn, mySide: _mySide,
              active: _canInteract && data['status'] == 'active',
              legal: (m) => _game.legalDestinationsFrom(m.from).contains(m.to));
            if (next != null) {
              _onMove(next.from, next.to, _game.isPromotionMove(next.from, next.to)
                  ? next.promotion ?? Role.queen : null);
            }
          }
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Sync recovered — tapping reconnect refreshes position.');
    }
  }

  Future<void> _fetchMatchParticipantsIfNeeded(String matchId) async {
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.getJson('/matches/$matchId',
        timeout: const Duration(seconds: 5));
      if (!mounted || _leavingRoute || _matchId != matchId ||
          ref.read(appStateProvider.notifier).localOwnerKey != _historyOwner) {
        return;
      }
      _applyMatchState(res);
    } catch (_) { /* readiness watchdog retries while this match is waiting */ }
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
            gameId: _matchId ?? 'pending',
            fen: _game.fen,
            ply: _game.moves.length,
            turn: _game.turn,
          ),
          currentGame: () => _game,
          playerSide: () => _mySide,
          isMyTurn: () => _currentInspection == null && _canInteract && _game.turn == _mySide,
          myTimeMs: () => _mySide == Side.white ? _whiteMs : _blackMs,
          opponentTimeMs: () => _mySide == Side.white ? _blackMs : _whiteMs,
          canUndo: () => false,
          canRestart: () => false,
          submitMove: _onMove,
          onFlipBoard: () => setState(() => _flipped = !_flipped),
          onOfferDraw: _offerDraw,
          onAcceptDraw: _acceptDraw,
          onDeclineDraw: _declineDraw,
          onResign: _confirmResign,
          onUndo: () {},
          onRestart: () {},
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

  void _onSocketConnected(io.Socket sock) {
    if (!mounted) return;
    setState(() {
      _connected = true;
      _boardSyncing = true;
      _clearMovePlan();
    });
    if (_matchId != null) {
      _readySentForMatchId = null;
      _readyAckedMatchId = null;
      if (_waitingForPlayers) _watchReadiness(_matchId!);
      sock.emit('match:join', {'matchId': _matchId});
      if (_endedBanner == null) {
        setState(() => _status = 'Syncing match state...');
      }
    } else if (widget.waitingRoomCode != null) {
      setState(() {
        _searching = true;
        _status = 'Room ${widget.waitingRoomCode} open — waiting for your friend...';
      });
      _startWaitingRoomPoll(widget.waitingRoomCode!);
    } else {
      if (_queueDispatchedForConnection && _searching) return;
      _queueDispatchedForConnection = true;
      setState(() {
        _searching = true;
        _searchSeconds = 0;
        _aiFallbackOffer = null;
        _pendingAiOfferId = null;
        _aiAcceptanceTimeout?.cancel();
        _status = 'Finding an opponent…';
      });
      _searchTimer?.cancel();
      _searchTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !_searching) return;
        setState(() {
          _searchSeconds += 1;
        });
      });
      sock.emit('matchmaking:join', {
        'mode': widget.mode,
        'timeCategory': widget.timeControl.category.name,
        'timeControlLabel': widget.timeControl.label,
        'initialSeconds': widget.timeControl.initialSeconds,
        'incrementSeconds': widget.timeControl.incrementSeconds,
        'humanOnly': false,
        'serverAi': true,
      });
    }
  }

  void _acceptAiOffer() {
    final offer = _aiFallbackOffer;
    final socket = _socket;
    if (offer == null || socket == null || !socket.connected || _pendingAiOfferId != null) return;
    final id = offer['offerId'] as String;
    setState(() {
      _pendingAiOfferId = id;
      _status = 'Getting your game ready…';
    });
    socket.emitWithAck('matchmaking:accept_ai', {
      'offerId': id, 'aiIdentityId': offer['id'],
    }, ack: (response) {
      if (!mounted || _pendingAiOfferId != id) return;
      if (response is Map && response['ok'] == false) {
        _aiAcceptanceTimeout?.cancel();
        setState(() {
          _pendingAiOfferId = null;
          _aiFallbackOffer = null;
          _status = 'Finding an opponent…';
          _queueDispatchedForConnection = false;
        });
        if (socket.connected && _matchId == null) _onSocketConnected(socket);
      }
    });
    _aiAcceptanceTimeout?.cancel();
    _aiAcceptanceTimeout = Timer(const Duration(seconds: 12), () {
      if (!mounted || _pendingAiOfferId != id) return;
      // Uncertain acknowledgement: rejoin same search; never launch AI without
      // a matching server confirmation.
      setState(() {
        _pendingAiOfferId = null;
        _queueDispatchedForConnection = false;
        _aiFallbackOffer = null;
      });
      if (socket.connected && _matchId == null) _onSocketConnected(socket);
    });
  }

  Future<void> _connect() async {
    final notifier = ref.read(appStateProvider.notifier);
    final api = notifier.apiClient;
    final token = await api.loadToken();
    if (token == null || token.isEmpty) {
      if (mounted) {
        setState(() => _status = 'Sign in with an online account first (Profile -> Sign In).');
      }
      return;
    }

    final sock = await api.connectRealtime(connectIfDisconnected: false);
    if (!mounted || sock == null) return;
    _unbindAll();
    _socket = sock;
    _queueDispatchedForConnection = false;

    if (_matchId != null) {
      unawaited(_fetchMatchParticipantsIfNeeded(_matchId!));
    }

    _bind(sock, 'match:chat', (data) {
      if (!mounted || data is! Map || data['matchId'] != _matchId) return;
      final line = "${data['username'] ?? 'Player'}: ${data['text'] ?? ''}";
      _chatMessages.value = [..._chatMessages.value.skip(_chatMessages.value.length > 99 ? _chatMessages.value.length - 99 : 0), line];
    });

    _bind(sock, 'connect', (_) => _onSocketConnected(sock));

    _bind(sock, 'connect_error', (err) {
      if (!mounted) return;
      final redacted = AscendraApiClient.redactForLog(err);
      final isAuth = AscendraApiClient.isAuthRejectionMessage(err);
      debugPrint('[Realtime][Match] connect_error authRejected=$isAuth err=$redacted');
      setState(() {
        _connected = false;
        _queueDispatchedForConnection = false;
        if (_endedBanner == null) {
          _status = isAuth
              ? 'Session expired — please sign in again from Profile.'
              : 'Connection interrupted — reconnecting…';
        }
      });
    });

    _bindManager(sock, 'reconnect_attempt', (attempt) {
      if (!mounted) return;
      setState(() {
        if (_endedBanner == null) _status = 'Reconnecting to game server…';
      });
    });

    _bindManager(sock, 'reconnect', (_) {
      if (!mounted) return;
      _onSocketConnected(sock);
    });

    _bind(sock, 'disconnect', (reason) {
      if (!mounted) return;
      debugPrint('[Realtime][Match] disconnect reason=${AscendraApiClient.redactForLog(reason)}');
      setState(() {
        _connected = false;
        _queueDispatchedForConnection = false;
        _aiFallbackOffer = null;
        _pendingAiOfferId = null;
        _aiAcceptanceTimeout?.cancel();
        _clearMovePlan();
        _boardSyncing = true;
        if (_endedBanner == null) _status = 'Disconnected — attempting reconnect...';
      });
      _voice?.onTurnChanged();
    });

    _bind(sock, 'room:joined', (data) {
      if (!mounted || data is! Map) return;
      if (widget.waitingRoomCode != null &&
          data['roomCode']?.toString().toUpperCase() != widget.waitingRoomCode!.toUpperCase()) {
        return;
      }
      _enterMatchedState(data);
    });

    _bind(sock, 'matchmaking:fallback_ready', (data) {
      if (!mounted || !_searching || _matchId != null || _pendingAiOfferId != null) return;
      final offer = parseAiFallbackOffer(data, widget.mode, widget.timeControl);
      if (offer != null) {
        setState(() => _aiFallbackOffer = offer);
        _acceptAiOffer();
      }
    });

    // An older server cannot authorize a rated AI match. Never trust a
    // local result from the obsolete protocol.
    _bind(sock, 'matchmaking:ai_matched', (data) {
      if (!mounted || _matchId != null) return;
      _aiAcceptanceTimeout?.cancel();
      setState(() {
        _searching = false;
        _pendingAiOfferId = null;
        _aiFallbackOffer = null;
        _status = 'Match unavailable. Please try again later.';
      });
    });

    _bind(sock, 'matchmaking:matched', (data) {
      if (!mounted || data is! Map) return;
      _searchTimer?.cancel();
      _aiFallbackOffer = null;
      _pendingAiOfferId = null;
      _aiAcceptanceTimeout?.cancel();
      _enterMatchedState(data);
    });

    _bind(sock, 'match:started', (data) {
      if (!mounted || _leavingRoute || data is! Map) return;
      final id = (data['id'] ?? data['matchId'])?.toString();
      if (id == null || id != _matchId) return;
      if (data['currentFen']?.toString().isNotEmpty == true) {
        _applyMatchState(data);
      } else {
        sock.emit('match:join', {'matchId': id});
        unawaited(_fetchMatchParticipantsIfNeeded(id));
      }
    });

    _bind(sock, 'match:aborted', (data) {
      if (!mounted || data is! Map) return;
      final aid = (data['matchId'] ?? data['id'])?.toString();
      if (_matchId == null || aid != _matchId) return;
      _clockTimer?.cancel();
      _discTimer?.cancel();
      _resignFallbackTimer?.cancel();
      _roomPollTimer?.cancel();
      _searchTimer?.cancel();
      _handleMatchEnded({...data, 'id': aid, 'status': 'aborted', 'outcome': 'aborted', 'terminationReason': data['terminationReason'] ?? 'aborted'});
    });

    void applyOpponentConnectionEvent(dynamic data, {required bool reconnected}) {
      if (!mounted || data is! Map || _matchId == null ||
          data['matchId']?.toString() != _matchId || !_identityConfirmed ||
          _endedBanner != null || _settlingResult) {
        return;
      }
      final participant = _mySide == Side.white ? _blackParticipant : _whiteParticipant;
      if (participant == null || participant.id == null || data['userId']?.toString() != participant.id) {
        return;
      }
      final revision = (data['revision'] as num?)?.toInt() ?? 0;
      if (revision <= 0) {
        _socket?.emit('match:join', {'matchId': _matchId});
        return;
      }
      if (revision <= _lastRevision) {
        return;
      }
      final grace = (data['graceSeconds'] as num?)?.toInt() ?? 120;
      final deadline = data['deadlineMs'] as num?;
      final serverNow = data['serverTimestampMs'] as num?;
      final seconds = deadline == null || serverNow == null
          ? grace : ((deadline - serverNow) / 1000).ceil();
      setState(() {
        _lastRevision = revision;
        _clearMovePlan();
        _startOpponentDisconnectCountdown(reconnected ? null : seconds.clamp(0, grace));
      });
      final ply = (data['plyCount'] as num?)?.toInt();
      if (ply != null && ply > _lastProcessedPly) {
        _socket?.emit('match:join', {'matchId': _matchId});
      }
    }

    _bind(sock, 'match:opponent_disconnected', (data) {
      applyOpponentConnectionEvent(data, reconnected: false);
    });

    _bind(sock, 'match:opponent_reconnected', (data) {
      applyOpponentConnectionEvent(data, reconnected: true);
    });

    _bind(sock, 'match:state', (data) {
      if (data is Map) _applyMatchState(data);
    });

    _bind(sock, 'match:moved', (data) {
      if (!mounted || _leavingRoute || data is! Map ||
          ref.read(appStateProvider.notifier).localOwnerKey != _historyOwner) {
        return;
      }
      try {
        final match = data['match'];
        if (match is! Map) return;
        final moveMatchId = match['id']?.toString();
        if (_matchId == null || moveMatchId != _matchId) return;
        final fen = match['currentFen']?.toString();
        if (fen == null || fen.isEmpty) return;

        final serverMoves = match['moves'];
        final revision = (match['revision'] as num?)?.toInt() ?? 0;
        if (_endedBanner != null ||
            onlineSnapshotIsStale(match, _lastRevision, _lastProcessedPly)) {
          return;
        }
        final serverPly = (match['plyCount'] as num?)?.toInt() ??
            (match['ply'] as num?)?.toInt() ??
            (serverMoves is List ? serverMoves.length : _game.moves.length + 1);
        // Never let repeated / older authoritative plies execute another
        // premove or roll the board backwards.
        final previousPly = _lastProcessedPly;
        if (serverPly > 0 && serverPly <= previousPly) {
          return;
        }

        _applyParticipantsMap(data['participants'] ?? match['participants']);
        final prevBoard = _game.board;
        final prevSide = _game.turn;
        final readiness = onlineReadinessFromSnapshot(match, activeSeen: _activeSeen,
          lastRevision: _lastRevision, lastPly: _lastProcessedPly);
        final activates = readiness == false &&
            (_waitingForPlayers || !_identityConfirmed || _clockTimer?.isActive != true);
        final uciStr = (data['move'] is Map ? (data['move'] as Map)['uci'] : data['uci'])?.toString();

        Role movingRole = Role.pawn;
        bool isCapture = false;
        bool isCastle = false;
        bool isPromotion = false;
        if (uciStr != null && uciStr.length >= 4) {
          try {
            final parsed = NormalMove.fromUci(uciStr.trim().toLowerCase());
            final p = prevBoard.pieceAt(parsed.from);
            if (p != null) {
              movingRole = p.role;
              final target = prevBoard.pieceAt(parsed.to);
              isCastle = p.role == Role.king &&
                  ((target != null && target.color == p.color && target.role == Role.rook) ||
                      (parsed.from.file.value - parsed.to.file.value).abs() > 1);
              isCapture = (target != null && target.color != p.color) ||
                  (p.role == Role.pawn && parsed.from.file != parsed.to.file);
            }
            isPromotion = parsed.promotion != null;
          } catch (_) {}
        }

        // Verify the authoritative position before making any local history change.
        // The common case is one authoritative contiguous ply. Verify its FEN
        // on a tiny probe first, then append it to the real history. Replay the
        // entire game only on reconnect, a gap, or a mismatch.
        ChessGameController? nextGame;
        if (serverPly == previousPly + 1 && _game.moves.length == previousPly &&
            uciStr != null && !_boardSyncing) {
          final probe = ChessGameController(initialFen: _game.fen, allowUndo: false, allowHints: false);
          if (probe.playUci(uciStr) && probe.fen == fen && _game.playUci(uciStr)) {
            nextGame = _game;
          }
        }
        final candidate = nextGame ?? _rebuildGameFromPayload(
          initialFen: match['initialFen']?.toString() ?? _game.initialFen,
          currentFen: fen,
          rawMoves: serverMoves,
        );

        if (candidate.fen != fen) throw const FormatException('Invalid authoritative move position');
        setState(() {
          _game = candidate;
          if (readiness == false) {
            _activeSeen = true;
            _waitingForPlayers = false;
            if (!_identityConfirmed) _syncIdentityAndTimeControl(match);
            _status = 'Match live — ${_mySide == Side.white ? "White" : "Black"}';
          }
          if (serverPly != previousPly + 1 || _boardSyncing) _clearMovePlan();
          _boardSyncing = false;
          if (_pendingMovePly != null && serverPly > _pendingMovePly!) {
            _pendingMovePly = null;
            _pendingVisualGame = null;
            _moveConfirmTimer?.cancel();
          }
          _lastProcessedPly = serverPly > 0 ? serverPly : candidate.moves.length;
          if (revision > _lastRevision) _lastRevision = revision;
          _applyServerClocks(match);
          _timeoutClaimSent = false;
          _applyDrawOfferSnapshot(match);
          _applyDisconnectSnapshot(match);
          _clockElapsed..reset()..start();
          _matchStartedAt ??= DateTime.now();
          if (match['openingName'] != null) {
            _matchOpeningName = match['openingName']?.toString();
          }
        });

        if (activates) {
          _stopReadinessRecovery();
          _startClock();
        }

        // Consume at most one queued move on a fresh, contiguous server
        // confirmation that the opponent has moved and our turn is active.
        final next = _premoves.takeForTurn(previousPly: previousPly, currentPly: serverPly,
          previousTurn: prevSide, currentTurn: candidate.turn, mySide: _mySide,
          active: match['status'] == 'active' && _canInteract,
          legal: (move) => candidate.legalDestinationsFrom(move.from).contains(move.to));
        if (next != null) {
          _onMove(next.from,next.to,candidate.isPromotionMove(next.from,next.to)
            ? next.promotion ?? Role.queen : null);
        } else if (prevSide != _mySide && candidate.turn == _mySide) {
          setState(() {});
        }

        if (_matchId != null && _lastProcessedPly > 0) {
          final app = ref.read(appStateProvider);
          final moverArmy = prevSide == _mySide
              ? app.cosmetics.soundPackId
              : app.cosmetics.opponentPieceSetId;
          ref.read(appStateProvider.notifier).playMoveCue(
                matchId: _matchId!,
                ply: _lastProcessedPly,
                armyId: moverArmy,
                movingRoleBeforeMove: movingRole,
                isCapture: isCapture,
                isCastle: isCastle,
                isPromotion: isPromotion,
                isCheck: candidate.isCheck,
                isCheckmate: candidate.termination == GameTermination.checkmate,
              );
          final rec = candidate.lastMove;
          if (rec != null) {
            _voice?.announceMoveRecord(
              rec,
              isMyMove: prevSide == _mySide,
              isCheck: candidate.isCheck,
              isCheckmate: candidate.termination == GameTermination.checkmate,
            );
          }
          _voice?.onTurnChanged();
        }
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _boardSyncing = true;
          _clearMovePlan();
          _status = 'Syncing board state from server...';
        });
        if (_matchId != null) _socket?.emit('match:join', {'matchId': _matchId});
      }
    });

    _bind(sock, 'match:draw_offered', (data) {
      if (!mounted || data is! Map) return;
      if (_matchId != null && data['matchId']?.toString() != _matchId) return;
      _applyDrawEvent(data, offered: true);
    });

    _bind(sock, 'match:draw_declined', (data) {
      if (!mounted || data is! Map) return;
      if (_matchId != null && data['matchId']?.toString() != _matchId) return;
      final wasMine = _drawOfferedByMe || _drawRequestPending;
      if (!_applyDrawEvent(data, offered: false)) return;
      if (wasMine) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Draw offer declined.')),
        );
      }
    });

    _bind(sock, 'match:terminal_preview', (data) {
      if (data is Map) _handleTerminalPreview(data);
    });

    _bind(sock, 'match:ended', (data) {
      if (!mounted || data is! Map) return;
      _handleMatchEnded(data);
    });

    _bind(sock, 'error', (data) {
      if (!mounted) return;
      if (_pendingAiOfferId != null) {
        _aiAcceptanceTimeout?.cancel();
        setState(() {
          _pendingAiOfferId = null;
          _aiFallbackOffer = null;
          _status = 'Finding an opponent…';
          _queueDispatchedForConnection = false;
        });
        if (sock.connected && _matchId == null) _onSocketConnected(sock);
        return;
      }
      if (_pendingMovePly != null) {
        setState(() {
          _clearMovePlan();
          _boardSyncing = true;
        });
        if (_matchId != null) sock.emit('match:join', {'matchId': _matchId});
      }
      final msg = data is Map ? data['message']?.toString() : data?.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg ?? 'Server rejected action')),
      );
    });

    // Critical fix: RealtimeCoordinator keeps one persistent socket alive across screens.
    // When it is already connected before OnlineGameplayScreen opens, `'connect'` will NOT
    // fire again — dispatch `match:join` / `matchmaking:join` immediately!
    if (sock.connected) {
      _onSocketConnected(sock);
    } else {
      sock.connect();
    }
  }

  void _presentPendingResult(Map data) {
    if (!mounted || _leavingRoute || _lastResultData != null || !_identityConfirmed ||
        ref.read(appStateProvider.notifier).localOwnerKey != _historyOwner) {
      return;
    }
    final outcome = data['outcome']?.toString();
    final reason = data['terminationReason']?.toString() ?? 'completed';
    final draw = outcome == 'draw' || outcome == '1/2-1/2';
    final whiteWon = outcome == 'white_win' || outcome == '1-0';
    final blackWon = outcome == 'black_win' || outcome == '0-1';
    if (!draw && !whiteWon && !blackWon) return;
    final win = (_mySide == Side.white && whiteWon) || (_mySide == Side.black && blackWon);
    final app = ref.read(appStateProvider);
    final api = ref.read(appStateProvider.notifier).apiClient;
    final mine = _mySide == Side.white ? _whiteParticipant : _blackParticipant;
    final recordedBefore = data['status'] == 'completed'
        ? data[_mySide == Side.white ? 'whiteRatingBefore' : 'blackRatingBefore'] : null;
    final rating = recordedBefore is num && recordedBefore.isFinite
        ? recordedBefore.round() : mine?.rating ?? app.ratingForTimeCategory(_activeTc.category)?.round();
    String? avatar(MatchParticipant? p, bool mine) => api.participantAvatarUrl(
      userId: p?.id, avatarVersion: p?.avatarVersion, avatarUrl: p?.avatarUrl,
      isCurrentPlayer: mine, isAi: p?.isAi == true, thumb: false);
    final preview = PostGameResultData(
      title: draw ? 'Draw' : (win ? 'Victory' : 'Defeat'),
      score: draw ? '1/2-1/2' : whiteWon ? '1-0' : '0-1',
      terminationReason: formatTerminationReason(reason, isDraw: draw, isWin: win),
      matchClassification: (_serverMatchMode ?? data['mode']) == 'ranked_online'
          ? 'Ranked · ${_activeTc.label}' : (_serverMatchMode ?? data['mode']) == 'friend_online'
              ? 'Friend · ${_activeTc.label}' : 'Casual · ${_activeTc.label}',
      whiteName: _whiteParticipant?.displayName ?? (_mySide == Side.white ? app.username : 'White'),
      blackName: _blackParticipant?.displayName ?? (_mySide == Side.black ? app.username : 'Black'),
      whiteCountryCode: _whiteParticipant?.countryCode ?? (_mySide == Side.white ? app.countryCode : 'UN'),
      blackCountryCode: _blackParticipant?.countryCode ?? (_mySide == Side.black ? app.countryCode : 'UN'),
      whiteRelicBadge: _mySide == Side.white ? RelicBadgeWidget(
        tier: RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: ref.read(bootstrapProvider).config.relicTiers), size: 15) : null,
      blackRelicBadge: _mySide == Side.black ? RelicBadgeWidget(
        tier: RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: ref.read(bootstrapProvider).config.relicTiers), size: 15) : null,
      whiteAvatarUrl: avatar(_whiteParticipant, _mySide == Side.white),
      blackAvatarUrl: avatar(_blackParticipant, _mySide == Side.black),
      whiteRatingText: _whiteParticipant?.rating?.toString(),
      blackRatingText: _blackParticipant?.rating?.toString(),
      whiteIsAi: _whiteParticipant?.isAi == true,
      blackIsAi: _blackParticipant?.isAi == true,
      isVictory: win, isDraw: draw, reducedMotion: app.reducedMotion,
      ratingBefore: rating, settlementPending: true,
      totalMoves: (((data['plyCount'] as num?)?.toInt() ?? _game.moves.length) / 2).ceil(),
      pgn: '',
    );
    _lastResultData = preview;
    _liveResult.value = preview;
    if (ModalRoute.of(context)?.isCurrent != false) _openResultModal();
  }

  void _handleTerminalPreview(Map data) {
    if (!mounted || _matchId == null ||
        (data['matchId'] ?? data['id'])?.toString() != _matchId || _endedBanner != null ||
        _settlingResult) {
      return;
    }
    final revision = (data['revision'] as num?)?.toInt() ?? 0;
    if (revision > 0 && revision < _lastRevision) return;
    final fen = data['currentFen']?.toString();
    if (fen == null || fen.isEmpty) return;
    _presentPendingResult(data);
    final rawMoves = data['moves'];
    ChessGameController? confirmed;
    if (rawMoves is List && rawMoves.length == _game.moves.length + 1 && rawMoves.last is Map) {
      final uci = (rawMoves.last as Map)['uci']?.toString();
      if (uci != null) {
        final probe = onlineMovePreview(_game, uci);
        if (probe?.fen == fen && _game.playUci(uci)) confirmed = _game;
      }
    }
    // A terminal event only needs the final board for presentation. The full
    // replay is reconstructed off the UI thread when the durable result arrives.
    ChessGameController next = confirmed ?? _game;
    if (next.fen != fen) {
      try {
        next = ChessGameController(initialFen: fen, allowUndo: false, allowHints: false);
      } catch (_) {}
    }
    _stopReadinessRecovery();
    _clockTimer?.cancel();
    _clockElapsed.stop();
    _discTimer?.cancel();
    _drawRequestTimer?.cancel();
    setState(() {
      _settlingResult = true;
      _drawRequestPending = false;
      _drawOfferedByMe = false;
      _drawOfferedByOpponent = false;
      _opponentDiscSeconds = null;
      _lastRevision = revision > _lastRevision ? revision : _lastRevision;
      _game = next;
      _lastProcessedPly = (data['plyCount'] as num?)?.toInt() ?? next.moves.length;
      _clearMovePlan();
      _applyServerClocks(data);
      final reason = data['terminationReason']?.toString();
      final outcome = data['outcome']?.toString();
      final won = (outcome == 'white_win' && _mySide == Side.white) || (outcome == 'black_win' && _mySide == Side.black);
      final label = outcome == 'draw' ? 'Draw' : outcome == 'white_win' || outcome == 'black_win' ? (won ? 'Victory' : 'Defeat') : 'Game over';
      _status = reason == 'checkmate' ? '$label by checkmate — saving result…' : '$label — saving result…';
    });
    _voice?.deactivateSession();
    // If the durable result event is missed, reconnect to the authoritative
    // match state. Never infer rating or rewards from the preview.
    _resultRecoveryTimer?.cancel();
    _resultRecoveryTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || !_settlingResult || _processingFinalResult || _endedBanner != null) {
        _resultRecoveryTimer?.cancel();
        return;
      }
      if (_socket?.connected == true) {
        _socket?.emit('match:join', {'matchId': _matchId});
      }
    });
  }

  ChessGameController _rebuildGameFromPayload({
    String? initialFen,
    required String currentFen,
    dynamic rawMoves,
  }) {
    final safeInit = (initialFen != null && initialFen.trim().isNotEmpty) ? initialFen.trim() : null;
    if (rawMoves is List && rawMoves.isNotEmpty) {
      try {
        final rebuilt = ChessGameController(initialFen: safeInit, allowUndo: false, allowHints: false);
        bool allApplied = true;
        for (final item in rawMoves) {
          final uci = item is Map ? item['uci']?.toString() : item?.toString();
          if (uci == null || !rebuilt.playUci(uci)) {
            allApplied = false;
            break;
          }
        }
        if (allApplied && rebuilt.fen == currentFen) {
          return rebuilt;
        }
      } catch (_) {}
    }
    try {
      return ChessGameController(initialFen: currentFen, allowUndo: false, allowHints: false);
    } catch (_) {
      return _game;
    }
  }

  Future<void> _handleMatchEnded(Map data) async {
    if (!mounted || ref.read(appStateProvider.notifier).localOwnerKey != _historyOwner) return;
    if (data['status'] == 'settling') {
      _handleTerminalPreview(data);
      return;
    }
    final endedMatchId = (data['id'] ?? data['matchId'])?.toString();
    if (_matchId == null || endedMatchId != _matchId ||
        (data['status'] != 'completed' && data['status'] != 'aborted')) {
      return;
    }
    if (_endedBanner != null || _processingFinalResult) return; // Idempotent.
    _processingFinalResult = true;
    _stopReadinessRecovery();
    _presentPendingResult(data);
    _resultRecoveryTimer?.cancel();

    _resignFallbackTimer?.cancel();
    _drawRequestTimer?.cancel();
    _drawRequestPending = false;
    _clockTimer?.cancel();
    _clockElapsed.stop();
    _applyServerClocks(data);
    _discTimer?.cancel();
    _roomPollTimer?.cancel();
    _searchTimer?.cancel();
    _resignInFlight = false;
    _applyParticipantsMap(data['participants']);

    final fen = data['currentFen']?.toString();
    final serverMoves = data['moves'];
    final outcome = data['outcome']?.toString() ?? '';
    final reason = data['terminationReason']?.toString() ?? 'completed';
    if (mounted) {
      setState(() {
        _settlingResult = true;
        _clearMovePlan();
        _status = reason == 'checkmate' ? 'Checkmate — preparing result…' : 'Game over — preparing result…';
      });
    }
    // Let the last position paint before export/opening/summary calculation.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _matchId != endedMatchId ||
        ref.read(appStateProvider.notifier).localOwnerKey != _historyOwner) {
      return;
    }
    if (fen != null && fen.isNotEmpty &&
        (_game.fen != fen || (serverMoves is List && serverMoves.length != _game.moves.length))) {
      final initialFen = data['initialFen']?.toString() ?? _game.initialFen;
      final moves = serverMoves is List
          ? serverMoves.map((item) => (item is Map ? item['uci'] : item)?.toString() ?? '').toList()
          : <String>[];
      ChessGameController? rebuilt;
      try {
        rebuilt = await foundation.compute(rebuildOnlineResultTimeline,
          (initialFen: initialFen, finalFen: fen, moves: moves));
      } catch (_) {}
      if (!mounted || _matchId != endedMatchId ||
          ref.read(appStateProvider.notifier).localOwnerKey != _historyOwner) {
        return;
      }
      if (rebuilt != null) {
        _game = rebuilt;
      } else {
        try {
          _game = ChessGameController(initialFen: fen, allowUndo: false, allowHints: false);
        } catch (_) {}
      }
    }
    final isAbort = data['status'] == 'aborted' || outcome == 'aborted';
    final isDraw = !isAbort && (outcome.contains('draw') || outcome == '1/2-1/2');
    final whiteWon = outcome == 'white_win' || outcome == '1-0';
    final myWin = (_mySide == Side.white && whiteWon) || (_mySide == Side.black && (outcome == 'black_win' || outcome == '0-1'));
    final blackWon = outcome == 'black_win' || outcome == '0-1';
    final knownResult = isDraw || whiteWon || blackWon;
    final score = isAbort || !knownResult ? '*' : isDraw ? '1/2-1/2' : (whiteWon ? '1-0' : '0-1');

    final isCategoryRating = data['ratingSystem'] == 'category_v2';
    final resultCategory = data['timeCategory']?.toString() ?? _activeTc.category.name;
    final settledRating = !isAbort && knownResult && data['ratingScope'] == 'human_competitive' &&
        (isCategoryRating || data['ratingSystem'] == 'overall_v1');
    _ratingDeltaWhite = settledRating ? (data['ratingDeltaWhite'] as num?)?.toDouble() : null;
    _ratingDeltaBlack = settledRating ? (data['ratingDeltaBlack'] as num?)?.toDouble() : null;
    final reportedXp = _mySide == Side.white ? data['xpAwardedWhite'] : data['xpAwardedBlack'];
    _xpAwardedMe = reportedXp is num ? reportedXp.toInt() : 0;
    _apAwardedMe = ((_mySide == Side.white ? data['apAwardedWhite'] : data['apAwardedBlack']) as num?)?.toInt() ?? 0;
    final rewardNote = isAbort ? 'No XP - game aborted.' :
        !knownResult ? 'XP unavailable - result not confirmed.' :
        _xpAwardedMe > 0 ? null :
        reportedXp is! num ? 'XP unavailable - server did not report rewards.' :
        data['fairPlayStatus'] == 'pending_verification' ? 'XP pending fair-play verification.' :
        data['fairPlayStatus'] == 'flagged' || data['fairPlayStatus'] == 'invalidated'
          ? 'No XP - result is not eligible for rewards.'
          : 'No XP awarded for this game.';

    if (_matchId != null && !isAbort && knownResult) {
      ref.read(appStateProvider.notifier).playSound(
            isDraw
                ? AscendraSoundEvent.draw
                : myWin
                    ? AscendraSoundEvent.victory
                    : AscendraSoundEvent.defeat,
            dedupeKey: '$_matchId:end',
          );
    }
    _voice?.announceGameOutcome(reason);

    final app = ref.read(appStateProvider);
    final api = ref.read(appStateProvider.notifier).apiClient;
    final whiteName = _whiteParticipant?.displayName ?? (_mySide == Side.white ? app.username : 'White');
    final blackName = _blackParticipant?.displayName ?? (_mySide == Side.black ? app.username : 'Black');
    final whiteCode = _whiteParticipant?.countryCode ?? (_mySide == Side.white ? app.countryCode : 'UN');
    final blackCode = _blackParticipant?.countryCode ?? (_mySide == Side.black ? app.countryCode : 'UN');
    final whiteFlag = _whiteParticipant?.countryFlag ?? '🏳️';
    final blackFlag = _blackParticipant?.countryFlag ?? '🏳️';
    final whiteAvUrl = api.participantAvatarUrl(userId: _whiteParticipant?.id ?? _whiteUserId,
      avatarVersion: _whiteParticipant?.avatarVersion, avatarUrl: _whiteParticipant?.avatarUrl,
      isCurrentPlayer: _mySide == Side.white, isAi: _whiteParticipant?.isAi == true, thumb: false);
    final blackAvUrl = api.participantAvatarUrl(userId: _blackParticipant?.id ?? _blackUserId,
      avatarVersion: _blackParticipant?.avatarVersion, avatarUrl: _blackParticipant?.avatarUrl,
      isCurrentPlayer: _mySide == Side.black, isAi: _blackParticipant?.isAi == true, thumb: false);
    final wBefore = (data['whiteRatingBefore'] as num?)?.round();
    final wAfter = (data['whiteRatingAfter'] as num?)?.round();
    final bBefore = (data['blackRatingBefore'] as num?)?.round();
    final bAfter = (data['blackRatingAfter'] as num?)?.round();
    final myBefore = _mySide == Side.white ? wBefore : bBefore;
    final myAfter = _mySide == Side.white ? wAfter : bAfter;
    final myDelta = _mySide == Side.white ? _ratingDeltaWhite : _ratingDeltaBlack;
    final ratingBefore = myDelta != null && settledRating ? myBefore : null;
    final ratingAfter = myDelta != null && settledRating ? myAfter : null;
    final durationSec = (data['durationSeconds'] as num?)?.toInt() ??
        (_matchStartedAt != null ? DateTime.now().difference(_matchStartedAt!).inSeconds : 0);
    final durationText = durationSec > 0 ? '${durationSec ~/ 60}m ${durationSec % 60}s' : null;
    final playedAt = DateTime.tryParse(data['completedAt']?.toString() ?? '') ?? DateTime.now();
    final createdAt = DateTime.tryParse(data['createdAt']?.toString() ?? '') ?? _matchStartedAt;
    final rawPgn = data['pgn']?.toString() ?? '';
    final exportRecord = StoredMatchSummary(
      id: _matchId ?? endedMatchId ?? 'result',
      mode: 'Online', whiteName: whiteName, blackName: blackName, result: score,
      terminationReason: reason, pgn: rawPgn, initialFen: _game.initialFen, finalFen: _game.fen,
      uciMoves: _game.uciMoves, playedAt: playedAt,
    );
    var pgn = rawPgn;
    try {
      final normalized = await foundation.compute(normalizeOnlineResultPgn, (match: exportRecord, metadata: <String, dynamic>{
      if (createdAt != null) 'createdAt': createdAt.toUtc().toIso8601String(),
      'initialSeconds': _activeTc.initialSeconds, 'incrementSeconds': _activeTc.incrementSeconds,
      'outcome': score,
      }, side: _mySide));
      if (normalized.isNotEmpty) {
        pgn = normalized;
      }
    } catch (_) {}
    if (!mounted || _matchId != endedMatchId ||
        ref.read(appStateProvider.notifier).localOwnerKey != _historyOwner) {
      return;
    }
    final opening = _matchOpeningName ??
        data['openingName']?.toString() ??
        GameReviewService.identifyOpening(_game.uciMoves);
    final friendlyReason = formatTerminationReason(reason, isDraw: isDraw, isWin: myWin, isAbort: isAbort);
    final resultMode = data['mode']?.toString() ?? _serverMatchMode ?? (widget.mode == 'ranked' ? 'ranked_online' : 'casual_online');

    final resultData = PostGameResultData(
      title: isAbort ? 'Aborted' : !knownResult ? 'Result unavailable' : isDraw ? 'Draw' : (myWin ? 'Victory' : 'Defeat'),
      score: score,
      terminationReason: friendlyReason,
      matchClassification: resultMode == 'ranked_online' ? 'Ranked · ${_activeTc.label}' : resultMode == 'friend_online' ? 'Friend · ${_activeTc.label}' : 'Casual · ${_activeTc.label}',
      whiteName: whiteName,
      blackName: blackName,
      whiteFlag: whiteFlag,
      blackFlag: blackFlag,
      whiteCountryCode: whiteCode,
      blackCountryCode: blackCode,
      whiteRelicBadge: _mySide == Side.white ? RelicBadgeWidget(
        tier: RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: ref.read(bootstrapProvider).config.relicTiers), size: 15) : null,
      blackRelicBadge: _mySide == Side.black ? RelicBadgeWidget(
        tier: RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: ref.read(bootstrapProvider).config.relicTiers), size: 15) : null,
      whiteAvatarUrl: whiteAvUrl,
      blackAvatarUrl: blackAvUrl,
      whiteRatingText: wAfter != null
          ? '$wAfter'
          : (_whiteParticipant?.rating != null ? '${_whiteParticipant!.rating}' : null),
      blackRatingText: bAfter != null
          ? '$bAfter'
          : (_blackParticipant?.rating != null ? '${_blackParticipant!.rating}' : null),
      whiteIsAi: _whiteParticipant?.isAi == true,
      blackIsAi: _blackParticipant?.isAi == true,
      reducedMotion: app.reducedMotion,
      isAbort: isAbort || !knownResult,
      isVictory: myWin,
      isDraw: isDraw,
      ratingBefore: ratingBefore,
      ratingAfter: ratingAfter,
      ratingCategory: isCategoryRating ? resultCategory : null,
      ratingPending: !isAbort && data['fairPlayStatus'] == 'pending_verification',
      xpAwarded: isAbort || !knownResult ? 0 : _xpAwardedMe,
      rewardNote: rewardNote,
      apAwarded: isAbort || !knownResult ? 0 : _apAwardedMe,
      openingName: opening,
      totalMoves: (_game.moves.length / 2).ceil(),
      durationText: durationText,
      pgn: pgn,
    );

    final summary = StoredMatchSummary(
      id: _matchId ?? endedMatchId ?? DateTime.now().millisecondsSinceEpoch.toString(),
      mode: resultMode == 'ranked_online' ? 'Ranked Online' : resultMode == 'friend_online' ? 'Friend Online' : 'Casual Online',
      whiteName: whiteName,
      blackName: blackName,
      result: score,
      terminationReason: reason.replaceAll('_', ' '),
      pgn: pgn,
      initialFen: data['initialFen']?.toString() ?? _game.initialFen,
      finalFen: _game.fen,
      uciMoves: _game.uciMoves,
      whiteArmyId: _mySide == Side.white ? app.cosmetics.equippedPieceSetId : app.cosmetics.opponentPieceSetId,
      blackArmyId: _mySide == Side.black ? app.cosmetics.equippedPieceSetId : app.cosmetics.opponentPieceSetId,
      xpDelta: _xpAwardedMe,
      apDelta: _apAwardedMe,
      isVerifiedServer: data['verificationLevel'] == 'human_online_authoritative' || data['verificationLevel'] == 'server_authoritative' || data['ratingSystem'] == 'overall_v1' || isCategoryRating,
      historyMetadata: {
        if (_whiteParticipant != null) 'whiteUsername': _whiteParticipant?.username,
        if (_blackParticipant != null) 'blackUsername': _blackParticipant?.username,
        if (_whiteParticipant?.isAi == true)
          'whiteAiIdentityId': _whiteParticipant?.id
        else
          'whiteUserId': _whiteUserId ?? _whiteParticipant?.id,
        if (_blackParticipant?.isAi == true)
          'blackAiIdentityId': _blackParticipant?.id
        else
          'blackUserId': _blackUserId ?? _blackParticipant?.id,
        if (_whiteParticipant != null) 'whiteCountryCode': _whiteParticipant?.countryCode,
        if (_blackParticipant != null) 'blackCountryCode': _blackParticipant?.countryCode,
        if (_whiteParticipant?.isAi != true) 'whiteAvatarVersion': _whiteParticipant?.avatarVersion,
        if (_blackParticipant?.isAi != true) 'blackAvatarVersion': _blackParticipant?.avatarVersion,
        if (_whiteParticipant?.isAi != true) 'whiteAvatarUrl': whiteAvUrl,
        if (_blackParticipant?.isAi != true) 'blackAvatarUrl': blackAvUrl,
        if (createdAt != null) 'createdAt': createdAt.toUtc().toIso8601String(),
        'completedAt': playedAt.toUtc().toIso8601String(),
        'initialSeconds': _activeTc.initialSeconds,
        'incrementSeconds': _activeTc.incrementSeconds,
        if (data['whiteTimeMs'] is num) 'whiteTimeMs': data['whiteTimeMs'],
        if (data['blackTimeMs'] is num) 'blackTimeMs': data['blackTimeMs'],
        'playerColor': _mySide == Side.white ? 'white' : 'black',
        'timeControlLabel': _activeTc.label,
        'timeCategory': resultCategory,
        if (data['ratingSystem'] != null) 'ratingSystem': data['ratingSystem'],
        if (data['ratingScope'] != null) 'ratingScope': data['ratingScope'],
        'openingName': opening,
        if (durationSec > 0) 'durationSeconds': durationSec,
        if (data['ecoCode'] != null) 'ecoCode': data['ecoCode'],
        'whiteRatingBefore': ?wBefore,
        'whiteRatingAfter': ?wAfter,
        'blackRatingBefore': ?bBefore,
        'blackRatingAfter': ?bAfter,
        if (_ratingDeltaWhite != null) 'ratingDeltaWhite': _ratingDeltaWhite,
        if (_ratingDeltaBlack != null) 'ratingDeltaBlack': _ratingDeltaBlack,
      },
      playedAt: playedAt,
    );

    AppUpdateService.setActiveGame(false, owner: this);
    setState(() {
      _drawOfferedByMe = false;
      _drawOfferedByOpponent = false;
      _clearMovePlan();
      _settlingResult = false;
      _endedBanner = isAbort ? friendlyReason : '$friendlyReason ($score)';
      _status = _endedBanner!;
      _lastResultData = resultData;
      _lastCompletedSummary = summary;
    });
    _liveResult.value = resultData;

    if (!isAbort) unawaited(ref.read(appStateProvider.notifier).recordCompletedOnlineHistory(_historyOwner, summary).catchError((_) {}));
    if (ratingAfter != null) {
      ref.read(appStateProvider.notifier).applyConfirmedOverallRating(
        _historyOwner, ratingAfter, category: isCategoryRating ? resultCategory : null,
      );
    }
    unawaited(ref.read(appStateProvider.notifier).refreshServerProfile());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_resultModalPresented && ModalRoute.of(context)?.isCurrent != false) _openResultModal();
    });
  }

  bool _requestingRematch = false;

  Future<void> _requestRematch(MatchParticipant opponent) async {
    final opponentId = opponent.id;
    if (_requestingRematch || opponentId == null || _endedBanner == null || _matchId == null) return;
    _requestingRematch = true;
    try {
      final challengeMode = await chooseFriendChallengeMode(context, title: 'Rematch', initialMode: _serverMatchMode == 'ranked_online' ? 'ranked' : 'casual');
      if (challengeMode == null || !mounted) return;
      final api = ref.read(appStateProvider.notifier).apiClient;
      final pending = await api.postJson('/matches/$_matchId/rematch', {'mode': challengeMode});
      if (!mounted) return;
      if (pending['kind'] == 'matched') {
        final match = pending['match'];
        final matchId = pending['matchId']?.toString();
        if (matchId == null || match is! Map) throw StateError('Incomplete rematch response');
        final rawParticipants = pending['participants'] ?? match['participants'];
        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => OnlineGameplayScreen(
          mode: challengeMode,
          timeControl: _activeTc,
          existingMatchId: matchId,
          assignedColor: pending['color']?.toString(),
          initialFen: match['initialFen']?.toString(),
          initialParticipants: rawParticipants is Map ? Map<String,dynamic>.from(rawParticipants) : null,
        )));
        return;
      }
      if (pending['kind'] != 'requested') throw StateError('Invalid rematch response');
      setState(() => _status = '${challengeMode == 'ranked' ? 'Rated' : 'Casual'} rematch requested. Waiting for ${opponent.displayName}.');
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Rematch request pending. Waiting for opponent consent.')));
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not send rematch request. Please retry.')));
    } finally {
      _requestingRematch = false;
    }
  }

  void _openCompletedReview() {
    final summary = _lastCompletedSummary;
    if (!mounted || summary == null || summary.uciMoves.isEmpty ||
        _historyOwner != ref.read(appStateProvider.notifier).localOwnerKey ||
        AppUpdateService.isInActiveGame) {
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) =>
        GameReviewScreen(match: summary, playerSide: _mySide)));
  }

  void _openCompletedAnalysis() {
    final summary = _lastCompletedSummary;
    if (!mounted || summary == null || summary.uciMoves.isEmpty ||
        _historyOwner != ref.read(appStateProvider.notifier).localOwnerKey ||
        AppUpdateService.isInActiveGame) {
      return;
    }
    final entry = GameHistoryEntry(summary, metadata: summary.historyMetadata, playerSide: _mySide);
    Navigator.push(context, MaterialPageRoute(builder: (_) => GameReplayScreen(
      entry: entry, owner: _historyOwner, startAnalysis: true,
      onReview: (_) => _openCompletedReview(),
    )));
  }

  void _openResultModal() {
    final resData = _lastResultData;
    if (resData == null || _leavingRoute || _resultModalVisible) return;
    _resultModalVisible = true;
    _resultModalPresented = true;
    final opponent = _mySide == Side.white ? _blackParticipant : _whiteParticipant;
    unawaited(showPostGameResultModal(
      context,
      data: resData,
      liveData: _liveResult,
      onGameReview: _openCompletedReview,
      completedMatch: () => _lastCompletedSummary,
      matchOwner: _historyOwner,
      playerSide: _mySide,
      newGameLabel: 'New ${_activeTc.label}',
      // The server derives the previous opponent and requires human consent.
      rematchLabel: 'Rematch',
      onRematch: opponent != null && opponent.id != null && !resData.isAbort
          ? () => unawaited(_requestRematch(opponent))
          : null,
      onNewGame: () {
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => OnlineGameplayScreen(mode: widget.mode, timeControl: _activeTc),
          ),
        );
      },
      onReturnHome: () {
        if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
      },
      opponentIsWhite: _mySide == Side.black,
      onViewOpponentProfile: opponent?.id == null
          ? null
          : () {
              if (!mounted) return;
              if (opponent!.isAi) {
                Navigator.push(context, MaterialPageRoute(builder: (_) => AiProfileScreen(aiIdentityId: opponent.id!)));
              } else {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => HumanProfileScreen(userId: opponent.id!, fallbackUsername: opponent.displayName),
                  ),
                );
              }
            },
    ).whenComplete(() {
      _resultModalVisible = false;
    }));
  }

  void _startClock() {
    _clockTimer?.cancel();
    if (_leavingRoute || _waitingForPlayers || !_identityConfirmed || _activeTc.initialSeconds <= 0 || _endedBanner != null || _settlingResult) return;
    _clockElapsed..reset()..start();
    _clockTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!mounted || _waitingForPlayers || !_identityConfirmed || _endedBanner != null || _settlingResult || _matchId == null) return;
      final elapsed = _clockElapsed.elapsedMilliseconds;
      _clockElapsed.reset();
      bool expired = false;
      final previous = _game.turn == Side.white ? _whiteMs : _blackMs;
      final remaining = consumeClockMs(previous, elapsed);
      if (_game.turn == Side.white) {
        _whiteMs = remaining;
      } else {
        _blackMs = remaining;
      }
      expired = remaining == 0;
      // Keep millisecond accounting but only repaint on visible clock changes.
      if ((previous / 1000).ceil() != (remaining / 1000).ceil()) {
        setState(() {});
      }
      if (expired && !_timeoutClaimSent) {
        _timeoutClaimSent = true;
        _claimTimeout();
      }
    });
  }

  Future<void> _claimTimeout() async {
    final id = _matchId;
    if (id == null || _endedBanner != null) return;
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.postJson(
        '/matches/$id/draw',
        {'action': 'claim_timeout'},
      );
      if (mounted && res['match'] is Map) {
        _handleMatchEnded(res['match'] as Map);
      }
    } catch (_) {
      _socket?.emit('match:claim_timeout', {'matchId': id});
    }
  }

  void _onMove(Square from, Square to, Role? promo) {
    if (_currentInspection != null) return;
    if (!_canInteract || _game.turn != _mySide ||
        !_game.legalDestinationsFrom(from).contains(to)) { return; }
    final id = _matchId!;
    final expectedPly = _lastProcessedPly;
    final uci = '${from.name}${to.name}${promo?.letter ?? ''}';
    final preview = onlineMovePreview(_game, uci);
    if (preview == null) return;
    setState(() {
      _pendingMovePly = expectedPly;
      _pendingVisualGame = preview;
    });
    _socket!.emitWithAck('match:move', {'matchId': id, 'uci': uci, 'expectedPly': expectedPly},
      ack: (response) {
        if (!mounted || _matchId != id || _pendingMovePly != expectedPly) return;
        if (response is Map && response['ok'] == false) {
          setState(() { _clearMovePlan(); _boardSyncing = true; });
          _socket?.emit('match:join', {'matchId': id});
        }
      });
    _moveConfirmTimer?.cancel();
    _moveConfirmTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted || _matchId != id || _pendingMovePly != expectedPly) return;
      // Do not resend an uncertain move. Cancel dependent premoves and sync.
      setState(() { _clearMovePlan(); _boardSyncing = true; });
      _socket?.emit('match:join', {'matchId': id});
    });
  }

  void _enterMatchedState(Map data) {
    if (!mounted || _leavingRoute) return;
    _roomPollTimer?.cancel();
    final match = data['match'] as Map?;
    final id = data['matchId']?.toString() ?? match?['id']?.toString();
    if (id == null || id.isEmpty || _matchId == id) return;
    setState(() {
      _searching = false;
      _clearMovePlan();
      _boardSyncing = false;
      _matchId = id;
      _lastRevision = (match?['revision'] as num?)?.toInt() ?? 0;
      if (data['color'] == 'black') {
        _mySide = Side.black;
        _flipped = true;
      } else if (data['color'] == 'white') {
        _mySide = Side.white;
        _flipped = false;
      }
      _applyParticipantsMap(data['participants'] ?? match?['participants']);
      if (match != null) _syncIdentityAndTimeControl(match);
      final fen = data['initialFen']?.toString() ?? match?['initialFen']?.toString();
      _game = _rebuildGameFromPayload(
        initialFen: fen,
        currentFen: match?['currentFen']?.toString() ?? fen ?? Chess.initial.fen,
        rawMoves: match?['moves'],
      );
      _lastProcessedPly = _game.moves.length;
      _whiteMs = _activeTc.initialSeconds * 1000;
      _blackMs = _activeTc.initialSeconds * 1000;
      if (match != null) _applyServerClocks(match);
      _drawClaimReason = null;
      _drawOfferedByMe = false;
      _drawOfferedByOpponent = false;
      if (match != null) {
        _applyDrawOfferSnapshot(match);
        _applyDisconnectSnapshot(match);
      }
      _waitingForPlayers = match?['status'] == 'waiting_for_players';
      _activeSeen = match?['status'] == 'active';
      _readyAckedMatchId = null;
      if (!_waitingForPlayers) {
        _matchStartedAt = DateTime.now();
        _status = 'Match live — you play ${_mySide == Side.white ? "White" : "Black"}';
      } else {
        _status = 'Getting your game ready — clocks paused';
      }
    });
    _socket?.emit('match:join', {'matchId': id});
    if (_waitingForPlayers) _watchReadiness(id);
    if (_identityConfirmed && _waitingForPlayers && _readySentForMatchId != id) {
      _sendReadyIfConnected(id);
    }
    if (_whiteParticipant == null || _blackParticipant == null || !_identityConfirmed) {
      unawaited(_fetchMatchParticipantsIfNeeded(id));
    }
    if (!_waitingForPlayers) _startClock();
    _voice?.onTurnChanged();
  }

  void _startWaitingRoomPoll(String code) {
    _roomPollTimer?.cancel();
    var inFlight = false;
    _roomPollTimer = Timer.periodic(const Duration(seconds: 3), (timer) async {
      if (!mounted || !timer.isActive || _matchId != null) {
        timer.cancel();
        return;
      }
      if (inFlight) return;
      inFlight = true;
      try {
        final res = await ref.read(appStateProvider.notifier).apiClient.getJson('/rooms/$code');
        if (!mounted || !timer.isActive || _matchId != null) return;
        final match = res['match'];
        if (match is Map && match['id'] != null) {
          _enterMatchedState({
            'matchId': match['id'],
            'color': 'white',
            'initialFen': match['initialFen'],
            'participants': match['participants'],
            'match': match,
          });
        }
      } catch (_) {
        // Transient errors can retry on the next tick.
      } finally {
        inFlight = false;
      }
    });
  }

  void _claimRuleDraw() {
    if (_matchId == null || _endedBanner != null || _settlingResult || !_identityConfirmed ||
        _waitingForPlayers || _game.turn != _mySide || _drawClaimReason == null ||
        _socket?.connected != true) {
      return;
    }
    _socket?.emit('match:claim_draw', {'matchId': _matchId});
  }

  void _offerDraw() {
    if (!_canInteract || _drawRequestPending || _drawOfferedByMe || _drawOfferedByOpponent) return;
    final id = _matchId!;
    setState(() => _drawRequestPending = true);
    _drawRequestTimer?.cancel();
    _drawRequestTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted || _matchId != id || !_drawRequestPending) return;
      setState(() => _drawRequestPending = false);
      _socket?.emit('match:join', {'matchId': id});
    });
    _socket!.emitWithAck('match:offer_draw', {'matchId': id}, ack: (response) {
      if (!mounted || _matchId != id || !_drawRequestPending ||
          _endedBanner != null || _settlingResult) {
        return;
      }
      // Draw state comes from the server event/snapshot, not optimistic UI.
      if (response is Map && (response['ok'] == false || response['status'] == 'draw_declined')) {
        setState(() => _drawRequestPending = false);
        _drawRequestTimer?.cancel();
      }
      if (response is Map && response['ok'] == true && response['status'] == 'draw_offered') {
        _applyDrawEvent(response, offered: true);
      }
      _socket?.emit('match:join', {'matchId': id});
    });
  }

  void _acceptDraw() {
    if (!_canInteract || !_drawOfferedByOpponent) return;
    _socket?.emit('match:accept_draw', {'matchId': _matchId});
  }

  bool _declineDraw() {
    if (_matchId == null || _endedBanner != null || _settlingResult || !_identityConfirmed ||
        _waitingForPlayers || !_drawOfferedByOpponent || _socket?.connected != true) {
      return false;
    }
    final id = _matchId!;
    _socket?.emitWithAck('match:decline_draw', {'matchId': id}, ack: (response) {
      if (!mounted || _matchId != id || response is! Map) return;
      if (response['ok'] == true) _applyDrawEvent(response, offered: false);
      if (_endedBanner == null && !_settlingResult) {
        _socket?.emit('match:join', {'matchId': id});
      }
    });
    return true;
  }

  Future<void> _confirmResign() async {
    if (_matchId == null || _endedBanner != null || _resignInFlight || _settlingResult || _resignDialogOpen) return;
    _resignDialogOpen = true;
    final isAbort = _game.moves.length < 2;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isAbort ? 'Abort Game?' : 'Resign Match?'),
        content: Text(
          isAbort
              ? 'Neither player has completed a move yet. Aborting records no win, loss, rating change, or history.'
              : 'Are you sure you want to resign this online game?',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AscendraColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isAbort ? 'Abort' : 'Resign', style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    _resignDialogOpen = false;
    if (confirmed != true || !mounted || _endedBanner != null || _matchId == null) return;
    final id = _matchId!;
    setState(() { _resignInFlight = true; _clearMovePlan(); });
    _socket?.emit('match:resign', {'matchId': id});

    // Reliable fallback: if Socket.IO doesn't deliver `match:ended` within 1.8s, resign over REST!
    _resignFallbackTimer?.cancel();
    _resignFallbackTimer = Timer(const Duration(milliseconds: 1800), () async {
      if (!mounted || _endedBanner != null || _matchId != id) return;
      try {
        final res = await ref.read(appStateProvider.notifier).apiClient.postJson('/matches/$id/resign', {});
        if (!mounted) return;
        if (_endedBanner == null) _handleMatchEnded(res);
      } catch (_) {
        // Re-fetch match in case the server already ended it on the socket call.
        await _fetchMatchParticipantsIfNeeded(id);
        if (mounted && _endedBanner == null) setState(() => _resignInFlight = false);
      }
    });
  }

  String _fmt(int ms) {
    if (_activeTc.initialSeconds <= 0) return '∞';
    final s = (ms / 1000).ceil();
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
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

  Future<void> _openOnlineOptions() async {
    if (_endedBanner != null || _settlingResult) {
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: const Text('Game options', style: TextStyle(fontWeight: FontWeight.w700)),
            trailing: IconButton(tooltip: 'Close', icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(dialogContext))),
          ListTile(leading: const Icon(Icons.flip), title: const Text('Flip board'),
            onTap: () => Navigator.pop(dialogContext, 'flip')),
          ListTile(leading: const Icon(Icons.palette_outlined), title: const Text('Board & pieces'),
            onTap: () => Navigator.pop(dialogContext, 'board')),
          ListTile(leading: Icon(ref.read(appStateProvider).audioSettings.gameplaySoundsEnabled
              ? Icons.volume_up_outlined : Icons.volume_off_outlined),
            title: Text(ref.read(appStateProvider).audioSettings.gameplaySoundsEnabled ? 'Sound on' : 'Sound off'),
            onTap: () => Navigator.pop(dialogContext, 'sound')),
          ListTile(leading: const Icon(Icons.mic_none), title: const Text('Voice Chess Settings'),
            onTap: () => Navigator.pop(dialogContext, 'voice')),
          ListTile(leading: Icon(_premoves.limit == 1 ? Icons.radio_button_checked : Icons.radio_button_unchecked),
            title: const Text('Single premove'),
            onTap: () => Navigator.pop(dialogContext, 'single')),
          ListTile(leading: Icon(_premoves.limit == 5 ? Icons.radio_button_checked : Icons.radio_button_unchecked),
            title: const Text('Multiple premoves'),
            onTap: () => Navigator.pop(dialogContext, 'multiple')),
        ])),
      ),
    );
    if (!mounted || _endedBanner != null || _settlingResult) {
      return;
    }
    switch (action) {
      case 'flip':
        setState(() => _flipped = !_flipped);
        break;
      case 'board':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const ProfileCustomizationScreen()));
        break;
      case 'sound':
        final settings = ref.read(appStateProvider).audioSettings;
        ref.read(appStateProvider.notifier).updateAudioSettings(
          settings.copyWith(gameplaySoundsEnabled: !settings.gameplaySoundsEnabled));
        break;
      case 'voice':
        await _openVoiceSettings();
        break;
      case 'single':
      case 'multiple':
        await _setPremoveLimit(action == 'single' ? 1 : 5);
        break;
    }
  }

  Future<void> _openGameChat() async {
    if (_chatOpen || !_connected || _matchId == null) {
      return;
    }
    setState(() => _chatOpen = true);
    try {
      await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _MatchChatSheet(
        messages: _chatMessages,
        onSend: (text, done) {
          if (_socket?.connected != true || _matchId == null) {
            done(false, 'Chat is unavailable. Check your connection.');
            return;
          }
          var pending = true;
          final timeout = Timer(const Duration(seconds: 8), () {
            if (!pending) return;
            pending = false;
            done(false, 'Message could not be confirmed.');
          });
          _socket!.emitWithAck('match:chat', {'matchId': _matchId, 'text': text}, ack: (res) {
            if (!pending) return;
            pending = false;
            timeout.cancel();
            final ok = res is Map && res['ok'] == true;
            final message = res is Map ? res['message']?.toString() : null;
            done(ok, ok ? null : (message ?? 'Message could not be sent.'));
          });
        },
      ),
      );
    } finally {
      if (mounted) {
        setState(() => _chatOpen = false);
      }
    }
  }

  @override
  void dispose() {
    _stopReadinessRecovery();
    _resultRecoveryTimer?.cancel();
    _liveResult.dispose();
    _chatMessages.dispose();
    _drawRequestTimer?.cancel();
    AppUpdateService.setActiveGame(false, owner: this);
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _discTimer?.cancel();
    _roomPollTimer?.cancel();
    _searchTimer?.cancel();
    _aiAcceptanceTimeout?.cancel();
    _resignFallbackTimer?.cancel();
    _clearMovePlan();
    _voice?.dispose();
    if (_searching && widget.waitingRoomCode == null) _socket?.emit('matchmaking:leave');
    _unbindAll();
    super.dispose();
  }

  Widget _buildPlayerBar({
    required Side side,
    required bool isCurrentPlayer,
    required MatchParticipant? participant,
    required AppState app,
    required dynamic resolver,
    required dynamic boardTheme,
    required RelicTier myRelic,
    required String myArmy,
    required String oppArmy,
  }) {
    final name = participant?.displayName ??
        (isCurrentPlayer ? app.username : 'Loading player...');
    final flagCode = participant?.countryCode ?? (isCurrentPlayer ? app.countryCode : 'UN');
    final currentRating = app.ratingForTimeCategory(_activeTc.category)?.round();
    final rating = (_endedBanner != null && isCurrentPlayer ? currentRating : null) ?? participant?.rating ??
        (isCurrentPlayer ? currentRating : null);
    final isTurn = _game.turn == side && _endedBanner == null && !_settlingResult;
    final matDiff = _materialScore(side, _currentInspection) - _materialScore(side.opposite, _currentInspection);
    final captured = (_currentInspection ?? _game).capturedPiecesBy(side);
    final capturedArmyId = side == _mySide ? oppArmy : myArmy;

    final api = ref.read(appStateProvider.notifier).apiClient;
    final avatarUrl = api.participantAvatarUrl(
      userId: participant?.id ?? (side == Side.white ? _whiteUserId : _blackUserId),
      avatarVersion: participant?.avatarVersion, avatarUrl: participant?.avatarUrl,
      isCurrentPlayer: isCurrentPlayer, isAi: participant?.isAi == true,
    );

    return SizedBox(
      key: ValueKey(isCurrentPlayer ? 'live-current-player-row' : 'live-opponent-row'),
      height: OnlineMatchGeometry.playerHeight(context),
      child: Padding(
      padding: OnlineMatchGeometry.playerPadding,
      child: Row(
        children: [
          PlayerAvatarWidget(
            resolver: resolver,
            armyId: isCurrentPlayer ? app.cosmetics.avatarArmyId : 'standard',
            pieceColor: isCurrentPlayer ? app.cosmetics.avatarPieceColor : side,
            pieceRole: isCurrentPlayer ? app.cosmetics.avatarPieceRole : Role.king,
            frameColor: isTurn ? AscendraColors.gold : boardTheme.accentColor.withValues(alpha: 0.45),
            size: 36,
            avatarUrl: avatarUrl,
            displayName: name,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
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
                    const SizedBox(width: 5),
                    CountryFlagWidget(countryCode: flagCode, width: 17, height: 12),
                    if (rating != null) ...[
                      const SizedBox(width: 5),
                      Text('($rating)', style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400)),
                    ],
                    if (participant?.isAi == true && !_waitingForPlayers && _matchStartedAt != null) ...[
                      const SizedBox(width: 5),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: AscendraColors.mint.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Text('AI', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: AscendraColors.mint)),
                      ),
                    ],
                    if (isCurrentPlayer) ...[
                      const SizedBox(width: 5),
                      RelicBadgeWidget(tier: myRelic, size: 16),
                    ],
                  ],
                ),
                Row(
                  children: [
                    Text(
                      side == Side.white ? 'White' : 'Black',
                      style: const TextStyle(fontSize: 10.5, color: Colors.grey),
                    ),
                    if (!isCurrentPlayer && participant != null && !participant.online) ...[
                      const SizedBox(width: 5),
                      const Text('• Reconnecting', style: TextStyle(fontSize: 10, color: AscendraColors.warning)),
                    ],
                    const SizedBox(width: 6),
                    ...captured.take(6).map(
                          (r) => PieceAssetWidget(
                            resolver: resolver,
                            armyId: capturedArmyId,
                            color: side.opposite,
                            role: r,
                            size: 12,
                          ),
                        ),
                    if (matDiff > 0) ...[
                      const SizedBox(width: 4),
                      Text('+$matDiff', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: AscendraColors.gold)),
                    ],
                  ],
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: isTurn ? AscendraColors.gold : Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(AscendraRadii.sm),
            ),
            child: Text(
              _fmt(side == Side.white ? _whiteMs : _blackMs),
              style: TextStyle(
                fontSize: 15.5,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w800,
                color: isTurn ? const Color(0xFF141006) : null,
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final myArmy = app.cosmetics.equippedPieceSetId;
    final oppArmy = app.cosmetics.opponentPieceSetId;
    final boardTheme = boot.config.themeFor(app.cosmetics.equippedBoardThemeId, highContrast: app.highContrast);
    final myRelic = RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers);

    final completed = _lastCompletedSummary;
    if (!_leavingRoute && _endedBanner != null && completed != null && _lastResultData?.isAbort != true) {
      final opponent = _mySide == Side.white ? _blackParticipant : _whiteParticipant;
      final entry = GameHistoryEntry(completed, metadata: completed.historyMetadata, playerSide: _mySide);
      return GameReplayScreen(key: ValueKey('finished-${completed.id}'),
        entry: entry, owner: _historyOwner, startAtEnd: true, initialFlipped: _flipped,
        onReview: (_) => _openCompletedReview(), onResult: _openResultModal,
        onRematch: opponent != null && opponent.id != null && _lastResultData?.isAbort != true
            ? () => unawaited(_requestRematch(opponent)) : null,
        onNewGame: () => Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) =>
          OnlineGameplayScreen(mode: widget.mode, timeControl: _activeTc))),
      );
    }

    // Public matchmaking gets a dedicated lobby without game controls or
    // placeholder opponent identity. Keep private room code/copy flow intact.
    if (_matchId == null && widget.waitingRoomCode == null) {
      final api = ref.read(appStateProvider.notifier).apiClient;
      return MatchmakingWaitingScreen(
        lightSquare: boardTheme.lightSquare,
        darkSquare: boardTheme.darkSquare,
        accent: boardTheme.accentColor,
        boardBorder: boardTheme.boardBorder,
        reducedMotion: app.reducedMotion,
        connected: _connected,
        preparing: _pendingAiOfferId != null,
        unavailable: _connected && !_searching && _status.startsWith('Match unavailable'),
        connectionStatus: _status,
        playerName: app.displayName.isNotEmpty ? app.displayName : app.username,
        showCoordinates: app.showCoordinates,
        playerFlag: CountryFlagWidget(countryCode: app.countryCode, width: 17, height: 12),
        playerRating: app.ratingForTimeCategory(_activeTc.category)?.round(),
        playerAvatar: PlayerAvatarWidget(
          resolver: boot.resolver,
          armyId: app.cosmetics.avatarArmyId,
          pieceColor: app.cosmetics.avatarPieceColor,
          pieceRole: app.cosmetics.avatarPieceRole,
          frameColor: AscendraColors.gold,
          size: 36,
          avatarUrl: api.participantAvatarUrl(userId: api.authenticatedUserId, isCurrentPlayer: true),
          displayName: app.username,
        ),
        relic: RelicBadgeWidget(tier: myRelic, size: 16),
        onCancel: () {
          _roomPollTimer?.cancel();
          _searchTimer?.cancel();
          _aiAcceptanceTimeout?.cancel();
          _searching = false;
          _pendingAiOfferId = null;
          _aiFallbackOffer = null;
          _socket?.emit('matchmaking:leave');
          Navigator.pop(context);
        },
        onRetry: _connect,
      );
    }

    final topSide = _flipped ? Side.white : Side.black;
    final bottomSide = _flipped ? Side.black : Side.white;
    final topParticipant = topSide == Side.white ? _whiteParticipant : _blackParticipant;
    final bottomParticipant = bottomSide == Side.white ? _whiteParticipant : _blackParticipant;

    return PopScope(
      canPop: _endedBanner != null || _matchId == null || _waitingForPlayers,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) {
          _leavingRoute = true;
          _stopReadinessRecovery();
          return;
        }
        if (!mounted || _leavingRoute) return;
        await _confirmResign();
      },
      child: Scaffold(
      appBar: AppBar(
        toolbarHeight: OnlineMatchGeometry.headerHeight,
        title: Text(
          '${(_serverMatchMode == 'ranked_online' || (_serverMatchMode == null && widget.mode == 'ranked')) ? 'Ranked' : 'Casual'} • ${_activeTc.label}',
          style: const TextStyle(
            fontFamily: AscendraTypography.sansFamily,
            fontSize: 16,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.1,
          ),
        ),
        actions: [
          if (_voiceEligible)
            IconButton(
              tooltip: _showVoicePanel ? 'Hide Voice Controls' : 'Show Voice Controls',
              icon: Icon(
                _showVoicePanel ? Icons.mic : Icons.mic_off_outlined,
                size: 20,
                color: _showVoicePanel ? AscendraColors.success : null,
              ),
              onPressed: _toggleVoicePanel,
            ),
          if (_endedBanner == null && !_settlingResult)
            IconButton(
              tooltip: _chatOpen ? 'Close game chat' : 'Open game chat',
              icon: Icon(_chatOpen ? Icons.chat_bubble : Icons.chat_bubble_outline, size: 20),
              onPressed: _connected && !_waitingForPlayers
                  ? () => unawaited(_openGameChat()) : null,
            ),
          if (_endedBanner == null)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Icon(
                _connected ? Icons.wifi : Icons.wifi_off,
                color: _connected ? AscendraColors.success : AscendraColors.warning,
                size: 20,
              ),
            ),
          if (_endedBanner == null && !_settlingResult)
            IconButton(tooltip: 'Game settings', icon: const Icon(Icons.more_vert, size: 20),
              onPressed: () => unawaited(_openOnlineOptions())),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (_opponentDiscSeconds != null && _endedBanner == null)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AscendraColors.gold.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AscendraColors.gold.withValues(alpha: 0.5)),
                ),
                child: Text(
                  'Opponent disconnected — ${_opponentDiscSeconds! > 0 ? "${_opponentDiscSeconds}s grace remaining" : "adjudicating..."}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
              ),
              if ((_matchId != null && !_connected && !_waitingForPlayers) || _endedBanner != null || _settlingResult)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (_waitingForPlayers && _endedBanner == null) ...[
                      ChessWaitingSkeleton(compact: true, reducedMotion: app.reducedMotion),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _status,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _endedBanner != null ? AscendraColors.gold : Colors.grey.shade300,
                          ),
                        ),
                      ),
                    ),
                    if (_settlingResult) ...[
                      const SizedBox(width: 8),
                      const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                    ],
                  ],
                ),
              ),
            if (_matchId == null)
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.waitingRoomCode == null || _searching)
                        ChessWaitingSkeleton(reducedMotion: app.reducedMotion),
                      const SizedBox(height: 16),
                      if (widget.waitingRoomCode != null) ...[
                        SelectableText(
                          widget.waitingRoomCode!,
                          style: const TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 4,
                            color: AscendraColors.gold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text('Share this code with your friend to start the 1v1 match.'),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.copy, size: 18),
                          label: const Text('Copy Room Code'),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: widget.waitingRoomCode!));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('Copied room code ${widget.waitingRoomCode!}')),
                            );
                          },
                        ),
                      ] else ...[
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            _pendingAiOfferId != null ? 'Opponent found' :
                              _connected ? 'Finding an opponent' : 'Connecting to game server',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text('${widget.timeControl.label} · ${widget.timeControl.category.name} · ${widget.mode}',
                          textAlign: TextAlign.center),
                        const SizedBox(height: 6),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Text(
                            _pendingAiOfferId != null ? 'Getting your game ready…' :
                              !_connected ? _status :
                              _searchSeconds > 20 ? 'Still searching. You can cancel anytime.' :
                              'Searching for a suitable match…',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      if (!_connected && _endedBanner == null) ...[
                        ElevatedButton.icon(
                          icon: const Icon(Icons.refresh, size: 18),
                          label: const Text('Retry Connection'),
                          onPressed: _connect,
                        ),
                        const SizedBox(height: 8),
                      ],
                      OutlinedButton(
                        onPressed: () {
                          _roomPollTimer?.cancel();
                          _searchTimer?.cancel();
                          _aiAcceptanceTimeout?.cancel();
                          _searching = false;
                          _pendingAiOfferId = null;
                          _aiFallbackOffer = null;
                          if (widget.waitingRoomCode == null) _socket?.emit('matchmaking:leave');
                          Navigator.pop(context);
                        },
                        child: const Text('Cancel'),
                      ),
                    ],
                    ),
                  ),
                ),
              )
            else ...[
              if (_waitingForPlayers && _endedBanner == null)
                SizedBox(
                  height: OnlineMatchGeometry.stripHeight,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ChessWaitingSkeleton(compact: true, reducedMotion: app.reducedMotion),
                      const SizedBox(width: 8),
                      Flexible(child: Text(_status, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                    ],
                  ),
                ),
              _buildPlayerBar(
                side: topSide,
                isCurrentPlayer: topSide == _mySide,
                participant: topParticipant,
                app: app,
                resolver: boot.resolver,
                boardTheme: boardTheme,
                myRelic: myRelic,
                myArmy: myArmy,
                oppArmy: oppArmy,
              ),
              Expanded(
                child: Center(
                  child: Padding(
                    padding: EdgeInsets.zero,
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
                        final visualGame = _currentInspection ?? _pendingVisualGame ?? _game;
                        return ChessBoardWidget(
                          board: visualGame.board,
                          sideToMove: visualGame.turn,
                          resolver: boot.resolver,
                          whiteArmyId: _mySide == Side.white ? myArmy : oppArmy,
                          blackArmyId: _mySide == Side.black ? myArmy : oppArmy,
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
                          interactive: _currentInspection == null && _canInteract && _game.turn == _mySide,
                          allowPremove: _currentInspection == null && _canInteract && _game.turn != _mySide,
                          premoveBoard: _currentInspection == null && _premoves.isNotEmpty ? _premoves.projected(_game.board, _mySide) : null,
                          premoveSquares: {if (_currentInspection == null) for (final move in _premoves.moves) ...[move.from,move.to]},
                          premoveDepths: {
                            for (int i = 0; _currentInspection == null && i < _premoves.moves.length; i++) ...{
                              _premoves.moves[i].from: i, _premoves.moves[i].to: i,
                            },
                          },
                          latestPremoveTo: _currentInspection == null && _premoves.isNotEmpty ? _premoves.moves.last.to : null,
                          onPremove: _queuePremove,
                          onCancelPremove: () => setState(_premoves.clear),
                          lastFrom: visualGame.lastMove?.from,
                          lastTo: visualGame.lastMove?.to,
                          checkedKingSquare: visualGame.checkedKingSquare,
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
                          onMove: _onMove,
                        );
                      }

                      final v = _voice;
                      return v == null
                          ? buildBoard()
                          : ListenableBuilder(listenable: v, builder: (_, _) => buildBoard());
                    }(),
                  ),
                ),
              ),
              _buildPlayerBar(
                side: bottomSide,
                isCurrentPlayer: bottomSide == _mySide,
                participant: bottomParticipant,
                app: app,
                resolver: boot.resolver,
                boardTheme: boardTheme,
                myRelic: myRelic,
                myArmy: myArmy,
                oppArmy: oppArmy,
              ),
              if (!_waitingForPlayers && !_settlingResult && _endedBanner == null)
                MoveTimelineNavigator(
                  moves: _game.moves, labelAt: _game.moveLabelAt,
                  activePly: (_currentInspection ?? _game).moves.length,
                  reducedMotion: app.reducedMotion,
                  onSelectPly: (ply) {
                    if (_currentInspection == null && ply < _game.moves.length) {
                      _voice?.deactivateSession();
                    }
                    setState(() {
                      _inspectionMatchId = _matchId;
                      _inspection = ply >= _game.moves.length ? null : _game.copyAtPly(ply);
                    });
                  },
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
              if (_drawClaimReason != null && _endedBanner == null && !_settlingResult &&
                  _identityConfirmed && !_waitingForPlayers && _game.turn == _mySide)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.handshake_outlined, size: 17),
                    onPressed: _socket?.connected == true ? _claimRuleDraw : null,
                    label: Text(_drawClaimReason == 'threefold_repetition'
                        ? 'Claim draw · repetition' : 'Claim draw · 50 moves'),
                  ),
                ),
              if (_drawOfferedByOpponent && _endedBanner == null && !_settlingResult)
                Container(
                  margin: const EdgeInsets.fromLTRB(14, 2, 14, 4),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: AscendraColors.gold.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AscendraColors.gold.withValues(alpha: 0.55)),
                  ),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Opponent offered a draw',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                        ),
                      ),
                      TextButton(onPressed: _declineDraw, child: const Text('Decline')),
                      const SizedBox(width: 4),
                      ElevatedButton(onPressed: _acceptDraw, child: const Text('Accept')),
                    ],
                  ),
                ),
              SizedBox(
                height: OnlineMatchGeometry.footerHeight(context),
                child: Padding(
                padding: OnlineMatchGeometry.footerPadding,
                child: _endedBanner != null || _settlingResult
                    ? PostGameActions(
                        onOptions: _lastResultData == null ? null : _openResultModal,
                        onReview: _lastCompletedSummary?.uciMoves.isNotEmpty == true ? _openCompletedReview : null,
                        onAnalysis: _lastCompletedSummary?.uciMoves.isNotEmpty == true ? _openCompletedAnalysis : null,
                      )
                    : Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        if (_premoves.isNotEmpty)
                          IconButton(tooltip: 'Clear premoves', icon: const Icon(Icons.close, size: 16),
                            onPressed: () => setState(_premoves.clear)),
                      ],
                    ),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.handshake_outlined, size: 17),
                          label: Text(_drawRequestPending ? 'Sending…' : _drawOfferedByMe ? 'Sent' : 'Draw'),
                          onPressed: _canInteract && !_drawRequestPending && !_drawOfferedByMe && !_drawOfferedByOpponent
                              ? _offerDraw
                              : null,
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.flag_outlined, color: AscendraColors.danger, size: 18),
                          label: Text(
                            _resignInFlight
                                ? 'Ending...'
                                : (_game.moves.length < 2 ? 'Abort' : 'Resign'),
                            style: const TextStyle(color: AscendraColors.danger),
                          ),
                          onPressed: _endedBanner == null && !_resignInFlight && !_settlingResult ? _confirmResign : null,
                        ),
                      ],
                    ),
                  ],
                ),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
    );
  }
}

/// Owns its [TextEditingController] so disposal runs strictly after the modal
/// bottom sheet exit animation completes (avoids mid-animation build crashes).
class _MatchChatSheet extends StatefulWidget {
  final foundation.ValueListenable<List<String>> messages;
  final void Function(String text, void Function(bool ok, String? error) done) onSend;

  const _MatchChatSheet({required this.messages, required this.onSend});

  @override
  State<_MatchChatSheet> createState() => _MatchChatSheetState();
}

class _MatchChatSheetState extends State<_MatchChatSheet> {
  final _controller = TextEditingController();
  String? _error;
  bool _sending = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    widget.onSend(text, (ok, error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = error;
      });
      if (ok) _controller.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(child: Text('Game chat', style: Theme.of(context).textTheme.titleLarge)),
              IconButton(tooltip: 'Close game chat', icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context)),
            ]),
            const SizedBox(height: 10),
            SizedBox(
              height: 180,
              child: ValueListenableBuilder<List<String>>(
                valueListenable: widget.messages,
                builder: (_, messages, _) => messages.isEmpty
                    ? const Center(child: Text('No messages yet.'))
                    : ListView(
                        children: messages
                            .map((m) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text(m)))
                            .toList(),
                      ),
              ),
            ),
            if (_error != null) Text(_error!, style: const TextStyle(color: AscendraColors.danger)),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    maxLength: 240,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _submit(),
                    decoration: const InputDecoration(hintText: 'Message opponent'),
                  ),
                ),
                IconButton(
                  tooltip: 'Send message',
                  icon: const Icon(Icons.send),
                  onPressed: _sending ? null : _submit,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
