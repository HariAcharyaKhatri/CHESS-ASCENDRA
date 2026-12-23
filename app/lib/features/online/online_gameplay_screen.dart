import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../core/theme/app_theme.dart';
import '../../domain/chess/chess_game_controller.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/relics/relic_system.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/chess_board_widget.dart';
import '../../state/app_state.dart';

/// Real-time server-authoritative Online Chessboard powered by Socket.IO.
/// STRICT FAIR PLAY: Zero hints, zero undo, zero evaluation, zero coaching during active games.
class OnlineGameplayScreen extends ConsumerStatefulWidget {
  final String mode; // 'ranked' | 'casual'
  final TimeControlPreset timeControl;
  final String? existingMatchId;
  final String? assignedColor; // 'white' | 'black'
  final String? initialFen;

  const OnlineGameplayScreen({
    super.key,
    required this.mode,
    required this.timeControl,
    this.existingMatchId,
    this.assignedColor,
    this.initialFen,
  });

  @override
  ConsumerState<OnlineGameplayScreen> createState() => _OnlineGameplayScreenState();
}

class _OnlineGameplayScreenState extends ConsumerState<OnlineGameplayScreen> {
  io.Socket? _socket;
  ChessGameController _game = ChessGameController(allowUndo: false, allowHints: false);
  String? _matchId;
  Side _mySide = Side.white;
  String _status = 'Connecting to authoritative server...';
  bool _searching = false;
  bool _connected = false;
  int _whiteMs = 0;
  int _blackMs = 0;
  Timer? _clockTimer;
  String? _endedBanner;

  @override
  void initState() {
    super.initState();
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
      } else {
        setState(() {
          _searching = true;
          _status = 'Searching for ${widget.mode} ${widget.timeControl.label} opponent...';
        });
        sock.emit('matchmaking:join', {
          'mode': widget.mode,
          'timeCategory': widget.timeControl.category.name,
          'timeControlLabel': widget.timeControl.label,
          'initialSeconds': widget.timeControl.initialSeconds,
          'incrementSeconds': widget.timeControl.incrementSeconds,
        });
      }
    });

    sock.onDisconnect((_) {
      if (!mounted) return;
      setState(() {
        _connected = false;
        if (_endedBanner == null) _status = 'Disconnected — attempting reconnect...';
      });
    });

    sock.on('matchmaking:matched', (data) {
      if (!mounted || data is! Map) return;
      final match = data['match'] as Map?;
      setState(() {
        _searching = false;
        _matchId = data['matchId']?.toString();
        _mySide = data['color'] == 'black' ? Side.black : Side.white;
        final fen = data['initialFen']?.toString();
        _game = ChessGameController(initialFen: fen, allowUndo: false, allowHints: false);
        _whiteMs = (match?['whiteTimeMs'] as num?)?.toInt() ?? widget.timeControl.initialSeconds * 1000;
        _blackMs = (match?['blackTimeMs'] as num?)?.toInt() ?? widget.timeControl.initialSeconds * 1000;
        _status = 'Match live — you play ${_mySide == Side.white ? "White" : "Black"}';
      });
      _startClock();
    });

    sock.on('match:state', (data) {
      if (!mounted || data is! Map) return;
      final fen = data['currentFen']?.toString();
      if (fen != null) {
        setState(() {
          _game = ChessGameController(initialFen: fen, allowUndo: false, allowHints: false);
          _whiteMs = (data['whiteTimeMs'] as num?)?.toInt() ?? _whiteMs;
          _blackMs = (data['blackTimeMs'] as num?)?.toInt() ?? _blackMs;
          _status = 'Match synced with server';
        });
        _startClock();
      }
    });

    sock.on('match:moved', (data) {
      if (!mounted || data is! Map) return;
      final match = data['match'] as Map?;
      if (match == null) return;
      final fen = match['currentFen']?.toString();
      if (fen != null) {
        setState(() {
          _game = ChessGameController(initialFen: fen, allowUndo: false, allowHints: false);
          _whiteMs = (match['whiteTimeMs'] as num?)?.toInt() ?? _whiteMs;
          _blackMs = (match['blackTimeMs'] as num?)?.toInt() ?? _blackMs;
        });
      }
    });

    sock.on('match:ended', (data) {
      if (!mounted || data is! Map) return;
      _clockTimer?.cancel();
      final outcome = data['outcome']?.toString() ?? 'completed';
      final reason = data['terminationReason']?.toString() ?? '';
      setState(() {
        _endedBanner = 'Game Over: $outcome ($reason)';
        _status = _endedBanner!;
      });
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
    _clockTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted || _endedBanner != null || _matchId == null) return;
      setState(() {
        if (_game.turn == Side.white) {
          _whiteMs = (_whiteMs - 250).clamp(0, 999999999);
        } else {
          _blackMs = (_blackMs - 250).clamp(0, 999999999);
        }
      });
    });
  }

  void _onMove(Square from, Square to, Role? promo) {
    if (_matchId == null || _endedBanner != null) return;
    if (_game.turn != _mySide) return;
    final uci = '${from.name}${to.name}${promo?.letter ?? ''}';
    _socket?.emit('match:move', {'matchId': _matchId, 'uci': uci});
  }

  void _resign() {
    if (_matchId == null || _endedBanner != null) return;
    _socket?.emit('match:resign', {'matchId': _matchId});
  }

  String _fmt(int ms) {
    final s = (ms / 1000).ceil();
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    if (_searching) _socket?.emit('matchmaking:leave');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final myArmy = app.onlineVisualMode == 'fantasy' ? app.cosmetics.equippedPieceSetId : 'standard';
    final boardTheme = boot.config.themeFor(app.cosmetics.equippedBoardThemeId, highContrast: app.highContrast);
    final myRelic = RelicSystem.tierById(app.cosmetics.equippedRelicId, tiers: boot.config.relicTiers);

    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.mode.toUpperCase()} • ${widget.timeControl.label}'),
        actions: [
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
                      Text(
                        _searching
                            ? 'Waiting in server queue...'
                            : 'Not queued — check account sign-in & server connection.',
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton(
                        onPressed: () {
                          _socket?.emit('matchmaking:leave');
                          Navigator.pop(context);
                        },
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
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
                    padding: const EdgeInsets.all(8),
                    child: ChessBoardWidget(
                      board: _game.board,
                      sideToMove: _game.turn,
                      resolver: boot.resolver,
                      whiteArmyId: _mySide == Side.white ? myArmy : 'standard',
                      blackArmyId: _mySide == Side.black ? myArmy : 'standard',
                      boardTheme: boardTheme,
                      showCoordinates: app.showCoordinates,
                      showLegalHighlights: app.showLegalHighlights,
                      flipped: _mySide == Side.black,
                      interactive: _endedBanner == null && _game.turn == _mySide,
                      checkedKingSquare: _game.checkedKingSquare,
                      legalDestinationsFor: _game.legalDestinationsFrom,
                      isPromotionMove: _game.isPromotionMove,
                      onMove: _onMove,
                    ),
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
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    const Text(
                      'Hints & Undo Disabled',
                      style: TextStyle(fontSize: 11.5, color: Colors.grey),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.flag_outlined, color: AscendraColors.danger, size: 18),
                      label: const Text('Resign', style: TextStyle(color: AscendraColors.danger)),
                      onPressed: _endedBanner == null ? _resign : null,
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
