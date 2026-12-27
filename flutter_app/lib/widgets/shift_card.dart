import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/shift_model.dart';
import '../theme/app_theme.dart';
import 'ez_components.dart';
import 'trust_badges.dart';
import 'verified_badge.dart';

/// Worker Shift Card following the EarnZI Design Upgrade Blueprint:
/// - 44 dp category icon tile (with category tint & rounded Material icon)
/// - Title, venue & distance, date & time
/// - Emerald pay (#047857) with explicit "fixed" or "per hour" pay rule
/// - Urgent/Surge shifts get a coral-rose surge gradient header strip + 2-pulse entrance
/// - Perks clearly labeled ("Meals included", "Transport included")
class ShiftCard extends StatelessWidget {
  final ShiftModel shift;
  final VoidCallback onTap;
  final VoidCallback onApply;
  final VoidCallback? onChat;
  final bool alreadyApplied;

  const ShiftCard({
    super.key,
    required this.shift,
    required this.onTap,
    required this.onApply,
    this.onChat,
    this.alreadyApplied = false,
  });

  static String formatDistance(double km) {
    if (km < 10) return '${km.toStringAsFixed(1)} km';
    return '${km.round()} km';
  }

  static ({Color bg, Color fg, Color border}) distanceStyle(double km) {
    if (km < 5.0) {
      return (
        bg: Ez.moneyTint,
        fg: Ez.money,
        border: const Color(0xFFA7F3D0),
      );
    }
    if (km <= 15.0) {
      return (
        bg: Ez.blueTint,
        fg: Ez.blue,
        border: const Color(0xFFBFDBFE),
      );
    }
    return (
      bg: Ez.warnTint,
      fg: Ez.warn,
      border: const Color(0xFFFDE68A),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isFull = shift.isFull;
    final isLow = shift.isLowSlots;
    final remaining = shift.slotsRemaining;
    final dist = shift.distanceKm;
    final isSurge = shift.isUrgent || shift.standbyActive;

    // Limit cards to at most 3 calm modifier tags
    final List<Widget> tags = [];
    if (shift.isInstantBook && tags.length < 3) {
      tags.add(const InstantBookBadge(compact: true));
    }
    if (shift.mealsIncluded && tags.length < 3) {
      tags.add(
        const SoftPill(text: 'Meals included', icon: Icons.restaurant_rounded),
      );
    }
    if (shift.transportAllowance && tags.length < 3) {
      tags.add(
        const SoftPill(
          text: 'Transport included',
          icon: Icons.directions_car_rounded,
        ),
      );
    }
    if (shift.workMode == 'online' && tags.length < 3) {
      tags.add(
        const SoftPill(
          text: 'Remote',
          bgColor: Color(0xFFF0F9FF),
          textColor: Color(0xFF0369A1),
          icon: Icons.laptop_rounded,
        ),
      );
    }
    if (!shift.employerVerified) {
      tags.insert(
        0,
        const SoftPill(
          text: 'Unverified employer',
          bgColor: Ez.warnTint,
          textColor: Ez.warn,
          icon: Icons.info_outline_rounded,
        ),
      );
    }
    if (tags.length > 3) {
      tags.removeRange(3, tags.length);
    }

    final payLabel = Formatters.payWithRule(
      shift.payAmount,
      shift.payRateType,
      hourlyRate: shift.hourlyRate,
    );

    final cardContent = Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Ez.rCard),
        boxShadow: Ez.e1,
      ),
      child: Material(
        color: Ez.surface,
        borderRadius: BorderRadius.circular(Ez.rCard),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(Ez.rCard),
          child: Ink(
            decoration: BoxDecoration(
              color: Ez.surface,
              borderRadius: BorderRadius.circular(Ez.rCard),
              border: Border.all(
                color: isSurge ? Ez.rose.withValues(alpha: 0.35) : Ez.border,
              ),
            ),
            child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Surge Gradient Top Strip for Urgent Surge shifts
            if (isSurge)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: Ez.s16,
                  vertical: 9,
                ),
                decoration: const BoxDecoration(gradient: Ez.surge),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Ez.glass,
                        borderRadius: BorderRadius.circular(Ez.rPill),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.bolt_rounded,
                            size: 13,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Urgent Surge',
                            style: EzText.chip.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    if (shift.standbySurgeBonus > 0)
                      Text(
                        '+${Formatters.lkr(shift.standbySurgeBonus)} bonus',
                        style: EzText.chip.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontFeatures: EzText.tabular,
                        ),
                      ),
                  ],
                ),
              ),

            Padding(
              padding: const EdgeInsets.all(Ez.s16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      EzCategoryTile(
                        category: shift.category,
                        workMode: shift.workMode,
                        isUrgent: isSurge,
                        size: 44,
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
                                  ? '${shift.venueName} · ${formatDistance(dist)}'
                                  : '${shift.venueName} · ${shift.city}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: EzText.meta,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${Formatters.shortDate(shift.shiftDate)} · ${Formatters.cleanTimeText(shift.startTime)} – ${Formatters.cleanTimeText(shift.endTime)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: EzText.meta,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Ez.s12),

                  // Emerald Pay (fixed / per hour) + Open Slots Badge
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          payLabel,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: EzText.moneyInline,
                        ),
                      ),
                      const SizedBox(width: Ez.s8),
                      _SlotsBadge(
                        isFull: isFull,
                        isLow: isLow,
                        remaining: remaining,
                        total: shift.slotsTotal,
                      ),
                    ],
                  ),

                  if (tags.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: tags,
                    ),
                  ],

                  const SizedBox(height: Ez.s12),

                  // Action Row: Optional Chat left + Blue (or Surge Coral-Rose) Apply right
                  Row(
                    children: [
                      if (onChat != null) ...[
                        Expanded(
                          flex: 2,
                          child: OutlinedButton.icon(
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              onChat!();
                            },
                            icon: const Icon(
                              Icons.chat_bubble_outline_rounded,
                              size: 16,
                              color: Ez.blue,
                            ),
                            label: const Text('Chat'),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        flex: 3,
                        child: FilledButton(
                          onPressed: (alreadyApplied || isFull)
                              ? null
                              : () {
                                  HapticFeedback.selectionClick();
                                  onApply();
                                },
                          style: FilledButton.styleFrom(
                            backgroundColor: isFull
                                ? Ez.dangerTint
                                : (alreadyApplied
                                    ? Ez.blueTint
                                    : (isSurge ? Ez.rose : Ez.blue)),
                            foregroundColor: isFull
                                ? Ez.danger
                                : (alreadyApplied ? Ez.blue : Colors.white),
                            disabledBackgroundColor:
                                isFull ? Ez.dangerTint : Ez.blueTint,
                            disabledForegroundColor:
                                isFull ? Ez.danger : Ez.ink2,
                            minimumSize: const Size(double.infinity, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(Ez.rButton),
                            ),
                          ),
                          child: Text(
                            alreadyApplied
                                ? 'Applied'
                                : (isFull
                                    ? 'Full'
                                    : (isSurge ? 'Accept Surge Shift' : 'Apply')),
                            maxLines: 2,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
      ),
    );

    if (isSurge) {
      return EzSurgePulse(child: cardContent);
    }
    return cardContent;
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
      bg = Ez.dangerTint;
      fg = Ez.danger;
      label = 'Full';
    } else if (isLow) {
      bg = remaining == 1 ? Ez.dangerTint : Ez.warnTint;
      fg = remaining == 1 ? Ez.danger : Ez.warn;
      label = remaining == 1 ? '1 left' : '$remaining left';
    } else {
      bg = Ez.bg;
      fg = Ez.ink2;
      label = '$remaining/$total open';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Ez.rPill),
      ),
      child: Text(
        label,
        softWrap: false,
        style: EzText.chip.copyWith(color: fg, fontWeight: FontWeight.w700),
      ),
    );
  }
}
