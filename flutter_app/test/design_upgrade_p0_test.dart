import 'package:flutter_test/flutter_test.dart';
import 'package:earnzi/models/earning_model.dart';
import 'package:earnzi/models/earning_trust_info.dart';
import 'package:earnzi/models/shift_model.dart';
import 'package:earnzi/screens/employer/employer_profile_screen.dart';

void main() {
  ShiftModel shift({
    required DateTime date,
    String start = '05:00 PM',
    String end = '10:00 PM',
    String status = 'open',
  }) {
    return ShiftModel(
      id: 's1',
      employerId: 'e1',
      title: 'Test Shift',
      category: 'Events',
      workMode: 'physical',
      venueName: 'Venue',
      city: 'Colombo 07',
      shiftDate: date,
      startTime: start,
      endTime: end,
      durationHours: 5.0,
      payAmount: 2500,
      hourlyRate: 500,
      status: status,
    );
  }

  group('ShiftModel end-of-shift helpers', () {
    test('past-dated shift has ended and is a past shift', () {
      final s = shift(date: DateTime(2020, 1, 1));
      expect(s.hasEnded, isTrue);
      expect(s.isPastShift, isTrue);
    });

    test('far-future shift has not ended', () {
      final s = shift(date: DateTime.now().add(const Duration(days: 30)));
      expect(s.hasEnded, isFalse);
      expect(s.isPastShift, isFalse);
    });

    test('server-retired shifts are past regardless of the clock', () {
      final future = DateTime.now().add(const Duration(days: 30));
      expect(shift(date: future, status: 'completed').isPastShift, isTrue);
      expect(shift(date: future, status: 'cancelled').isPastShift, isTrue);
    });

    test('overnight shift ends on the following day', () {
      final s = shift(
        date: DateTime(2026, 12, 26),
        start: '10:00 PM',
        end: '06:00 AM',
      );
      expect(s.endDateTime, DateTime(2026, 12, 27, 6, 0));
    });
  });

  group('EarningTrustInfo parsing', () {
    test('empty map yields safe defaults', () {
      final info = EarningTrustInfo.fromMap(const {});
      expect(info.timeConfirmationStatus, 'not_required');
      expect(info.needsTimeConfirmation, isFalse);
      expect(info.paymentConfirmed, isFalse);
      expect(info.hasEdits, isFalse);
    });

    test('pending worker confirmation with an employer edit', () {
      final info = EarningTrustInfo.fromMap({
        'time_confirmation_status': 'pending_worker',
        'payment_confirmed_at': null,
        'edits': [
          {
            'created_at': '2026-12-26T10:00:00Z',
            'edited_by_role': 'employer',
            'old_check_in_at': '2026-12-26T02:30:00Z',
            'new_check_in_at': '2026-12-26T03:00:00Z',
            'old_check_out_at': null,
            'new_check_out_at': null,
          },
        ],
      });
      expect(info.needsTimeConfirmation, isTrue);
      expect(info.hasEdits, isTrue);
      expect(info.edits.single.changedCheckIn, isTrue);
      expect(info.edits.single.changedCheckOut, isFalse);
    });

    test('disputed and confirmed states', () {
      final disputed = EarningTrustInfo.fromMap({
        'time_confirmation_status': 'disputed',
        'time_dispute_note': 'I started at 8',
      });
      expect(disputed.timesDisputed, isTrue);
      expect(disputed.timeDisputeNote, 'I started at 8');

      final confirmed = EarningTrustInfo.fromMap({
        'time_confirmation_status': 'confirmed',
        'payment_confirmed_at': '2026-12-26T12:00:00Z',
      });
      expect(confirmed.timesConfirmed, isTrue);
      expect(confirmed.paymentConfirmed, isTrue);
    });
  });

  group('Pay rule (daily flat fee vs hourly pro-rated) & phone format', () {
    test('daily shift pay is a flat fee and never pro-rated by minutes', () {
      final s = ShiftModel(
        id: 's-daily',
        employerId: 'e1',
        title: 'Cafe Shift',
        category: 'Cafe',
        venueName: 'Bean Cafe',
        city: 'Colombo',
        shiftDate: DateTime(2026, 12, 26),
        startTime: '08:00 AM',
        endTime: '04:00 PM',
        durationHours: 8.0,
        payRateType: 'daily',
        payAmount: 4000,
        hourlyRate: 500,
      );
      expect(EarningModel.calculateAmount(shift: s, workedMinutes: 62), 4000.0);

      final e = EarningModel(
        id: 'er-1',
        applicationId: 'app-1',
        shiftId: 's-daily',
        workerId: 'w1',
        employerId: 'e1',
        payRateType: 'daily',
        workedMinutes: 62,
        calculatedAmount: 4000,
        createdAt: DateTime(2026, 12, 26),
      );
      expect(e.payRuleLabel, contains('Flat shift pay'));
    });

    test('hourly shift pay pro-rates by worked minutes and shows formula', () {
      final s = ShiftModel(
        id: 's-hourly',
        employerId: 'e1',
        title: 'Promo Shift',
        category: 'Promotions',
        venueName: 'Mall',
        city: 'Colombo',
        shiftDate: DateTime(2026, 12, 26),
        startTime: '08:00 AM',
        endTime: '04:00 PM',
        durationHours: 8.0,
        payRateType: 'hourly',
        payAmount: 4000,
        hourlyRate: 500,
      );
      expect(
        EarningModel.calculateAmount(shift: s, workedMinutes: 62),
        closeTo(516.67, 0.01),
      );

      final e = EarningModel(
        id: 'er-2',
        applicationId: 'app-2',
        shiftId: 's-hourly',
        workerId: 'w1',
        employerId: 'e1',
        payRateType: 'hourly',
        workedMinutes: 62,
        calculatedAmount: 516.67,
        createdAt: DateTime(2026, 12, 26),
      );
      expect(e.payRuleLabel, contains('1h 02m'));
    });

    test('Sri Lankan phone formats as +94 XX XXX XXXX', () {
      expect(EmployerProfileScreen.formatPhone('0705691210'), '+94 70 569 1210');
      expect(EmployerProfileScreen.formatPhone('+94705691210'), '+94 70 569 1210');
      expect(EmployerProfileScreen.formatPhone('94705691210'), '+94 70 569 1210');
    });
  });
}
