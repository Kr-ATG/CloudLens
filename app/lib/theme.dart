import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 单色主题的强调色。深色主题下接近白，浅色主题下接近黑。
const Color kAccent = Color(0xFF8E8E93);
const Color kAccent2 = Color(0xFF6E6E73);
const Color kSuccess = Color(0xFF8E8E93);
const Color kWarning = Color(0xFFB8B8BD);
const Color kDanger = Color(0xFF8E8E93);

class AppTheme {
  static ThemeData dark() {
    const bg = Color(0xFF000000);
    const surface = Color(0xFF0A0A0A);
    const card = Color(0xFF111111);
    const border = Color(0xFF262626);
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF8E8E93),
      brightness: Brightness.dark,
      surface: surface,
    ).copyWith(
      primary: const Color(0xFFEDEDED),
      onPrimary: Colors.black,
      secondary: const Color(0xFFA1A1A1),
      surface: surface,
      surfaceContainerHighest: card,
      outline: border,
      error: const Color(0xFFE5E5E5),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      fontFamily: 'Segoe UI',
      splashFactory: InkSparkle.splashFactory,
      dividerColor: border,
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: border, width: 0.8),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF0F0F0F),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFEDEDED), width: 1.4),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFFEDEDED),
          foregroundColor: Colors.black,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFFEDEDED),
          side: const BorderSide(color: border),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xFF1F1F1F),
          borderRadius: BorderRadius.circular(8),
        ),
      ),
    );
  }

  static ThemeData light() {
    const bg = Color(0xFFFFFFFF);
    const surface = Color(0xFFFFFFFF);
    const border = Color(0xFFE5E5E5);
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF6E6E73),
      brightness: Brightness.light,
      surface: surface,
    ).copyWith(
      primary: const Color(0xFF111111),
      onPrimary: Colors.white,
      secondary: const Color(0xFF6E6E73),
      surface: surface,
      surfaceContainerHighest: const Color(0xFFFAFAFA),
      outline: border,
      error: const Color(0xFF111111),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      fontFamily: 'Segoe UI',
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: border, width: 0.8),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF111111), width: 1.4),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF111111),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFF111111),
          side: const BorderSide(color: border),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    );
  }
}

String formatBytes(int? bytes, {int decimals = 1}) {
  if (bytes == null) return '—';
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  final i = (math.log(bytes) / math.log(1024)).floor().clamp(0, units.length - 1);
  final value = bytes / math.pow(1024, i);
  return '${value.toStringAsFixed(value >= 100 || i == 0 ? 0 : decimals)} ${units[i]}';
}

String formatSpeed(int bps) {
  if (bps <= 0) return '';
  return '${formatBytes(bps)}/s';
}

String formatDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final dt = DateTime.tryParse(iso)?.toLocal();
  if (dt == null) return iso;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}
