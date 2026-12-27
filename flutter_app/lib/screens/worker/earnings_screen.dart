import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/earning_model.dart';
import '../../models/earning_trust_info.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/cash_receipt_dialog.dart';
import '../../widgets/earning_trust_panel.dart';
import '../../widgets/ez_components.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/report_payment_issue_sheet.dart';

/// Worker Earnings Screen matching AFTER mockup #2 & Blueprint Section 4:
/// - Title "Earnings" (never "Earnings Wallet") + NotificationBellButton
/// - Hero gradient card: "Earned this month", "Paid to you by employers",
///   large solid-white figures, and 3 DARK-GLASS stat tiles (#0F172A @ 20% = WCAG AA 6.71+)
///   for All time, Shifts paid, and Awaiting payment
/// - Bank Account card: blue icon tile + "Add account" button (or masked number once saved)
/// - History grouped by month ("December 2026"), amounts in emerald,
///   "Employer: <Name>", note & details hidden until expanded
/// - Empty state: "Your first payout will show here" with "Find shifts"
class EarningsScreen extends StatefulWidget {
  final UserProfile profile;
  final VoidCallback? onProfileChanged;
  final int unreadNotifications;
  final VoidCallback? onOpenNotifications;
  final VoidCallback? onBrowseShifts;

  const EarningsScreen({
    super.key,
    required this.profile,
    this.onProfileChanged,
    this.unreadNotifications = 0,
    this.onOpenNotifications,
    this.onBrowseShifts,
  });

  @override
  State<EarningsScreen> createState() => _EarningsScreenState();
}

class _EarningsScreenState extends State<EarningsScreen> {
  List<EarningModel> _earnings = [];
  Map<String, EarningTrustInfo> _trust = {};
  final Set<String> _expandedIds = {};
  bool _loading = true;
  RealtimeChannel? _earningsChannel;

  @override
  void initState() {
    super.initState();
    _load();
    _earningsChannel = EarnziService.instance.subscribeToEarningsRealtime(
      workerId: widget.profile.id,
      onChanged: _loadSilent,
    );
  }

  @override
  void dispose() {
    EarnziService.instance.unsubscribeChannel(_earningsChannel);
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    await _fetchAndCheckReceipts();
  }

  Future<void> _loadSilent() async {
    await _fetchAndCheckReceipts();
  }

  Future<void> _fetchAndCheckReceipts() async {
    try {
      final list = await EarnziService.instance.fetchMyEarnings();
      final trust = await EarnziService.instance.fetchEarningTrustInfo(
        list.map((e) => e.applicationId).toList(),
      );
      if (!mounted) return;
      setState(() {
        _earnings = list;
        _trust = trust;
        _loading = false;
      });
      await _checkCashReceipts(list);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _checkCashReceipts(List<EarningModel> list) async {
    if (!mounted) return;
    final hasPendingCash = list.any((e) => e.needsCashReceipt);
    if (!hasPendingCash) return;
    final changed = await CashReceiptCoordinator.showPendingCashReceipts(
      context: context,
      earnings: list,
    );
    if (changed && mounted) {
      await _fetchAndCheckReceipts();
      widget.onProfileChanged?.call();
    }
  }

  Future<void> _reportBankTransferIssue(EarningModel earning) async {
    final submitted = await showReportPaymentIssueSheet(
      context: context,
      earning: earning,
    );
    if (submitted == true && mounted) {
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Issue reported to employer. Excluded from confirmed totals until resolved.',
          ),
          backgroundColor: Ez.blue,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadSilent();
      widget.onProfileChanged?.call();
    }
  }

  Future<void> _openBankDetailsSheet() async {
    HapticFeedback.selectionClick();
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _BankDetailsSheet(profile: widget.profile),
    );
    if (saved == true && mounted) {
      widget.onProfileChanged?.call();
    }
  }

