import '../../shared/widgets/overall_rating_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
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

  @override
  void initState() {
    super.initState();
    _data = widget.initialSummary;
    Future.microtask(_load);
  }

  Future<void> _load() async {
    try {
      final res = await ref.read(appStateProvider.notifier).apiClient.getJson('/ai/opponents/${widget.aiIdentityId}');
      if (!mounted) return;
      setState(() {
        _data = res;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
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
    final totalGames = (d?['totalGames'] as num?)?.toInt() ?? 0;
    final wins = (d?['wins'] as num?)?.toInt() ?? 0;
    final losses = (d?['losses'] as num?)?.toInt() ?? 0;
    final draws = (d?['draws'] as num?)?.toInt() ?? 0;

    return Scaffold(
      appBar: AppBar(title: Text(d?['displayName']?.toString() ?? 'AI Opponent')),
      body: _loading && d == null
          ? const Center(child: CircularProgressIndicator(color: AscendraColors.gold))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(_error!, style: const TextStyle(color: AscendraColors.danger, fontSize: 12.5)),
                  ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        CircleAvatar(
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
                                      d?['displayName']?.toString() ?? 'AI Opponent',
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
                              Text('${country.name} • ${d?['personality'] ?? 'Balanced'}',
                                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400)),
                              if ((d?['bio']?.toString() ?? '').isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(d!['bio'].toString(), style: const TextStyle(fontSize: 12.5)),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                OverallRatingCard(rating: d?['rating'] as num? ?? d?['calibratedStrengthElo'] as num?, isAi: true),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Match record', style: TextStyle(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text('Total Games: $totalGames'),
                        Text('Wins: $wins • Losses: $losses • Draws: $draws'),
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
            ),
    );
  }
}
