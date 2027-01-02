import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../shared/widgets/square_avatar.dart';
import '../../shared/widgets/form_field_caption.dart';
import '../../core/theme/app_theme.dart';
import '../../data/network/realtime_coordinator.dart';
import '../../domain/models/bot_model.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../shared/widgets/friend_challenge_mode.dart';
import '../../state/app_state.dart';
import '../gameplay/gameplay_screen.dart';
import '../online/online_gameplay_screen.dart';
import '../online/private_room_screen.dart';
import '../profile/human_profile_screen.dart';

/// Categorized Time Control selector (3-column grid, Bullet/Blitz/Rapid/Classical + Custom).
/// NO Daily Chess. Keeps time-control labels strictly aligned with backend `reward_economy.v1.json`.
class TimeControlSelectionScreen extends StatefulWidget {
  final List<TimeControlPreset> presets;
  final TimeControlPreset selected;
  final bool allowNoTimer;

  const TimeControlSelectionScreen({
    super.key,
    required this.presets,
    required this.selected,
    this.allowNoTimer = false,
  });

  @override
  State<TimeControlSelectionScreen> createState() => _TimeControlSelectionScreenState();
}

class _TimeControlSelectionScreenState extends State<TimeControlSelectionScreen> {
  late TimeControlPreset _selected;
  bool _showCustom = false;
  int _customMinutes = 10;
  int _customIncrement = 0;

  @override
  void initState() {
    super.initState();
    _selected = widget.selected;
  }

  String _formatTileLabel(TimeControlPreset p) {
    if (p.initialSeconds <= 0) return 'No Timer';
    if (p.incrementSeconds == 0) return '${p.initialSeconds ~/ 60} min';
    return '${p.initialSeconds ~/ 60} + ${p.incrementSeconds}';
  }

