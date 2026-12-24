import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../core/audio/sound_haptics_service.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/chess/chess_game_controller.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/relics/relic_system.dart';
import '../../domain/updates/app_update_service.dart';
import '../../domain/voice/voice_preferences.dart';
import '../../domain/voice/voice_session_controller.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/chess_board_widget.dart';
import '../../shared/widgets/move_strip_widget.dart';
import '../../state/app_state.dart';
import '../profile/profile_and_settings_screens.dart';
import '../voice/voice_bar_widget.dart';
import '../voice/voice_settings_screen.dart';

/// Real-time server-authoritative Online Chessboard powered by Socket.IO.
/// STRICT FAIR PLAY: Zero hints, zero undo, zero evaluation, zero coaching during active games.
class OnlineGameplayScreen extends ConsumerStatefulWidget {
  final String mode; // 'ranked' | 'casual'
  final TimeControlPreset timeControl;
  final String? existingMatchId;
  final String? assignedColor; // 'white' | 'black'
  final String? initialFen;
  final String? waitingRoomCode;

  const OnlineGameplayScreen({
    super.key,
    required this.mode,
    required this.timeControl,
    this.existingMatchId,
    this.assignedColor,
    this.initialFen,
    this.waitingRoomCode,
  });

  @override
  ConsumerState<OnlineGameplayScreen> createState() => _OnlineGameplayScreenState();
}

