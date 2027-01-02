import '../../shared/widgets/overall_rating_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../shared/widgets/square_avatar.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/country_catalog.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../state/app_state.dart';

/// Dedicated profile viewer for persistent fictional AI opponents.
/// Shows strictly real recorded stats — zero fabricated games, followers, or online status.
class AiProfileScreen extends ConsumerStatefulWidget {
  final String aiIdentityId;
  final Map<String, dynamic>? initialSummary;

  const AiProfileScreen({super.key, required this.aiIdentityId, this.initialSummary});

  @override
  ConsumerState<AiProfileScreen> createState() => _AiProfileScreenState();
}

class _AiProfileScreenState extends ConsumerState<AiProfileScreen> {
  Map<String, dynamic>? _data;
  bool _loading = true;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _data = widget.initialSummary;
    Future.microtask(_load);
  }

  @override
  void didUpdateWidget(covariant AiProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.aiIdentityId != widget.aiIdentityId) {
      ++_generation;
      _data = widget.initialSummary;
      _error = null;
      _loading = true;
      Future.microtask(_load);
    }
  }

  Future<void> _load() async {
    if (!mounted) return;
    final id = widget.aiIdentityId;
    final request = ++_generation;
    bool current() => mounted && request == _generation &&
        id == widget.aiIdentityId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.getJson('/ai/opponents/${Uri.encodeComponent(id)}');
      if (!current()) return;
      setState(() {
        _data = res;
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!current()) return;
      setState(() {
        _loading = false;
        _error = 'Could not load profile. Please retry.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final country = CountryInfo.byCode(d?['countryCode']?.toString());
    final openings = (d?['openingPreferences'] as List<dynamic>? ?? const []).map((e) => e.toString()).toList();
    final onlineStats = d?['onlineStats'];
    final online = onlineStats is Map ? onlineStats : null;
    String count(Map? stats, String key) {
      final value = stats?[key];
      return value is num && value.isFinite && value >= 0
          ? value.toInt().toString() : '—';
    }

    return Scaffold(
      appBar: AppBar(title: Text(d?['displayName']?.toString() ?? 'AI Opponent')),
      body: _loading && d == null
          ? const Center(child: CircularProgressIndicator(color: AscendraColors.gold))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_loading)
                  const LinearProgressIndicator(),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(children: [
                      Text(_error!, style: const TextStyle(color: AscendraColors.danger, fontSize: 12.5)),
                      OutlinedButton(onPressed: _load, child: const Text('Retry')),
                    ]),
                  ),
                if (d != null) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          SquareAvatar(
                            radius: 30,
                            backgroundColor: AscendraColors.mint.withValues(alpha: 0.16),
                            child: CountryFlagWidget(countryCode: country.code, countryName: country.name, width: 32, height: 24),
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
                                        d['displayName']?.toString() ?? 'AI Opponent',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: AscendraColors.mint.withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: AscendraColors.mint.withValues(alpha: 0.55)),
                                      ),
                                      child: const Text('AI', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: AscendraColors.mint)),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text('${country.name} • ${d['personality'] ?? 'Balanced'}',
                                    style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400)),
                                if ((d['bio']?.toString() ?? '').isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(d['bio'].toString(), style: const TextStyle(fontSize: 12.5)),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OverallRatingCard(rating: d['rating'] as num? ?? d['calibratedStrengthElo'] as num?, isAi: true),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Online match record', style: TextStyle(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 6),
                          if (online == null)
                            Text(_loading ? 'Loading online record…' : 'Online record unavailable')
                          else ...[
                            Text('Total Games: ${count(online, 'games')}'),
                            Text('Wins: ${count(online, 'wins')} • Losses: ${count(online, 'losses')} • Draws: ${count(online, 'draws')}'),
                          ],
                          if (d['totalGames'] is num) ...[
                            const SizedBox(height: 8),
                            const Text('Rated match record', style: TextStyle(fontWeight: FontWeight.w600)),
                            Text('Games: ${count(d, 'totalGames')}'),
                            Text('Wins: ${count(d, 'wins')} • Losses: ${count(d, 'losses')} • Draws: ${count(d, 'draws')}'),
                          ],
                          if (openings.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            const Text('Opening Preferences:', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5)),
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: openings.map((o) => Chip(label: Text(o, style: const TextStyle(fontSize: 11)))).toList(),
                            ),
                          ],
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
