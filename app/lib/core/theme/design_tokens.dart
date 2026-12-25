import 'package:material_ui/material_ui.dart';

/// Centralized reusable design tokens for Chess Ascendra — Phase 3.
/// Mature, competitive **Ascendra Graphite & Sage** identity:
/// restrained charcoal/graphite surfaces, calm sage interactive controls,
/// classic sage/cream default board, and selective Kingdom gold reserved for
/// Campaign, Kingdoms, and Relics.
class AscendraSpace {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 28;
  static const double sideMargin = 14;
}

class AscendraRadii {
  static const double sm = 6;
  static const double md = 8;
  static const double lg = 10;
  static const double xl = 14;
  static const double sheet = 20;
  static const double pill = 999;
}

class AscendraDurations {
  static const Duration fast = Duration(milliseconds: 140);
  static const Duration normal = Duration(milliseconds: 200);
  static const Duration slow = Duration(milliseconds: 280);
  static const Duration splash = Duration(milliseconds: 500);
  static const Duration journeyJump = Duration(milliseconds: 600);
}

class AscendraIconSizes {
  static const double relicTiny = 16;
  static const double relicInline = 20;
  static const double sm = 18;
  static const double md = 22;
  static const double lg = 26;
}

class AscendraTypography {
  static const String sansFamily = 'DMSans';
  static const String serifFamily = 'Fraunces';
  static const List<String> fallback = ['Noto Sans Devanagari', 'sans-serif'];
}

class AscendraColors {
  // Midnight Slate & Emerald (Phase 6 unified cross-platform Dark — Default)
  static const Color bgDark = Color(0xFF191E25);
  static const Color navDark = Color(0xFF13171D);
  static const Color surfaceDark = Color(0xFF242C35);
  static const Color panelDark = Color(0xFF1F262E);
  static const Color cardDark = Color(0xFF242C35);
  static const Color cardElevatedDark = Color(0xFF2C3540);
  static const Color borderDark = Color(0xFF39434F);

  // Primary interactive accent (Emerald) & selectively raised primary CTA
  static const Color sage = Color(0xFF70B58B);
  static const Color sageButton = Color(0xFF397C59);
  static const Color mint = sage;
  static const Color mintBright = Color(0xFF82C49C);
  static const Color onMint = Color(0xFF0E1612);

  // Kingdom gold — reserved selectively for Campaign, Kingdoms & Relics
  static const Color amber = Color(0xFFC8AB72);
  static const Color onAmber = Color(0xFF1B160B);
  static const Color ivory = Color(0xFFF1F5F9);
  static const Color slate = Color(0xFFA8B3C0);

  // Compatibility aliases
  static const Color gold = amber;
  static const Color goldSoft = Color(0xFFDEC99E);
  static const Color goldMuted = Color(0xFF7C6B49);

  // Default Ascendra Sage & Cream chessboard (never overrides user-chosen themes)
  static const Color boardLightDefault = Color(0xFFDCE3D5);
  static const Color boardDarkDefault = Color(0xFF789587);
  static const Color boardLightHighlight = Color(0xFFE6D58E);
  static const Color boardDarkHighlight = Color(0xFFB3A95D);
  static const Color checkRed = Color(0xFFE06C75);

  // Semantic colors
  static const Color success = Color(0xFF69A97B);
  static const Color warning = Color(0xFFD5A657);
  static const Color danger = Color(0xFFE06C75);
  static const Color info = Color(0xFF6FA8C7);

  // Text (Dark)
  static const Color textPrimaryDark = ivory;
  static const Color textSecondaryDark = slate;

  // Coherent Light theme palette
  static const Color bgLight = Color(0xFFF3F5F4);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color cardLight = Color(0xFFEAEFED);
  static const Color cardElevatedLight = Color(0xFFE0E7E4);
  static const Color borderLight = Color(0xFFC6D0CC);
  static const Color textPrimaryLight = Color(0xFF1C2024);
  static const Color textSecondaryLight = Color(0xFF4F5A61);
  static const Color mintLight = Color(0xFF3A6351);
  static const Color amberLight = Color(0xFF8A6B32);

  // High-contrast accessibility overrides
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