class _OnlineGameplayScreenState extends ConsumerState<OnlineGameplayScreen> with WidgetsBindingObserver {
  io.Socket? _socket;
  ChessGameController _game = ChessGameController(allowUndo: false, allowHints: false);
  String? _matchId;
  Side _mySide = Side.white;
  String _status = 'Connecting to server (free tier may take 30–50s to wake)...';
  bool _searching = false;
  bool _connected = false;
  int _whiteMs = 0;
  int _blackMs = 0;
  Timer? _clockTimer;
  Timer? _roomPollTimer;
  DateTime? _lastClockTickAt;
  bool _timeoutClaimSent = false;
  bool _drawOfferedByMe = false;
  bool _drawOfferedByOpponent = false;
  String? _endedBanner;
  bool _humanOnly = false;
  int _searchSeconds = 0;
  int _searchRange = 150;
  Timer? _searchTimer;
  Map<String, dynamic>? _aiFallbackOffer;
  VoiceSessionController? _voice;
  bool _creatingVoice = false;
  bool _listenWhenReady = false;
  bool _showVoicePanel = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppUpdateService.setActiveGame(true);
    _matchId = widget.existingMatchId;
    if (widget.assignedColor == 'black') _mySide = Side.black;
    if (widget.initialFen != null && widget.initialFen!.isNotEmpty) {
      _game = ChessGameController(
        initialFen: widget.initialFen,
        allowUndo: false,
        allowHints: false,
      );
    }
    _whiteMs = widget.timeControl.initialSeconds * 1000;
    _blackMs = widget.timeControl.initialSeconds * 1000;
    Future.microtask(_connect);
    if (ref.read(appStateProvider).voicePreferences.isVoiceEnabled) {
      Future.microtask(_ensureVoiceController);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _voice?.pauseForBackground();
    } else if (state == AppLifecycleState.resumed && ModalRoute.of(context)?.isCurrent == true) {
      _voice?.resumeFromBackground();
    }
  }

  Future<void> _ensureVoiceController({bool startListeningAfter = false}) async {
    if (!mounted) return;
    _listenWhenReady |= startListeningAfter;
    if (_creatingVoice) return;
    if (_voice == null) {
      _creatingVoice = true;
      final prefs = ref.read(appStateProvider).voicePreferences;
      final ctrl = await VoiceSessionController.create(
        initialPreferences: prefs,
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
          onFlipBoard: () {},
          onOfferDraw: () {
            if (_matchId != null) _socket?.emit('match:offer_draw', {'matchId': _matchId});
          },
          onAcceptDraw: () {
            if (_matchId != null) _socket?.emit('match:accept_draw', {'matchId': _matchId});
          },
          onDeclineDraw: () {
            if (_matchId != null) _socket?.emit('match:decline_draw', {'matchId': _matchId});
          },
          onResign: _resign,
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
      await voice.pauseForBackground();
    } else if (requested) {
      await voice.startListeningTurn(userInitiated: true);
    } else {
      voice.onTurnChanged();
    }
  }

  Future<void> _openVoiceSettings() async {
    await _voice?.pauseForBackground();
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const VoiceChessSettingsScreen()));
    if (!mounted) return;
    final prefs = ref.read(appStateProvider).voicePreferences;
    if (_voice == null && prefs.isVoiceEnabled) {
      await _ensureVoiceController();
    } else {
      _voice?.updatePreferences(prefs, autoStart: false);
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _voice?.resumeFromBackground();
      }
    }
  }

  Future<void> _toggleVoicePanel() async {
    if (_showVoicePanel) {
      await _voice?.stopSession();
      if (!mounted) return;
      setState(() => _showVoicePanel = false);
      return;
    }
    setState(() => _showVoicePanel = true);
    if (ref.read(appStateProvider).voicePreferences.isVoiceEnabled && _voice == null) {
      await _ensureVoiceController();
    }
  }

  Future<void> _toggleMic() async {
    final notifier = ref.read(appStateProvider.notifier);
    final prefs = ref.read(appStateProvider).voicePreferences;
    if (!prefs.isVoiceEnabled) {
      // Turning voice on from the panel mic button defaults to Tap to Speak.
      final next = prefs.copyWith(mode: VoiceMode.tapToSpeak, autoListenOnMyTurn: false);
      notifier.updateVoicePreferences(next);
      if (_voice == null) {
        await _ensureVoiceController(startListeningAfter: true);
      } else {
        _voice!.updatePreferences(next, autoStart: false);
        await _voice!.startListeningTurn(userInitiated: true);
      }
      return;
    }
    if (_voice == null) {
      await _ensureVoiceController(startListeningAfter: true);
      return;
    }
    _voice!.updatePreferences(prefs, autoStart: false);
    if (_voice!.micActive || _voice!.state == VoiceSessionState.recovering) {
      await _voice!.stopSession();
    } else {
      await _voice!.startListeningTurn(userInitiated: true);
    }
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

    final sock = await api.connectRealtime();
    if (!mounted || sock == null) return;
    _socket = sock;

    sock.onConnect((_) {
      if (!mounted) return;
      setState(() {
        _connected = true;
      });
      if (_matchId != null) {
        sock.emit('match:join', {'matchId': _matchId});
        setState(() => _status = 'Reconnected to match');
      } else if (widget.waitingRoomCode != null) {
        setState(() {
          _searching = true;
          _status = 'Room ${widget.waitingRoomCode} open — waiting for your friend...';
        });
        _startWaitingRoomPoll(widget.waitingRoomCode!);
      } else {
        setState(() {
          _searching = true;
          _searchSeconds = 0;
          _searchRange = 150;
          _aiFallbackOffer = null;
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
    });

    sock.onConnectError((err) {
      if (!mounted) return;
      setState(() {
        _connected = false;
        if (_endedBanner == null) {
          _status = 'Waking up server or reconnecting...';
        }
      });
    });

    sock.onReconnectAttempt((attempt) {
      if (!mounted) return;
      setState(() {
        if (_endedBanner == null) {
          _status = 'Reconnecting to server (attempt $attempt)...';
        }
      });
    });

    sock.onDisconnect((_) {
      if (!mounted) return;
      setState(() {
        _connected = false;
        if (_endedBanner == null) _status = 'Disconnected — attempting reconnect...';
      });
      _voice?.onTurnChanged();
    });

    sock.on('room:joined', (data) {
      if (!mounted || data is! Map) return;
      if (widget.waitingRoomCode != null &&
          data['roomCode']?.toString().toUpperCase() != widget.waitingRoomCode!.toUpperCase()) {
        return;
      }
      _enterMatchedState(data);
    });

    sock.on('matchmaking:fallback_ready', (data) {
      if (!mounted || data is! Map || _matchId != null) return;
      final ai = data['aiOpponent'];
      if (ai is Map) {
        setState(() {
          _aiFallbackOffer = Map<String, dynamic>.from(ai);
        });
      }
    });

    sock.on('matchmaking:ai_matched', (data) {
      if (!mounted || data is! Map) return;
      _searchTimer?.cancel();
      final ai = data['aiOpponent'] as Map?;
      setState(() {
        _searching = false;
        _aiFallbackOffer = null;
        _status = 'Matched with AI opponent: ${ai?['displayName'] ?? 'AI'} (AI Practice Rating)';
      });
      if (ai != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'AI Opponent ready: ${ai['countryFlag'] ?? ''} ${ai['displayName']} (${ai['personality']}).',
            ),
          ),
        );
      }
    });

    sock.on('matchmaking:matched', (data) {
      if (!mounted || data is! Map) return;
      _searchTimer?.cancel();
      _aiFallbackOffer = null;
      _enterMatchedState(data);
    });

    sock.on('match:state', (data) {
      if (!mounted || data is! Map) return;
      final fen = data['currentFen']?.toString();
      final serverMoves = data['moves'];
      if (fen != null) {
        final rebuilt = ChessGameController(
          initialFen: data['initialFen']?.toString(),
          allowUndo: false,
          allowHints: false,
        );
        if (serverMoves is List && serverMoves.isNotEmpty) {
          for (final item in serverMoves) {
            final uci = item is Map ? item['uci']?.toString() : item?.toString();
            if (uci != null) rebuilt.playUci(uci);
          }
        }
        final synced = (serverMoves is List && serverMoves.isNotEmpty && rebuilt.fen == fen)
            ? rebuilt
            : ChessGameController(initialFen: fen, allowUndo: false, allowHints: false);
        setState(() {
          _game = synced;
          _whiteMs = (data['whiteTimeMs'] as num?)?.toInt() ?? _whiteMs;
          _blackMs = (data['blackTimeMs'] as num?)?.toInt() ?? _blackMs;
          _timeoutClaimSent = false;
          if (data['drawOfferedBy'] == null) {
            _drawOfferedByMe = false;
            _drawOfferedByOpponent = false;
          }
          _lastClockTickAt = DateTime.now();
          _status = 'Match synced with server';
        });
        _startClock();
        _voice?.onTurnChanged();
      }
    });

    sock.on('match:moved', (data) {
      if (!mounted || data is! Map) return;
      final match = data['match'] as Map?;
      if (match == null) return;
      final fen = match['currentFen']?.toString();
      if (fen == null) return;

      final prevBoard = _game.board;
      final prevSide = _game.turn;
      final uciStr = (data['move'] is Map ? (data['move'] as Map)['uci'] : data['uci'])?.toString();
      final serverPly = (match['ply'] as num?)?.toInt() ??
          ((match['moves'] is List) ? (match['moves'] as List).length : 0);

      Role movingRole = Role.pawn;
      bool isCapture = false;
      bool isCastle = false;
      bool isPromotion = false;
      if (uciStr != null && uciStr.length >= 4) {
        try {
          final parsed = NormalMove.fromUci(uciStr.toLowerCase());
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

      ChessGameController nextGame;
      if (uciStr != null && _game.playUci(uciStr)) {
        nextGame = _game;
      } else {
        nextGame = ChessGameController(initialFen: fen, allowUndo: false, allowHints: false);
      }
      setState(() {
        _game = nextGame;
        _whiteMs = (match['whiteTimeMs'] as num?)?.toInt() ?? _whiteMs;
        _blackMs = (match['blackTimeMs'] as num?)?.toInt() ?? _blackMs;
        _timeoutClaimSent = false;
        _drawOfferedByMe = false;
        _drawOfferedByOpponent = false;
        _lastClockTickAt = DateTime.now();
      });

      if (_matchId != null && serverPly > 0) {
        final app = ref.read(appStateProvider);
        final moverArmy = prevSide == _mySide
            ? app.cosmetics.soundPackId
            : app.cosmetics.opponentPieceSetId;
        ref.read(appStateProvider.notifier).playMoveCue(
              matchId: _matchId!,
              ply: serverPly,
              armyId: moverArmy,
              movingRoleBeforeMove: movingRole,
              isCapture: isCapture,
              isCastle: isCastle,
              isPromotion: isPromotion,
              isCheck: nextGame.isCheck,
              isCheckmate: nextGame.termination == GameTermination.checkmate,
            );
        final rec = nextGame.lastMove;
        if (rec != null) {
          _voice?.announceMoveRecord(
            rec,
            isMyMove: prevSide == _mySide,
            isCheck: nextGame.isCheck,
            isCheckmate: nextGame.termination == GameTermination.checkmate,
          );
        }
        _voice?.onTurnChanged();
      }
    });

    sock.on('match:draw_offered', (data) {
      if (!mounted || data is! Map) return;
      if (_matchId != null && data['matchId']?.toString() != _matchId) return;
      if (!_drawOfferedByMe) {
        setState(() => _drawOfferedByOpponent = true);
      }
    });

    sock.on('match:draw_declined', (data) {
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

    sock.on('match:ended', (data) {
      if (!mounted || data is! Map) return;
      _clockTimer?.cancel();
      _roomPollTimer?.cancel();
      final outcome = data['outcome']?.toString() ?? 'completed';
      final reason = data['terminationReason']?.toString() ?? '';
      if (_matchId != null) {
        final isDraw = outcome.contains('draw') || outcome == '1/2-1/2';
        final myWin = (_mySide == Side.white && outcome == '1-0') ||
            (_mySide == Side.black && outcome == '0-1');
        ref.read(appStateProvider.notifier).playSound(
              isDraw
                  ? AscendraSoundEvent.draw
                  : myWin
                      ? AscendraSoundEvent.victory
                      : AscendraSoundEvent.defeat,
              dedupeKey: '$_matchId:end',
            );
      }
      _voice?.announceGameOutcome(reason.isNotEmpty ? reason : outcome);
      setState(() {
        _drawOfferedByMe = false;
        _drawOfferedByOpponent = false;
        _endedBanner = 'Game Over: $outcome ($reason)';
        _status = _endedBanner!;
      });
      // Immediately refresh verified ranked games, ratings, XP, AP & Relic tier from server.
      unawaited(ref.read(appStateProvider.notifier).refreshServerProfile());
    });

    sock.on('error', (data) {
      if (!mounted) return;
      final msg = data is Map ? data['message']?.toString() : data?.toString();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg ?? 'Server rejected action')),
      );
    });
  }

  void _startClock() {
    _clockTimer?.cancel();
    if (widget.timeControl.initialSeconds <= 0) return;
    _lastClockTickAt = DateTime.now();
    _clockTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!mounted || _endedBanner != null || _matchId == null) return;
      final now = DateTime.now();
      final elapsed = _lastClockTickAt != null
          ? now.difference(_lastClockTickAt!).inMilliseconds.clamp(0, 5000)
          : 200;
      _lastClockTickAt = now;
      bool expired = false;
      setState(() {
        if (_game.turn == Side.white) {
          _whiteMs = (_whiteMs - elapsed).clamp(0, 999999999);
          expired = _whiteMs == 0;
        } else {
          _blackMs = (_blackMs - elapsed).clamp(0, 999999999);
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
      await ref.read(appStateProvider.notifier).apiClient.postJson(
        '/matches/$id/draw',
        {'action': 'claim_timeout'},
      );
    } catch (_) {
      _socket?.emit('match:claim_timeout', {'matchId': id});
    }
  }

  void _onMove(Square from, Square to, Role? promo) {
    if (_matchId == null || _endedBanner != null) return;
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
      _mySide = data['color'] == 'black' ? Side.black : Side.white;
      final fen = data['initialFen']?.toString() ?? match?['initialFen']?.toString();
      _game = ChessGameController(initialFen: fen, allowUndo: false, allowHints: false);
      _whiteMs = (match?['whiteTimeMs'] as num?)?.toInt() ?? widget.timeControl.initialSeconds * 1000;
      _blackMs = (match?['blackTimeMs'] as num?)?.toInt() ?? widget.timeControl.initialSeconds * 1000;
      _drawOfferedByMe = false;
      _drawOfferedByOpponent = false;
      _status = 'Match live — you play ${_mySide == Side.white ? "White" : "Black"}';
    });
    _socket?.emit('match:join', {'matchId': id});
    _startClock();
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
    if (_matchId == null || _endedBanner != null) return;
    _socket?.emit('match:accept_draw', {'matchId': _matchId});
  }

  void _declineDraw() {
    if (_matchId == null || _endedBanner != null) return;
    setState(() => _drawOfferedByOpponent = false);
    _socket?.emit('match:decline_draw', {'matchId': _matchId});
  }

  void _resign() {
    if (_matchId == null || _endedBanner != null) return;
    _socket?.emit('match:resign', {'matchId': _matchId});
  }

  String _fmt(int ms) {
    if (widget.timeControl.initialSeconds <= 0) return '∞';
    final s = (ms / 1000).ceil();
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    AppUpdateService.setActiveGame(false);
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _roomPollTimer?.cancel();
    _searchTimer?.cancel();
    _voice?.dispose();
    if (_searching && widget.waitingRoomCode == null) _socket?.emit('matchmaking:leave');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final myArmy = app.cosmetics.equippedPieceSetId;
    final oppArmy = app.cosmetics.opponentPieceSetId;
    final boardTheme = boot.config.themeFor(app.cosmetics.equippedBoardThemeId, highContrast: app.highContrast);
    final myRelic = RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers);

    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.mode.toUpperCase()} • ${widget.timeControl.label}'),
        actions: [
          IconButton(
            tooltip: _showVoicePanel ? 'Hide Voice Controls' : 'Show Voice Controls',
            icon: Icon(
              _showVoicePanel ? Icons.mic : Icons.mic_none,
              size: 20,
              color: _showVoicePanel ? AscendraColors.mint : null,
            ),
            onPressed: _toggleVoicePanel,
          ),
          PopupMenuButton<String>(
            tooltip: 'Appearance & Voice',
            icon: const Icon(Icons.more_vert, size: 20),
            onSelected: (v) {
              if (v == 'cosmetics') {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ProfileCustomizationScreen()),
                );
              } else if (v == 'voice') {
                _openVoiceSettings();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'cosmetics', child: Text('Cosmetics Studio')),
              PopupMenuItem(value: 'voice', child: Text('Voice Chess Settings')),
            ],
          ),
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
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _status,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: _endedBanner != null ? AscendraColors.gold : Colors.grey.shade300,
                ),
              ),
            ),
            if (_matchId == null)
              Expanded(
                child: Center(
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
                        if (_searching) ...[
                          const SizedBox(height: 8),
                          FilterChip(
                            label: const Text('Human only (no AI fallback)'),
                            selected: _humanOnly,
                            onSelected: (v) {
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
                                  '${_aiFallbackOffer!['personality']} • Rating ${(_aiFallbackOffer!['rating'] as num?)?.round() ?? 1200} • Separate AI rating',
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
                                      onPressed: () => _socket?.emit('matchmaking:accept_ai', {
                                        'aiIdentityId': _aiFallbackOffer!['id'],
                                      }),
                                      child: const Text('Play AI Opponent'),
                                    ),
                                    OutlinedButton(
                                      onPressed: () => setState(() => _aiFallbackOffer = null),
                                      child: const Text('Continue Searching'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                      const SizedBox(height: 16),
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
              )
            else ...[
              TopMoveStrip(
                moves: _game.moves,
                labelAt: _game.moveLabelAt,
                activeIndex: _game.moves.length - 1,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(_mySide == Side.white ? 'Opponent (Black)' : 'Opponent (White)',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    Text(_fmt(_mySide == Side.white ? _blackMs : _whiteMs),
                        style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                    child: () {
                      Widget buildBoard() {
                        final confirmMove = _voice?.pendingConfirmMove;
                        final clarifyMoves = (_voice != null && !_voice!.awaitingPromotion)
                            ? _voice!.pendingClarificationMoves
                            : const [];
                        final numbered = <Square, int>{};
                        for (int i = 0; i < clarifyMoves.length; i++) {
                          numbered.putIfAbsent(clarifyMoves[i].from, () => i + 1);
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
                          flipped: _mySide == Side.black,
                          blindfoldHidePieces: app.voicePreferences.isBlindfold &&
                              app.voicePreferences.blindfoldHideMode == BlindfoldHideMode.hidePieces,
                          blindfoldHideBoard: app.voicePreferences.isBlindfold &&
                              app.voicePreferences.blindfoldHideMode == BlindfoldHideMode.hideBoard,
                          interactive: _endedBanner == null && _game.turn == _mySide,
                          lastFrom: _game.lastMove?.from,
                          lastTo: _game.lastMove?.to,
                          checkedKingSquare: _game.checkedKingSquare,
                          confirmFrom: confirmMove?.from,
                          confirmTo: confirmMove?.to,
                          numberedSquares: numbered,
                          onNumberedSquareTap: (sq) {
                            final match = clarifyMoves.where((m) => m.from == sq).firstOrNull;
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
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        PlayerAvatarWidget(
                          resolver: boot.resolver,
                          armyId: app.cosmetics.avatarArmyId,
                          pieceColor: app.cosmetics.avatarPieceColor,
                          pieceRole: app.cosmetics.avatarPieceRole,
                          frameColor: boardTheme.accentColor,
                          size: 32,
                        ),
                        const SizedBox(width: 8),
                        Text('${app.username} (${_mySide == Side.white ? "White" : "Black"})',
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(width: 6),
                        RelicBadgeWidget(tier: myRelic, size: 18),
                      ],
                    ),
                    Text(_fmt(_mySide == Side.white ? _whiteMs : _blackMs),
                        style: const TextStyle(fontSize: 16, fontFamily: 'monospace', fontWeight: FontWeight.w800)),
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
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'No Hints / Undo',
                      style: TextStyle(fontSize: 11.5, color: Colors.grey),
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
                          label: const Text('Resign', style: TextStyle(color: AscendraColors.danger)),
                          onPressed: _endedBanner == null ? _resign : null,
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
    );
  }
}
