import 'package:flutter/material.dart';

/// Core EarnZI Design System Tokens (60-30-10 rule):
/// - 60% neutrals: blue-tinted page (#F5F7FF) with white cards
/// - 30% brand: Royal Blue (#2563EB) to Indigo (#4338CA)
/// - 10% accents: emerald money only, amber attention, coral-rose surge, red absent/destructive
abstract final class Ez {
  // Neutrals
  static const Color bg = Color(0xFFF5F7FF);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color border = Color(0xFFE0E6F5);
  static const Color ink = Color(0xFF0F172A);
  static const Color ink2 = Color(0xFF475569);
  static const Color ink3 = Color(0xFF5B6B82); // WCAG AA safe on #F5F7FF

  // Brand
  static const Color blue = Color(0xFF2563EB);
  static const Color indigo = Color(0xFF4338CA);
  static const Color blueTint = Color(0xFFEFF6FF);

  // Accents
  static const Color money = Color(0xFF047857);
  static const Color moneyTint = Color(0xFFECFDF5);
  static const Color warn = Color(0xFF92400E);
  static const Color warnTint = Color(0xFFFFFBEB);
  static const Color coral = Color(0xFFC2410C);
  static const Color rose = Color(0xFFBE123C);
  static const Color danger = Color(0xFFB91C1C);
  static const Color dangerTint = Color(0xFFFEF2F2);
  static const Color stepRing = Color(0xFFA5F3FC); // graphics on heroes only
  static const Color glass = Color(0x330F172A); // dark glass (20% #0F172A, >= 6.71 contrast)

  // Compatibility aliases (preserved so every existing widget stays valid)
  static const Color primary = blue;
  static const Color primaryDeep = Color(0xFF1D4ED8);
  static const Color indigoDeep = Color(0xFF3730A3);
  static const Color canvas = bg;
  static const Color tint = blueTint;
  static const Color divider = border;
  static const Color controlBorder = Color(0xFFCBD5E1);
  static const Color inkSecondary = ink2;
  static const Color inkMuted = ink3;
  static const Color moneySoft = moneyTint;
  static const Color mintOnBlue = Color(0xFFA7F3D0);
  static const Color warning = Color(0xFFF59E0B);
  static const Color warningSoft = warnTint;
  static const Color warningFg = warn;
  static const Color dangerSoft = dangerTint;
  static const Color streak = stepRing;
  static const Color streakSoft = Color(0xFFCFFAFE);
  static const Color cyanOnBlue = stepRing;
  static const Color glassEdge = Color(0x33FFFFFF);
  static const Color shimmerBase = Color(0xFFE8EDFB);
  static const Color shimmerHighlight = Color(0xFFF8FAFF);

  // Gradients (max one gradient hero per screen)
  static const LinearGradient hero = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [blue, indigo],
    stops: [0, 1],
  );

  static const LinearGradient surge = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [coral, rose],
    stops: [0, 1],
  );

  static const LinearGradient attention = surge;

  static const LinearGradient payout = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [money, Color(0xFF065F46)],
    stops: [0, 1],
  );

  // Elevation: e1 card, e2 hero, e3 bottom sheet
  static const List<BoxShadow> e0 = [];
  static const List<BoxShadow> e1 = [
    BoxShadow(color: Color(0x141E3A8A), blurRadius: 12, offset: Offset(0, 4)),
  ];
  static const List<BoxShadow> e2 = [
    BoxShadow(color: Color(0x3D2563EB), blurRadius: 24, offset: Offset(0, 10)),
  ];
  static const List<BoxShadow> e3 = [
    BoxShadow(color: Color(0x290F172A), blurRadius: 32, offset: Offset(0, -8)),
  ];

  // Spacing and radii
  static const double s4 = 4, s8 = 8, s12 = 12, s16 = 16, s24 = 24, s32 = 32;
  static const double s48 = 48;
  static const double rTile = 12,
      rButton = 12,
      rInput = 14,
      rCard = 16,
      rHero = 24,
      rPill = 999;

  // Radius aliases
  static const double rChip = rPill;
  static const double rControl = rButton;
  static const double rSheet = rHero;

  /// Dark glass tile background on hero gradients (#0F172A at 20%, WCAG AA >= 6.71).
  static Color glassTile({double alpha = 0.20}) =>
      const Color(0xFF0F172A).withValues(alpha: alpha < 0.20 ? 0.20 : alpha);
}

/// Core EarnZI typography factory (Inter + NotoSansSinhala + NotoSansTamil).
TextStyle ezText(double size, double line, FontWeight w) => TextStyle(
      fontFamily: 'Inter',
      fontFamilyFallback: const ['NotoSansSinhala', 'NotoSansTamil'],
      fontSize: size,
      height: line / size,
      fontWeight: w,
    );

/// Reduced-motion-safe animation duration helper.
Duration ezMotion(BuildContext context, int ms) =>
    MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : Duration(milliseconds: ms);

/// Blueprint alias for [ezMotion].
Duration ezDuration(BuildContext context, int ms) => ezMotion(context, ms);

