import 'package:flutter/material.dart';
import 'ez_tokens.dart';

export 'ez_tokens.dart';

/// Compatibility aliases backed directly by [Ez] design system tokens.
class AppColors {
  static const Color primary = Ez.primary;
  static const Color primaryDark = Ez.primaryDeep;
  static const Color primarySoft = Ez.tint;
  static const Color primaryBorder = Color(0xFFBFDBFE);

  static const Color background = Ez.canvas;
  static const Color surface = Ez.surface;
  static const Color border = Ez.divider;
  static const Color controlBorder = Ez.controlBorder;

  static const Color textPrimary = Ez.ink;
  static const Color textSecondary = Ez.inkSecondary;
  static const Color textMuted = Ez.inkMuted;

  static const Color urgentBg = Ez.warningSoft;
  static const Color urgentText = Ez.warningFg;
  static const Color starGold = Ez.warning;

  static const Color emerald = Ez.money;
  static const Color emeraldSoft = Ez.moneySoft;
  static const Color amber = Ez.warning;
  static const Color amberSoft = Ez.warningSoft;

  static const Color danger = Ez.danger;
  static const Color dangerSoft = Ez.dangerSoft;
  static const Color uniBlue = Ez.indigo;
  static const Color uniBlueSoft = Ez.tint;
}

class AppTheme {
  static ThemeData get lightTheme {
    final scheme = ColorScheme.fromSeed(
      seedColor: Ez.primary,
      brightness: Brightness.light,
    ).copyWith(
      primary: Ez.primary,
      onPrimary: Colors.white,
      secondary: Ez.indigo,
      surface: Ez.surface,
      error: Ez.danger,
      onError: Colors.white,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      fontFamily: 'PlusJakartaSans',
      fontFamilyFallback: const ['NotoSansSinhala', 'NotoSansTamil'],
      scaffoldBackgroundColor: Ez.canvas,
      colorScheme: scheme,
      extensions: const [EzColors.light],
      dividerColor: Ez.divider,
      appBarTheme: const AppBarTheme(
        backgroundColor: Ez.surface,
        foregroundColor: Ez.ink,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: 'PlusJakartaSans',
          fontFamilyFallback: ['NotoSansSinhala', 'NotoSansTamil'],
          color: Ez.ink,
          fontSize: 19,
          fontWeight: FontWeight.w700,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Ez.surface,
        floatingLabelBehavior: FloatingLabelBehavior.auto,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Ez.rControl),
          borderSide: const BorderSide(color: Ez.controlBorder, width: 1.2),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Ez.rControl),
          borderSide: const BorderSide(color: Ez.controlBorder, width: 1.2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Ez.rControl),
          borderSide: const BorderSide(color: Ez.primary, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Ez.rControl),
          borderSide: const BorderSide(color: Ez.danger, width: 1.4),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Ez.rControl),
          borderSide: const BorderSide(color: Ez.danger, width: 1.8),
        ),
        labelStyle: const TextStyle(
          color: Ez.inkSecondary,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        hintStyle: const TextStyle(color: Ez.inkMuted, fontSize: 14),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: Ez.primary,
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ez.rControl),
          ),
          textStyle: EzText.button,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: Ez.primary,
          foregroundColor: Colors.white,
          elevation: 0,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ez.rControl),
          ),
          textStyle: EzText.button,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: Ez.ink,
          side: const BorderSide(color: Ez.controlBorder, width: 1.2),
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ez.rControl),
          ),
          textStyle: EzText.button,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: Ez.primaryDeep,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ez.rControl),
          ),
          textStyle: EzText.button,
        ),
      ),
      chipTheme: ChipThemeData(
        shape: const StadiumBorder(),
        side: const BorderSide(color: Ez.divider),
        selectedColor: Ez.tint,
        labelStyle: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Ez.ink,
        ),
      ),
    );
  }
}

/// Clean currency & date formatting helpers using non-breaking spaces (\u00A0)
/// so "Rs. 2,500" and "4:00 PM" never wrap mid-value.
class Formatters {
  static String lkr(num amount) {
    final intVal = amount.round();
    final str = intVal.abs().toString();
    final buf = StringBuffer();
    for (int i = 0; i < str.length; i++) {
      final posFromRight = str.length - i;
      if (i > 0 && posFromRight % 3 == 0) {
        buf.write(',');
      }
      buf.write(str[i]);
    }
    return 'Rs.\u00A0${intVal < 0 ? '-' : ''}${buf.toString()}';
  }

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];

  static String shortDate(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = DateTime(date.year, date.month, date.day);
    final diff = d.difference(today).inDays;
    final label = '${date.day}\u00A0${_months[date.month - 1]}';
    if (diff == 0) return 'Today, $label';
    if (diff == 1) return 'Tomorrow, $label';
    return label;
  }

  static String monthYear(DateTime date) {
    return '${_months[date.month - 1]} ${date.year}';
  }

  static String clockTime(DateTime dt) {
    final local = dt.toLocal();
    final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final hh = hour12.toString();
    final mm = local.minute.toString().padLeft(2, '0');
    final period = local.hour >= 12 ? 'PM' : 'AM';
    return '$hh:$mm\u00A0$period';
  }

  /// Replaces spaces before AM/PM with a non-breaking space so times stay together.
  static String cleanTimeText(String raw) {
    return raw.replaceAllMapped(
      RegExp(r'(\d{1,2}:\d{2})\s+(AM|PM)', caseSensitive: false),
      (m) => '${m.group(1)}\u00A0${m.group(2)!.toUpperCase()}',
    );
  }

  static String clockTimeWithDate(DateTime dt) {
    final local = dt.toLocal();
    final now = DateTime.now();
    final sameDay = local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    if (sameDay) return clockTime(local);
    return '${local.day}\u00A0${_months[local.month - 1]}, ${clockTime(local)}';
  }

  static String durationMinutes(int minutes) {
    final safe = minutes < 0 ? 0 : minutes;
    final h = safe ~/ 60;
    final m = safe % 60;
    if (h == 0) return '${m}m';
    return '${h}h ${m.toString().padLeft(2, '0')}m';
  }

  static String timeAgo(DateTime dt) {
    final diff = DateTime.now().difference(dt.toLocal());
    if (diff.inSeconds < 60) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}
