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

      _initialized = true;
    } catch (e) {
      // Firebase not yet configured (e.g. before google-services.json is added).
      debugPrint('FCM skipped (not configured yet): $e');
    }
  }
}
