import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../logic/shift_action_resolver.dart';
import '../../models/application_model.dart';
import '../../models/shift_invite_model.dart';
import '../../models/standby_alert_model.dart';
import '../../models/user_profile.dart';
import '../../services/map_launcher_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/cash_receipt_dialog.dart';
import '../../widgets/ez_components.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/phase2_worker_cards.dart';
import '../../widgets/shift_chat_sheet.dart';
import '../../widgets/shift_stepper.dart';
import '../../widgets/shift_summary_sheet.dart';
import '../../widgets/trust_badges.dart';

class MyShiftsScreen extends StatefulWidget {
  final UserProfile profile;
  final VoidCallback? onProfileChanged;
  final int unreadNotifications;
  final VoidCallback? onOpenNotifications;
  final VoidCallback? onFindShifts;

  const MyShiftsScreen({
    super.key,
    required this.profile,
    this.onProfileChanged,
    this.unreadNotifications = 0,
    this.onOpenNotifications,
    this.onFindShifts,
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

  Future<void> _requestCheckOut(ApplicationModel app, {bool isEarly = false}) async {
    final isRemote = app.shift?.workMode.toLowerCase() == 'online';
    final reasonCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          isEarly
              ? 'Check out early?'
              : (isRemote ? 'Submit completed work?' : 'Confirm Check Out'),
          style: EzText.title,
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isEarly
                  ? 'Let your employer know why you are leaving early. Your worked hours will be submitted for review.'
                  : (isRemote
                      ? 'Confirm you have finished all remote tasks. Your employer will review and approve your shift.'
                      : 'Confirm you are finishing "${app.shift?.title ?? 'this shift'}" now. Your employer will approve your hours next.'),
              style: EzText.body.copyWith(color: Ez.inkSecondary),
            ),
            if (isEarly) ...[
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Reason for early check-out',
                  hintText: 'e.g. Employer dismissed team early',
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isRemote ? 'Submit Work' : 'Confirm Check Out'),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 300), reasonCtrl.dispose);
    if (confirmed != true || !mounted) return;

