import 'package:flutter/material.dart';

/// Core EarnZI Design System Tokens (60-30-10 rule:
/// 60% canvas & white surfaces, 30% blue & indigo, 10% semantic accents).
abstract final class Ez {
  // Brand & Core Palette
  static const Color primary = Color(0xFF2563EB);
  static const Color primaryDeep = Color(0xFF1D4ED8);
  static const Color indigo = Color(0xFF4338CA);
  static const Color indigoDeep = Color(0xFF3730A3);

  // Semantic Accents (never decorative; always pair with icon + word)
  static const Color money = Color(0xFF047857);
  static const Color moneySoft = Color(0xFFECFDF5);
  static const Color mintOnBlue = Color(0xFFA7F3D0);
  static const Color warning = Color(0xFFF59E0B);
  static const Color warningSoft = Color(0xFFFEF3C7);
  static const Color warningFg = Color(0xFF92400E);
  static const Color danger = Color(0xFFBE123C);
  static const Color dangerSoft = Color(0xFFFFE4E6);
  static const Color streak = Color(0xFF22D3EE);
  static const Color streakSoft = Color(0xFFCFFAFE);

  // Surfaces & Neutrals
  static const Color canvas = Color(0xFFF3F5FF);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color tint = Color(0xFFE8EDFF);
  static const Color shimmerHighlight = Color(0xFFF7F8FF);
  static const Color ink = Color(0xFF0F172A);
  static const Color inkSecondary = Color(0xFF475569);
  static const Color inkMuted = Color(0xFF64748B); // Captions on white only
  static const Color controlBorder = Color(0xFF7C87A6);
  static const Color divider = Color(0xFFDDE3F5);

  // Gradients (max one gradient surface per viewport)
  static const LinearGradient hero = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF1D4ED8), Color(0xFF4338CA), Color(0xFF3730A3)],
    stops: [0.0, 0.65, 1.0],
  );

  static const LinearGradient attention = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFBE123C), Color(0xFFC2410C)],
  );

  static const LinearGradient payout = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF047857), Color(0xFF065F46)],
  );

  // Spacing Scale
  static const double s4 = 4;
  static const double s8 = 8;
  static const double s12 = 12;
  static const double s16 = 16;
  static const double s24 = 24;
  static const double s32 = 32;
  static const double s48 = 48;

  // Corner Radii
  static const double rChip = 999;
  static const double rControl = 12;
  static const double rCard = 16;
  static const double rSheet = 24;

  // Elevations (cool navy-tinted shadows)
  static const List<BoxShadow> e0 = [];
  static const List<BoxShadow> e1 = [
    BoxShadow(color: Color(0x0F1E3A8A), blurRadius: 12, offset: Offset(0, 4)),
  ];
  static const List<BoxShadow> e2 = [
    BoxShadow(color: Color(0x1F1E3A8A), blurRadius: 24, offset: Offset(0, 8)),
  ];
  static const List<BoxShadow> e3 = [
    BoxShadow(color: Color(0x331E3A8A), blurRadius: 32, offset: Offset(0, 12)),
  ];

  static const Color coral = Color(0xFFC2410C);
  static const Color cyanOnBlue = Color(0xFF67E8F9);
  static const Color glassEdge = Color(0x33FFFFFF);

  // Glass tile background on hero gradient (12%–16% white, no BackdropFilter in lists)
  static Color glassTile({double alpha = 0.14}) =>
      Colors.white.withValues(alpha: alpha);
}

/// Reduced-motion-safe animation duration helper.
Duration ezMotion(BuildContext context, int ms) =>
    MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : Duration(milliseconds: ms);

/// Blueprint alias for [ezMotion].
Duration ezDuration(BuildContext context, int ms) => ezMotion(context, ms);

/// Category styling (background tint, foreground ink, Material rounded icon).
class EzCategoryStyle {
  final Color bg;
  final Color fg;
  final IconData icon;
  final String label;

  const EzCategoryStyle({
    required this.bg,
    required this.fg,
    required this.icon,
    required this.label,
  });

