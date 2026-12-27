import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../logic/shift_action_resolver.dart';
import '../../models/notification_model.dart';
import '../../models/user_profile.dart';
import '../../services/active_chat_tracker.dart';
import '../../services/notification_service.dart';
import '../../services/pending_shift_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/cash_receipt_dialog.dart';
import '../../widgets/earnzi_logo.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/quick_signup_sheet.dart';
import '../../widgets/shift_chat_sheet.dart';
import '../auth/auth_screen.dart';
import 'earnings_screen.dart';
import 'explore_screen.dart';
import 'my_shifts_screen.dart';
import 'shift_detail_screen.dart';
import 'worker_profile_screen.dart';

/// Worker Material 3 NavigationBar Shell:
/// Explore | My Shifts | Earnings | Profile
///
/// - Blue-tint selected pill (#EFF6FF)
/// - Same NotificationBellButton on all 4 main screens
/// - My Shifts badge counts ONLY shifts genuinely needing worker action (never duplicates bell count)
class WorkerShell extends StatefulWidget {
  final UserProfile? profile;
  final VoidCallback onProfileChanged;
  final VoidCallback onSignOut;
  final void Function({bool signUp}) onOpenAuth;
  final ValueChanged<UserProfile> onAuthenticated;
  final VoidCallback? onSwitchDemoRole;

  const WorkerShell({
    super.key,
    required this.profile,
    required this.onProfileChanged,
    required this.onSignOut,
    required this.onOpenAuth,
    required this.onAuthenticated,
    this.onSwitchDemoRole,
  });

  @override
  State<WorkerShell> createState() => _WorkerShellState();
}

class _WorkerShellState extends State<WorkerShell> {
  int _index = 0;
  bool _checkingPending = false;
  int _actionableShiftsCount = 0;
  List<AppNotification> _notifications = [];
  RealtimeChannel? _notifChannel;
  RealtimeChannel? _earningsChannel;
  RealtimeChannel? _appsChannel;
  StreamSubscription<NotificationTapPayload>? _tapSub;

  int get _unreadCount => _notifications.where((n) => !n.isRead).length;

  @override
  void initState() {
    super.initState();
    _resumePendingShiftIfNeeded();
    _setupNotifications();
  }

  @override
  void dispose() {
    EarnziService.instance.unsubscribeChannel(_notifChannel);
    EarnziService.instance.unsubscribeChannel(_earningsChannel);
    EarnziService.instance.unsubscribeChannel(_appsChannel);
    _tapSub?.cancel();
    _tapSub = null;
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant WorkerShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final becameReady =
        (oldWidget.profile == null || !oldWidget.profile!.onboardingCompleted) &&
            widget.profile != null &&
            widget.profile!.onboardingCompleted;
    if (becameReady) {
      _resumePendingShiftIfNeeded();
    }
    if (oldWidget.profile?.id != widget.profile?.id) {
      EarnziService.instance.unsubscribeChannel(_notifChannel);
      EarnziService.instance.unsubscribeChannel(_earningsChannel);
      EarnziService.instance.unsubscribeChannel(_appsChannel);
      _tapSub?.cancel();
      _tapSub = null;
      _notifChannel = null;
      _earningsChannel = null;
      _appsChannel = null;
      _notifications = [];
      _actionableShiftsCount = 0;
      CashReceiptCoordinator.resetSession();
      _setupNotifications();
    }
  }

