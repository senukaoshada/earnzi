import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:earnzi/logic/shift_action_resolver.dart';
import 'package:earnzi/models/application_model.dart';
import 'package:earnzi/models/earning_model.dart';
import 'package:earnzi/models/shift_model.dart';
import 'package:earnzi/theme/app_theme.dart';
import 'package:earnzi/widgets/shift_stepper.dart';

void main() {
  // Reference shift: 2026-12-26 from 8:00 AM to 4:00 PM (8 hours)
  ShiftModel makeShift({String workMode = 'physical'}) {
    return ShiftModel(
      id: 'shift-1',
      employerId: 'emp-1',
      title: 'Event Crew - Nelum Pokuna',
      category: 'Events',
      workMode: workMode,
      venueName: 'Nelum Pokuna',
      city: 'Colombo 07',
      shiftDate: DateTime(2026, 12, 26),
      startTime: '08:00 AM',
      endTime: '04:00 PM',
      durationHours: 8.0,
      payAmount: 3200,
      hourlyRate: 400,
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
      appliedAt: DateTime(2026, 12, 25, 18, 0),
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
      calculatedAmount: 3200,
      paymentStatus: status,
      paymentMethod: paymentMethod,
      cashReceiptDismissedAt: workerConfirmedAt,
      createdAt: DateTime(2026, 12, 26, 16, 5),
    );
  }

  group('Worker Action Matrix (every row of Blueprint Section 2)', () {
    test('Row 1: Applied (before step 1)', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'pending'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 4, 0),
      );
      expect(s.stepIndex, 0);
      expect(s.primaryAction?.label, 'Applied');
      expect(s.primaryAction?.enabled, isFalse);
      expect(s.subtleActions, contains(ShiftSubtleActionType.withdraw));
      expect(s.hint, 'Waiting for employer confirmation');
    });

    test('Row 2: Booked, before T-3h -> Confirm from 5:00 AM (disabled)', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'not_required'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 4, 0),
      );
      expect(s.stepIndex, 1);
      expect(s.primaryAction?.enabled, isFalse);
      expect(s.primaryAction?.label, contains('5:00'));
      expect(s.subtleActions, containsAll([ShiftSubtleActionType.maps, ShiftSubtleActionType.cancel]));
      expect(s.hint, 'You’re booked. Confirm 3 hours before');
    });

    test('Row 3: Booked, T-3h -> Confirm Attendance', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'pending_confirm'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 5, 15),
      );
      expect(s.stepIndex, 1);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.confirmAttendance);
      expect(s.primaryAction?.label, 'Confirm Attendance');
      expect(s.primaryAction?.enabled, isTrue);
      expect(s.needsImmediateAction, isTrue);
      expect(s.hint, 'Confirm now to keep your spot');
    });

    test('Row 4: Confirmed, before T-1h -> Leave from 7:00 AM (disabled)', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'confirmed'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 6, 0),
      );
      expect(s.stepIndex, 2);
      expect(s.primaryAction?.enabled, isFalse);
      expect(s.primaryAction?.label, contains('7:00'));
      expect(s.hint, 'All set. We’ll remind you when to leave');
    });

    test('Row 5: Confirmed, T-1h -> Heading to Workplace', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'confirmed'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 7, 10),
      );
      expect(s.stepIndex, 2);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.headingToWorkplace);
      expect(s.primaryAction?.label, 'Heading to Workplace');
      expect(s.primaryAction?.enabled, isTrue);
      expect(s.hint, 'Tap when you leave so the employer knows');
    });

    test('Row 6: On the way, at start -> Check In', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'on_my_way'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 7, 50),
      );
      expect(s.stepIndex, 2);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.checkIn);
      expect(s.primaryAction?.label, 'Check In');
      expect(s.primaryAction?.enabled, isTrue);
      expect(s.hint, 'Check in when you reach the workplace');
    });

    test('Row 7: Late, not checked in -> Check In with late hint', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'confirmed'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 8, 15),
      );
      expect(s.stepIndex, 2);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.checkIn);
      expect(s.primaryAction?.enabled, isTrue);
      expect(s.hint, 'You’re late. Check in or message the employer');
    });

    test('Row 8: Checked In, before end -> Check out at 4:00 PM (disabled)', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', attendanceStatus: 'checked_in'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(s.stepIndex, 3);
      expect(s.primaryAction?.enabled, isFalse);
      expect(s.primaryAction?.label, contains('4:00'));
      expect(s.subtleActions, contains(ShiftSubtleActionType.checkOutEarly));
      expect(s.hint, 'You’re on shift');
    });

    test('Row 9: Checked In, at end -> Check Out', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', attendanceStatus: 'checked_in'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 16, 0),
      );
      expect(s.stepIndex, 3);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.checkOut);
      expect(s.primaryAction?.label, 'Check Out');
      expect(s.primaryAction?.enabled, isTrue);
      expect(s.hint, 'Check out before you leave');
    });

    test('Row 10: Completed, unpaid -> Awaiting payment (disabled)', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(status: 'pending'),
        ),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 16, 15),
      );
      expect(s.stepIndex, 4);
      expect(s.primaryAction?.label, 'Awaiting payment');
      expect(s.primaryAction?.enabled, isFalse);
      expect(s.hint, contains('3,200'));
    });

    test('Row 11: Employer marked paid -> I Got the Money', () {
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
        serverTime: DateTime(2026, 12, 26, 16, 20),
      );
      expect(s.stepIndex, 4);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.confirmPayment);
      expect(s.primaryAction?.label, 'I Got the Money');
      expect(s.subtleActions, contains(ShiftSubtleActionType.notReceived));
    });

    test('Row 12: Paid, not rated -> Rate Employer', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(
            status: 'paid',
            paymentMethod: 'cash',
            workerConfirmedAt: DateTime(2026, 12, 26, 16, 25),
          ),
        ),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 16, 30),
        isRated: false,
      );
      expect(s.stepIndex, 5);
      expect(s.isPaid, isTrue);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.rateEmployer);
      expect(s.primaryAction?.label, 'Rate Employer');
    });

    test('Row 13: Paid, rated -> None & All done', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(
            status: 'paid',
            paymentMethod: 'cash',
            workerConfirmedAt: DateTime(2026, 12, 26, 16, 25),
          ),
        ),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 16, 30),
        isRated: true,
      );
      expect(s.stepIndex, 5);
      expect(s.isPaid, isTrue);
      expect(s.primaryAction, isNull);
      expect(s.hint, 'All done');
    });

    test('Row 14: Absent -> Dispute & exception red node', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'absent', attendanceStatus: 'absent'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(s.isException, isTrue);
      expect(s.exceptionLabel, 'Absent');
      expect(s.primaryAction?.type, ShiftPrimaryActionType.dispute);
      expect(s.primaryAction?.label, 'Dispute');
    });

    test('Row 15: Cancelled -> Find Similar Shifts', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'cancelled'),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 12, 0),
      );
      expect(s.isException, isTrue);
      expect(s.exceptionLabel, 'Cancelled');
      expect(s.primaryAction?.type, ShiftPrimaryActionType.findSimilarShifts);
      expect(s.primaryAction?.label, 'Find Similar Shifts');
    });

    test('Remote shifts skip Heading to Workplace', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'accepted',
          confirmationStatus: 'confirmed',
          workMode: 'online',
        ),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 7, 10),
      );
      expect(s.primaryAction?.type, isNot(ShiftPrimaryActionType.headingToWorkplace));
      expect(s.subtleActions, isNot(contains(ShiftSubtleActionType.maps)));
    });
  });

  group('Employer Action Matrix (priority order 1-6)', () {
    test('Priority 1: Urgent standby response -> Accept', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'pending', bookingSource: 'standby_pending'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 6, 0),
      );
      expect(s.employerPriority, 1);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.acceptStandby);
      expect(s.primaryAction?.label, 'Accept');
    });

    test('Priority 2a: No-show risk before T-1h -> Send Reminder', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'unconfirmed_risk'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 6, 30),
      );
      expect(s.employerPriority, 2);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.sendReminder);
      expect(s.primaryAction?.label, 'Send Reminder');
    });

    test('Priority 2b: No-show risk T-1h or later -> Find Standby', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', confirmationStatus: 'unconfirmed_risk'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 7, 15),
      );
      expect(s.employerPriority, 2);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.requestStandby);
      expect(s.primaryAction?.label, 'Find Standby');
    });

    test('Priority 3a: Pending check-in -> Confirm Check-in', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', attendanceStatus: 'check_in_pending'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 8, 0),
      );
      expect(s.employerPriority, 3);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.approveCheckIn);
      expect(s.primaryAction?.label, 'Confirm Check-in');
    });

    test('Priority 3b: Pending check-out -> Confirm Check-out', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', attendanceStatus: 'check_out_pending'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 16, 0),
      );
      expect(s.employerPriority, 3);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.approveHours);
      expect(s.primaryAction?.label, 'Confirm Check-out');
    });

    test('Priority 4: Booked -> Confirms at T-3h (disabled)', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'accepted', attendanceStatus: 'not_started'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 4, 0),
      );
      expect(s.employerPriority, 4);
      expect(s.primaryAction?.enabled, isFalse);
      expect(s.primaryAction?.label, contains('Confirms at'));
    });

    test('Priority 5: Applicant -> Accept', () {
      final s = resolveShiftAction(
        app: makeApp(status: 'pending'),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 4, 0),
      );
      expect(s.employerPriority, 5);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.acceptApplicant);
    });

    test('Priority 6 unpaid stays expanded (priority 3) -> Mark Paid', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(status: 'pending'),
        ),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 16, 10),
      );
      expect(s.employerPriority, 3);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.markAsPaid);
      expect(s.primaryAction?.label, 'Mark Paid');
    });

    test('Priority 6 paid -> Rate Worker', () {
      final s = resolveShiftAction(
        app: makeApp(
          status: 'completed',
          attendanceStatus: 'completed',
          earning: makeEarning(
            status: 'paid',
            paymentMethod: 'cash',
            workerConfirmedAt: DateTime(2026, 12, 26, 17, 0),
          ),
        ),
        role: ShiftActorRole.employer,
        serverTime: DateTime(2026, 12, 26, 17, 5),
      );
      expect(s.employerPriority, 6);
      expect(s.isPaid, isTrue);
      expect(s.primaryAction?.type, ShiftPrimaryActionType.rateWorker);
    });
  });

  group('ShiftPathStepper & ShiftActionBar widget tests', () {
    testWidgets('Stepper renders all 5 labels on hero & compact step label on list',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(
            body: SizedBox(
              width: 360,
              child: Column(
                children: [
                  ShiftPathStepper(currentStep: 2, onGradient: true),
                  ShiftPathStepper(currentStep: 2, compact: true),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('Booked'), findsOneWidget);
      expect(find.text('Confirmed'), findsOneWidget);
      expect(find.text('Checked In'), findsOneWidget);
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Paid'), findsOneWidget);
      expect(find.text('Step 2 of 5 · Confirmed'), findsOneWidget);
    });

    testWidgets('ShiftActionBar renders Chat and Primary action button',
        (WidgetTester tester) async {
      bool primaryTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: ShiftActionBar(
              primaryAction: const ShiftPrimaryAction(
                type: ShiftPrimaryActionType.confirmAttendance,
                label: 'Confirm Attendance',
              ),
              onChat: () {},
              onPrimary: (_) => primaryTapped = true,
            ),
          ),
        ),
      );

      expect(find.text('Chat'), findsOneWidget);
      expect(find.text('Confirm Attendance'), findsOneWidget);
      await tester.tap(find.text('Confirm Attendance'));
      expect(primaryTapped, isTrue);
    });
  });
}
