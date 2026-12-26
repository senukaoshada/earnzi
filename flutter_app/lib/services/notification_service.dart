import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'supabase_service.dart';

/// Gracefully initializes Firebase Cloud Messaging (FCM).
/// If google-services.json has not been configured yet, safely skips without crashing.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  bool _initialized = false;
  final StreamController<({String title, String body})> _foregroundController =
      StreamController<({String title, String body})>.broadcast();

  Stream<({String title, String body})> get foregroundMessages =>
      _foregroundController.stream;

  /// Requests notification permission on demand (e.g., when worker toggles Urgent Standby Alerts ON).
  /// Returns `'granted'`, `'denied'`, or `'unsupported'` (web / Firebase unconfigured).
  Future<String> requestNotificationPermission() async {
    if (kIsWeb) return 'unsupported';
    try {
      if (!_initialized) {
        await Firebase.initializeApp();
      }
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional) {
        final token = await FirebaseMessaging.instance.getToken();
        if (token != null && token.isNotEmpty) {
          await EarnziService.instance.saveFcmToken(token);
        }
        return 'granted';
      }
      return 'denied';
    } catch (_) {
      return 'unsupported';
    }
  }

  Future<void> initialize() async {
    if (_initialized || kIsWeb) return;
    try {
      await Firebase.initializeApp();
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) {
        await EarnziService.instance.saveFcmToken(token);
      }

      messaging.onTokenRefresh.listen((newToken) {
        EarnziService.instance.saveFcmToken(newToken);
      });

      FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        final title = message.notification?.title ?? 'EarnZI Update';
        final body = message.notification?.body ?? '';
        if (body.isNotEmpty) {
          _foregroundController.add((title: title, body: body));
        }
      });

      _initialized = true;
    } catch (e) {
      // Firebase not yet configured (e.g. before google-services.json is added).
      debugPrint('FCM skipped (not configured yet): $e');
    }
  }
}