  void _setupNotifications() {
    final p = widget.profile;
    if (p == null) return;
    _loadNotifications();
    _refreshActionableCount();
    _checkUndismissedCashReceipts();
    _notifChannel = EarnziService.instance.subscribeToNotificationsRealtime(
      p.id,
      (notif) {
        if (!mounted) return;
        // Deduplicate by ID and quietly update Notification Bell & Page (no intrusive banner)
        if (!_notifications.any((n) => n.id == notif.id)) {
          setState(() {
            _notifications = [notif, ..._notifications];
          });
        }
        _refreshActionableCount();
        if (notif.type == 'payment_received') {
          _checkUndismissedCashReceipts();
        }
        if (notif.type == 'tier_upgrade' ||
            notif.type == 'streak_milestone' ||
            notif.type == 'marked_absent' ||
            notif.type == 'released_unconfirmed' ||
            notif.type == 'booking_removed' ||
            notif.type == 'shift_cancelled') {
          widget.onProfileChanged();
        }
      },
    );
    _earningsChannel = EarnziService.instance.subscribeToEarningsRealtime(
      workerId: p.id,
      onChanged: () {
        if (!mounted) return;
        _refreshActionableCount();
        _checkUndismissedCashReceipts();
        widget.onProfileChanged();
      },
    );
    _appsChannel = EarnziService.instance.subscribeToApplicationsRealtime(
      workerId: p.id,
      onChanged: _refreshActionableCount,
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

  Future<void> _refreshActionableCount() async {
    final p = widget.profile;
    if (p == null || !mounted) return;
    try {
      final apps = await EarnziService.instance.fetchMyApplications();
      if (!mounted) return;
      final count = apps.where((a) {
        final st = resolveShiftAction(app: a, role: ShiftActorRole.worker);
        return st.needsImmediateAction;
      }).length;
      if (count != _actionableShiftsCount) {
        setState(() => _actionableShiftsCount = count);
      }
    } catch (_) {}
  }

  Future<void> _checkUndismissedCashReceipts() async {
    final p = widget.profile;
    if (p == null || !mounted) return;
    try {
      final list = await EarnziService.instance.fetchMyEarnings();
      if (!mounted) return;
      final changed = await CashReceiptCoordinator.showPendingCashReceipts(
        context: context,
        earnings: list,
      );
      if (changed && mounted) {
        _refreshActionableCount();
        widget.onProfileChanged();
      }
    } catch (_) {}
  }

  bool _isPaymentNotif(String? type) {
    return type == 'payment_received' ||
        type == 'earning_pending' ||
        type == 'payment_issue_resolved' ||
        type == 'time_confirmation' ||
        type == 'time_disputed';
  }

  bool _isTrustCelebrationNotif(String? type) {
    return type == 'tier_upgrade' || type == 'streak_milestone';
  }

  Future<void> _loadNotifications() async {
    final list = await EarnziService.instance.fetchNotifications();
    if (mounted) setState(() => _notifications = list);
  }

  Future<void> _handleNotificationTap(NotificationTapPayload tap) async {
    if (!mounted) return;
    if (tap.isChat) {
      setState(() => _index = 1);
      await _openChatByApplicationId(tap.applicationId!);
      return;
    }
    setState(() {
      if (_isTrustCelebrationNotif(tap.type)) {
        _index = 3;
      } else {
        _index = _isPaymentNotif(tap.type) ? 2 : 1;
      }
    });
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
        if (notif.type == 'shift_message' &&
            notif.applicationId != null &&
            notif.applicationId!.isNotEmpty) {
          setState(() => _index = 1);
          _openChatByApplicationId(notif.applicationId!);
          return;
        }
        setState(() {
          if (_isTrustCelebrationNotif(notif.type)) {
            _index = 3;
          } else {
            _index = _isPaymentNotif(notif.type) ? 2 : 1;
          }
        });
      },
    );
  }

