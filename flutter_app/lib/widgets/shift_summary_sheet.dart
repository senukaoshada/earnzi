import 'package:flutter/material.dart';
import '../models/application_model.dart';
import '../models/shift_model.dart';
import '../theme/app_theme.dart';

/// Clean Shift Completed Summary sheet shared by both Worker and Employer.
Future<void> showShiftSummarySheet({
  required BuildContext context,
  required ApplicationModel application,
  ShiftModel? shift,
  String? workerName,
  VoidCallback? onRateEmployer,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _ShiftSummarySheet(
      application: application,
      shift: shift ?? application.shift,
      workerName: workerName ?? application.worker?.fullName,
      onRateEmployer: onRateEmployer,
    ),
  );
}

class _ShiftSummarySheet extends StatelessWidget {
  final ApplicationModel application;
  final ShiftModel? shift;
  final String? workerName;
  final VoidCallback? onRateEmployer;

  const _ShiftSummarySheet({
    required this.application,
    this.shift,
    this.workerName,
    this.onRateEmployer,
  });

  @override
  Widget build(BuildContext context) {
    final checkInStr = application.checkInAt != null
        ? Formatters.clockTimeWithDate(application.checkInAt!)
        : '—';
    final checkOutStr = application.checkOutAt != null
        ? Formatters.clockTimeWithDate(application.checkOutAt!)
        : '—';

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.of(context).padding.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Center(
            child: Container(
              width: 64,
              height: 64,
              decoration: const BoxDecoration(
                color: AppColors.emerald,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.check_rounded,
                color: Colors.white,
                size: 38,
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Shift Completed',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          if (shift != null) ...[
            const SizedBox(height: 4),
            Text(
              '${shift!.title}${shift!.venueName.isNotEmpty ? ' • ${shift!.venueName}' : ''}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          if (workerName != null && workerName!.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Worker: $workerName',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.primaryDark,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                _SummaryRow(
                  label: 'Check-in',
                  value: checkInStr,
                  badge: application.isManualCheckIn ? 'Times added by employer' : null,
                ),
                const SizedBox(height: 10),
                _SummaryRow(
                  label: 'Check-out',
                  value: checkOutStr,
                  badge: application.isManualCheckOut ? 'Times added by employer' : null,
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Divider(height: 1, color: AppColors.border),
                ),
                Row(
                  children: [
                    const Icon(
                      Icons.schedule_rounded,
                      size: 18,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'Total Worked',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      application.workedDurationLabel,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
                if (shift != null || application.earning != null) ...[
                  if ((application.earning?.hasSurgeBonus == true) ||
                      application.hasSurgeBonus) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const Text(
                          'Urgent Surge Bonus',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF047857),
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '+${Formatters.lkr(application.earning?.hasSurgeBonus == true ? application.earning!.surgeBonusAmount : application.surgeBonusAmount)}',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF047857),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Text(
                        'Shift Pay Total',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        Formatters.lkr(
                          application.earning?.calculatedAmount ??
                              ((shift?.payAmount ?? 0) +
                                  (application.isStandbyReplacement
                                      ? application.surgeBonusAmount
                                      : 0)),
                        ),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          color: AppColors.primaryDark,
                        ),
                      ),
                    ],
                  ),
                ],
                if (application.earning != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    application.earning!.payRuleLabel,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Text(
                        'Payout Status',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: application.earning!.isPaid
                              ? AppColors.emeraldSoft
                              : (application.earning!.isIssueReported
                                  ? AppColors.dangerSoft
                                  : AppColors.amberSoft),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          application.earning!.isPaid
                              ? 'Paid • ${application.earning!.paymentMethodLabel}'
                              : application.earning!.statusLabel,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: application.earning!.isPaid
                                ? const Color(0xFF047857)
                                : (application.earning!.isIssueReported
                                    ? AppColors.danger
                                    : AppColors.urgentText),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (application.earning!.paymentNote.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        application.earning!.paymentNote.trim(),
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Done'),
            ),
          ),
          if (onRateEmployer != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () {
                Navigator.pop(context);
                onRateEmployer!();
              },
              icon: const Icon(
                Icons.star_outline_rounded,
                size: 18,
                color: AppColors.starGold,
              ),
              label: const Text(
                'Rate Employer',
                style: TextStyle(
                  color: AppColors.primaryDark,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  final String label;
  final String value;
  final String? badge;

  const _SummaryRow({
    required this.label,
    required this.value,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 14,
            color: AppColors.textSecondary,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (badge != null) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.amberSoft,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Text(
              badge!,
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: AppColors.urgentText,
              ),
            ),
          ),
        ],
        const Spacer(),
        Text(
          value,
          style: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}
