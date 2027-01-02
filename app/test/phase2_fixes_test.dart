import 'package:chess_ascendra/domain/models/country_catalog.dart';
import 'package:chess_ascendra/domain/models/username_validator.dart';
import 'package:chess_ascendra/features/online/online_gameplay_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('UsernameValidator matches backend rules strictly', () {
    expect(UsernameValidator.validate('ab').valid, false);
    expect(UsernameValidator.validate('a' * 25).valid, false);
    expect(UsernameValidator.validate('bad name').valid, false);
    expect(UsernameValidator.validate('bad-name!').valid, false);
    expect(UsernameValidator.validate('Admin').valid, false);
    expect(UsernameValidator.validate('ascendra').valid, false);
    expect(UsernameValidator.validate('Hari_99').valid, true);
    expect(UsernameValidator.validate('9Hari').valid, false);
    expect(UsernameValidator.validate('_Hari').valid, false);
    expect(UsernameValidator.validate('  Player_1  ').normalized, 'Player_1');
  });

  test('MatchParticipant safely resolves display names and country flags without blanks', () {
    final p1 = MatchParticipant.fromJson({
      'id': 'u1',
      'username': 'Alpha_Player',
      'displayName': '',
      'countryCode': 'IN',
      'rating': 1425.6,
      'isAi': false,
      'online': true,
    });
    expect(p1.displayName, 'Alpha_Player');
    expect(p1.countryFlag, '🇮🇳');
    expect(p1.rating, 1426);

    final p2 = MatchParticipant.fromJson({});
    expect(p2.displayName, 'Player');
    expect(p2.countryCode, 'UN');
    expect(p2.online, true);
  });

  test('Expanded CountryInfo catalog covers 100+ ISO countries with safe fallback', () {
    expect(CountryInfo.all.length, greaterThanOrEqualTo(100));
    expect(CountryInfo.byCode('IN').name, 'India');
    expect(CountryInfo.byCode('MY').name, 'Malaysia');
    expect(CountryInfo.byCode('NP').flag, '🇳🇵');
    expect(CountryInfo.byCode('ZZ').code, 'UN');
  });
}
