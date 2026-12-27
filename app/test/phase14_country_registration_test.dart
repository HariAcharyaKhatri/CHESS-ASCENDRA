import 'package:flutter_test/flutter_test.dart';
import 'package:chess_ascendra/domain/models/country_catalog.dart';

void main() {
  test('country suggestion uses only an explicit supported device region', () {
    expect(CountryInfo.suggestFromRegion('IN')?.code, 'IN');
    expect(CountryInfo.suggestFromRegion('np')?.code, 'NP');
    expect(CountryInfo.suggestFromRegion('UN'), isNull);
    expect(CountryInfo.suggestFromRegion(null), isNull);
    expect(CountryInfo.suggestFromRegion(''), isNull);
    expect(CountryInfo.suggestFromRegion('ZZ'), isNull);
  });
}
