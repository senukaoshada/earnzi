import 'package:earnzi/services/active_chat_tracker.dart';
import 'package:earnzi/services/notification_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(ActiveChatTracker.clear);

  group('ActiveChatTracker & foreground suppression', () {
    test('suppresses chat notification only when viewing that exact chat', () {
      expect(
        NotificationService.shouldSuppressForegroundNotification(
          type: 'shift_message',
          applicationId: 'app-123',
        ),
        isFalse,
      );

      ActiveChatTracker.enter('app-123');

      expect(
        NotificationService.shouldSuppressForegroundNotification(
          type: 'shift_message',
          applicationId: 'app-123',
        ),
        isTrue,
      );

      // Different chat thread is NOT suppressed
      expect(
        NotificationService.shouldSuppressForegroundNotification(
          type: 'shift_message',
          applicationId: 'app-999',
        ),
        isFalse,
      );

      // Non-chat urgent alert is NOT suppressed even while chatting
      expect(
        NotificationService.shouldSuppressForegroundNotification(
          type: 'payment_received',
          applicationId: 'app-123',
        ),
        isFalse,
      );

      ActiveChatTracker.leave('app-123');
      expect(ActiveChatTracker.isViewing('app-123'), isFalse);
    });
  });

  group('NotificationTapPayload', () {
    test('round-trips chat payload cleanly', () {
      final payload = NotificationTapPayload.fromData({
        'type': 'shift_message',
        'shift_id': 'shift-1',
        'application_id': 'app-42',
        'notification_id': 'notif-7',
      });

      expect(payload.isChat, isTrue);
      expect(payload.shiftId, 'shift-1');
      expect(payload.applicationId, 'app-42');

      final decoded = NotificationTapPayload.decode(payload.encode());
      expect(decoded, isNotNull);
      expect(decoded!.isChat, isTrue);
      expect(decoded.type, 'shift_message');
      expect(decoded.shiftId, 'shift-1');
      expect(decoded.applicationId, 'app-42');
      expect(decoded.notificationId, 'notif-7');
    });

    test('identifies non-chat payload cleanly', () {
      final payload = NotificationTapPayload.fromData({
        'type': 'payment_received',
        'shift_id': 'shift-9',
        'application_id': '',
      });

      expect(payload.isChat, isFalse);
      expect(payload.applicationId, isNull);
    });
  });
}
