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

/// Shared cross-platform application themes (Phase 11 — matches Web `themeSystem.ts`).
enum AscendraThemeId {
  obsidianEmerald,
  classicOlive,
  midnightBlue,
  royalGold,
  graphite,
  ivoryLight,
}

extension AscendraThemeIdMeta on AscendraThemeId {
  String get key => switch (this) {
        AscendraThemeId.obsidianEmerald => 'obsidian_emerald',
        AscendraThemeId.classicOlive => 'classic_olive',
        AscendraThemeId.midnightBlue => 'midnight_blue',
        AscendraThemeId.royalGold => 'royal_gold',
        AscendraThemeId.graphite => 'graphite',
        AscendraThemeId.ivoryLight => 'ivory_light',
      };

  String get displayName => switch (this) {
        AscendraThemeId.obsidianEmerald => 'Obsidian Emerald',
        AscendraThemeId.classicOlive => 'Classic Olive',
        AscendraThemeId.midnightBlue => 'Midnight Blue',
        AscendraThemeId.royalGold => 'Royal Gold',
        AscendraThemeId.graphite => 'Graphite',
        AscendraThemeId.ivoryLight => 'Ivory Light',
      };

  String get description => switch (this) {
        AscendraThemeId.obsidianEmerald => 'Deep charcoal with calm emerald accents.',
        AscendraThemeId.classicOlive => 'Warm espresso-charcoal with tournament olive.',
        AscendraThemeId.midnightBlue => 'Crisp navy surfaces with restrained cobalt.',
        AscendraThemeId.royalGold => 'Obsidian bronze paired with antique gold.',
        AscendraThemeId.graphite => 'Neutral steel slate for distraction-free focus.',
        AscendraThemeId.ivoryLight => 'High-readability daylight ivory with forest green.',
      };

  bool get isLight => this == AscendraThemeId.ivoryLight;

  static AscendraThemeId fromKey(String? raw) => switch (raw?.trim().toLowerCase()) {
        'classic_olive' || 'classic' => AscendraThemeId.classicOlive,
        'obsidian_emerald' => AscendraThemeId.obsidianEmerald,
        'midnight_blue' => AscendraThemeId.midnightBlue,
        'royal_gold' => AscendraThemeId.royalGold,
        'graphite' => AscendraThemeId.graphite,
        'ivory_light' || 'light' => AscendraThemeId.ivoryLight,
        _ => AscendraThemeId.obsidianEmerald,
      };
}

class AscendraThemePalette {
  final AscendraThemeId id;
  final Brightness brightness;
  final Color bg;
  final Color nav;
  final Color surface;
  final Color elevated;
  final Color border;
  final Color primary;
  final Color onPrimary;
  final Color accent;
  final Color gold;
  final Color textPrimary;
  final Color textSecondary;

  const AscendraThemePalette({
    required this.id,
    required this.brightness,
    required this.bg,
    required this.nav,
    required this.surface,
    required this.elevated,
    required this.border,
    required this.primary,
    required this.onPrimary,
    required this.accent,
    required this.gold,
    required this.textPrimary,
    required this.textSecondary,
  });

  static const AscendraThemePalette obsidianEmerald = AscendraThemePalette(
    id: AscendraThemeId.obsidianEmerald,
    brightness: Brightness.dark,
    bg: Color(0xFF081419),
    nav: Color(0xFF051015),
    surface: Color(0xFF112329),
    elevated: Color(0xFF193139),
    border: Color(0xFF2A4147),
    primary: Color(0xFF18B981),
    onPrimary: Color(0xFF081419),
    accent: Color(0xFF62E5AD),
    gold: Color(0xFFD9B76C),
    textPrimary: Color(0xFFF2F7F5),
    textSecondary: Color(0xFF9BAFB3),
  );

  static const AscendraThemePalette classicOlive = AscendraThemePalette(
    id: AscendraThemeId.classicOlive,
    brightness: Brightness.dark,
    bg: Color(0xFF302E2B),
    nav: Color(0xFF262522),
    surface: Color(0xFF262421),
    elevated: Color(0xFF3C3A36),
    border: Color(0xFF4A4741),
    primary: Color(0xFF81B64C),
    onPrimary: Color(0xFF141B0D),
    accent: Color(0xFF9FD16B),
    gold: Color(0xFFE3B341),
    textPrimary: Color(0xFFF5F3EF),
    textSecondary: Color(0xFFBEB9B1),
  );

  static const AscendraThemePalette midnightBlue = AscendraThemePalette(
    id: AscendraThemeId.midnightBlue,
    brightness: Brightness.dark,
    bg: Color(0xFF101722),
    nav: Color(0xFF151F2D),
    surface: Color(0xFF202D3F),
    elevated: Color(0xFF29394E),
    border: Color(0xFF2E3E54),
    primary: Color(0xFF3978DC),
    onPrimary: Color(0xFFF2F5FA),
    accent: Color(0xFF6BA0F0),
    gold: Color(0xFFD4B36A),
    textPrimary: Color(0xFFF2F5FA),
    textSecondary: Color(0xFF9BAABD),
  );

