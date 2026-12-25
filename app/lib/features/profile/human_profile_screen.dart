import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/country_catalog.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../state/app_state.dart';

/// Public human player profile viewer respecting server-enforced privacy settings.
class HumanProfileScreen extends ConsumerStatefulWidget {
  final String userId;
  final String? fallbackUsername;

  const HumanProfileScreen({
    super.key,
    required this.userId,
    this.fallbackUsername,
  });

  @override
  ConsumerState<HumanProfileScreen> createState() => _HumanProfileScreenState();
}

class _HumanProfileScreenState extends ConsumerState<HumanProfileScreen> {
  Map<String, dynamic>? _profile;
  List<Map<String, dynamic>> _matches = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    final api = ref.read(appStateProvider.notifier).apiClient;
    try {
      final p = await api.getJson('/profiles/${widget.userId}');
      List<Map<String, dynamic>> matches = [];
      if (p['canViewRecentGames'] == true) {
        try {
          final mh = await api.getJson('/profiles/${widget.userId}/matches?page=1&limit=15');
          matches = (mh['matches'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _profile = p;
        _matches = matches;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load player profile: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _profile;
    final profileMap = p?['profile'] as Map<String, dynamic>?;
    final ratings = p?['ratings'] as Map<String, dynamic>?;
    final prog = p?['onlineProgression'] as Map<String, dynamic>?;
    final country = CountryInfo.byCode(profileMap?['countryCode']?.toString());
    final displayName = profileMap?['displayName']?.toString() ??
        p?['username']?.toString() ??
        widget.fallbackUsername ??
        'Player';
    final online = p?['online'] == true;
    final api = ref.read(appStateProvider.notifier).apiClient;
    final avUrl = api.resolveAbsoluteUrl(p?['avatarUrl']?.toString() ?? profileMap?['avatarUrl']?.toString()) ??
        api.avatarUrlForUser(widget.userId, (p?['avatarVersion'] as num?)?.toInt() ?? (profileMap?['avatarVersion'] as num?)?.toInt(), thumb: false);

    return Scaffold(
      appBar: AppBar(title: Text(displayName)),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AscendraColors.gold))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Text(_error!, style: const TextStyle(color: AscendraColors.danger, fontSize: 12.5)),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 28,
                          backgroundColor: AscendraColors.gold.withValues(alpha: 0.16),
                          child: avUrl != null
                              ? ClipOval(
                                  child: Image.network(
                                    avUrl,
                                    width: 56,
                                    height: 56,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => CountryFlagWidget(countryCode: country.code, countryName: country.name, width: 30, height: 22),
                                  ),
                                )
                              : CountryFlagWidget(countryCode: country.code, countryName: country.name, width: 30, height: 22),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Icon(
                                    Icons.circle,
                                    size: 10,
                                    color: online ? AscendraColors.success : Colors.grey,
                                  ),
                                ],
                              ),
                              Text(
                                '${p?['playerCode'] ?? ''} • ${country.name} • ${online ? "Online" : "Offline"}',
                                style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                              ),
                              if ((profileMap?['bio']?.toString() ?? p?['bio']?.toString() ?? '').trim().isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    (profileMap?['bio']?.toString() ?? p?['bio']?.toString() ?? '').trim(),
                                    style: const TextStyle(fontSize: 12.5, color: AscendraColors.ivory),
                                  ),
                                ),
                              if ((profileMap?['favoriteOpening']?.toString() ?? '').isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text(
                                    'Favorite Opening: ${profileMap!['favoriteOpening']}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                GridView.count(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  crossAxisCount: 2,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 2.3,
                  children: ['bullet', 'blitz', 'rapid', 'classical'].map((cat) {
                    final rMap = ratings?[cat] as Map<String, dynamic>?;
                    final val = (rMap?['rating'] as num?)?.round() ?? 1200;
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(cat[0].toUpperCase() + cat.substring(1),
                                style: TextStyle(fontSize: 11, color: Colors.grey.shade400)),
                            Text('$val',
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AscendraColors.gold)),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
                if (prog != null) ...[
                  const SizedBox(height: 10),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Verified Online Record', style: TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          Text(
                            'Games: ${prog['verifiedRankedGames'] ?? 0} • Wins: ${prog['verifiedRankedWins'] ?? 0} • Draws: ${prog['draws'] ?? 0} • Losses: ${prog['losses'] ?? 0}',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                const Text('Recent Games', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                const SizedBox(height: 6),
                if (p?['canViewRecentGames'] == false)
                  const Text('This player keeps recent games private.', style: TextStyle(fontSize: 12, color: Colors.grey))
                else if (_matches.isEmpty)
                  const Text('No completed public games yet.', style: TextStyle(fontSize: 12, color: Colors.grey))
                else
                  ..._matches.map((m) {
                    final plies = (m['totalPlies'] as num?)?.toInt() ?? 0;
                    final fullMoves = (plies / 2).ceil();
                    final rawOutcome = m['outcome']?.toString() ?? '';
                    final outcomeText = rawOutcome == 'white_win'
                        ? '1 – 0'
                        : rawOutcome == 'black_win'
                            ? '0 – 1'
                            : rawOutcome == 'draw'
                                ? '½ – ½'
                                : rawOutcome;
                    final rawReason = (m['terminationReason']?.toString() ?? '').replaceAll('_', ' ');
                    final cleanMode = (m['mode']?.toString() ?? '').replaceAll('_', ' ');
                    return Card(
                      margin: const EdgeInsets.only(bottom: 6),
                      child: ListTile(
                        dense: true,
                        title: Text('${m['timeControlLabel'] ?? 'Match'} • $outcomeText'),
                        subtitle: Text('$rawReason • $fullMoves ${fullMoves == 1 ? "move" : "moves"}'),
                        trailing: Text(cleanMode, style: const TextStyle(fontSize: 11, color: AscendraColors.slate)),
                      ),
                    );
                  }),
              ],
            ),
    );
  }
}
