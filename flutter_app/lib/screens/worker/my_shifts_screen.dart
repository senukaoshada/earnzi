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

/// Worker My Shifts Screen following the EarnZI Blueprint:
/// - Filter pills: Active, Upcoming, History
/// - Active leads with the Next Shift gradient hero card + stepper + action bar
/// - History cards: border, no shadow, category tile, weekday date, emerald pay,
///   single status chip ("Paid · Cash"), Rate ONLY when unrated, NO Maps on finished shifts
/// - Absent cards: red left edge, NO blue/green earnings figure, "Dispute" action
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
  Set<String> _reviewedShiftIds = {};
  String _filterTab = 'active'; // 'active', 'upcoming', 'history'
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
        EarnziService.instance.fetchMyReviewedShiftIds(),
      ]);
      if (!mounted) return;
      setState(() {
        _apps = results[0] as List<ApplicationModel>;
        _invites = results[1] as List<ShiftInviteModel>;
        _standbyAlerts = results[2] as List<StandbyAlertModel>;
        _reviewedShiftIds = results[3] as Set<String>;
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
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Attendance confirmed! Employer notified.'),
          backgroundColor: Ez.money,
          behavior: SnackBarBehavior.floating,
        ),
      );
      widget.onProfileChanged?.call();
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

  Future<void> _markHeadingToWorkplace(ApplicationModel app) async {
    setState(() => _busyAppIds.add(app.id));
    try {
      await EarnziService.instance.workerMarkHeadingToWorkplace(app.id);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Status updated to En Route! Employer notified.'),
          backgroundColor: Ez.blue,
          behavior: SnackBarBehavior.floating,
        ),
      );
      widget.onProfileChanged?.call();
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

  Future<void> _respondInvite(ShiftInviteModel invite, bool accept) async {
    setState(() => _busyAppIds.add(invite.id));
    try {
      await EarnziService.instance.workerRespondShiftInvite(
        invite.id,
        accept: accept,
      );
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            accept
                ? 'Private shift invite accepted! Your slot is confirmed.'
                : 'Shift invitation declined.',
          ),
          backgroundColor: accept ? Ez.money : Ez.blue,
          behavior: SnackBarBehavior.floating,
        ),
      );
      widget.onProfileChanged?.call();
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
      if (mounted) setState(() => _busyAppIds.remove(invite.id));
    }
  }

  Future<void> _respondStandby(StandbyAlertModel alert) async {
    setState(() => _busyAppIds.add(alert.id));
    try {
      final res =
          await EarnziService.instance.workerRespondStandbyShift(alert.shiftId);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      final instant = res['instant_accepted'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            instant
                ? 'Urgent Standby Shift confirmed immediately!'
                : 'Response sent! Employer can approve you in 1 tap.',
          ),
          backgroundColor: instant ? Ez.money : Ez.blue,
          behavior: SnackBarBehavior.floating,
        ),
      );
      widget.onProfileChanged?.call();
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
      if (mounted) setState(() => _busyAppIds.remove(alert.id));
    }
  }

  Future<void> _requestCheckIn(ApplicationModel app) async {
    setState(() => _busyAppIds.add(app.id));
    try {
      await EarnziService.instance.workerRequestCheckIn(app.id);
      HapticFeedback.heavyImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Check-in requested! Waiting for employer confirmation.'),
          backgroundColor: Ez.blue,
          behavior: SnackBarBehavior.floating,
        ),
      );
      widget.onProfileChanged?.call();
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

  Future<void> _requestCheckOut(ApplicationModel app, {bool isEarly = false}) async {
    final isRemote = app.shift?.workMode.toLowerCase() == 'online';
    final reasonCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          isEarly
              ? 'Leaving early?'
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
                      ? 'Confirm you have finished all remote tasks. Your employer will review and confirm your shift.'
                      : 'Confirm you are finishing "${app.shift?.title ?? 'this shift'}" now.'),
              style: EzText.body.copyWith(color: Ez.ink2),
            ),
            if (isEarly) ...[
              const SizedBox(height: 12),
              TextField(
                controller: reasonCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Reason for leaving early',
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
      HapticFeedback.heavyImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isRemote
                ? 'Work submitted! Waiting for employer confirmation.'
                : 'Check-out requested! Waiting for employer to confirm hours.',
          ),
          backgroundColor: Ez.blue,
          behavior: SnackBarBehavior.floating,
        ),
      );
      widget.onProfileChanged?.call();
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

  Future<void> _disputeAbsence(ApplicationModel app) async {
    final noteCtrl = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Dispute absence mark', style: EzText.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Explain briefly why you should not have been marked absent for "${app.shift?.title ?? 'this shift'}".',
              style: EzText.body.copyWith(color: Ez.ink2),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              maxLength: 300,
              maxLines: 3,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'e.g. I arrived on time and worked with the floor manager',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Ez.danger),
            onPressed: () => Navigator.pop(ctx, noteCtrl.text.trim()),
            child: const Text('Submit Dispute'),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 300), noteCtrl.dispose);
    if (note == null || note.length < 5 || !mounted) return;

    setState(() => _busyAppIds.add(app.id));
    try {
      await EarnziService.instance.workerDisputeAbsence(app.id, note);
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Dispute submitted. Employer and EarnZI support notified.'),
          backgroundColor: Ez.blue,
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
        break;
      case ShiftPrimaryActionType.headingToWorkplace:
        await _markHeadingToWorkplace(app);
        break;
      case ShiftPrimaryActionType.checkIn:
      case ShiftPrimaryActionType.startWork:
        await _requestCheckIn(app);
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
            HapticFeedback.mediumImpact();
            widget.onProfileChanged?.call();
            await _loadSilent();
          }
        }
        break;
      case ShiftPrimaryActionType.rateEmployer:
        _rateEmployerDialog(app);
        break;
      case ShiftPrimaryActionType.dispute:
        await _disputeAbsence(app);
        break;
      case ShiftPrimaryActionType.findSimilarShifts:
        widget.onFindShifts?.call();
        break;
      default:
        break;
    }
  }

  Future<void> _promptCancelOrWithdraw(ApplicationModel app) async {
    final isPending = app.isPending;
    final isLate = !isPending && (app.shift?.isWithin12HoursOfStart == true);
    final title = isPending ? 'Withdraw Application?' : 'Cancel Booked Shift?';
    final String body = isPending
        ? 'Withdraw your pending application for "${app.shift?.title ?? 'this shift'}"? Zero reliability penalty.'
        : (isLate
            ? 'This shift starts in under 12 hours. Cancelling now counts as a late cancellation and reopens your slot.'
            : 'Cancel your booking for "${app.shift?.title ?? 'this shift'}"? Zero reliability penalty (12+ hours before start).');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(title, style: EzText.title),
        content: Text(body, style: EzText.body.copyWith(color: Ez.ink2)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: isLate ? Ez.danger : Ez.blue,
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
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      final serverLate = res['is_late_cancel'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isPending
                ? 'Application withdrawn (zero penalty).'
                : (serverLate
                    ? 'Booking cancelled (late cancel recorded). Slot reopened.'
                    : 'Booking cancelled (zero penalty). Slot reopened.'),
          ),
          backgroundColor: serverLate ? Ez.danger : Ez.blue,
          behavior: SnackBarBehavior.floating,
        ),
      );
      widget.onProfileChanged?.call();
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text('Rate Employer', style: EzText.title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(5, (i) {
                  return IconButton(
                    icon: Icon(
                      i < stars ? Icons.star_rounded : Icons.star_border_rounded,
                      color: Ez.warning,
                      size: 32,
                    ),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      setS(() => stars = i + 1);
                    },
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
            FilledButton(
              onPressed: () async {
                Navigator.pop(ctx);
                if (app.shift != null) {
                  await EarnziService.instance.submitReview(
                    shiftId: app.shiftId,
                    revieweeId: app.shift!.employerId,
                    rating: stars,
                    comment: commentCtrl.text,
                  );
                  HapticFeedback.mediumImpact();
                }
                if (mounted) {
                  setState(() => _reviewedShiftIds.add(app.shiftId));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Thanks for rating!'),
                      backgroundColor: Ez.money,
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

  bool _isHistoryApp(ApplicationModel a) {
    if (a.isCompleted ||
        a.isAbsent ||
        a.isCancelled ||
        a.isWithdrawn ||
        a.status == 'rejected') {
      return true;
    }
    if (a.shift?.hasEnded == true && a.checkInAt == null && a.earning == null) {
      return true;
    }
    return false;
  }

  bool _isActiveNowApp(ApplicationModel a) {
    if (_isHistoryApp(a)) return false;
    if (a.isCheckedIn || a.isCheckInPending || a.isCheckOutPending) return true;
    if (a.isBooked) {
      final start = a.shift?.startDateTime;
      if (start == null) return true;
      final now = DateTime.now();
      return start.difference(now).inHours <= 24;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final historyApps = _apps.where(_isHistoryApp).toList();
    final liveApps = _apps.where((a) => !_isHistoryApp(a)).toList()
      ..sort((a, b) {
        final ad = a.shift?.startDateTime ?? DateTime(2099);
        final bd = b.shift?.startDateTime ?? DateTime(2099);
        return ad.compareTo(bd);
      });

    final activeApps = liveApps.where(_isActiveNowApp).toList();
    final heroApp = activeApps.isNotEmpty
        ? activeApps.first
        : (liveApps.where((a) => a.isBooked).isNotEmpty
            ? liveApps.firstWhere((a) => a.isBooked)
            : null);
    final secondaryActive = liveApps
        .where((a) => a.id != heroApp?.id && _isActiveNowApp(a))
        .toList();
    final upcomingApps = liveApps.where((a) => a.isBooked || a.isPending).toList();

    final hasAnything =
        _apps.isNotEmpty || _invites.isNotEmpty || _standbyAlerts.isNotEmpty;

    return Scaffold(
      backgroundColor: Ez.bg,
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
        color: Ez.blue,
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
                        headline: 'No shifts booked yet',
                        subtitle: 'Find a shift that fits your schedule.',
                        actionLabel:
                            widget.onFindShifts != null ? 'Find Shifts' : null,
                        onAction: widget.onFindShifts,
                      ),
                    ],
                  )
                : ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                    children: [
                      // 3 Clean Filter Pills: Active, Upcoming, History
                      Row(
                        children: [
                          _ShiftFilterPill(
                            label: 'Active',
                            selected: _filterTab == 'active',
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _filterTab = 'active');
                            },
                          ),
                          const SizedBox(width: 8),
                          _ShiftFilterPill(
                            label: 'Upcoming',
                            selected: _filterTab == 'upcoming',
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _filterTab = 'upcoming');
                            },
                          ),
                          const SizedBox(width: 8),
                          _ShiftFilterPill(
                            label: 'History',
                            selected: _filterTab == 'history',
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _filterTab = 'history');
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Private Crew Invites & Urgent Standby Alerts (shown on Active tab)
                      if (_filterTab == 'active') ...[
                        for (final inv in _invites)
                          PrivateShiftInviteCard(
                            invite: inv,
                            busy: _busyAppIds.contains(inv.id),
                            onAccept: () => _respondInvite(inv, true),
                            onDecline: () => _respondInvite(inv, false),
                          ),
                        for (final alert in _standbyAlerts)
                          UrgentStandbyAlertCard(
                            alert: alert,
                            busy: _busyAppIds.contains(alert.id),
                            onRespond: () => _respondStandby(alert),
                          ),

                        // Next Shift Hero Card
                        if (heroApp != null) ...[
                          _buildHeroShiftCard(heroApp),
                          const SizedBox(height: Ez.s16),
                        ] else if (_invites.isEmpty &&
                            _standbyAlerts.isEmpty) ...[
                          Container(
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: Ez.surface,
                              borderRadius: BorderRadius.circular(Ez.rCard),
                              border: Border.all(color: Ez.border),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  'No active shift right now',
                                  style: EzText.cardTitle,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'When you book a shift, your live progress tracker appears here.',
                                  textAlign: TextAlign.center,
                                  style: EzText.meta,
                                ),
                                if (widget.onFindShifts != null) ...[
                                  const SizedBox(height: 12),
                                  FilledButton(
                                    onPressed: widget.onFindShifts,
                                    child: const Text('Find Shifts'),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: Ez.s24),
                        ],

                        for (final app in secondaryActive) ...[
                          _buildLiveShiftCard(app),
                          const SizedBox(height: Ez.s12),
                        ],

                        if (historyApps.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 8, bottom: 10),
                            child: Row(
                              children: [
                                Text(
                                  'History',
                                  style: EzText.cardTitle,
                                ),
                                const Spacer(),
                                if (historyApps.length > 4)
                                  TextButton(
                                    onPressed: () {
                                      HapticFeedback.selectionClick();
                                      setState(() => _filterTab = 'history');
                                    },
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(0, 36),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                    child: const Text('See all'),
                                  ),
                              ],
                            ),
                          ),
                          for (final app in historyApps.take(5)) ...[
                            _buildHistoryCard(app),
                            const SizedBox(height: Ez.s12),
                          ],
                        ],
                      ] else if (_filterTab == 'upcoming') ...[
                        if (upcomingApps.isEmpty)
                          EzEmptyState(
                            icon: Icons.event_available_rounded,
                            headline: 'No upcoming shifts',
                            subtitle:
                                'Apply to shifts in Explore to build your schedule.',
                            actionLabel: widget.onFindShifts != null
                                ? 'Explore Shifts'
                                : null,
                            onAction: widget.onFindShifts,
                          )
                        else
                          for (final app in upcomingApps) ...[
                            _buildLiveShiftCard(app),
                            const SizedBox(height: Ez.s12),
                          ],
                      ] else ...[
                        if (historyApps.isEmpty)
                          const EzEmptyState(
                            icon: Icons.history_rounded,
                            headline: 'No past shifts yet',
                            subtitle:
                                'Completed, cancelled, and past shifts appear here.',
                          )
                        else
                          for (final app in historyApps) ...[
                            _buildHistoryCard(app),
                            const SizedBox(height: Ez.s12),
                          ],
                      ],
                    ],
                  ),
      ),
    );
  }

  /// Pinned Next Shift Hero Card matching AFTER mockup #3.
  Widget _buildHeroShiftCard(ApplicationModel app) {
    final s = app.shift;
    final busy = _busyAppIds.contains(app.id);
    final isRated = _reviewedShiftIds.contains(app.shiftId);
    final state = resolveShiftAction(
      app: app,
      role: ShiftActorRole.worker,
      isRated: isRated,
    );
    final payText = s != null
        ? Formatters.payWithRule(
            s.payAmount + (app.isStandbyReplacement ? app.surgeBonusAmount : 0),
            s.payRateType,
            hourlyRate: s.hourlyRate,
          )
        : '';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: Ez.hero,
        borderRadius: BorderRadius.circular(Ez.rHero),
        boxShadow: Ez.e2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Ez.glass,
                  borderRadius: BorderRadius.circular(Ez.rPill),
                ),
                child: Text(
                  'NEXT SHIFT',
                  style: EzText.chip.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Spacer(),
              PopupMenuButton<String>(
                tooltip: 'Shift options',
                icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
                onSelected: (val) => _handleOverflow(val, app),
                itemBuilder: (_) => _buildOverflowItems(app),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            s != null
                ? '${s.title}${s.venueName.isNotEmpty ? ' · ${s.venueName}' : ''}'
                : 'Booked Shift',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: EzText.cardTitle.copyWith(color: Colors.white, fontSize: 18),
          ),
          if (s != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(
                  Icons.access_time_rounded,
                  size: 14,
                  color: Colors.white,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    '${Formatters.shortDate(s.shiftDate)} · ${Formatters.cleanTimeText(s.startTime)} – ${Formatters.cleanTimeText(s.endTime)}',
                    style: EzText.meta.copyWith(color: Colors.white),
                  ),
                ),
              ],
            ),
          ],
          if (payText.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              payText,
              style: EzText.title.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontFeatures: EzText.tabular,
              ),
            ),
          ],
          const SizedBox(height: Ez.s16),
          ShiftPathStepper.fromState(state, onGradient: true),
          const SizedBox(height: Ez.s12),
          ShiftHintLine(hint: state.hint, onGradient: true),
          const SizedBox(height: Ez.s16),
          ShiftActionBar(
            primaryAction: state.primaryAction,
            busy: busy,
            onGradient: true,
            onChat: s == null ? null : () => _openChat(app),
            onPrimary: (act) => _handlePrimaryAction(app, act),
          ),
        ],
      ),
    );
  }

  /// Active / Upcoming list card with compact stepper dots + "Step X of 5 · Status".
  Widget _buildLiveShiftCard(ApplicationModel app) {
    final s = app.shift;
    final busy = _busyAppIds.contains(app.id);
    final isRated = _reviewedShiftIds.contains(app.shiftId);
    final state = resolveShiftAction(
      app: app,
      role: ShiftActorRole.worker,
      isRated: isRated,
    );
    final payText = s != null
        ? Formatters.payWithRule(
            s.payAmount + (app.isStandbyReplacement ? app.surgeBonusAmount : 0),
            s.payRateType,
            hourlyRate: s.hourlyRate,
          )
        : '';

    return Container(
      padding: const EdgeInsets.all(Ez.s16),
      decoration: BoxDecoration(
        color: Ez.surface,
        borderRadius: BorderRadius.circular(Ez.rCard),
        border: Border.all(
          color: app.isCheckedIn ? Ez.blue : Ez.border,
          width: app.isCheckedIn ? 1.4 : 1,
        ),
        boxShadow: Ez.e1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              EzCategoryTile(
                category: s?.category,
                workMode: s?.workMode,
                size: 44,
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
                        '${Formatters.weekdayShortDate(s.shiftDate)} · ${Formatters.cleanTimeText(s.startTime)} – ${Formatters.cleanTimeText(s.endTime)}',
                        style: EzText.meta,
                      ),
                    ],
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'More shift options',
                padding: EdgeInsets.zero,
                icon: const Icon(Icons.more_horiz_rounded, color: Ez.ink2, size: 20),
                onSelected: (val) => _handleOverflow(val, app),
                itemBuilder: (_) => _buildOverflowItems(app),
              ),
            ],
          ),
          if (payText.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(payText, style: EzText.moneyInline),
          ],
          const SizedBox(height: Ez.s12),
          ShiftPathStepper.fromState(state, compact: true),
          const SizedBox(height: Ez.s12),
          ShiftHintLine(
            hint: state.hint,
            isException: state.isException,
            isPaid: state.isPaid,
          ),
          const SizedBox(height: Ez.s12),
          ShiftActionBar(
            primaryAction: state.primaryAction,
            busy: busy,
            onChat: s == null ? null : () => _openChat(app),
            onPrimary: (act) => _handlePrimaryAction(app, act),
          ),
        ],
      ),
    );
  }

  /// Calm History card matching AFTER mockup #3:
  /// - Border and NO shadow (Ez.e0)
  /// - Absent: red left edge, NO earnings figure in blue/green, "Absent" chip, "Dispute" button
  /// - Completed: category tile, title, "Fri 25 Dec · 8:00 AM – 4:00 PM", emerald pay,
  ///   ONE status chip ("Paid · Cash"), "Rate" ONLY when unrated, "Summary", NO Maps!
  Widget _buildHistoryCard(ApplicationModel app) {
    final s = app.shift;
    final busy = _busyAppIds.contains(app.id);
    final isRated = _reviewedShiftIds.contains(app.shiftId);

    // Absent card: red left edge, NO earnings figure, Dispute action
    if (app.isAbsent) {
      return Container(
        decoration: BoxDecoration(
          color: Ez.surface,
          borderRadius: BorderRadius.circular(Ez.rCard),
          border: Border.all(color: Ez.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 4, color: Ez.danger),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(Ez.s16),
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
                          Formatters.weekdayShortDate(s.shiftDate),
                          style: EzText.meta,
                        ),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Ez.dangerTint,
                              borderRadius: BorderRadius.circular(Ez.rTile),
                            ),
                            child: Text(
                              app.hasAbsenceDispute
                                  ? 'Absent · Disputed'
                                  : 'Absent',
                              style: EzText.chip.copyWith(
                                color: Ez.danger,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const Spacer(),
                          OutlinedButton(
                            onPressed: (busy || app.hasAbsenceDispute)
                                ? null
                                : () => _disputeAbsence(app),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Ez.danger,
                              side: const BorderSide(color: Ez.danger),
                              minimumSize: const Size(84, 38),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                            ),
                            child: Text(
                              app.hasAbsenceDispute ? 'Disputed' : 'Dispute',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // Cancelled / Withdrawn / Declined card
    if (app.isCancelled || app.isWithdrawn || app.status == 'rejected') {
      final label = app.status == 'rejected' ? 'Declined' : 'Cancelled';
      return Container(
        padding: const EdgeInsets.all(Ez.s16),
        decoration: BoxDecoration(
          color: Ez.surface,
          borderRadius: BorderRadius.circular(Ez.rCard),
          border: Border.all(color: Ez.border),
        ),
        child: Row(
          children: [
            EzCategoryTile(
              category: s?.category,
              workMode: s?.workMode,
              size: 44,
            ),
            const SizedBox(width: Ez.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s?.title ?? 'Shift',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: EzText.cardTitle,
                  ),
                  if (s != null)
                    Text(
                      Formatters.weekdayShortDate(s.shiftDate),
                      style: EzText.meta,
                    ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Ez.bg,
                borderRadius: BorderRadius.circular(Ez.rTile),
              ),
              child: Text(
                label,
                style: EzText.chip.copyWith(color: Ez.ink2),
              ),
            ),
          ],
        ),
      );
    }

    // Expired / Unstarted / Unaccepted past shift (never worked — do NOT render as Completed/Paid)
    if (!app.isCompleted) {
      final label = app.isPending ? 'Expired · Not selected' : 'Expired · Not started';
      return Container(
        padding: const EdgeInsets.all(Ez.s16),
        decoration: BoxDecoration(
          color: Ez.surface,
          borderRadius: BorderRadius.circular(Ez.rCard),
          border: Border.all(color: Ez.border),
        ),
        child: Row(
          children: [
            EzCategoryTile(
              category: s?.category,
              workMode: s?.workMode,
              size: 44,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s?.title ?? 'Shift',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: EzText.cardTitle.copyWith(color: Ez.ink2),
                  ),
                  if (s != null)
                    Text(
                      Formatters.weekdayShortDate(s.shiftDate),
                      style: EzText.meta,
                    ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Ez.bg,
                borderRadius: BorderRadius.circular(Ez.rTile),
              ),
              child: Text(
                label,
                style: EzText.chip.copyWith(color: Ez.ink2),
              ),
            ),
          ],
        ),
      );
    }

    // Completed History Card
    final earning = app.earning;
    final displayPay = Formatters.lkr(
      earning?.calculatedAmount ??
          ((s?.payAmount ?? 0) +
              (app.isStandbyReplacement ? app.surgeBonusAmount : 0)),
    );

    final String statusChipLabel;
    final Color statusBg;
    final Color statusFg;
    if (earning?.isIssueReported == true) {
      statusChipLabel = 'Disputed';
      statusBg = Ez.dangerTint;
      statusFg = Ez.danger;
    } else if (earning?.isAwaitingWorkerPaymentConfirm == true) {
      statusChipLabel = 'Confirm receipt';
      statusBg = Ez.warnTint;
      statusFg = Ez.warn;
    } else if (earning?.isPaid == true) {
      statusChipLabel = 'Paid · ${earning!.paymentMethodLabel}';
      statusBg = Ez.moneyTint;
      statusFg = Ez.money;
    } else {
      statusChipLabel = 'Awaiting payment';
      statusBg = Ez.warnTint;
      statusFg = Ez.warn;
    }

    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        showShiftSummarySheet(
          context: context,
          application: app,
          shift: s,
          onRateEmployer:
              app.isCompleted && !isRated ? () => _rateEmployerDialog(app) : null,
        );
      },
      borderRadius: BorderRadius.circular(Ez.rCard),
      child: Container(
        padding: const EdgeInsets.all(Ez.s16),
        decoration: BoxDecoration(
          color: Ez.surface,
          borderRadius: BorderRadius.circular(Ez.rCard),
          border: Border.all(color: Ez.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                EzCategoryTile(
                  category: s?.category,
                  workMode: s?.workMode,
                  size: 44,
                ),
                const SizedBox(width: Ez.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s?.title ?? 'Completed Shift',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: EzText.cardTitle,
                      ),
                      if (s != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          '${Formatters.weekdayShortDate(s.shiftDate)} · ${Formatters.cleanTimeText(s.startTime)} – ${Formatters.cleanTimeText(s.endTime)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: EzText.meta,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(displayPay, softWrap: false, style: EzText.moneyInline),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: statusBg,
                    borderRadius: BorderRadius.circular(Ez.rTile),
                  ),
                  child: Text(
                    statusChipLabel,
                    style: EzText.chip.copyWith(
                      color: statusFg,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const Spacer(),
                if (earning?.needsCashReceipt == true)
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => _handlePrimaryAction(
                              app,
                              const ShiftPrimaryAction(
                                type: ShiftPrimaryActionType.confirmPayment,
                                label: 'I Got the Money',
                              ),
                            ),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                    child: const Text('I Got the Money'),
                  )
                else ...[
                  if (!isRated && app.isCompleted)
                    TextButton.icon(
                      onPressed: () => _rateEmployerDialog(app),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      icon: const Icon(Icons.star_outline_rounded, size: 16),
                      label: const Text('Rate'),
                    ),
                  TextButton.icon(
                    onPressed: () => showShiftSummarySheet(
                      context: context,
                      application: app,
                      shift: s,
                      onRateEmployer: app.isCompleted && !isRated
                          ? () => _rateEmployerDialog(app)
                          : null,
                    ),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.receipt_long_outlined, size: 16),
                    label: const Text('Summary'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<PopupMenuEntry<String>> _buildOverflowItems(ApplicationModel app) {
    final s = app.shift;
    final isPast = _isHistoryApp(app);
    return [
      if (!isPast && s != null && s.workMode == 'physical')
        const PopupMenuItem(value: 'maps', child: Text('Open in Maps')),
      const PopupMenuItem(value: 'summary', child: Text('Shift Summary')),
      if (app.isCheckedIn)
        const PopupMenuItem(
          value: 'early_checkout',
          child: Text('Leaving early?'),
        ),
      if (!isPast && (app.isNotStarted || app.isPending))
        PopupMenuItem(
          value: 'cancel',
          child: Text(
            app.isPending ? 'Withdraw Application' : 'Cancel Booking',
            style: const TextStyle(color: Ez.danger),
          ),
        ),
    ];
  }

  void _handleOverflow(String val, ApplicationModel app) {
    final s = app.shift;
    if (val == 'maps' && s != null) {
      MapLauncherService.openShiftDirections(context, s);
    } else if (val == 'summary') {
      showShiftSummarySheet(
        context: context,
        application: app,
        shift: s,
        onRateEmployer: !_reviewedShiftIds.contains(app.shiftId) && app.isCompleted
            ? () => _rateEmployerDialog(app)
            : null,
      );
    } else if (val == 'early_checkout') {
      _requestCheckOut(app, isEarly: true);
    } else if (val == 'cancel') {
      _promptCancelOrWithdraw(app);
    }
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
      borderRadius: BorderRadius.circular(Ez.rPill),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? Ez.blue : Ez.surface,
          borderRadius: BorderRadius.circular(Ez.rPill),
          border: Border.all(color: selected ? Ez.blue : Ez.border),
        ),
        child: Text(
          label,
          style: EzText.meta.copyWith(
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : Ez.ink2,
          ),
        ),
      ),
    );
  }
}
