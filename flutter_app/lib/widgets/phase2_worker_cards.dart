import 'package:flutter/material.dart';
import '../models/application_model.dart';
import '../models/shift_invite_model.dart';
import '../models/standby_alert_model.dart';
import '../theme/app_theme.dart';
import 'shift_card.dart';

/// Worker Urgent Standby Opt-In Switch Card (Explore & Profile).
class StandbyOptInCard extends StatelessWidget {
  final bool enabled;
  final bool busy;
  final ValueChanged<bool> onChanged;

  const StandbyOptInCard({
    super.key,
    required this.enabled,
    required this.onChanged,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: enabled ? const Color(0xFFA7F3D0) : AppColors.border,
          width: enabled ? 1.3 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(6),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: enabled ? AppColors.amberSoft : AppColors.background,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(
              Icons.bolt_rounded,
              color: enabled ? AppColors.amber : AppColors.textMuted,
              size: 22,
            ),
          ),
          const SizedBox(width: 11),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Urgent Standby Alerts',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                SizedBox(height: 1),
                Text(
                  'Instant alerts for last-minute surge-pay shifts nearby',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Switch(
            value: enabled,
            activeTrackColor: AppColors.emerald,
            thumbColor: const WidgetStatePropertyAll(Colors.white),
            onChanged: busy ? null : onChanged,
          ),
        ],
      ),
    );
  }
}

/// T-3h Mandatory "Confirm Attendance" & T-1h "Heading to Workplace" Card (Zero GPS).
/// Strictly uses professional microcopy:
/// - "Confirm Attendance"
/// - "Unable to Attend"
/// - "Heading to Workplace" button / "En Route" status badge
class AttendanceActionCard extends StatelessWidget {
  final ApplicationModel app;
  final bool busy;
  final VoidCallback onConfirm;
  final VoidCallback onUnableToAttend;
  final VoidCallback onHeadingToWorkplace;

  const AttendanceActionCard({
    super.key,
    required this.app,
    required this.onConfirm,
    required this.onUnableToAttend,
    required this.onHeadingToWorkplace,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = app.shift;
    if (s == null) return const SizedBox.shrink();

    // Case 1: Needs T-3h Attendance Confirmation
    if (app.needsAttendanceConfirmation) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: app.isUnconfirmedRisk ? AppColors.danger : AppColors.amber,
            width: 1.6,
          ),
          boxShadow: [
            BoxShadow(
              color: AppColors.amber.withAlpha(24),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: app.isUnconfirmedRisk
                  ? AppColors.dangerSoft
                  : AppColors.amberSoft,
              child: Row(
                children: [
                  Icon(
                    app.isUnconfirmedRisk
                        ? Icons.warning_amber_rounded
                        : Icons.schedule_rounded,
                    size: 18,
                    color: app.isUnconfirmedRisk
                        ? AppColors.danger
                        : AppColors.urgentText,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      app.isUnconfirmedRisk
                          ? 'Confirmation Overdue • ${s.timeUntilStartLabel}'
                          : 'Confirm Attendance • ${s.timeUntilStartLabel}',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: app.isUnconfirmedRisk
                            ? AppColors.danger
                            : AppColors.urgentText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.title,
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    children: [
                      _MetaItem(
                        icon: Icons.location_on_outlined,
                        label: s.city,
                      ),
                      _MetaItem(
                        icon: Icons.access_time_rounded,
                        label: '${s.startTime} - ${s.endTime}',
                      ),
                      _MetaItem(
                        icon: Icons.payments_outlined,
                        label: Formatters.lkr(s.payAmount + app.surgeBonusAmount),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: busy ? null : onConfirm,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.emerald,
                      ),
                      icon: busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check_rounded, size: 19),
                      label: const Text('Confirm Attendance'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: OutlinedButton(
                      onPressed: busy ? null : onUnableToAttend,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textPrimary,
                        side: const BorderSide(color: AppColors.border),
                      ),
                      child: const Text('Unable to Attend'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // Case 2: Confirmed & within 1 hour of start -> 1-Tap "Heading to Workplace" (Zero GPS)
    if (app.canMarkHeadingToWorkplace) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.primaryBorder, width: 1.3),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.emeraldSoft,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Confirmed',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF047857),
                        ),
                      ),
                      SizedBox(width: 4),
                      Icon(
                        Icons.check_rounded,
                        size: 14,
                        color: Color(0xFF047857),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                const Icon(
                  Icons.schedule_rounded,
                  size: 15,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 4),
                Text(
                  s.timeUntilStartLabel,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              s.title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              '${s.venueName} • ${s.city} • ${s.startTime}',
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                onPressed: busy ? null : onHeadingToWorkplace,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                ),
                icon: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.directions_walk_rounded, size: 19),
                label: const Text('Heading to Workplace'),
              ),
            ),
          ],
        ),
      );
    }

    return const SizedBox.shrink();
  }
}

