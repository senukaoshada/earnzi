import 'package:flutter_test/flutter_test.dart';
import 'package:earnzi/logic/shift_action_resolver.dart';
import 'package:earnzi/models/application_model.dart';
import 'package:earnzi/models/earning_model.dart';
import 'package:earnzi/models/shift_model.dart';

void main() {
  // Reference shift: 2026-12-26 from 5:00 PM to 10:00 PM (5 hours)
  ShiftModel makeShift({String workMode = 'physical'}) {
    return ShiftModel(
      id: 'shift-1',
      employerId: 'emp-1',
      title: 'Event Crew - BMICH',
      category: 'Events',
      workMode: workMode,
      venueName: 'BMICH',
      city: 'Colombo 07',
      shiftDate: DateTime(2026, 12, 26),
      startTime: '05:00 PM',
      endTime: '10:00 PM',
      durationHours: 5.0,
      payAmount: 2500,
      hourlyRate: 500,
    );
  }

  ApplicationModel makeApp({
    String status = 'accepted',
    String attendanceStatus = 'not_started',
    String confirmationStatus = 'not_required',
    String bookingSource = 'public',
    String workMode = 'physical',
    EarningModel? earning,
  }) {
    return ApplicationModel(
      id: 'app-1',
      shiftId: 'shift-1',
      workerId: 'worker-1',
      status: status,
      attendanceStatus: attendanceStatus,
      confirmationStatus: confirmationStatus,
      bookingSource: bookingSource,
      appliedAt: DateTime(2026, 12, 26, 10, 0),
      shift: makeShift(workMode: workMode),
      earning: earning,
    );
  }

  EarningModel makeEarning({
    String status = 'pending',
    String? paymentMethod,
    DateTime? workerConfirmedAt,
  }) {
    return EarningModel(
      id: 'earn-1',
      applicationId: 'app-1',
      shiftId: 'shift-1',
      workerId: 'worker-1',
      employerId: 'emp-1',
      calculatedAmount: 2500,
      paymentStatus: status,
      paymentMethod: paymentMethod,
      cashReceiptDismissedAt: workerConfirmedAt,
      createdAt: DateTime(2026, 12, 26, 22, 5),
    );
  }

  group('Worker Action Matrix (every row)', () {
    test('Row 1: Applied (before step 1)', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'pending'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(s.stepIndex, 0);
      expect(s.primaryAction, isNull);
      expect(s.subtleActions, contains(ShiftSubtleActionType.withdraw));
      expect(s.hint, 'Waiting for employer confirmation');
    });

    test('Row 2: Booked (1), before 2:00 PM', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'not_required'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 13, 0),
      );
      expect(s.stepIndex, 1);
      expect(s.primaryAction, isNull);
      expect(s.subtleActions, containsAll([ShiftSubtleActionType.maps, ShiftSubtleActionType.cancel]));
      expect(s.hint, contains('2:00'));
    });

    test('Row 3: Booked (1), from 2:00 PM -> Confirm Attendance', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'pending_confirm'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 14, 15),
      );
      expect(s.stepIndex, 1);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.confirmAttendance);
      expect(s.primaryAction?.label, 'Confirm Attendance');
      expect(s.hint, contains('3:00'));
    });

    test('Row 4: Confirmed (2), before 4:00 PM', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'confirmed'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 15, 0),
      );
      expect(s.stepIndex, 2);
      expect(s.primaryAction, isNull);
      expect(s.hint, contains('4:00'));
    });

    test('Row 5: Confirmed (2), from 4:00 PM -> Heading to Workplace', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'confirmed'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 16, 10),
      );
      expect(s.stepIndex, 2);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.headingToWorkplace);
      expect(s.primaryAction?.label, 'Heading to Workplace');
      expect(s.subtleActions, contains(ShiftSubtleActionType.runningLate));
    });

    test('Row 6: Confirmed (2), on the way before 4:45 -> Check In disabled', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'on_my_way'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 16, 30),
      );
      expect(s.stepIndex, 2);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.checkIn);
      expect(s.primaryAction?.enabled, isFalse);
    });

    test('Row 7: Check-in window (from 4:45 PM) -> Check In enabled', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'on_my_way'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 16, 50),
      );
      expect(s.stepIndex, 2);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.checkIn);
      expect(s.primaryAction?.enabled, isTrue);
    });

    test('Row 8: Checked In (3), working -> no primary, early checkout in subtle', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', attendanceStatus: 'checked_in'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 18, 0),
      );
      expect(s.stepIndex, 3);
      expect(s.primaryAction, isNull);
      expect(s.subtleActions, contains(ShiftSubtleActionType.checkOutEarly));
      expect(s.hint, contains('10:00'));
    });

    test('Row 9: Checked In (3), shift end -> Check Out with confirmation', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', attendanceStatus: 'checked_in'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 22, 0),
      );
      expect(s.stepIndex, 3);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.checkOut);
      expect(s.primaryAction?.requiresConfirmation, isTrue);
    });

    test('Row 10: Checked out, not approved (3)', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', attendanceStatus: 'check_out_pending'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 22, 5),
      );
      expect(s.stepIndex, 3);
      expect(s.primaryAction, isNull);
      expect(s.hint, contains('approve your hours'));
    });

    test('Row 11: Completed (4), unpaid', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(status: 'pending'),
        ),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 22, 15),
      );
      expect(s.stepIndex, 4);
      expect(s.primaryAction, isNull);
      expect(s.hint, contains('2,500'));
    });

    test('Row 12: Completed (4), employer marked cash paid -> Confirm Payment', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(
            status: 'paid',
            paymentMethod: 'cash',
            workerConfirmedAt: null,
          ),
        ),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 22, 20),
      );
      expect(s.stepIndex, 4);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.confirmPayment);
      expect(s.subtleActions, contains(ShiftSubtleActionType.notReceived));
    });

    test('Row 13: Paid (5)', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(
            status: 'paid',
            paymentMethod: 'cash',
            workerConfirmedAt: DateTime(2026, 12, 26, 22, 25),
          ),
        ),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 22, 30),
      );
      expect(s.stepIndex, 5);
      expect(s.isPaid, isTrue);
      expect(s.primaryAction, isNull);
      expect(s.subtleActions, containsAll([ShiftSubtleActionType.receipt, ShiftSubtleActionType.rate]));
    });

    test('Remote variant uses Start Work and Submit Work without Maps', () {
      final start = resolveShiftAction(
        app: makeApp(
          status: 'accepted',
          confirmationStatus: 'confirmed',
          workMode: 'online',
        ),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 16, 50),
      );
      expect(start.primaryAction?.type, ShiftPrimaryActionType.startWork);
      expect(start.primaryAction?.label, 'Start Work');
      expect(start.subtleActions, isNot(contains(ShiftSubtleActionType.maps)));

      final end = resolveShiftAction(
        app: makeApp(
          status: 'accepted',
          attendanceStatus: 'checked_in',
          workMode: 'online',
        ),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 22, 0),
      );
      expect(end.primaryAction?.type, ShiftPrimaryActionType.submitWork);
      expect(end.primaryAction?.label, 'Submit Work');
    });

    test('Exceptions freeze stepper in rose state', () {
      final cancelled = resolveShiftAction(
        app: makeApp(status: 'cancelled'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(cancelled.isException, isTrue);
      expect(cancelled.exceptionLabel, 'Cancelled');

      final noShow = resolveShiftAction(
        app: makeApp(status: 'absent', attendanceStatus: 'absent'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(noShow.isException, isTrue);
      expect(noShow.exceptionLabel, 'No-show');

      final disputed = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(status: 'issue_reported'),
        ),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(disputed.isException, isTrue);
      expect(disputed.exceptionLabel, 'Disputed');
    });
  });

  group('Employer Action Matrix (priority order 1-6)', () {
    test('Priority 1: Standby responded -> Accept Standby', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'pending', bookingSource: 'standby_pending'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(s.employerPriority, 1);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.acceptStandby);
    });

    test('Priority 2: Unconfirmed no-show risk -> Request Standby', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'unconfirmed_risk'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(s.employerPriority, 2);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.requestStandby);
      expect(s.subtleActions, contains(ShiftSubtleActionType.callWorker));
    });

    test('Priority 3: Worker at site -> Approve Check In', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', attendanceStatus: 'check_in_pending'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(s.employerPriority, 3);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.approveCheckIn);
    });

    test('Priority 3: Worker checked out -> Approve Hours', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', attendanceStatus: 'check_out_pending'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(s.employerPriority, 3);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.approveHours);
      expect(s.subtleActions, contains(ShiftSubtleActionType.editHours));
    });

    test('Priority 4: Booked -> None', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', attendanceStatus: 'not_started'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(s.employerPriority, 4);
      expect(s.primaryAction, isNull);
    });

    test('Priority 5: Pending applicant -> Accept', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'pending'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(s.employerPriority, 5);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.acceptApplicant);
    });

    test('Priority 3: Completed unpaid stays in group 3 -> Mark Paid · Rs. X', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(status: 'pending'),
        ),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(s.employerPriority, 3);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.markAsPaid);
      expect(s.primaryAction?.label, contains('Mark Paid'));
    });

    test('Employer marked paid awaiting worker confirmation shows Marked paid hint', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(
            status: 'paid',
            paymentMethod: 'cash',
            workerConfirmedAt: null,
          ),
        ),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 22, 30),
      );
      expect(s.stepIndex, 4);
      expect(s.isPaid, isFalse);
      expect(s.primaryAction, isNull);
      expect(s.hint, contains('Marked paid'));
    });

    test('Priority 6: Paid -> None, Receipt & Book again', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(
            status: 'paid',
            paymentMethod: 'cash',
            workerConfirmedAt: DateTime(2026, 12, 26, 23, 0),
          ),
        ),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(s.employerPriority, 6);
      expect(s.isPaid, isTrue);
      expect(s.primaryAction, isNull);
      expect(s.subtleActions, containsAll([ShiftSubtleActionType.receipt, ShiftSubtleActionType.bookAgain]));
    });
  });

  group('Ended shifts offer no live actions (Design Upgrade P0)', () {
    // Reference shift ends 10:00 PM on 2026-12-26; "now" is the next day.
    final afterEnd = DateTime(2026, 12, 27, 9, 0);

    test('Worker: accepted but never started -> no primary action', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', attendanceStatus: 'not_started'),
        role: ShiftActorRole.worker,
        serverTime: afterEnd,
      );
      expect(s.primaryAction, isNull);
      expect(s.hint, 'This shift has ended.');
    });

    test('Employer: unconfirmed worker on ended shift -> no standby call', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'unconfirmed_risk'),
        role: ShiftActorRole.employer,
        serverTime: afterEnd,
      );
      expect(s.primaryAction, isNull);
      expect(s.employerPriority, 6);
    });

    test('Employer: pending applicant on ended shift -> cannot accept', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'pending'),
        role: ShiftActorRole.employer,
        serverTime: afterEnd,
      );
      expect(s.primaryAction, isNull);
      expect(s.hint, 'This shift has ended.');
    });

    test('Completed unpaid after end still allows Mark as Paid', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(status: 'pending'),
        ),
        role: ShiftActorRole.employer,
        serverTime: afterEnd,
      );
      expect(s.primaryAction?.type, ShiftPrimaryActionType.markAsPaid);
    });
  });
}
