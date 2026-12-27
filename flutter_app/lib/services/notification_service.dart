import 'dart:async';
import 'dart:convert';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'active_chat_tracker.dart';
import 'supabase_service.dart';

/// Structured payload delivered when a user taps a native OS push notification.
class NotificationTapPayload {
  final String type;
  final String? shiftId;
  final String? applicationId;
  final String? notificationId;

  const NotificationTapPayload({
    required this.type,
    this.shiftId,
    this.applicationId,
    this.notificationId,
  });

  bool get isChat =>
      type == 'shift_message' &&
      applicationId != null &&
      applicationId!.isNotEmpty;

  factory NotificationTapPayload.fromData(Map<String, dynamic> data) {
    String? clean(dynamic v) {
      final s = v?.toString().trim();
      return (s == null || s.isEmpty) ? null : s;
    }

    return NotificationTapPayload(
      type: clean(data['type']) ?? 'general',
      shiftId: clean(data['shift_id']),
      applicationId: clean(data['application_id']),
      notificationId: clean(data['notification_id']),
    );
  }

  String encode() => jsonEncode({
        'type': type,
        if (shiftId != null) 'shift_id': shiftId,
        if (applicationId != null) 'application_id': applicationId,
        if (notificationId != null) 'notification_id': notificationId,
      });

  static NotificationTapPayload? decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is Map) {
        return NotificationTapPayload.fromData(Map<String, dynamic>.from(map));
      }
    } catch (_) {}
    return null;
  }
}

