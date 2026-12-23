import 'package:material_ui/material_ui.dart';

class AscendraColors {
  // Deep charcoal & midnight dark palette
  static const Color bgDark = Color(0xFF0E1014);
  static const Color surfaceDark = Color(0xFF161920);
  static const Color cardDark = Color(0xFF1E222B);
  static const Color cardElevatedDark = Color(0xFF252A36);
  static const Color borderDark = Color(0xFF2F3545);

  // Restrained royal gold accents
  static const Color gold = Color(0xFFD4AF37);
  static const Color goldSoft = Color(0xFFE7CC6E);
  static const Color goldMuted = Color(0xFF8E7423);

  // Classic warm wood-slate chessboard palette
  static const Color boardLightDarkTheme = Color(0xFFD8D0BE);
  static const Color boardDarkDarkTheme = Color(0xFF6B7B6E);
  static const Color boardLightHighlight = Color(0xFFE8D16B);
  static const Color boardDarkHighlight = Color(0xFFBCAA44);
  static const Color checkRed = Color(0xFFD94A4A);

  // Semantic colors
  static const Color success = Color(0xFF4CA873);
  static const Color warning = Color(0xFFE0A43E);
  static const Color danger = Color(0xFFD9534F);
  static const Color info = Color(0xFF5B9BD5);

  // Text
  static const Color textPrimaryDark = Color(0xFFF3F4F6);
  static const Color textSecondaryDark = Color(0xFFA7B0C0);

  // Light theme palette
  static const Color bgLight = Color(0xFFF4F3EF);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color cardLight = Color(0xFFFAF9F6);
  static const Color borderLight = Color(0xFFDDD8CC);
  static const Color textPrimaryLight = Color(0xFF16181D);
  static const Color textSecondaryLight = Color(0xFF586070);
}

class AscendraTheme {
  static ThemeData dark() {
    final base = ThemeData.dark(useMaterial3: true);
    final scheme = ColorScheme.dark(
      primary: AscendraColors.gold,
      onPrimary: const Color(0xFF141108),
      secondary: AscendraColors.goldSoft,
      onSecondary: const Color(0xFF141108),
      surface: AscendraColors.surfaceDark,
      onSurface: AscendraColors.textPrimaryDark,
      error: AscendraColors.danger,
      onError: Colors.white,
      outline: AscendraColors.borderDark,
      surfaceContainerHighest: AscendraColors.cardElevatedDark,
    );

    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: AscendraColors.bgDark,
      appBarTheme: const AppBarTheme(
        backgroundColor: AscendraColors.bgDark,
        foregroundColor: AscendraColors.textPrimaryDark,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          color: AscendraColors.textPrimaryDark,
        ),
      ),
      cardTheme: CardThemeData(
        color: AscendraColors.cardDark,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AscendraColors.borderDark, width: 1),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AscendraColors.surfaceDark,
        indicatorColor: AscendraColors.gold.withValues(alpha: 0.18),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? AscendraColors.gold : AscendraColors.textSecondaryDark,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? AscendraColors.gold : AscendraColors.textSecondaryDark,
          );
        }),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: AscendraColors.gold,
          foregroundColor: const Color(0xFF141108),
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AscendraColors.goldSoft,
          side: const BorderSide(color: AscendraColors.goldMuted),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AscendraColors.cardElevatedDark,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AscendraColors.borderDark),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AscendraColors.borderDark),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AscendraColors.gold, width: 1.5),
        ),
      ),
      dividerTheme: const DividerThemeData(color: AscendraColors.borderDark, thickness: 1),
    );
  }

  static ThemeData light() {
    final base = ThemeData.light(useMaterial3: true);
    final scheme = ColorScheme.light(
      primary: const Color(0xFF8C6B14),
      onPrimary: Colors.white,
      secondary: AscendraColors.gold,
      onSecondary: const Color(0xFF141108),
      surface: AscendraColors.surfaceLight,
      onSurface: AscendraColors.textPrimaryLight,
      error: AscendraColors.danger,
      onError: Colors.white,
      outline: AscendraColors.borderLight,
      surfaceContainerHighest: const Color(0xFFECEAE3),
    );

    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: AscendraColors.bgLight,
      appBarTheme: const AppBarTheme(
        backgroundColor: AscendraColors.bgLight,
        foregroundColor: AscendraColors.textPrimaryLight,
        elevation: 0,
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: AscendraColors.textPrimaryLight,
        ),
      ),
      cardTheme: CardThemeData(
        color: AscendraColors.surfaceLight,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AscendraColors.borderLight, width: 1),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF8C6B14),
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      dividerTheme: const DividerThemeData(color: AscendraColors.borderLight, thickness: 1),
    );
  }
}
