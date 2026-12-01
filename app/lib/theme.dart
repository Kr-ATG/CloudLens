import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 单色主题的强调色。深色主题下接近白，浅色主题下接近黑。
const Color kAccent = Color(0xFF8E8E93);
const Color kAccent2 = Color(0xFF6E6E73);
const Color kSuccess = Color(0xFF8E8E93);
const Color kWarning = Color(0xFFB8B8BD);
const Color kDanger = Color(0xFF8E8E93);

/// 全局中性色板。
///
/// 深色不再是纯黑，浅色也不再是纯白：两套主题都带一点灰度，
/// 长时间看窗口时对比度不会顶到极限，同时保留原来的单色极简风格。
class AppPalette {
  const AppPalette._();

  // 深色：石墨灰。层级从低到高：窗口 → 侧栏 → 面板 → 卡片。
  static const Color darkBg = Color(0xFF1B1C20);
  static const Color darkSidebar = Color(0xFF17181C);
  static const Color darkSurface = Color(0xFF212227);
  static const Color darkCard = Color(0xFF26272D);
  static const Color darkInput = Color(0xFF222328);
  static const Color darkBorder = Color(0xFF36373E);
  static const Color darkBorderSoft = Color(0xFF2D2E34);
  static const Color darkText = Color(0xFFEDEDF0);
  static const Color darkMuted = Color(0xFFA0A1A9);
  static const Color darkMenu = Color(0xFF2B2C33);
  static const Color darkMenuHover = Color(0xFF36373F);
  static const Color darkDanger = Color(0xFFE2A0A0);
  static const List<Color> darkHero = [
    Color(0xFF2A2B32),
    Color(0xFF24252B),
    Color(0xFF2E2F36),
  ];
  static const List<Color> darkBrand = [
    Color(0xFF202127),
    Color(0xFF292A31),
    Color(0xFF1E1F24),
  ];

  // 浅色：带灰的纸面，而不是纯白。
  static const Color lightBg = Color(0xFFF3F4F7);
  static const Color lightSidebar = Color(0xFFECEDF1);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color lightInput = Color(0xFFFFFFFF);
  static const Color lightBorder = Color(0xFFE1E2E7);
  static const Color lightBorderSoft = Color(0xFFEAEBEF);
  static const Color lightText = Color(0xFF1B1C21);
  static const Color lightMuted = Color(0xFF6E7078);
  static const Color lightMenu = Color(0xFFFFFFFF);
  static const Color lightMenuHover = Color(0xFFF2F3F6);
  static const Color lightDanger = Color(0xFFB44848);
  static const List<Color> lightHero = [
    Color(0xFFF9FAFC),
    Color(0xFFFFFFFF),
    Color(0xFFF1F2F5),
  ];

  static List<Color> heroGradient(BuildContext context) =>
      isDark(context) ? darkHero : lightHero;

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color sidebar(BuildContext context) =>
      isDark(context) ? darkSidebar : lightSidebar;

  static Color text(BuildContext context) =>
      isDark(context) ? darkText : lightText;

  static Color muted(BuildContext context) =>
      isDark(context) ? darkMuted : lightMuted;

  static Color border(BuildContext context) =>
      isDark(context) ? darkBorder : lightBorder;

  static Color menu(BuildContext context) =>
      isDark(context) ? darkMenu : lightMenu;

  static Color menuHover(BuildContext context) =>
      isDark(context) ? darkMenuHover : lightMenuHover;

  static Color danger(BuildContext context) =>
      isDark(context) ? darkDanger : lightDanger;
}

