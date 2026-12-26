import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/shift_model.dart';
import '../theme/app_theme.dart';
import 'ez_components.dart';
import 'trust_badges.dart';
import 'verified_badge.dart';

/// Worker Shift Card following the EarnZI Design System:
/// - 48 dp category icon tile (with category tint & rounded Material icon)
/// - Pay in Ez.money (#047857) on one non-wrapping line with tabular figures
/// - Urgent is an amber overlay chip keeping the category tile intact
/// - Maximum 3 perk/modifier chips for visual calm
/// - 48 dp minimum button height (wraps cleanly for Sinhala/Tamil & large text)
class ShiftCard extends StatelessWidget {
  final ShiftModel shift;
  final VoidCallback onTap;
  final VoidCallback onApply;
  final bool alreadyApplied;

  const ShiftCard({
    super.key,
    required this.shift,
    required this.onTap,
    required this.onApply,
    this.alreadyApplied = false,
  });

  static String formatDistance(double km) {
    if (km < 10) return '${km.toStringAsFixed(1)} km';
    return '${km.round()} km';
  }

  static ({Color bg, Color fg, Color border}) distanceStyle(double km) {
    if (km < 5.0) {
      return (
        bg: Ez.moneySoft,
        fg: Ez.money,
        border: const Color(0xFFA7F3D0),
      );
    }
    if (km <= 15.0) {
      return (
        bg: Ez.tint,
        fg: Ez.primaryDeep,
        border: const Color(0xFFBFDBFE),
      );
    }
    return (
      bg: Ez.warningSoft,
      fg: Ez.warningFg,
      border: const Color(0xFFFDE68A),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isFull = shift.isFull;
    final isLow = shift.isLowSlots;
    final remaining = shift.slotsRemaining;
    final dist = shift.distanceKm;

    // Limit cards to at most 3 tags so cards stay scannable and calm
    final List<Widget> tags = [];
    if (shift.isUrgent) {
      tags.add(const EzUrgentChip());
    }
    if (shift.isInstantBook && tags.length < 3) {
      tags.add(const InstantBookBadge(compact: true));
    }
    if (shift.mealsIncluded && tags.length < 3) {
      tags.add(const SoftPill(text: 'Meals', icon: Icons.restaurant_rounded));
    }
    if (shift.transportAllowance && tags.length < 3) {
      tags.add(
        const SoftPill(
          text: 'Transport',
          icon: Icons.directions_car_rounded,
        ),
      );
    }
    if (shift.workMode == 'online' && tags.length < 3) {
      tags.add(
        const SoftPill(
          text: 'Remote',
          bgColor: Color(0xFFCFFAFE),
          textColor: Color(0xFF155E75),
          icon: Icons.laptop_mac_rounded,
        ),
      );
    }
    if (shift.employerVerified && tags.length < 3) {
      tags.add(
        const SoftPill(
          text: 'Verified Partner',
          bgColor: Ez.moneySoft,
          textColor: Ez.money,
          icon: Icons.check_rounded,
        ),
      );
    } else if (!shift.employerVerified) {
      // Backend-sourced (profiles.is_verified): always visible, never crowded out
      tags.insert(
        0,
        const SoftPill(
          text: 'Unverified employer',
          bgColor: Ez.warningSoft,
          textColor: Ez.warningFg,
          icon: Icons.info_outline_rounded,
        ),
      );
    }

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Ez.rCard),
      child: Container(
        padding: const EdgeInsets.all(Ez.s16),
        decoration: BoxDecoration(
          color: Ez.surface,
          borderRadius: BorderRadius.circular(Ez.rCard),
          border: Border.all(color: Ez.divider),
          boxShadow: Ez.e1,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Row: 48dp Category Tile + Title/Venue + Emerald Pay (nowrap)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                EzCategoryTile(
                  category: shift.category,
                  workMode: shift.workMode,
                  size: 48,
                ),
                const SizedBox(width: Ez.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shift.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: EzText.cardTitle,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        dist != null
                            ? '${shift.venueName} • ${formatDistance(dist)}'
                            : '${shift.venueName} • ${shift.city}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Ez.inkSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Ez.s8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      Formatters.lkr(shift.payAmount),
                      softWrap: false,
                      style: EzText.moneyInline,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${Formatters.lkr(shift.hourlyRate)}/hr',
                      softWrap: false,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Ez.inkMuted,
                        fontWeight: FontWeight.w600,
                        fontFeatures: EzText.tabular,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: Ez.s12),

            // Time + Remaining Slots Row
            Row(
              children: [
                const Icon(
                  Icons.access_time_rounded,
                  size: 15,
                  color: Ez.inkSecondary,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    '${Formatters.shortDate(shift.shiftDate)} • ${Formatters.cleanTimeText(shift.startTime)} – ${Formatters.cleanTimeText(shift.endTime)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Ez.inkSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _SlotsBadge(
                  isFull: isFull,
                  isLow: isLow,
                  remaining: remaining,
                  total: shift.slotsTotal,
                ),
              ],
            ),
            const SizedBox(height: Ez.s12),

            // Bottom Row: Max 3 Tags + Apply / FULL Button
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: tags,
                  ),
                ),
                const SizedBox(width: Ez.s8),
                FilledButton(
                  onPressed: (alreadyApplied || isFull)
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          onApply();
                        },
                  style: FilledButton.styleFrom(
                    backgroundColor: isFull
                        ? Ez.dangerSoft
                        : (alreadyApplied ? Ez.tint : Ez.primary),
                    foregroundColor: isFull
                        ? Ez.danger
                        : (alreadyApplied ? Ez.primaryDeep : Colors.white),
                    disabledBackgroundColor:
                        isFull ? Ez.dangerSoft : Ez.tint,
                    disabledForegroundColor:
                        isFull ? Ez.danger : Ez.inkSecondary,
                    minimumSize: const Size(84, 42),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Ez.rControl),
                    ),
                  ),
                  child: Text(
                    alreadyApplied ? 'Applied' : (isFull ? 'Full' : 'Apply'),
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SlotsBadge extends StatelessWidget {
  final bool isFull;
  final bool isLow;
  final int remaining;
  final int total;

  const _SlotsBadge({
    required this.isFull,
    required this.isLow,
    required this.remaining,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color fg;
    final String label;

    if (isFull) {
      bg = Ez.dangerSoft;
      fg = Ez.danger;
      label = 'Full';
    } else if (isLow) {
      bg = remaining == 1 ? Ez.dangerSoft : Ez.warningSoft;
      fg = remaining == 1 ? Ez.danger : Ez.warningFg;
      label = remaining == 1 ? '1 left' : '$remaining left';
    } else {
      bg = Ez.canvas;
      fg = Ez.inkSecondary;
      label = '$remaining/$total open';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Ez.rChip),
      ),
      child: Text(
        label,
        softWrap: false,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
