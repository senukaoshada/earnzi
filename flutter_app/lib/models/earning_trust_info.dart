/// Backend-sourced trust details for a completed shift's earning:
/// worker confirmation of employer-entered hours, the edit trail,
/// and whether the worker confirmed receiving payment.
///
/// Mirrors the JSON returned by `public.get_earning_trust_info()`.
class TimeEditEntry {
  final DateTime? createdAt;
  final String editedByRole; // 'employer', 'admin', 'worker', 'system'
  final DateTime? oldCheckInAt;
  final DateTime? newCheckInAt;
  final DateTime? oldCheckOutAt;
  final DateTime? newCheckOutAt;

  const TimeEditEntry({
    this.createdAt,
    this.editedByRole = 'employer',
    this.oldCheckInAt,
    this.newCheckInAt,
    this.oldCheckOutAt,
    this.newCheckOutAt,
  });

  static DateTime? _date(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    return DateTime.tryParse(str)?.toLocal();
  }

  factory TimeEditEntry.fromMap(Map<String, dynamic> map) {
    return TimeEditEntry(
      createdAt: _date(map['created_at']),
      editedByRole: (map['edited_by_role'] ?? 'employer').toString(),
      oldCheckInAt: _date(map['old_check_in_at']),
      newCheckInAt: _date(map['new_check_in_at']),
      oldCheckOutAt: _date(map['old_check_out_at']),
      newCheckOutAt: _date(map['new_check_out_at']),
    );
  }

  bool get changedCheckIn => oldCheckInAt != newCheckInAt;
  bool get changedCheckOut => oldCheckOutAt != newCheckOutAt;
}

class EarningTrustInfo {
  /// 'not_required', 'pending_worker', 'confirmed', 'disputed'
  final String timeConfirmationStatus;
  final DateTime? timeConfirmedAt;
  final String? timeDisputeNote;
  final DateTime? paymentConfirmedAt;
  final List<TimeEditEntry> edits;

  const EarningTrustInfo({
    this.timeConfirmationStatus = 'not_required',
    this.timeConfirmedAt,
    this.timeDisputeNote,
    this.paymentConfirmedAt,
    this.edits = const [],
  });

  static const EarningTrustInfo none = EarningTrustInfo();

  bool get needsTimeConfirmation => timeConfirmationStatus == 'pending_worker';
  bool get timesDisputed => timeConfirmationStatus == 'disputed';
  bool get timesConfirmed => timeConfirmationStatus == 'confirmed';
  bool get hasEdits => edits.isNotEmpty;
  bool get paymentConfirmed => paymentConfirmedAt != null;

  factory EarningTrustInfo.fromMap(Map<String, dynamic> map) {
    final rawEdits = map['edits'];
    final edits = <TimeEditEntry>[];
    if (rawEdits is List) {
      for (final item in rawEdits) {
        if (item is Map) {
          edits.add(TimeEditEntry.fromMap(Map<String, dynamic>.from(item)));
        }
      }
    }
    return EarningTrustInfo(
      timeConfirmationStatus:
          (map['time_confirmation_status'] ?? 'not_required').toString(),
      timeConfirmedAt: TimeEditEntry._date(map['time_confirmed_at']),
      timeDisputeNote: map['time_dispute_note']?.toString(),
      paymentConfirmedAt: TimeEditEntry._date(map['payment_confirmed_at']),
      edits: edits,
    );
  }
}
