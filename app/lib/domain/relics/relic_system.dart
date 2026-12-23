import 'dart:convert';
import 'package:flutter/services.dart';

/// Permanent achievement-based Relic tier representing cumulative verified Ranked Online Wins.
/// ZERO gameplay advantage. NEVER gated by ELO or win-rate percentage.
class RelicTier {
  final String id;
  final String name;
  final int requiredVerifiedWins;
  final String colorHex;
  final String accentHex;
  final String? assetPath;

  const RelicTier({
    required this.id,
    required this.name,
    required this.requiredVerifiedWins,
    required this.colorHex,
    required this.accentHex,
    this.assetPath,
  });

  factory RelicTier.fromJson(Map<String, dynamic> j) => RelicTier(
        id: j['id'] as String,
        name: j['name'] as String,
        requiredVerifiedWins: j['requiredVerifiedWins'] as int,
        colorHex: j['colorHex'] as String,
        accentHex: j['accentHex'] as String,
        assetPath: j['assetPath'] as String?,
      );
}

class RelicProgress {
  final RelicTier currentHighest;
  final RelicTier? nextTier;
  final int verifiedWins;
  final List<RelicTier> unlockedTiers;

  const RelicProgress({
    required this.currentHighest,
    required this.nextTier,
    required this.verifiedWins,
    required this.unlockedTiers,
  });

  double get progressToNext {
    if (nextTier == null) return 1.0;
    final span = nextTier!.requiredVerifiedWins - currentHighest.requiredVerifiedWins;
    if (span <= 0) return 1.0;
    return ((verifiedWins - currentHighest.requiredVerifiedWins) / span).clamp(0.0, 1.0);
  }

  int get winsRemaining => nextTier == null
      ? 0
      : (nextTier!.requiredVerifiedWins - verifiedWins).clamp(0, 999999);
}

class RelicSystem {
  static const List<RelicTier> defaultTiers = [
    RelicTier(id: 'relic_unranked', name: 'Unranked', requiredVerifiedWins: 0, colorHex: '#6B7280', accentHex: '#9CA3AF'),
    RelicTier(id: 'relic_bronze', name: 'Bronze Relic', requiredVerifiedWins: 10, colorHex: '#B07A4B', accentHex: '#D7A474'),
    RelicTier(id: 'relic_silver', name: 'Silver Relic', requiredVerifiedWins: 50, colorHex: '#9EA7B3', accentHex: '#D5DCE6'),
    RelicTier(id: 'relic_golden', name: 'Golden Relic', requiredVerifiedWins: 100, colorHex: '#C9A646', accentHex: '#F0D67D'),
    RelicTier(id: 'relic_platinum', name: 'Platinum Relic', requiredVerifiedWins: 250, colorHex: '#7FA8B8', accentHex: '#C4E2EE'),
    RelicTier(id: 'relic_diamond', name: 'Diamond Relic', requiredVerifiedWins: 500, colorHex: '#4EB2DE', accentHex: '#9FE2FF'),
    RelicTier(id: 'relic_royal', name: 'Royal Relic', requiredVerifiedWins: 1000, colorHex: '#9363C9', accentHex: '#C8A4F2'),
    RelicTier(id: 'relic_mythic', name: 'Mythic Relic', requiredVerifiedWins: 2000, colorHex: '#D95F6A', accentHex: '#F59EA6'),
    RelicTier(id: 'relic_celestial', name: 'Celestial Relic', requiredVerifiedWins: 4000, colorHex: '#E2B94D', accentHex: '#FFF0A8'),
    RelicTier(id: 'relic_ascendant', name: 'Ascendant Relic', requiredVerifiedWins: 10000, colorHex: '#E8D5FF', accentHex: '#FFD972'),
  ];

  static Future<List<RelicTier>> loadFromAssets() async {
    try {
      final raw = await rootBundle.loadString('assets/config/relics.v1.json');
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return (json['tiers'] as List<dynamic>)
          .map((e) => RelicTier.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return defaultTiers;
    }
  }

  static RelicProgress evaluate(int verifiedRankedWins, {List<RelicTier>? tiers}) {
    final list = tiers ?? defaultTiers;
    final unlocked = list.where((t) => verifiedRankedWins >= t.requiredVerifiedWins).toList();
    final current = unlocked.isNotEmpty ? unlocked.last : list.first;
    RelicTier? next;
    for (final t in list) {
      if (t.requiredVerifiedWins > verifiedRankedWins) {
        next = t;
        break;
      }
    }
    return RelicProgress(
      currentHighest: current,
      nextTier: next,
      verifiedWins: verifiedRankedWins,
      unlockedTiers: unlocked,
    );
  }

  static RelicTier tierById(String id, {List<RelicTier>? tiers}) {
    final list = tiers ?? defaultTiers;
    for (final t in list) {
      if (t.id == id) return t;
    }
    return list.first;
  }
}
