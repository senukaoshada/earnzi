import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/shift_model.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/ez_components.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/trust_badges.dart';
import '../../widgets/verified_badge.dart';

class EmployerShiftsScreen extends StatefulWidget {
  final UserProfile profile;
  final ValueChanged<String> onOpenShift;
  final int unreadNotifications;
  final VoidCallback? onOpenNotifications;

  const EmployerShiftsScreen({
    super.key,
    required this.profile,
    required this.onOpenShift,
    this.unreadNotifications = 0,
    this.onOpenNotifications,
  });

  @override
  State<EmployerShiftsScreen> createState() => _EmployerShiftsScreenState();
}

class _EmployerShiftsScreenState extends State<EmployerShiftsScreen> {
  List<ShiftModel> _shifts = [];
  bool _loading = true;
  int _tabIndex = 1; // 0 = Needs you, 1 = Upcoming, 2 = Past
  RealtimeChannel? _appsChannel;

  @override
  void initState() {
    super.initState();
    _load();
    _appsChannel = EarnziService.instance.subscribeToApplicationsRealtime(
      onChanged: _loadSilent,
    );
  }

  @override
  void dispose() {
    EarnziService.instance.unsubscribeChannel(_appsChannel);
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    await _loadSilent();
  }

  Future<void> _loadSilent() async {
    try {
      final list = await EarnziService.instance.fetchEmployerShifts();
      if (mounted) {
        setState(() {
          _shifts = list;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _publishPublicNow(ShiftModel shift) async {
    try {
      await EarnziService.instance.employerPublishShiftPublic(shift.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Shift published to the public feed immediately!'),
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
    }
  }

  Future<void> _promptCancelShift(ShiftModel shift) async {
    const reasons = [
      'Event or shift postponed',
      'Covered internally',
      'Wrong date, time, or pay',
      'Other reason',
    ];
    String selectedReason = reasons.first;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Ez.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ez.rSheet)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final booked = shift.slotsFilled;
          final pending = shift.pendingApplicantCount;
          final notifySummary = (booked == 0 && pending == 0)
              ? 'No workers have booked or applied yet.'
              : '${booked > 0 ? '$booked booked worker${booked == 1 ? '' : 's'}' : ''}'
                  '${booked > 0 && pending > 0 ? ' and ' : ''}'
                  '${pending > 0 ? '$pending pending applicant${pending == 1 ? '' : 's'}' : ''}'
                  ' will be notified right away. Workers receive zero reliability penalty.';
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Ez.divider,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Cancel this shift?',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Ez.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '“${shift.title}” · $notifySummary',
                    style: const TextStyle(
                      fontSize: 13,
                      color: Ez.inkSecondary,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Why are you cancelling?',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Ez.ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final r in reasons)
                        ChoiceChip(
                          label: Text(r),
                          selected: selectedReason == r,
                          selectedColor: Ez.tint,
                          checkmarkColor: Ez.primaryDeep,
                          labelStyle: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: selectedReason == r ? Ez.primaryDeep : Ez.ink,
                          ),
                          onSelected: (_) {
                            HapticFeedback.selectionClick();
                            setSheetState(() => selectedReason = r);
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Keep Shift'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: Ez.danger,
                          ),
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Cancel Shift'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await EarnziService.instance.employerCancelShift(
        shift.id,
        reason: selectedReason,
      );
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Shift cancelled ($selectedReason). Workers notified with zero penalty.',
          ),
          backgroundColor: AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadSilent();
    } catch (e) {
      HapticFeedback.heavyImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  bool _needsYou(ShiftModel s) =>
      !s.isPastShift &&
      (s.pendingApplicantCount > 0 ||
          s.status == 'pending_approval' ||
          s.standbyActive);

  String _payWithUnit(ShiftModel s) {
    if (s.payRateType.toLowerCase() == 'hourly') {
      return '${Formatters.lkr(s.hourlyRate)} / hr';
    }
    return '${Formatters.lkr(s.payAmount)} / shift';
  }

  String _contextualCtaLabel(ShiftModel s) {
    if (s.isPastShift) return 'View Details';
    if (s.pendingApplicantCount > 0) {
      final n = s.pendingApplicantCount;
      return 'Review $n Applicant${n == 1 ? '' : 's'}';
    }
    if (s.standbyActive) return 'Check Standby';
    return 'Manage Attendance';
  }

  @override
  Widget build(BuildContext context) {
    final needsYouList = _shifts.where(_needsYou).toList();
    final upcomingList = _shifts.where((s) => !s.isPastShift).toList();
    final pastList = _shifts.where((s) => s.isPastShift).toList();

    final visibleShifts = _tabIndex == 0
        ? needsYouList
        : (_tabIndex == 1 ? upcomingList : pastList);

    final totalPendingApps = upcomingList.fold<int>(
      0,
      (sum, s) => sum + s.pendingApplicantCount,
    );
    final pendingAdmin =
        upcomingList.where((s) => s.status == 'pending_approval').length;
    final needsAttentionCount = totalPendingApps + pendingAdmin;
    final ShiftModel? mostUrgentShift = needsYouList.isNotEmpty
        ? needsYouList.firstWhere(
            (s) => s.pendingApplicantCount > 0,
            orElse: () => needsYouList.first,
          )
        : null;

    return Scaffold(
      backgroundColor: Ez.canvas,
      appBar: AppBar(
        title: const Text('Posted Shifts'),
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
            ? const EzShiftSkeletonList(count: 3, showStepperDots: false)
            : _shifts.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: const [
                      SizedBox(height: 36),
                      EzEmptyState(
                        icon: Icons.post_add_rounded,
                        headline: 'No shifts posted yet.',
                        subtitle:
                            'Tap Post below to find verified workers nearby.',
                      ),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.all(Ez.s16),
                    children: [
                      // Coral Needs Attention banner (strictly hidden when empty)
                      if (needsAttentionCount > 0 && mostUrgentShift != null) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            gradient: Ez.attention,
                            borderRadius: BorderRadius.circular(Ez.rCard),
                            boxShadow: Ez.e2,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Needs Attention',
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '$needsAttentionCount item${needsAttentionCount == 1 ? '' : 's'} need${needsAttentionCount == 1 ? 's' : ''} action',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: Colors.white
                                            .withValues(alpha: 0.92),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              FilledButton(
                                onPressed: () =>
                                    widget.onOpenShift(mostUrgentShift.id),
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: Ez.coral,
                                  shape: const StadiumBorder(),
                                  minimumSize: const Size(0, 38),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 8,
                                  ),
                                ),
                                child: const Text(
                                  'Review',
                                  style: TextStyle(fontWeight: FontWeight.w800),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: Ez.s12),
                      ],

                      // Clean underline tabs: Needs you | Upcoming | Past
                      Container(
                        decoration: const BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: Ez.divider, width: 1.2),
                          ),
                        ),
                        child: Row(
                          children: [
                            _ShiftFilterTab(
                              label: 'Needs you',
                              count: needsYouList.length,
                              selected: _tabIndex == 0,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _tabIndex = 0);
                              },
                            ),
                            _ShiftFilterTab(
                              label: 'Upcoming',
                              count: upcomingList.length,
                              selected: _tabIndex == 1,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _tabIndex = 1);
                              },
                            ),
                            _ShiftFilterTab(
                              label: 'Past',
                              count: pastList.length,
                              selected: _tabIndex == 2,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _tabIndex = 2);
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      if (visibleShifts.isEmpty)
                        Container(
                          decoration: BoxDecoration(
                            color: Ez.surface,
                            borderRadius: BorderRadius.circular(Ez.rCard),
                            border: Border.all(color: Ez.divider),
                            boxShadow: Ez.e1,
                          ),
                          child: EzEmptyState(
                            icon: _tabIndex == 0
                                ? Icons.check_circle_outline_rounded
                                : Icons.event_note_outlined,
                            headline: _tabIndex == 0
                                ? 'Nothing needs you right now.'
                                : (_tabIndex == 1
                                    ? 'No upcoming shifts.'
                                    : 'No past shifts yet.'),
                            subtitle: _tabIndex == 0
                                ? 'All applicants and active shifts are up to date.'
                                : (_tabIndex == 1
                                    ? 'Post a shift to start finding workers nearby.'
                                    : 'Completed and ended shifts appear here for your records.'),
                          ),
                        )
                      else
                        ...visibleShifts.map(_buildShiftCard),
                    ],
                  ),
      ),
    );
  }

  Widget _buildShiftCard(ShiftModel s) {
    final canManageLive = (s.status == 'open' ||
            s.status == 'filled' ||
            s.status == 'pending_approval') &&
        !s.hasEnded;
    final openSlots = (s.slotsTotal - s.slotsFilled).clamp(0, s.slotsTotal);
    final hasReviewAction = s.pendingApplicantCount > 0 && !s.isPastShift;

    return Padding(
      padding: const EdgeInsets.only(bottom: Ez.s12),
      child: InkWell(
        onTap: () => widget.onOpenShift(s.id),
        borderRadius: BorderRadius.circular(Ez.rCard),
        child: Container(
          padding: const EdgeInsets.all(Ez.s16),
          decoration: BoxDecoration(
            color: Ez.surface,
            borderRadius: BorderRadius.circular(Ez.rCard),
            border: Border.all(color: Ez.divider),
            boxShadow: Ez.e1,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top row: 44dp Category Icon + Title & Date/Time + ⋮ Menu
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  EzCategoryTile(
                    category: s.category,
                    workMode: s.workMode,
                    size: 44,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: EzText.cardTitle,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${Formatters.shortDate(s.shiftDate)} · ${Formatters.cleanTimeText(s.startTime)} – ${Formatters.cleanTimeText(s.endTime)}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Ez.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (canManageLive)
                    PopupMenuButton<String>(
                      tooltip: 'More actions',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                      icon: const Icon(
                        Icons.more_vert_rounded,
                        size: 20,
                        color: Ez.inkSecondary,
                      ),
                      onSelected: (value) {
                        if (value == 'publish') {
                          _publishPublicNow(s);
                        } else if (value == 'cancel') {
                          _promptCancelShift(s);
                        }
                      },
                      itemBuilder: (_) => [
                        if (s.status == 'open' &&
                            (s.isPrivateFavorites || s.isInFavoritesWindow))
                          const PopupMenuItem<String>(
                            value: 'publish',
                            child: Row(
                              children: [
                                Icon(Icons.public_rounded,
                                    size: 18, color: Ez.primaryDeep),
                                SizedBox(width: 8),
                                Text(
                                  'Publish to Public Now',
                                  style: TextStyle(fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                        const PopupMenuItem<String>(
                          value: 'cancel',
                          child: Row(
                            children: [
                              Icon(Icons.cancel_outlined,
                                  size: 18, color: Ez.danger),
                              SizedBox(width: 8),
                              Text(
                                'Cancel shift',
                                style: TextStyle(
                                  color: Ez.danger,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  else
                    EzStatusChip(status: s.status, hasEnded: s.hasEnded),
                ],
              ),
              const SizedBox(height: 12),

              // Slot status pills: Confirmed (green), Pending/Unconfirmed (amber), Open (grey)
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (s.slotsFilled > 0)
                    SoftPill(
                      text: '${s.slotsFilled} Confirmed',
                      bgColor: Ez.moneySoft,
                      textColor: Ez.money,
                      icon: Icons.check_circle_rounded,
                    ),
                  if (s.pendingApplicantCount > 0 && !s.isPastShift)
                    SoftPill(
                      text: '${s.pendingApplicantCount} Pending',
                      bgColor: Ez.warningSoft,
                      textColor: Ez.warningFg,
                      icon: Icons.schedule_rounded,
                    ),
                  if (openSlots > 0 && !s.isPastShift)
                    SoftPill(
                      text: '$openSlots Open',
                      bgColor: Ez.canvas,
                      textColor: Ez.inkSecondary,
                      icon: Icons.radio_button_unchecked_rounded,
                    ),
                  if (!s.employerVerified)
                    const SoftPill(
                      text: 'Unverified employer',
                      bgColor: Ez.warningSoft,
                      textColor: Ez.warningFg,
                      icon: Icons.info_outline_rounded,
                    ),
                  if (s.status == 'pending_approval')
                    EzStatusChip(status: s.status, hasEnded: s.hasEnded),
                  if (s.isInstantBook) const InstantBookBadge(compact: true),
                  if (s.isPrivateFavorites)
                    const SoftPill(
                      text: 'Private',
                      bgColor: Ez.tint,
                      textColor: Ez.indigo,
                    )
                  else if (s.isInFavoritesWindow)
                    SoftPill.urgent(
                      'Favorites · ${s.favoritesWindowRemainingLabel}',
                    ),
                  if (s.standbyActive && !s.hasEnded)
                    SoftPill(
                      text: s.standbySurgeBonus > 0
                          ? 'Standby (+${Formatters.lkr(s.standbySurgeBonus)})'
                          : 'Standby Active',
                      bgColor: Ez.warningSoft,
                      textColor: Ez.warningFg,
                      icon: Icons.bolt_rounded,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              EzSegmentedSlotBar(
                totalSlots: s.slotsTotal,
                confirmedSlots: s.slotsFilled,
                unconfirmedSlots: s.pendingApplicantCount,
              ),
              const SizedBox(height: 12),

              // Bottom row: Emerald Pay with unit on LEFT | Pill CTA on RIGHT
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _payWithUnit(s),
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: EzText.moneyInline.copyWith(fontSize: 16),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (hasReviewAction)
                    FilledButton(
                      onPressed: () => widget.onOpenShift(s.id),
                      style: FilledButton.styleFrom(
                        shape: const StadiumBorder(),
                        minimumSize: const Size(0, 38),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                      ),
                      child: Text(
                        _contextualCtaLabel(s),
                        style: const TextStyle(fontSize: 13),
                      ),
                    )
                  else
                    OutlinedButton(
                      onPressed: () => widget.onOpenShift(s.id),
                      style: OutlinedButton.styleFrom(
                        shape: const StadiumBorder(),
                        minimumSize: const Size(0, 38),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                      ),
                      child: Text(
                        _contextualCtaLabel(s),
                        style: const TextStyle(fontSize: 13),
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
}

class _ShiftFilterTab extends StatelessWidget {
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  const _ShiftFilterTab({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? Ez.primary : Colors.transparent,
                width: 2.5,
              ),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? Ez.primary : Ez.inkSecondary,
                  ),
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 5),
                Text(
                  '($count)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    fontFeatures: EzText.tabular,
                    color: selected ? Ez.primary : Ez.inkMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
