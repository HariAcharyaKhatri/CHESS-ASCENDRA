import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../shared/widgets/form_field_caption.dart';
import '../../core/theme/app_theme.dart';
import '../../data/network/api_client.dart';
import '../../domain/models/bot_model.dart';
import '../../state/app_state.dart';
import 'online_gameplay_screen.dart';

/// Single-screen Private 1v1 Room manager.
/// - Generating a new room ID updates THIS screen in place without stacking routes!
/// - Guards against rapid double taps.
/// - Cancels unused open room when generating another or leaving cleanly.
/// - Transitions via `pushReplacement` when a friend joins so Back returns directly to Social.
class PrivateRoomScreen extends ConsumerStatefulWidget {
  final TimeControlPreset initialTimeControl;
  final String? initialRoomCode;

  const PrivateRoomScreen({
    super.key,
    required this.initialTimeControl,
    this.initialRoomCode,
  });

  @override
  ConsumerState<PrivateRoomScreen> createState() => _PrivateRoomScreenState();
}

class _PrivateRoomScreenState extends ConsumerState<PrivateRoomScreen> {
  final _joinCtrl = TextEditingController();
  late TimeControlPreset _selectedTc;
  TimeControlPreset? _roomTc;
  late final AscendraApiClient _api;
  String? _roomCode;
  bool _creating = false;
  bool _joining = false;
  String? _status;
  String? _error;
  Timer? _pollTimer;
  bool _matchLaunched = false;