    setState(() => _busyAppIds.add(app.id));
    try {
      await EarnziService.instance.workerRequestCheckOut(app.id);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isRemote
                ? 'Work submitted! Waiting for employer approval.'
                : 'Check-out requested! Waiting for employer to approve your hours.',
          ),
          backgroundColor: Ez.primaryDeep,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadSilent();
    } catch (e) {
      HapticFeedback.vibrate();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: Ez.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(app.id));
    }
  }

  Future<void> _handlePrimaryAction(
    ApplicationModel app,
    ShiftPrimaryAction action,
  ) async {
    switch (action.type) {
      case ShiftPrimaryActionType.confirmAttendance:
        await _confirmAttendance(app);
        HapticFeedback.mediumImpact();
        break;
      case ShiftPrimaryActionType.headingToWorkplace:
        await _markHeadingToWorkplace(app);
        HapticFeedback.mediumImpact();
        break;
      case ShiftPrimaryActionType.checkIn:
      case ShiftPrimaryActionType.startWork:
        await _requestCheckIn(app);
        HapticFeedback.mediumImpact();
        break;
      case ShiftPrimaryActionType.checkOut:
      case ShiftPrimaryActionType.submitWork:
        await _requestCheckOut(app);
        break;
      case ShiftPrimaryActionType.confirmPayment:
        if (app.earning != null) {
          final changed = await CashReceiptCoordinator.showPendingCashReceipts(
            context: context,
            earnings: [app.earning!],
          );
          if (changed && mounted) {
            HapticFeedback.lightImpact();
            widget.onProfileChanged?.call();
            await _loadSilent();
          }
        }
        break;
      default:
        break;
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
        color: Ez.primary,
        onRefresh: _load,
        child: _loading
            ? const EzShiftSkeletonList(count: 3, showStepperDots: true)
            : !hasAnything
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 36),
                      EzEmptyState(
                        icon: Icons.calendar_today_rounded,
                        headline: 'No shifts booked yet.',
                        subtitle: 'Find one that fits your week.',
                        actionLabel: widget.onFindShifts != null
                            ? 'Find Shifts'
                            : null,
                        onAction: widget.onFindShifts,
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
    final actionState = resolveShiftAction(
      app: app,
      role: ShiftActorRole.worker,
    );
    final isPast = app.isCompleted || app.isAbsent || app.isCancelled || app.isWithdrawn;
    final displayPay = app.earning != null
        ? Formatters.lkr(app.earning!.calculatedAmount)
        : (s != null
            ? Formatters.lkr(
                s.payAmount +
                    (app.isStandbyReplacement ? app.surgeBonusAmount : 0),
              )
            : '');

    return Container(
      padding: const EdgeInsets.all(Ez.s16),
      decoration: BoxDecoration(
        color: Ez.surface,
        borderRadius: BorderRadius.circular(Ez.rCard),
        border: Border.all(
          color: actionState.isException
              ? Ez.danger.withValues(alpha: 0.45)
              : (app.isCheckedIn ? Ez.primary : Ez.divider),
          width: app.isCheckedIn ? 1.4 : 1,
        ),
        boxShadow: isPast ? Ez.e0 : (app.isCheckedIn ? Ez.e2 : Ez.e1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Row: 48dp Category Tile + Title/Venue + Emerald Pay + Overflow Menu
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              EzCategoryTile(
                category: s?.category,
                workMode: s?.workMode,
                size: 48,
              ),
              const SizedBox(width: Ez.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s?.title ?? 'Shift',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: EzText.cardTitle,
                    ),
                    if (s != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${s.venueName} • ${Formatters.shortDate(s.shiftDate)} • ${Formatters.cleanTimeText(s.startTime)}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Ez.inkSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    displayPay,
                    softWrap: false,
                    style: EzText.moneyInline,
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'More shift options',
                    padding: EdgeInsets.zero,
                    icon: const Icon(
                      Icons.more_horiz_rounded,
                      color: Ez.inkSecondary,
                      size: 20,
                    ),
                    onSelected: (val) {
                      if (val == 'maps' && s != null) {
                        MapLauncherService.openShiftDirections(context, s);
                      } else if (val == 'summary') {
                        showShiftSummarySheet(
                          context: context,
                          application: app,
                          shift: s,
                          onRateEmployer: () => _rateEmployerDialog(app),
                        );
                      } else if (val == 'early_checkout') {
                        _requestCheckOut(app, isEarly: true);
                      } else if (val == 'cancel') {
                        _promptCancelOrWithdraw(app);
                      } else if (val == 'rate') {
                        _rateEmployerDialog(app);
                      }
                    },
                    itemBuilder: (_) => [
                      if (s != null && s.workMode == 'physical')
                        const PopupMenuItem(
                          value: 'maps',
                          child: Text('Open in Maps'),
                        ),
                      const PopupMenuItem(
                        value: 'summary',
                        child: Text('Shift Summary'),
                      ),
                      if (app.isCheckedIn)
                        const PopupMenuItem(
                          value: 'early_checkout',
                          child: Text('Check Out early'),
                        ),
                      if (app.isCompleted)
                        const PopupMenuItem(
                          value: 'rate',
                          child: Text('Rate Employer'),
                        ),
                      if (app.isNotStarted || app.isPending)
                        PopupMenuItem(
                          value: 'cancel',
                          child: Text(
                            app.isPending
                                ? 'Withdraw Application'
                                : 'Cancel Booking',
                            style: const TextStyle(color: Ez.danger),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: Ez.s12),

          // Signature 5-Step Shift Path Stepper
          ShiftPathStepper.fromState(actionState),
          const SizedBox(height: Ez.s12),

          // Contextual Hint Line (single source of truth from resolveShiftAction)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: actionState.isException
                  ? Ez.dangerSoft
                  : (actionState.isPaid ? Ez.moneySoft : Ez.canvas),
              borderRadius: BorderRadius.circular(Ez.rControl),
            ),
            child: Row(
              children: [
                Icon(
                  actionState.isException
                      ? Icons.error_outline_rounded
                      : (actionState.isPaid
                          ? Icons.check_circle_rounded
                          : Icons.info_outline_rounded),
                  size: 16,
                  color: actionState.isException
                      ? Ez.danger
                      : (actionState.isPaid ? Ez.money : Ez.primaryDeep),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    actionState.hint,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: actionState.isException
                          ? Ez.danger
                          : (actionState.isPaid ? Ez.money : Ez.ink),
                    ),
                  ),
                ),
              ],
            ),
          ),

          if (app.hasSurgeBonus || app.autoBooked) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (app.autoBooked) const InstantBookBadge(compact: true),
                if (app.hasSurgeBonus)
                  EzUrgentChip(
                    label: '+${Formatters.lkr(app.surgeBonusAmount)} Surge',
                  ),
              ],
            ),
          ],

          const SizedBox(height: Ez.s12),

          // Consistent Action Bar: Chat (left, flex 2) + Primary (right, flex 3)
          ShiftActionBar(
            primaryAction: actionState.primaryAction,
            busy: busy,
            onChat: s == null ? null : () => _openChat(app),
            onPrimary: (act) => _handlePrimaryAction(app, act),
          ),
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
      borderRadius: BorderRadius.circular(Ez.rChip),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? Ez.primary : Ez.surface,
          borderRadius: BorderRadius.circular(Ez.rChip),
          border: Border.all(
            color: selected ? Ez.primary : Ez.divider,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : Ez.ink,
          ),
        ),
      ),
    );
  }
}
