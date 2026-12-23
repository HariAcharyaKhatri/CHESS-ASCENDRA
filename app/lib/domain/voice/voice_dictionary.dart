import 'dart:convert';
import 'package:flutter/services.dart';

/// Lazily loads the supplied runtime voice JSON dictionaries (NO CSVs or test fixtures bundled in APK):
/// - `assets/voice/commands.json`: 434 case-sensitive short keys -> 4,084 `ROLE:uci` candidates
/// - `assets/voice/capture_commands.json`: 516 capture keys -> 3,920 `ROLE:uci` candidates
/// - `assets/voice/vocabulary.json`: English, Hindi, Hinglish, NATO phonetic & Devanagari aliases
class VoiceDictionary {
  final Map<String, List<String>> baseCandidates;
  final Map<String, List<String>> captureCandidates;
  final Map<String, List<String>> roleAliases;
  final Map<String, List<String>> fileAliases;
  final Map<String, List<String>> rankAliases;
  final Map<String, List<String>> castleAliases;
  final Set<String> captureKeywords;
  final Set<String> fromKeywords;
  final Set<String> toKeywords;
  final Set<String> promoteKeywords;

  VoiceDictionary({
    required this.baseCandidates,
    required this.captureCandidates,
    required this.roleAliases,
    required this.fileAliases,
    required this.rankAliases,
    required this.castleAliases,
    required this.captureKeywords,
    required this.fromKeywords,
    required this.toKeywords,
    required this.promoteKeywords,
  });

  static VoiceDictionary? _cached;

  static Future<VoiceDictionary> loadFromAssets() async {
    if (_cached != null) return _cached!;
    final cmdsRaw = await rootBundle.loadString('assets/voice/commands.json');
    final capsRaw = await rootBundle.loadString('assets/voice/capture_commands.json');
    final vocabRaw = await rootBundle.loadString('assets/voice/vocabulary.json');
    _cached = parseFromJsonStrings(
      commandsJson: cmdsRaw,
      captureCommandsJson: capsRaw,
      vocabularyJson: vocabRaw,
    );
    return _cached!;
  }

  static VoiceDictionary parseFromJsonStrings({
    required String commandsJson,
    required String captureCommandsJson,
    required String vocabularyJson,
  }) {
    final cmdMap = (jsonDecode(commandsJson) as Map<String, dynamic>)['candidates'] as Map<String, dynamic>;
    final capMap = (jsonDecode(captureCommandsJson) as Map<String, dynamic>)['candidates'] as Map<String, dynamic>;
    final vocab = jsonDecode(vocabularyJson) as Map<String, dynamic>;

    Map<String, List<String>> parseListMap(Map<String, dynamic> raw) => raw.map(
          (k, v) => MapEntry(k, (v as List<dynamic>).map((e) => e.toString()).toList(growable: false)),
        );

    Set<String> parseSet(String key) =>
        ((vocab[key] as List<dynamic>?) ?? const []).map((e) => e.toString().toLowerCase()).toSet();

    return VoiceDictionary(
      baseCandidates: parseListMap(cmdMap),
      captureCandidates: parseListMap(capMap),
      roleAliases: parseListMap((vocab['roles'] as Map<String, dynamic>? ?? const {})),
      fileAliases: parseListMap((vocab['files'] as Map<String, dynamic>? ?? const {})),
      rankAliases: parseListMap((vocab['ranks'] as Map<String, dynamic>? ?? const {})),
      castleAliases: parseListMap((vocab['castle'] as Map<String, dynamic>? ?? const {})),
      captureKeywords: parseSet('captures'),
      fromKeywords: parseSet('from'),
      toKeywords: parseSet('to'),
      promoteKeywords: parseSet('promote'),
    );
  }

  List<String> candidatesForKey(String key, {bool captureOnly = false}) {
    if (captureOnly) {
      return captureCandidates[key] ?? baseCandidates[key] ?? const [];
    }
    return baseCandidates[key] ?? captureCandidates[key] ?? const [];
  }
}