  static EzCategoryStyle of(String? category, {String? workMode}) {
    final normalized = (category ?? '').trim().toLowerCase();
    if ((workMode ?? '').toLowerCase() == 'online' ||
        normalized == 'online' ||
        normalized == 'remote') {
      return const EzCategoryStyle(
        bg: Color(0xFFCFFAFE),
        fg: Color(0xFF155E75),
        icon: Icons.laptop_mac_rounded,
        label: 'Remote',
      );
    }
    switch (normalized) {
      case 'events':
      case 'event':
        return const EzCategoryStyle(
          bg: Color(0xFFF3E8FF),
          fg: Color(0xFF6D28D9),
          icon: Icons.celebration_rounded,
          label: 'Events',
        );
      case 'cafe':
      case 'hospitality':
      case 'cafe / hospitality':
        return const EzCategoryStyle(
          bg: Color(0xFFFFEDD5),
          fg: Color(0xFF9A3412),
          icon: Icons.local_cafe_rounded,
          label: 'Cafe',
        );
      case 'retail':
        return const EzCategoryStyle(
          bg: Color(0xFFCCFBF1),
          fg: Color(0xFF0F766E),
          icon: Icons.storefront_rounded,
          label: 'Retail',
        );
      case 'promotions':
      case 'promotion':
        return const EzCategoryStyle(
          bg: Color(0xFFFCE7F3),
          fg: Color(0xFFBE185D),
          icon: Icons.campaign_rounded,
          label: 'Promotions',
        );
      case 'delivery':
        return const EzCategoryStyle(
          bg: Color(0xFFE8EDFF),
          fg: Color(0xFF1D4ED8),
          icon: Icons.delivery_dining_rounded,
          label: 'Delivery',
        );
      case 'tutoring':
        return const EzCategoryStyle(
          bg: Color(0xFFE0E7FF),
          fg: Color(0xFF4338CA),
          icon: Icons.school_rounded,
          label: 'Tutoring',
        );
      default:
        return const EzCategoryStyle(
          bg: Ez.tint,
          fg: Ez.primaryDeep,
          icon: Icons.work_rounded,
          label: 'Shift',
        );
    }
  }
}

/// EarnZI Typography Helpers (tabular figures for money & Sinhala/Tamil safe heights).
abstract final class EzText {
  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];

  static const TextStyle moneyHero = TextStyle(
    fontSize: 32,
    height: 40 / 32,
    fontWeight: FontWeight.w800,
    fontFeatures: tabular,
    color: Ez.ink,
  );

  static const TextStyle display = TextStyle(
    fontSize: 28,
    height: 36 / 28,
    fontWeight: FontWeight.w800,
    color: Ez.ink,
  );

  static const TextStyle title = TextStyle(
    fontSize: 20,
    height: 28 / 20,
    fontWeight: FontWeight.w700,
    color: Ez.ink,
  );

  static const TextStyle cardTitle = TextStyle(
    fontSize: 16,
    height: 24 / 16,
    fontWeight: FontWeight.w700,
    color: Ez.ink,
  );

  static const TextStyle body = TextStyle(
    fontSize: 14,
    height: 22 / 14,
    fontWeight: FontWeight.w500,
    color: Ez.ink,
  );

  static const TextStyle button = TextStyle(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w700,
  );

  static const TextStyle caption = TextStyle(
    fontSize: 12,
    height: 18 / 12,
    fontWeight: FontWeight.w500,
    color: Ez.inkSecondary,
  );

  static const TextStyle moneyInline = TextStyle(
    fontSize: 17,
    height: 22 / 17,
    fontWeight: FontWeight.w800,
    fontFeatures: tabular,
    color: Ez.money,
  );
}

/// ThemeExtension exposing every EarnZI token so widgets never hardcode hex colors.
@immutable
class EzColors extends ThemeExtension<EzColors> {
  final Color primary;
  final Color primaryDeep;
  final Color indigo;
  final Color money;
  final Color moneySoft;
  final Color mintOnBlue;
  final Color warning;
  final Color warningSoft;
  final Color warningFg;
  final Color danger;
  final Color dangerSoft;
  final Color streak;
  final Color canvas;
  final Color surface;
  final Color tint;
  final Color ink;
  final Color inkSecondary;
  final Color inkMuted;
  final Color controlBorder;
  final Color divider;

