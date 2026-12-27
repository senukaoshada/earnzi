import 'earning_model.dart';
import 'shift_model.dart';
import 'user_profile.dart';

class ApplicationModel {
  final String id;
  final String shiftId;
  final String workerId;

  /// pending, accepted, rejected, completed, no_show, absent, withdrawn, cancelled
  final String status;

  /// not_started, check_in_pending, checked_in, check_out_pending, completed, absent
  final String attendanceStatus;
  final bool autoBooked;
  final String bookingSource; // public, instant_book, favorite_invite, standby_instant, standby_pending, standby_approved
  final String confirmationStatus; // not_required, pending_confirm, confirmed, on_my_way, unconfirmed_risk, released_unconfirmed
  final DateTime? confirmationPromptedAt;
  final DateTime? confirmedAt;
  final DateTime? onMyWayAt;
  final DateTime? unconfirmedAlertedAt;
  final bool isStandbyReplacement;
  final double surgeBonusAmount;
  final String? arrivalStatus; // 'on_time', 'late', 'manual_exempt'
  final String? cancelledBy; // 'worker', 'employer'
  final DateTime? cancelledAt;
  final bool isLateCancel;
  final double? workerDistanceKm;
  final DateTime? checkInAt;
  final DateTime? checkOutAt;
  final String? checkInSource; // 'worker' or 'employer_manual'
  final String? checkOutSource; // 'worker' or 'employer_manual'
  final DateTime? checkInConfirmedAt;
  final DateTime? checkOutConfirmedAt;
  final int? workedMinutes;
  final DateTime? absentMarkedAt;
  final String? absenceDisputeNote;
  final DateTime? absenceDisputedAt;

  final String note;
  final DateTime appliedAt;
  final ShiftModel? shift;
  final UserProfile? worker;
  final EarningModel? earning;

  const ApplicationModel({
    required this.id,
    required this.shiftId,
    required this.workerId,
    required this.status,
    this.attendanceStatus = 'not_started',
    this.autoBooked = false,
    this.bookingSource = 'public',
    this.confirmationStatus = 'not_required',
    this.confirmationPromptedAt,
    this.confirmedAt,
    this.onMyWayAt,
    this.unconfirmedAlertedAt,
    this.isStandbyReplacement = false,
    this.surgeBonusAmount = 0,
    this.arrivalStatus,
    this.cancelledBy,
    this.cancelledAt,
    this.isLateCancel = false,
    this.workerDistanceKm,
    this.checkInAt,
    this.checkOutAt,
    this.checkInSource,
    this.checkOutSource,
    this.checkInConfirmedAt,
    this.checkOutConfirmedAt,
    this.workedMinutes,
    this.absentMarkedAt,
    this.absenceDisputeNote,
    this.absenceDisputedAt,
    this.note = '',
    required this.appliedAt,
    this.shift,
    this.worker,
    this.earning,
  });

  bool get isBooked => status == 'accepted';
  bool get isPending => status == 'pending';
  bool get isCompleted => status == 'completed' || attendanceStatus == 'completed';
  bool get isAbsent =>
      status == 'absent' || status == 'no_show' || attendanceStatus == 'absent';
  bool get hasAbsenceDispute => absenceDisputedAt != null;
  bool get isCancelled => status == 'cancelled';
  bool get isWithdrawn => status == 'withdrawn';
  bool get isLateArrival => arrivalStatus == 'late';

  bool get isNotStarted => isBooked && attendanceStatus == 'not_started';
  bool get isCheckInPending =>
      isBooked && attendanceStatus == 'check_in_pending';
  bool get isCheckedIn => isBooked && attendanceStatus == 'checked_in';
  bool get isCheckOutPending =>
      isBooked && attendanceStatus == 'check_out_pending';

  bool get isManualCheckIn => checkInSource == 'employer_manual';
  bool get isManualCheckOut => checkOutSource == 'employer_manual';
  bool get hasAnyManualEntry => isManualCheckIn || isManualCheckOut;

  // Phase 2: Confirmation Lifecycle & Standby Helpers
  bool get isPendingConfirm => confirmationStatus == 'pending_confirm';
  bool get isAttendanceConfirmed => confirmationStatus == 'confirmed';
  bool get isEnRoute => confirmationStatus == 'on_my_way';
  bool get isUnconfirmedRisk => confirmationStatus == 'unconfirmed_risk';
  bool get isReleasedUnconfirmed =>
      confirmationStatus == 'released_unconfirmed';

  /// True when the worker should see the T-3h "Confirm Attendance" banner/card.
  bool get needsAttendanceConfirmation {
    if (!isNotStarted) return false;
    if (isPendingConfirm || isUnconfirmedRisk) return true;
    if (confirmationStatus == 'not_required' &&
        shift?.isWithin3HoursOfStart == true) {
      return true;
    }
    return false;
  }

