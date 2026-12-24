import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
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
    _joinCtrl.dispose();
    super.dispose();
  }

  Future<void> _generateNewRoom() async {
    if (_creating || _joining) return;
    setState(() {
      _creating = true;
      _error = null;
      _status = 'Creating private room...';
    });
    final api = ref.read(appStateProvider.notifier).apiClient;
    final previousCode = _roomCode;
    try {
      final res = await api.postJson('/rooms', {
        'timeControlLabel': _selectedTc.label,
        'initialSeconds': _selectedTc.initialSeconds,
        'incrementSeconds': _selectedTc.incrementSeconds,
      });
      final newCode = res['roomCode']?.toString() ?? '';
      if (!mounted) return;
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
        _creating = false;
        _status = 'Waiting for your friend to join ($newCode • ${_selectedTc.label})...';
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
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (!mounted || _matchLaunched || _roomCode != code) {
        _pollTimer?.cancel();
        return;
      }
      try {
        final res = await ref.read(appStateProvider.notifier).apiClient.getJson('/rooms/$code');
        final match = res['match'];
        if (match is Map && match['id'] != null && mounted && !_matchLaunched) {
          _matchLaunched = true;
          _pollTimer?.cancel();
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => OnlineGameplayScreen(
                mode: 'casual',
                timeControl: _selectedTc,
                existingMatchId: match['id']?.toString(),
                assignedColor: 'white',
                initialFen: match['currentFen']?.toString(),
                initialParticipants: match['participants'] is Map
                    ? Map<String, dynamic>.from(match['participants'] as Map)
                    : null,
              ),
            ),
          );
        }
      } catch (_) {}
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
      final res = await ref.read(appStateProvider.notifier).apiClient.postJson('/rooms/$code/join', {});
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
            category: initialSec <= 120
                ? TimeCategory.bullet
                : initialSec <= 300
                    ? TimeCategory.blitz
                    : initialSec <= 900
                        ? TimeCategory.rapid
                        : TimeCategory.classical,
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
            mode: 'casual',
            timeControl: tc,
            existingMatchId: match['id']?.toString(),
            assignedColor: 'black',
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
    final text = 'Play me in Chess Ascendra! Join Private Room: $code (${_selectedTc.label})';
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
                          onPressed: _roomCode == null ? null : _shareRoomInvite,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    key: ValueKey('priv_tc_${_selectedTc.label}'),
                    initialValue: _selectedTc.label,
                    decoration: const InputDecoration(labelText: 'Time Control', isDense: true),
                    items: presets
                        .map(
                          (p) => DropdownMenuItem(
                            value: p.label,
                            child: Text('${p.label} (${p.category.name[0].toUpperCase()}${p.category.name.substring(1)})'),
                          ),
                        )
                        .toList(),
                    onChanged: (label) {
                      if (label == null) return;
                      final found = presets.where((p) => p.label == label).firstOrNull;
                      if (found != null) setState(() => _selectedTc = found);
                    },
                  ),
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
            'Private 1v1 rooms are casual games and do not affect ranked ratings, AP, or Veteran progress. Unused open rooms expire after 30 minutes.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400),
          ),
        ],
      ),
    );
  }
}