  Widget _buildSection(BuildContext context, String title, IconData icon, Color iconColor, List<TimeControlPreset> items) {
    if (items.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Row(
            children: [
              Icon(icon, size: 18, color: iconColor),
              const SizedBox(width: 8),
              Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            const spacing = 8.0;
            final cols = constraints.maxWidth >= 300 ? 3 : 2;
            final tileW = (constraints.maxWidth - (spacing * (cols - 1))) / cols;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: items.map((p) {
                final isSelected = _selected.label == p.label &&
                    _selected.initialSeconds == p.initialSeconds &&
                    _selected.incrementSeconds == p.incrementSeconds;
                return SizedBox(
                  width: tileW,
                  height: 50,
                  child: Material(
                    color: isSelected
                        ? scheme.primary.withValues(alpha: 0.18)
                        : Theme.of(context).cardTheme.color,
                    borderRadius: BorderRadius.circular(AscendraRadii.md),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AscendraRadii.md),
                      onTap: () {
                        setState(() => _selected = p);
                        Navigator.pop(context, p);
                      },
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(AscendraRadii.md),
                          border: Border.all(
                            color: isSelected ? scheme.primary : scheme.outline,
                            width: isSelected ? 1.8 : 1.0,
                          ),
                        ),
                        child: Text(
                          _formatTileLabel(p),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                            color: isSelected ? scheme.onSurface : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            );
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bullets = widget.presets.where((p) => p.category == TimeCategory.bullet).toList();
    final blitz = widget.presets.where((p) => p.category == TimeCategory.blitz).toList();
    final rapid = widget.presets.where((p) => p.category == TimeCategory.rapid).toList();
    final classical = widget.presets.where((p) => p.category == TimeCategory.classical).toList();
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Time Control')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
        children: [
          _buildSection(context, 'Bullet', Icons.flash_on_rounded, const Color(0xFFE0B35F), bullets),
          _buildSection(context, 'Blitz', Icons.bolt_rounded, AscendraColors.gold, blitz),
          _buildSection(context, 'Rapid', Icons.timer_outlined, AscendraColors.success, rapid),
          _buildSection(context, 'Classical', Icons.hourglass_bottom_rounded, AscendraColors.mint, classical),
          if (widget.allowNoTimer)
            _buildSection(context, 'Untimed', Icons.all_inclusive_rounded, scheme.onSurfaceVariant, const [TimeControlPreset.untimed]),
          const SizedBox(height: 18),
          OutlinedButton.icon(
            icon: Icon(_showCustom ? Icons.expand_less : Icons.tune_rounded, size: 18),
            label: const Text('More Time Controls (Custom)'),
            onPressed: () => setState(() => _showCustom = !_showCustom),
          ),
          if (_showCustom) ...[
            const SizedBox(height: 10),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Initial Time: $_customMinutes min', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Slider(
                      min: 1,
                      max: 60,
                      divisions: 59,
                      value: _customMinutes.toDouble(),
                      onChanged: (v) => setState(() => _customMinutes = v.round()),
                    ),
                    Text('Increment: $_customIncrement sec', style: const TextStyle(fontWeight: FontWeight.w700)),
                    Slider(
                      min: 0,
                      max: 30,
                      divisions: 30,
                      value: _customIncrement.toDouble(),
                      onChanged: (v) => setState(() => _customIncrement = v.round()),
                    ),
                    const SizedBox(height: 6),
                    ElevatedButton(
                      onPressed: () {
                        final initSec = _customMinutes * 60;
                        Navigator.pop(
                          context,
                          TimeControlPreset(
                            label: '$_customMinutes+$_customIncrement',
                            category: classifyCompetitiveTimeControl(initSec, _customIncrement),
                            initialSeconds: initSec,
                            incrementSeconds: _customIncrement,
                          ),
                        );
                      },
                      child: Text('Use $_customMinutes + $_customIncrement'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Play a Friend screen — username search, Private Room invite shortcut, and live-presence friends list.
/// No phone contacts, no separate messaging system.
class PlayFriendScreen extends ConsumerStatefulWidget {
  final RealtimeCoordinator? realtime;
  const PlayFriendScreen({super.key, this.realtime});

  @override
  ConsumerState<PlayFriendScreen> createState() => _PlayFriendScreenState();
}

class _PlayFriendScreenState extends ConsumerState<PlayFriendScreen> {
  final _searchCtrl = TextEditingController();
  List<Map<String, dynamic>> _friends = [];
  List<Map<String, dynamic>> _searchResults = [];
  bool _loading = true;
  bool _searching = false;
  String? _statusMsg;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadFriends);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadFriends() async {
    final api = ref.read(appStateProvider.notifier).apiClient;
    try {
      final tok = await api.loadToken();
      if (tok == null || tok.isEmpty) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      final res = await api.getJson('/friends');
      final list = (res['friends'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
      widget.realtime?.seedPresenceFromList(list);
      if (mounted) {
        setState(() {
          _friends = list;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _searchUsers(String raw) async {
    final q = raw.trim();
    if (q.length < 2) {
      setState(() => _searchResults = []);
      return;
    }
    setState(() => _searching = true);
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.getJson('/users/search?q=${Uri.encodeComponent(q)}');
      final list = (res['users'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
      widget.realtime?.seedPresenceFromList(list);
      if (mounted) {
        setState(() {
          _searchResults = list;
          _searching = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _searching = false;
          _statusMsg = 'Sign in online to search players.';
        });
      }
    }
  }

  Future<void> _sendFriendRequest(String userId, String username) async {
    try {
      await ref.read(appStateProvider.notifier).apiClient.postJson('/friends/requests', {'receiverId': userId});
      if (!mounted) return;
      setState(() => _statusMsg = 'Friend request sent to $username.');
    } on Exception catch (e) {
      if (!mounted) return;
      setState(() => _statusMsg = '$e');
    }
  }

  Future<void> _challengeFriend(Map<String, dynamic> friend) async {
    final boot = ref.read(bootstrapProvider);
    final app = ref.read(appStateProvider);
    final initial = boot.config.timeControls.where((t) => t.label == app.lastOnlineTimeControlLabel).firstOrNull ??
        boot.config.timeControls.where((t) => t.label == '5+0').firstOrNull ??
        boot.config.timeControls.first;
    final picked = await Navigator.push<TimeControlPreset>(
      context,
      MaterialPageRoute(
        builder: (_) => TimeControlSelectionScreen(
          presets: boot.config.timeControls,
          selected: initial,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final challengeMode = await chooseFriendChallengeMode(context);
    if (challengeMode == null || !mounted) return;
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.postJson(
        '/friends/${friend['id']}/challenge',
        {
          'timeControlLabel': picked.label,
          'initialSeconds': picked.initialSeconds,
          'incrementSeconds': picked.incrementSeconds,
          'mode': challengeMode,
        },
      );
      if (!mounted) return;
      if (res['match'] is Map) {
        final match = Map<String, dynamic>.from(res['match'] as Map);
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => OnlineGameplayScreen(
              mode: match['mode'] == 'ranked_online' ? 'ranked' : 'casual',
              timeControl: picked,
              existingMatchId: match['id']?.toString(),
              assignedColor: null,
              initialFen: match['currentFen']?.toString(),
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${res['mode'] == 'ranked' ? 'Rated' : 'Casual'} challenge pending for ${friend['username']} (${res['timeControlLabel'] ?? picked.label}).')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not send challenge: $e')));
    }
  }

  Widget _friendTile(BuildContext context, Map<String, dynamic> f, {required bool isFriend}) {
    final api = ref.read(appStateProvider.notifier).apiClient;
    final uid = f['id']?.toString() ?? '';
    final uname = f['username']?.toString() ?? 'Player';
    final dname = f['displayName']?.toString() ?? uname;
    final cc = f['countryCode']?.toString() ?? 'UN';
    final rating = (f['rating'] as num?)?.round();
    final avUrl = api.resolveAbsoluteUrl(f['avatarUrl']?.toString());
    final presence = widget.realtime?.presenceFor(
          uid,
          fallbackOnline: f['online'] == true,
          fallbackStatus: f['presenceStatus']?.toString(),
        ) ??
        PresenceInfo.fromMap(f);
    final statusColor = presence.status == 'in_game'
        ? AscendraColors.gold
        : (presence.online ? AscendraColors.success : Theme.of(context).colorScheme.onSurfaceVariant);
    final statusLabel = switch (presence.status) {
      'in_game' => 'In Game',
      'reconnecting' => 'Reconnecting',
      _ => presence.online ? 'Online' : 'Offline',
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => HumanProfileScreen(userId: uid, fallbackUsername: uname)),
        ),
        leading: Stack(
          clipBehavior: Clip.none,
          children: [
            SquareAvatar(
              radius: 21,
              backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: avUrl != null
                  ? ClipRRect(borderRadius: BorderRadius.circular(4),
                      child: Image.network(
                        avUrl,
                        width: 42,
                        height: 42,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const Icon(Icons.person, size: 20),
                      ),
                    )
                  : const Icon(Icons.person, size: 20),
            ),
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                  border: Border.all(color: Theme.of(context).cardTheme.color ?? AscendraColors.cardDark, width: 2),
                ),
              ),
            ),
          ],
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(dname, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 6),
            CountryFlagWidget(countryCode: cc, width: 16, height: 12),
          ],
        ),
        subtitle: Text(
          '@$uname${rating != null ? ' • $rating' : ''} • $statusLabel',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        trailing: isFriend
            ? ElevatedButton(
                style: ElevatedButton.styleFrom(minimumSize: const Size(78, 40), padding: const EdgeInsets.symmetric(horizontal: 12)),
                onPressed: () => _challengeFriend(f),
                child: const Text('Play', style: TextStyle(fontSize: 13)),
              )
            : OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size(72, 40), padding: const EdgeInsets.symmetric(horizontal: 10)),
                onPressed: () => _sendFriendRequest(uid, uname),
                child: const Text('Add', style: TextStyle(fontSize: 13)),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final defaultTc = boot.config.timeControls.where((t) => t.label == app.lastOnlineTimeControlLabel).firstOrNull ??
        boot.config.timeControls.where((t) => t.label == '5+0').firstOrNull ??
        boot.config.timeControls.first;
    final body = ListView(
      padding: const EdgeInsets.all(14),
      children: [
        TextField(
          controller: _searchCtrl,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'Search by username or player ID',
            suffixIcon: _searchCtrl.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _searchResults = []);
                    },
                  )
                : null,
          ),
          onChanged: (v) {
            setState(() {});
            _searchUsers(v);
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.meeting_room_outlined, size: 18),
                label: const Text('Create Challenge Link / Room'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => PrivateRoomScreen(initialTimeControl: defaultTc)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Copy my player ID',
              icon: const Icon(Icons.copy_rounded),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: app.playerCode));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Copied ID: ${app.playerCode}')),
                );
              },
            ),
          ],
        ),
        if (_statusMsg != null) ...[
          const SizedBox(height: 8),
          Text(_statusMsg!, style: const TextStyle(color: AscendraColors.gold, fontSize: 12.5)),
        ],
        if (_searching) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())),
        if (_searchResults.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.only(top: 14, bottom: 6),
            child: Text('Find Friends', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
          ),
          ..._searchResults.map((u) => _friendTile(context, u, isFriend: false)),
        ],
        Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Row(
            children: [
              Text('Friends (${_friends.length})', style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
              const Spacer(),
              IconButton(
                tooltip: 'Refresh friends',
                icon: const Icon(Icons.refresh, size: 20),
                onPressed: _loadFriends,
              ),
            ],
          ),
        ),
        if (_loading)
          const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()))
        else if (_friends.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                app.isGuest
                    ? 'Sign in with an online account to add friends and send direct challenges.'
                    : 'No friends added yet. Search a username above or create a Private Room.',
                style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
          )
        else
          ..._friends.map((f) => _friendTile(context, f, isFriend: true)),
      ],
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Play a Friend')),
      body: widget.realtime == null
          ? body
          : ListenableBuilder(listenable: widget.realtime!, builder: (_, _) => body),
    );
  }
}

