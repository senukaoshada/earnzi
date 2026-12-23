import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/notification_model.dart';
import '../../models/user_profile.dart';
import '../../services/notification_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/notifications_sheet.dart';
import 'applicants_screen.dart';
import 'employer_shifts_screen.dart';
import 'post_shift_screen.dart';

/// Employer Bottom Nav Shell with Realtime In-App Notification Listener & Bell:
/// Shifts | Attendance/Applicants | Post | Crew | Profile
class EmployerShell extends StatefulWidget {
  final UserProfile profile;
  final VoidCallback onProfileChanged;
  final VoidCallback onSignOut;
  final VoidCallback? onSwitchDemoRole;

  const EmployerShell({
    super.key,
    required this.profile,
    required this.onProfileChanged,
    required this.onSignOut,
    this.onSwitchDemoRole,
  });

  @override
  State<EmployerShell> createState() => _EmployerShellState();
}

class _EmployerShellState extends State<EmployerShell> {
  int _index = 1; // Opens directly to Attendance & Applicants Dashboard
  int _refreshTick = 0;
  String? _selectedShiftId;

  List<AppNotification> _notifications = [];
  RealtimeChannel? _notifChannel;
  StreamSubscription<({String title, String body})>? _fcmSub;

  int get _unreadCount => _notifications.where((n) => !n.isRead).length;

  @override
  void initState() {
    super.initState();
    _setupNotifications();
  }

  @override
  void dispose() {
    EarnziService.instance.unsubscribeChannel(_notifChannel);
    _fcmSub?.cancel();
    super.dispose();
  }

  void _setupNotifications() {
    _loadNotifications();
    _notifChannel = EarnziService.instance.subscribeToNotificationsRealtime(
      widget.profile.id,
      (notif) {
        if (!mounted) return;
        setState(() {
          _notifications = [notif, ..._notifications];
        });
        _showLiveBanner(notif.title, notif.body, shiftId: notif.shiftId);
      },
    );
    _fcmSub ??= NotificationService.instance.foregroundMessages.listen((msg) {
      if (!mounted) return;
      _showLiveBanner(msg.title, msg.body);
    });
  }

  Future<void> _loadNotifications() async {
    final list = await EarnziService.instance.fetchNotifications();
    if (mounted) setState(() => _notifications = list);
  }

  void _showLiveBanner(String title, String body, {String? shiftId}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            if (body.isNotEmpty)
              Text(
                body,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5),
              ),
          ],
        ),
        backgroundColor: AppColors.primaryDark,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: 'View',
          textColor: Colors.white,
          onPressed: () {
            if (!mounted) return;
            setState(() {
              if (shiftId != null && shiftId.isNotEmpty) {
                _selectedShiftId = shiftId;
              }
              _index = 1;
            });
          },
        ),
      ),
    );
  }

  void _openNotificationsSheet() {
    showNotificationsSheet(
      context: context,
      initialNotifications: _notifications,
      onUpdated: _loadNotifications,
      onSelectNotification: (notif) {
        if (!mounted) return;
        setState(() {
          if (notif.shiftId != null && notif.shiftId!.isNotEmpty) {
            _selectedShiftId = notif.shiftId;
          }
          _index = 1;
        });
      },
    );
  }

  void _triggerRefresh() {
    setState(() => _refreshTick++);
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      EmployerShiftsScreen(
        key: ValueKey('shifts-$_refreshTick'),
        profile: widget.profile,
        unreadNotifications: _unreadCount,
        onOpenNotifications: _openNotificationsSheet,
        onOpenShift: (shiftId) => setState(() {
          _selectedShiftId = shiftId;
          _index = 1;
        }),
      ),
      ApplicantsScreen(
        key: ValueKey('apps-$_refreshTick'),
        initialTab: 0,
        initialShiftId: _selectedShiftId,
        unreadNotifications: _unreadCount,
        onOpenNotifications: _openNotificationsSheet,
      ),
      PostShiftScreen(
        profile: widget.profile,
        onShiftPosted: () {
          _triggerRefresh();
          setState(() => _index = 0);
        },
      ),
      ApplicantsScreen(
        key: ValueKey('crew-$_refreshTick'),
        initialTab: 1,
        unreadNotifications: _unreadCount,
        onOpenNotifications: _openNotificationsSheet,
      ),
      EmployerProfileScreen(
        profile: widget.profile,
        onProfileChanged: widget.onProfileChanged,
        onSignOut: widget.onSignOut,
        onSwitchDemoRole: widget.onSwitchDemoRole,
      ),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: BottomNavigationBar(
          currentIndex: _index,
          onTap: (i) => setState(() => _index = i),
          type: BottomNavigationBarType.fixed,
          backgroundColor: AppColors.surface,
          selectedItemColor: AppColors.primary,
          unselectedItemColor: AppColors.textSecondary,
          selectedLabelStyle:
              const TextStyle(fontWeight: FontWeight.w700, fontSize: 11),
          unselectedLabelStyle:
              const TextStyle(fontWeight: FontWeight.w500, fontSize: 11),
          elevation: 0,
          items: [
            const BottomNavigationBarItem(
              icon: Icon(Icons.calendar_today_outlined),
              activeIcon: Icon(Icons.calendar_today_rounded),
              label: 'Shifts',
            ),
            BottomNavigationBarItem(
              icon: _EmployerBadgedIcon(
                icon: Icons.people_outline_rounded,
                count: _unreadCount,
              ),
              activeIcon: _EmployerBadgedIcon(
                icon: Icons.people_rounded,
                count: _unreadCount,
              ),
              label: 'Applicants',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.add_circle_outline_rounded),
              activeIcon: Icon(Icons.add_circle_rounded),
              label: 'Post',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.groups_outlined),
              activeIcon: Icon(Icons.groups_rounded),
              label: 'Crew',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.person_outline_rounded),
              activeIcon: Icon(Icons.person_rounded),
              label: 'Profile',
            ),
          ],
        ),
      ),
    );
  }
}

class _EmployerBadgedIcon extends StatelessWidget {
  final IconData icon;
  final int count;

  const _EmployerBadgedIcon({required this.icon, required this.count});

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return Icon(icon);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(icon),
        Positioned(
          right: -6,
          top: -4,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            decoration: BoxDecoration(
              color: AppColors.danger,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              count > 9 ? '9+' : '$count',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 9,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
