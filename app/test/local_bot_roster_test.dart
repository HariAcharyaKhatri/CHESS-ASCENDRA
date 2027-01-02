import 'dart:io';
import 'package:chess_ascendra/domain/models/local_bot_roster.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('offline Ascendra-250 roster has 250 unique bots, bundled WebP portraits, and intact campaign IDs', () {
    expect(localBotRoster.length, 250);
    final ids = localBotRoster.map((p) => p.toBot().id).toSet();
    expect(ids.length, 250);
    expect(ids.every((id) => id.startsWith('local-')), isTrue);
    expect(localBotRoster.first.name, 'Hari Khatri');
    expect(localBotRoster.first.rating, 1600);
    expect(localBotRoster.first.hasCrown, isTrue);

    expect(localBotRoster.where((p) => p.category == 'Beginner').length, 38);
    expect(localBotRoster.where((p) => p.category == 'Intermediate').length, 39);
    expect(localBotRoster.where((p) => p.category == 'Advanced').length, 37);
    expect(localBotRoster.where((p) => p.category == 'Master').length, 35);
    expect(localBotRoster.where((p) => p.category == 'Indian GMs').length, 100);
    expect(localBotRoster.where((p) => p.category == 'Final Boss').length, 1);

    final gms = localBotRoster.where((p) => p.isGrandmaster).toList();
    expect(gms.length, 100);
    expect(gms.every((p) => p.peakElo != null && p.peakLabel != null && (p.fideUrl?.startsWith('https://') ?? false)), isTrue);

    final boss = localBotRoster.firstWhere((p) => p.isInfinityBoss);
    expect(boss.name, 'Narendra Modi');
    expect(boss.rating, 3200);
    expect(boss.ratingLabel, '∞');

    // Configured engine difficulty scales monotonically from Beginner to Final Boss.
    final beginner = localBotRoster.firstWhere((p) => p.category == 'Beginner').toBot().engineProfile;
    final intermediate = localBotRoster.firstWhere((p) => p.rating == 1200).toBot().engineProfile;
    final gmTop = localBotForId('local-viswanathan-anand')!.toBot().engineProfile;
    final bossEng = boss.toBot().engineProfile;
    expect(beginner.movetimeMs, lessThan(intermediate.movetimeMs));
    expect(intermediate.movetimeMs, lessThan(gmTop.movetimeMs));
    expect(gmTop.movetimeMs, lessThan(bossEng.movetimeMs));
    expect(bossEng.blunderRate, 0);
    expect(bossEng.inaccuracyRate, 0);
    expect(gmTop.blunderRate, lessThan(beginner.blunderRate));

    for (final bot in localBotRoster) {
      expect(bot.avatarAsset, isNotNull);
      expect(File(bot.avatarAsset!).existsSync(), isTrue, reason: 'Missing ${bot.avatarAsset}');
    }

    expect(localBotForId('local-hari-khatri')?.countryCode, 'IN');
    expect(localBotForId('local-viswanathan-anand')?.isGrandmaster, isTrue);
    expect(localBotForId('bot_fang_800'), isNull);
    expect(localBotRoster.every((p) => p.toBot().order == 0), isTrue);
  });
}