/// Pass & Play setup screen inspired by "Play in Person" — offline local chess, zero variants.
class PassAndPlaySetupScreen extends ConsumerStatefulWidget {
  const PassAndPlaySetupScreen({super.key});

  @override
  ConsumerState<PassAndPlaySetupScreen> createState() => _PassAndPlaySetupScreenState();
}

class _PassAndPlaySetupScreenState extends ConsumerState<PassAndPlaySetupScreen> {
  final _whiteCtrl = TextEditingController(text: 'White');
  final _blackCtrl = TextEditingController(text: 'Black');
  late TimeControlPreset _selectedTc;
  bool _noTimer = false;

  @override
  void initState() {
    super.initState();
    final boot = ref.read(bootstrapProvider);
    final app = ref.read(appStateProvider);
    final saved = app.lastPassAndPlayTimeControlLabel;
    if (saved == 'Untimed' || saved == 'No Timer') {
      _noTimer = true;
      _selectedTc = boot.config.timeControls.where((t) => t.label == '10+0').firstOrNull ?? boot.config.timeControls.first;
    } else {
      _selectedTc = boot.config.timeControls.where((t) => t.label == saved).firstOrNull ??
          boot.config.timeControls.where((t) => t.label == '10+0').firstOrNull ??
          boot.config.timeControls.first;
    }
  }

