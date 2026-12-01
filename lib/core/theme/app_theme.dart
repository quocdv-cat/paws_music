import 'package:flutter/material.dart';

abstract final class AppTheme {
  static const Color _brandSeed = Color(0xFF1DB954);
  static const String fontFamily = 'GoogleSans';

  static ThemeData _buildTheme({
    required ColorScheme colorScheme,
    required Color scaffoldBackground,
    required Color cardColor,
    required Color cardBorderColor,
    Color? navigationBarBg,
    Color? appBarBg,
  }) {
    return ThemeData(
      useMaterial3: true,
      fontFamily: fontFamily,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: scaffoldBackground,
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
      bottomSheetTheme: const BottomSheetThemeData(
        showDragHandle: true,
        shape: RoundedRectangleBorder(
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

  static final ThemeData lightTheme = _buildTheme(
    colorScheme: ColorScheme.fromSeed(
      seedColor: _brandSeed,
      brightness: Brightness.light,
    ),
    scaffoldBackground: const Color(0xFFF6F7FB),
    cardColor: Colors.white,
    cardBorderColor: const Color(0xFFE6E8EF),
  );

  static final ThemeData darkTheme = _buildTheme(
    colorScheme: ColorScheme.fromSeed(
      seedColor: _brandSeed,
      brightness: Brightness.dark,
      surface: const Color(0xFF0A0A0D),
      surfaceContainerHigh: const Color(0xFF1A1A22),
      surfaceContainerHighest: const Color(0xFF22222C),
    ),
    scaffoldBackground: const Color(0xFF0A0A0D),
    cardColor: const Color(0xFF16161B),
    cardBorderColor: Colors.white.withValues(alpha: 0.06),
  );

  static final ThemeData oledDarkTheme = _buildTheme(
    colorScheme: ColorScheme.fromSeed(
      seedColor: _brandSeed,
      brightness: Brightness.dark,
      surface: Colors.black,
    ),
    scaffoldBackground: Colors.black,
    cardColor: const Color(0xFF0D0D0D),
    cardBorderColor: Colors.white.withValues(alpha: 0.09),
    navigationBarBg: Colors.black,
    appBarBg: Colors.black,
  );
}
