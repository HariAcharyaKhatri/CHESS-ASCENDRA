import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

/// Lightweight SVG country flag widget (never relies solely on OS emoji fonts!).
/// Tap on mobile reveals the full country name; desktop/accessibility exposes tooltip.
class CountryFlagWidget extends StatelessWidget {
  final String? countryCode;
  final String? countryName;
  final double width;
  final double height;

  const CountryFlagWidget({
    super.key,
    required this.countryCode,
    this.countryName,
    this.width = 20,
    this.height = 15,
  });

  static const Map<String, String> _commonNames = {
    'UN': 'International / Unspecified',
    'IN': 'India',
    'NP': 'Nepal',
    'US': 'United States',
    'GB': 'United Kingdom',
    'DE': 'Germany',
    'FR': 'France',
    'RU': 'Russia',
    'CN': 'China',
    'JP': 'Japan',
    'KR': 'South Korea',
    'BR': 'Brazil',
    'CA': 'Canada',
    'AU': 'Australia',
    'ES': 'Spain',
    'IT': 'Italy',
    'NL': 'Netherlands',
    'SE': 'Sweden',
    'NO': 'Norway',
    'PL': 'Poland',
    'UA': 'Ukraine',
    'TR': 'Turkey',
    'MX': 'Mexico',
    'AR': 'Argentina',
    'BD': 'Bangladesh',
    'PK': 'Pakistan',
    'LK': 'Sri Lanka',
    'BT': 'Bhutan',
    'ID': 'Indonesia',
    'PH': 'Philippines',
    'VN': 'Vietnam',
    'TH': 'Thailand',
    'SG': 'Singapore',
    'MY': 'Malaysia',
    'ZA': 'South Africa',
    'EG': 'Egypt',
    'NG': 'Nigeria',
    'KE': 'Kenya',
  };

  @override
  Widget build(BuildContext context) {
    final code = (countryCode ?? 'UN').trim().toUpperCase();
    final isNeutral = code.isEmpty || code == 'UN' || code.length != 2;
    final label = countryName ?? _commonNames[code] ?? (isNeutral ? 'International / Unspecified' : code);

    final Widget visual = ClipRRect(
      borderRadius: BorderRadius.circular(2.5),
      child: isNeutral
          ? Container(
              width: width,
              height: height,
              color: const Color(0xFF2C3540),
              alignment: Alignment.center,
              child: Icon(Icons.public_rounded, size: height * 0.78, color: const Color(0xFFA8B3C0)),
            )
          : SvgPicture.asset(
              'assets/flags/${code.toLowerCase()}.svg',
              width: width,
              height: height,
              fit: BoxFit.cover,
              placeholderBuilder: (_) => Container(
                width: width,
                height: height,
                color: const Color(0xFF2C3540),
              ),
            ),
    );

    return Tooltip(
      message: label,
      triggerMode: TooltipTriggerMode.tap,
      child: GestureDetector(
        onTap: () {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(label), duration: const Duration(seconds: 2)),
          );
        },
        child: visual,
      ),
    );
  }
}