/// Gracefully initializes Firebase Cloud Messaging (FCM) and native Android
/// high-importance heads-up notifications (`earnzi_urgent_alerts`).
///
/// - Strictly guards all `flutter_local_notifications` calls with `!kIsWeb` so
///   Flutter Web builds compile and run with zero runtime errors.
/// - Suppresses foreground chat push banners when the user is already inside
///   that exact shift chat (`ActiveChatTracker.isViewing(applicationId)`).
/// - Never shows custom in-app Flutter popup boxes or snackbars.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  static const String urgentChannelId = 'earnzi_urgent_alerts';
  static const String urgentChannelName = 'EarnZI Urgent Alerts & Chat';
  static const String urgentChannelDescription =
      'Personal shift chat messages, voice notes, bookings, attendance, and payment alerts.';

  bool _listenersBound = false;
  bool _localPluginReady = false;
  Future<void>? _initFuture;
  FlutterLocalNotificationsPlugin? _localNotifications;
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<RemoteMessage>? _openedAppSub;
  StreamSubscription<RemoteMessage>? _foregroundMsgSub;

  NotificationTapPayload? _pendingTap;
  final StreamController<NotificationTapPayload> _tapController =
      StreamController<NotificationTapPayload>.broadcast();

  Stream<NotificationTapPayload> get notificationTaps => _tapController.stream;

  /// Consumes any buffered cold-start notification tap once the shell mounts.
  NotificationTapPayload? consumePendingTap() {
    final tap = _pendingTap;
    _pendingTap = null;
    return tap;
  }

  void _emitTap(NotificationTapPayload payload) {
    if (_tapController.hasListener) {
      _tapController.add(payload);
    } else {
      _pendingTap = payload;
    }
  }

  /// Evaluates whether a foreground FCM message should be suppressed.
  /// Exposed as a static helper for unit testing.
  static bool shouldSuppressForegroundNotification({
    required String type,
    String? applicationId,
  }) {
    if (type == 'shift_message' &&
        ActiveChatTracker.isViewing(applicationId)) {
      return true;
    }
    return false;
  }

  Future<void> _ensureFirebaseInitialized() async {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  }

  /// Initializes the Android high-importance (`Importance.max`) heads-up channel
  /// and requests Android 13+ POST_NOTIFICATIONS permission. Strictly skipped on Web.
  Future<void> _ensureLocalNotificationsReady() async {
    if (kIsWeb || _localPluginReady) return;
    try {
      final plugin = FlutterLocalNotificationsPlugin();
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinInit = DarwinInitializationSettings();
      const initSettings = InitializationSettings(
        android: androidInit,
        iOS: darwinInit,
      );

      await plugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          final payload = NotificationTapPayload.decode(response.payload);
          if (payload != null) {
            _emitTap(payload);
          }
        },
      );

      // Handle cold-start launch triggered by tapping a local heads-up notification
      final launchDetails = await plugin.getNotificationAppLaunchDetails();
      if (launchDetails?.didNotificationLaunchApp == true) {
        final payload = NotificationTapPayload.decode(
          launchDetails?.notificationResponse?.payload,
        );
        if (payload != null) {
          _emitTap(payload);
        }
      }

      final androidImpl = plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      if (androidImpl != null) {
        const channel = AndroidNotificationChannel(
          urgentChannelId,
          urgentChannelName,
          description: urgentChannelDescription,
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
        );
        await androidImpl.createNotificationChannel(channel);
        await androidImpl.requestNotificationsPermission();
      }

      _localNotifications = plugin;
      _localPluginReady = true;
    } catch (e) {
      debugPrint('Local notifications setup skipped: $e');
    }
  }

  /// Shows a native Android heads-up notification from the top of the device.
  /// Strictly skipped on Web.
  Future<void> _showNativeHeadsUp({
    required String title,
    required String body,
    required NotificationTapPayload payload,
  }) async {
    if (kIsWeb) return;
    if (!_localPluginReady) {
      await _ensureLocalNotificationsReady();
    }
    final plugin = _localNotifications;
    if (plugin == null) return;

    const androidDetails = AndroidNotificationDetails(
      urgentChannelId,
      urgentChannelName,
      channelDescription: urgentChannelDescription,
      importance: Importance.max,
      priority: Priority.max,
      playSound: true,
      enableVibration: true,
      ticker: 'EarnZI Alert',
    );
    const details = NotificationDetails(android: androidDetails);

    final idSeed = payload.notificationId ??
        payload.applicationId ??
        '${DateTime.now().millisecondsSinceEpoch}';
    final notifId = idSeed.hashCode & 0x7fffffff;

    try {
      await plugin.show(
        notifId,
        title,
        body,
        details,
        payload: payload.encode(),
      );
    } catch (e) {
      debugPrint('Native heads-up display skipped: $e');
    }
  }

  /// Requests notification permission on demand (e.g., when worker toggles Urgent Standby Alerts ON).
  /// Returns `'granted'`, `'denied'`, or `'unsupported'` (web / Firebase unconfigured).
  Future<String> requestNotificationPermission() async {
    if (kIsWeb) return 'unsupported';
    try {
      await _ensureLocalNotificationsReady();
      await _ensureFirebaseInitialized();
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

  /// Clears pending tap state and rotates/deletes the device FCM token on sign-out
  /// so the next account on this device never receives the previous user's pushes.
  Future<void> resetOnSignOut() async {
    _pendingTap = null;
    if (kIsWeb) return;
    try {
      if (Firebase.apps.isNotEmpty) {
        await FirebaseMessaging.instance.deleteToken();
      }
    } catch (e) {
      debugPrint('FCM token delete skipped: $e');
    }
  }

  Future<void> initialize() {
    if (kIsWeb) return Future<void>.value();
    final inFlight = _initFuture;
    if (inFlight != null) return inFlight;
    final future = _initializeInternal().whenComplete(() {
      _initFuture = null;
    });
    _initFuture = future;
    return future;
  }

  Future<void> _initializeInternal() async {
    // Always create the Android heads-up channel & request Android 13+ permission
    await _ensureLocalNotificationsReady();

    try {
      await _ensureFirebaseInitialized();
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      // Always sync the current signed-in user's FCM token (supports account switching)
      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) {
        await EarnziService.instance.saveFcmToken(token);
      }

      if (_listenersBound) return;
      _listenersBound = true;

      _tokenRefreshSub ??= messaging.onTokenRefresh.listen((newToken) {
        unawaited(
          EarnziService.instance
              .saveFcmToken(newToken)
              .catchError((_) {}),
        );
      });

      // Handle cold-start tap when app was terminated
      final initialMessage = await messaging.getInitialMessage();
      if (initialMessage != null && initialMessage.data.isNotEmpty) {
        _emitTap(NotificationTapPayload.fromData(initialMessage.data));
      }

      // Handle tap when app was in background
      _openedAppSub ??=
          FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        if (message.data.isNotEmpty) {
          _emitTap(NotificationTapPayload.fromData(message.data));
        }
      });

      // Foreground FCM handling: show native OS heads-up banner unless the user
      // is already inside that exact shift chat.
      _foregroundMsgSub ??=
          FirebaseMessaging.onMessage.listen((RemoteMessage message) {
        final payload = NotificationTapPayload.fromData(message.data);
        if (shouldSuppressForegroundNotification(
          type: payload.type,
          applicationId: payload.applicationId,
        )) {
          return;
        }

        final title = message.notification?.title ??
            message.data['title']?.toString() ??
            'EarnZI';
        final body = message.notification?.body ??
            message.data['body']?.toString() ??
            '';
        if (body.isEmpty && title.isEmpty) return;

        _showNativeHeadsUp(
          title: title,
          body: body,
          payload: payload,
        );
      });
    } catch (e) {
      // Firebase not yet configured (e.g. before google-services.json is added).
      debugPrint('FCM skipped (not configured yet): $e');
    }
  }
}
