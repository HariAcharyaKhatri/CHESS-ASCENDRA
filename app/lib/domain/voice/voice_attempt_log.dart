import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Text-only record of one voice recognition attempt. Never stores audio.
class VoiceAttemptEntry {
  final DateTime timestamp;
  final String engine;
  final List<String> alternatives;
  final String? chosenMove;
  final String result;

  const VoiceAttemptEntry({
    required this.timestamp,
    required this.engine,
    required this.alternatives,
    this.chosenMove,
    required this.result,
  });

  Map<String, dynamic> toJson() => {
        'timestamp': timestamp.toIso8601String(),
        'engine': engine,
        'alternatives': alternatives,
        'chosenMove': chosenMove,
        'result': result,
      };

  factory VoiceAttemptEntry.fromJson(Map<String, dynamic> json) => VoiceAttemptEntry(
        timestamp: DateTime.tryParse(json['timestamp']?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
        engine: json['engine']?.toString() ?? 'unknown',
        alternatives: (json['alternatives'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(growable: false),
        chosenMove: json['chosenMove']?.toString(),
        result: json['result']?.toString() ?? '',
      );

  String formatClock() {
    final h = timestamp.hour.toString().padLeft(2, '0');
    final m = timestamp.minute.toString().padLeft(2, '0');
    final s = timestamp.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  String formatLine() {
    final alts = alternatives.isEmpty ? '(none)' : alternatives.map((a) => '"$a"').join(', ');
    final chosen = chosenMove == null || chosenMove!.isEmpty ? '-' : chosenMove!;
    return '[${formatClock()}] [$engine] alts=[$alts] chosen=$chosen result=$result';
  }
}

/// Bounded in-memory + SharedPreferences log of the last 30 voice attempts (no audio).
class VoiceAttemptLog extends ChangeNotifier {
  static const int maxEntries = 30;
  static const String _prefsKey = 'voice_attempt_log_v1';
  static final VoiceAttemptLog instance = VoiceAttemptLog();

  final bool persist;
  final List<VoiceAttemptEntry> _entries = [];
  bool _loaded = false;

  VoiceAttemptLog({this.persist = true});

  List<VoiceAttemptEntry> get entries => List.unmodifiable(_entries);

  Future<void> load() async {
    if (_loaded || !persist) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      _entries
        ..clear()
        ..addAll(
          decoded
              .whereType<Map<String, dynamic>>()
              .map(VoiceAttemptEntry.fromJson)
              .take(maxEntries),
        );
      notifyListeners();
    } catch (_) {}
  }

  void record({
    required String engine,
    required List<String> alternatives,
    String? chosenMove,
    required String result,
    DateTime? timestamp,
  }) {
    final entry = VoiceAttemptEntry(
      timestamp: timestamp ?? DateTime.now(),
      engine: engine,
      alternatives: List<String>.unmodifiable(alternatives),
      chosenMove: chosenMove,
      result: result,
    );
    _entries.insert(0, entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(maxEntries, _entries.length);
    }
    notifyListeners();
    if (persist) {
      unawaited(_save());
    }
  }

  void clear() {
    _entries.clear();
    notifyListeners();
    if (persist) {
      unawaited(_save());
    }
  }

  String formatForClipboard() {
    if (_entries.isEmpty) return 'No voice attempts logged.';
    return _entries.map((e) => e.formatLine()).join('\n');
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode(_entries.map((e) => e.toJson()).toList(growable: false)),
      );
    } catch (_) {}
  }
}