  @override
  void dispose() {
    _whiteCtrl.dispose();
    _blackCtrl.dispose();
    super.dispose();
  }

  void _swapSides() {
    final tmp = _whiteCtrl.text;
    setState(() {
      _whiteCtrl.text = _blackCtrl.text;
      _blackCtrl.text = tmp;
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final presets = ref.watch(bootstrapProvider).config.timeControls;
    return Scaffold(
      appBar: AppBar(title: const Text('Pass & Play')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text('Players', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                          const SizedBox(height: 10),
                          FormFieldCaption(label: 'White Player Name', child: TextField(
                            controller: _whiteCtrl,
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.circle, color: Color(0xFFF2F5FA), size: 16),
                            ),
                          )),
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              icon: const Icon(Icons.swap_vert_rounded, size: 18),
                              label: const Text('Swap Sides'),
                              onPressed: _swapSides,
                            ),
                          ),
                          FormFieldCaption(label: 'Black Player Name', child: TextField(
                            controller: _blackCtrl,
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.circle_outlined, size: 16),
                            ),
                          )),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Column(
                      children: [
                        SwitchListTile(
                          title: const Text('No Timer'),
                          subtitle: const Text('Play relaxed untimed chess on one device'),
                          value: _noTimer,
                          onChanged: (v) => setState(() => _noTimer = v),
                        ),
                        if (!_noTimer) ...[
                          const Divider(height: 1),
                          ListTile(
                            leading: const Icon(Icons.timer_outlined),
                            title: const Text('Time Control'),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_selectedTc.label, style: const TextStyle(fontWeight: FontWeight.w800)),
                                const Icon(Icons.chevron_right),
                              ],
                            ),
                            onTap: () async {
                              final picked = await Navigator.push<TimeControlPreset>(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => TimeControlSelectionScreen(
                                    presets: presets,
                                    selected: _selectedTc,
                                    allowNoTimer: true,
                                  ),
                                ),
                              );
                              if (picked == null || !mounted) return;
                              setState(() {
                                if (picked.initialSeconds <= 0) {
                                  _noTimer = true;
                                } else {
                                  _noTimer = false;
                                  _selectedTc = picked;
                                }
                              });
                            },
                          ),
                        ],
                        const Divider(height: 1),
                        SwitchListTile(
                          title: const Text('Auto-Rotate Board'),
                          subtitle: const Text('Flip board automatically after each move'),
                          value: app.autoRotatePassAndPlay,
                          onChanged: (v) => ref.read(appStateProvider.notifier).setAutoRotatePassAndPlay(v),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: () {
                    final tc = _noTimer ? TimeControlPreset.untimed : _selectedTc;
                    ref.read(appStateProvider.notifier).setPassAndPlayTimeControl(tc.initialSeconds <= 0 ? 'Untimed' : tc.label);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => GameplayScreen(
                          config: GameplayConfig(
                            mode: GameModeType.passAndPlay,
                            timeControl: tc,
                          ),
                        ),
                      ),
                    );
                  },
                  child: const Text('Play', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
