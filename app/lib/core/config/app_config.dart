import 'dart:convert';
import 'package:flutter/services.dart';
import '../../domain/cosmetics/cosmetics_models.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/relics/relic_system.dart';
import '../../domain/services/kingdoms_pack_manifest.dart';

class AppRegistryConfig {
  final String registryVersion;
  final List<BotEntry> bots;
  final Map<int, int> onlineGatesByElo;
  final List<TimeControlPreset> timeControls;
  final int baseStepXp;
  final bool developmentPlaceholderMode;
  final Map<String, ArmyThemeManifest> armyThemes;
  final List<RelicTier> relicTiers;
  final KingdomsPackManifest? kingdomsPack;

  const AppRegistryConfig({
    required this.registryVersion,
    required this.bots,
    required this.onlineGatesByElo,
    required this.timeControls,
    required this.baseStepXp,
    required this.developmentPlaceholderMode,
    this.armyThemes = const {'standard': ArmyThemeManifest.standard},
    this.relicTiers = RelicSystem.defaultTiers,
    this.kingdomsPack,
  });

  ArmyThemeManifest themeFor(String armyId, {bool highContrast = false}) {
    if (highContrast) return ArmyThemeManifest.highContrast;
    return armyThemes[armyId] ?? ArmyThemeManifest.standard;
  }

  BotEntry? botById(String id) {
    for (final b in bots) {
      if (b.id == id) return b;
    }
    return null;
  }

  BotEntry? botByArmyId(String armyId) {
    for (final b in bots) {
      if (b.armyId == armyId) return b;
    }
    return null;
  }

  int onlineGateForElo(int elo) => onlineGatesByElo[elo] ?? 0;

  static Future<AppRegistryConfig> loadFromAssets() async {
    final regRaw = await rootBundle.loadString('assets/config/bot_army_registry.v1.json');
    final econRaw = await rootBundle.loadString('assets/config/reward_economy.v1.json');
    final gatesRaw = await rootBundle.loadString('assets/config/progression_gates.v1.json');
    final manifestRaw = await rootBundle.loadString('assets/manifests/armies_manifest.json');
    final themes = await ArmyThemeManifest.loadAllFromAssets();
    final relics = await RelicSystem.loadFromAssets();
    final pack = await KingdomsPackManifest.loadFromAssets();
    return parseFromJsonStrings(
      registryJson: regRaw,
      economyJson: econRaw,
      gatesJson: gatesRaw,
      manifestJson: manifestRaw,
      armyThemes: themes,
      relicTiers: relics,
      kingdomsPack: pack,
    );
  }

  static AppRegistryConfig parseFromJsonStrings({
    required String registryJson,
    required String economyJson,
    required String gatesJson,
    required String manifestJson,
    Map<String, ArmyThemeManifest>? armyThemes,
    List<RelicTier>? relicTiers,
    KingdomsPackManifest? kingdomsPack,
  }) {
    final reg = jsonDecode(registryJson) as Map<String, dynamic>;
    final econ = jsonDecode(economyJson) as Map<String, dynamic>;
    final gates = jsonDecode(gatesJson) as Map<String, dynamic>;
    final manifest = jsonDecode(manifestJson) as Map<String, dynamic>;

    final bots = (reg['bots'] as List<dynamic>)
        .map((e) => BotEntry.fromJson(e as Map<String, dynamic>))
        .toList();

    final gatesMapRaw = gates['onlineGatesByElo'] as Map<String, dynamic>;
    final gatesMap = gatesMapRaw.map((k, v) => MapEntry(int.parse(k), v as int));

    final tcRaw = econ['timeControlCategories'] as Map<String, dynamic>;
    final presets = <TimeControlPreset>[];
    for (final cat in ['bullet', 'blitz', 'rapid', 'classical']) {
      final enumCat = switch (cat) {
        'bullet' => TimeCategory.bullet,
        'blitz' => TimeCategory.blitz,
        'rapid' => TimeCategory.rapid,
        _ => TimeCategory.classical,
      };
      for (final item in (tcRaw[cat] as List<dynamic>)) {
        final m = item as Map<String, dynamic>;
        presets.add(TimeControlPreset(
          label: m['label'] as String,
          category: enumCat,
          initialSeconds: m['initialSeconds'] as int,
          incrementSeconds: m['incrementSeconds'] as int,
        ));
      }
    }

    final levelCurve = econ['levelCurve'] as Map<String, dynamic>;

    return AppRegistryConfig(
      registryVersion: reg['registryVersion'] as String,
      bots: bots,
      onlineGatesByElo: gatesMap,
      timeControls: presets,
      baseStepXp: levelCurve['baseStepXp'] as int? ?? 100,
      developmentPlaceholderMode: manifest['developmentPlaceholderMode'] as bool? ?? true,
      armyThemes: armyThemes ?? const {'standard': ArmyThemeManifest.standard},
      relicTiers: relicTiers ?? RelicSystem.defaultTiers,
      kingdomsPack: kingdomsPack,
    );
  }
}