  Future<void> _resumePendingShiftIfNeeded() async {
    final p = widget.profile;
    if (p == null || !p.onboardingCompleted || _checkingPending) return;
    _checkingPending = true;
    try {
      final pending = await PendingShiftService.instance.consumePendingShift();
      if (pending.shiftId == null || pending.shiftId!.isEmpty) return;

      final shift = pending.cachedShift ??
          await EarnziService.instance.fetchShiftById(pending.shiftId!);
      if (shift == null || !mounted) return;

      bool alreadyApplied = false;
      try {
        final myApps = await EarnziService.instance.fetchMyApplications();
        alreadyApplied = myApps.any((a) => a.shiftId == shift.id);
      } catch (_) {}
      if (!mounted) return;

      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        final didApply = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => ShiftDetailScreen(
              shift: shift,
              alreadyApplied: alreadyApplied,
            ),
          ),
        );
        if (didApply == true && mounted) {
          _refreshActionableCount();
          widget.onProfileChanged();
        }
      });
    } finally {
      _checkingPending = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final pages = [
      ExploreScreen(
        profile: p,
        onOpenProfile: () => setState(() => _index = 3),
        onProfileChanged: () {
          _refreshActionableCount();
          widget.onProfileChanged();
        },
        onOpenAuth: widget.onOpenAuth,
        onAuthenticated: widget.onAuthenticated,
        unreadNotifications: _unreadCount,
        onOpenNotifications: p != null ? _openNotificationsSheet : null,
      ),
      p != null
          ? MyShiftsScreen(
              profile: p,
              onProfileChanged: () {
                _refreshActionableCount();
                widget.onProfileChanged();
              },
              unreadNotifications: _unreadCount,
              onOpenNotifications: _openNotificationsSheet,
              onFindShifts: () => setState(() => _index = 0),
            )
          : _GuestTabPrompt(
              icon: Icons.calendar_today_rounded,
              title: 'Track Your Upcoming Shifts',
              subtitle:
                  'Sign in in under 30 seconds to apply for shifts and see accepted bookings here.',
              onOpenAuth: widget.onOpenAuth,
              onAuthenticated: widget.onAuthenticated,
              onBackToExplore: () => setState(() => _index = 0),
            ),
      p != null
          ? EarningsScreen(
              profile: p,
              onProfileChanged: widget.onProfileChanged,
              unreadNotifications: _unreadCount,
              onOpenNotifications: _openNotificationsSheet,
              onBrowseShifts: () => setState(() => _index = 0),
            )
          : _GuestTabPrompt(
              icon: Icons.payments_rounded,
              title: 'Track Your Part-Time Earnings',
              subtitle:
                  'Sign in to track completed shifts and payouts paid to you by employers.',
              onOpenAuth: widget.onOpenAuth,
              onAuthenticated: widget.onAuthenticated,
              onBackToExplore: () => setState(() => _index = 0),
            ),
      p != null
          ? WorkerProfileScreen(
              profile: p,
              onProfileChanged: widget.onProfileChanged,
              onSignOut: widget.onSignOut,
              onSwitchDemoRole: widget.onSwitchDemoRole,
              unreadNotifications: _unreadCount,
              onOpenNotifications: _openNotificationsSheet,
            )
          : _GuestTabPrompt(
              icon: Icons.person_rounded,
              title: 'Create Your Skill Profile',
              subtitle:
                  'No CV needed! Pick your Home Town and 1–8 Skill Tags in under 60 seconds.',
              onOpenAuth: widget.onOpenAuth,
              onAuthenticated: widget.onAuthenticated,
              onBackToExplore: () => setState(() => _index = 0),
            ),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Ez.surface,
          border: Border(top: BorderSide(color: Ez.border)),
        ),
        child: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: (i) {
            HapticFeedback.selectionClick();
            setState(() => _index = i);
            if (i == 1) _refreshActionableCount();
          },
          backgroundColor: Ez.surface,
          indicatorColor: Ez.blueTint,
          surfaceTintColor: Colors.transparent,
          height: 68,
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.explore_outlined),
              selectedIcon: Icon(Icons.explore_rounded, color: Ez.blue),
              label: 'Explore',
            ),
            NavigationDestination(
              icon: _ActionBadgeIcon(
                icon: Icons.calendar_today_outlined,
                count: _actionableShiftsCount,
              ),
              selectedIcon: _ActionBadgeIcon(
                icon: Icons.calendar_today_rounded,
                count: _actionableShiftsCount,
                color: Ez.blue,
              ),
              label: 'My Shifts',
            ),
            const NavigationDestination(
              icon: Icon(Icons.payments_outlined),
              selectedIcon: Icon(Icons.payments_rounded, color: Ez.blue),
              label: 'Earnings',
            ),
            const NavigationDestination(
              icon: Icon(Icons.person_outline_rounded),
              selectedIcon: Icon(Icons.person_rounded, color: Ez.blue),
              label: 'Profile',
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionBadgeIcon extends StatelessWidget {
  final IconData icon;
  final int count;
  final Color? color;

  const _ActionBadgeIcon({
    required this.icon,
    required this.count,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Badge(
      isLabelVisible: count > 0,
      backgroundColor: Ez.rose,
      textColor: Colors.white,
      offset: const Offset(6, -5),
      label: Text(
        count > 9 ? '9+' : '$count',
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800),
      ),
      child: Icon(icon, color: color),
    );
  }
}

class _GuestTabPrompt extends StatefulWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final void Function({bool signUp}) onOpenAuth;
  final ValueChanged<UserProfile> onAuthenticated;
  final VoidCallback onBackToExplore;

  const _GuestTabPrompt({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onOpenAuth,
    required this.onAuthenticated,
    required this.onBackToExplore,
  });

  @override
  State<_GuestTabPrompt> createState() => _GuestTabPromptState();
}

class _GuestTabPromptState extends State<_GuestTabPrompt> {
  bool _googleLoading = false;

  Future<void> _googleSignIn() async {
    setState(() => _googleLoading = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AuthScreen.pendingOAuthRoleKey, 'worker');
      final demo = await EarnziService.instance.signInWithGoogle();
      if (demo != null && mounted) widget.onAuthenticated(demo);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: Ez.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _googleLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Ez.bg,
      appBar: AppBar(
        title: const EarnziLogo(iconSize: 28, fontSize: 18),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Ez.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Ez.border),
                boxShadow: Ez.e1,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: Ez.blueTint,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Icon(
                        widget.icon,
                        size: 30,
                        color: Ez.blue,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    style: EzText.title,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    widget.subtitle,
                    textAlign: TextAlign.center,
                    style: EzText.body.copyWith(color: Ez.ink2),
                  ),
                  const SizedBox(height: 20),
                  GoogleSignInButton(
                    onPressed: _googleSignIn,
                    loading: _googleLoading,
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 48,
                    child: FilledButton.icon(
                      onPressed: _googleLoading
                          ? null
                          : () => widget.onOpenAuth(signUp: true),
                      icon: const Icon(Icons.email_outlined, size: 18),
                      label: const Text('Sign up with Email'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _googleLoading
                        ? null
                        : () => widget.onOpenAuth(signUp: false),
                    child: const Text('Already have an account? Sign In'),
                  ),
                  TextButton(
                    onPressed: widget.onBackToExplore,
                    style: TextButton.styleFrom(foregroundColor: Ez.ink2),
                    child: const Text('Continue browsing shifts'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
