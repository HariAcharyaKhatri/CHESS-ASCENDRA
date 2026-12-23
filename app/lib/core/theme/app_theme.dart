import 'package:material_ui/material_ui.dart';
import 'design_tokens.dart';

export 'design_tokens.dart';

class AscendraTheme {
  static ThemeData _buildTheme({
    required Brightness brightness,
    required Color bg,
    required Color surface,
    required Color card,
    required Color elevated,
    required Color border,
    required Color primary,
    required Color onPrimary,
    required Color secondary,
    required Color onSecondary,
    required Color textPrimary,
    required Color textSecondary,
    required Color outlineButtonColor,
    required double borderWidth,
  }) {
    final base = brightness == Brightness.dark
        ? ThemeData.dark(useMaterial3: true)
        : ThemeData.light(useMaterial3: true);

    final scheme = ColorScheme(
      brightness: brightness,
      primary: primary,
      onPrimary: onPrimary,
      secondary: secondary,
      onSecondary: onSecondary,
      error: AscendraColors.danger,
      onError: Colors.white,
      surface: surface,
      onSurface: textPrimary,
      outline: border,
      surfaceContainerHighest: elevated,
    );

    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          fontSize: 19,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.15,
          color: textPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AscendraRadii.lg),
          side: BorderSide(color: border, width: borderWidth),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        height: 64,
        indicatorColor: primary.withValues(alpha: 0.16),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return base.textTheme.labelSmall?.copyWith(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? primary : textSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(size: 22, color: selected ? primary : textSecondary);
        }),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: onPrimary,
          elevation: 0,
          minimumSize: const Size(48, 46),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: base.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 14.5,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AscendraRadii.md),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: outlineButtonColor,
          minimumSize: const Size(48, 46),
          side: BorderSide(color: primary.withValues(alpha: 0.55), width: borderWidth),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          textStyle: base.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AscendraRadii.md),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: elevated,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AscendraRadii.md),
          borderSide: BorderSide(color: border, width: borderWidth),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AscendraRadii.md),
          borderSide: BorderSide(color: border, width: borderWidth),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AscendraRadii.md),
          borderSide: BorderSide(color: primary, width: 1.5),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: primary,
        unselectedLabelColor: textSecondary,
        indicatorColor: primary,
        dividerColor: border,
      ),
      dividerTheme: DividerThemeData(color: border, thickness: borderWidth),
    );
  }

  static ThemeData dark({bool highContrast = false}) {
    if (highContrast) {
      return _buildTheme(
        brightness: Brightness.dark,
        bg: AscendraColors.hcBg,
        surface: AscendraColors.hcSurface,
        card: AscendraColors.hcSurface,
        elevated: const Color(0xFF1A1A1A),
        border: AscendraColors.hcBorder,
        primary: AscendraColors.hcGold,
        onPrimary: Colors.black,
        secondary: Colors.white,
        onSecondary: Colors.black,
        textPrimary: Colors.white,
        textSecondary: const Color(0xFFE0E0E0),
        outlineButtonColor: Colors.white,
        borderWidth: 1.5,
      );
    }
    return _buildTheme(
      brightness: Brightness.dark,
      bg: AscendraColors.bgDark,
      surface: AscendraColors.surfaceDark,
      card: AscendraColors.cardDark,
      elevated: AscendraColors.cardElevatedDark,
      border: AscendraColors.borderDark,
      primary: AscendraColors.gold,
      onPrimary: const Color(0xFF141006),
      secondary: AscendraColors.goldSoft,
      onSecondary: const Color(0xFF141006),
      textPrimary: AscendraColors.textPrimaryDark,
      textSecondary: AscendraColors.textSecondaryDark,
      outlineButtonColor: AscendraColors.goldSoft,
      borderWidth: 1.0,
    );
  }

  static ThemeData light({bool highContrast = false}) {
    if (highContrast) {
      return _buildTheme(
        brightness: Brightness.light,
        bg: Colors.white,
        surface: Colors.white,
        card: const Color(0xFFF6F6F6),
        elevated: const Color(0xFFE8E8E8),
        border: Colors.black,
        primary: const Color(0xFF5A3E00),
        onPrimary: Colors.white,
        secondary: Colors.black,
        onSecondary: Colors.white,
        textPrimary: Colors.black,
        textSecondary: const Color(0xFF222222),
        outlineButtonColor: Colors.black,
        borderWidth: 1.5,
      );
    }
    return _buildTheme(
      brightness: Brightness.light,
      bg: AscendraColors.bgLight,
      surface: AscendraColors.surfaceLight,
      card: AscendraColors.cardLight,
      elevated: const Color(0xFFECE7DC),
      border: AscendraColors.borderLight,
      primary: AscendraColors.bronzeLight,
      onPrimary: Colors.white,
      secondary: AscendraColors.gold,
      onSecondary: const Color(0xFF141006),
      textPrimary: AscendraColors.textPrimaryLight,
      textSecondary: AscendraColors.textSecondaryLight,
      outlineButtonColor: const Color(0xFF5F460A),
      borderWidth: 1.0,
    );
  }
}
