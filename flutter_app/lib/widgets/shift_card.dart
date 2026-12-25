import 'package:flutter/material.dart';
import '../models/shift_model.dart';
import '../theme/app_theme.dart';
import 'trust_badges.dart';
import 'verified_badge.dart';

/// Worker Shift Card with LKR pay hierarchy, color-coded distance badge,
/// conditional allowance chips, and live remaining slots / FULL indicator.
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
        bg: AppColors.emeraldSoft,
        fg: const Color(0xFF047857),
        border: const Color(0xFFA7F3D0),
      );
    }
    if (km <= 15.0) {
      return (
        bg: AppColors.primarySoft,
        fg: AppColors.primaryDark,
        border: AppColors.primaryBorder,
      );
    }
    return (
      bg: AppColors.amberSoft,
      fg: AppColors.urgentText,
      border: const Color(0xFFFDE68A),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isFull = shift.isFull;
    final isLow = shift.isLowSlots;
    final remaining = shift.slotsRemaining;
    final dist = shift.distanceKm;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isFull ? AppColors.border : AppColors.border,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withAlpha(8),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Row: Title + Venue + Prominent LKR Pay
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shift.title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${shift.venueName} • ${shift.city}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      Formatters.lkr(shift.payAmount),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      shift.payRateType == 'hourly'
                          ? '${Formatters.lkr(shift.hourlyRate)}/hr • ${shift.durationHours.toStringAsFixed(shift.durationHours % 1 == 0 ? 0 : 1)}h'
                          : 'Daily • ${Formatters.lkr(shift.hourlyRate)}/hr',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Date/Time + Distance Badge + Live Remaining Slots Row
            Row(
              children: [
                const Icon(
                  Icons.access_time_rounded,
                  size: 15,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    '${Formatters.shortDate(shift.shiftDate)} • ${shift.startTime} - ${shift.endTime}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),

            // Status badges: Instant Book + Color-coded Distance + Live Slots + Urgent
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (shift.isInstantBook) const InstantBookBadge(compact: true),
                if (dist != null) _DistanceBadge(distanceKm: dist),
                _SlotsBadge(
                  isFull: isFull,
                  isLow: isLow,
                  remaining: remaining,
                  total: shift.slotsTotal,
                ),
                if (shift.isUrgent) SoftPill.urgent('Urgent'),
              ],
            ),
            const SizedBox(height: 12),

            // Bottom Row: Allowances (only when available) + Apply / FULL CTA
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (shift.mealsIncluded)
                        const SoftPill(
                          text: 'Meals',
                          icon: Icons.restaurant_rounded,
                        ),
                      if (shift.transportAllowance)
                        const SoftPill(
                          text: 'Transport',
                          icon: Icons.directions_car_rounded,
                        ),
                      if (shift.instantPayout)
                        const SoftPill(
                          text: 'Instant Pay',
                          icon: Icons.bolt_rounded,
                        ),
                      if (shift.workMode == 'online')
                        SoftPill.uniStudent('Remote'),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 36,
                  child: ElevatedButton(
                    onPressed: (alreadyApplied || isFull) ? null : onApply,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isFull
                          ? AppColors.dangerSoft
                          : (alreadyApplied
                              ? AppColors.border
                              : AppColors.primary),
                      foregroundColor: isFull
                          ? AppColors.danger
                          : (alreadyApplied
                              ? AppColors.textSecondary
                              : Colors.white),
                      disabledBackgroundColor:
                          isFull ? AppColors.dangerSoft : AppColors.border,
                      disabledForegroundColor:
                          isFull ? AppColors.danger : AppColors.textSecondary,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      alreadyApplied
                          ? 'Applied'
                          : (isFull ? 'FULL' : 'Apply'),
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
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

class _DistanceBadge extends StatelessWidget {
  final double distanceKm;

  const _DistanceBadge({required this.distanceKm});

  @override
  Widget build(BuildContext context) {
    final style = ShiftCard.distanceStyle(distanceKm);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: style.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.near_me_rounded, size: 12.5, color: style.fg),
          const SizedBox(width: 4),
          Text(
            ShiftCard.formatDistance(distanceKm),
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: style.fg,
            ),
          ),
        ],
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
    final Color border;
    final IconData icon;
    final String label;

    if (isFull) {
      bg = AppColors.dangerSoft;
      fg = AppColors.danger;
      border = const Color(0xFFFECACA);
      icon = Icons.block_rounded;
      label = 'FULL';
    } else if (isLow) {
      bg = remaining == 1 ? AppColors.dangerSoft : AppColors.amberSoft;
      fg = remaining == 1 ? AppColors.danger : AppColors.urgentText;
      border =
          remaining == 1 ? const Color(0xFFFECACA) : const Color(0xFFFDE68A);
      icon = Icons.local_fire_department_rounded;
      label = remaining == 1 ? 'Only 1 slot left!' : '$remaining slots left!';
    } else {
      bg = AppColors.background;
      fg = AppColors.textSecondary;
      border = AppColors.border;
      icon = Icons.people_outline_rounded;
      label = '$remaining of $total slots left';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
