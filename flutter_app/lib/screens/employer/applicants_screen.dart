import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../logic/shift_action_resolver.dart';
import '../../models/application_model.dart';
import '../../models/shift_model.dart';
import '../../models/user_profile.dart';
import '../../services/map_launcher_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/checkout_payment_sheet.dart';
import '../../widgets/earnzi_logo.dart';
import '../../widgets/ez_components.dart';
import '../../widgets/invite_favorite_shift_sheet.dart';
import '../../widgets/manual_attendance_sheet.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/shift_chat_sheet.dart';
import '../../widgets/shift_stepper.dart';
import '../../widgets/shift_summary_sheet.dart';
import '../../widgets/standby_trigger_sheet.dart';
import '../../widgets/trust_badges.dart';
import '../../widgets/verified_badge.dart';

/// Employer Shift Attendance, Bulk Controls, Backup Applicants & Favorite Crew Dashboard.
/// Strictly keeps card actions consistent: In-App Chat on the left, Primary Action on the right.
class ApplicantsScreen extends StatefulWidget {
  final int initialTab; // 0 = Shift Attendance & Applicants, 1 = Favorite Crew
  final String? initialShiftId;
  final int unreadNotifications;
  final VoidCallback? onOpenNotifications;

  const ApplicantsScreen({
    super.key,
    this.initialTab = 0,
    this.initialShiftId,
    this.unreadNotifications = 0,
    this.onOpenNotifications,
  });

  @override
  State<ApplicantsScreen> createState() => _ApplicantsScreenState();
}

class _ApplicantsScreenState extends State<ApplicantsScreen> {
  late int _tabIndex;
  List<ShiftModel> _shifts = [];
  ShiftModel? _activeShift;
  List<ApplicationModel> _applicants = [];
  List<UserProfile> _favoriteCrew = [];
  bool _loading = true;
  bool _bulkBusy = false;
  bool _completedExpanded = false;
  final Set<String> _busyAppIds = {};

