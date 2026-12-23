import 'package:material_ui/material_ui.dart';

/// Centralized reusable design tokens for Chess Ascendra.
/// Restrained royal fantasy palette — charcoal, obsidian, muted gold, warm ivory.
class AscendraSpace {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 28;
}

class AscendraRadii {
  static const double sm = 8;
  static const double md = 10;
  static const double lg = 12;
  static const double xl = 16;
  static const double pill = 999;
}

class AscendraDurations {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration normal = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 300);
  static const Duration splash = Duration(milliseconds: 550);
}

class AscendraIconSizes {
  static const double relicTiny = 16;
  static const double relicInline = 20;
  static const double sm = 18;
  static const double md = 22;
  static const double lg = 28;
}

class AscendraColors {
  // Deep charcoal & obsidian dark palette
  static const Color bgDark = Color(0xFF0B0D11);
  static const Color surfaceDark = Color(0xFF13171F);
  static const Color cardDark = Color(0xFF191E28);
  static const Color cardElevatedDark = Color(0xFF212734);
  static const Color borderDark = Color(0xFF2C3444);

  // Restrained royal gold & ivory accents
  static const Color gold = Color(0xFFC9A646);
  static const Color goldSoft = Color(0xFFE5CC7A);
  static const Color goldMuted = Color(0xFF7D6626);
  static const Color ivory = Color(0xFFF2EFE9);

  // Standard classic chessboard palette
  static const Color boardLightDefault = Color(0xFFE4DCCB);
  static const Color boardDarkDefault = Color(0xFF6B806E);
  static const Color boardLightHighlight = Color(0xFFE8D16B);
  static const Color boardDarkHighlight = Color(0xFFBCAA44);
  static const Color checkRed = Color(0xFFD94A4A);

  // Semantic colors
  static const Color success = Color(0xFF4CA873);
  static const Color warning = Color(0xFFE0A43E);
  static const Color danger = Color(0xFFD9534F);
  static const Color info = Color(0xFF5B9BD5);

  // Text (Dark)
  static const Color textPrimaryDark = Color(0xFFF2EFE9);
  static const Color textSecondaryDark = Color(0xFFA0A9BA);

  // Light theme palette
  static const Color bgLight = Color(0xFFF5F2EC);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color cardLight = Color(0xFFFAF8F4);
  static const Color borderLight = Color(0xFFD9D2C4);
  static const Color textPrimaryLight = Color(0xFF15181E);
  static const Color textSecondaryLight = Color(0xFF535B6B);
  static const Color bronzeLight = Color(0xFF7F5F10);

  // High-contrast board & UI overrides
  static const Color hcBg = Color(0xFF000000);
  static const Color hcSurface = Color(0xFF0E0E0E);
  static const Color hcBorder = Color(0xFFFFFFFF);
  static const Color hcGold = Color(0xFFFFD84D);
  static const Color hcBoardLight = Color(0xFFFFFFFF);
  static const Color hcBoardDark = Color(0xFF2D4739);
}

Color parseHexColor(String hex, {Color fallback = const Color(0xFF6B7280)}) {
  final clean = hex.trim().replaceFirst('#', '');
  if (clean.length == 6) {
    final val = int.tryParse('FF$clean', radix: 16);
    if (val != null) return Color(val);
  } else if (clean.length == 8) {
    // Support #RRGGBBAA or #AARRGGBB gracefully
    final val = int.tryParse(clean, radix: 16);
    if (val != null) return Color(val);
  }
  return fallback;
}