/// Worker Private Favorite Crew Shift Invite Card (1-Tap Accept or Decline).
class PrivateShiftInviteCard extends StatelessWidget {
  final ShiftInviteModel invite;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  const PrivateShiftInviteCard({
    super.key,
    required this.invite,
    required this.onAccept,
    required this.onDecline,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = invite.shift;
    if (s == null) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.primary, width: 1.4),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withAlpha(18),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            color: AppColors.primarySoft,
            child: Row(
              children: [
                const Icon(
                  Icons.favorite_rounded,
                  size: 16,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    'Private Shift Invite from ${s.employerName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primaryDark,
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    '1-Tap Accept',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.title,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${s.venueName} • ${s.city}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      Formatters.lkr(s.payAmount),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: AppColors.primaryDark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: [
                    _MetaItem(
                      icon: Icons.calendar_today_outlined,
                      label:
                          '${Formatters.shortDate(s.shiftDate)} • ${s.startTime} - ${s.endTime}',
                    ),
                    if (s.distanceKm != null)
                      _MetaItem(
                        icon: Icons.near_me_rounded,
                        label: '${ShiftCard.formatDistance(s.distanceKm!)} away',
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: busy ? null : onDecline,
                        child: const Text('Decline'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        onPressed: busy ? null : onAccept,
                        icon: busy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.check_circle_outline_rounded,
                                size: 18),
                        label: const Text('Accept Shift'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Urgent Standby Shift Card matching Mockup 3:
/// Amber left accent bar, distance + Surge Bonus pills, Direct Payout breakdown box,
/// and strict Tier CTA (Gold/Pro/Favorite -> Instant Accept; Silver/Bronze/New -> Respond).
class UrgentStandbyAlertCard extends StatelessWidget {
  final StandbyAlertModel alert;
  final bool busy;
  final VoidCallback onRespond;
  final VoidCallback? onTapDetails;

  const UrgentStandbyAlertCard({
    super.key,
    required this.alert,
    required this.onRespond,
    this.onTapDetails,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = alert.shift;
    if (s == null) return const SizedBox.shrink();

    final distText = alert.distanceKm != null
        ? ' • ${ShiftCard.formatDistance(alert.distanceKm!)} away'
        : '';

    return InkWell(
      onTap: onTapDetails,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFFCD34D), width: 1.4),
          boxShadow: [
            BoxShadow(
              color: AppColors.amber.withAlpha(24),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 5, color: AppColors.amber),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Top pills: URGENT STANDBY + Surge Bonus
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.amber,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.location_on_rounded,
                                  size: 13,
                                  color: AppColors.textPrimary,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  'URGENT STANDBY$distText',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (alert.hasSurgeBonus)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.emerald,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                '+${Formatters.lkr(alert.surgeBonusAmount)} Surge Bonus',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        s.title,
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${s.venueName} • ${s.city}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _MetaItem(
                        icon: Icons.calendar_today_outlined,
                        label:
                            '${Formatters.shortDate(s.shiftDate)}, ${s.startTime} - ${s.endTime}',
                      ),
                      const SizedBox(height: 10),

                      // Direct Payout Breakdown Box
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.primaryBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  Formatters.lkr(s.payAmount),
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w900,
                                    color: AppColors.primaryDark,
                                  ),
                                ),
                                if (alert.hasSurgeBonus)
                                  Text(
                                    '+ ${Formatters.lkr(alert.surgeBonusAmount)} Bonus',
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.emerald,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Text(
                                    'Direct Payout',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              alert.hasSurgeBonus
                                  ? 'Estimated Total: ${Formatters.lkr(alert.estimatedTotalPay)} • Recorded directly in wallet at check-out'
                                  : 'Paid directly via Cash or Bank Transfer upon check-out',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Strict Tier-Enforced Action Button
                      SizedBox(
                        width: double.infinity,
                        height: 45,
                        child: ElevatedButton.icon(
                          onPressed: (busy || alert.isResponded) ? null : onRespond,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: alert.isResponded
                                ? AppColors.border
                                : AppColors.primary,
                          ),
                          icon: busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  alert.isResponded
                                      ? Icons.hourglass_top_rounded
                                      : Icons.bolt_rounded,
                                  size: 18,
                                ),
                          label: Text(
                            alert.isResponded
                                ? 'Response Sent • Awaiting Employer Approval'
                                : (alert.canInstantAccept
                                    ? (alert.isEmployerFavorite
                                        ? 'Instant Accept (Favorite Crew)'
                                        : 'Instant Accept (Gold & Pro)')
                                    : 'Respond to Urgent Shift'),
                          ),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Center(
                        child: Text(
                          alert.canInstantAccept
                              ? 'First eligible responder secures the slot immediately'
                              : 'Employer confirms responders in 1 tap (Instant Accept is for Gold & Pro)',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetaItem extends StatelessWidget {
  final IconData icon;
  final String label;

  const _MetaItem({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: AppColors.textSecondary),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12.5,
            color: AppColors.textSecondary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