  /// Groups earnings by "December 2026", "November 2026", etc., preserving newest-first order.
  Map<String, List<EarningModel>> _groupByMonth(List<EarningModel> items) {
    final map = <String, List<EarningModel>>{};
    for (final e in items) {
      final dt = (e.paidAt ?? e.shiftDate ?? e.createdAt).toLocal();
      final key = Formatters.fullMonthYear(dt);
      map.putIfAbsent(key, () => []).add(e);
    }
    return map;
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();

    final double allTimePaid = _earnings
        .where((e) => e.isPaid)
        .fold<double>(0, (sum, e) => sum + e.calculatedAmount);

    final double thisMonthPaid = _earnings.where((e) {
      if (!e.isPaid) return false;
      final dt = (e.paidAt ?? e.createdAt).toLocal();
      return dt.year == now.year && dt.month == now.month;
    }).fold<double>(0, (sum, e) => sum + e.calculatedAmount);

    final int shiftsPaidCount = _earnings.where((e) => e.isPaid).length;

    final double awaitingPayment = _earnings
        .where((e) => e.isPending)
        .fold<double>(0, (sum, e) => sum + e.calculatedAmount);

    final int issueCount = _earnings.where((e) => e.isIssueReported).length;
    final grouped = _groupByMonth(_earnings);

    return Scaffold(
      backgroundColor: Ez.bg,
      appBar: AppBar(
        title: const Text('Earnings'),
        actions: [
          if (widget.onOpenNotifications != null)
            NotificationBellButton(
              unreadCount: widget.unreadNotifications,
              onTap: widget.onOpenNotifications!,
            ),
        ],
      ),
      body: RefreshIndicator(
        color: Ez.blue,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          children: [
            // Hero Gradient Card with Solid White Figures + 3 Dark-Glass Stat Tiles
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: Ez.hero,
                borderRadius: BorderRadius.circular(Ez.rHero),
                boxShadow: Ez.e2,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Earned this month',
                    style: EzText.body.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Paid to you by employers',
                    style: EzText.meta.copyWith(color: Colors.white),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    Formatters.lkr(thisMonthPaid),
                    softWrap: false,
                    style: EzText.display.copyWith(color: Colors.white),
                  ),
                  const SizedBox(height: 16),

                  // 3 Dark-Glass Stat Tiles (#0F172A at 20%, WCAG AA >= 6.71)
                  Row(
                    children: [
                      Expanded(
                        child: _DarkGlassStatTile(
                          label: 'All time',
                          value: Formatters.lkr(allTimePaid),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _DarkGlassStatTile(
                          label: 'Shifts paid',
                          value: '$shiftsPaidCount',
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _DarkGlassStatTile(
                          label: 'Awaiting payment',
                          value: Formatters.lkr(awaitingPayment),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            if (issueCount > 0) ...[
              const SizedBox(height: Ez.s12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: Ez.dangerTint,
                  borderRadius: BorderRadius.circular(Ez.rTile),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.report_problem_rounded,
                      size: 18,
                      color: Ez.danger,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '$issueCount payout under review (excluded from paid totals).',
                        style: EzText.chip.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Ez.danger,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: Ez.s12),

            // Bank Account Card (Blue icon tile + "Add account" button, or masked account)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Ez.surface,
                borderRadius: BorderRadius.circular(Ez.rCard),
                border: Border.all(color: Ez.border),
                boxShadow: Ez.e1,
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Ez.blueTint,
                      borderRadius: BorderRadius.circular(Ez.rTile),
                    ),
                    child: const Icon(
                      Icons.account_balance_rounded,
                      size: 22,
                      color: Ez.blue,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.profile.hasBankDetails
                              ? widget.profile.bankName!
                              : 'Bank Account',
                          style: EzText.body.copyWith(
                            fontWeight: FontWeight.w700,
                            color: Ez.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.profile.hasBankDetails
                              ? widget.profile.maskedAccountNumber
                              : 'For direct employer bank transfers',
                          style: EzText.meta,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (widget.profile.hasBankDetails)
                    OutlinedButton(
                      onPressed: _openBankDetailsSheet,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(64, 40),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(Ez.rPill),
                        ),
                      ),
                      child: const Text('Edit'),
                    )
                  else
                    FilledButton(
                      onPressed: _openBankDetailsSheet,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(Ez.rPill),
                        ),
                      ),
                      child: const Text('Add account'),
                    ),
                ],
              ),
            ),

            const SizedBox(height: Ez.s24),

            if (_loading)
              const SizedBox(
                height: 280,
                child: EzShiftSkeletonList(count: 2, showStepperDots: false),
              )
            else if (_earnings.isEmpty)
              Container(
                decoration: BoxDecoration(
                  color: Ez.surface,
                  borderRadius: BorderRadius.circular(Ez.rCard),
                  border: Border.all(color: Ez.border),
                ),
                child: EzEmptyState(
                  icon: Icons.payments_outlined,
                  headline: 'Your first payout will show here',
                  subtitle:
                      'Employers pay you directly via Cash or Bank Transfer once your completed shift is confirmed.',
                  actionLabel:
                      widget.onBrowseShifts != null ? 'Find shifts' : null,
                  onAction: widget.onBrowseShifts,
                ),
              )
            else
              for (final entry in grouped.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(entry.key, style: EzText.cardTitle),
                ),
                for (final e in entry.value) ...[
                  _buildEarningRow(e),
                  const SizedBox(height: Ez.s12),
                ],
                const SizedBox(height: Ez.s12),
              ],
          ],
        ),
      ),
    );
  }

  Widget _buildEarningRow(EarningModel e) {
    final trustInfo = _trust[e.applicationId] ?? EarningTrustInfo.none;
    final awaitingCashReceipt = e.needsCashReceipt;
    final awaitingBankReceipt = e.isPaid &&
        !e.isCash &&
        !trustInfo.paymentConfirmed &&
        !e.isPaymentConfirmed;
    final forceExpand = trustInfo.needsTimeConfirmation ||
        awaitingCashReceipt ||
        awaitingBankReceipt ||
        e.isIssueReported ||
        e.needsReview;
    final isExpanded = forceExpand || _expandedIds.contains(e.id);

    final Color chipBg;
    final Color chipFg;
    final IconData chipIcon;
    final String chipLabel;

    if (e.isIssueReported) {
      chipBg = Ez.dangerTint;
      chipFg = Ez.danger;
      chipIcon = Icons.flag_rounded;
      chipLabel = 'Issue Reported';
    } else if (awaitingCashReceipt) {
      chipBg = Ez.warnTint;
      chipFg = Ez.warn;
      chipIcon = Icons.payments_outlined;
      chipLabel = 'Confirm cash receipt';
    } else if (awaitingBankReceipt) {
      chipBg = Ez.warnTint;
      chipFg = Ez.warn;
      chipIcon = Icons.schedule_rounded;
      chipLabel = 'Marked paid · Confirm';
    } else if (e.isPaid) {
      chipBg = Ez.moneyTint;
      chipFg = Ez.money;
      chipIcon = e.isBankTransfer
          ? Icons.account_balance_rounded
          : Icons.payments_outlined;
      chipLabel = 'Paid · ${e.paymentMethodLabel}';
    } else {
      chipBg = Ez.warnTint;
      chipFg = Ez.warn;
      chipIcon = Icons.schedule_rounded;
      chipLabel = 'Awaiting payment';
    }

    final displayDate = e.paidAt ?? e.shiftDate ?? e.createdAt;
    final employerText = e.employerName?.trim().isNotEmpty == true
        ? 'Employer: ${e.employerName!.trim()}'
        : (e.shiftVenue?.trim().isNotEmpty == true
            ? e.shiftVenue!.trim()
            : 'Employer');

    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() {
          if (_expandedIds.contains(e.id)) {
            _expandedIds.remove(e.id);
          } else {
            _expandedIds.add(e.id);
          }
        });
      },
      borderRadius: BorderRadius.circular(Ez.rCard),
      child: Container(
        padding: const EdgeInsets.all(Ez.s16),
        decoration: BoxDecoration(
          color: Ez.surface,
          borderRadius: BorderRadius.circular(Ez.rCard),
          border: Border.all(
            color: e.isIssueReported ? Ez.danger.withValues(alpha: 0.45) : Ez.border,
          ),
        ),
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
                        e.shiftTitle ?? 'Completed Shift',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: EzText.cardTitle,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '$employerText · ${Formatters.shortDate(displayDate)} · ${e.workedDurationLabel}',
                        style: EzText.meta,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  Formatters.lkr(e.calculatedAmount),
                  softWrap: false,
                  style: EzText.moneyInline.copyWith(
                    color: e.isIssueReported ? Ez.danger : Ez.money,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: chipBg,
                    borderRadius: BorderRadius.circular(Ez.rTile),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(chipIcon, size: 13, color: chipFg),
                      const SizedBox(width: 5),
                      Text(
                        chipLabel,
                        style: EzText.chip.copyWith(
                          color: chipFg,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                if (e.wasIssueResolved && e.isPaid) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Ez.moneyTint,
                      borderRadius: BorderRadius.circular(Ez.rTile),
                    ),
                    child: Text(
                      'Resolved',
                      style: EzText.chip.copyWith(color: Ez.money),
                    ),
                  ),
                ],
                const Spacer(),
                Icon(
                  isExpanded
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 20,
                  color: Ez.ink3,
                ),
              ],
            ),

            // Expandable detail section (note, pay rule, edit trail, confirm/dispute)
            if (isExpanded) ...[
              if (e.hasSurgeBonus) ...[
                const SizedBox(height: 10),
                Text(
                  'Breakdown: ${Formatters.lkr(e.baseAmount)} base + ${Formatters.lkr(e.surgeBonusAmount)} Urgent Surge Bonus',
                  style: EzText.chip.copyWith(
                    color: Ez.money,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],

              EarningTrustPanel(
                earning: e,
                info: trustInfo,
                onChanged: _loadSilent,
              ),

              if (awaitingCashReceipt) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () async {
                      CashReceiptCoordinator.allowRetry(e.id);
                      final changed =
                          await CashReceiptCoordinator.showPendingCashReceipts(
                        context: context,
                        earnings: [e],
                      );
                      if (changed && mounted) {
                        await _loadSilent();
                        widget.onProfileChanged?.call();
                      }
                    },
                    icon: const Icon(Icons.receipt_long_rounded, size: 17),
                    label: const Text('Review Cash Receipt'),
                  ),
                ),
              ],

              if (e.paymentNote.trim().isNotEmpty && !e.isIssueReported) ...[
                const SizedBox(height: 8),
                Text(
                  'Reference / Note: ${e.paymentNote.trim()}',
                  style: EzText.meta,
                ),
              ],

              if (e.isIssueReported) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Ez.dangerTint,
                    borderRadius: BorderRadius.circular(Ez.rTile),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.issueReason ?? 'Payment Issue Reported',
                        style: EzText.meta.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Ez.danger,
                        ),
                      ),
                      if (e.issueNote != null &&
                          e.issueNote!.trim().isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          '"${e.issueNote!.trim()}"',
                          style: EzText.meta.copyWith(
                            fontStyle: FontStyle.italic,
                            color: Ez.ink,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],

              if (e.canReportBankTransferIssue) ...[
                const SizedBox(height: 10),
                const Divider(height: 1, color: Ez.border),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text(
                      'Bank transfer window · ${e.bankTransferRemainingLabel}',
                      style: EzText.chip.copyWith(color: Ez.ink3),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () => _reportBankTransferIssue(e),
                      style: TextButton.styleFrom(
                        foregroundColor: Ez.danger,
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      icon: const Icon(Icons.flag_outlined, size: 15),
                      label: const Text('Report Issue'),
                    ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _DarkGlassStatTile extends StatelessWidget {
  final String label;
  final String value;

  const _DarkGlassStatTile({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: Ez.glass,
        borderRadius: BorderRadius.circular(Ez.rTile),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: EzText.chip.copyWith(color: Colors.white),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: EzText.body.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontFeatures: EzText.tabular,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BankDetailsSheet extends StatefulWidget {
  final UserProfile profile;

  const _BankDetailsSheet({required this.profile});

  @override
  State<_BankDetailsSheet> createState() => _BankDetailsSheetState();
}

class _BankDetailsSheetState extends State<_BankDetailsSheet> {
  late final TextEditingController _bankNameCtrl;
  late final TextEditingController _branchCtrl;
  late final TextEditingController _accountNoCtrl;
  late final TextEditingController _holderCtrl;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _bankNameCtrl = TextEditingController(text: widget.profile.bankName ?? '');
    _branchCtrl = TextEditingController(text: widget.profile.bankBranch ?? '');
    _accountNoCtrl =
        TextEditingController(text: widget.profile.bankAccountNumber ?? '');
    _holderCtrl = TextEditingController(
      text: widget.profile.bankAccountHolder?.trim().isNotEmpty == true
          ? widget.profile.bankAccountHolder!
          : widget.profile.fullName,
    );
  }

  @override
  void dispose() {
    _bankNameCtrl.dispose();
    _branchCtrl.dispose();
    _accountNoCtrl.dispose();
    _holderCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final bankName = _bankNameCtrl.text.trim();
    final branch = _branchCtrl.text.trim();
    final accNo = _accountNoCtrl.text.trim();
    final holder = _holderCtrl.text.trim();

    final accDigits = accNo.replaceAll(RegExp(r'[\s-]'), '');
    if (bankName.isEmpty || accNo.isEmpty || holder.isEmpty) {
      HapticFeedback.vibrate();
      setState(() {
        _error =
            'Please fill in Bank Name, Account Number, and Account Holder Name.';
      });
      return;
    }
    if (!RegExp(r'^\d{6,20}$').hasMatch(accDigits)) {
      HapticFeedback.vibrate();
      setState(() {
        _error = 'Enter a valid Bank Account Number (6 to 20 digits).';
      });
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await EarnziService.instance.saveBankDetails(
        bankName: bankName,
        bankBranch: branch,
        bankAccountNumber: accNo,
        bankAccountHolder: holder,
      );
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bank account saved!'),
          backgroundColor: Ez.money,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      HapticFeedback.vibrate();
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _clear() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await EarnziService.instance.clearBankDetails();
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bank account removed.'),
          backgroundColor: Ez.blue,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      HapticFeedback.vibrate();
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
      ),
      decoration: const BoxDecoration(
        color: Ez.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ez.rHero)),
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
                  color: Ez.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text('Bank Account', style: EzText.title),
            const SizedBox(height: 4),
            Text(
              'Masked on your screen and shared only with an employer who owes you for a completed shift.',
              style: EzText.meta,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _bankNameCtrl,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Bank Name',
                hintText: 'e.g. Commercial Bank / BOC / Sampath Bank',
                prefixIcon: Icon(Icons.account_balance_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _branchCtrl,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Branch (Optional)',
                hintText: 'e.g. Nugegoda',
                prefixIcon: Icon(Icons.location_on_outlined),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _accountNoCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Account Number',
                hintText: 'e.g. 8001234567',
                prefixIcon: Icon(Icons.numbers_rounded),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _holderCtrl,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Account Holder Name',
                hintText: 'Full name as on bank account',
                prefixIcon: Icon(Icons.person_outline_rounded),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: EzText.meta.copyWith(
                  color: Ez.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              height: 48,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Save Bank Account'),
              ),
            ),
            if (widget.profile.hasBankDetails) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: _saving ? null : _clear,
                style: TextButton.styleFrom(foregroundColor: Ez.danger),
                child: const Text('Remove Bank Account'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
