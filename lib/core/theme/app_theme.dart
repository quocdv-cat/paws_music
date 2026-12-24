import 'package:flutter/material.dart';

/// Semantic color tokens attached to [ThemeData.extensions] for consistent
/// surface layering, glass borders, and atmospheric glow across Light, Dark,
/// and OLED Pure Black modes.
@immutable
class AppSemanticColors extends ThemeExtension<AppSemanticColors> {
  const AppSemanticColors({
    required this.surfaceBase,
    required this.surfaceElevated,
    required this.surfaceGlass,
    required this.borderSubtle,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accentGlow,
    required this.scrim,
    required this.isOled,
  });

  final Color surfaceBase;
  final Color surfaceElevated;
  final Color surfaceGlass;
  final Color borderSubtle;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accentGlow;
  final Color scrim;
  final bool isOled;

  static const AppSemanticColors light = AppSemanticColors(
    surfaceBase: Color(0xFFF6F7FB),
    surfaceElevated: Color(0xFFFFFFFF),
    surfaceGlass: Color(0xCCFFFFFF),
    borderSubtle: Color(0xFFE6E8EF),
    textPrimary: Color(0xFF14151A),
    textSecondary: Color(0xFF525666),
    textMuted: Color(0xFF606578),
    accentGlow: Color(0x331DB954),
    scrim: Color(0x66000000),
    isOled: false,
  );

  static const AppSemanticColors dark = AppSemanticColors(
    surfaceBase: AppTheme.darkBackground,
    surfaceElevated: AppTheme.darkSurfaceElevated,
    surfaceGlass: Color(0x2E1A1A22),
    borderSubtle: AppTheme.darkBorder,
    textPrimary: AppTheme.textPrimaryDark,
    textSecondary: AppTheme.textSecondaryDark,
    textMuted: AppTheme.textMutedDark,
    accentGlow: Color(0x4D1DB954),
    scrim: Color(0x99000000),
    isOled: false,
  );

  static const AppSemanticColors oled = AppSemanticColors(
    surfaceBase: AppTheme.oledBackground,
    surfaceElevated: AppTheme.oledSurfaceElevated,
    surfaceGlass: Color(0x24121216),
    borderSubtle: AppTheme.oledBorder,
    textPrimary: AppTheme.textPrimaryDark,
    textSecondary: AppTheme.textSecondaryDark,
    textMuted: AppTheme.textMutedDark,
    accentGlow: Color(0x4D1DB954),
    scrim: Color(0xCC000000),
    isOled: true,
  );

  /// Resolves [AppSemanticColors] from [context], falling back gracefully to
  /// brightness-appropriate defaults if a plain [ThemeData] is used in tests.
  static AppSemanticColors of(BuildContext context) {
    final theme = Theme.of(context);
    final ext = theme.extension<AppSemanticColors>();
    if (ext != null) return ext;
    if (theme.brightness == Brightness.light) return light;
    return theme.scaffoldBackgroundColor == Colors.black ? oled : dark;
  }

  @override
  AppSemanticColors copyWith({
    Color? surfaceBase,
    Color? surfaceElevated,
    Color? surfaceGlass,
    Color? borderSubtle,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? accentGlow,
    Color? scrim,
    bool? isOled,
  }) {
    return AppSemanticColors(
      surfaceBase: surfaceBase ?? this.surfaceBase,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceGlass: surfaceGlass ?? this.surfaceGlass,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      accentGlow: accentGlow ?? this.accentGlow,
      scrim: scrim ?? this.scrim,
      isOled: isOled ?? this.isOled,
    );
  }

  @override
  AppSemanticColors lerp(covariant ThemeExtension<AppSemanticColors>? other, double t) {
    if (other is! AppSemanticColors) return this;
    return AppSemanticColors(
      surfaceBase: Color.lerp(surfaceBase, other.surfaceBase, t) ?? surfaceBase,
      surfaceElevated:
          Color.lerp(surfaceElevated, other.surfaceElevated, t) ?? surfaceElevated,
      surfaceGlass: Color.lerp(surfaceGlass, other.surfaceGlass, t) ?? surfaceGlass,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t) ?? borderSubtle,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t) ?? textPrimary,
      textSecondary:
          Color.lerp(textSecondary, other.textSecondary, t) ?? textSecondary,
      textMuted: Color.lerp(textMuted, other.textMuted, t) ?? textMuted,
      accentGlow: Color.lerp(accentGlow, other.accentGlow, t) ?? accentGlow,
      scrim: Color.lerp(scrim, other.scrim, t) ?? scrim,
      isOled: t < 0.5 ? isOled : other.isOled,
    );
  }
}

abstract final class AppTheme {
  static const Color _brandSeed = Color(0xFF1DB954);
  static const Color brandSeed = _brandSeed;
  static const String fontFamily = 'GoogleSans';

  // ==================== Semantic Dark & OLED Tokens ====================

  static const Color darkBackground = Color(0xFF0A0A0D);
  static const Color darkSurface = Color(0xFF16161B);
  static const Color darkSurfaceElevated = Color(0xFF1A1A22);
  static const Color darkSurfaceHighest = Color(0xFF22222C);
  static const Color darkBorder = Color(0x0FFFFFFF);

  static const Color oledBackground = Colors.black;
  static const Color oledSurface = Color(0xFF0D0D0D);
  static const Color oledSurfaceElevated = Color(0xFF141418);
  static const Color oledSurfaceHighest = Color(0xFF1C1C22);
  static const Color oledBorder = Color(0x17FFFFFF);

