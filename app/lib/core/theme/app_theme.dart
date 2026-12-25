import 'package:material_ui/material_ui.dart';
import 'design_tokens.dart';

export 'design_tokens.dart';

class AscendraTheme {
  static TextStyle serifStyle(
    BuildContext context, {
    double fontSize = 28,
    FontWeight fontWeight = FontWeight.w700,
    Color? color,
    double letterSpacing = -0.5,
    double height = 1.08,
  }) {
    final base = Theme.of(context).textTheme.headlineMedium ?? const TextStyle();
    return base.copyWith(
      fontFamily: AscendraTypography.serifFamily,
      fontFamilyFallback: AscendraTypography.fallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color ?? Theme.of(context).colorScheme.onSurface,
      letterSpacing: letterSpacing,
      height: height,
    );
  }

  static ThemeData _buildTheme({
    required Brightness brightness,
    required Color bg,
    required Color navBg,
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

    final sansTheme = base.textTheme.apply(
      fontFamily: AscendraTypography.sansFamily,
      fontFamilyFallback: AscendraTypography.fallback,
      bodyColor: textPrimary,
      displayColor: textPrimary,
    );

    final textTheme = sansTheme.copyWith(
      displaySmall: sansTheme.displaySmall?.copyWith(
        fontFamily: AscendraTypography.serifFamily,
        fontFamilyFallback: AscendraTypography.fallback,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
        color: textPrimary,
      ),
      headlineMedium: sansTheme.headlineMedium?.copyWith(
        fontFamily: AscendraTypography.serifFamily,
        fontFamilyFallback: AscendraTypography.fallback,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        color: textPrimary,
      ),
      headlineSmall: sansTheme.headlineSmall?.copyWith(
        fontFamily: AscendraTypography.serifFamily,
        fontFamilyFallback: AscendraTypography.fallback,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        color: textPrimary,
      ),
      titleLarge: sansTheme.titleLarge?.copyWith(
        fontFamily: AscendraTypography.serifFamily,
        fontFamilyFallback: AscendraTypography.fallback,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.35,
        color: textPrimary,
      ),
    );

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
      onSurfaceVariant: textSecondary,
      outline: border,
      outlineVariant: border.withValues(alpha: 0.7),
      surfaceContainerLow: card,
      surfaceContainer: surface,
      surfaceContainerHighest: elevated,
    );

    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      splashFactory: InkRipple.splashFactory,
      dividerColor: border,
      appBarTheme: AppBarTheme(
        backgroundColor: navBg,
        foregroundColor: textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: AscendraSpace.sideMargin,
        titleTextStyle: textTheme.headlineSmall?.copyWith(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.35,
          color: textPrimary,
        ),
        iconTheme: IconThemeData(color: textPrimary, size: 22),
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: brightness == Brightness.dark ? 1.5 : 1.0,
        shadowColor: Colors.black.withValues(alpha: 0.34),
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AscendraRadii.lg),
          side: BorderSide(color: border, width: borderWidth),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: navBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 64,
        indicatorColor: primary.withValues(alpha: 0.20),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AscendraRadii.pill),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return textTheme.labelSmall?.copyWith(
            fontSize: 11.0,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? (brightness == Brightness.dark ? AscendraColors.ivory : primary) : textSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(size: 22, color: selected ? primary : textSecondary);
        }),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return elevated;
            if (states.contains(WidgetState.pressed) && primary == AscendraColors.primaryBlue) {
              return AscendraColors.primaryBluePressed;
            }
            return primary;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return textSecondary;
            return onPrimary;
          }),
          elevation: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed) || states.contains(WidgetState.disabled)) return 0;
            return 2;
          }),
          shadowColor: WidgetStateProperty.all(Colors.black.withValues(alpha: 0.36)),
          minimumSize: WidgetStateProperty.all(const Size(48, 49)),
          padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 18, vertical: 12)),
          textStyle: WidgetStateProperty.all(
            textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 15,
              letterSpacing: -0.1,
            ),
          ),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AscendraRadii.lg),
              side: BorderSide(
                color: Colors.white.withValues(alpha: brightness == Brightness.dark ? 0.10 : 0.22),
                width: 0.8,
              ),
            ),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: outlineButtonColor,
          backgroundColor: Colors.transparent,
          minimumSize: const Size(48, 48),
          side: BorderSide(color: border, width: borderWidth),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AscendraRadii.lg),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primary,
          minimumSize: const Size(48, 44),
          textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: elevated,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AscendraRadii.lg),
          borderSide: BorderSide(color: border, width: borderWidth),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AscendraRadii.lg),
          borderSide: BorderSide(color: border, width: borderWidth),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AscendraRadii.lg),
          borderSide: BorderSide(color: primary, width: 1.5),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: brightness == Brightness.dark ? AscendraColors.panelDark : surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: brightness == Brightness.dark ? AscendraColors.panelDark : surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(AscendraRadii.sheet)),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: primary,
        unselectedLabelColor: textSecondary,
        indicatorColor: primary,
        dividerColor: border,
        labelStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700, fontSize: 13.5),
        unselectedLabelStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w500, fontSize: 13.5),
      ),
      dividerTheme: DividerThemeData(color: border, thickness: borderWidth, space: 1),
      chipTheme: base.chipTheme.copyWith(
        selectedColor: primary.withValues(alpha: 0.20),
        checkmarkColor: primary,
        side: WidgetStateBorderSide.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BorderSide(color: primary, width: 1.3);
          }
          return BorderSide(color: border, width: borderWidth);
        }),
        labelStyle: textTheme.labelMedium?.copyWith(color: textPrimary, fontWeight: FontWeight.w600),
      ),
    );
  }

  static ThemeData fromPaletteId(AscendraThemeId id, {bool highContrast = false}) {
    final p = AscendraThemePalette.byId(id);
    if (highContrast) {
      return p.brightness == Brightness.light ? light(highContrast: true) : dark(highContrast: true);
    }
    return _buildTheme(
      brightness: p.brightness,
      bg: p.bg,
      navBg: p.nav,
      surface: p.surface,
      card: p.surface,
      elevated: p.elevated,
      border: p.border,
      primary: p.primary,
      onPrimary: p.onPrimary,
      secondary: p.gold,
      onSecondary: p.brightness == Brightness.light ? Colors.white : const Color(0xFF181308),
      textPrimary: p.textPrimary,
      textSecondary: p.textSecondary,
      outlineButtonColor: p.textPrimary,
      borderWidth: 1.0,
    );
  }

  static ThemeData dark({bool highContrast = false}) {
    if (highContrast) {
      return _buildTheme(
        brightness: Brightness.dark,
        bg: AscendraColors.hcBg,
        navBg: AscendraColors.hcBg,
        surface: AscendraColors.hcSurface,
        card: AscendraColors.hcSurface,
        elevated: const Color(0xFF1A1A1A),
        border: AscendraColors.hcBorder,
        primary: AscendraColors.hcMint,
        onPrimary: Colors.black,
        secondary: AscendraColors.hcGold,
        onSecondary: Colors.black,
        textPrimary: Colors.white,
        textSecondary: const Color(0xFFE6EBF0),
        outlineButtonColor: Colors.white,
        borderWidth: 1.5,
      );
    }
    return _buildTheme(
      brightness: Brightness.dark,
      bg: AscendraColors.bgDark,
      navBg: AscendraColors.navDark,
      surface: AscendraColors.surfaceDark,
      card: AscendraColors.cardDark,
      elevated: AscendraColors.cardElevatedDark,
      border: AscendraColors.borderDark,
      primary: AscendraColors.sageButton,
      onPrimary: AscendraColors.ivory,
      secondary: AscendraColors.amber,
      onSecondary: AscendraColors.onAmber,
      textPrimary: AscendraColors.textPrimaryDark,
      textSecondary: AscendraColors.textSecondaryDark,
      outlineButtonColor: AscendraColors.ivory,
      borderWidth: 1.0,
    );
  }

  static ThemeData light({bool highContrast = false}) {
    if (highContrast) {
      return _buildTheme(
        brightness: Brightness.light,
        bg: Colors.white,
        navBg: Colors.white,
        surface: Colors.white,
        card: const Color(0xFFF3F3F3),
        elevated: const Color(0xFFE4E4E4),
        border: Colors.black,
        primary: const Color(0xFF004D42),
        onPrimary: Colors.white,
        secondary: const Color(0xFF6B4500),
        onSecondary: Colors.white,
        textPrimary: Colors.black,
        textSecondary: const Color(0xFF1E1E1E),
        outlineButtonColor: Colors.black,
        borderWidth: 1.5,
      );
    }
    return _buildTheme(
      brightness: Brightness.light,
      bg: AscendraColors.bgLight,
      navBg: AscendraColors.surfaceLight,
      surface: AscendraColors.surfaceLight,
      card: AscendraColors.cardLight,
      elevated: AscendraColors.cardElevatedLight,
      border: AscendraColors.borderLight,
      primary: AscendraColors.mintLight,
      onPrimary: Colors.white,
      secondary: AscendraColors.amberLight,
      onSecondary: Colors.white,
      textPrimary: AscendraColors.textPrimaryLight,
      textSecondary: AscendraColors.textSecondaryLight,
      outlineButtonColor: AscendraColors.bgDark,
      borderWidth: 1.0,
    );
  }
}
