import 'shift_model.dart';
import '../theme/app_theme.dart';

/// Represents a worker's calculated earning and direct payout state for a completed shift booking.
/// Strictly 1-to-1 with an application (`application_id` UNIQUE in DB).
class EarningModel {
  final String id;
  final String applicationId;
  final String shiftId;
  final String workerId;
  final String employerId;

  final String payRateType; // 'fixed', 'daily', 'hourly'
  final int workedMinutes;
  final double surgeBonusAmount;
  final double calculatedAmount;

  /// 'pending', 'paid', 'issue_reported'
  final String paymentStatus;

  /// 'cash', 'bank_transfer', or null while pending
  final String? paymentMethod;
  final String paymentNote;
  final DateTime? paidAt;
  final DateTime? paymentConfirmedAt;
  final DateTime? cashReceiptDismissedAt;

  final String? issueReason;
  final String? issueNote;
  final DateTime? issueReportedAt;
  final DateTime? issueResolvedAt;
  final String? issueResolutionNote;
  final bool needsReview;
  final String? reviewReason;
  final DateTime createdAt;

  // Optional joined shift / employer display info
  final String? shiftTitle;
  final String? shiftVenue;
  final DateTime? shiftDate;
  final String? shiftCategory;
  final String? employerName;
  final DateTime? checkInAt;
  final DateTime? checkOutAt;

  const EarningModel({
    required this.id,
    required this.applicationId,
    required this.shiftId,
    required this.workerId,
    required this.employerId,
    this.payRateType = 'fixed',
    this.workedMinutes = 0,
    this.surgeBonusAmount = 0,
    required this.calculatedAmount,
    this.paymentStatus = 'pending',
    this.paymentMethod,
    this.paymentNote = '',
    this.paidAt,
    this.paymentConfirmedAt,
    this.cashReceiptDismissedAt,
    this.issueReason,
    this.issueNote,
    this.issueReportedAt,
    this.issueResolvedAt,
    this.issueResolutionNote,
    this.needsReview = false,
    this.reviewReason,
    required this.createdAt,
    this.shiftTitle,
    this.shiftVenue,
    this.shiftDate,
    this.shiftCategory,
    this.employerName,
    this.checkInAt,
    this.checkOutAt,
  });

  bool get isPaid => paymentStatus == 'paid';
  bool get isPending => paymentStatus == 'pending';
  bool get isIssueReported => paymentStatus == 'issue_reported';

  bool get isCash => paymentMethod == 'cash';
  bool get isBankTransfer => paymentMethod == 'bank_transfer';
  bool get hasSurgeBonus => surgeBonusAmount > 0;
  double get baseAmount =>
      (calculatedAmount - surgeBonusAmount).clamp(0, calculatedAmount);

  /// Safeguard: Report Issue is strictly limited to at most once per shift booking.
  bool get hasReportedIssue => issueReportedAt != null;
  bool get wasIssueResolved => issueResolvedAt != null;

  /// True when the worker has confirmed receipt of payment (either via Cash receipt
  /// window or Bank Transfer confirmation, or after an issue resolution).
  bool get isPaymentConfirmed =>
      paymentConfirmedAt != null ||
      (isCash && cashReceiptDismissedAt != null) ||
      (isBankTransfer && wasIssueResolved);

  /// True when employer marked paid (Cash or Bank Transfer) and worker has not yet
  /// confirmed receipt or reported an issue.
  bool get isAwaitingWorkerPaymentConfirm =>
      isPaid && !isPaymentConfirmed && !hasReportedIssue;

  /// True when worker must see the non-dismissible Cash Payment Receipt Window.
  bool get needsCashReceipt =>
      isPaid && isCash && cashReceiptDismissedAt == null && paymentConfirmedAt == null && !hasReportedIssue;

  /// Bank Transfer shifts allow Report Issue for 48 hours after paid_at (and at most once).
  /// Cash shifts NEVER expose a timed Report Issue button in Earnings History.
  bool get canReportBankTransferIssue {
    if (!isPaid || !isBankTransfer || hasReportedIssue || paymentConfirmedAt != null || paidAt == null) {
      return false;
    }
    return DateTime.now().isBefore(paidAt!.add(const Duration(hours: 48)));
  }

  String get bankTransferRemainingLabel {
    if (!canReportBankTransferIssue || paidAt == null) return '';
    final remaining = paidAt!.add(const Duration(hours: 48)).difference(DateTime.now());
    if (remaining.inMinutes <= 0) return '';
    if (remaining.inHours >= 1) {
      return '${remaining.inHours}h left';
    }
    return '${remaining.inMinutes}m left';
  }

  String get paymentMethodLabel {
    if (isCash) return 'Cash';
    if (isBankTransfer) return 'Bank Transfer';
    return 'Unpaid';
  }

  String get statusLabel {
    if (isPaid) return 'Paid';
    if (isIssueReported) return 'Issue Reported';
    return 'Pending';
  }

  /// Plain-language pay rule: flat fee (daily/fixed) vs. hours × rate (hourly).
  /// Daily/fixed pay is never pro-rated by minutes.
  String get payRuleLabel {
    if (payRateType.toLowerCase() == 'hourly' && workedMinutes > 0) {
      final rate = baseAmount * 60 / workedMinutes;
      return 'Hourly pay: $workedDurationLabel \u00d7 ${Formatters.lkr(rate)}/hr '
          '= ${Formatters.lkr(baseAmount)}';
    }
    return 'Flat shift pay: not pro-rated by minutes';
  }

