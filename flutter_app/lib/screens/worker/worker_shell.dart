import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/notification_model.dart';
import '../../models/user_profile.dart';
import '../../services/notification_service.dart';
import '../../services/pending_shift_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/cash_receipt_dialog.dart';
import '../../widgets/earnzi_logo.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/quick_signup_sheet.dart';
import 'earnings_screen.dart';
import 'explore_screen.dart';
import 'my_shifts_screen.dart';
import 'shift_detail_screen.dart';
import 'worker_profile_screen.dart';

/// Worker Bottom Nav Shell supporting Guest Browsing First & Realtime Notifications:
/// Explore | My Shifts | Earnings | Profile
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
  List<AppNotification> _notifications = [];
  RealtimeChannel? _notifChannel;
  RealtimeChannel? _earningsChannel;
  StreamSubscription<({String title, String body})>? _fcmSub;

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
    _fcmSub?.cancel();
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
      _notifChannel = null;
      _earningsChannel = null;
      _notifications = [];
      CashReceiptCoordinator.resetSession();
      _setupNotifications();
    }
  }

  void _setupNotifications() {
    final p = widget.profile;
    if (p == null) return;
    _loadNotifications();
    _checkUndismissedCashReceipts();
    _notifChannel = EarnziService.instance.subscribeToNotificationsRealtime(
      p.id,
      (notif) {
        if (!mounted) return;
        setState(() {
          _notifications = [notif, ..._notifications];
        });
        _showLiveBanner(notif.title, notif.body, type: notif.type);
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
        _checkUndismissedCashReceipts();
        widget.onProfileChanged();
      },
    );
    _fcmSub ??= NotificationService.instance.foregroundMessages.listen((msg) {
      if (!mounted) return;
      _showLiveBanner(msg.title, msg.body);
    });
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
        widget.onProfileChanged();
      }
    } catch (_) {}
  }

  bool _isPaymentNotif(String? type) {
    return type == 'payment_received' ||
        type == 'earning_pending' ||
        type == 'payment_issue_resolved';
  }

  bool _isTrustCelebrationNotif(String? type) {
    return type == 'tier_upgrade' || type == 'streak_milestone';
  }

  Future<void> _loadNotifications() async {
    final list = await EarnziService.instance.fetchNotifications();
    if (mounted) setState(() => _notifications = list);
  }

  void _showLiveBanner(String title, String body, {String? type}) {
    if (!mounted) return;
    final isCelebration = _isTrustCelebrationNotif(type);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            if (isCelebration) ...[
              Icon(
                type == 'tier_upgrade'
                    ? Icons.workspace_premium_rounded
                    : Icons.local_fire_department_rounded,
                color: const Color(0xFFFDE68A),
                size: 24,
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(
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
            ),
          ],
        ),
        backgroundColor:
            isCelebration ? const Color(0xFF047857) : AppColors.primaryDark,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: isCelebration ? 6 : 4),
        action: SnackBarAction(
          label: isCelebration ? 'Profile' : 'View',
          textColor: Colors.white,
          onPressed: () {
            if (mounted) {
              setState(() {
                if (isCelebration) {
                  _index = 3;
                } else {
                  _index = _isPaymentNotif(type) ? 2 : 1;
                }
              });
            }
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
        if (mounted) {
          setState(() {
            if (_isTrustCelebrationNotif(notif.type)) {
              _index = 3;
            } else {
              _index = _isPaymentNotif(notif.type) ? 2 : 1;
            }
          });
        }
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

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ShiftDetailScreen(shift: shift),
          ),
        );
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
        onProfileChanged: widget.onProfileChanged,
        onOpenAuth: widget.onOpenAuth,
        onAuthenticated: widget.onAuthenticated,
      ),
      p != null
          ? MyShiftsScreen(
              profile: p,
              onProfileChanged: widget.onProfileChanged,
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
                  'Sign in to track completed shifts and your total LKR earnings.',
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
              const TextStyle(fontWeight: FontWeight.w700, fontSize: 11.5),
          unselectedLabelStyle:
              const TextStyle(fontWeight: FontWeight.w500, fontSize: 11.5),
          elevation: 0,
          items: [
            const BottomNavigationBarItem(
              icon: Icon(Icons.explore_outlined),
              activeIcon: Icon(Icons.explore_rounded),
              label: 'Explore',
            ),
            BottomNavigationBarItem(
              icon: _BadgedIcon(
                icon: Icons.calendar_today_outlined,
                count: _unreadCount,
              ),
              activeIcon: _BadgedIcon(
                icon: Icons.calendar_today_rounded,
                count: _unreadCount,
              ),
              label: 'My Shifts',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.payments_outlined),
              activeIcon: Icon(Icons.payments_rounded),
              label: 'Earnings',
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

class _BadgedIcon extends StatelessWidget {
  final IconData icon;
  final int count;

  const _BadgedIcon({required this.icon, required this.count});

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
      final demo = await EarnziService.instance.signInWithGoogle();
      if (demo != null && mounted) widget.onAuthenticated(demo);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppColors.danger,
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
      backgroundColor: AppColors.background,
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
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.border),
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
                        color: AppColors.primarySoft,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Icon(
                        widget.icon,
                        size: 30,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    widget.subtitle,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: AppColors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 20),
                  GoogleSignInButton(
                    onPressed: _googleSignIn,
                    loading: _googleLoading,
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 48,
                    child: ElevatedButton.icon(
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
                    child: const Text(
                      'Already have an account? Sign In',
                      style: TextStyle(
                        color: AppColors.primaryDark,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: widget.onBackToExplore,
                    child: const Text(
                      'Continue browsing shifts',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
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