class AppTheme {
  static ThemeData dark() {
    const bg = AppPalette.darkBg;
    const surface = AppPalette.darkSurface;
    const card = AppPalette.darkCard;
    const border = AppPalette.darkBorder;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF9A9BA3),
          brightness: Brightness.dark,
          surface: surface,
        ).copyWith(
          primary: const Color(0xFFEDEDEF),
          onPrimary: const Color(0xFF17181C),
          secondary: const Color(0xFFB7B8C0),
          onSecondary: const Color(0xFF17181C),
          surface: surface,
          onSurface: AppPalette.darkText,
          onSurfaceVariant: AppPalette.darkMuted,
          surfaceContainerHighest: card,
          surfaceContainerHigh: const Color(0xFF2A2B31),
          surfaceContainer: const Color(0xFF26272D),
          surfaceContainerLow: const Color(0xFF222328),
          surfaceContainerLowest: bg,
          outline: border,
          outlineVariant: AppPalette.darkBorderSoft,
          error: AppPalette.darkDanger,
          onError: const Color(0xFF2A1414),
        );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: surface,
      fontFamily: 'Segoe UI',
      splashFactory: InkSparkle.splashFactory,
      dividerColor: border,
      iconTheme: const IconThemeData(color: Color(0xFFD8D8DD)),
      cardTheme: CardThemeData(
        color: card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: border, width: 0.8),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: border, width: 0.8),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppPalette.darkMenu,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        textStyle: const TextStyle(fontSize: 12.5, color: AppPalette.darkText),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: border, width: 0.8),
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: const WidgetStatePropertyAll(AppPalette.darkMenu),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(0),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(vertical: 6),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: border, width: 0.8),
            ),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppPalette.darkInput,
        hintStyle: TextStyle(
          color: AppPalette.darkMuted.withOpacity(0.7),
          fontSize: 12.5,
        ),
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
          borderSide: const BorderSide(color: Color(0xFFEDEDEF), width: 1.4),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFFEDEDEF),
          foregroundColor: const Color(0xFF17181C),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFFECECEF),
          side: const BorderSide(color: border),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xFF2D2E35),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF3C3D46), width: 0.8),
        ),
        textStyle: const TextStyle(fontSize: 11.5, color: Color(0xFFECECEF)),
      ),
    );
  }

  static ThemeData light() {
    const bg = AppPalette.lightBg;
    const surface = AppPalette.lightSurface;
    const border = AppPalette.lightBorder;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF6E7078),
          brightness: Brightness.light,
          surface: surface,
        ).copyWith(
          primary: const Color(0xFF1B1C21),
          onPrimary: Colors.white,
          secondary: const Color(0xFF6E7078),
          onSecondary: Colors.white,
          surface: surface,
          onSurface: AppPalette.lightText,
          onSurfaceVariant: AppPalette.lightMuted,
          surfaceContainerHighest: const Color(0xFFF0F1F4),
          surfaceContainerHigh: const Color(0xFFF5F6F8),
          surfaceContainer: const Color(0xFFFAFAFC),
          surfaceContainerLow: const Color(0xFFFCFCFD),
          surfaceContainerLowest: Colors.white,
          outline: border,
          outlineVariant: AppPalette.lightBorderSoft,
          error: AppPalette.lightDanger,
          onError: Colors.white,
        );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: surface,
      fontFamily: 'Segoe UI',
      dividerColor: border,
      iconTheme: const IconThemeData(color: Color(0xFF3B3C43)),
      cardTheme: CardThemeData(
        color: AppPalette.lightCard,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: border, width: 0.8),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppPalette.lightCard,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: border, width: 0.8),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: AppPalette.lightMenu,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        textStyle: const TextStyle(fontSize: 12.5, color: AppPalette.lightText),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: border, width: 0.8),
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: const WidgetStatePropertyAll(AppPalette.lightMenu),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(0),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(vertical: 6),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: border, width: 0.8),
            ),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppPalette.lightInput,
        hintStyle: TextStyle(
          color: AppPalette.lightMuted.withOpacity(0.65),
          fontSize: 12.5,
        ),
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
          borderSide: const BorderSide(color: Color(0xFF1B1C21), width: 1.4),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF1B1C21),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFF1B1C21),
          side: const BorderSide(color: border),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xFF26272C),
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: const TextStyle(fontSize: 11.5, color: Colors.white),
      ),
    );
  }
}

String formatBytes(int? bytes, {int decimals = 1}) {
  if (bytes == null) return '—';
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  final i = (math.log(bytes) / math.log(1024)).floor().clamp(
    0,
    units.length - 1,
  );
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
