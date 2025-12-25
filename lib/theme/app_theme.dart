
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class AppTheme {
  // --- RENK PALETI ---
  // Koyu Tema Renkleri
  static const Color darkPrimaryColor = Color(0xFF00E5FF); // Neon Mavi
  static const Color darkSuccessColor = Color(0xFF00FFAB); // Neon Yeşil
  static const Color darkErrorColor = Color(0xFFFF2E63);   // Neon Kırmızı
  static const Color darkWarningColor = Color(0xFFFFB800);   // Neon Turuncu/Sarı
  static const Color darkBackgroundColor = Color(0xFF1A1A2E); // Koyu Lacivert
  static const Color darkCardColor = Color(0xFF2D2D44);       // Koyu Gri
  static const Color darkTextColor = Colors.white70;

  // Açık Tema Renkleri
  static const Color lightPrimaryColor = Color(0xFF007BFF); // Canlı Mavi
  static const Color lightSuccessColor = Color(0xFF28A745); // Canlı Yeşil
  static const Color lightErrorColor = Color(0xFFDC3545);   // Canlı Kırmızı
  static const Color lightWarningColor = Color(0xFFFFC107); // Canlı Sarı
  static const Color lightBackgroundColor = Color(0xFFF4F7FC); // Çok Açık Gri
  static const Color lightCardColor = Colors.white;
  static const Color lightTextColor = Color(0xFF333333);

  // --- KOYU TEMA (DARK THEME) ---
  static final ThemeData darkTheme = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    primaryColor: darkPrimaryColor,
    scaffoldBackgroundColor: darkBackgroundColor,
    cardColor: darkCardColor,
    hintColor: darkPrimaryColor, // Vurgu rengi

    colorScheme: const ColorScheme.dark(
      primary: darkPrimaryColor,
      secondary: darkPrimaryColor,
      error: darkErrorColor,
      surface: darkBackgroundColor,
      onPrimary: Colors.black,
      onSecondary: Colors.black,
      onError: Colors.white,
      onSurface: Colors.white,
      tertiary: darkSuccessColor,
    ),

    textTheme: _buildTextTheme(ThemeData.dark().textTheme, darkTextColor, darkPrimaryColor),

    cardTheme: _buildCardTheme(darkCardColor, darkPrimaryColor),

    appBarTheme: _buildAppBarTheme(darkBackgroundColor, Colors.white),

    elevatedButtonTheme: _buildElevatedButtonTheme(darkPrimaryColor, Colors.black),
  );

  // --- AÇIK TEMA (LIGHT THEME) ---
  static final ThemeData lightTheme = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    primaryColor: lightPrimaryColor,
    scaffoldBackgroundColor: lightBackgroundColor,
    cardColor: lightCardColor,
    hintColor: lightPrimaryColor, // Vurgu rengi

    colorScheme: const ColorScheme.light(
      primary: lightPrimaryColor,
      secondary: lightPrimaryColor,
      error: lightErrorColor,
      surface: lightBackgroundColor,
      onPrimary: Colors.white,
      onSecondary: Colors.white,
      onError: Colors.white,
      onSurface: lightTextColor,
      tertiary: lightSuccessColor,
    ),

    textTheme: _buildTextTheme(ThemeData.light().textTheme, lightTextColor, lightPrimaryColor),

    cardTheme: _buildCardTheme(lightCardColor, lightPrimaryColor),

    appBarTheme: _buildAppBarTheme(lightBackgroundColor, lightTextColor),

    elevatedButtonTheme: _buildElevatedButtonTheme(lightPrimaryColor, Colors.white),
  );

  // --- YARDIMCI METOTLAR (HELPERS) ---

  static TextTheme _buildTextTheme(TextTheme base, Color textColor, Color primaryColor) {
    return base.copyWith(
      displayLarge: GoogleFonts.orbitron(fontSize: 48, fontWeight: FontWeight.bold, color: primaryColor),
      headlineMedium: GoogleFonts.orbitron(fontSize: 24, fontWeight: FontWeight.w600, color: primaryColor),
      headlineSmall: GoogleFonts.orbitron(fontSize: 18, fontWeight: FontWeight.bold, color: textColor),
      bodyLarge: GoogleFonts.robotoMono(fontSize: 16, color: textColor),
      bodyMedium: GoogleFonts.robotoMono(fontSize: 14, color: textColor.withValues(alpha: 0.8)),
      bodySmall: GoogleFonts.robotoMono(fontSize: 12, color: textColor.withValues(alpha: 0.6)),
      labelLarge: GoogleFonts.orbitron(fontSize: 16, fontWeight: FontWeight.w500, color: base.labelLarge?.color),
    );
  }

  static CardThemeData _buildCardTheme(Color cardColor, Color primaryColor) {
    return CardThemeData(
      elevation: 5,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: primaryColor.withValues(alpha: 0.3), width: 1),
      ),
      shadowColor: primaryColor.withValues(alpha: 0.2),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: cardColor, // Kart rengini burada belirtiyoruz
    );
  }

  static AppBarTheme _buildAppBarTheme(Color backgroundColor, Color foregroundColor) {
    return AppBarTheme(
      backgroundColor: backgroundColor,
      foregroundColor: foregroundColor,
      elevation: 0,
      centerTitle: true,
      titleTextStyle: GoogleFonts.orbitron(fontSize: 22, fontWeight: FontWeight.bold, color: foregroundColor),
    );
  }

  static ElevatedButtonThemeData _buildElevatedButtonTheme(Color backgroundColor, Color foregroundColor) {
    return ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: backgroundColor,
        foregroundColor: foregroundColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        textStyle: GoogleFonts.orbitron(fontSize: 16, fontWeight: FontWeight.bold),
      ),
    );
  }
}