  String get workedDurationLabel {
    final safe = workedMinutes < 0 ? 0 : workedMinutes;
    final h = safe ~/ 60;
    final m = safe % 60;
    if (h == 0) return '${m}m';
    return '${h}h ${m.toString().padLeft(2, '0')}m';
  }

  /// Mirrors PostgreSQL `_calculate_shift_earning() + surge_bonus_amount` exactly.
  static double calculateAmount({
    required ShiftModel shift,
    required int workedMinutes,
    double surgeBonus = 0,
  }) {
    final safeMins = workedMinutes < 1 ? 1 : workedMinutes;
    final safeBonus = surgeBonus > 0 ? surgeBonus : 0.0;
    if (shift.payRateType.toLowerCase() == 'hourly') {
      final raw = (shift.hourlyRate * (safeMins / 60.0)) + safeBonus;
      return double.parse(raw.toStringAsFixed(2));
    }
    return double.parse((shift.payAmount + safeBonus).toStringAsFixed(2));
  }

  EarningModel copyWith({
    String? paymentStatus,
    String? paymentMethod,
    String? paymentNote,
    DateTime? paidAt,
    DateTime? paymentConfirmedAt,
    DateTime? cashReceiptDismissedAt,
    bool clearCashReceiptDismissedAt = false,
    String? issueReason,
    String? issueNote,
    DateTime? issueReportedAt,
    DateTime? issueResolvedAt,
    String? issueResolutionNote,
    bool? needsReview,
    String? reviewReason,
  }) {
    return EarningModel(
      id: id,
      applicationId: applicationId,
      shiftId: shiftId,
      workerId: workerId,
      employerId: employerId,
      payRateType: payRateType,
      workedMinutes: workedMinutes,
      surgeBonusAmount: surgeBonusAmount,
      calculatedAmount: calculatedAmount,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      paymentNote: paymentNote ?? this.paymentNote,
      paidAt: paidAt ?? this.paidAt,
      paymentConfirmedAt: paymentConfirmedAt ?? this.paymentConfirmedAt,
      cashReceiptDismissedAt: clearCashReceiptDismissedAt
          ? null
          : (cashReceiptDismissedAt ?? this.cashReceiptDismissedAt),
      issueReason: issueReason ?? this.issueReason,
      issueNote: issueNote ?? this.issueNote,
      issueReportedAt: issueReportedAt ?? this.issueReportedAt,
      issueResolvedAt: issueResolvedAt ?? this.issueResolvedAt,
      issueResolutionNote: issueResolutionNote ?? this.issueResolutionNote,
      needsReview: needsReview ?? this.needsReview,
      reviewReason: reviewReason ?? this.reviewReason,
      createdAt: createdAt,
      shiftTitle: shiftTitle,
      shiftVenue: shiftVenue,
      shiftDate: shiftDate,
      shiftCategory: shiftCategory,
      employerName: employerName,
      checkInAt: checkInAt,
      checkOutAt: checkOutAt,
    );
  }

  static DateTime? _parseDate(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    return DateTime.tryParse(str)?.toLocal();
  }

  factory EarningModel.fromMap(Map<String, dynamic> map) {
    return EarningModel(
      id: (map['id'] ?? map['earning_id'] ?? '').toString(),
      applicationId: (map['application_id'] ?? '').toString(),
      shiftId: (map['shift_id'] ?? '').toString(),
      workerId: (map['worker_id'] ?? '').toString(),
      employerId: (map['employer_id'] ?? '').toString(),
      payRateType: (map['pay_rate_type'] ?? 'fixed').toString(),
      workedMinutes: (map['worked_minutes'] as num?)?.toInt() ?? 0,
      surgeBonusAmount: ((map['surge_bonus_amount'] ?? map['earning_surge_bonus']) as num?)?.toDouble() ?? 0,
      calculatedAmount: (map['calculated_amount'] as num?)?.toDouble() ?? 0,
      paymentStatus: (map['payment_status'] ?? 'pending').toString(),
      paymentMethod: map['payment_method']?.toString(),
      paymentNote: (map['payment_note'] ?? '').toString(),
      paidAt: _parseDate(map['paid_at']),
      paymentConfirmedAt: _parseDate(map['payment_confirmed_at']),
      cashReceiptDismissedAt: _parseDate(map['cash_receipt_dismissed_at']),
      issueReason: map['issue_reason']?.toString(),
      issueNote: map['issue_note']?.toString(),
      issueReportedAt: _parseDate(map['issue_reported_at']),
      issueResolvedAt: _parseDate(map['issue_resolved_at']),
      issueResolutionNote: map['issue_resolution_note']?.toString(),
      needsReview: map['needs_review'] == true,
      reviewReason: map['review_reason']?.toString(),
      createdAt: _parseDate(map['created_at']) ?? DateTime.now(),
      shiftTitle: map['shift_title']?.toString(),
      shiftVenue: map['shift_venue']?.toString(),
      shiftDate: _parseDate(map['shift_date']),
      shiftCategory: map['shift_category']?.toString(),
      employerName: map['employer_name']?.toString(),
      checkInAt: _parseDate(map['check_in_at']),
      checkOutAt: _parseDate(map['check_out_at']),
    );
  }
}
