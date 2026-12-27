import 'package:flutter/material.dart';
import '../models/earning_model.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';
import 'report_payment_issue_sheet.dart';

/// Coordinates Cash Payment Receipt dialogs across WorkerShell and EarningsScreen
/// so the same receipt is never stacked twice simultaneously.
class CashReceiptCoordinator {
  CashReceiptCoordinator._();
  static bool _isShowing = false;
  static final Set<String> _handledInSession = {};
  static List<EarningModel>? _queuedEarnings;

  static bool get isShowing => _isShowing;

  static void resetSession() {
    _handledInSession.clear();
    _queuedEarnings = null;
  }

  /// Clears a specific earning from the session-handled set (e.g. when a worker
  /// explicitly taps "Review Cash Receipt" in Earnings History).
  static void allowRetry(String earningId) {
    _handledInSession.remove(earningId);
  }

  /// Checks a list of earnings and opens the non-dismissible Cash Payment Receipt dialog
  /// for each undismissed Cash payout sequentially. Queues concurrent arrivals safely.
  static Future<bool> showPendingCashReceipts({
    required BuildContext context,
    required List<EarningModel> earnings,
  }) async {
    if (!context.mounted) return false;
    if (_isShowing) {
      _queuedEarnings = earnings;
      return false;
    }

    _isShowing = true;
    bool changedAny = false;
    List<EarningModel>? batch = earnings;
    try {
      while (batch != null && context.mounted) {
        final pendingReceipts = batch
            .where((e) => e.needsCashReceipt && !_handledInSession.contains(e.id))
            .toList();
        batch = null;
        for (final earning in pendingReceipts) {
          if (!context.mounted) break;
          final result = await showCashPaymentReceiptDialog(
            context: context,
            earning: earning,
          );
          if (result == 'dismissed' || result == 'reported') {
            _handledInSession.add(earning.id);
            changedAny = true;
          }
        }
        if (_queuedEarnings != null) {
          batch = _queuedEarnings;
          _queuedEarnings = null;
        }
      }
    } finally {
      _isShowing = false;
      _queuedEarnings = null;
    }
    return changedAny;
  }
}

/// Strictly non-dismissible Cash Payment Receipt Dialog.
/// Safeguard #1: barrierDismissible=false + PopScope(canPop: false) so the worker
/// MUST explicitly tap "Got It / Close" or "Report Issue".
Future<String?> showCashPaymentReceiptDialog({
  required BuildContext context,
  required EarningModel earning,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _CashPaymentReceiptDialog(earning: earning),
  );
}

class _CashPaymentReceiptDialog extends StatefulWidget {
  final EarningModel earning;

  const _CashPaymentReceiptDialog({required this.earning});

  @override
  State<_CashPaymentReceiptDialog> createState() =>
      _CashPaymentReceiptDialogState();
}

class _CashPaymentReceiptDialogState extends State<_CashPaymentReceiptDialog> {
  bool _closing = false;
  bool _reporting = false;
  String? _error;

  Future<void> _confirmAndClose() async {
    if (_closing || _reporting) return;
    setState(() {
      _closing = true;
      _error = null;
    });
    try {
      await EarnziService.instance.workerDismissCashReceipt(widget.earning.id);
      if (!mounted) return;
      Navigator.pop(context, 'dismissed');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _closing = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _reportIssue() async {
    if (_closing || _reporting) return;
    setState(() => _reporting = true);
    try {
      final submitted = await showReportPaymentIssueSheet(
        context: context,
        earning: widget.earning,
      );
      if (submitted == true && mounted) {
        Navigator.pop(context, 'reported');
      }
    } finally {
      if (mounted) setState(() => _reporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.earning;

    return PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        contentPadding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 60,
                  height: 60,
                  decoration: const BoxDecoration(
                    color: AppColors.emeraldSoft,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.payments_rounded,
                    color: AppColors.emerald,
                    size: 32,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'Cash Payment Receipt',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${e.employerName ?? 'Employer'} marked this shift Paid in Cash',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                decoration: BoxDecoration(
                  color: AppColors.emeraldSoft,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFA7F3D0)),
                ),
                child: Column(
                  children: [
                    const Text(
                      'CASH RECEIVED',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF047857),
                        letterSpacing: 0.7,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      Formatters.lkr(e.calculatedAmount),
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF047857),
                        letterSpacing: -0.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  children: [
                    _ReceiptRow(
                      label: 'Shift',
                      value: e.shiftTitle ?? 'Completed Shift',
                    ),
                    const SizedBox(height: 6),
                    _ReceiptRow(
                      label: 'Worked',
                      value: e.workedDurationLabel,
                    ),
                    const SizedBox(height: 6),
                    _ReceiptRow(
                      label: 'Pay rule',
                      value: e.payRuleLabel,
                    ),
                    if (e.paidAt != null) ...[
                      const SizedBox(height: 6),
                      _ReceiptRow(
                        label: 'Marked Paid',
                        value: Formatters.clockTimeWithDate(e.paidAt!),
                      ),
                    ],
                    if (e.paymentNote.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      _ReceiptRow(
                        label: 'Note',
                        value: e.paymentNote.trim(),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.amberSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: const Text(
                  'Please check your cash now. Once you tap "Got It / Close", this Cash payment is finalized and Report Issue will no longer be available.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppColors.urgentText,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                height: 46,
                child: ElevatedButton(
                  onPressed: _closing ? null : _confirmAndClose,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.emerald,
                  ),
                  child: _closing
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Got It / Close'),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _closing ? null : _reportIssue,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  side: const BorderSide(color: Color(0xFFFCA5A5)),
                ),
                icon: const Icon(Icons.flag_outlined, size: 17),
                label: const Text('Report Issue'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReceiptRow extends StatelessWidget {
  final String label;
  final String value;

  const _ReceiptRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12.5,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
