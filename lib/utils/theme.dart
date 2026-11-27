import 'package:flutter/material.dart';

class AppTheme {
  // Modern Zinc / Linear-inspired palette with crisp hierarchy and subtle borders.
  static const Color baseLight = Color(0xFFF3F4F6);
  static const Color surfaceLight = Color(0xFFF9FAFB);
  static const Color cardLight = Color(0xFFFFFFFF);

  static const Color baseDark = Color(0xFF111215);
  static const Color surfaceDark = Color(0xFF16171B);
  static const Color cardDark = Color(0xFF1B1C21);
  static const Color surfaceElevatedDark = Color(0xFF22232A);

  /// Brightest text color for primary content & headings.
  static const Color textBright = Color(0xFFE4E4E7);

  /// Standard body text.
  static const Color textPrimary = Color(0xFFB4B4BC);

  /// Secondary/meta text.
  static const Color textSecondary = Color(0xFF868690);

  /// Faint text (timestamps, hints).
  static const Color textFaint = Color(0xFF63636C);

  /// Crisp borders and dividers.
  static const Color borderDark = Color(0xFF282A32);
  static const Color borderLight = Color(0xFFE2E4E9);

  /// Muted icon color.
  static const Color iconMutedDark = Color(0xFF787882);
  static const Color iconMutedLight = Color(0xFF8A8A94);

  static const Color primaryColor = Color(0xFF6E74B5); // refined slate indigo
  static const Color accentColor = Color(0xFF7C6BB8); // refined violet
  static const Color coralColor = Color(0xFFC86464); // refined coral red
  static const Color emeraldColor = Color(0xFF569A73); // refined emerald
  static const Color amberColor = Color(0xFFC29653); // refined warm amber

