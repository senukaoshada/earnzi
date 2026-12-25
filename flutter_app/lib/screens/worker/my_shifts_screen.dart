import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/application_model.dart';
import '../../models/shift_invite_model.dart';
import '../../models/standby_alert_model.dart';
import '../../models/user_profile.dart';
import '../../services/map_launcher_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/phase2_worker_cards.dart';
import '../../widgets/shift_chat_sheet.dart';
import '../../widgets/shift_summary_sheet.dart';
import '../../widgets/trust_badges.dart';

class MyShiftsScreen extends StatefulWidget {
  final UserProfile profile;
  final VoidCallback? onProfileChanged;
  final int unreadNotifications;
  final VoidCallback? onOpenNotifications;

  const MyShiftsScreen({
    super.key,
    required this.profile,
    this.onProfileChanged,
    this.unreadNotifications = 0,
    this.onOpenNotifications,
  });

  @override
  State<MyShiftsScreen> createState() => _MyShiftsScreenState();
}

class _MyShiftsScreenState extends State<MyShiftsScreen> {
  List<ApplicationModel> _apps = [];
  List<ShiftInviteModel> _invites = [];
  List<StandbyAlertModel> _standbyAlerts = [];
  String _filterTab = 'all'; // 'all', 'today', 'upcoming', 'completed'
  bool _loading = true;
  final Set<String> _busyAppIds = {};
  RealtimeChannel? _appsChannel;
  RealtimeChannel? _earningsChannel;
  RealtimeChannel? _invitesChannel;
  RealtimeChannel? _standbyChannel;

  @override
  void initState() {
    super.initState();
    _load();
    _appsChannel = EarnziService.instance.subscribeToApplicationsRealtime(
      workerId: widget.profile.id,
      onChanged: _loadSilent,
    );
    _earningsChannel = EarnziService.instance.subscribeToEarningsRealtime(
      workerId: widget.profile.id,
      onChanged: _loadSilent,
    );
    _invitesChannel = EarnziService.instance.subscribeToShiftInvitesRealtime(
      widget.profile.id,
      _loadSilent,
    );
    _standbyChannel = EarnziService.instance.subscribeToStandbyAlertsRealtime(
      widget.profile.id,
      _loadSilent,
    );
  }

  @override
  void dispose() {
    EarnziService.instance.unsubscribeChannel(_appsChannel);
    EarnziService.instance.unsubscribeChannel(_earningsChannel);
    EarnziService.instance.unsubscribeChannel(_invitesChannel);
    EarnziService.instance.unsubscribeChannel(_standbyChannel);
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    await _loadSilent();
  }

  Future<void> _loadSilent() async {
    try {
      final results = await Future.wait([
        EarnziService.instance.fetchMyApplications(),
        EarnziService.instance.fetchMyShiftInvites(),
        EarnziService.instance.fetchMyStandbyAlerts(),
      ]);
      if (!mounted) return;
      setState(() {
        _apps = results[0] as List<ApplicationModel>;
        _invites = results[1] as List<ShiftInviteModel>;
        _standbyAlerts = results[2] as List<StandbyAlertModel>;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _confirmAttendance(ApplicationModel app) async {
    setState(() => _busyAppIds.add(app.id));
    try {
      await EarnziService.instance.workerConfirmAttendance(app.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Attendance confirmed! The employer has been notified.',
          ),
          backgroundColor: AppColors.emerald,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadSilent();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(app.id));
    }
  }

  Future<void> _markHeadingToWorkplace(ApplicationModel app) async {
    setState(() => _busyAppIds.add(app.id));
    try {
      await EarnziService.instance.workerMarkHeadingToWorkplace(app.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Status updated to En Route! The employer has been notified.',
          ),
          backgroundColor: AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadSilent();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(app.id));
    }
  }

  Future<void> _respondInvite(ShiftInviteModel invite, bool accept) async {
    setState(() => _busyAppIds.add(invite.id));
    try {
      await EarnziService.instance.workerRespondShiftInvite(
        invite.id,
        accept: accept,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            accept
                ? 'Private shift invite accepted! Your slot is confirmed.'
                : 'Shift invitation declined.',
          ),
          backgroundColor: accept ? AppColors.emerald : AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadSilent();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(invite.id));
    }
  }

  Future<void> _respondStandby(StandbyAlertModel alert) async {
    setState(() => _busyAppIds.add(alert.id));
    try {
      final res =
          await EarnziService.instance.workerRespondStandbyShift(alert.shiftId);
      if (!mounted) return;
      final instant = res['instant_accepted'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            instant
                ? '⚡ Urgent Standby Shift confirmed immediately!'
                : 'Response sent! You are at the top of the employer\'s Urgent Standby list for 1-tap approval.',
          ),
          backgroundColor: instant ? AppColors.emerald : AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadSilent();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(alert.id));
    }
  }