  @override
  void initState() {
    super.initState();
    _selectedTc = widget.initialTimeControl;
    _api = ref.read(appStateProvider.notifier).apiClient;
    _roomCode = widget.initialRoomCode;
    if (_roomCode != null && _roomCode!.isNotEmpty) {
      _startPolling(_roomCode!);
    } else {
      Future.microtask(_generateNewRoom);
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    final code = _roomCode;
    if (!_matchLaunched && code != null) {
      unawaited(_api.deleteJson('/rooms/$code').catchError((_) => <String, dynamic>{}));
    }
    _joinCtrl.dispose();
    super.dispose();
  }

  Future<void> _generateNewRoom() async {
    if (!mounted || _creating || _joining || _matchLaunched) return;
    setState(() {
      _creating = true;
      _error = null;
      _status = 'Creating private room...';
    });
    final api = ref.read(appStateProvider.notifier).apiClient;
    final previousCode = _roomCode;
    final requestedTc = _selectedTc;
    try {
      final res = await api.postJson('/rooms', {
        'timeControlLabel': requestedTc.label,
        'initialSeconds': requestedTc.initialSeconds,
        'incrementSeconds': requestedTc.incrementSeconds,
      });
      final newCode = res['roomCode']?.toString() ?? '';
      if (!mounted || _matchLaunched) {
        if (newCode.isNotEmpty) unawaited(api.deleteJson('/rooms/$newCode').catchError((_) => <String, dynamic>{}));
        return;
      }
      if (newCode.isEmpty) {
        setState(() {
          _creating = false;
          _error = 'Server did not return a valid room code.';
        });
        return;
      }
      if (previousCode != null && previousCode.isNotEmpty && previousCode != newCode) {
        // Safely expire previous unused open room without touching active matches.
        unawaited(api.deleteJson('/rooms/$previousCode').catchError((_) => <String, dynamic>{}));
      }
      setState(() {
        _roomCode = newCode;
        _roomTc = requestedTc;
        _creating = false;
        _status = 'Waiting for your friend to join ($newCode • ${requestedTc.label})...';
      });
      _startPolling(newCode);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _error = 'Could not create room: $e';
        _status = null;
      });
    }
  }

  void _startPolling(String code) {
    _pollTimer?.cancel();
    var inFlight = false;
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (timer) async {
      if (!mounted || !timer.isActive || _matchLaunched || _roomCode != code) {
        timer.cancel();
        return;
      }
      if (inFlight) return;
      inFlight = true;
      try {
        final res = await ref.read(appStateProvider.notifier).apiClient.getJson('/rooms/$code');
        if (!mounted || !timer.isActive || _matchLaunched || _roomCode != code) return;
        final room = res['room'];
        if (room is Map) {
          final base = (room['initialSeconds'] as num?)?.toInt() ?? _selectedTc.initialSeconds;
          final increment = (room['incrementSeconds'] as num?)?.toInt() ?? 0;
          final label = room['timeControlLabel']?.toString() ?? '${base ~/ 60}+$increment';
          final serverTc = TimeControlPreset(label: label,
            category: classifyCompetitiveTimeControl(base, increment,
              serverCategory: room['timeCategory']?.toString()),
            initialSeconds: base, incrementSeconds: increment);
          if (_roomTc?.label != serverTc.label || _roomTc?.initialSeconds != base || _roomTc?.incrementSeconds != increment) {
            setState(() => _roomTc = serverTc);
          }
        }
        final match = res['match'];
        if (match is Map && match['id'] != null && mounted && !_matchLaunched) {
          _matchLaunched = true;
          _pollTimer?.cancel();
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => OnlineGameplayScreen(
                mode: match['mode'] == 'ranked_online' ? 'ranked' : 'casual',
                timeControl: _roomTc ?? _selectedTc,
                existingMatchId: match['id']?.toString(),
                assignedColor: null,
                initialFen: match['currentFen']?.toString(),
                initialParticipants: match['participants'] is Map
                    ? Map<String, dynamic>.from(match['participants'] as Map)
                    : null,
              ),
            ),
          );
        }
      } on ApiException catch (e) {
        if (e.statusCode == 404 && mounted && timer.isActive && _roomCode == code && !_matchLaunched) {
          timer.cancel();
          setState(() { _roomCode = null; _roomTc = null; _status = null; _error = 'Room expired. Generate a new room ID.'; });
        }
      } catch (_) {
        // Transient errors can retry on the next tick.
      } finally {
        inFlight = false;
      }
    });
  }

  Future<void> _joinRoom() async {
    final code = _joinCtrl.text.trim().toUpperCase();
    if (code.isEmpty || _joining) return;
    setState(() {
      _joining = true;
      _error = null;
    });
    try {
      final client = ref.read(appStateProvider.notifier).apiClient;
      // Website-created ranked rooms require explicit informed consent. Older
      // servers may not expose a pre-join room preview; the default request is
      // still casual and the new server rejects a ranked room without consent.
      Map? room;
      try {
        final preview = await client.getJson('/rooms/$code');
        if (preview['room'] is Map) room = preview['room'] as Map;
      } on ApiException catch (e) {
        if (e.statusCode != 403 && e.statusCode != 404) rethrow;
      }
      if (!mounted) return;
      final ranked = room?['mode'] == 'ranked';
      if (ranked) {
        final tcLabel = room?['timeControlLabel']?.toString() ?? 'Timed';
        final accepted = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Join ranked room?'),
            content: Text('This $tcLabel match can change your competitive Elo.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Join ranked')),
            ],
          ),
        );
        if (!mounted) return;
        if (accepted != true) {
          setState(() => _joining = false);
          return;
        }
      }
      final res = await client.postJson('/rooms/$code/join', {
        if (ranked) 'mode': 'ranked',
      });
      final match = Map<String, dynamic>.from(res['match'] as Map);
      final participants = res['participants'] is Map
          ? Map<String, dynamic>.from(res['participants'] as Map)
          : null;
      final presets = ref.read(bootstrapProvider).config.timeControls;
      final initialSec = (match['initialSeconds'] as num?)?.toInt() ?? 300;
      final incSec = (match['incrementSeconds'] as num?)?.toInt() ?? 0;
      final label = match['timeControlLabel']?.toString() ?? '${initialSec ~/ 60}+$incSec';
      final tc = presets.where((p) => p.label == label).firstOrNull ??
          TimeControlPreset(
            label: label,
            category: classifyCompetitiveTimeControl(initialSec, incSec,
              serverCategory: match['timeCategory']?.toString()),
            initialSeconds: initialSec,
            incrementSeconds: incSec,
          );
      if (!mounted) return;
      _matchLaunched = true;
      _pollTimer?.cancel();
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => OnlineGameplayScreen(
            mode: match['mode'] == 'ranked_online' ? 'ranked' : 'casual',
            timeControl: tc,
            existingMatchId: match['id']?.toString(),
            assignedColor: null,
            initialFen: match['currentFen']?.toString(),
            initialParticipants: participants,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _joining = false;
        _error = 'Unable to join room $code: $e';
      });
    }
  }

  void _copyRoomCode() {
    final code = _roomCode;
    if (code == null || code.isEmpty) return;
    Clipboard.setData(ClipboardData(text: code));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied room code $code')),
    );
  }

  void _shareRoomInvite() {
    final code = _roomCode;
    if (code == null || code.isEmpty) return;
    final tc = _roomTc;
    if (tc == null) return;
    final text = 'Play me in Chess Ascendra! Join Private Room: $code (${tc.label})';
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Room invite copied — paste in WhatsApp, Telegram, or chat!')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final presets = ref.watch(bootstrapProvider).config.timeControls;
    return Scaffold(
      appBar: AppBar(title: const Text('Private 1v1 Room')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'YOUR ROOM CODE',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.4, color: AscendraColors.mint),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: _creating
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 10),
                            child: CircularProgressIndicator(color: AscendraColors.gold),
                          )
                        : SelectableText(
                            _roomCode ?? '------',
                            style: const TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 6,
                              color: AscendraColors.gold,
                            ),
                          ),
                  ),
                  if (_status != null) ...[
                    const SizedBox(height: 8),
                    Text(_status!, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          icon: const Icon(Icons.copy, size: 17),
                          label: const Text('Copy ID'),
                          onPressed: _roomCode == null ? null : _copyRoomCode,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.share, size: 17),
                          label: const Text('Share'),
                          onPressed: _roomCode == null || _roomTc == null || _creating ? null : _shareRoomInvite,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  FormFieldCaption(label: 'Time Control', child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    itemHeight: null,
                    key: ValueKey('priv_tc_${_selectedTc.label}'),
                    initialValue: _selectedTc.label,
                    decoration: const InputDecoration(isDense: true),
                    items: presets
                        .map(
                          (p) => DropdownMenuItem(
                            value: p.label,
                            child: Text('${p.label} (${p.category.name[0].toUpperCase()}${p.category.name.substring(1)})'),
                          ),
                        )
                        .toList(),
                    onChanged: _creating || _joining ? null : (label) {
                      if (label == null) return;
                      final found = presets.where((p) => p.label == label).firstOrNull;
                      if (found != null) setState(() => _selectedTc = found);
                    },
                  )),
                  if (_roomTc != null && _roomTc!.label != _selectedTc.label)
                    Text('Current room: ${_roomTc!.label}. Generate a new ID to use ${_selectedTc.label}.', style: const TextStyle(fontSize: 12)),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text(_creating ? 'Generating...' : 'Generate New Room ID'),
                    onPressed: _creating ? null : _generateNewRoom,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Join a Friend\'s Room', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _joinCtrl,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(hintText: 'Enter 6-character code', isDense: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: _joining ? null : _joinRoom,
                        child: Text(_joining ? '...' : 'Join'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: AscendraColors.danger, fontSize: 12.5)),
          ],
          const SizedBox(height: 12),
          Text(
            'Rooms created here are casual and do not affect Elo. Ranked rooms created on the website require confirmation before joining. Unused open rooms expire after 30 minutes.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400),
          ),
        ],
      ),
    );
  }
}
