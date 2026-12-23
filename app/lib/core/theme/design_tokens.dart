import 'package:material_ui/material_ui.dart';

/// Centralized reusable design tokens for Chess Ascendra.
/// Restrained deep-blue, ivory, mint & amber palette matching the official redesign.
class AscendraSpace {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 28;
  static const double sideMargin = 18;
}

class AscendraRadii {
  static const double sm = 8;
  static const double md = 10;
  static const double lg = 13;
  static const double xl = 20;
  static const double sheet = 25;
  static const double pill = 999;
}

class AscendraDurations {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration normal = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 300);
  static const Duration splash = Duration(milliseconds: 550);
  static const Duration journeyJump = Duration(milliseconds: 650);
}

class AscendraIconSizes {
  static const double relicTiny = 16;
  static const double relicInline = 20;
  static const double sm = 18;
  static const double md = 22;
  static const double lg = 28;
}

class AscendraTypography {
  static const String sansFamily = 'DMSans';
  static const String serifFamily = 'Fraunces';
  static const List<String> fallback = ['Noto Sans Devanagari', 'sans-serif'];
}

class AscendraColors {
  // Restrained deep-blue redesign palette (Dark)
  static const Color bgDark = Color(0xFF0D1D29);
  static const Color navDark = Color(0xFF102331);
  static const Color surfaceDark = Color(0xFF172C3B);
  static const Color panelDark = Color(0xFF152A39);
  static const Color cardDark = Color(0xFF172C3B);
  static const Color cardElevatedDark = Color(0xFF1E3748);
  static const Color borderDark = Color(0xFF2A3D4B);

  // Brand accents: Mint (active / primary CTA) & Amber (earned progress)
  static const Color mint = Color(0xFF80E3CF);
  static const Color mintBright = Color(0xFF95F5DD);
  static const Color onMint = Color(0xFF0C2A2B);
  static const Color amber = Color(0xFFF7C971);
  static const Color onAmber = Color(0xFF1B1406);
  static const Color ivory = Color(0xFFF4F5ED);
  static const Color slate = Color(0xFFA9BCCB);

  // Compatibility aliases mapped cleanly to the new amber accent
  static const Color gold = amber;
  static const Color goldSoft = Color(0xFFFBE0A6);
  static const Color goldMuted = Color(0xFF8A6F37);

  // Standard classic chessboard palette
  static const Color boardLightDefault = Color(0xFFE4DCCB);
  static const Color boardDarkDefault = Color(0xFF6B806E);
  static const Color boardLightHighlight = Color(0xFFE8D16B);
  static const Color boardDarkHighlight = Color(0xFFBCAA44);
  static const Color checkRed = Color(0xFFD94A4A);

  // Semantic colors
  static const Color success = Color(0xFF5FC9A1);
  static const Color warning = Color(0xFFF7C971);
  static const Color danger = Color(0xFFE0645E);
  static const Color info = Color(0xFF72B6E0);

  // Text (Dark)
  static const Color textPrimaryDark = ivory;
  static const Color textSecondaryDark = slate;

  // Light theme palette (deliberately matched ivory / deep slate / teal-mint / bronze-amber)
  static const Color bgLight = Color(0xFFF4F5ED);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color cardLight = Color(0xFFECEFE9);
  static const Color cardElevatedLight = Color(0xFFE2E7E0);
  static const Color borderLight = Color(0xFFC9D4DA);
  static const Color textPrimaryLight = Color(0xFF0D1D29);
  static const Color textSecondaryLight = Color(0xFF445A6B);
  static const Color mintLight = Color(0xFF0F6B5F);
  static const Color amberLight = Color(0xFF9A660F);

  // High-contrast board & UI overrides
  static const Color hcBg = Color(0xFF000000);
  static const Color hcSurface = Color(0xFF0D0D0D);
  static const Color hcBorder = Color(0xFFFFFFFF);
  static const Color hcMint = Color(0xFF73FFE0);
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
    final val = int.tryParse(clean, radix: 16);
    if (val != null) return Color(val);
  }
  return fallback;
}
