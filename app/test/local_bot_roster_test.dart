import 'package:chess_ascendra/domain/models/local_bot_roster.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('local practice roster is unique, offline-only and does not alter campaign ids', () {
    expect(localBotRoster.length, 50);
    final ids = localBotRoster.map((p) => p.toBot().id).toSet();
    expect(ids.length, 50);
    expect(ids.every((id) => id.startsWith('local-')), isTrue);
    expect(localBotRoster.first.name, 'Hari Khatri');
    expect(localBotRoster.first.rating, 1600);
    expect(localBotRoster.where((p) => p.countryCode == 'IN' && p.name != 'Hari Khatri' && !p.isInfinityBoss).every((p) => p.rating == 400), isTrue);
    expect(localBotRoster.where((p) => p.countryCode != 'IN').map((p) => p.rating).toSet().length, greaterThan(5));
    expect(localBotRoster.last.ratingLabel, '∞');
    expect(localBotRoster.where((p) => p.countryCode == 'IN').map((p) => p.name).toList(), [
      'Hari Khatri', 'Krishna Kunal V', 'Kajal Khatri', 'Manish Rana', 'Devprakash',
      'Aftab', 'Alfez', 'Ayesha', 'Kuldeep', 'Narendra Modi',
    ]);
    expect(localBotForId('local-hari-khatri')?.countryCode, 'IN');
    expect(localBotForId('bot_fang_800'), isNull);
    expect(localBotRoster.every((p) => p.toBot().order == 0), isTrue);
  });
}