  const EzColors({
    required this.primary,
    required this.primaryDeep,
    required this.indigo,
    required this.money,
    required this.moneySoft,
    required this.mintOnBlue,
    required this.warning,
    required this.warningSoft,
    required this.warningFg,
    required this.danger,
    required this.dangerSoft,
    required this.streak,
    required this.canvas,
    required this.surface,
    required this.tint,
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.controlBorder,
    required this.divider,
  });

  static const EzColors light = EzColors(
    primary: Ez.primary,
    primaryDeep: Ez.primaryDeep,
    indigo: Ez.indigo,
    money: Ez.money,
    moneySoft: Ez.moneySoft,
    mintOnBlue: Ez.mintOnBlue,
    warning: Ez.warning,
    warningSoft: Ez.warningSoft,
    warningFg: Ez.warningFg,
    danger: Ez.danger,
    dangerSoft: Ez.dangerSoft,
    streak: Ez.streak,
    canvas: Ez.canvas,
    surface: Ez.surface,
    tint: Ez.tint,
    ink: Ez.ink,
    inkSecondary: Ez.inkSecondary,
    inkMuted: Ez.inkMuted,
    controlBorder: Ez.controlBorder,
    divider: Ez.divider,
  );

  static EzColors of(BuildContext context) =>
      Theme.of(context).extension<EzColors>() ?? light;

  @override
  EzColors copyWith({
    Color? primary,
    Color? primaryDeep,
    Color? indigo,
    Color? money,
    Color? moneySoft,
    Color? mintOnBlue,
    Color? warning,
    Color? warningSoft,
    Color? warningFg,
    Color? danger,
    Color? dangerSoft,
    Color? streak,
    Color? canvas,
    Color? surface,
    Color? tint,
    Color? ink,
    Color? inkSecondary,
    Color? inkMuted,
    Color? controlBorder,
    Color? divider,
  }) {
    return EzColors(
      primary: primary ?? this.primary,
      primaryDeep: primaryDeep ?? this.primaryDeep,
      indigo: indigo ?? this.indigo,
      money: money ?? this.money,
      moneySoft: moneySoft ?? this.moneySoft,
      mintOnBlue: mintOnBlue ?? this.mintOnBlue,
      warning: warning ?? this.warning,
      warningSoft: warningSoft ?? this.warningSoft,
      warningFg: warningFg ?? this.warningFg,
      danger: danger ?? this.danger,
      dangerSoft: dangerSoft ?? this.dangerSoft,
      streak: streak ?? this.streak,
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      tint: tint ?? this.tint,
      ink: ink ?? this.ink,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkMuted: inkMuted ?? this.inkMuted,
      controlBorder: controlBorder ?? this.controlBorder,
      divider: divider ?? this.divider,
    );
  }

  @override
  EzColors lerp(ThemeExtension<EzColors>? other, double t) {
    if (other is! EzColors) return this;
    return EzColors(
      primary: Color.lerp(primary, other.primary, t)!,
      primaryDeep: Color.lerp(primaryDeep, other.primaryDeep, t)!,
      indigo: Color.lerp(indigo, other.indigo, t)!,
      money: Color.lerp(money, other.money, t)!,
      moneySoft: Color.lerp(moneySoft, other.moneySoft, t)!,
      mintOnBlue: Color.lerp(mintOnBlue, other.mintOnBlue, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      warningFg: Color.lerp(warningFg, other.warningFg, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
      streak: Color.lerp(streak, other.streak, t)!,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      tint: Color.lerp(tint, other.tint, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      inkSecondary: Color.lerp(inkSecondary, other.inkSecondary, t)!,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
      controlBorder: Color.lerp(controlBorder, other.controlBorder, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
    );
  }
}