/// Category styling (44px icon tile & badge, always paired with a text label).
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

  static EzCategoryStyle of(String? category, {String? workMode, bool isUrgent = false}) {
    if (isUrgent) {
      return const EzCategoryStyle(
        bg: Color(0xFFFFF1F2),
        fg: Color(0xFFBE123C),
        icon: Icons.bolt_rounded,
        label: 'Urgent Surge',
      );
    }
    final normalized = (category ?? '').trim().toLowerCase();
    if ((workMode ?? '').toLowerCase() == 'online' ||
        normalized == 'online' ||
        normalized == 'remote') {
      return const EzCategoryStyle(
        bg: Color(0xFFF0F9FF),
        fg: Color(0xFF0369A1),
        icon: Icons.laptop_rounded,
        label: 'Remote',
      );
    }
    switch (normalized) {
      case 'events':
      case 'event':
        return const EzCategoryStyle(
          bg: Color(0xFFF5F3FF),
          fg: Color(0xFF6D28D9),
          icon: Icons.celebration_rounded,
          label: 'Events',
        );
      case 'cafe':
      case 'hospitality':
      case 'cafe / hospitality':
        return const EzCategoryStyle(
          bg: Color(0xFFFFF7ED),
          fg: Color(0xFF9A3412),
          icon: Icons.local_cafe_rounded,
          label: 'Cafe',
        );
      case 'retail':
        return const EzCategoryStyle(
          bg: Color(0xFFF0FDFA),
          fg: Color(0xFF0F766E),
          icon: Icons.storefront_rounded,
          label: 'Retail',
        );
      case 'promotions':
      case 'promotion':
        return const EzCategoryStyle(
          bg: Color(0xFFFDF2F8),
          fg: Color(0xFFBE185D),
          icon: Icons.campaign_rounded,
          label: 'Promotions',
        );
      case 'delivery':
        return const EzCategoryStyle(
          bg: Color(0xFFEFF6FF),
          fg: Color(0xFF2563EB),
          icon: Icons.delivery_dining_rounded,
          label: 'Delivery',
        );
      case 'tutoring':
        return const EzCategoryStyle(
          bg: Color(0xFFEEF2FF),
          fg: Color(0xFF4338CA),
          icon: Icons.school_rounded,
          label: 'Tutoring',
        );
      default:
        return const EzCategoryStyle(
          bg: Ez.blueTint,
          fg: Ez.blue,
          icon: Icons.work_rounded,
          label: 'Shift',
        );
    }
  }
}

/// EarnZI Typography Scale (tabular figures for money, Sinhala/Tamil-safe line heights >= 1.45).
/// Declared `const` so existing `const Text(..., style: EzText.cardTitle)` calls compile cleanly.
abstract final class EzText {
  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];
  static const List<String> fallback = ['NotoSansSinhala', 'NotoSansTamil'];

  static const TextStyle display = TextStyle(
    fontFamily: 'Inter',
    fontFamilyFallback: fallback,
    fontSize: 34,
    height: 40 / 34,
    fontWeight: FontWeight.w800,
    fontFeatures: tabular,
    color: Ez.ink,
  );

  static const TextStyle moneyHero = display;

  static const TextStyle title = TextStyle(
    fontFamily: 'Inter',
    fontFamilyFallback: fallback,
    fontSize: 22,
    height: 28 / 22,
    fontWeight: FontWeight.w700,
    color: Ez.ink,
  );

  static const TextStyle cardTitle = TextStyle(
    fontFamily: 'Inter',
    fontFamilyFallback: fallback,
    fontSize: 17,
    height: 24 / 17,
    fontWeight: FontWeight.w700,
    color: Ez.ink,
  );

  static const TextStyle body = TextStyle(
    fontFamily: 'Inter',
    fontFamilyFallback: fallback,
    fontSize: 15,
    height: 22 / 15,
    fontWeight: FontWeight.w500,
    color: Ez.ink,
  );

  static const TextStyle meta = TextStyle(
    fontFamily: 'Inter',
    fontFamilyFallback: fallback,
    fontSize: 13,
    height: 18 / 13,
    fontWeight: FontWeight.w500,
    color: Ez.ink2,
  );

  static const TextStyle caption = meta;

  static const TextStyle button = TextStyle(
    fontFamily: 'Inter',
    fontFamilyFallback: fallback,
    fontSize: 15,
    height: 20 / 15,
    fontWeight: FontWeight.w700,
  );

  static const TextStyle chip = TextStyle(
    fontFamily: 'Inter',
    fontFamilyFallback: fallback,
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w600,
  );

  static const TextStyle moneyInline = TextStyle(
    fontFamily: 'Inter',
    fontFamilyFallback: fallback,
    fontSize: 16,
    height: 22 / 16,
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
    primary: Ez.blue,
    primaryDeep: Ez.primaryDeep,
    indigo: Ez.indigo,
    money: Ez.money,
    moneySoft: Ez.moneyTint,
    mintOnBlue: Ez.mintOnBlue,
    warning: Ez.warning,
    warningSoft: Ez.warnTint,
    warningFg: Ez.warn,
    danger: Ez.danger,
    dangerSoft: Ez.dangerTint,
    streak: Ez.stepRing,
    canvas: Ez.bg,
    surface: Ez.surface,
    tint: Ez.blueTint,
    ink: Ez.ink,
    inkSecondary: Ez.ink2,
    inkMuted: Ez.ink3,
    controlBorder: Ez.controlBorder,
    divider: Ez.border,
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
