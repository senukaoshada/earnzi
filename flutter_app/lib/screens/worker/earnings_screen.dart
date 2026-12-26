import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/earning_model.dart';
import '../../models/earning_trust_info.dart';
import '../../widgets/earning_trust_panel.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/cash_receipt_dialog.dart';
import '../../widgets/ez_components.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/report_payment_issue_sheet.dart';

/// Worker Earnings Screen (Direct Payout Tracker):
/// - Hero gradient card showing Paid This Month in mintOnBlue / white
/// - Tinted tiles for Due and Paid totals
/// - Chronological payout list with status and date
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Issue reported to employer. Excluded from confirmed totals until resolved.',
          ),
          backgroundColor: AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadSilent();
      widget.onProfileChanged?.call();
    }
  }

  Future<void> _openBankDetailsSheet() async {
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

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();

    // Confirmed Paid totals strictly exclude Pending and Issue Reported
    final double totalEarned = _earnings
        .where((e) => e.isPaid)
        .fold<double>(0, (sum, e) => sum + e.calculatedAmount);

    final double thisMonthEarned = _earnings.where((e) {
      if (!e.isPaid) return false;
      final dt = (e.paidAt ?? e.createdAt).toLocal();
      return dt.year == now.year && dt.month == now.month;
    }).fold<double>(0, (sum, e) => sum + e.calculatedAmount);

    final double pendingTotal = _earnings
        .where((e) => e.isPending)
        .fold<double>(0, (sum, e) => sum + e.calculatedAmount);

    final int pendingCount = _earnings.where((e) => e.isPending).length;
    final int issueCount = _earnings.where((e) => e.isIssueReported).length;

    return Scaffold(
      backgroundColor: Ez.canvas,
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
        color: Ez.primary,
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(Ez.s16),
          children: [
            // Hero Gradient Card: Paid This Month (one gradient surface per viewport)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: Ez.hero,
                borderRadius: BorderRadius.circular(Ez.rSheet),
                boxShadow: Ez.e3,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Paid this month',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.88),
                        ),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Ez.glassTile(alpha: 0.14),
                          borderRadius: BorderRadius.circular(Ez.rChip),
                        ),
                        child: Text(
                          Formatters.monthYear(now),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    Formatters.lkr(thisMonthEarned),
                    softWrap: false,
                    style: EzText.moneyHero.copyWith(color: Ez.mintOnBlue),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'All-time paid: ${Formatters.lkr(totalEarned)}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withValues(alpha: 0.85),
                      fontFeatures: EzText.tabular,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Ez.s12),

            // Tinted Stat Tiles for Due & Paid
            Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: pendingTotal > 0 ? Ez.warningSoft : Ez.tint,
                      borderRadius: BorderRadius.circular(Ez.rCard),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pendingCount > 0 ? 'Due ($pendingCount)' : 'Due',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: pendingTotal > 0
                                ? Ez.warningFg
                                : Ez.primaryDeep,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          Formatters.lkr(pendingTotal),
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            fontFeatures: EzText.tabular,
                            color: pendingTotal > 0
                                ? Ez.warningFg
                                : Ez.primaryDeep,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: Ez.s12),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Ez.moneySoft,
                      borderRadius: BorderRadius.circular(Ez.rCard),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Paid total',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Ez.money,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          Formatters.lkr(totalEarned),
                          softWrap: false,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            fontFeatures: EzText.tabular,
                            color: Ez.money,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (issueCount > 0) ...[
              const SizedBox(height: Ez.s12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Ez.dangerSoft,
                  borderRadius: BorderRadius.circular(Ez.rControl),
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
                        '$issueCount shift payout under review (excluded from paid totals).',
                        style: const TextStyle(
                          fontSize: 12.5,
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

            // Optional Bank Details Entry (Clean & unobtrusive for cash-only workers)
            InkWell(
              onTap: _openBankDetailsSheet,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: widget.profile.hasBankDetails
                        ? AppColors.primaryBorder
                        : AppColors.border,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: widget.profile.hasBankDetails
                            ? AppColors.primarySoft
                            : AppColors.background,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.account_balance_rounded,
                        size: 19,
                        color: widget.profile.hasBankDetails
                            ? AppColors.primary
                            : AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.profile.hasBankDetails
                                ? '${widget.profile.bankName}${widget.profile.bankBranch?.trim().isNotEmpty == true ? ' • ${widget.profile.bankBranch}' : ''}'
                                : 'Bank Details (Optional)',
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.profile.hasBankDetails
                                ? '${widget.profile.maskedAccountNumber}${widget.profile.bankAccountHolder?.trim().isNotEmpty == true ? ' • ${widget.profile.bankAccountHolder}' : ''}'
                                : 'Add only if you want employers to pay via Bank Transfer',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      widget.profile.hasBankDetails ? 'Edit' : 'Add',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                    const SizedBox(width: 2),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: AppColors.primary,
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 20),
            const Text(
              'Earnings History',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 10),

            if (_loading)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(
                  child: CircularProgressIndicator(color: AppColors.primary),
                ),
              )
            else if (_earnings.isEmpty)
              Container(
                decoration: BoxDecoration(
                  color: Ez.surface,
                  borderRadius: BorderRadius.circular(Ez.rCard),
                  border: Border.all(color: Ez.divider),
                  boxShadow: Ez.e1,
                ),
                child: EzEmptyState(
                  icon: Icons.payments_outlined,
                  headline: 'Your first payout starts with one shift.',
                  subtitle:
                      'Employers pay you directly via Cash or Bank Transfer once your completed hours are approved.',
                  actionLabel:
                      widget.onBrowseShifts != null ? 'Browse Paid Shifts' : null,
                  onAction: widget.onBrowseShifts,
                ),
              )
            else
              Column(
                children: _earnings.map(_buildEarningCard).toList(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildEarningCard(EarningModel e) {
    final Color statusBg;
    final Color statusFg;
    final trustInfo = _trust[e.applicationId] ?? EarningTrustInfo.none;
    final awaitingReceipt = e.isPaid &&
        !e.isCash &&
        !trustInfo.paymentConfirmed &&
        e.cashReceiptDismissedAt == null;
    if (awaitingReceipt) {
      statusBg = AppColors.amberSoft;
      statusFg = AppColors.urgentText;
    } else if (e.isPaid) {
      statusBg = AppColors.emeraldSoft;
      statusFg = const Color(0xFF047857);
    } else if (e.isIssueReported) {
      statusBg = AppColors.dangerSoft;
      statusFg = AppColors.danger;
    } else {
      statusBg = AppColors.amberSoft;
      statusFg = AppColors.urgentText;
    }

    final displayDate = e.paidAt ?? e.shiftDate ?? e.createdAt;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: e.isIssueReported
              ? const Color(0xFFFCA5A5)
              : (e.isPending ? const Color(0xFFFDE68A) : AppColors.border),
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
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${e.employerName ?? e.shiftVenue ?? 'EarnZI Shift'} • ${Formatters.shortDate(displayDate)} • ${e.workedDurationLabel}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                Formatters.lkr(e.calculatedAmount),
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 15.5,
                  color: e.isIssueReported
                      ? AppColors.danger
                      : AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Status + Method + Resolution pills
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  awaitingReceipt ? 'Marked paid' : e.statusLabel,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: statusFg,
                  ),
                ),
              ),
              if (e.paymentMethod != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        e.isBankTransfer
                            ? Icons.account_balance_rounded
                            : Icons.payments_outlined,
                        size: 12.5,
                        color: AppColors.primaryDark,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        e.paymentMethodLabel,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryDark,
                        ),
                      ),
                    ],
                  ),
                ),
              if (e.hasSurgeBonus)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: AppColors.emeraldSoft,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Text(
                    '⚡ +${Formatters.lkr(e.surgeBonusAmount)} Surge Bonus',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF047857),
                    ),
                  ),
                ),
              if (e.wasIssueResolved && e.isPaid)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: AppColors.emeraldSoft,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: const Text(
                    'Issue Resolved',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF047857),
                    ),
                  ),
                ),
            ],
          ),

          // Surge Bonus breakdown when standby replacement
          if (e.hasSurgeBonus) ...[
            const SizedBox(height: 8),
            Text(
              'Breakdown: ${Formatters.lkr(e.baseAmount)} base + ${Formatters.lkr(e.surgeBonusAmount)} Urgent Surge Bonus (Direct Payout)',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF047857),
              ),
            ),
          ],

          // Pay rule, edit trail, hours confirmation and receipt state (backend-sourced)
          EarningTrustPanel(
            earning: e,
            info: _trust[e.applicationId] ?? EarningTrustInfo.none,
            onChanged: _loadSilent,
          ),

          // Payment note / reference
          if (e.paymentNote.trim().isNotEmpty && !e.isIssueReported) ...[
            const SizedBox(height: 8),
            Text(
              'Note: ${e.paymentNote.trim()}',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ],

          // Active Issue Reported info box
          if (e.isIssueReported) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.dangerSoft.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.issueReason ?? 'Payment Issue Reported',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppColors.danger,
                    ),
                  ),
                  if (e.issueNote != null && e.issueNote!.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      '"${e.issueNote!.trim()}"',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textPrimary,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ],
                  const SizedBox(height: 3),
                  const Text(
                    'Employer has been notified to review and resolve this payout.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],

          // Bank Transfer 48-hour Report Issue action (NEVER shown for Cash shifts,
          // and hidden permanently once reported or after 48 hours)
          if (e.canReportBankTransferIssue) ...[
            const SizedBox(height: 8),
            const Divider(height: 1, color: AppColors.border),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  'Bank transfer window • ${e.bankTransferRemainingLabel}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => _reportBankTransferIssue(e),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.danger,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.flag_outlined, size: 15),
                  label: const Text(
                    'Report Issue',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ],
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

    if (bankName.isEmpty || accNo.isEmpty || holder.isEmpty) {
      setState(() {
        _error = 'Please fill in Bank Name, Account Number, and Account Holder Name.';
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
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bank details saved!'),
          backgroundColor: AppColors.emerald,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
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
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bank details removed.'),
          backgroundColor: AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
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
            const Text(
              'Bank Details (Optional)',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Only shared with employers of shifts you are booked on so they can transfer your pay directly.',
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
              ),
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
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              height: 48,
              child: ElevatedButton(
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
                    : const Text('Save Bank Details'),
              ),
            ),
            if (widget.profile.hasBankDetails) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: _saving ? null : _clear,
                style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                child: const Text('Remove Bank Details'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