  static const AscendraThemePalette royalGold = AscendraThemePalette(
    id: AscendraThemeId.royalGold,
    brightness: Brightness.dark,
    bg: Color(0xFF181613),
    nav: Color(0xFF110F0D),
    surface: Color(0xFF24201A),
    elevated: Color(0xFF322C23),
    border: Color(0xFF4A4131),
    primary: Color(0xFFB58A32),
    onPrimary: Color(0xFF181308),
    accent: Color(0xFFE3BE6A),
    gold: Color(0xFFF0CE7D),
    textPrimary: Color(0xFFF7F2E8),
    textSecondary: Color(0xFFC2B7A3),
  );

  static const AscendraThemePalette graphite = AscendraThemePalette(
    id: AscendraThemeId.graphite,
    brightness: Brightness.dark,
    bg: Color(0xFF1C1E21),
    nav: Color(0xFF141618),
    surface: Color(0xFF26292E),
    elevated: Color(0xFF32363D),
    border: Color(0xFF434952),
    primary: Color(0xFF5C6F82),
    onPrimary: Color(0xFFF8FAFC),
    accent: Color(0xFF90A8BF),
    gold: Color(0xFFDEC07C),
    textPrimary: Color(0xFFF2F3F5),
    textSecondary: Color(0xFFB0B6BF),
  );

  static const AscendraThemePalette ivoryLight = AscendraThemePalette(
    id: AscendraThemeId.ivoryLight,
    brightness: Brightness.light,
    bg: Color(0xFFF3F1EC),
    nav: Color(0xFFE9E6DE),
    surface: Color(0xFFFFFFFF),
    elevated: Color(0xFFF4F2ED),
    border: Color(0xFFCFCAC0),
    primary: Color(0xFF3C7A57),
    onPrimary: Colors.white,
    accent: Color(0xFF2D6646),
    gold: Color(0xFF9A6E1C),
    textPrimary: Color(0xFF1D2125),
    textSecondary: Color(0xFF4E565E),
  );

  static const List<AscendraThemePalette> all = [
    obsidianEmerald,
    midnightBlue,
    classicOlive,
    royalGold,
    graphite,
    ivoryLight,
  ];

  static AscendraThemePalette byId(AscendraThemeId id) => switch (id) {
        AscendraThemeId.obsidianEmerald => obsidianEmerald,
        AscendraThemeId.classicOlive => classicOlive,
        AscendraThemeId.midnightBlue => midnightBlue,
        AscendraThemeId.royalGold => royalGold,
        AscendraThemeId.graphite => graphite,
        AscendraThemeId.ivoryLight => ivoryLight,
      };
}

class AscendraColors {
  // Ascendra Blue-Dark Identity (Default across Android)
  static const Color bgDark = Color(0xFF081419);
  static const Color navDark = Color(0xFF051015);
  static const Color surfaceDark = Color(0xFF112329);
  static const Color panelDark = Color(0xFF051015);
  static const Color cardDark = Color(0xFF112329);
  static const Color cardElevatedDark = Color(0xFF193139);
  static const Color borderDark = Color(0xFF2A4147);

  // Primary interactive accent (Ascendra Blue) & pressed state
  static const Color primaryBlue = Color(0xFF18B981);
  static const Color primaryBluePressed = Color(0xFF149466);
  static const Color sage = Color(0xFF62E5AD);
  static const Color sageButton = Color(0xFF18B981);
  static const Color mint = Color(0xFF62E5AD);
  static const Color mintBright = Color(0xFF84F0BD);
  static const Color onMint = Color(0xFF081419);

  // Kingdom & Relic gold accent
  static const Color amber = Color(0xFFD9B76C);
  static const Color onAmber = Color(0xFF1B160B);
  static const Color ivory = Color(0xFFF2F7F5);
  static const Color slate = Color(0xFF9BAFB3);

  // Compatibility aliases
  static const Color gold = amber;
  static const Color goldSoft = Color(0xFFE7CE92);
  static const Color goldMuted = Color(0xFF7D6B4A);

  // Default Ascendra Sage & Cream chessboard (never overrides user-chosen themes)
  static const Color boardLightDefault = Color(0xFFDCE5D8);
  static const Color boardDarkDefault = Color(0xFF5D816B);
  static const Color boardLightHighlight = Color(0xFFE6D58E);
  static const Color boardDarkHighlight = Color(0xFFB3A95D);
  static const Color checkRed = Color(0xFFE56873);

  // Semantic colors
  static const Color success = Color(0xFF62E5AD);
  static const Color warning = Color(0xFFD9B76C);
  static const Color danger = Color(0xFFE56873);
  static const Color info = Color(0xFF18B981);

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