  /// True when worker confirmed attendance and is within 1 hour of start (zero GPS).
  bool get canMarkHeadingToWorkplace {
    if (!isNotStarted) return false;
    if (!isAttendanceConfirmed) return false;
    return shift?.isWithin1HourOfStart == true;
  }

  /// True for Silver/Bronze/New workers who responded to an urgent Standby shift (awaiting 1-tap employer approval).
  bool get isStandbyPendingResponse =>
      isPending && bookingSource == 'standby_pending';

  bool get isFavoriteInviteBooking => bookingSource == 'favorite_invite';

  bool get hasSurgeBonus => isStandbyReplacement && surgeBonusAmount > 0;

  int? get computedWorkedMinutes {
    if (workedMinutes != null && workedMinutes! >= 0) return workedMinutes;
    if (checkInAt != null && checkOutAt != null && checkOutAt!.isAfter(checkInAt!)) {
      final mins = checkOutAt!.difference(checkInAt!).inMinutes;
      return mins < 1 ? 1 : mins;
    }
    return null;
  }

  String get workedDurationLabel {
    final mins = computedWorkedMinutes;
    if (mins == null) return '—';
    final h = mins ~/ 60;
    final m = mins % 60;
    if (h == 0) return '${m}m';
    final mm = m.toString().padLeft(2, '0');
    return '${h}h ${mm}m';
  }

  String get displayStatusLabel {
    if (isAbsent) return 'Absent';
    if (isCompleted) return 'Completed';
    if (isCheckInPending) return 'Waiting for Confirmation';
    if (isCheckedIn) return 'Checked In • Working';
    if (isCheckOutPending) return 'Check-out Waiting Confirmation';
    if (isBooked) {
      if (isEnRoute) return 'En Route';
      if (isAttendanceConfirmed) return 'Confirmed';
      if (isUnconfirmedRisk) return 'Unconfirmed • Action Needed';
      if (isPendingConfirm) return 'Confirm Attendance';
      return 'Booked • Upcoming';
    }
    if (status == 'rejected') return 'Declined';
    if (status == 'withdrawn') return 'Withdrawn';
    if (status == 'cancelled') {
      if (isReleasedUnconfirmed) return 'Released (Unconfirmed)';
      if (cancelledBy == 'employer') return 'Cancelled by Employer';
      return isLateCancel ? 'Cancelled (Late)' : 'Cancelled';
    }
    if (isStandbyPendingResponse) return 'Standby Response • Pending Approval';
    return 'Applied • Pending';
  }

  ApplicationModel copyWith({
    String? status,
    String? attendanceStatus,
    bool? autoBooked,
    String? bookingSource,
    String? confirmationStatus,
    DateTime? confirmationPromptedAt,
    DateTime? confirmedAt,
    DateTime? onMyWayAt,
    DateTime? unconfirmedAlertedAt,
    bool? isStandbyReplacement,
    double? surgeBonusAmount,
    String? arrivalStatus,
    String? cancelledBy,
    DateTime? cancelledAt,
    bool? isLateCancel,
    double? workerDistanceKm,
    DateTime? checkInAt,
    bool clearCheckInAt = false,
    DateTime? checkOutAt,
    bool clearCheckOutAt = false,
    String? checkInSource,
    bool clearCheckInSource = false,
    String? checkOutSource,
    bool clearCheckOutSource = false,
    DateTime? checkInConfirmedAt,
    DateTime? checkOutConfirmedAt,
    int? workedMinutes,
    bool clearWorkedMinutes = false,
    DateTime? absentMarkedAt,
    String? absenceDisputeNote,
    DateTime? absenceDisputedAt,
    ShiftModel? shift,
    UserProfile? worker,
    EarningModel? earning,
  }) {
    return ApplicationModel(
      id: id,
      shiftId: shiftId,
      workerId: workerId,
      status: status ?? this.status,
      attendanceStatus: attendanceStatus ?? this.attendanceStatus,
      autoBooked: autoBooked ?? this.autoBooked,
      bookingSource: bookingSource ?? this.bookingSource,
      confirmationStatus: confirmationStatus ?? this.confirmationStatus,
      confirmationPromptedAt:
          confirmationPromptedAt ?? this.confirmationPromptedAt,
      confirmedAt: confirmedAt ?? this.confirmedAt,
      onMyWayAt: onMyWayAt ?? this.onMyWayAt,
      unconfirmedAlertedAt:
          unconfirmedAlertedAt ?? this.unconfirmedAlertedAt,
      isStandbyReplacement:
          isStandbyReplacement ?? this.isStandbyReplacement,
      surgeBonusAmount: surgeBonusAmount ?? this.surgeBonusAmount,
      arrivalStatus: arrivalStatus ?? this.arrivalStatus,
      cancelledBy: cancelledBy ?? this.cancelledBy,
      cancelledAt: cancelledAt ?? this.cancelledAt,
      isLateCancel: isLateCancel ?? this.isLateCancel,
      workerDistanceKm: workerDistanceKm ?? this.workerDistanceKm,
      checkInAt: clearCheckInAt ? null : (checkInAt ?? this.checkInAt),
      checkOutAt: clearCheckOutAt ? null : (checkOutAt ?? this.checkOutAt),
      checkInSource:
          clearCheckInSource ? null : (checkInSource ?? this.checkInSource),
      checkOutSource:
          clearCheckOutSource ? null : (checkOutSource ?? this.checkOutSource),
      checkInConfirmedAt: checkInConfirmedAt ?? this.checkInConfirmedAt,
      checkOutConfirmedAt: checkOutConfirmedAt ?? this.checkOutConfirmedAt,
      workedMinutes:
          clearWorkedMinutes ? null : (workedMinutes ?? this.workedMinutes),
      absentMarkedAt: absentMarkedAt ?? this.absentMarkedAt,
      absenceDisputeNote: absenceDisputeNote ?? this.absenceDisputeNote,
      absenceDisputedAt: absenceDisputedAt ?? this.absenceDisputedAt,
      note: note,
      appliedAt: appliedAt,
      shift: shift ?? this.shift,
      worker: worker ?? this.worker,
      earning: earning ?? this.earning,
    );
  }

