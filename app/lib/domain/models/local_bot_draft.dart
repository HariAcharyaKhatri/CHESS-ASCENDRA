import 'bot_model.dart';

/// One unfinished offline bot game per local account. Never a rated result.
class LocalBotDraft {
  final String id, botId, side, startedAt;
  final List<String> moves;
  final TimeControlPreset time;
  final bool hints, takebacks;
  final int whiteMs, blackMs, hintsUsed, takebacksUsed;
  final List<({int white, int black})> clockHistory;
  const LocalBotDraft({
    required this.id, required this.botId, required this.side,
    required this.startedAt, required this.moves, required this.time,
    required this.hints, required this.takebacks, required this.whiteMs,
    required this.blackMs, required this.hintsUsed, required this.takebacksUsed,
    required this.clockHistory,
  });

  Map<String, dynamic> toJson() => {
    'id': id, 'botId': botId, 'side': side, 'startedAt': startedAt,
    'moves': moves, 'time': {'label': time.label, 'category': time.category.name,
      'initial': time.initialSeconds, 'increment': time.incrementSeconds},
    'hints': hints, 'takebacks': takebacks, 'whiteMs': whiteMs, 'blackMs': blackMs,
    'hintsUsed': hintsUsed, 'takebacksUsed': takebacksUsed,
    'clocks': [for (final c in clockHistory) [c.white, c.black]],
  };

  static LocalBotDraft? fromJson(Map<String, dynamic>? j) {
    if (j == null) return null;
    try {
      final t = Map<String, dynamic>.from(j['time'] as Map);
      final side = j['side'] as String;
      final moves = List<String>.from(j['moves'] as List);
      if (!['white', 'black'].contains(side) || moves.length > 2000 ||
          moves.any((m) => !RegExp(r'^[a-h][1-8][a-h][1-8][qrbn]?$').hasMatch(m))) {
        return null;
      }
      final initial = t['initial'] as int, increment = t['increment'] as int;
      if (initial < 0 || initial > 86400 || increment < 0 || increment > 3600) return null;
      final category = TimeCategory.values.byName(t['category'] as String);
      return LocalBotDraft(id: j['id'] as String, botId: j['botId'] as String,
        side: side, startedAt: DateTime.parse(j['startedAt'] as String).toUtc().toIso8601String(),
        moves: moves, time: TimeControlPreset(label: t['label'] as String,
          category: category, initialSeconds: initial, incrementSeconds: increment),
        hints: j['hints'] as bool, takebacks: j['takebacks'] as bool,
        whiteMs: (j['whiteMs'] as int).clamp(0, 999999999).toInt(),
        blackMs: (j['blackMs'] as int).clamp(0, 999999999).toInt(),
        hintsUsed: (j['hintsUsed'] as int).clamp(0, 100000).toInt(),
        takebacksUsed: (j['takebacksUsed'] as int).clamp(0, 100000).toInt(),
        clockHistory: [for (final c in j['clocks'] as List)
          if (c is List && c.length == 2 && c[0] is int && c[1] is int)
            (white: (c[0] as int).clamp(0, 999999999).toInt(),
             black: (c[1] as int).clamp(0, 999999999).toInt())],
      );
    } catch (_) { return null; }
  }
}
