import 'package:material_ui/material_ui.dart';

/// Cinematic Dark Design system tokens matching MiPlayer visual specification.
abstract final class MiColors {
  static const Color bgPrimary = Color(0xFF0D0D0F);
  static const Color bgPureBlack = Color(0xFF000000);
  static const Color surface = Color(0xFF161618);
  static const Color elevated = Color(0xFF222225);
  static const Color hover = Color(0xFF2A2A2F);
  static const Color border = Color(0xFF2B2B30);
  static const Color borderSubtle = Color(0x33FFFFFF);

  static const Color primaryRed = Color(0xFFFF2638);
  static const Color secondaryRed = Color(0xFFD91F32);
  static const Color deepRed = Color(0xFF450D16);
  static const Color redGlow = Color(0x55FF2638);

  static const Color textPrimary = Color(0xFFF5F5F5);
  static const Color textSecondary = Color(0xFF9CA3AF);
  static const Color textMuted = Color(0xFF6B7280);

  static const Color hudScrimDark = Color(0xD90D0D0F);
  static const Color osdSurface = Color(0xE6141418);
  static const Color success = Color(0xFF22C55E);
  static const Color warning = Color(0xFFF59E0B);
}

ThemeData buildMiPlayerTheme() {
  const colorScheme = ColorScheme.dark(
    primary: MiColors.primaryRed,
    secondary: MiColors.secondaryRed,
    surface: MiColors.surface,
    onPrimary: Colors.white,
    onSecondary: Colors.white,
    onSurface: MiColors.textPrimary,
    outline: MiColors.border,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: MiColors.bgPrimary,
    canvasColor: MiColors.surface,
    cardColor: MiColors.surface,
    dividerColor: MiColors.border,
    fontFamily: 'Segoe UI',
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: MiColors.elevated,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: MiColors.border),
      ),
      textStyle: const TextStyle(color: MiColors.textPrimary, fontSize: 12),
      waitDuration: const Duration(milliseconds: 450),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(const Color(0x559CA3AF)),
      radius: const Radius.circular(4),
      thickness: WidgetStateProperty.all(5),
    ),
  );
}

/// Formats milliseconds as `MM:SS` or `HH:MM:SS`.
String formatDurationMs(int ms) {
  if (ms < 0) return '00:00';
  final totalSec = ms ~/ 1000;
  final hours = totalSec ~/ 3600;
  final minutes = (totalSec % 3600) ~/ 60;
  final seconds = totalSec % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    return '${hours.toString().padLeft(2, '0')}:$mm:$ss';
  }
  return '$mm:$ss';
}