  static BoxDecoration glassyDark(BuildContext context, {double radius = 10}) {
    return BoxDecoration(
      color: cardDark,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: borderDark,
        width: 1,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.22),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
      ],
    );
  }

  static BoxDecoration glassyLight(BuildContext context, {double radius = 10}) {
    return BoxDecoration(
      color: cardLight,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: borderLight,
        width: 1,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.04),
          blurRadius: 6,
          offset: const Offset(0, 2),
        ),
      ],
    );
  }

  static const String fontFamily = 'Ubuntu';

  static ThemeData get lightTheme {
    const colorScheme = ColorScheme.light(
      primary: primaryColor,
      secondary: accentColor,
      surface: surfaceLight,
      error: Color(0xFFB25D5D),
      onPrimary: Color(0xFFEDEDEF),
      onSecondary: Color(0xFFEDEDEF),
      onSurface: textPrimary,
      onError: Color(0xFFEDEDEF),
      outline: borderLight,
      outlineVariant: borderLight,
      brightness: Brightness.light,
    );

    return ThemeData(
      useMaterial3: true,
      fontFamily: fontFamily,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: Colors.transparent,
      textTheme: _buildTextTheme(Brightness.light),
      cardTheme: CardThemeData(
        elevation: 0,
        color: cardLight,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: borderLight, width: 1),
        ),
      ),
      appBarTheme: const AppBarTheme(
        elevation: 0,
        centerTitle: false,
        backgroundColor: Colors.transparent,
        foregroundColor: textPrimary,
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceLight,
        elevation: 16,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: borderLight, width: 1),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: cardLight,
        elevation: 8,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: const BorderSide(color: borderLight, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.black.withValues(alpha: 0.03),
        hintStyle: const TextStyle(color: textFaint),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: primaryColor, width: 1.5),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryColor,
          foregroundColor: const Color(0xFFEDEDEF),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textPrimary,
          side: const BorderSide(color: borderLight, width: 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle:
              const TextStyle(fontWeight: FontWeight.w500, fontSize: 12.5),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          foregroundColor: textSecondary,
          backgroundColor: Colors.transparent,
          selectedForegroundColor: textBright,
          side: const BorderSide(color: borderLight, width: 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle:
              const TextStyle(fontWeight: FontWeight.w500, fontSize: 12.5),
        ),
        selectedIcon: const Icon(Icons.check, size: 14),
      ),
      dividerTheme: const DividerThemeData(color: borderLight, thickness: 1),
      chipTheme: const ChipThemeData(
        backgroundColor: Colors.transparent,
        disabledColor: Colors.transparent,
        selectedColor: primaryColor,
        checkmarkColor: Color(0xFFEDEDEF),
        secondarySelectedColor: primaryColor,
        labelStyle: TextStyle(color: textPrimary, fontSize: 12),
        secondaryLabelStyle: TextStyle(color: Color(0xFFEDEDEF), fontSize: 12),
        side: BorderSide(color: borderLight, width: 1),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
        elevation: 0,
        pressElevation: 0,
      ),
    );
  }

  static ThemeData get darkTheme {
    const colorScheme = ColorScheme.dark(
      primary: primaryColor,
      secondary: accentColor,
      surface: surfaceDark,
      error: Color(0xFFB25D5D),
      onPrimary: textBright,
      onSecondary: textBright,
      onSurface: textPrimary,
      onError: textBright,
      outline: borderDark,
      outlineVariant: borderDark,
      brightness: Brightness.dark,
    );

    return ThemeData(
      useMaterial3: true,
      fontFamily: fontFamily,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: Colors.transparent,
      textTheme: _buildTextTheme(Brightness.dark),
      cardTheme: CardThemeData(
        elevation: 0,
        color: cardDark,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: borderDark, width: 1),
        ),
      ),
      appBarTheme: const AppBarTheme(
        elevation: 0,
        centerTitle: false,
        backgroundColor: Colors.transparent,
        foregroundColor: textPrimary,
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceDark,
        elevation: 24,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: borderDark, width: 1),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surfaceElevatedDark,
        elevation: 12,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: const BorderSide(color: borderDark, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.04),
        hintStyle: const TextStyle(color: textFaint),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: primaryColor, width: 1.5),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryColor,
          foregroundColor: textBright,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textSecondary,
          side: const BorderSide(color: borderDark, width: 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle:
              const TextStyle(fontWeight: FontWeight.w500, fontSize: 12.5),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          foregroundColor: textFaint,
          backgroundColor: Colors.transparent,
          selectedForegroundColor: textBright,
          side: const BorderSide(color: borderDark, width: 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle:
              const TextStyle(fontWeight: FontWeight.w500, fontSize: 12.5),
        ),
        selectedIcon: const Icon(Icons.check, size: 14),
      ),
      iconTheme: const IconThemeData(color: iconMutedDark),
      dividerTheme: const DividerThemeData(color: borderDark, thickness: 1),
      chipTheme: const ChipThemeData(
        backgroundColor: Colors.transparent,
        disabledColor: Colors.transparent,
        selectedColor: primaryColor,
        checkmarkColor: Color(0xFFEDEDEF),
        secondarySelectedColor: primaryColor,
        labelStyle: TextStyle(color: textPrimary, fontSize: 12),
        secondaryLabelStyle: TextStyle(color: Color(0xFFEDEDEF), fontSize: 12),
        side: BorderSide(color: borderDark, width: 1),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
        elevation: 0,
        pressElevation: 0,
      ),
    );
  }

  /// Muted text theme: brightest is [textBright], body text is dimmer,
  /// and titles use medium weight instead of heavy bold.
  static TextTheme _buildTextTheme(Brightness brightness) {
    const Color headline = textBright;
    const Color body = textPrimary;
    const Color faint = textFaint;

    const Color displaySmall = textBright;
    const Color titleLarge = textBright;
    const Color titleMedium = textBright;
    const Color titleSmall = textPrimary;

    return const TextTheme(
      displaySmall: TextStyle(
          fontSize: 30, fontWeight: FontWeight.w300, color: displaySmall),
      headlineMedium:
          TextStyle(fontSize: 24, fontWeight: FontWeight.w400, color: headline),
      headlineSmall:
          TextStyle(fontSize: 20, fontWeight: FontWeight.w400, color: headline),
      titleLarge: TextStyle(
          fontSize: 17, fontWeight: FontWeight.w400, color: titleLarge),
      titleMedium: TextStyle(
          fontSize: 14, fontWeight: FontWeight.w500, color: titleMedium),
      titleSmall: TextStyle(
          fontSize: 13, fontWeight: FontWeight.w500, color: titleSmall),
      bodyLarge: TextStyle(fontSize: 14, color: body),
      bodyMedium: TextStyle(fontSize: 13, color: body),
      bodySmall: TextStyle(fontSize: 11.5, color: faint),
      labelLarge: TextStyle(
          fontSize: 12.5, fontWeight: FontWeight.w500, color: headline),
      labelMedium: TextStyle(fontSize: 11.5, color: body),
      labelSmall: TextStyle(fontSize: 10, color: faint),
    );
  }
}
