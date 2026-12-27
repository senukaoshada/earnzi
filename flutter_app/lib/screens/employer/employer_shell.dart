import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/notification_model.dart';
import '../../models/user_profile.dart';
import '../../services/active_chat_tracker.dart';
import '../../services/notification_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/shift_chat_sheet.dart';
import 'applicants_screen.dart';
import 'crew_screen.dart';
import 'employer_profile_screen.dart';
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
  int _previousIndex = 0;
  int _refreshTick = 0;
  int _shiftSelectNonce = 0;
  String? _selectedShiftId;
  bool _applicantsBadgeCleared = false;

  List<AppNotification> _notifications = [];
  RealtimeChannel? _notifChannel;
  StreamSubscription<NotificationTapPayload>? _tapSub;

  int get _unreadCount => _notifications.where((n) => !n.isRead).length;

  @override
  void initState() {
    super.initState();
    _setupNotifications();
  }

  @override
  void didUpdateWidget(covariant EmployerShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile.id != widget.profile.id) {
      EarnziService.instance.unsubscribeChannel(_notifChannel);
      _notifChannel = null;
      _notifications = [];
      _selectedShiftId = null;
      _setupNotifications();
    }
  }

  @override
  void dispose() {
    EarnziService.instance.unsubscribeChannel(_notifChannel);
    _tapSub?.cancel();
    super.dispose();
  }

  void _setupNotifications() {
    _loadNotifications();
    _notifChannel = EarnziService.instance.subscribeToNotificationsRealtime(
      widget.profile.id,
      (notif) {
        if (!mounted) return;
        // Deduplicate & quietly update Notification Bell badge & Page (no intrusive banner)
        if (!_notifications.any((n) => n.id == notif.id)) {
          setState(() {
            _notifications = [notif, ..._notifications];
            if (_index != 1) _applicantsBadgeCleared = false;
          });
        }
      },
    );
    _tapSub ??= NotificationService.instance.notificationTaps.listen(
      _handleNotificationTap,
    );
    final pendingTap = NotificationService.instance.consumePendingTap();
    if (pendingTap != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleNotificationTap(pendingTap);
      });
    }
  }

  Future<void> _loadNotifications() async {
    final list = await EarnziService.instance.fetchNotifications();
    if (mounted) setState(() => _notifications = list);
  }

  Future<void> _handleNotificationTap(NotificationTapPayload tap) async {
    if (!mounted) return;
    setState(() {
      if (tap.shiftId != null && tap.shiftId!.isNotEmpty) {
        _selectedShiftId = tap.shiftId;
        _shiftSelectNonce++;
      }
      _index = 1;
      _applicantsBadgeCleared = true;
    });
    if (tap.isChat) {
      await _openChatByApplicationId(tap.applicationId!);
    }
  }

  Future<void> _openChatByApplicationId(String applicationId) async {
    if (ActiveChatTracker.isViewing(applicationId)) return;
    final ctx = await EarnziService.instance
        .fetchChatContextByApplicationId(applicationId);
    if (!mounted || ctx == null || ctx.peerId.isEmpty) return;
    if (ActiveChatTracker.isViewing(applicationId)) return;
    await showShiftChatSheet(
      context: context,
      shiftId: ctx.shiftId,
      applicationId: ctx.applicationId,
      peerId: ctx.peerId,
      peerName: ctx.peerName,
      shiftTitle: ctx.shiftTitle,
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
            _shiftSelectNonce++;
          }
          _index = 1;
          _applicantsBadgeCleared = true;
        });
        if (notif.type == 'shift_message' &&
            notif.applicationId != null &&
            notif.applicationId!.isNotEmpty) {
          _openChatByApplicationId(notif.applicationId!);
        }
      },
    );
  }

  void _selectTab(int i) {
    setState(() {
      if (_index != 2) _previousIndex = _index;
      _index = i;
      if (i == 1) _applicantsBadgeCleared = true;
    });
  }

  void _triggerRefresh() {
    setState(() => _refreshTick++);
  }

  @override
  Widget build(BuildContext context) {
    final applicantsBadgeCount =
        (_index == 1 || _applicantsBadgeCleared) ? 0 : _unreadCount;
    final pages = [
      EmployerShiftsScreen(
        key: ValueKey('shifts-$_refreshTick'),
        profile: widget.profile,
        unreadNotifications: _unreadCount,
        onOpenNotifications: _openNotificationsSheet,
        onOpenShift: (shiftId) => setState(() {
          _selectedShiftId = shiftId;
          _shiftSelectNonce++;
          _index = 1;
          _applicantsBadgeCleared = true;
        }),
      ),
      ApplicantsScreen(
        key: ValueKey('apps-$_refreshTick'),
        initialTab: 0,
        initialShiftId: _selectedShiftId,
        shiftSelectionNonce: _shiftSelectNonce,
        unreadNotifications: _unreadCount,
        onOpenNotifications: _openNotificationsSheet,
      ),
      PostShiftScreen(
        key: ValueKey('post-$_refreshTick'),
        profile: widget.profile,
        onCancel: () => setState(() => _index = _previousIndex == 2 ? 0 : _previousIndex),
        onShiftPosted: () {
          _triggerRefresh();
          setState(() => _index = 0);
        },
      ),
      CrewScreen(
        key: ValueKey('crew-$_refreshTick'),
        unreadNotifications: _unreadCount,
        onOpenNotifications: _openNotificationsSheet,
        onViewCompletedShifts: () => _selectTab(0),
        onPostShift: () => _selectTab(2),
      ),
      EmployerProfileScreen(
        key: ValueKey('emp-profile-$_refreshTick'),
        profile: widget.profile,
        onProfileChanged: widget.onProfileChanged,
        onSignOut: widget.onSignOut,
        onSwitchDemoRole: widget.onSwitchDemoRole,
        onOpenNotifications: _openNotificationsSheet,
        onViewShifts: () => _selectTab(0),
      ),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      // Hide bottom navigation during the 3-step Post a Shift flow
      bottomNavigationBar: _index == 2
          ? null
          : NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: _selectTab,
              backgroundColor: Ez.surface,
              indicatorColor: Ez.tint,
              surfaceTintColor: Colors.transparent,
              height: 68,
              destinations: [
                const NavigationDestination(
                  icon: Icon(Icons.calendar_today_outlined),
                  selectedIcon: Icon(
                    Icons.calendar_today_rounded,
                    color: Ez.primaryDeep,
                  ),
                  label: 'Shifts',
                ),
                NavigationDestination(
                  icon: _EmployerBadgedIcon(
                    icon: Icons.people_outline_rounded,
                    count: applicantsBadgeCount,
                  ),
                  selectedIcon: _EmployerBadgedIcon(
                    icon: Icons.people_rounded,
                    count: applicantsBadgeCount,
                    color: Ez.primaryDeep,
                  ),
                  label: 'Applicants',
                ),
                const NavigationDestination(
                  icon: _PostCircleIcon(),
                  selectedIcon: _PostCircleIcon(),
                  label: 'Post',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.groups_outlined),
                  selectedIcon: Icon(
                    Icons.groups_rounded,
                    color: Ez.primaryDeep,
                  ),
                  label: 'Crew',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.person_outline_rounded),
                  selectedIcon: Icon(
                    Icons.person_rounded,
                    color: Ez.primaryDeep,
                  ),
                  label: 'Profile',
                ),
              ],
            ),
    );
  }
}

class _PostCircleIcon extends StatelessWidget {
  const _PostCircleIcon();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: Ez.primary,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Ez.primary.withValues(alpha: 0.32),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: const Icon(Icons.add_rounded, color: Colors.white, size: 24),
    );
  }
}

class _EmployerBadgedIcon extends StatelessWidget {
  final IconData icon;
  final int count;
  final Color? color;

  const _EmployerBadgedIcon({
    required this.icon,
    required this.count,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Badge(
      isLabelVisible: count > 0,
      backgroundColor: Ez.danger,
      textColor: Colors.white,
      label: Text(count > 9 ? '9+' : '$count'),
      offset: const Offset(6, -4),
      child: Icon(icon, color: color),
    );
  }
}
