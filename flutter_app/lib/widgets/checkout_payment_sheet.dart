import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/application_model.dart';
import '../models/earning_model.dart';
import '../models/shift_model.dart';
import '../models/user_profile.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';

/// Employer Combined Check-out & Payment Confirmation Sheet (Single or Bulk).
/// Shows auto-calculated LKR amounts and lets the employer choose:
/// 1. Confirm & Paid Now (Cash or Bank Transfer + optional reference/note)
/// 2. Confirm Only (Pay Later -> Pending)
Future<Map<String, dynamic>?> showCheckoutPaymentSheet({
  required BuildContext context,
  required ShiftModel shift,
  required List<ApplicationModel> applications,
}) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _CheckoutPaymentSheet(
      mode: _PayoutSheetMode.checkoutConfirm,
      shift: shift,
      applications: applications,
    ),
  );
}

/// Employer Pending Payout Settlement (Single or Mark All as Paid) & Issue Resolution Sheet.
Future<Map<String, dynamic>?> showSettlePayoutSheet({
  required BuildContext context,
  required ShiftModel shift,
  required List<ApplicationModel> applications,
  bool isResolvingIssue = false,
}) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _CheckoutPaymentSheet(
      mode: isResolvingIssue
          ? _PayoutSheetMode.resolveIssue
          : _PayoutSheetMode.settlePending,
      shift: shift,
      applications: applications,
    ),
  );
}

enum _PayoutSheetMode { checkoutConfirm, settlePending, resolveIssue }

class _CheckoutPaymentSheet extends StatefulWidget {
  final _PayoutSheetMode mode;
  final ShiftModel shift;
  final List<ApplicationModel> applications;

  const _CheckoutPaymentSheet({
    required this.mode,
    required this.shift,
    required this.applications,
  });

  @override
  State<_CheckoutPaymentSheet> createState() => _CheckoutPaymentSheetState();
}

class _CheckoutPaymentSheetState extends State<_CheckoutPaymentSheet> {
  late bool _payNow;
  String _paymentMethod = 'cash'; // 'cash' or 'bank_transfer'
  final _noteCtrl = TextEditingController();
  final Map<String, int> _ratings = {}; // Optional 1..5 stars per application_id
  final Map<String, bool> _favoriteState = {}; // workerId -> isFavorite
  final Map<String, bool> _initialFavorites = {};
  bool _submitting = false;
  String? _error;

  bool get _isCheckout => widget.mode == _PayoutSheetMode.checkoutConfirm;
  bool get _isResolving => widget.mode == _PayoutSheetMode.resolveIssue;
  bool get _isSingle => widget.applications.length == 1;