  static DateTime? _parseNullableDate(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    return DateTime.tryParse(str)?.toLocal();
  }

  factory ApplicationModel.fromMap(Map<String, dynamic> map) {
    final status = (map['status'] ?? 'pending').toString();
    final rawAttendance = map['attendance_status']?.toString();
    String attendanceStatus = (rawAttendance != null && rawAttendance.isNotEmpty)
        ? rawAttendance
        : (status == 'completed'
            ? 'completed'
            : (status == 'absent' || status == 'no_show'
                ? 'absent'
                : 'not_started'));

    return ApplicationModel(
      id: (map['id'] ?? map['application_id'] ?? '').toString(),
      shiftId: (map['shift_id'] ?? '').toString(),
      workerId: (map['worker_id'] ?? '').toString(),
      status: status,
      attendanceStatus: attendanceStatus,
      autoBooked: map['auto_booked'] == true,
      bookingSource: (map['booking_source'] ?? 'public').toString(),
      confirmationStatus:
          (map['confirmation_status'] ?? 'not_required').toString(),
      confirmationPromptedAt:
          _parseNullableDate(map['confirmation_prompted_at']),
      confirmedAt: _parseNullableDate(map['confirmed_at']),
      onMyWayAt: _parseNullableDate(map['on_my_way_at']),
      unconfirmedAlertedAt: _parseNullableDate(map['unconfirmed_alerted_at']),
      isStandbyReplacement: map['is_standby_replacement'] == true,
      surgeBonusAmount: (map['surge_bonus_amount'] as num?)?.toDouble() ?? 0,
      arrivalStatus: map['arrival_status']?.toString(),
      cancelledBy: map['cancelled_by']?.toString(),
      cancelledAt: _parseNullableDate(map['cancelled_at']),
      isLateCancel: map['is_late_cancel'] == true,
      workerDistanceKm: (map['worker_distance_km'] as num?)?.toDouble(),
      checkInAt: _parseNullableDate(map['check_in_at']),
      checkOutAt: _parseNullableDate(map['check_out_at']),
      checkInSource: map['check_in_source']?.toString(),
      checkOutSource: map['check_out_source']?.toString(),
      checkInConfirmedAt: _parseNullableDate(map['check_in_confirmed_at']),
      checkOutConfirmedAt: _parseNullableDate(map['check_out_confirmed_at']),
      workedMinutes: (map['worked_minutes'] as num?)?.toInt(),
      absentMarkedAt: _parseNullableDate(map['absent_marked_at']),
      absenceDisputeNote: map['absence_dispute_note']?.toString(),
      absenceDisputedAt: _parseNullableDate(map['absence_disputed_at']),
      note: (map['note'] ?? '').toString(),
      appliedAt: DateTime.tryParse((map['applied_at'] ?? '').toString())
              ?.toLocal() ??
          DateTime.now(),
      shift: map['shift'] is Map<String, dynamic>
          ? ShiftModel.fromMap(map['shift'] as Map<String, dynamic>)
          : null,
      worker: map['worker'] is Map<String, dynamic>
          ? UserProfile.fromMap(map['worker'] as Map<String, dynamic>)
          : null,
      earning: map['earning'] is Map<String, dynamic>
          ? EarningModel.fromMap(map['earning'] as Map<String, dynamic>)
          : null,
    );
  }
}