  static const Color textPrimaryDark = Color(0xFFF5F6FA);
  static const Color textSecondaryDark = Color(0xB8E6E8F0);
  static const Color textMutedDark = Color(0xA6CBD0DE);

  static const Color glassBorderDark = Color(0x24FFFFFF);
  static const Color glassBorderLight = Color(0x59FFFFFF);

  static AppSemanticColors semanticColors(BuildContext context) =>
      AppSemanticColors.of(context);

  static ThemeData _buildTheme({
    required ColorScheme colorScheme,
    required Color scaffoldBackground,
    required Color cardColor,
    required Color cardBorderColor,
    required AppSemanticColors semanticColors,
    Color? navigationBarBg,
    Color? appBarBg,
    Color? dialogBg,
    Color? bottomSheetBg,
  }) {
    return ThemeData(
      useMaterial3: true,
      fontFamily: fontFamily,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: scaffoldBackground,
      extensions: [semanticColors],
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: appBarBg ?? scaffoldBackground,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: cardBorderColor, width: 1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: dialogBg ?? cardColor,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: cardBorderColor, width: 1),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        showDragHandle: true,
        backgroundColor: bottomSheetBg ?? cardColor,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 68,
        backgroundColor: navigationBarBg ?? Colors.transparent,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colorScheme.outlineVariant.withValues(alpha: 0.45),
        thickness: 0.8,
      ),
    );
  }

  /// Builds the Material 3 light theme seeded from [seedColor] (defaults to
  /// Pawse [brandSeed]) while keeping [AppSemanticColors] contrast-compliant.
  static ThemeData buildLightTheme({Color? seedColor}) {
    final effectiveSeed = seedColor ?? _brandSeed;
    final semantic = seedColor == null
        ? AppSemanticColors.light
        : AppSemanticColors.light.copyWith(
            accentGlow: effectiveSeed.withValues(alpha: 0.20),
          );
    return _buildTheme(
      colorScheme: ColorScheme.fromSeed(
        seedColor: effectiveSeed,
        brightness: Brightness.light,
      ),
      scaffoldBackground: const Color(0xFFF6F7FB),
      cardColor: Colors.white,
      cardBorderColor: const Color(0xFFE6E8EF),
      semanticColors: semantic,
    );
  }

  /// Builds the Material 3 dark theme seeded from [seedColor] (defaults to
  /// Pawse [brandSeed]) while keeping dark surface & text contrast tokens.
  static ThemeData buildDarkTheme({Color? seedColor}) {
    final effectiveSeed = seedColor ?? _brandSeed;
    final semantic = seedColor == null
        ? AppSemanticColors.dark
        : AppSemanticColors.dark.copyWith(
            accentGlow: effectiveSeed.withValues(alpha: 0.30),
          );
    return _buildTheme(
      colorScheme: ColorScheme.fromSeed(
        seedColor: effectiveSeed,
        brightness: Brightness.dark,
        surface: darkBackground,
        surfaceContainerLowest: const Color(0xFF060608),
        surfaceContainerLow: const Color(0xFF121216),
        surfaceContainer: darkSurface,
        surfaceContainerHigh: darkSurfaceElevated,
        surfaceContainerHighest: darkSurfaceHighest,
        onSurface: textPrimaryDark,
        onSurfaceVariant: textSecondaryDark,
        outlineVariant: const Color(0xFF2B2B36),
      ),
      scaffoldBackground: darkBackground,
      cardColor: darkSurface,
      cardBorderColor: Colors.white.withValues(alpha: 0.06),
      semanticColors: semantic,
      dialogBg: darkSurfaceElevated,
      bottomSheetBg: darkSurface,
    );
  }

  /// Builds the Material 3 OLED Pure Black theme seeded from [seedColor]
  /// (defaults to Pawse [brandSeed]) while preserving pure black backgrounds.
  static ThemeData buildOledDarkTheme({Color? seedColor}) {
    final effectiveSeed = seedColor ?? _brandSeed;
    final semantic = seedColor == null
        ? AppSemanticColors.oled
        : AppSemanticColors.oled.copyWith(
            accentGlow: effectiveSeed.withValues(alpha: 0.30),
          );
    return _buildTheme(
      colorScheme: ColorScheme.fromSeed(
        seedColor: effectiveSeed,
        brightness: Brightness.dark,
        surface: oledBackground,
        surfaceContainerLowest: oledBackground,
        surfaceContainerLow: const Color(0xFF08080A),
        surfaceContainer: oledSurface,
        surfaceContainerHigh: oledSurfaceElevated,
        surfaceContainerHighest: oledSurfaceHighest,
        onSurface: textPrimaryDark,
        onSurfaceVariant: textSecondaryDark,
        outlineVariant: const Color(0xFF24242D),
      ),
      scaffoldBackground: oledBackground,
      cardColor: oledSurface,
      cardBorderColor: Colors.white.withValues(alpha: 0.09),
      semanticColors: semantic,
      navigationBarBg: oledBackground,
      appBarBg: oledBackground,
      dialogBg: oledSurfaceElevated,
      bottomSheetBg: oledSurface,
    );
  }

  static final ThemeData lightTheme = buildLightTheme();

  static final ThemeData darkTheme = buildDarkTheme();

  static final ThemeData oledDarkTheme = buildOledDarkTheme();
}