  Future<void> _requestCheckIn(ApplicationModel app) async {
    setState(() => _busyAppIds.add(app.id));
    try {
      await EarnziService.instance.workerRequestCheckIn(app.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Check-in requested! Waiting for employer confirmation.',
          ),
          backgroundColor: AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadSilent();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(app.id));
    }
  }

  Future<void> _requestCheckOut(ApplicationModel app) async {
    setState(() => _busyAppIds.add(app.id));
    try {
      await EarnziService.instance.workerRequestCheckOut(app.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Check-out requested! Waiting for employer confirmation.',
          ),
          backgroundColor: AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadSilent();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(app.id));
    }
  }

  Future<void> _promptCancelOrWithdraw(ApplicationModel app) async {
    final isPending = app.isPending;
    final isLate = !isPending && (app.shift?.isWithin12HoursOfStart == true);
    final title = isPending ? 'Withdraw Application?' : 'Cancel Booked Shift?';
    final String body;
    if (isPending) {
      body =
          'Withdraw your pending application for "${app.shift?.title ?? 'this shift'}"?\n\nWithdrawing a pending application carries ZERO Reliability or Streak penalty.';
    } else if (isLate) {
      body =
          'This shift starts in LESS than 12 hours.\n\nCancelling an accepted booking within 12 hours of start counts as a Late Cancellation (affects Reliability Score & resets your On-Time Streak) and immediately reopens your slot for backup workers.';
    } else {
      body =
          'Cancel your booking for "${app.shift?.title ?? 'this shift'}"?\n\nBecause you are cancelling 12+ hours before shift start, there is ZERO penalty to your Reliability Score or Streak. Your slot will automatically reopen for another worker.';
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Row(
          children: [
            Icon(
              isLate ? Icons.warning_amber_rounded : Icons.event_busy_rounded,
              color: isLate ? AppColors.danger : AppColors.primaryDark,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          body,
          style: const TextStyle(fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: isLate ? AppColors.danger : AppColors.primaryDark,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isPending ? 'Withdraw' : 'Confirm Cancel'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _busyAppIds.add(app.id));
    try {
      final res = await EarnziService.instance.workerCancelBooking(app.id);
      if (!mounted) return;
      final serverLate = res['is_late_cancel'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isPending
                ? 'Application withdrawn (zero penalty).'
                : (serverLate
                    ? 'Booking cancelled (<12h late cancel recorded). Slot reopened.'
                    : 'Booking cancelled 12h+ ahead (zero penalty). Slot reopened.'),
          ),
          backgroundColor: serverLate ? AppColors.danger : AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
        ),
      );
      widget.onProfileChanged?.call();
      await _loadSilent();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(app.id));
    }
  }

  void _openChat(ApplicationModel app) {
    final s = app.shift;
    if (s == null) return;
    showShiftChatSheet(
      context: context,
      shiftId: app.shiftId,
      applicationId: app.id,
      peerId: s.employerId,
      peerName: s.employerName,
      shiftTitle: s.title,
    );
  }

  void _rateEmployerDialog(ApplicationModel app) {
    int stars = 5;
    final commentCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Rate Employer'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(5, (i) {
                  return IconButton(
                    icon: Icon(
                      i < stars ? Icons.star_rounded : Icons.star_border_rounded,
                      color: AppColors.starGold,
                      size: 32,
                    ),
                    onPressed: () => setS(() => stars = i + 1),
                  );
                }),
              ),
              TextField(
                controller: commentCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  hintText: 'How was the shift & payment?',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                Navigator.pop(ctx);
                if (app.shift != null) {
                  await EarnziService.instance.submitReview(
                    shiftId: app.shiftId,
                    revieweeId: app.shift!.employerId,
                    rating: stars,
                    comment: commentCtrl.text,
                  );
                }
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Thanks for rating!'),
                      backgroundColor: AppColors.primaryDark,
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
              },
              child: const Text('Submit'),
            ),
          ],
        ),
      ),
    ).whenComplete(() {
      Future<void>.delayed(
        const Duration(milliseconds: 350),
        commentCtrl.dispose,
      );
    });
  }

  Color _badgeBg(ApplicationModel app) {
    if (app.isAbsent || app.status == 'rejected' || app.isLateCancel) {
      return AppColors.dangerSoft;
    }
    if (app.isCancelled || app.isWithdrawn) return AppColors.background;
    if (app.isCompleted || app.isCheckedIn) return AppColors.emeraldSoft;
    if (app.isCheckInPending || app.isCheckOutPending || app.isPending) {
      return AppColors.urgentBg;
    }
    return AppColors.primarySoft;
  }

  Color _badgeFg(ApplicationModel app) {
    if (app.isAbsent || app.status == 'rejected' || app.isLateCancel) {
      return AppColors.danger;
    }
    if (app.isCancelled || app.isWithdrawn) return AppColors.textSecondary;
    if (app.isCompleted || app.isCheckedIn) return const Color(0xFF047857);
    if (app.isCheckInPending || app.isCheckOutPending || app.isPending) {
      return AppColors.urgentText;
    }
    return AppColors.primaryDark;
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final actionApps = _apps
        .where((a) =>
            a.needsAttendanceConfirmation || a.canMarkHeadingToWorkplace)
        .toList();

    bool isTodayApp(ApplicationModel a) {
      final d = a.shift?.shiftDate;
      if (d == null) return false;
      return d.year == today.year &&
          d.month == today.month &&
          d.day == today.day;
    }

    final todayCount = _apps.where((a) => isTodayApp(a) && !a.isCompleted).length;
    final upcomingCount = _apps
        .where((a) => (a.isBooked || a.isPending) && !a.isCompleted)
        .length;
    final completedCount = _apps.where((a) => a.isCompleted).length;

    final filteredApps = _apps.where((a) {
      if (_filterTab == 'today') return isTodayApp(a);
      if (_filterTab == 'upcoming') {
        return a.isBooked || a.isPending;
      }
      if (_filterTab == 'completed') return a.isCompleted;
      return true;
    }).toList();

    final hasAnything = _apps.isNotEmpty ||
        _invites.isNotEmpty ||
        _standbyAlerts.isNotEmpty;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('My Shifts'),
        actions: [
          if (widget.onOpenNotifications != null)
            NotificationBellButton(
              unreadCount: widget.unreadNotifications,
              onTap: widget.onOpenNotifications!,
            ),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.primary,
        onRefresh: _load,
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.primary),
              )
            : !hasAnything
                ? ListView(
                    children: const [
                      SizedBox(height: 120),
                      Icon(
                        Icons.calendar_today_outlined,
                        size: 48,
                        color: AppColors.textMuted,
                      ),
                      SizedBox(height: 12),
                      Center(
                        child: Text(
                          'No shifts applied yet',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      SizedBox(height: 6),
                      Center(
                        child: Text(
                          'Explore shifts and tap Apply to get started!',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      ),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      // Clean Filter Pills (All / Today / Upcoming / Completed)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _ShiftFilterPill(
                              label: 'All (${_apps.length})',
                              selected: _filterTab == 'all',
                              onTap: () => setState(() => _filterTab = 'all'),
                            ),
                            const SizedBox(width: 8),
                            _ShiftFilterPill(
                              label: 'Today ($todayCount)',
                              selected: _filterTab == 'today',
                              onTap: () => setState(() => _filterTab = 'today'),
                            ),
                            const SizedBox(width: 8),
                            _ShiftFilterPill(
                              label: 'Upcoming ($upcomingCount)',
                              selected: _filterTab == 'upcoming',
                              onTap: () =>
                                  setState(() => _filterTab = 'upcoming'),
                            ),
                            const SizedBox(width: 8),
                            _ShiftFilterPill(
                              label: 'Completed ($completedCount)',
                              selected: _filterTab == 'completed',
                              onTap: () =>
                                  setState(() => _filterTab = 'completed'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // T-3h Confirm Attendance & T-1h Heading to Workplace Action Cards
                      for (final app in actionApps)
                        AttendanceActionCard(
                          app: app,
                          busy: _busyAppIds.contains(app.id),
                          onConfirm: () => _confirmAttendance(app),
                          onUnableToAttend: () => _promptCancelOrWithdraw(app),
                          onHeadingToWorkplace: () =>
                              _markHeadingToWorkplace(app),
                        ),

                      // Private Favorite Crew Invitations (1-Tap Accept / Decline)
                      for (final inv in _invites)
                        PrivateShiftInviteCard(
                          invite: inv,
                          busy: _busyAppIds.contains(inv.id),
                          onAccept: () => _respondInvite(inv, true),
                          onDecline: () => _respondInvite(inv, false),
                        ),

                      // Active Urgent Standby Shift Alerts
                      for (final alert in _standbyAlerts)
                        UrgentStandbyAlertCard(
                          alert: alert,
                          busy: _busyAppIds.contains(alert.id),
                          onRespond: () => _respondStandby(alert),
                        ),

                      // Shift Booking Cards
                      for (final app in filteredApps) ...[
                        _buildShiftCard(app),
                        const SizedBox(height: 12),
                      ],
                    ],
                  ),
      ),
    );
  }

  Widget _buildShiftCard(ApplicationModel app) {
    final s = app.shift;
    final busy = _busyAppIds.contains(app.id);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: app.isCheckedIn
              ? AppColors.emerald
              : (app.isCheckInPending || app.isCheckOutPending
                  ? AppColors.amber
                  : AppColors.border),
          width: (app.isCheckedIn || app.isCheckInPending || app.isCheckOutPending)
              ? 1.4
              : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (s != null)
            Text(
              s.category.toUpperCase(),
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.textMuted,
                letterSpacing: 0.5,
              ),
            ),
          const SizedBox(height: 3),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  s?.title ?? 'Shift',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                app.earning != null
                    ? Formatters.lkr(app.earning!.calculatedAmount)
                    : (s != null
                        ? Formatters.lkr(
                            s.payAmount +
                                (app.isStandbyReplacement
                                    ? app.surgeBonusAmount
                                    : 0),
                          )
                        : ''),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primaryDark,
                ),
              ),
            ],
          ),
          if (s != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${s.venueName} • ${Formatters.shortDate(s.shiftDate)} (${s.startTime} - ${s.endTime})',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
                if (s.workMode == 'physical') ...[
                  const SizedBox(width: 6),
                  InkWell(
                    onTap: () =>
                        MapLauncherService.openShiftDirections(context, s),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primarySoft,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.primaryBorder),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.directions_rounded,
                            size: 13.5,
                            color: AppColors.primaryDark,
                          ),
                          SizedBox(width: 3),
                          Text(
                            'Maps',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryDark,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
          const SizedBox(height: 10),

          // Status Pill
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _badgeBg(app),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  app.displayStatusLabel,
                  style: TextStyle(
                    color: _badgeFg(app),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (app.autoBooked) const InstantBookBadge(compact: true),
              if (app.isNotStarted && app.isEnRoute)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.primaryBorder),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.directions_walk_rounded,
                        size: 13,
                        color: AppColors.primaryDark,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'En Route',
                        style: TextStyle(
                          color: AppColors.primaryDark,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              if (app.hasSurgeBonus)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.emeraldSoft,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Text(
                    '+${Formatters.lkr(app.surgeBonusAmount)} Surge Bonus',
                    style: const TextStyle(
                      color: Color(0xFF047857),
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              if (app.isLateArrival)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.amberSoft,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: const Text(
                    'Late Arrival',
                    style: TextStyle(
                      color: AppColors.urgentText,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              if (app.hasAnyManualEntry)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.amberSoft,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: const Text(
                    'Employer-entered',
                    style: TextStyle(
                      color: AppColors.urgentText,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              if (app.isCompleted && app.earning != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: app.earning!.isPaid
                        ? AppColors.emeraldSoft
                        : (app.earning!.isIssueReported
                            ? AppColors.dangerSoft
                            : AppColors.amberSoft),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    app.earning!.isPaid
                        ? 'Paid • ${app.earning!.paymentMethodLabel}'
                        : app.earning!.statusLabel,
                    style: TextStyle(
                      color: app.earning!.isPaid
                          ? const Color(0xFF047857)
                          : (app.earning!.isIssueReported
                              ? AppColors.danger
                              : AppColors.urgentText),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),

          // Live Attendance Details Box (Accepted / Completed / Absent)
          if (app.isNotStarted && app.isEnRoute) ...[
            const SizedBox(height: 12),
            const _InfoBox(
              icon: Icons.directions_walk_rounded,
              accent: AppColors.primaryDark,
              bg: AppColors.primarySoft,
              title: 'Status: En Route',
              subtitle:
                  'Employer has been notified that you are heading to the workplace. Tap Check In when you arrive.',
            ),
          ] else if (app.isCheckInPending) ...[
            const SizedBox(height: 12),
            _InfoBox(
              icon: Icons.hourglass_top_rounded,
              accent: AppColors.urgentText,
              bg: AppColors.amberSoft,
              title:
                  'Check-in Requested: ${app.checkInAt != null ? Formatters.clockTime(app.checkInAt!) : 'Just now'}',
              subtitle:
                  'Waiting for ${s?.employerName ?? 'employer'} to confirm your arrival${s?.venueName.isNotEmpty == true ? ' at ${s!.venueName}' : ''}.',
            ),
          ] else if (app.isCheckedIn) ...[
            const SizedBox(height: 12),
            _InfoBox(
              icon: Icons.check_circle_rounded,
              accent: const Color(0xFF047857),
              bg: AppColors.emeraldSoft,
              title:
                  'Checked In: ${app.checkInAt != null ? Formatters.clockTime(app.checkInAt!) : 'Confirmed'}',
              subtitle:
                  'Your shift is active. Tap Check Out when your shift ends.',
            ),
          ] else if (app.isCheckOutPending) ...[
            const SizedBox(height: 12),
            _InfoBox(
              icon: Icons.hourglass_bottom_rounded,
              accent: AppColors.urgentText,
              bg: AppColors.amberSoft,
              title:
                  'Check-out Requested: ${app.checkOutAt != null ? Formatters.clockTime(app.checkOutAt!) : 'Just now'}',
              subtitle:
                  'Check-in: ${app.checkInAt != null ? Formatters.clockTime(app.checkInAt!) : '—'} • Waiting for employer confirmation.',
            ),
          ] else if (app.isCompleted) ...[
            const SizedBox(height: 12),
            _InfoBox(
              icon: Icons.verified_rounded,
              accent: const Color(0xFF047857),
              bg: AppColors.emeraldSoft,
              title: 'Total Worked: ${app.workedDurationLabel}',
              subtitle:
                  'Check-in: ${app.checkInAt != null ? Formatters.clockTime(app.checkInAt!) : '—'}  •  Check-out: ${app.checkOutAt != null ? Formatters.clockTime(app.checkOutAt!) : '—'}',
            ),
          ] else if (app.isAbsent) ...[
            const SizedBox(height: 12),
            const _InfoBox(
              icon: Icons.person_off_rounded,
              accent: AppColors.danger,
              bg: AppColors.dangerSoft,
              title: 'Marked as Absent',
              subtitle:
                  'The employer marked this booking as absent and reopened the shift slot.',
            ),
          ],

          const SizedBox(height: 14),

          // Action Controls
          if (app.isNotStarted) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: s == null ? null : () => _openChat(app),
                    icon: const Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 16,
                      color: AppColors.primaryDark,
                    ),
                    label: const Text('Chat'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: busy ? null : () => _requestCheckIn(app),
                    icon: busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.login_rounded, size: 18),
                    label: const Text('Check In'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: busy ? null : () => _promptCancelOrWithdraw(app),
                style: TextButton.styleFrom(
                  foregroundColor: (s?.isWithin12HoursOfStart == true)
                      ? AppColors.danger
                      : AppColors.textSecondary,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.cancel_outlined, size: 14),
                label: Text(
                  (s?.isWithin12HoursOfStart == true)
                      ? 'Cancel Booking (<12h penalty)'
                      : 'Cancel Booking (Free 12h+)',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ] else if (app.isCheckInPending) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: s == null ? null : () => _openChat(app),
                    icon: const Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 16,
                      color: AppColors.primaryDark,
                    ),
                    label: const Text('Chat'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: null,
                    icon: const Icon(Icons.lock_outline_rounded, size: 17),
                    label: const Text('Check Out'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Align(
              alignment: Alignment.centerRight,
              child: Text(
                'Available after check-in confirmation',
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textMuted,
                ),
              ),
            ),
          ] else if (app.isCheckedIn) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: s == null ? null : () => _openChat(app),
                    icon: const Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 16,
                      color: AppColors.primaryDark,
                    ),
                    label: const Text('Chat'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: busy ? null : () => _requestCheckOut(app),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryDark,
                    ),
                    icon: busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.logout_rounded, size: 18),
                    label: const Text('Check Out'),
                  ),
                ),
              ],
            ),
          ] else if (app.isCheckOutPending) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: s == null ? null : () => _openChat(app),
                    icon: const Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 16,
                      color: AppColors.primaryDark,
                    ),
                    label: const Text('Chat'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: OutlinedButton(
                    onPressed: null,
                    child: const Text('Awaiting Confirmation...'),
                  ),
                ),
              ],
            ),
          ] else if (app.isCompleted) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _rateEmployerDialog(app),
                    icon: const Icon(
                      Icons.star_outline_rounded,
                      size: 16,
                      color: AppColors.starGold,
                    ),
                    label: const Text('Rate'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: () => showShiftSummarySheet(
                      context: context,
                      application: app,
                      shift: s,
                      onRateEmployer: () => _rateEmployerDialog(app),
                    ),
                    icon: const Icon(Icons.receipt_long_rounded, size: 17),
                    label: const Text('Shift Summary'),
                  ),
                ),
              ],
            ),
          ] else if (app.isPending) ...[
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: s == null ? null : () => _openChat(app),
                    icon: const Icon(
                      Icons.chat_bubble_outline_rounded,
                      size: 16,
                      color: AppColors.primaryDark,
                    ),
                    label: const Text('Chat'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : () => _promptCancelOrWithdraw(app),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.textSecondary,
                    ),
                    icon: const Icon(Icons.undo_rounded, size: 16),
                    label: const Text('Withdraw'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ShiftFilterPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ShiftFilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : AppColors.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _InfoBox extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final Color bg;
  final String title;
  final String subtitle;

  const _InfoBox({
    required this.icon,
    required this.accent,
    required this.bg,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: accent),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
