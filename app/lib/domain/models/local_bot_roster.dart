import 'bot_model.dart';

/// Fictional, offline practice opponents. Ratings are in-game targets, not
/// claims about the chess ratings or playing styles of namesakes.
class LocalBotProfile {
  final String name;
  final String countryCode;
  final String style;
  final int avatarSeed;
  final int rating;

  const LocalBotProfile(this.name, this.countryCode, this.style, this.avatarSeed,
      {this.rating = 400});

  bool get isInfinityBoss => name == 'Narendra Modi';
  String get ratingLabel => isInfinityBoss ? '∞' : '$rating';

  BotEntry toBot() {
    final slug = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    final tactical = style == 'Tactical' || style == 'Aggressive';
    return BotEntry(
      order: 0,
      id: 'local-$slug',
      kingName: name,
      armyId: 'standard',
      armyName: 'Local opponent',
      targetElo: rating,
      difficultyTier: rating >= 1600 ? 'Advanced' : 'Beginner',
      personality: style,
      playingStyle: style,
      description: 'Fictional $style practice opponent.',
      requiredConquestWins: 0,
      requiredOnlineGamesGate: 0,
      pointsPrice: 0,
      veteranGamesRequired: 0,
      veteranWinsRequired: 0,
      isFinalBoss: false,
      titles: const {},
      pieceDirectory: 'standard',
      engineProfile: BotEngineProfile(
        searchDepth: isInfinityBoss ? 3 : rating >= 1600 ? 3 : 1,
        skillLevel: isInfinityBoss ? 20 : (rating ~/ 140).clamp(1, 20).toInt(),
        movetimeMs: rating >= 1600 ? 250 : 80,
        blunderRate: isInfinityBoss ? 0 : ((3200 - rating) / 7000).clamp(0.01, 0.40).toDouble(),
        inaccuracyRate: isInfinityBoss ? 0 : ((3200 - rating) / 9000).clamp(0.02, 0.30).toDouble(),
        topMoveTemperature: tactical ? 0.8 : 0.6,
        thinkTimeMinMs: 250,
        thinkTimeMaxMs: 700,
        openingBookDepth: 0,
        maiaTargetRating: null,
      ),
    );
  }
}

const localBotRoster = <LocalBotProfile>[
  LocalBotProfile('Hari Khatri', 'IN', 'Balanced', 0, rating: 1600),
  LocalBotProfile('Krishna Kunal V', 'IN', 'Tactical', 1),
  LocalBotProfile('Kajal Khatri', 'IN', 'Positional', 2),
  LocalBotProfile('Manish Rana', 'IN', 'Aggressive', 3),
  LocalBotProfile('Devprakash', 'IN', 'Defensive', 4),
  LocalBotProfile('Aftab', 'IN', 'Balanced', 5),
  LocalBotProfile('Alfez', 'IN', 'Gambit-oriented', 6),
  LocalBotProfile('Ayesha', 'IN', 'Positional', 7),
  LocalBotProfile('Kuldeep', 'IN', 'Tactical', 8),
  LocalBotProfile('Elon Musk', 'US', 'Aggressive', 10, rating: 800),
  LocalBotProfile('Bill Gates', 'US', 'Positional', 11, rating: 1200),
  LocalBotProfile('Mark Zuckerberg', 'US', 'Balanced', 12, rating: 1600),
  LocalBotProfile('Oliver Bennett', 'GB', 'Tactical', 13, rating: 600),
  LocalBotProfile('Amelia Laurent', 'FR', 'Defensive', 14, rating: 800),
  LocalBotProfile('Ethan Walker', 'US', 'Balanced', 15, rating: 1000),
  LocalBotProfile('Sofia Weber', 'DE', 'Positional', 16, rating: 1200),
  LocalBotProfile('Luca Moretti', 'IT', 'Aggressive', 17, rating: 1400),
  LocalBotProfile('Clara Martin', 'FR', 'Tactical', 18, rating: 1600),
  LocalBotProfile('Leo Dubois', 'FR', 'Defensive', 19, rating: 1800),
  LocalBotProfile('Hana Mori', 'JP', 'Gambit-oriented', 20, rating: 2000),
  LocalBotProfile('Erik Lind', 'SE', 'Balanced', 21, rating: 2200),
  LocalBotProfile('Ines Torres', 'ES', 'Positional', 22, rating: 2400),
  LocalBotProfile('Omar Haddad', 'LB', 'Tactical', 23, rating: 2600),
  LocalBotProfile('Lina Berg', 'NO', 'Defensive', 24, rating: 2800),
  LocalBotProfile('Mateo Cruz', 'MX', 'Balanced', 25, rating: 600),
  LocalBotProfile('Nora Fischer', 'DE', 'Aggressive', 26, rating: 800),
  LocalBotProfile('Theo Martin', 'CA', 'Positional', 27, rating: 1000),
  LocalBotProfile('Eva Novak', 'CZ', 'Tactical', 28, rating: 1200),
  LocalBotProfile('Alex Silva', 'BR', 'Defensive', 29, rating: 1400),
  LocalBotProfile('Oliver Reed', 'GB', 'Balanced', 30, rating: 1600),
  LocalBotProfile('Amelia Brooks', 'GB', 'Tactical', 31, rating: 1800),
  LocalBotProfile('Noah Carter', 'US', 'Positional', 32, rating: 2000),
  LocalBotProfile('Mia Rivera', 'US', 'Aggressive', 33, rating: 2200),
  LocalBotProfile('Lucas Silva', 'BR', 'Gambit-oriented', 34, rating: 2400),
  LocalBotProfile('Sofia Costa', 'BR', 'Defensive', 35, rating: 2600),
  LocalBotProfile('Liam Martin', 'CA', 'Balanced', 36, rating: 2800),
  LocalBotProfile('Emma Laurent', 'FR', 'Positional', 37, rating: 3000),
  LocalBotProfile('Leo Fischer', 'DE', 'Tactical', 38, rating: 600),
  LocalBotProfile('Isabella Rossi', 'IT', 'Defensive', 39, rating: 800),
  LocalBotProfile('Haru Sato', 'JP', 'Balanced', 40, rating: 1000),
  LocalBotProfile('Yuna Mori', 'JP', 'Positional', 41, rating: 1200),
  LocalBotProfile('Min Park', 'KR', 'Tactical', 42, rating: 1400),
  LocalBotProfile('Amir Rahman', 'BD', 'Aggressive', 43, rating: 1600),
  LocalBotProfile('Nisha Thapa', 'NP', 'Defensive', 44, rating: 1800),
  LocalBotProfile('Danyal Mir', 'PK', 'Balanced', 45, rating: 2000),
  LocalBotProfile('Diego Vega', 'MX', 'Gambit-oriented', 46, rating: 2200),
  LocalBotProfile('Lucia Santos', 'ES', 'Positional', 47, rating: 2400),
  LocalBotProfile('Theo Brooks', 'AU', 'Tactical', 48, rating: 2600),
  LocalBotProfile('Aisha Okafor', 'NG', 'Defensive', 49, rating: 2800),
  LocalBotProfile('Narendra Modi', 'IN', 'Defensive', 9, rating: 3200),
];

LocalBotProfile? localBotForId(String? id) {
  if (id == null || !id.startsWith('local-')) return null;
  for (final bot in localBotRoster) {
    if (bot.toBot().id == id) return bot;
  }
  return null;
}
