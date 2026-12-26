import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../core/audio/sound_haptics_service.dart';
import '../../core/theme/app_theme.dart';
import '../../data/network/api_client.dart';
import '../../domain/analysis/game_review_service.dart';
import '../../domain/chess/chess_game_controller.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/models/country_catalog.dart';
import '../../domain/services/ai_fallback_offer.dart';
import '../../domain/relics/relic_system.dart';
import '../../domain/updates/app_update_service.dart';
import '../../domain/voice/voice_move_resolver.dart';
import '../../domain/voice/voice_preferences.dart';
import '../../domain/voice/voice_session_controller.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/chess_board_widget.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../shared/widgets/move_strip_widget.dart';
import '../../shared/widgets/piece_asset_widget.dart';
import '../../shared/widgets/post_game_result_modal.dart';
import '../../state/app_state.dart';
import '../gameplay/gameplay_screen.dart';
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
  final int rating;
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
    this.rating = 1200,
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
      rating: (raw['rating'] as num?)?.round() ?? 1200,
      avatarVersion: (raw['avatarVersion'] as num?)?.toInt() ?? 0,
      avatarUrl: raw['avatarUrl']?.toString(),
      isAi: raw['isAi'] == true,
      online: raw['online'] != false,
    );
  }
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
  io.Socket? _socket;
  ChessGameController _game = ChessGameController(allowUndo: false, allowHints: false);
  String? _matchId;
  Side _mySide = Side.white;
  String? _whiteUserId;
  String? _blackUserId;
  bool _identityConfirmed = false;
  int _lastRevision = 0;
  late TimeControlPreset _activeTc;
  String _status = 'Connecting to server (free tier may take 30–50s to wake)...';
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
  bool _drawOfferedByMe = false;
  bool _drawOfferedByOpponent = false;
  bool _resignInFlight = false;
  bool _waitingForPlayers = false;
  String? _readySentForMatchId;
  int? _opponentDiscSeconds;
  Timer? _discTimer;
  String? _endedBanner;
  PostGameResultData? _lastResultData;
  StoredMatchSummary? _lastCompletedSummary;
  MatchParticipant? _whiteParticipant;
  MatchParticipant? _blackParticipant;
  double? _ratingDeltaWhite;
  double? _ratingDeltaBlack;
  Square? _premoveFrom;
  Square? _premoveTo;
  Role? _premovePromo;
  int _xpAwardedMe = 0;
  int _apAwardedMe = 0;
  String? _matchOpeningName;
  bool _humanOnly = false;
  int _searchSeconds = 0;
  int _searchRange = 150;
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
    WidgetsBinding.instance.addObserver(this);
    AppUpdateService.setActiveGame(true);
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
      final saved = await ref.read(bootstrapProvider).prefs.getHumanOnly();
      if (!mounted) return;
      setState(() => _humanOnly = saved);
      await _connect();
    });
    // Phase 3: NEVER auto-initialize or activate Voice Chess on match start!
  }

  void _applyDrawOfferSnapshot(Map data) {
    if (!data.containsKey('drawOfferedBy')) return;
    final offeredBy = data['drawOfferedBy']?.toString();
    final me = ref.read(appStateProvider.notifier).apiClient.authenticatedUserId;
    _drawOfferedByMe = offeredBy != null && me != null && offeredBy == me;
    _drawOfferedByOpponent = offeredBy != null && me != null && offeredBy != me;
  }

  /// Derives authoritative player color strictly from server whitePlayerId/blackPlayerId
  /// compared against the authenticated JWT `sub`. Never falls back to White!
  void _syncIdentityAndTimeControl(Map matchMap) {
    final initSec = (matchMap['initialSeconds'] as num?)?.toInt();
    final incSec = (matchMap['incrementSeconds'] as num?)?.toInt();
    final tcLabel = matchMap['timeControlLabel']?.toString();
    if (initSec != null && initSec >= 0) {
      final cat = initSec <= 120
          ? TimeCategory.bullet
          : initSec <= 300
              ? TimeCategory.blitz
              : initSec <= 900
                  ? TimeCategory.rapid
                  : TimeCategory.classical;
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
      if (_showVoicePanel && mounted) setState(() => _showVoicePanel = false);
    } else if (state == AppLifecycleState.resumed && ModalRoute.of(context)?.isCurrent == true) {
      final s = _socket;
      if (s != null && !s.connected) {
        s.connect();
      } else if (_matchId != null && _endedBanner == null) {
        s?.emit('match:join', {'matchId': _matchId});
        if (_waitingForPlayers && _identityConfirmed && _readySentForMatchId != _matchId) {
          _readySentForMatchId = _matchId;
          s?.emit('match:ready', {'matchId': _matchId, 'revision': _lastRevision});
        }
      }
    }
  }

  Future<void> _fetchMatchParticipantsIfNeeded(String matchId) async {
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.getJson('/matches/$matchId');
      if (!mounted || _matchId != matchId) return;
      setState(() {
        _applyParticipantsMap(res['participants']);
        _syncIdentityAndTimeControl(res);
        _applyDrawOfferSnapshot(res);
        _clockElapsed..reset()..start();
        if (res['whiteTimeMs'] is num) _whiteMs = (res['whiteTimeMs'] as num).toInt();
        if (res['blackTimeMs'] is num) _blackMs = (res['blackTimeMs'] as num).toInt();
      });
      if (_identityConfirmed && res['status'] == 'waiting_for_players' && _readySentForMatchId != matchId) {
        _readySentForMatchId = matchId;
        _socket?.emit('match:ready', {'matchId': matchId, 'revision': _lastRevision});
      }
      if (res['status'] != 'active' && res['status'] != 'waiting_for_players' && _endedBanner == null && res['outcome'] != null) {
        _handleMatchEnded(res);
      }
    } catch (_) {}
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
          isMyTurn: () => _connected && _matchId != null && _endedBanner == null && _game.turn == _mySide,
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
    setState(() => _connected = true);
    if (_matchId != null) {
      _readySentForMatchId = null;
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
        _searchRange = 150;
        _aiFallbackOffer = null;
        _pendingAiOfferId = null;
        _aiAcceptanceTimeout?.cancel();
        _status = 'Searching for ${widget.mode} ${widget.timeControl.label} opponent...';
      });
      _searchTimer?.cancel();
      _searchTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || !_searching) return;
        setState(() {
          _searchSeconds += 1;
          _searchRange = 150 + _searchSeconds * 15;
        });
      });
      sock.emit('matchmaking:join', {
        'mode': widget.mode,
        'timeCategory': widget.timeControl.category.name,
        'timeControlLabel': widget.timeControl.label,
        'initialSeconds': widget.timeControl.initialSeconds,
        'incrementSeconds': widget.timeControl.incrementSeconds,
        'humanOnly': _humanOnly,
      });
    }
  }

  void _acceptAiOffer() {
    final offer = _aiFallbackOffer;
    final socket = _socket;
    if (offer == null || socket == null || !socket.connected || _humanOnly || _pendingAiOfferId != null) return;
    final id = offer['offerId'] as String;
    setState(() {
      _pendingAiOfferId = id;
      _status = 'Confirming AI opponent…';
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
          _status = 'AI offer expired — still searching for humans.';
        });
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

  void _declineAiOffer() {
    final offer = _aiFallbackOffer;
    if (offer == null || _pendingAiOfferId != null) return;
    _socket?.emit('matchmaking:decline_ai', {
      'offerId': offer['offerId'], 'aiIdentityId': offer['id'],
    });
    setState(() {
      _aiFallbackOffer = null;
      _status = 'Continuing human search • ${widget.mode} ${widget.timeControl.label}';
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

    _bind(sock, 'connect', (_) => _onSocketConnected(sock));

    _bind(sock, 'connect_error', (err) {
      if (!mounted) return;
      final redacted = AscendraApiClient.redactForLog(err);
      final isAuth = AscendraApiClient.isAuthRejectionMessage(redacted);
      debugPrint('[Realtime][Match] connect_error authRejected=$isAuth err=$redacted');
      setState(() {
        _connected = false;
        _queueDispatchedForConnection = false;
        if (_endedBanner == null) {
          _status = isAuth
              ? 'Session expired — please sign in again from Profile.'
              : 'Connection error — reconnecting ($redacted)...';
        }
      });
    });

    _bindManager(sock, 'reconnect_attempt', (attempt) {
      if (!mounted) return;
      setState(() {
        if (_endedBanner == null) _status = 'Reconnecting to server (attempt $attempt)...';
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
        _premoveFrom = null;
        _premoveTo = null;
        _premovePromo = null;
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
      if (!mounted || !_searching || _humanOnly || _matchId != null || _pendingAiOfferId != null) return;
      final offer = parseAiFallbackOffer(data, widget.mode, widget.timeControl);
      if (offer != null) setState(() => _aiFallbackOffer = offer);
    });

    _bind(sock, 'matchmaking:ai_matched', (data) {
      if (!mounted || _matchId != null || _humanOnly || _pendingAiOfferId == null) return;
      final ai = parseAiFallbackOffer(data, widget.mode, widget.timeControl);
      if (ai == null || ai['offerId'] != _pendingAiOfferId ||
          ai['id'] != _aiFallbackOffer?['id']) { return; }
      _searchTimer?.cancel();
      _aiAcceptanceTimeout?.cancel();
      setState(() {
        _searching = false;
        _pendingAiOfferId = null;
        _aiFallbackOffer = null;
      });
      final botCatalog = ref.read(bootstrapProvider).config.bots;
      final targetElo = (ai['calibratedStrengthElo'] as num?)?.round() ?? 1200;
      BotEntry closest = botCatalog.first;
      int bestDiff = 999999;
      for (final b in botCatalog) {
        final d = (b.targetElo - targetElo).abs();
        if (d < bestDiff) {
          bestDiff = d;
          closest = b;
        }
      }
      final playerColor = data['color'] == 'black' ? Side.black : Side.white;
      final matchedTime = widget.timeControl; // Offer parser verified exact server mode/time.
      final onlineMode = widget.mode;
      AppUpdateService.setActiveGame(false);
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => GameplayScreen(
            config: GameplayConfig(
              mode: GameModeType.botPractice,
              bot: BotEntry.forOnlineAi(ai, closest),
              onlineAiOpponent: ai,
              onlineNewGameBuilder: (_) => OnlineGameplayScreen(mode: onlineMode, timeControl: matchedTime),
              timeControl: matchedTime,
              playerSide: playerColor,
              forcePracticeOnly: true,
            ),
          ),
        ),
      );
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
      if (!mounted || data is! Map) return;
      final sid = data['id']?.toString();
      if (_matchId != null && sid != null && sid != _matchId) return;
      final rev = (data['revision'] as num?)?.toInt() ?? 0;
      if (rev > _lastRevision) _lastRevision = rev;
      setState(() {
        _applyParticipantsMap(data['participants']);
        _syncIdentityAndTimeControl(data);
        _applyDrawOfferSnapshot(data);
        _waitingForPlayers = false;
        _opponentDiscSeconds = null;
        _whiteMs = (data['whiteTimeMs'] as num?)?.toInt() ?? _whiteMs;
        _blackMs = (data['blackTimeMs'] as num?)?.toInt() ?? _blackMs;
        _clockElapsed..reset()..start();
        _matchStartedAt ??= DateTime.now();
        _status = 'Match live — ${_mySide == Side.white ? "White" : "Black"}';
      });
      _startClock();
      _voice?.onTurnChanged();
    });

    _bind(sock, 'match:aborted', (data) {
      if (!mounted || data is! Map) return;
      final aid = data['matchId']?.toString();
      if (_matchId != null && aid != null && aid != _matchId) return;
      _clockTimer?.cancel();
      _discTimer?.cancel();
      _resignFallbackTimer?.cancel();
      _roomPollTimer?.cancel();
      _searchTimer?.cancel();
      final msg = data['abortWarning']?.toString() ??
          'Game aborted before both players moved. No ratings or history saved.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      Navigator.of(context).maybePop();
    });

    _bind(sock, 'match:opponent_disconnected', (data) {
      if (!mounted || data is! Map) return;
      if (_matchId != null && data['matchId']?.toString() != _matchId) return;
      final deadlineMs = (data['deadlineMs'] as num?)?.toInt();
      final secs = deadlineMs != null
          ? ((deadlineMs - DateTime.now().millisecondsSinceEpoch) / 1000).ceil().clamp(1, 120)
          : ((data['graceSeconds'] as num?)?.toInt() ?? 20);
      final discUser = data['userId']?.toString();
      final opp = _mySide == Side.white ? _blackParticipant : _whiteParticipant;
      if (discUser != null && opp?.id != null && discUser != opp!.id) return;
      _discTimer?.cancel();
      setState(() => _opponentDiscSeconds = secs);
      _discTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted || _opponentDiscSeconds == null || _opponentDiscSeconds! <= 0) {
          t.cancel();
          return;
        }
        setState(() => _opponentDiscSeconds = _opponentDiscSeconds! - 1);
      });
    });

    _bind(sock, 'match:opponent_reconnected', (data) {
      if (!mounted || data is! Map) return;
      if (_matchId != null && data['matchId']?.toString() != _matchId) return;
      _discTimer?.cancel();
      setState(() => _opponentDiscSeconds = null);
    });

    _bind(sock, 'match:state', (data) {
      if (!mounted || data is! Map) return;
      try {
        final stateMatchId = data['id']?.toString();
        if (_matchId != null && stateMatchId != null && stateMatchId != _matchId) return;
        final rev = (data['revision'] as num?)?.toInt() ?? 0;
        if (rev > 0 && rev < _lastRevision && data['status'] != 'completed' && data['status'] != 'aborted') {
          return;
        }
        if (rev > _lastRevision) _lastRevision = rev;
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
          final waiting = data['status'] == 'waiting_for_players';
          setState(() {
            _game = rebuilt;
            _lastProcessedPly = rebuilt.moves.length;
            _whiteMs = (data['whiteTimeMs'] as num?)?.toInt() ?? _whiteMs;
            _blackMs = (data['blackTimeMs'] as num?)?.toInt() ?? _blackMs;
            _timeoutClaimSent = false;
            _waitingForPlayers = waiting;
            _applyDrawOfferSnapshot(data);
            if (!waiting) {
              _clockElapsed..reset()..start();
              _matchStartedAt ??= DateTime.now();
            }
            if (waiting) {
              _status = 'Waiting for opponent to join — clocks paused';
            } else if (data['status'] == 'active') {
              _status = 'Match live — ${_mySide == Side.white ? "White" : "Black"}';
            }
          });
          if (waiting && _matchId != null && _identityConfirmed && _readySentForMatchId != _matchId) {
            _readySentForMatchId = _matchId;
            sock.emit('match:ready', {'matchId': _matchId, 'revision': _lastRevision});
          } else if (data['status'] != null && data['status'] != 'active' && data['outcome'] != null) {
            _handleMatchEnded(data);
          } else {
            _startClock();
            _voice?.onTurnChanged();
          }
        }
      } catch (e) {
        if (!mounted) return;
        setState(() => _status = 'Sync recovered — tapping reconnect refreshes position.');
      }
    });

    _bind(sock, 'match:moved', (data) {
      if (!mounted || data is! Map) return;
      try {
        final match = data['match'];
        if (match is! Map) return;
        final moveMatchId = match['id']?.toString();
        if (_matchId != null && moveMatchId != null && moveMatchId != _matchId) return;
        final fen = match['currentFen']?.toString();
        if (fen == null || fen.isEmpty) return;

        final serverMoves = match['moves'];
        final serverPly = (match['ply'] as num?)?.toInt() ??
            (serverMoves is List ? serverMoves.length : _game.moves.length + 1);
        // Deduplicate repeated socket events so clocks/sounds/board never double-fire.
        if (serverPly > 0 && serverPly <= _lastProcessedPly && _game.fen == fen) {
          return;
        }

        _applyParticipantsMap(data['participants'] ?? match['participants']);
        final prevBoard = _game.board;
        final prevSide = _game.turn;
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

        // Build next game state immutably so a rejected/desynced event never corrupts `_game`.
        final candidate = _rebuildGameFromPayload(
          initialFen: match['initialFen']?.toString() ?? _game.initialFen,
          currentFen: fen,
          rawMoves: serverMoves,
        );

        setState(() {
          _game = candidate;
          _lastProcessedPly = serverPly > 0 ? serverPly : candidate.moves.length;
          _whiteMs = (match['whiteTimeMs'] as num?)?.toInt() ?? _whiteMs;
          _blackMs = (match['blackTimeMs'] as num?)?.toInt() ?? _blackMs;
          _timeoutClaimSent = false;
          _applyDrawOfferSnapshot(match);
          _clockElapsed..reset()..start();
          _matchStartedAt ??= DateTime.now();
          if (match['openingName'] != null) {
            _matchOpeningName = match['openingName']?.toString();
          }
        });

        // Phase 10: Execute queued single premove immediately once opponent move confirms our turn.
        if (_endedBanner == null && _game.turn == _mySide && _premoveFrom != null && _premoveTo != null) {
          final pFrom = _premoveFrom!;
          final pTo = _premoveTo!;
          final pPromo = _premovePromo;
          setState(() {
            _premoveFrom = null;
            _premoveTo = null;
            _premovePromo = null;
          });
          if (_game.legalDestinationsFrom(pFrom).contains(pTo)) {
            _onMove(pFrom, pTo, _game.isPromotionMove(pFrom, pTo) ? (pPromo ?? Role.queen) : null);
          }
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
        setState(() => _status = 'Syncing board state from server...');
        if (_matchId != null) _socket?.emit('match:join', {'matchId': _matchId});
      }
    });

    _bind(sock, 'match:draw_offered', (data) {
      if (!mounted || data is! Map) return;
      if (_matchId != null && data['matchId']?.toString() != _matchId) return;
      if (!_drawOfferedByMe) {
        setState(() => _drawOfferedByOpponent = true);
      }
    });

    _bind(sock, 'match:draw_declined', (data) {
      if (!mounted || data is! Map) return;
      if (_matchId != null && data['matchId']?.toString() != _matchId) return;
      final wasMine = _drawOfferedByMe;
      setState(() {
        _drawOfferedByMe = false;
        _drawOfferedByOpponent = false;
      });
      if (wasMine) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Draw offer declined.')),
        );
      }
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
          _status = 'AI offer expired or unavailable — still looking for humans.';
        });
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

  void _handleMatchEnded(Map data) {
    final endedMatchId = data['id']?.toString();
    if (_matchId != null && endedMatchId != null && endedMatchId != _matchId) return;
    if (_endedBanner != null) return; // Idempotent: prevent double modal / double sounds.

    _resignFallbackTimer?.cancel();
    _clockTimer?.cancel();
    _discTimer?.cancel();
    _roomPollTimer?.cancel();
    _searchTimer?.cancel();
    _resignInFlight = false;
    _applyParticipantsMap(data['participants']);

    final fen = data['currentFen']?.toString();
    final serverMoves = data['moves'];
    if (fen != null && fen.isNotEmpty) {
      _game = _rebuildGameFromPayload(
        initialFen: data['initialFen']?.toString() ?? _game.initialFen,
        currentFen: fen,
        rawMoves: serverMoves,
      );
    }

    final outcome = data['outcome']?.toString() ?? 'draw';
    final reason = data['terminationReason']?.toString() ?? 'completed';
    final isDraw = outcome.contains('draw') || outcome == '1/2-1/2';
    final whiteWon = outcome == 'white_win' || outcome == '1-0';
    final myWin = (_mySide == Side.white && whiteWon) || (_mySide == Side.black && outcome == 'black_win');
    final score = isDraw ? '1/2-1/2' : (whiteWon ? '1-0' : '0-1');

    _ratingDeltaWhite = (data['ratingDeltaWhite'] as num?)?.toDouble();
    _ratingDeltaBlack = (data['ratingDeltaBlack'] as num?)?.toDouble();
    _xpAwardedMe = ((_mySide == Side.white ? data['xpAwardedWhite'] : data['xpAwardedBlack']) as num?)?.toInt() ?? 0;
    _apAwardedMe = ((_mySide == Side.white ? data['apAwardedWhite'] : data['apAwardedBlack']) as num?)?.toInt() ?? 0;

    if (_matchId != null) {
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
    final whiteAvUrl = _whiteParticipant?.isAi == true
        ? null
        : (api.resolveAbsoluteUrl(_whiteParticipant?.avatarUrl) ??
            api.avatarUrlForUser(_whiteParticipant?.id, _whiteParticipant?.avatarVersion));
    final blackAvUrl = _blackParticipant?.isAi == true
        ? null
        : (api.resolveAbsoluteUrl(_blackParticipant?.avatarUrl) ??
            api.avatarUrlForUser(_blackParticipant?.id, _blackParticipant?.avatarVersion));
    final wBefore = (data['whiteRatingBefore'] as num?)?.round();
    final wAfter = (data['whiteRatingAfter'] as num?)?.round();
    final bBefore = (data['blackRatingBefore'] as num?)?.round();
    final bAfter = (data['blackRatingAfter'] as num?)?.round();
    final myBefore = _mySide == Side.white ? wBefore : bBefore;
    final myAfter = _mySide == Side.white ? wAfter : bAfter;
    final myDelta = _mySide == Side.white ? _ratingDeltaWhite : _ratingDeltaBlack;
    final ratingLabel = myDelta != null
        ? (myBefore != null && myAfter != null
            ? '$myBefore → $myAfter (${myDelta.round() == 0 ? "Unchanged" : (myDelta > 0 ? "+${myDelta.round()}" : "−${myDelta.round().abs()}")})'
            : '${myDelta >= 0 ? "+" : "−"}${myDelta.round().abs()}')
        : (widget.mode == 'casual' ? 'Casual (Unrated)' : null);
    final rewardSummary = (_xpAwardedMe > 0 || _apAwardedMe > 0)
        ? '+$_xpAwardedMe XP • +$_apAwardedMe AP'
        : null;
    final durationSec = (data['durationSeconds'] as num?)?.toInt() ??
        (_matchStartedAt != null ? DateTime.now().difference(_matchStartedAt!).inSeconds : 0);
    final durationText = durationSec > 0 ? '${durationSec ~/ 60}m ${durationSec % 60}s' : null;
    final pgn = (data['pgn']?.toString().isNotEmpty == true)
        ? data['pgn'].toString()
        : _game.exportPgn(whiteName: whiteName, blackName: blackName);
    final opening = _matchOpeningName ??
        data['openingName']?.toString() ??
        GameReviewService.identifyOpening(_game.uciMoves);
    final friendlyReason = formatTerminationReason(reason, isDraw: isDraw, isWin: myWin);

    final resultData = PostGameResultData(
      title: isDraw ? 'Draw' : (myWin ? 'Victory!' : 'Defeat'),
      score: score,
      terminationReason: friendlyReason,
      matchClassification: widget.mode == 'ranked' ? 'Rated • ${_activeTc.label}' : 'Casual • ${_activeTc.label}',
      whiteName: whiteName,
      blackName: blackName,
      whiteFlag: whiteFlag,
      blackFlag: blackFlag,
      whiteCountryCode: whiteCode,
      blackCountryCode: blackCode,
      whiteAvatarUrl: whiteAvUrl,
      blackAvatarUrl: blackAvUrl,
      whiteRatingText: wAfter != null
          ? '$wAfter'
          : (_whiteParticipant?.rating != null ? '${_whiteParticipant!.rating}' : null),
      blackRatingText: bAfter != null
          ? '$bAfter'
          : (_blackParticipant?.rating != null ? '${_blackParticipant!.rating}' : null),
      opponentIsAi: (_mySide == Side.white ? _blackParticipant?.isAi : _whiteParticipant?.isAi) ?? false,
      isVictory: myWin,
      isDraw: isDraw,
      ratingLabel: ratingLabel,
      rewardSummary: rewardSummary,
      openingName: opening,
      totalMoves: (_game.moves.length / 2).ceil(),
      durationText: durationText,
      pgn: pgn,
    );

    final summary = StoredMatchSummary(
      id: _matchId ?? endedMatchId ?? DateTime.now().millisecondsSinceEpoch.toString(),
      mode: widget.mode == 'ranked' ? 'Ranked Online' : 'Casual Online',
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
      playedAt: DateTime.now(),
    );

    AppUpdateService.setActiveGame(false);
    setState(() {
      _drawOfferedByMe = false;
      _drawOfferedByOpponent = false;
      _premoveFrom = null;
      _premoveTo = null;
      _premovePromo = null;
      _endedBanner = '$friendlyReason ($score)';
      _status = _endedBanner!;
      _lastResultData = resultData;
      _lastCompletedSummary = summary;
    });

    unawaited(ref.read(appStateProvider.notifier).refreshServerProfile());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openResultModal();
    });
  }

  bool _requestingRematch = false;

  Future<void> _requestRematch(MatchParticipant opponent) async {
    final opponentId = opponent.id;
    if (_requestingRematch || opponentId == null || opponent.isAi || _endedBanner == null) return;
    _requestingRematch = true;
    try {
      final api = ref.read(appStateProvider.notifier).apiClient;
      await api.postJson('/friends/$opponentId/challenge', {
        'timeControlLabel': _activeTc.label,
        'initialSeconds': _activeTc.initialSeconds,
        'incrementSeconds': _activeTc.incrementSeconds,
      });
      if (!mounted) return;
      setState(() => _status = 'Casual rematch requested. Waiting for ${opponent.displayName}.');
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Rematch request pending for 30 seconds.')));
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

  void _openResultModal() {
    final resData = _lastResultData;
    final summary = _lastCompletedSummary;
    if (resData == null || summary == null) return;
    final opponent = _mySide == Side.white ? _blackParticipant : _whiteParticipant;
    showPostGameResultModal(
      context,
      data: resData,
      onGameReview: () {
        Navigator.push(context, MaterialPageRoute(builder: (_) => GameReviewScreen(match: summary)));
      },
      // Existing authenticated challenge policy permits mutual friends; no forced rematch.
      rematchLabel: 'Casual Rematch',
      onRematch: opponent != null && opponent.id != null && !opponent.isAi
          ? () => unawaited(_requestRematch(opponent))
          : null,
      onNewGame: () {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => OnlineGameplayScreen(mode: widget.mode, timeControl: widget.timeControl),
          ),
        );
      },
      onReturnHome: () => Navigator.of(context).popUntil((r) => r.isFirst),
      onViewOpponentProfile: opponent?.id == null
          ? null
          : () {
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
    );
  }

  void _startClock() {
    _clockTimer?.cancel();
    if (_waitingForPlayers || !_identityConfirmed || _activeTc.initialSeconds <= 0 || _endedBanner != null) return;
    _clockElapsed..reset()..start();
    _clockTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!mounted || _waitingForPlayers || !_identityConfirmed || _endedBanner != null || _matchId == null) return;
      final elapsed = _clockElapsed.elapsedMilliseconds;
      _clockElapsed.reset();
      bool expired = false;
      setState(() {
        if (_game.turn == Side.white) {
          _whiteMs = consumeClockMs(_whiteMs, elapsed);
          expired = _whiteMs == 0;
        } else {
          _blackMs = consumeClockMs(_blackMs, elapsed);
          expired = _blackMs == 0;
        }
      });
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
    if (_matchId == null || _endedBanner != null || !_identityConfirmed || _waitingForPlayers) return;
    if (_game.turn != _mySide) return;
    final uci = '${from.name}${to.name}${promo?.letter ?? ''}';
    _socket?.emit('match:move', {'matchId': _matchId, 'uci': uci});
  }

  void _enterMatchedState(Map data) {
    _roomPollTimer?.cancel();
    final match = data['match'] as Map?;
    final id = data['matchId']?.toString() ?? match?['id']?.toString();
    if (id == null || id.isEmpty || _matchId == id) return;
    setState(() {
      _searching = false;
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
      _whiteMs = (match?['whiteTimeMs'] as num?)?.toInt() ?? _activeTc.initialSeconds * 1000;
      _blackMs = (match?['blackTimeMs'] as num?)?.toInt() ?? _activeTc.initialSeconds * 1000;
      _drawOfferedByMe = false;
      _drawOfferedByOpponent = false;
      if (match != null) _applyDrawOfferSnapshot(match);
      _waitingForPlayers = match?['status'] == 'waiting_for_players';
      if (!_waitingForPlayers) {
        _matchStartedAt = DateTime.now();
        _status = 'Match live — you play ${_mySide == Side.white ? "White" : "Black"}';
      } else {
        _status = 'Waiting for opponent to join — clocks paused';
      }
    });
    _socket?.emit('match:join', {'matchId': id});
    if (_identityConfirmed && _waitingForPlayers && _readySentForMatchId != id) {
      _readySentForMatchId = id;
      _socket?.emit('match:ready', {'matchId': id, 'revision': _lastRevision});
    }
    if (_whiteParticipant == null || _blackParticipant == null || !_identityConfirmed) {
      unawaited(_fetchMatchParticipantsIfNeeded(id));
    }
    if (!_waitingForPlayers) _startClock();
    _voice?.onTurnChanged();
  }

  void _startWaitingRoomPoll(String code) {
    _roomPollTimer?.cancel();
    _roomPollTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (!mounted || _matchId != null) {
        _roomPollTimer?.cancel();
        return;
      }
      try {
        final res = await ref.read(appStateProvider.notifier).apiClient.getJson('/rooms/$code');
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
      } catch (_) {}
    });
  }

  void _offerDraw() {
    if (_matchId == null || _endedBanner != null || _drawOfferedByMe || _drawOfferedByOpponent) return;
    setState(() => _drawOfferedByMe = true);
    _socket?.emit('match:offer_draw', {'matchId': _matchId});
  }

  void _acceptDraw() {
    if (_matchId == null || _endedBanner != null || !_identityConfirmed || _waitingForPlayers) return;
    _socket?.emit('match:accept_draw', {'matchId': _matchId});
  }

  bool _declineDraw() {
    if (_matchId == null || _endedBanner != null || !_identityConfirmed ||
        _waitingForPlayers || !_drawOfferedByOpponent || _socket?.connected != true) {
      return false;
    }
    setState(() => _drawOfferedByOpponent = false);
    _socket?.emit('match:decline_draw', {'matchId': _matchId});
    return true;
  }

  Future<void> _confirmResign() async {
    if (_matchId == null || _endedBanner != null || _resignInFlight) return;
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
    if (confirmed != true || !mounted || _endedBanner != null) return;
    final id = _matchId!;
    setState(() => _resignInFlight = true);
    _socket?.emit('match:resign', {'matchId': id});

    // Reliable fallback: if Socket.IO doesn't deliver `match:ended` within 1.8s, resign over REST!
    _resignFallbackTimer?.cancel();
    _resignFallbackTimer = Timer(const Duration(milliseconds: 1800), () async {
      if (!mounted || _endedBanner != null || _matchId != id) return;
      try {
        final res = await ref.read(appStateProvider.notifier).apiClient.postJson('/matches/$id/resign', {});
        if (!mounted) return;
        if (res['status'] == 'aborted') {
          _clockTimer?.cancel();
          _discTimer?.cancel();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Game aborted before both players moved. No ratings or history saved.')),
          );
          Navigator.of(context).maybePop();
        } else if (_endedBanner == null) {
          _handleMatchEnded(res);
        }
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

  @override
  void dispose() {
    AppUpdateService.setActiveGame(false);
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _discTimer?.cancel();
    _roomPollTimer?.cancel();
    _searchTimer?.cancel();
    _aiAcceptanceTimeout?.cancel();
    _resignFallbackTimer?.cancel();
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
    final rating = participant?.rating ??
        (isCurrentPlayer ? (app.ratings[widget.timeControl.category.name]?.round() ?? 1200) : null);
    final isTurn = _game.turn == side && _endedBanner == null;
    final matDiff = _materialScore(side) - _materialScore(side.opposite);
    final captured = _game.capturedPiecesBy(side);
    final capturedArmyId = side == _mySide ? oppArmy : myArmy;

    final api = ref.read(appStateProvider.notifier).apiClient;
    final avatarUrl = participant?.isAi == true
        ? null
        : (api.resolveAbsoluteUrl(participant?.avatarUrl) ??
            api.avatarUrlForUser(
              participant?.id ?? (isCurrentPlayer ? api.authenticatedUserId : null),
              (participant?.avatarVersion ?? 0) > 0
                  ? participant!.avatarVersion
                  : (isCurrentPlayer ? api.cachedAvatarVersion : 0),
            ));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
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
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CountryFlagWidget(countryCode: flagCode, width: 17, height: 12),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                    ),
                    if (rating != null) ...[
                      const SizedBox(width: 5),
                      Text('($rating)', style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400)),
                    ],
                    if (participant?.isAi == true) ...[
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

    final topSide = _flipped ? Side.white : Side.black;
    final bottomSide = _flipped ? Side.black : Side.white;
    final topParticipant = topSide == Side.white ? _whiteParticipant : _blackParticipant;
    final bottomParticipant = bottomSide == Side.white ? _whiteParticipant : _blackParticipant;

    return PopScope(
      canPop: _endedBanner != null || _matchId == null || _waitingForPlayers || _activeTc.initialSeconds >= 600,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || !mounted) return;
        final nav = Navigator.of(context);
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Leave Active Match?'),
            content: const Text(
              'Games under 10 minutes cannot be resumed from Home after leaving. Your clock keeps running.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay')),
              ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Leave')),
            ],
          ),
        );
        if (leave == true && mounted) nav.pop();
      },
      child: Scaffold(
      appBar: AppBar(
        toolbarHeight: 46,
        title: Text(
          '${widget.mode == 'ranked' ? 'Ranked' : 'Casual'} • ${_activeTc.label}',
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
          PopupMenuButton<String>(
            tooltip: 'Appearance & Voice',
            icon: const Icon(Icons.more_vert, size: 20),
            onSelected: (v) {
              if (v == 'cosmetics') {
                Navigator.push(context, MaterialPageRoute(builder: (_) => const ProfileCustomizationScreen()));
              } else if (v == 'voice') {
                _openVoiceSettings();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'cosmetics', child: Text('Cosmetics Studio')),
              PopupMenuItem(value: 'voice', child: Text('Voice Chess Settings')),
            ],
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
              if (_matchId == null || _endedBanner != null || !_connected || _waitingForPlayers)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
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
                    if (_endedBanner != null && _lastResultData != null) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: _openResultModal,
                        child: const Text('View Result'),
                      ),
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
                      if (_searching) const CircularProgressIndicator(color: AscendraColors.gold),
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
                        Text(
                          _searching
                              ? 'Searching human players (${_searchSeconds}s • ±$_searchRange Elo)'
                              : 'Not queued — check account sign-in & server connection.',
                          textAlign: TextAlign.center,
                        ),
                        Text('${widget.mode} • ${widget.timeControl.label} • ${widget.timeControl.category.name}',
                          textAlign: TextAlign.center),
                        Text(widget.mode == 'ranked'
                          ? 'Human rank only against human opponents.'
                          : 'Casual human games are unrated.',
                          textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
                        if (_searching && _searchSeconds > 20)
                          const Text('Server/opponent search is taking longer than usual. You can keep waiting.',
                            textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
                        if (_searching) ...[
                          const SizedBox(height: 8),
                          FilterChip(
                            label: const Text('Human only (no AI fallback)'),
                            selected: _humanOnly,
                            onSelected: _pendingAiOfferId != null ? null : (v) {
                              unawaited(ref.read(bootstrapProvider).prefs.setHumanOnly(v));
                              setState(() {
                                _humanOnly = v;
                                if (v) _aiFallbackOffer = null;
                              });
                              _socket?.emit('matchmaking:join', {
                                'mode': widget.mode,
                                'timeCategory': widget.timeControl.category.name,
                                'timeControlLabel': widget.timeControl.label,
                                'initialSeconds': widget.timeControl.initialSeconds,
                                'incrementSeconds': widget.timeControl.incrementSeconds,
                                'humanOnly': _humanOnly,
                              });
                            },
                          ),
                        ],
                        if (_aiFallbackOffer != null && !_humanOnly) ...[
                          const SizedBox(height: 14),
                          Container(
                            margin: const EdgeInsets.symmetric(horizontal: 24),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: Theme.of(context).cardTheme.color,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: AscendraColors.mint.withValues(alpha: 0.55)),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  '${_aiFallbackOffer!['countryFlag'] ?? '🏳️'} ${_aiFallbackOffer!['displayName']} (AI)',
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                ),
                                Text(
                                  '${_aiFallbackOffer!['personality']} • Rating ${(_aiFallbackOffer!['rating'] as num?)?.round() ?? 1200} • Separate ${widget.timeControl.category.name} AI rating (no human rating/XP/AP)',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  alignment: WrapAlignment.center,
                                  children: [
                                    ElevatedButton(
                                      onPressed: _pendingAiOfferId != null ? null : _acceptAiOffer,
                                      child: Text(_pendingAiOfferId != null ? 'Confirming…' : 'Play AI Opponent'),
                                    ),
                                    OutlinedButton(
                                      onPressed: _pendingAiOfferId != null ? null : _declineAiOffer,
                                      child: const Text('Keep Waiting'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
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
              TopMoveStrip(
                moves: _game.moves,
                labelAt: _game.moveLabelAt,
                activeIndex: _game.moves.length - 1,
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
                        return ChessBoardWidget(
                          board: _game.board,
                          sideToMove: _game.turn,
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
                          interactive: _endedBanner == null && _identityConfirmed && !_waitingForPlayers && _game.turn == _mySide,
                          allowPremove: _endedBanner == null && _identityConfirmed && !_waitingForPlayers && _game.turn != _mySide,
                          premoveFrom: _premoveFrom,
                          premoveTo: _premoveTo,
                          onPremove: (from, to, promo) => setState(() {
                            _premoveFrom = from;
                            _premoveTo = to;
                            _premovePromo = promo;
                          }),
                          onCancelPremove: () => setState(() {
                            _premoveFrom = null;
                            _premoveTo = null;
                            _premovePromo = null;
                          }),
                          lastFrom: _game.lastMove?.from,
                          lastTo: _game.lastMove?.to,
                          checkedKingSquare: _game.checkedKingSquare,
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
              if (_drawOfferedByOpponent && _endedBanner == null)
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
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          tooltip: 'Flip board',
                          icon: const Icon(Icons.flip, size: 20),
                          onPressed: () => setState(() => _flipped = !_flipped),
                        ),
                        if (_premoveFrom != null && _premoveTo != null && _endedBanner == null)
                          TextButton.icon(
                            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                            icon: const Icon(Icons.close, size: 15, color: AscendraColors.warning),
                            label: Text(
                              'Premove ${_premoveFrom!.name}→${_premoveTo!.name}',
                              style: const TextStyle(fontSize: 11, color: AscendraColors.warning),
                            ),
                            onPressed: () => setState(() {
                              _premoveFrom = null;
                              _premoveTo = null;
                              _premovePromo = null;
                            }),
                          )
                        else if (_endedBanner != null && _lastResultData != null)
                          TextButton.icon(
                            icon: const Icon(Icons.emoji_events_outlined, size: 17),
                            label: const Text('Result'),
                            onPressed: _openResultModal,
                          )
                        else
                          const Text('No Hints / Undo', style: TextStyle(fontSize: 11, color: Colors.grey)),
                      ],
                    ),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.handshake_outlined, size: 17),
                          label: Text(_drawOfferedByMe ? 'Sent' : 'Draw'),
                          onPressed: _endedBanner == null && !_drawOfferedByMe && !_drawOfferedByOpponent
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
                          onPressed: _endedBanner == null && !_resignInFlight ? _confirmResign : null,
                        ),
                      ],
                    ),
                  ],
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
