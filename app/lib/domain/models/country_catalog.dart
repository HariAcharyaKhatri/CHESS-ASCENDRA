class CountryInfo {
  final String code;
  final String name;
  final String flag;

  const CountryInfo({required this.code, required this.name, required this.flag});

  static const unspecified = CountryInfo(code: 'UN', name: 'International / Unspecified', flag: '🏳️');

  static const List<CountryInfo> all = [
    unspecified,
    CountryInfo(code: 'IN', name: 'India', flag: '🇮🇳'),
    CountryInfo(code: 'NP', name: 'Nepal', flag: '🇳🇵'),
    CountryInfo(code: 'US', name: 'United States', flag: '🇺🇸'),
    CountryInfo(code: 'GB', name: 'United Kingdom', flag: '🇬🇧'),
    CountryInfo(code: 'DE', name: 'Germany', flag: '🇩🇪'),
    CountryInfo(code: 'FR', name: 'France', flag: '🇫🇷'),
    CountryInfo(code: 'RU', name: 'Russia', flag: '🇷🇺'),
    CountryInfo(code: 'JP', name: 'Japan', flag: '🇯🇵'),
    CountryInfo(code: 'CN', name: 'China', flag: '🇨🇳'),
    CountryInfo(code: 'BR', name: 'Brazil', flag: '🇧🇷'),
    CountryInfo(code: 'CA', name: 'Canada', flag: '🇨🇦'),
    CountryInfo(code: 'AU', name: 'Australia', flag: '🇦🇺'),
    CountryInfo(code: 'NO', name: 'Norway', flag: '🇳🇴'),
    CountryInfo(code: 'ES', name: 'Spain', flag: '🇪🇸'),
    CountryInfo(code: 'IT', name: 'Italy', flag: '🇮🇹'),
    CountryInfo(code: 'BD', name: 'Bangladesh', flag: '🇧🇩'),
    CountryInfo(code: 'ID', name: 'Indonesia', flag: '🇮🇩'),
    CountryInfo(code: 'VN', name: 'Vietnam', flag: '🇻🇳'),
    CountryInfo(code: 'PH', name: 'Philippines', flag: '🇵🇭'),
    CountryInfo(code: 'KR', name: 'South Korea', flag: '🇰🇷'),
    CountryInfo(code: 'NL', name: 'Netherlands', flag: '🇳🇱'),
    CountryInfo(code: 'SE', name: 'Sweden', flag: '🇸🇪'),
    CountryInfo(code: 'PL', name: 'Poland', flag: '🇵🇱'),
    CountryInfo(code: 'UA', name: 'Ukraine', flag: '🇺🇦'),
    CountryInfo(code: 'AR', name: 'Argentina', flag: '🇦🇷'),
    CountryInfo(code: 'MX', name: 'Mexico', flag: '🇲🇽'),
    CountryInfo(code: 'TH', name: 'Thailand', flag: '🇹🇭'),
    CountryInfo(code: 'EG', name: 'Egypt', flag: '🇪🇬'),
    CountryInfo(code: 'PT', name: 'Portugal', flag: '🇵🇹'),
    CountryInfo(code: 'SG', name: 'Singapore', flag: '🇸🇬'),
    CountryInfo(code: 'PK', name: 'Pakistan', flag: '🇵🇰'),
    CountryInfo(code: 'LK', name: 'Sri Lanka', flag: '🇱🇰'),
    CountryInfo(code: 'TR', name: 'Turkey', flag: '🇹🇷'),
    CountryInfo(code: 'NZ', name: 'New Zealand', flag: '🇳🇿'),
    CountryInfo(code: 'CH', name: 'Switzerland', flag: '🇨🇭'),
  ];

  static CountryInfo byCode(String? code) {
    final norm = (code ?? 'UN').trim().toUpperCase();
    for (final c in all) {
      if (c.code == norm) return c;
    }
    return unspecified;
  }
}
