import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:earnzi/logic/shift_action_resolver.dart';
import 'package:earnzi/main.dart' show compareSemver;
import 'package:earnzi/models/application_model.dart';
import 'package:earnzi/models/earning_model.dart';
import 'package:earnzi/models/shift_model.dart';
import 'package:earnzi/services/place_search_service.dart';
import 'package:earnzi/widgets/shift_card.dart';

void main() {
  group('Semver APK Update Comparison', () {
    test('compares multi-digit patch versions numerically', () {
      expect(compareSemver('1.0.14', '1.0.9'), greaterThan(0));
      expect(compareSemver('1.0.10', '1.0.9'), greaterThan(0));
      expect(compareSemver('1.0.13', '1.0.14'), lessThan(0));
      expect(compareSemver('v1.0.13+14', '1.0.13'), equals(0));
      expect(compareSemver(' 2.0.0 ', '1.9.99'), greaterThan(0));
    });
  });

  group('ShiftModel Time Sanitization & Coordinate Safety', () {
    test('parses Unicode narrow no-break spaces (\\u202F) in start/end times', () {
      final s = ShiftModel(
        id: 'sh-1',
        employerId: 'emp-1',
        title: 'Cafe Shift',
        category: 'Cafe',
        workMode: 'physical',
        venueName: 'Test Cafe',
        city: 'Colombo',
        shiftDate: DateTime(2026, 12, 27),
        startTime: '8:00\u202FAM',
        endTime: '4:30\u00A0PM',
        durationHours: 8.5,
        payAmount: 3500,
        hourlyRate: 412,
        lat: 6.9271,
        lng: 79.8612,
      );
      expect(s.startDateTime, DateTime(2026, 12, 27, 8, 0));
      expect(s.endDateTime, DateTime(2026, 12, 27, 16, 30));
      expect(s.hasCoordinates, isTrue);
    });

    test('rejects NaN and out-of-bounds coordinates in hasCoordinates', () {
      ShiftModel withCoords(double lat, double lng) => ShiftModel(
            id: 'sh-2',
            employerId: 'emp-1',
            title: 'Test',
            category: 'Other',
            workMode: 'physical',
            venueName: 'Venue',
            city: 'Colombo',
            shiftDate: DateTime(2026, 12, 27),
            startTime: '08:00 AM',
            endTime: '12:00 PM',
            durationHours: 4,
            payAmount: 2000,
            hourlyRate: 500,
            lat: lat,
            lng: lng,
          );
      expect(withCoords(double.nan, 79.86).hasCoordinates, isFalse);
      expect(withCoords(95.0, 79.86).hasCoordinates, isFalse);
      expect(withCoords(6.92, -185.0).hasCoordinates, isFalse);
    });
  });

  group('Bank Transfer Confirmation & Remote Shift Resolver', () {
    ShiftModel makeShift({
      String workMode = 'physical',
      String startTime = '08:00 AM',
      String endTime = '04:00 PM',
    }) =>
        ShiftModel(
          id: 'sh-1',
          employerId: 'emp-1',
          title: 'Shift',
          category: 'Cafe',
          workMode: workMode,
          venueName: 'Venue',
          city: 'Colombo',
          shiftDate: DateTime(2026, 12, 26),
          startTime: startTime,
          endTime: endTime,
          durationHours: 8,
          payAmount: 3200,
          hourlyRate: 400,
        );

    test('Bank transfer awaits worker confirmation until paymentConfirmedAt is set', () {
      final unconfirmed = EarningModel(
        id: 'e-1',
        applicationId: 'app-1',
        shiftId: 'sh-1',
        workerId: 'w-1',
        employerId: 'emp-1',
        calculatedAmount: 3200,
        paymentStatus: 'paid',
        paymentMethod: 'bank_transfer',
        paidAt: DateTime(2026, 12, 26, 16, 10),
        createdAt: DateTime(2026, 12, 26, 16, 5),
      );
      expect(unconfirmed.isAwaitingWorkerPaymentConfirm, isTrue);
      expect(unconfirmed.isPaymentConfirmed, isFalse);

      final app1 = ApplicationModel(
        id: 'app-1',
        shiftId: 'sh-1',
        workerId: 'w-1',
        status: 'completed',
        attendanceStatus: 'completed',
        appliedAt: DateTime(2026, 12, 25),
        shift: makeShift(),
        earning: unconfirmed,
      );
      final s1 = resolveShiftAction(
        app: app1,
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 16, 20),
      );
      expect(s1.stepIndex, 4);
      expect(s1.primaryAction?.type, ShiftPrimaryActionType.confirmPayment);
      expect(s1.hint, contains('bank transfer'));

      final confirmed = unconfirmed.copyWith(
        paymentConfirmedAt: DateTime(2026, 12, 26, 16, 25),
      );
      expect(confirmed.isPaymentConfirmed, isTrue);
      expect(confirmed.canReportBankTransferIssue, isFalse);

      final s2 = resolveShiftAction(
        app: app1.copyWith(earning: confirmed),
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 16, 30),
      );
      expect(s2.stepIndex, 5);
      expect(s2.isPaid, isTrue);
    });

    test('Remote shifts show T-15m start unlock label instead of T-1h', () {
      final app = ApplicationModel(
        id: 'app-2',
        shiftId: 'sh-1',
        workerId: 'w-1',
        status: 'accepted',
        confirmationStatus: 'confirmed',
        appliedAt: DateTime(2026, 12, 25),
        shift: makeShift(workMode: 'online'),
      );
      final s = resolveShiftAction(
        app: app,
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 7, 10),
      );
      expect(s.primaryAction?.type, ShiftPrimaryActionType.startWork);
      expect(s.primaryAction?.enabled, isFalse);
      expect(s.primaryAction?.label, contains('7:45'));
    });

    test('Flexible start time unlocks Confirm Attendance instead of deadlocking', () {
      final app = ApplicationModel(
        id: 'app-3',
        shiftId: 'sh-1',
        workerId: 'w-1',
        status: 'accepted',
        confirmationStatus: 'not_required',
        appliedAt: DateTime(2026, 12, 25),
        shift: makeShift(workMode: 'online', startTime: 'Flexible', endTime: 'Flexible'),
      );
      final s = resolveShiftAction(
        app: app,
        role: ShiftActorRole.worker,
        serverTime: DateTime(2026, 12, 26, 6, 0),
      );
      expect(s.primaryAction?.type, ShiftPrimaryActionType.confirmAttendance);
      expect(s.primaryAction?.enabled, isTrue);
    });
  });

  group('PlaceSearchService Sri Lanka Bounds', () {
    test('enforces bounding box even when countryCode is LK', () {
      expect(
        PlaceSearchService.isInSriLanka(6.9271, 79.8612, countryCode: 'LK'),
        isTrue,
      );
      expect(
        PlaceSearchService.isInSriLanka(51.5074, -0.1278, countryCode: 'LK'),
        isFalse,
      );
      expect(
        PlaceSearchService.isInSriLanka(double.nan, 79.86, countryCode: 'LK'),
        isFalse,
      );
    });
  });

  group('Map Bottom-Sheet ShiftCard Tap', () {
    testWidgets('tapping ShiftCard inside DraggableScrollableSheet triggers onTap',
        (tester) async {
      bool opened = false;
      final shift = ShiftModel(
        id: 'sh-map-1',
        employerId: 'emp-1',
        title: 'Cafe Barista - Colombo',
        category: 'Cafe',
        workMode: 'physical',
        venueName: 'Bean Cafe',
        city: 'Colombo',
        shiftDate: DateTime(2026, 12, 28),
        startTime: '08:00 AM',
        endTime: '04:00 PM',
        durationHours: 8,
        payAmount: 3500,
        hourlyRate: 438,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                DraggableScrollableSheet(
                  initialChildSize: 0.5,
                  minChildSize: 0.2,
                  maxChildSize: 0.9,
                  builder: (_, ctrl) => Material(
                    child: ListView(
                      controller: ctrl,
                      children: [
                        ShiftCard(
                          shift: shift,
                          onTap: () => opened = true,
                          onApply: () {},
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cafe Barista - Colombo'));
      await tester.pumpAndSettle();
      expect(opened, isTrue);
    });
  });
}
