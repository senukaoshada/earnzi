import 'package:flutter/material.dart';
import 'ez_tokens.dart';

export 'ez_tokens.dart';

/// Compatibility aliases backed directly by [Ez] design system tokens.
class AppColors {
  static const Color primary = Ez.blue;
  static const Color primaryDark = Ez.primaryDeep;
  static const Color primarySoft = Ez.blueTint;
  static const Color primaryBorder = Color(0xFFBFDBFE);

  static const Color background = Ez.bg;
  static const Color surface = Ez.surface;
  static const Color border = Ez.border;
  static const Color controlBorder = Ez.controlBorder;

  static const Color textPrimary = Ez.ink;
  static const Color textSecondary = Ez.ink2;
  static const Color textMuted = Ez.ink3;

  static const Color urgentBg = Ez.warnTint;
  static const Color urgentText = Ez.warn;
  static const Color starGold = Ez.warning;

  static const Color emerald = Ez.money;
  static const Color emeraldSoft = Ez.moneyTint;
  static const Color amber = Ez.warning;
  static const Color amberSoft = Ez.warnTint;

  static const Color danger = Ez.danger;
  static const Color dangerSoft = Ez.dangerTint;
  static const Color uniBlue = Ez.indigo;
  static const Color uniBlueSoft = Ez.blueTint;
}

class AppTheme {
  static ThemeData get lightTheme {
    final scheme = ColorScheme.fromSeed(
      seedColor: Ez.blue,
      brightness: Brightness.light,
    ).copyWith(
      primary: Ez.blue,
      onPrimary: Colors.white,
      secondary: Ez.indigo,
      surface: Ez.surface,
      error: Ez.danger,
      onError: Colors.white,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      fontFamily: 'Inter',
      fontFamilyFallback: const ['NotoSansSinhala', 'NotoSansTamil'],
      scaffoldBackgroundColor: Ez.bg,
      colorScheme: scheme,
      extensions: const [EzColors.light],
      dividerColor: Ez.border,
      appBarTheme: AppBarTheme(
        backgroundColor: Ez.surface,
        foregroundColor: Ez.ink,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: EzText.title,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Ez.surface,
        indicatorColor: Ez.blueTint,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 68,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return EzText.chip.copyWith(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            color: selected ? Ez.blue : Ez.ink2,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? Ez.blue : Ez.ink2,
            size: 24,
          );
        }),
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
          borderRadius: BorderRadius.circular(Ez.rInput),
          borderSide: const BorderSide(color: Ez.border, width: 1.2),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Ez.rInput),
          borderSide: const BorderSide(color: Ez.border, width: 1.2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Ez.rInput),
          borderSide: const BorderSide(color: Ez.blue, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Ez.rInput),
          borderSide: const BorderSide(color: Ez.danger, width: 1.4),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Ez.rInput),
          borderSide: const BorderSide(color: Ez.danger, width: 1.8),
        ),
        labelStyle: EzText.meta.copyWith(color: Ez.ink2),
        hintStyle: EzText.body.copyWith(color: Ez.ink3),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: Ez.blue,
          foregroundColor: Colors.white,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ez.rButton),
          ),
          textStyle: EzText.button,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: Ez.blue,
          foregroundColor: Colors.white,
          elevation: 0,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ez.rButton),
          ),
          textStyle: EzText.button,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: Ez.ink,
          side: const BorderSide(color: Ez.border, width: 1.3),
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ez.rButton),
          ),
          textStyle: EzText.button,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: Ez.blue,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Ez.rButton),
          ),
          textStyle: EzText.button,
        ),
      ),
      chipTheme: ChipThemeData(
        shape: const StadiumBorder(),
        side: const BorderSide(color: Ez.border),
        selectedColor: Ez.blueTint,
        labelStyle: EzText.chip.copyWith(color: Ez.ink),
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

  /// Compact map pin label e.g. "Rs. 3.2k" or "Rs. 850".
  static String compactK(num amount) {
    final val = amount.round();
    if (val >= 1000) {
      final k = val / 1000.0;
      final str = k % 1 == 0 ? k.toStringAsFixed(0) : k.toStringAsFixed(1);
      return 'Rs.\u00A0${str}k';
    }
    return 'Rs.\u00A0$val';
  }

  /// Explicit pay string showing fixed vs hourly rule ("Rs. 3,200 fixed" or "Rs. 500 per hour").
  static String payWithRule(num payAmount, String payRateType, {num? hourlyRate}) {
    if (payRateType.toLowerCase() == 'hourly') {
      final rate = (hourlyRate != null && hourlyRate > 0) ? hourlyRate : payAmount;
      return '${lkr(rate)} per hour';
    }
    return '${lkr(payAmount)} fixed';
  }

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];

  static const _fullMonths = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'
  ];

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  static String shortDate(DateTime date) {
    final local = date.toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final d = DateTime(local.year, local.month, local.day);
    final diff = d.difference(today).inDays;
    final label = '${local.day}\u00A0${_months[local.month - 1]}';
    if (diff == 0) return 'Today, $label';
    if (diff == 1) return 'Tomorrow, $label';
    return label;
  }

  /// E.g., "Fri 25 Dec"
  static String weekdayShortDate(DateTime date) {
    final local = date.toLocal();
    final wd = _weekdays[(local.weekday - 1).clamp(0, 6)];
    return '$wd ${local.day}\u00A0${_months[local.month - 1]}';
  }

  static String monthYear(DateTime date) {
    final local = date.toLocal();
    return '${_months[local.month - 1]} ${local.year}';
  }

  /// E.g., "December 2026"
  static String fullMonthYear(DateTime date) {
    final local = date.toLocal();
    return '${_fullMonths[local.month - 1]} ${local.year}';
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
    if (m == 0) return '${h}h';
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