  @override
  void initState() {
    super.initState();
    _payNow = true;
    for (final a in widget.applications) {
      final isFav = a.worker?.isFavorite == true;
      _favoriteState[a.workerId] = isFav;
      _initialFavorites[a.workerId] = isFav;
    }
    // Default method smartly: if resolving a bank transfer issue, pre-select bank_transfer
    if (_isSingle) {
      final existingMethod = widget.applications.first.earning?.paymentMethod;
      if (existingMethod == 'bank_transfer' || existingMethod == 'cash') {
        _paymentMethod = existingMethod!;
      } else if (!_isCheckout &&
          widget.applications.first.worker?.hasBankDetails == true) {
        _paymentMethod = 'bank_transfer';
      }
    }
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  int _workedMinutesFor(ApplicationModel app) {
    if (app.earning != null && app.earning!.workedMinutes > 0) {
      return app.earning!.workedMinutes;
    }
    final mins = app.computedWorkedMinutes;
    if (mins != null && mins > 0) return mins;
    return (widget.shift.durationHours * 60).round().clamp(1, 1440);
  }

  double _amountFor(ApplicationModel app) {
    if (app.earning != null && !_isCheckout) {
      return app.earning!.calculatedAmount;
    }
    return EarningModel.calculateAmount(
      shift: widget.shift,
      workedMinutes: _workedMinutesFor(app),
      surgeBonus: app.isStandbyReplacement ? app.surgeBonusAmount : 0,
    );
  }

  double get _totalAmount =>
      widget.applications.fold<double>(0, (sum, a) => sum + _amountFor(a));

  void _copyBankDetails(UserProfile worker) {
    final text = worker.formattedBankDetailsForCopy;
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied ${worker.fullName}\'s bank details!'),
        backgroundColor: AppColors.emerald,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _submit() async {
    final payingNow = !_isCheckout || _payNow;
    if (payingNow &&
        _paymentMethod == 'bank_transfer' &&
        _noteCtrl.text.trim().length < 3) {
      HapticFeedback.vibrate();
      setState(() {
        _error =
            'Please enter a bank transfer reference (e.g. BOC Ref #1234) before marking paid.';
      });
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      if (_isCheckout) {
        final ids = widget.applications.map((a) => a.id).toList();
        final count = await EarnziService.instance.employerConfirmCheckOut(
          ids,
          payNow: _payNow,
          paymentMethod: _payNow ? _paymentMethod : null,
          paymentNote: _payNow ? _noteCtrl.text.trim() : '',
          ratings: _ratings.isNotEmpty ? _ratings : null,
        );
        // Apply any 1-tap Favorite Crew heart toggles now that shift is completed
        for (final entry in _favoriteState.entries) {
          if (entry.value != (_initialFavorites[entry.key] ?? false)) {
            try {
              await EarnziService.instance.toggleFavoriteWorker(entry.key);
            } catch (_) {}
          }
        }
        if (!mounted) return;
        Navigator.pop(context, {
          'count': count,
          'payNow': _payNow,
          'paymentMethod': _payNow ? _paymentMethod : null,
          'totalAmount': _totalAmount,
        });
      } else {
        final earningIds = widget.applications
            .map((a) => a.earning?.id)
            .whereType<String>()
            .where((id) => id.isNotEmpty)
            .toList();
        if (earningIds.isEmpty) {
          throw Exception('No pending earning records found for this shift.');
        }
        final res = await EarnziService.instance.employerMarkEarningsPaid(
          earningIds: earningIds,
          paymentMethod: _paymentMethod,
          paymentNote: _noteCtrl.text.trim(),
        );
        if (!mounted) return;
        Navigator.pop(context, {
          'count': (res['paid_count'] as num?)?.toInt() ?? earningIds.length,
          'resolved': _isResolving,
          'paymentMethod': _paymentMethod,
          'totalAmount': (res['total_amount'] as num?)?.toDouble() ?? _totalAmount,
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final singleApp = _isSingle ? widget.applications.first : null;
    final singleWorker = singleApp?.worker;
    final singleEarning = singleApp?.earning;

    final String title;
    final String subtitle;
    if (_isCheckout) {
      title = _isSingle
          ? 'Confirm Check-out & Payment'
          : 'Confirm All Check-outs (${widget.applications.length})';
      subtitle = widget.shift.payRateType == 'hourly'
          ? 'Auto-calculated from ${Formatters.lkr(widget.shift.hourlyRate)}/hr × worked duration'
          : 'Auto-calculated from fixed shift pay';
    } else if (_isResolving) {
      title = 'Resolve Payment Issue';
      subtitle = 'Review the worker\'s note and mark settled with your reference';
    } else {
      title = _isSingle
          ? 'Mark Shift as Paid'
          : 'Mark All as Paid (${widget.applications.length})';
      subtitle = 'Worker wallet updates instantly with a realtime notification';
    }

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.9,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.of(context).viewInsets.bottom +
            MediaQuery.of(context).padding.bottom +
            18,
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
            const SizedBox(height: 14),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _isResolving
                        ? AppColors.dangerSoft
                        : AppColors.emeraldSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    _isResolving
                        ? Icons.report_problem_rounded
                        : Icons.payments_rounded,
                    color: _isResolving
                        ? AppColors.danger
                        : const Color(0xFF047857),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            // Issue details card when resolving a worker's reported issue
            if (_isResolving && singleEarning != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.dangerSoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFCA5A5)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.flag_rounded,
                          size: 16,
                          color: AppColors.danger,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            singleEarning.issueReason ?? 'Payment Issue Reported',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: AppColors.danger,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (singleEarning.issueNote != null &&
                        singleEarning.issueNote!.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        '"${singleEarning.issueNote!.trim()}"',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textPrimary,
                          fontStyle: FontStyle.italic,
                          height: 1.35,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    const Text(
                      'Marking Paid again resolves this report and notifies the worker without forcing double payment.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 14),

            // Auto-calculated LKR breakdown box
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (int i = 0; i < widget.applications.length; i++) ...[
                    _WorkerAmountRow(
                      app: widget.applications[i],
                      workedMinutes: _workedMinutesFor(widget.applications[i]),
                      amount: _amountFor(widget.applications[i]),
                      showCopyBank: !_isSingle &&
                          widget.applications[i].worker?.hasBankDetails == true,
                      onCopyBank: widget.applications[i].worker != null
                          ? () => _copyBankDetails(widget.applications[i].worker!)
                          : null,
                    ),
                    if (i < widget.applications.length - 1)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Divider(height: 1, color: AppColors.border),
                      ),
                  ],
                  if (!_isSingle) ...[
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Divider(height: 1, color: AppColors.border),
                    ),
                    Row(
                      children: [
                        Text(
                          'Total Payout (${widget.applications.length} workers)',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          Formatters.lkr(_totalAmount),
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                            color: AppColors.primaryDark,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            // Optional Lightweight Employer Star Rating (Zero Extra Screens)
            if (_isCheckout) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.star_rounded,
                          size: 18,
                          color: AppColors.starGold,
                        ),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'Rate Worker Performance (Optional)',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        if (_ratings.isNotEmpty)
                          TextButton(
                            onPressed: () => setState(() => _ratings.clear()),
                            style: TextButton.styleFrom(
                              foregroundColor: AppColors.textSecondary,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text(
                              'Skip',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Skipping leaves the rating neutral with zero penalty.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    if (!_isSingle) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => setState(() {
                                for (final a in widget.applications) {
                                  _ratings[a.id] = 5;
                                }
                              }),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.urgentText,
                                backgroundColor: AppColors.amberSoft,
                                side: const BorderSide(color: Color(0xFFFCD34D)),
                                padding: const EdgeInsets.symmetric(vertical: 8),
                              ),
                              icon: const Icon(
                                Icons.star_rounded,
                                size: 16,
                                color: AppColors.starGold,
                              ),
                              label: const Text(
                                'Rate All 5 Stars',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    for (final app in widget.applications)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                app.worker?.fullName.isNotEmpty == true
                                    ? app.worker!.fullName
                                    : 'Worker',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: List.generate(5, (idx) {
                                final star = idx + 1;
                                final current = _ratings[app.id] ?? 0;
                                return InkWell(
                                  onTap: () => setState(() {
                                    if (current == star) {
                                      _ratings.remove(app.id);
                                    } else {
                                      _ratings[app.id] = star;
                                    }
                                  }),
                                  borderRadius: BorderRadius.circular(14),
                                  child: Padding(
                                    padding: const EdgeInsets.all(3),
                                    child: Icon(
                                      star <= current
                                          ? Icons.star_rounded
                                          : Icons.star_outline_rounded,
                                      size: 24,
                                      color: star <= current
                                          ? AppColors.starGold
                                          : AppColors.textMuted,
                                    ),
                                  ),
                                );
                              }),
                            ),
                            const SizedBox(width: 4),
                            Tooltip(
                              message: (_favoriteState[app.workerId] == true)
                                  ? 'Remove from Favorite Crew'
                                  : 'Add to Favorite Crew',
                              child: InkWell(
                                onTap: () => setState(() {
                                  _favoriteState[app.workerId] =
                                      !(_favoriteState[app.workerId] == true);
                                }),
                                borderRadius: BorderRadius.circular(16),
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(
                                    (_favoriteState[app.workerId] == true)
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_border_rounded,
                                    size: 22,
                                    color: (_favoriteState[app.workerId] == true)
                                        ? AppColors.danger
                                        : AppColors.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],

            // Mode Choice: Confirm & Paid Now vs Confirm Only (Pay Later)
            if (_isCheckout) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: _OptionCard(
                      title: 'Confirm & Paid Now',
                      subtitle: 'Complete + Paid in 1 step',
                      icon: Icons.check_circle_rounded,
                      selected: _payNow,
                      accentColor: AppColors.emerald,
                      onTap: () => setState(() => _payNow = true),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _OptionCard(
                      title: 'Confirm Only',
                      subtitle: 'Pay Later (Pending)',
                      icon: Icons.schedule_rounded,
                      selected: !_payNow,
                      accentColor: AppColors.primary,
                      onTap: () => setState(() => _payNow = false),
                    ),
                  ),
                ],
              ),
            ],

            // Payment Method + Optional Bank Details Copy + Optional Note
            if (!_isCheckout || _payNow) ...[
              const SizedBox(height: 14),
              const Text(
                'Payment Method',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _MethodChip(
                      label: 'Cash',
                      icon: Icons.payments_outlined,
                      selected: _paymentMethod == 'cash',
                      onTap: () => setState(() => _paymentMethod = 'cash'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _MethodChip(
                      label: 'Bank Transfer',
                      icon: Icons.account_balance_rounded,
                      selected: _paymentMethod == 'bank_transfer',
                      onTap: () =>
                          setState(() => _paymentMethod = 'bank_transfer'),
                    ),
                  ),
                ],
              ),

              // Quick Copy Bank Details card (when single worker has saved bank details)
              if (_isSingle &&
                  singleWorker != null &&
                  singleWorker.hasBankDetails &&
                  (_paymentMethod == 'bank_transfer' || !_isCheckout)) ...[
                const SizedBox(height: 12),
                WorkerBankDetailsCard(
                  worker: singleWorker,
                  onCopy: () => _copyBankDetails(singleWorker),
                ),
              ] else if (_isSingle && _paymentMethod == 'bank_transfer') ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.amberSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        size: 16,
                        color: AppColors.urgentText,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'This worker has not saved Bank Details in their Wallet. Use In-App Chat if you need their account number.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.urgentText,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (!_isSingle && _paymentMethod == 'bank_transfer') ...[
                Builder(
                  builder: (_) {
                    final missing = widget.applications
                        .where((a) => a.worker?.hasBankDetails != true)
                        .map((a) => a.worker?.fullName.isNotEmpty == true
                            ? a.worker!.fullName
                            : 'Worker')
                        .toList();
                    if (missing.isEmpty) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.amberSoft,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.info_outline_rounded,
                              size: 16,
                              color: AppColors.urgentText,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Missing saved bank details for: ${missing.join(', ')}. Use In-App Chat to collect account info before transfer.',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.urgentText,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],

              const SizedBox(height: 12),
              TextField(
                controller: _noteCtrl,
                maxLength: 200,
                decoration: InputDecoration(
                  labelText: _paymentMethod == 'bank_transfer'
                      ? (_isResolving
                          ? 'Bank Transfer Reference (Required)'
                          : 'Bank Transfer Reference (Required)')
                      : (_isResolving
                          ? 'Resolution Reference / Note (Optional)'
                          : 'Reference / Note (Optional)'),
                  hintText: _paymentMethod == 'bank_transfer'
                      ? 'e.g. Commercial Bank Ref #448920'
                      : 'e.g. Paid in cash at venue',
                  counterText: '',
                ),
              ),
            ] else ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.primaryBorder),
                ),
                child: const Row(
                  children: [
                    Icon(
                      Icons.schedule_rounded,
                      size: 18,
                      color: AppColors.primaryDark,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Shift will be marked Completed and the earning saved as Pending. You can mark it Paid anytime from this dashboard.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.primaryDark,
                          fontWeight: FontWeight.w600,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            if (_error != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.dangerSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],

            const SizedBox(height: 16),
            SizedBox(
              height: 48,
              child: ElevatedButton(
                onPressed: _submitting ? null : _submit,
                style: ElevatedButton.styleFrom(
                  backgroundColor: (!_isCheckout || _payNow)
                      ? AppColors.emerald
                      : AppColors.primary,
                ),
                child: _submitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : Text(_buttonLabel()),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _buttonLabel() {
    final amountStr = Formatters.lkr(_totalAmount);
    final methodLabel = _paymentMethod == 'cash' ? 'Cash' : 'Bank';
    if (_isCheckout) {
      if (_payNow) {
        return 'Confirm & Mark Paid ($methodLabel • $amountStr)';
      }
      return 'Confirm Check-out (Pay Later • $amountStr)';
    }
    if (_isResolving) {
      return 'Resolve & Mark Paid ($methodLabel)';
    }
    return _isSingle
        ? 'Mark Paid ($methodLabel • $amountStr)'
        : 'Mark All ${widget.applications.length} Paid ($methodLabel • $amountStr)';
  }
}

/// Reusable compact card showing a worker's optional Bank Details with 1-tap Copy.
class WorkerBankDetailsCard extends StatelessWidget {
  final UserProfile worker;
  final VoidCallback onCopy;

  const WorkerBankDetailsCard({
    super.key,
    required this.worker,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.primarySoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.primaryBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(
              Icons.account_balance_rounded,
              size: 18,
              color: AppColors.primaryDark,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${worker.bankName ?? 'Bank'}${worker.bankBranch != null && worker.bankBranch!.trim().isNotEmpty ? ' • ${worker.bankBranch!.trim()}' : ''}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  worker.bankAccountNumber ?? '',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryDark,
                    letterSpacing: 0.4,
                  ),
                ),
                if (worker.bankAccountHolder != null &&
                    worker.bankAccountHolder!.trim().isNotEmpty)
                  Text(
                    worker.bankAccountHolder!.trim(),
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: onCopy,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.primaryDark,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(Icons.copy_rounded, size: 15),
            label: const Text(
              'Copy',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkerAmountRow extends StatelessWidget {
  final ApplicationModel app;
  final int workedMinutes;
  final double amount;
  final bool showCopyBank;
  final VoidCallback? onCopyBank;

  const _WorkerAmountRow({
    required this.app,
    required this.workedMinutes,
    required this.amount,
    this.showCopyBank = false,
    this.onCopyBank,
  });

  @override
  Widget build(BuildContext context) {
    final name = app.worker?.fullName.isNotEmpty == true
        ? app.worker!.fullName
        : 'Worker';
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                'Worked: ${Formatters.durationMinutes(workedMinutes)}${app.hasSurgeBonus ? ' • Includes +${Formatters.lkr(app.surgeBonusAmount)} Surge' : (app.earning?.hasSurgeBonus == true ? ' • Includes +${Formatters.lkr(app.earning!.surgeBonusAmount)} Surge' : '')}',
                style: TextStyle(
                  fontSize: 12,
                  color: (app.hasSurgeBonus || app.earning?.hasSurgeBonus == true)
                      ? const Color(0xFF047857)
                      : AppColors.textSecondary,
                  fontWeight:
                      (app.hasSurgeBonus || app.earning?.hasSurgeBonus == true)
                          ? FontWeight.w700
                          : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
        if (showCopyBank && onCopyBank != null) ...[
          TextButton.icon(
            onPressed: onCopyBank,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.primaryDark,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(Icons.copy_rounded, size: 14),
            label: const Text(
              'Bank',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 6),
        ],
        Text(
          Formatters.lkr(amount),
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: AppColors.primaryDark,
          ),
        ),
      ],
    );
  }
}

class _OptionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;

  const _OptionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: selected
              ? accentColor.withValues(alpha: 0.1)
              : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? accentColor : AppColors.border,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              icon,
              size: 19,
              color: selected ? accentColor : AppColors.textSecondary,
            ),
            const SizedBox(height: 6),
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: selected ? AppColors.textPrimary : AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MethodChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _MethodChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? AppColors.primarySoft : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 17,
              color: selected ? AppColors.primary : AppColors.textSecondary,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: selected ? AppColors.primaryDark : AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