  RealtimeChannel? _appsChannel;
  RealtimeChannel? _earningsChannel;
  RealtimeChannel? _shiftsChannel;
  String? _subscribedShiftId;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab;
    _load();
    _shiftsChannel = EarnziService.instance.subscribeToShiftsRealtime((row) {
      if (!mounted) return;
      final id = row['id']?.toString();
      if (id == null) return;
      if (_activeShift?.id == id) {
        _loadSilent();
      }
    });
  }

  @override
  void didUpdateWidget(covariant ApplicantsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialShiftId != null &&
        widget.initialShiftId != oldWidget.initialShiftId) {
      _selectShiftById(widget.initialShiftId!);
    }
  }

  @override
  void dispose() {
    EarnziService.instance.unsubscribeChannel(_appsChannel);
    EarnziService.instance.unsubscribeChannel(_earningsChannel);
    EarnziService.instance.unsubscribeChannel(_shiftsChannel);
    super.dispose();
  }

  void _syncAppsSubscription(String? shiftId) {
    if (shiftId == _subscribedShiftId) return;
    EarnziService.instance.unsubscribeChannel(_appsChannel);
    EarnziService.instance.unsubscribeChannel(_earningsChannel);
    _appsChannel = null;
    _earningsChannel = null;
    _subscribedShiftId = shiftId;
    if (shiftId != null && shiftId.isNotEmpty) {
      _appsChannel = EarnziService.instance.subscribeToApplicationsRealtime(
        shiftId: shiftId,
        onChanged: _loadSilent,
      );
      _earningsChannel = EarnziService.instance.subscribeToEarningsRealtime(
        shiftId: shiftId,
        onChanged: _loadSilent,
      );
    }
  }

  Future<void> _selectShiftById(String shiftId) async {
    final match = _shifts.where((s) => s.id == shiftId).toList();
    if (match.isNotEmpty) {
      setState(() => _activeShift = match.first);
      await _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    await _fetchData();
  }

  Future<void> _loadSilent() async {
    await _fetchData();
  }

  Future<void> _fetchData() async {
    try {
      final shifts = await EarnziService.instance.fetchEmployerShifts();
      final favs = await EarnziService.instance.fetchFavoriteCrew();
      ShiftModel? selected = _activeShift;
      if (selected == null && widget.initialShiftId != null && shifts.isNotEmpty) {
        selected = shifts.firstWhere(
          (s) => s.id == widget.initialShiftId,
          orElse: () => shifts.first,
        );
      } else if (selected == null && shifts.isNotEmpty) {
        selected = shifts.first;
      } else if (selected != null && shifts.isNotEmpty) {
        selected = shifts.firstWhere(
          (s) => s.id == selected!.id,
          orElse: () => shifts.first,
        );
      }

      _syncAppsSubscription(selected?.id);

      final apps = selected != null
          ? await EarnziService.instance.fetchShiftApplicants(selected.id)
          : <ApplicationModel>[];

      if (!mounted) return;
      setState(() {
        _shifts = shifts;
        _activeShift = selected;
        _applicants = apps;
        _favoriteCrew = favs;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _snack(String message, {bool isError = false, bool isSuccess = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError
            ? AppColors.danger
            : (isSuccess ? AppColors.emerald : AppColors.primaryDark),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _openChat(ApplicationModel app) {
    final shift = _activeShift;
    if (shift == null) return;
    showShiftChatSheet(
      context: context,
      shiftId: shift.id,
      applicationId: app.id,
      peerId: app.workerId,
      peerName: app.worker?.fullName ?? 'Worker',
      shiftTitle: shift.title,
    );
  }

  void _openFavoriteChat(UserProfile worker) {
    if (worker.lastApplicationId != null &&
        worker.lastApplicationId!.isNotEmpty &&
        worker.lastShiftId != null &&
        worker.lastShiftId!.isNotEmpty) {
      showShiftChatSheet(
        context: context,
        shiftId: worker.lastShiftId!,
        applicationId: worker.lastApplicationId!,
        peerId: worker.id,
        peerName: worker.fullName,
        shiftTitle: worker.lastShiftTitle ?? 'Favorite Crew Chat',
      );
      return;
    }
    _snack(
      'Invite ${worker.fullName} to a shift to start a new in-app chat thread.',
    );
  }

  Future<void> _toggleFavorite(UserProfile worker) async {
    try {
      final nowFav = await EarnziService.instance.toggleFavoriteWorker(worker.id);
      _snack(
        nowFav
            ? 'Added ${worker.fullName} to your Favorite Crew!'
            : 'Removed ${worker.fullName} from your Favorite Crew.',
        isSuccess: nowFav,
      );
      await _loadSilent();
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  Future<void> _openInviteFavoriteSheet(UserProfile worker) async {
    final invited = await showInviteFavoriteToShiftSheet(
      context: context,
      worker: worker,
      openShifts: _shifts,
    );
    if (invited == true && mounted) {
      _snack(
        'Private shift invite sent to ${worker.fullName}!',
        isSuccess: true,
      );
      await _loadSilent();
    }
  }

  Future<void> _publishShiftPublicNow(ShiftModel shift) async {
    try {
      await EarnziService.instance.employerPublishShiftPublic(shift.id);
      _snack('Shift published to the public feed immediately!', isSuccess: true);
      await _loadSilent();
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  Future<void> _toggleAutoRelease(ShiftModel shift, bool enabled) async {
    try {
      await EarnziService.instance.employerToggleAutoRelease(shift.id, enabled);
      _snack(
        enabled
            ? 'Auto-Release at T-2h enabled for this shift.'
            : 'Auto-Release at T-2h turned off (manual employer review).',
      );
      await _loadSilent();
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    }
  }

  Future<void> _openStandbySheet(
    ShiftModel shift, {
    ApplicationModel? unconfirmedApp,
  }) async {
    final res = await showStandbyTriggerSheet(
      context: context,
      shift: shift,
      unconfirmedApplicationId: unconfirmedApp?.id,
      unconfirmedWorkerName: unconfirmedApp?.worker?.fullName,
    );
    if (res == null || !mounted) return;
    final triggered = res['triggered_standby'] == true;
    final bonus = (res['surge_bonus'] as num?)?.toDouble() ?? 0;
    final standbyMap = res['standby'] is Map
        ? Map<String, dynamic>.from(res['standby'] as Map)
        : res;
    final totalNotified = (standbyMap['total_notified'] as num?)?.toInt() ?? 0;

    if (unconfirmedApp != null && !triggered) {
      _snack('Unconfirmed worker released and +1 slot reopened.');
    } else {
      _snack(
        '⚡ Standby alert sent to $totalNotified nearby worker${totalNotified == 1 ? '' : 's'}${bonus > 0 ? ' with +${Formatters.lkr(bonus)} Surge Bonus' : ''}!',
        isSuccess: true,
      );
    }
    await _loadSilent();
  }

  Future<void> _acceptApplicant(ApplicationModel app, {bool isBackup = false}) async {
    final shift = _activeShift;
    final workerName = app.worker?.fullName ?? 'this worker';
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Ez.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ez.rSheet)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Ez.divider,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                isBackup ? 'Confirm Standby Booking' : 'Confirm Worker Booking',
                style: EzText.title,
              ),
              const SizedBox(height: 8),
              Text(
                'Accepting books $workerName for this shift immediately.',
                style: EzText.body.copyWith(color: Ez.inkSecondary),
              ),
              if (shift != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Ez.canvas,
                    borderRadius: BorderRadius.circular(Ez.rControl),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(shift.title, style: EzText.cardTitle),
                      const SizedBox(height: 4),
                      Text(
                        '${Formatters.shortDate(shift.shiftDate)} • ${Formatters.cleanTimeText(shift.startTime)} – ${Formatters.cleanTimeText(shift.endTime)}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Ez.inkSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Pay: ${Formatters.lkr(shift.payAmount + (isBackup ? shift.standbySurgeBonus : 0))}',
                        style: EzText.moneyInline.copyWith(fontSize: 15),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Confirm & Book'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busyAppIds.add(app.id));
    try {
      await EarnziService.instance.employerAcceptApplicant(
        app.id,
        isBackup: isBackup,
      );
      HapticFeedback.mediumImpact();
      _snack(
        isBackup
            ? '$workerName accepted & notified instantly!'
            : '$workerName accepted for shift!',
        isSuccess: true,
      );
      await _loadSilent();
    } catch (e) {
      HapticFeedback.vibrate();
      _snack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(app.id));
    }
  }

  Future<void> _confirmCheckIn(List<ApplicationModel> apps) async {
    if (apps.isEmpty) return;
    final ids = apps.map((a) => a.id).toList();
    setState(() {
      if (ids.length > 1) _bulkBusy = true;
      _busyAppIds.addAll(ids);
    });
    try {
      final count = await EarnziService.instance.employerConfirmCheckIn(ids);
      _snack(
        count == 1
            ? 'Check-in confirmed! Worker is now Checked In.'
            : 'Confirmed check-in for $count workers!',
        isSuccess: true,
      );
      await _loadSilent();
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) {
        setState(() {
          _bulkBusy = false;
          _busyAppIds.removeAll(ids);
        });
      }
    }
  }

  Future<void> _rejectCheckIn(ApplicationModel app) async {
    setState(() => _busyAppIds.add(app.id));
    try {
      await EarnziService.instance.employerRejectCheckIn(app.id);
      _snack(
        'Marked "Not Yet Here" — ${app.worker?.fullName ?? 'Worker'} can tap Check In again upon arrival.',
      );
      await _loadSilent();
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(app.id));
    }
  }

  Future<void> _confirmCheckOut(List<ApplicationModel> apps) async {
    final shift = _activeShift;
    if (apps.isEmpty || shift == null) return;
    final res = await showCheckoutPaymentSheet(
      context: context,
      shift: shift,
      applications: apps,
    );
    if (res == null || !mounted) return;
    final count = (res['count'] as num?)?.toInt() ?? apps.length;
    final payNow = res['payNow'] == true;
    final method = res['paymentMethod'] == 'bank_transfer'
        ? 'Bank Transfer'
        : 'Cash';
    _snack(
      payNow
          ? 'Check-out confirmed & marked Paid ($method) for $count worker${count == 1 ? '' : 's'}!'
          : 'Check-out confirmed for $count worker${count == 1 ? '' : 's'}! Earning saved as Pending.',
      isSuccess: true,
    );
    await _loadSilent();
  }

  Future<void> _settlePendingPayouts(
    List<ApplicationModel> apps, {
    bool isResolvingIssue = false,
  }) async {
    final shift = _activeShift;
    if (apps.isEmpty || shift == null) return;
    final res = await showSettlePayoutSheet(
      context: context,
      shift: shift,
      applications: apps,
      isResolvingIssue: isResolvingIssue,
    );
    if (res == null || !mounted) return;
    final count = (res['count'] as num?)?.toInt() ?? apps.length;
    final method = res['paymentMethod'] == 'bank_transfer'
        ? 'Bank Transfer'
        : 'Cash';
    _snack(
      isResolvingIssue
          ? 'Issue resolved & marked Paid ($method)! Worker notified.'
          : 'Marked Paid ($method) for $count worker${count == 1 ? '' : 's'}!',
      isSuccess: true,
    );
    await _loadSilent();
  }

  void _copyWorkerBankDetails(UserProfile worker) {
    final text = worker.formattedBankDetailsForCopy;
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    _snack('Copied ${worker.fullName}\'s bank details!', isSuccess: true);
  }

  /// Prioritizes the most relevant skills for the active shift category first.
  List<String> _prioritizedSkills(List<String> skills, String? category) {
    if (skills.isEmpty) return const [];
    const categoryPreferred = <String, List<String>>{
      'Events': ['Event Crew', 'Catering / Waiter', 'Ushering', 'Photography / Video'],
      'Promotions': ['Brand Promoter', 'Flyer Distribution', 'Ushering', 'Event Crew'],
      'Retail': ['Cashier', 'Store Helper', 'Stock Counting', 'Packing & Sorting'],
      'Cafe': ['Catering / Waiter', 'Cashier', 'Store Helper', 'Cleaning'],
      'Delivery': ['Bike Rider', 'Three-Wheel Rider', 'Delivery Helper', 'Packing & Sorting'],
      'Online': ['Data Entry', 'Photography / Video'],
      'Tutoring': ['Data Entry'],
    };
    final preferred = categoryPreferred[category ?? ''] ?? const <String>[];
    final sorted = List<String>.from(skills);
    sorted.sort((a, b) {
      final ia = preferred.indexOf(a);
      final ib = preferred.indexOf(b);
      final scoreA = ia == -1 ? 999 : ia;
      final scoreB = ib == -1 ? 999 : ib;
      return scoreA.compareTo(scoreB);
    });
    return sorted;
  }

  /// Full Worker Profile Bottom Sheet opened when Employer taps a worker's profile.
  void _showWorkerProfileSheet(
    UserProfile worker, {
    ApplicationModel? app,
    bool shiftIsFull = false,
    bool isBackup = false,
  }) {
    final isFavInCrew = _favoriteCrew.any((f) => f.id == worker.id) ||
        worker.isFavorite;
    final canToggleFavorite = isFavInCrew || (app?.isCompleted == true);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.85,
        ),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          MediaQuery.of(ctx).padding.bottom + 18,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  _WorkerAvatar(worker: worker, radius: 30),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          worker.fullName,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            const Icon(
                              Icons.location_on_outlined,
                              size: 14,
                              color: AppColors.textSecondary,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              worker.city.isNotEmpty ? worker.city : 'Sri Lanka',
                              style: const TextStyle(
                                fontSize: 13,
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (worker.isVerified) ...[
                              const SizedBox(width: 8),
                              const Icon(
                                Icons.verified_rounded,
                                size: 15,
                                color: AppColors.primary,
                              ),
                              const SizedBox(width: 3),
                              const Text(
                                'NIC Verified',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (canToggleFavorite)
                    IconButton(
                      tooltip: isFavInCrew
                          ? 'Remove from Favorite Crew'
                          : 'Add to Favorite Crew',
                      onPressed: () {
                        Navigator.pop(ctx);
                        _toggleFavorite(worker);
                      },
                      icon: Icon(
                        isFavInCrew
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: isFavInCrew
                            ? AppColors.danger
                            : AppColors.textSecondary,
                        size: 26,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),

              // Key Trust Metrics Row
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  WorkerTierBadge.fromProfile(worker, compact: false),
                  if (worker.onTimeStreak > 0)
                    StreakBadge(streak: worker.onTimeStreak, compact: false),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _ProfileStatTile(
                      label: 'Reliability',
                      value: worker.isNewWorker
                          ? 'New'
                          : '${worker.reliabilityScore}%',
                      valueColor: AppColors.primaryDark,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ProfileStatTile(
                      label: 'Rating',
                      value: worker.reviewCount == 0
                          ? 'New'
                          : '${worker.ratingAvg.toStringAsFixed(1)} ★',
                      valueColor: AppColors.urgentText,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ProfileStatTile(
                      label: 'Completed',
                      value: '${worker.shiftsCompleted} Shifts',
                      valueColor: const Color(0xFF047857),
                    ),
                  ),
                ],
              ),

              if (worker.isUniStudent) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.uniBlueSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.school_rounded,
                        size: 18,
                        color: AppColors.uniBlue,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          worker.universityName?.trim().isNotEmpty == true
                              ? 'University Student • ${worker.universityName!.trim()}'
                              : 'University Student',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.uniBlue,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              if (worker.skills.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'All Skills',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 7),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _prioritizedSkills(
                    worker.skills,
                    _activeShift?.category,
                  ).map((s) => SoftPill(text: s)).toList(),
                ),
              ],

              if (worker.languages.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Languages',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 7),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: worker.languages
                      .map(
                        (lang) => SoftPill(
                          text: lang,
                          bgColor: AppColors.emeraldSoft,
                          textColor: const Color(0xFF047857),
                        ),
                      )
                      .toList(),
                ),
              ],

              if (worker.availability.isNotEmpty ||
                  worker.hasBike ||
                  worker.hasLicense) ...[
                const SizedBox(height: 14),
                const Text(
                  'Availability & Transport',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 7),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (worker.hasBike)
                      const SoftPill(
                        text: 'Has Bike',
                        bgColor: AppColors.background,
                        textColor: AppColors.textPrimary,
                      ),
                    if (worker.hasLicense)
                      const SoftPill(
                        text: 'Has License',
                        bgColor: AppColors.background,
                        textColor: AppColors.textPrimary,
                      ),
                    ...worker.availability.map(
                      (av) => SoftPill(
                        text: av,
                        bgColor: AppColors.background,
                        textColor: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ],

              if (app != null && app.note.trim().isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Applicant Note',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Text(
                    app.note.trim(),
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 18),
              Row(
                children: [
                  if (app != null) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _openChat(app);
                        },
                        icon: const Icon(
                          Icons.chat_bubble_outline_rounded,
                          size: 16,
                          color: AppColors.primaryDark,
                        ),
                        label: const Text('Chat'),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: (app != null && app.isPending && !shiftIsFull)
                        ? ElevatedButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _acceptApplicant(app, isBackup: isBackup);
                            },
                            child: Text(
                              isBackup ? 'Accept Backup' : 'Accept',
                            ),
                          )
                        : ElevatedButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Close'),
                          ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _rejectCheckOut(ApplicationModel app) async {
    setState(() => _busyAppIds.add(app.id));
    try {
      await EarnziService.instance.employerRejectCheckOut(app.id);
      _snack(
        'Declined early check-out — ${app.worker?.fullName ?? 'Worker'} remains Checked In.',
      );
      await _loadSilent();
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(app.id));
    }
  }

  Future<void> _openManualSheet({
    required ManualAttendanceMode mode,
    required List<ApplicationModel> eligible,
    String? singleAppId,
  }) async {
    if (eligible.isEmpty) return;
    final updatedCount = await showManualAttendanceSheet(
      context: context,
      mode: mode,
      eligibleApplications: eligible,
      shift: _activeShift,
      singleApplicationId: singleAppId,
    );
    if (updatedCount != null && updatedCount > 0 && mounted) {
      final action = mode == ManualAttendanceMode.checkIn
          ? 'Manual Check-in'
          : 'Manual Check-out';
      _snack(
        '$action recorded for $updatedCount worker${updatedCount == 1 ? '' : 's'}!',
        isSuccess: true,
      );
      await _loadSilent();
    }
  }

  Future<void> _promptRemoveBookedWorker(ApplicationModel app) async {
    final name = app.worker?.fullName ?? 'this worker';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Row(
          children: [
            Icon(Icons.person_remove_rounded, color: AppColors.urgentText),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Remove & Reopen Slot?',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: Text(
          'Remove $name from this shift before it starts?\n\n• +1 slot will immediately reopen so you can accept another applicant.\n• $name will be notified with ZERO penalty to their Reliability Score or Streak.',
          style: const TextStyle(fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep Worker'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.urgentText),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove & Reopen'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _busyAppIds.add(app.id));
    try {
      await EarnziService.instance.employerRemoveBookedWorker(
        app.id,
        reason: 'Wrong-fit replacement before shift start',
      );
      _snack(
        '$name removed cleanly & +1 slot reopened! Pick another applicant below.',
        isSuccess: true,
      );
      await _loadSilent();
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(app.id));
    }
  }

  Future<void> _promptMarkAbsent(ApplicationModel app) async {
    final name = app.worker?.fullName ?? 'this worker';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Row(
          children: [
            Icon(Icons.person_off_rounded, color: AppColors.danger),
            SizedBox(width: 8),
            Text(
              'Mark as Absent?',
              style: TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800),
            ),
          ],
        ),
        content: Text(
          'Mark $name as Absent for this shift?\n\nThis will immediately:\n• Set their booking to Absent\n• Reopen +1 available slot on this shift\n• Let you accept a backup worker from Other Applicants inside EarnZI.',
          style: const TextStyle(fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Mark as Absent'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _busyAppIds.add(app.id));
    try {
      final res = await EarnziService.instance.employerMarkAbsent(app.id);
      final backups = (res['backup_applicants_count'] as num?)?.toInt() ?? 0;
      await _loadSilent();
      if (!mounted) return;
      final shift = _activeShift;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            backups > 0
                ? 'Marked Absent & +1 slot reopened! $backups backup applicant${backups == 1 ? '' : 's'} ready or call Standby Pool.'
                : 'Marked Absent & +1 slot reopened! Tap Call Standby to alert nearby workers.',
          ),
          backgroundColor: AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 6),
          action: shift != null
              ? SnackBarAction(
                  label: 'Call Standby',
                  textColor: const Color(0xFFFDE68A),
                  onPressed: () => _openStandbySheet(shift),
                )
              : null,
        ),
      );
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _busyAppIds.remove(app.id));
    }
  }

  int _attendancePriority(ApplicationModel a) {
    if (a.earning?.isIssueReported == true) return 0;
    if (a.isUnconfirmedRisk && a.isNotStarted) return 1;
    if (a.isCheckInPending) return 2;
    if (a.isCheckOutPending) return 3;
    if (a.isCheckedIn) return 4;
    if (a.isNotStarted) return 5;
    if (a.isCompleted && a.earning?.isPending == true) return 6;
    if (a.isCompleted) return 7;
    if (a.isAbsent) return 8;
    return 9;
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeShift;
    final bookedCrew = _applicants
        .where((a) => a.isBooked || a.isCompleted || a.isAbsent)
        .toList()
      ..sort((a, b) => _attendancePriority(a).compareTo(_attendancePriority(b)));
    // Separate Urgent Standby Responses (pinned at top!) from regular/backup applicants
    final standbyResponses = _applicants
        .where((a) => a.isStandbyPendingResponse)
        .toList()
      ..sort((a, b) {
        final rankA = a.worker?.applicantSortRank ?? 3;
        final rankB = b.worker?.applicantSortRank ?? 3;
        if (rankA != rankB) return rankA.compareTo(rankB);
        return a.appliedAt.compareTo(b.appliedAt);
      });

    // Exact Locked Applicant Sorting Order:
    // 1. Pro Tier first (earliest appliedAt)
    // 2. Gold Tier second (earliest appliedAt)
    // 3. All others (Silver, Bronze, New) strictly by earliest appliedAt (FCFS)
    final otherApplicants = _applicants
        .where((a) => a.isPending && !a.isStandbyPendingResponse)
        .toList()
      ..sort((a, b) {
        final rankA = a.worker?.applicantSortRank ?? 3;
        final rankB = b.worker?.applicantSortRank ?? 3;
        if (rankA != rankB) return rankA.compareTo(rankB);
        return a.appliedAt.compareTo(b.appliedAt);
      });
    final hasLateCancel =
        _applicants.any((a) => a.isCancelled && a.cancelledBy == 'worker');

    final pendingCheckIns =
        bookedCrew.where((a) => a.isCheckInPending).toList();
    final pendingCheckOuts =
        bookedCrew.where((a) => a.isCheckOutPending).toList();
    final manualCheckInEligible = bookedCrew
        .where((a) => a.isNotStarted || a.isCheckInPending)
        .toList();
    final manualCheckOutEligible = bookedCrew
        .where((a) => a.isCheckedIn || a.isCheckOutPending)
        .toList();
    final pendingPayoutApps = bookedCrew
        .where((a) => a.isCompleted && a.earning?.isPending == true)
        .toList();
    final issueReportedApps = bookedCrew
        .where((a) => a.isCompleted && a.earning?.isIssueReported == true)
        .toList();
    final unconfirmedRiskApps = bookedCrew
        .where((a) => a.isNotStarted && a.isUnconfirmedRisk)
        .toList();
    final activeBookedCrew = bookedCrew
        .where((a) => !a.isCompleted && !a.isAbsent)
        .toList();
    final completedOrPastCrew = bookedCrew
        .where((a) => a.isCompleted || a.isAbsent)
        .toList();
    final unpaidDueCount = pendingPayoutApps.length + issueReportedApps.length;
    final attentionCount = standbyResponses.length +
        unconfirmedRiskApps.length +
        pendingCheckIns.length +
        pendingCheckOuts.length +
        unpaidDueCount;
    final hasAbsent = bookedCrew.any((a) => a.isAbsent);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // Header
              Row(
                children: [
                  const EarnziLogo(
                    iconSize: 34,
                    fontSize: 19,
                    subtitle: 'Employer Dashboard',
                  ),
                  const Spacer(),
                  if (widget.onOpenNotifications != null)
                    NotificationBellButton(
                      unreadCount: widget.unreadNotifications,
                      onTap: widget.onOpenNotifications!,
                    ),
                  if (_shifts.length > 1)
                    TextButton.icon(
                      onPressed: () {
                        showModalBottomSheet<void>(
                          context: context,
                          builder: (ctx) => SafeArea(
                            child: ListView(
                              shrinkWrap: true,
                              children: [
                                for (final s in _shifts)
                                  ListTile(
                                    title: Text(s.title),
                                    subtitle: Text(
                                      '${s.slotsFilled}/${s.slotsTotal} Filled • ${s.status.toUpperCase()}',
                                    ),
                                    trailing: s.id == _activeShift?.id
                                        ? const Icon(
                                            Icons.check_circle_rounded,
                                            color: AppColors.primary,
                                          )
                                        : null,
                                    onTap: () {
                                      Navigator.pop(ctx);
                                      setState(() => _activeShift = s);
                                      _load();
                                    },
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.swap_vert_rounded, size: 18),
                      label: const Text('Shift'),
                    ),
                ],
              ),
              const SizedBox(height: 12),

              // Active Shift Progress & Attendance Summary Card
              if (active != null)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${active.title} • ${active.slotsFilled}/${active.slotsTotal} Filled',
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SoftPill(
                            text: active.status.toUpperCase(),
                            bgColor: active.isFull
                                ? AppColors.primarySoft
                                : AppColors.emeraldSoft,
                            textColor: active.isFull
                                ? AppColors.primaryDark
                                : const Color(0xFF047857),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: active.fillProgress,
                          minHeight: 8,
                          backgroundColor: AppColors.border,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${Formatters.shortDate(active.shiftDate)} • ${active.startTime} - ${active.endTime}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                          if (active.workMode == 'physical')
                            InkWell(
                              onTap: () =>
                                  MapLauncherService.openShiftDirections(
                                context,
                                active,
                              ),
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.primarySoft,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: AppColors.primaryBorder,
                                  ),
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
                                      'Open in Maps',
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
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          if (active.isInstantBook)
                            const InstantBookBadge(compact: true),
                          if (active.isPrivateFavorites)
                            const SoftPill(
                              text: 'Private • Favorites Only',
                              bgColor: AppColors.uniBlueSoft,
                              textColor: AppColors.uniBlue,
                            )
                          else if (active.isInFavoritesWindow)
                            SoftPill.urgent(
                              'Favorites First • ${active.favoritesWindowRemainingLabel}',
                            ),
                          if (active.standbyActive)
                            SoftPill(
                              text: active.standbySurgeBonus > 0
                                  ? '⚡ Standby (+${Formatters.lkr(active.standbySurgeBonus)})'
                                  : '⚡ Standby Active',
                              bgColor: AppColors.amberSoft,
                              textColor: AppColors.urgentText,
                            ),
                          if (pendingCheckIns.isNotEmpty)
                            SoftPill.urgent(
                              '${pendingCheckIns.length} Check-in Pending',
                            ),
                          if (pendingCheckOuts.isNotEmpty)
                            SoftPill.urgent(
                              '${pendingCheckOuts.length} Check-out Pending',
                            ),
                          if (issueReportedApps.isNotEmpty)
                            SoftPill(
                              text:
                                  '${issueReportedApps.length} Payment Issue',
                              bgColor: AppColors.dangerSoft,
                              textColor: AppColors.danger,
                            ),
                          if (pendingPayoutApps.isNotEmpty)
                            SoftPill.urgent(
                              '${pendingPayoutApps.length} Pending Payout',
                            ),
                          SoftPill(
                            text:
                                '${bookedCrew.where((a) => a.isCheckedIn).length} Working',
                            bgColor: AppColors.emeraldSoft,
                            textColor: const Color(0xFF047857),
                          ),
                          if (otherApplicants.isNotEmpty)
                            SoftPill(
                              text:
                                  '${otherApplicants.length} Other Applicant${otherApplicants.length == 1 ? '' : 's'}',
                            ),
                        ],
                      ),
                      if (active.status == 'open' || active.status == 'filled') ...[
                        const SizedBox(height: 10),
                        const Divider(height: 1, color: AppColors.border),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const Icon(
                              Icons.event_repeat_rounded,
                              size: 16,
                              color: AppColors.textSecondary,
                            ),
                            const SizedBox(width: 6),
                            const Expanded(
                              child: Text(
                                'Auto-Release Unconfirmed at T-2h',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                            Transform.scale(
                              scale: 0.85,
                              child: Switch(
                                value: active.autoReleaseUnconfirmed,
                                activeTrackColor: AppColors.primary,
                                thumbColor:
                                    const WidgetStatePropertyAll(Colors.white),
                                onChanged: (v) => _toggleAutoRelease(active, v),
                              ),
                            ),
                          ],
                        ),
                        if (active.status == 'open' &&
                            (active.isPrivateFavorites ||
                                active.isInFavoritesWindow ||
                                active.slotsRemaining > 0)) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (active.isPrivateFavorites ||
                                  active.isInFavoritesWindow)
                                OutlinedButton.icon(
                                  onPressed: () =>
                                      _publishShiftPublicNow(active),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.primaryDark,
                                    side: const BorderSide(
                                      color: AppColors.primaryBorder,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 7,
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.public_rounded,
                                    size: 15,
                                  ),
                                  label: const Text(
                                    'Publish to Public Now',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ),
                              if (active.slotsRemaining > 0)
                                ElevatedButton.icon(
                                  onPressed: () => _openStandbySheet(active),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: active.standbyActive
                                        ? AppColors.urgentText
                                        : AppColors.primaryDark,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 7,
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.bolt_rounded,
                                    size: 15,
                                  ),
                                  label: Text(
                                    active.standbyActive
                                        ? 'Update Standby / Surge'
                                        : 'Call Standby Pool',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 14),

              // Tabs: Attendance & Applicants | Favorite Crew
              Row(
                children: [
                  Expanded(
                    child: _TabButton(
                      label: 'Shift Crew (${_applicants.length})',
                      active: _tabIndex == 0,
                      onTap: () => setState(() => _tabIndex = 0),
                    ),
                  ),
                  Expanded(
                    child: _TabButton(
                      label: 'Favorite Crew (${_favoriteCrew.length})',
                      active: _tabIndex == 1,
                      onTap: () => setState(() => _tabIndex = 1),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(
                    child: CircularProgressIndicator(color: Ez.primary),
                  ),
                )
              else if (_tabIndex == 0) ...[
                // Employer Needs Attention Banner (or calm blue "All shifts on track")
                if (active != null) ...[
                  if (attentionCount > 0)
                    Container(
                      margin: const EdgeInsets.only(bottom: Ez.s12),
                      padding: const EdgeInsets.all(Ez.s16),
                      decoration: BoxDecoration(
                        gradient: Ez.attention,
                        borderRadius: BorderRadius.circular(Ez.rCard),
                        boxShadow: Ez.e2,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.warning_amber_rounded,
                                color: Colors.white,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Needs Attention ($attentionCount)',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              if (standbyResponses.isNotEmpty)
                                _AttentionCountPill(
                                  '${standbyResponses.length} standby ready',
                                ),
                              if (unconfirmedRiskApps.isNotEmpty)
                                _AttentionCountPill(
                                  '${unconfirmedRiskApps.length} unconfirmed risk',
                                ),
                              if (pendingCheckIns.isNotEmpty)
                                _AttentionCountPill(
                                  '${pendingCheckIns.length} check-in',
                                ),
                              if (pendingCheckOuts.isNotEmpty)
                                _AttentionCountPill(
                                  '${pendingCheckOuts.length} check-out',
                                ),
                              if (unpaidDueCount > 0)
                                GestureDetector(
                                  onTap: () => setState(
                                    () => _completedExpanded = true,
                                  ),
                                  child: _AttentionCountPill(
                                    '$unpaidDueCount payment${unpaidDueCount == 1 ? '' : 's'} due',
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    )
                  else
                    Container(
                      margin: const EdgeInsets.only(bottom: Ez.s12),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: Ez.tint,
                        borderRadius: BorderRadius.circular(Ez.rCard),
                      ),
                      child: const Row(
                        children: [
                          Icon(
                            Icons.check_circle_outline_rounded,
                            color: Ez.primaryDeep,
                            size: 20,
                          ),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'All shifts on track',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Ez.primaryDeep,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],

                // BULK ACTIONS PANEL
                if (pendingCheckIns.length >= 2 ||
                    pendingCheckOuts.length >= 2 ||
                    pendingPayoutApps.length >= 2 ||
                    manualCheckInEligible.isNotEmpty ||
                    manualCheckOutEligible.isNotEmpty)
                  _buildBulkActionsCard(
                    pendingCheckIns: pendingCheckIns,
                    pendingCheckOuts: pendingCheckOuts,
                    pendingPayoutApps: pendingPayoutApps,
                    manualCheckInEligible: manualCheckInEligible,
                    manualCheckOutEligible: manualCheckOutEligible,
                  ),

                // SECTION 0: URGENT STANDBY RESPONSES (Silver/Bronze/New awaiting 1-tap approval)
                if (standbyResponses.isNotEmpty) ...[
                  const _SectionHeader(
                    title: '⚡ Urgent Standby Responses',
                    subtitle:
                        'Responded to your urgent alert • Chat (left) or Approve in 1 tap (right)',
                  ),
                  const SizedBox(height: 10),
                  ...standbyResponses.map(
                    (app) => _buildPendingApplicantCard(
                      app: app,
                      shiftIsFull: active?.isFull ?? false,
                      isBackup: true,
                      isStandbyResponse: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],

                // Quick Standby Replacement Prompt after Worker Late Cancel
                if (hasLateCancel &&
                    active != null &&
                    active.slotsRemaining > 0 &&
                    !active.standbyActive) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.amberSoft,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFFCD34D)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.bolt_rounded,
                          color: AppColors.urgentText,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'A worker cancelled — slot reopened! Trigger nearby Standby Pool to refill fast.',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.urgentText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () => _openStandbySheet(active),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.urgentText,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                          ),
                          child: const Text(
                            'Call Standby',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // SECTION 1: ACTIVE BOOKED CREW & LIVE ATTENDANCE
                if (activeBookedCrew.isNotEmpty) ...[
                  _SectionHeader(
                    title: 'Active Crew & Attendance (${activeBookedCrew.length})',
                    subtitle: 'Live updates — priority ordered',
                  ),
                  const SizedBox(height: 10),
                  ...activeBookedCrew.map(
                    (app) => _buildAttendanceCard(
                      app: app,
                      manualCheckInEligible: manualCheckInEligible,
                      manualCheckOutEligible: manualCheckOutEligible,
                    ),
                  ),
                ],

                // COLLAPSIBLE COMPLETED & PAID SECTION (always shows unpaid count in amber!)
                if (completedOrPastCrew.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  InkWell(
                    onTap: () => setState(
                      () => _completedExpanded = !_completedExpanded,
                    ),
                    borderRadius: BorderRadius.circular(Ez.rCard),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: Ez.surface,
                        borderRadius: BorderRadius.circular(Ez.rCard),
                        border: Border.all(color: Ez.divider),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Completed & Paid (${completedOrPastCrew.length})',
                              style: EzText.cardTitle.copyWith(fontSize: 15),
                            ),
                          ),
                          if (unpaidDueCount > 0) ...[
                            SoftPill(
                              text:
                                  '$unpaidDueCount payment${unpaidDueCount == 1 ? '' : 's'} due',
                              bgColor: Ez.warningSoft,
                              textColor: Ez.warningFg,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Icon(
                            _completedExpanded
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            color: Ez.inkSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_completedExpanded) ...[
                    const SizedBox(height: 10),
                    ...completedOrPastCrew.map(
                      (app) => _buildAttendanceCard(
                        app: app,
                        manualCheckInEligible: manualCheckInEligible,
                        manualCheckOutEligible: manualCheckOutEligible,
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                ],

                // SECTION 2: OTHER APPLICANTS / BACKUP POOL
                if (otherApplicants.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _SectionHeader(
                    title: hasAbsent
                        ? 'Backup Applicants (${otherApplicants.length})'
                        : 'Other Applicants (${otherApplicants.length})',
                    subtitle: active != null && active.slotsRemaining > 0
                        ? '${active.slotsRemaining} slot${active.slotsRemaining == 1 ? '' : 's'} open • Chat & Accept in-app'
                        : 'Waiting list • Ready if a slot opens',
                  ),
                  if (hasAbsent && active != null && active.slotsRemaining > 0) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.emeraldSoft,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFA7F3D0)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.autorenew_rounded,
                            color: Color(0xFF047857),
                            size: 20,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              'Slot reopened! Tap Chat or Accept below to invite a backup worker directly inside EarnZI.',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF047857),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  ...otherApplicants.map(
                    (app) => _buildPendingApplicantCard(
                      app: app,
                      shiftIsFull: active?.isFull ?? false,
                      isBackup: hasAbsent,
                    ),
                  ),
                ],

                if (bookedCrew.isEmpty &&
                    otherApplicants.isEmpty &&
                    standbyResponses.isEmpty)
                  Container(
                    decoration: BoxDecoration(
                      color: Ez.surface,
                      borderRadius: BorderRadius.circular(Ez.rCard),
                      border: Border.all(color: Ez.divider),
                      boxShadow: Ez.e1,
                    ),
                    child: EzEmptyState(
                      icon: Icons.people_outline_rounded,
                      headline: 'No applicants yet.',
                      subtitle:
                          'Clear pay and timing help people decide. Verified workers nearby will apply here.',
                      actionLabel: 'Refresh List',
                      onAction: _load,
                    ),
                  ),
              ] else
                ..._buildFavoriteCrewList(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBulkActionsCard({
    required List<ApplicationModel> pendingCheckIns,
    required List<ApplicationModel> pendingCheckOuts,
    required List<ApplicationModel> pendingPayoutApps,
    required List<ApplicationModel> manualCheckInEligible,
    required List<ApplicationModel> manualCheckOutEligible,
  }) {
    final pendingPayoutTotal = pendingPayoutApps.fold<double>(
      0,
      (sum, a) => sum + (a.earning?.calculatedAmount ?? 0),
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.primaryBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              Icon(Icons.bolt_rounded, size: 17, color: AppColors.primary),
              SizedBox(width: 6),
              Text(
                'Quick Bulk Attendance Actions',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          if (pendingCheckIns.length >= 2) ...[
            const SizedBox(height: 10),
            ElevatedButton.icon(
              onPressed: _bulkBusy ? null : () => _confirmCheckIn(pendingCheckIns),
              icon: const Icon(Icons.done_all_rounded, size: 18),
              label: Text('Confirm All Check-ins (${pendingCheckIns.length})'),
            ),
          ],
          if (pendingCheckOuts.length >= 2) ...[
            const SizedBox(height: 8),
            ElevatedButton.icon(
              onPressed:
                  _bulkBusy ? null : () => _confirmCheckOut(pendingCheckOuts),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.emerald,
              ),
              icon: const Icon(Icons.task_alt_rounded, size: 18),
              label: Text('Confirm All Check-outs (${pendingCheckOuts.length})'),
            ),
          ],
          if (pendingPayoutApps.length >= 2) ...[
            const SizedBox(height: 8),
            ElevatedButton.icon(
              onPressed: _bulkBusy
                  ? null
                  : () => _settlePendingPayouts(pendingPayoutApps),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryDark,
              ),
              icon: const Icon(Icons.payments_rounded, size: 18),
              label: Text(
                'Mark All as Paid (${pendingPayoutApps.length} • ${Formatters.lkr(pendingPayoutTotal)})',
              ),
            ),
          ],
          if (manualCheckInEligible.isNotEmpty ||
              manualCheckOutEligible.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                if (manualCheckInEligible.isNotEmpty)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _openManualSheet(
                        mode: ManualAttendanceMode.checkIn,
                        eligible: manualCheckInEligible,
                      ),
                      icon: const Icon(Icons.login_rounded, size: 16),
                      label: Text(
                        'Bulk Check-in (${manualCheckInEligible.length})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                if (manualCheckInEligible.isNotEmpty &&
                    manualCheckOutEligible.isNotEmpty)
                  const SizedBox(width: 8),
                if (manualCheckOutEligible.isNotEmpty)
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _openManualSheet(
                        mode: ManualAttendanceMode.checkOut,
                        eligible: manualCheckOutEligible,
                      ),
                      icon: const Icon(Icons.logout_rounded, size: 16),
                      label: Text(
                        'Bulk Check-out (${manualCheckOutEligible.length})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAttendanceCard({
    required ApplicationModel app,
    required List<ApplicationModel> manualCheckInEligible,
    required List<ApplicationModel> manualCheckOutEligible,
  }) {
    final w = app.worker;
    final busy = _busyAppIds.contains(app.id);

    Color pillBg = AppColors.primarySoft;
    Color pillFg = AppColors.primaryDark;
    String pillText = 'Upcoming';

    if (app.isCheckInPending) {
      pillBg = AppColors.urgentBg;
      pillFg = AppColors.urgentText;
      pillText =
          'Check-in Pending${app.checkInAt != null ? ' • ${Formatters.clockTime(app.checkInAt!)}' : ''}';
    } else if (app.isCheckedIn) {
      pillBg = AppColors.emeraldSoft;
      pillFg = const Color(0xFF047857);
      pillText =
          'Checked In${app.checkInAt != null ? ' • ${Formatters.clockTime(app.checkInAt!)}' : ''}';
    } else if (app.isCheckOutPending) {
      pillBg = AppColors.urgentBg;
      pillFg = AppColors.urgentText;
      pillText =
          'Check-out Pending${app.checkOutAt != null ? ' • ${Formatters.clockTime(app.checkOutAt!)}' : ''}';
    } else if (app.isCompleted) {
      pillBg = AppColors.emeraldSoft;
      pillFg = const Color(0xFF047857);
      pillText = 'Completed • ${app.workedDurationLabel}';
    } else if (app.isAbsent) {
      pillBg = AppColors.dangerSoft;
      pillFg = AppColors.danger;
      pillText = 'Absent';
    }

    return Opacity(
      opacity: app.isAbsent ? 0.78 : 1.0,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: (app.earning?.isIssueReported == true ||
                    (app.isNotStarted && app.isUnconfirmedRisk))
                ? AppColors.danger
                : ((app.isCheckInPending || app.isCheckOutPending)
                    ? AppColors.amber
                    : (app.isCheckedIn ? AppColors.emerald : AppColors.border)),
            width: (app.earning?.isIssueReported == true ||
                    (app.isNotStarted && app.isUnconfirmedRisk) ||
                    app.isCheckInPending ||
                    app.isCheckOutPending ||
                    app.isCheckedIn)
                ? 1.5
                : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ShiftPathStepper.fromState(
              resolveShiftAction(
                app: app,
                role: ShiftActorRole.employer,
              ),
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: w == null
                  ? null
                  : () => _showWorkerProfileSheet(w, app: app),
              borderRadius: BorderRadius.circular(12),
              child: Row(
                children: [
                  _WorkerAvatar(worker: w, radius: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          w?.fullName ?? 'Worker',
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: pillBg,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                pillText,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: pillFg,
                                ),
                              ),
                            ),
                            if (app.autoBooked)
                              const InstantBookBadge(compact: true),
                            if (app.isNotStarted && app.isEnRoute)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.primarySoft,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: AppColors.primaryBorder,
                                  ),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.directions_walk_rounded,
                                      size: 12,
                                      color: AppColors.primaryDark,
                                    ),
                                    SizedBox(width: 3),
                                    Text(
                                      'En Route',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.primaryDark,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else if (app.isNotStarted &&
                                app.isAttendanceConfirmed)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.emeraldSoft,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'Confirmed ✓',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF047857),
                                  ),
                                ),
                              )
                            else if (app.isNotStarted && app.isUnconfirmedRisk)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.dangerSoft,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'Unconfirmed • No-Show Risk',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.danger,
                                  ),
                                ),
                              )
                            else if (app.isNotStarted && app.isPendingConfirm)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.amberSoft,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'Awaiting Confirmation',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.urgentText,
                                  ),
                                ),
                              ),
                            if (app.hasSurgeBonus)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.emeraldSoft,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFA7F3D0),
                                  ),
                                ),
                                child: Text(
                                  '⚡ Standby +${Formatters.lkr(app.surgeBonusAmount)}',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF047857),
                                  ),
                                ),
                              ),
                            if (app.hasAnyManualEntry)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.amberSoft,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFFDE68A),
                                  ),
                                ),
                                child: const Text(
                                  'Employer-entered',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.urgentText,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (w != null)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (app.isCompleted)
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 30,
                              minHeight: 30,
                            ),
                            tooltip: (_favoriteCrew.any((f) => f.id == w.id) ||
                                    w.isFavorite)
                                ? 'Remove from Favorite Crew'
                                : 'Add to Favorite Crew',
                            onPressed: () => _toggleFavorite(w),
                            icon: Icon(
                              (_favoriteCrew.any((f) => f.id == w.id) ||
                                      w.isFavorite)
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              size: 20,
                              color: (_favoriteCrew.any((f) => f.id == w.id) ||
                                      w.isFavorite)
                                  ? AppColors.danger
                                  : AppColors.textMuted,
                            ),
                          ),
                        Text(
                          w.ratingAvg.toStringAsFixed(1),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(
                          Icons.star_rounded,
                          size: 16,
                          color: AppColors.starGold,
                        ),
                      ],
                    ),
                ],
              ),
            ),

            // Extra timestamp line when Check-out Pending or Completed
            if (app.isCheckOutPending && app.checkInAt != null) ...[
              const SizedBox(height: 8),
              Text(
                'Checked in at ${Formatters.clockTime(app.checkInAt!)} • Requested check-out at ${app.checkOutAt != null ? Formatters.clockTime(app.checkOutAt!) : 'now'}',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
            ] else if (app.isCompleted &&
                app.checkInAt != null &&
                app.checkOutAt != null) ...[
              const SizedBox(height: 8),
              Text(
                '${Formatters.clockTime(app.checkInAt!)} → ${Formatters.clockTime(app.checkOutAt!)}  •  Total: ${app.workedDurationLabel}',
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],

            // Payout status strip on completed bookings
            if (app.isCompleted && app.earning != null) ...[
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: app.earning!.isPaid
                      ? AppColors.emeraldSoft
                      : (app.earning!.isIssueReported
                          ? AppColors.dangerSoft
                          : AppColors.amberSoft),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: app.earning!.isPaid
                        ? const Color(0xFFA7F3D0)
                        : (app.earning!.isIssueReported
                            ? const Color(0xFFFCA5A5)
                            : const Color(0xFFFDE68A)),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          app.earning!.isPaid
                              ? Icons.check_circle_rounded
                              : (app.earning!.isIssueReported
                                  ? Icons.report_problem_rounded
                                  : Icons.schedule_rounded),
                          size: 16,
                          color: app.earning!.isPaid
                              ? const Color(0xFF047857)
                              : (app.earning!.isIssueReported
                                  ? AppColors.danger
                                  : AppColors.urgentText),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            app.earning!.isPaid
                                ? 'Paid • ${app.earning!.paymentMethodLabel}'
                                : (app.earning!.isIssueReported
                                    ? 'Issue: ${app.earning!.issueReason ?? 'Payment Issue'}'
                                    : 'Pending Payout'),
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: app.earning!.isPaid
                                  ? const Color(0xFF047857)
                                  : (app.earning!.isIssueReported
                                      ? AppColors.danger
                                      : AppColors.urgentText),
                            ),
                          ),
                        ),
                        Text(
                          Formatters.lkr(app.earning!.calculatedAmount),
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w900,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                    if (app.earning!.isIssueReported &&
                        app.earning!.issueNote != null &&
                        app.earning!.issueNote!.trim().isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        'Worker note: "${app.earning!.issueNote!.trim()}"',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textPrimary,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ] else if (app.earning!.paymentNote.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        app.earning!.paymentNote.trim(),
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                    if ((app.earning!.isPending ||
                            app.earning!.isIssueReported) &&
                        w != null &&
                        w.hasBankDetails) ...[
                      const SizedBox(height: 6),
                      InkWell(
                        onTap: () => _copyWorkerBankDetails(w),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.primaryBorder),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.copy_rounded,
                                size: 13,
                                color: AppColors.primaryDark,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  'Copy Bank: ${w.bankName} (${w.maskedAccountNumber})',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.primaryDark,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],

            // Urgent Unconfirmed (No-Show Risk) Banner with 1-Tap "Release & Call Standby"
            if (app.isNotStarted &&
                (app.isUnconfirmedRisk ||
                    (!app.isAttendanceConfirmed &&
                        !app.isEnRoute &&
                        _activeShift?.isWithin2HoursOfStart == true))) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.dangerSoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFCA5A5)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 16,
                          color: AppColors.danger,
                        ),
                        SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Attendance unconfirmed past T-2h deadline (No-Show Risk)',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: AppColors.danger,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 40,
                      child: ElevatedButton.icon(
                        onPressed: (busy || _activeShift == null)
                            ? null
                            : () => _openStandbySheet(
                                  _activeShift!,
                                  unconfirmedApp: app,
                                ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.danger,
                        ),
                        icon: const Icon(Icons.bolt_rounded, size: 17),
                        label: const Text(
                          'Release & Call Standby',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Secondary Decline / Revert Action Above Primary Row (matches mockup!)
            if (app.isCheckInPending) ...[
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: busy ? null : () => _rejectCheckIn(app),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  side: const BorderSide(color: Color(0xFFFCA5A5)),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                child: const Text('Not Yet Here'),
              ),
            ] else if (app.isCheckOutPending) ...[
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: busy ? null : () => _rejectCheckOut(app),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  side: const BorderSide(color: Color(0xFFFCA5A5)),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                child: const Text('Still Working / Decline'),
              ),
            ],

            const SizedBox(height: 10),

            // Consistent Employer Card Action Row: Chat on LEFT, Primary Action on RIGHT
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _openChat(app),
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
                  child: _buildPrimaryAttendanceButton(
                    app: app,
                    busy: busy,
                    manualCheckInEligible: manualCheckInEligible,
                    manualCheckOutEligible: manualCheckOutEligible,
                  ),
                ),
              ],
            ),

            // Quick Shift Summary link when primary button is Mark Paid / Resolve Issue
            if (app.isCompleted &&
                app.earning != null &&
                (app.earning!.isPending || app.earning!.isIssueReported)) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () => showShiftSummarySheet(
                    context: context,
                    application: app,
                    shift: _activeShift,
                    workerName: app.worker?.fullName,
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.receipt_long_outlined, size: 15),
                  label: const Text(
                    'View Shift Summary',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],

            // Separate "Remove / Replace" (wrong-fit safety) & "Mark as Absent" actions
            if (app.isNotStarted || app.isCheckInPending) ...[
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (app.isNotStarted) ...[
                    TextButton.icon(
                      onPressed: busy
                          ? null
                          : () => _promptRemoveBookedWorker(app),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.urgentText,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.person_remove_outlined, size: 15),
                      label: const Text(
                        'Remove / Replace',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  TextButton.icon(
                    onPressed: busy ? null : () => _promptMarkAbsent(app),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.danger,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.person_off_outlined, size: 15),
                    label: const Text(
                      'Mark as Absent',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPrimaryAttendanceButton({
    required ApplicationModel app,
    required bool busy,
    required List<ApplicationModel> manualCheckInEligible,
    required List<ApplicationModel> manualCheckOutEligible,
  }) {
    if (app.isCheckInPending) {
      return ElevatedButton(
        onPressed: busy ? null : () => _confirmCheckIn([app]),
        child: const Text('Confirm Check-in'),
      );
    }
    if (app.isCheckOutPending) {
      return ElevatedButton(
        onPressed: busy ? null : () => _confirmCheckOut([app]),
        style: ElevatedButton.styleFrom(backgroundColor: AppColors.emerald),
        child: const Text('Confirm Check-out'),
      );
    }
    if (app.isNotStarted) {
      return ElevatedButton(
        onPressed: busy
            ? null
            : () => _openManualSheet(
                  mode: ManualAttendanceMode.checkIn,
                  eligible: manualCheckInEligible,
                  singleAppId: app.id,
                ),
        child: const Text('Manual Check-in'),
      );
    }
    if (app.isCheckedIn) {
      return ElevatedButton(
        onPressed: busy
            ? null
            : () => _openManualSheet(
                  mode: ManualAttendanceMode.checkOut,
                  eligible: manualCheckOutEligible,
                  singleAppId: app.id,
                ),
        style: ElevatedButton.styleFrom(backgroundColor: AppColors.primaryDark),
        child: const Text('Manual Check-out'),
      );
    }
    if (app.isCompleted) {
      if (app.earning?.isIssueReported == true) {
        return ElevatedButton(
          onPressed: busy
              ? null
              : () => _settlePendingPayouts([app], isResolvingIssue: true),
          style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
          child: const Text('Resolve & Pay'),
        );
      }
      if (app.earning?.isPending == true) {
        return ElevatedButton(
          onPressed: busy ? null : () => _settlePendingPayouts([app]),
          style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary),
          child: const Text('Mark Paid'),
        );
      }
      return ElevatedButton(
        onPressed: () => showShiftSummarySheet(
          context: context,
          application: app,
          shift: _activeShift,
          workerName: app.worker?.fullName,
        ),
        style: ElevatedButton.styleFrom(backgroundColor: AppColors.emerald),
        child: const Text('Shift Summary'),
      );
    }
    return OutlinedButton(
      onPressed: null,
      child: const Text('Marked Absent'),
    );
  }

  Widget _buildPendingApplicantCard({
    required ApplicationModel app,
    required bool shiftIsFull,
    required bool isBackup,
    bool isStandbyResponse = false,
  }) {
    final w = app.worker;
    final busy = _busyAppIds.contains(app.id);
    final orderedSkills =
        _prioritizedSkills(w?.skills ?? const [], _activeShift?.category);
    final topSkills = orderedSkills.take(3).toList();
    final extraSkillCount =
        (orderedSkills.length - topSkills.length).clamp(0, 99);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isStandbyResponse
              ? AppColors.amber
              : ((isBackup && !shiftIsFull)
                  ? AppColors.primaryBorder
                  : AppColors.border),
          width: isStandbyResponse ? 1.5 : 1,
        ),
      ),
      child: Column(
        children: [
          if (isStandbyResponse) ...[
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.amberSoft,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFCD34D)),
                  ),
                  child: const Text(
                    '⚡ Urgent Standby Responder',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppColors.urgentText,
                    ),
                  ),
                ),
                if (app.hasSurgeBonus) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.emeraldSoft,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '+${Formatters.lkr(app.surgeBonusAmount)} Surge',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF047857),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
          ],
          InkWell(
            onTap: w == null
                ? null
                : () => _showWorkerProfileSheet(
                      w,
                      app: app,
                      shiftIsFull: shiftIsFull,
                      isBackup: isBackup,
                    ),
            borderRadius: BorderRadius.circular(12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _WorkerAvatar(worker: w, radius: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              w?.fullName ?? 'Worker',
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            (w?.ratingAvg ?? 5.0).toStringAsFixed(1),
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                            ),
                          ),
                          const SizedBox(width: 2),
                          const Icon(
                            Icons.star_rounded,
                            size: 17,
                            color: AppColors.starGold,
                          ),
                          const SizedBox(width: 4),
                          const Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: AppColors.textMuted,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      // Scannable Trust Strip: Tier badge, Reliability %, Completed Shifts, Distance + KYC Hook
                      if (w != null)
                        ApplicantTrustStrip(
                          worker: w,
                          distanceKm: app.workerDistanceKm ?? w.workerDistanceKm,
                        ),
                      if (w != null && w.languages.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 5,
                          runSpacing: 5,
                          children: w.languages
                              .map(
                                (lang) => Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.emeraldSoft,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: const Color(0xFFA7F3D0),
                                    ),
                                  ),
                                  child: Text(
                                    lang,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF047857),
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ],
                      // Compact Row 2: Top 3 Most Relevant Skills (+N more)
                      if (topSkills.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 5,
                          runSpacing: 5,
                          children: [
                            ...topSkills.map((skill) => SoftPill(text: skill)),
                            if (extraSkillCount > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.background,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: AppColors.border),
                                ),
                                child: Text(
                                  '+$extraSkillCount more',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Strictly 100% In-App Chat (LEFT) + Accept (RIGHT) — Zero WhatsApp/Call Buttons
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _openChat(app),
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
                child: ElevatedButton(
                  onPressed: (busy || shiftIsFull)
                      ? null
                      : () => _acceptApplicant(app, isBackup: isBackup),
                  child: Text(
                    shiftIsFull
                        ? 'Shift Full'
                        : (isBackup ? 'Accept Backup' : 'Accept'),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildFavoriteCrewList() {
    if (_favoriteCrew.isEmpty) {
      return [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: const Column(
            children: [
              Icon(
                Icons.favorite_border_rounded,
                size: 40,
                color: AppColors.textMuted,
              ),
              SizedBox(height: 10),
              Text(
                'No Favorite Crew Saved Yet',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              SizedBox(height: 5),
              Text(
                'Tap the heart icon on any worker during Check-out or in Completed Shifts to build your trusted crew for 1-click re-hiring.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ];
    }

    return [
      Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.primarySoft,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.primaryBorder),
        ),
        child: const Row(
          children: [
            Icon(Icons.favorite_rounded, size: 16, color: AppColors.primary),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Invited Favorite Crew members receive instant alerts and can 1-tap accept directly into your shift.',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryDark,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ),
      ),
      ..._favoriteCrew.map((w) {
        final shiftsTogether = w.shiftsWithEmployer > 0
            ? '${w.shiftsWithEmployer} shift${w.shiftsWithEmployer == 1 ? '' : 's'} with you'
            : '${w.shiftsCompleted} shifts';
        final locationPart = w.workerDistanceKm != null
            ? '${w.workerDistanceKm!.toStringAsFixed(1)} km'
            : w.city;

        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(6),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            children: [
              InkWell(
                onTap: () => _showWorkerProfileSheet(w),
                borderRadius: BorderRadius.circular(12),
                child: Row(
                  children: [
                    _WorkerAvatar(worker: w, radius: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  w.fullName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              WorkerTierBadge.fromProfile(w, compact: true),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 3,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '${w.isNewWorker ? 'New' : '${w.reliabilityScore}% Reliable'}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              const Text(
                                '•',
                                style: TextStyle(color: AppColors.textMuted),
                              ),
                              Text(
                                shiftsTogether,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              if (locationPart.isNotEmpty) ...[
                                const Text(
                                  '•',
                                  style: TextStyle(color: AppColors.textMuted),
                                ),
                                Text(
                                  locationPart,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove from Favorite Crew',
                      onPressed: () => _toggleFavorite(w),
                      icon: const Icon(
                        Icons.favorite_rounded,
                        color: AppColors.danger,
                        size: 22,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              // Strictly consistent layout: Chat on LEFT, Invite to Shift on RIGHT
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _openFavoriteChat(w),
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
                    child: ElevatedButton.icon(
                      onPressed: () => _openInviteFavoriteSheet(w),
                      icon: const Icon(Icons.send_rounded, size: 16),
                      label: const Text('Invite to Shift'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      }),
    ];
  }
}

class _ProfileStatTile extends StatelessWidget {
  final String label;
  final String value;
  final Color valueColor;

  const _ProfileStatTile({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: valueColor,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkerAvatar extends StatelessWidget {
  final UserProfile? worker;
  final double radius;

  const _WorkerAvatar({required this.worker, required this.radius});

  @override
  Widget build(BuildContext context) {
    final w = worker;
    return Stack(
      children: [
        CircleAvatar(
          radius: radius,
          backgroundColor: AppColors.primarySoft,
          backgroundImage:
              w?.avatarUrl != null && w!.avatarUrl!.trim().isNotEmpty
                  ? NetworkImage(w.avatarUrl!)
                  : null,
          child: (w?.avatarUrl == null || w!.avatarUrl!.trim().isEmpty)
              ? Text(
                  (w?.fullName.isNotEmpty == true ? w!.fullName[0] : 'W')
                      .toUpperCase(),
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: AppColors.primaryDark,
                    fontSize: radius * 0.72,
                  ),
                )
              : null,
        ),
        if (w?.isVerified == true)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: AppColors.primary,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.6),
              ),
              child: const Icon(Icons.check, size: 9, color: Colors.white),
            ),
          ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final String subtitle;

  const _SectionHeader({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TabButton extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _TabButton({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: active ? AppColors.primary : AppColors.border,
              width: active ? 2.5 : 1,
            ),
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
            color: active ? AppColors.textPrimary : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _AttentionCountPill extends StatelessWidget {
  final String text;

  const _AttentionCountPill(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(Ez.rChip),
        border: Border.all(color: Colors.white.withValues(alpha: 0.32)),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }
}
