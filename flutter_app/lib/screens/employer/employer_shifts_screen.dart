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
      await EarnziService.instance.employerCancelShift(shift.id);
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
    return '${Formatters.lkr(s.payAmount)} / day';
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
                          padding: const EdgeInsets.all(Ez.s16),
                          decoration: BoxDecoration(
                            gradient: Ez.attention,
                            borderRadius: BorderRadius.circular(Ez.rCard),
                            boxShadow: Ez.e2,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: Ez.glassTile(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Icon(
                                  Icons.priority_high_rounded,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Needs Attention ($needsAttentionCount)',
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      totalPendingApps > 0
                                          ? '$totalPendingApps applicant${totalPendingApps == 1 ? '' : 's'} waiting for review'
                                          : '$pendingAdmin shift${pendingAdmin == 1 ? '' : 's'} awaiting admin review',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: Colors.white
                                            .withValues(alpha: 0.92),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(
                                onPressed: () =>
                                    widget.onOpenShift(mostUrgentShift.id),
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: Ez.coral,
                                  minimumSize: const Size(0, 40),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                ),
                                child: const Text('Review'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: Ez.s12),
                      ],

                      // 3 Tabs: Needs you | Upcoming | Past
                      Row(
                        children: [
                          _ShiftFilterTab(
                            label: 'Needs you',
                            count: needsYouList.length,
                            selected: _tabIndex == 0,
                            highlight: needsYouList.isNotEmpty,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _tabIndex = 0);
                            },
                          ),
                          const SizedBox(width: 8),
                          _ShiftFilterTab(
                            label: 'Upcoming',
                            count: upcomingList.length,
                            selected: _tabIndex == 1,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _tabIndex = 1);
                            },
                          ),
                          const SizedBox(width: 8),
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
                      const SizedBox(height: Ez.s12),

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
    final canManageLive =
        (s.status == 'open' || s.status == 'filled') && !s.hasEnded;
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
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  EzCategoryTile(
                    category: s.category,
                    workMode: s.workMode,
                    size: 40,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.title,
                          style: EzText.cardTitle,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${s.venueName} · ${Formatters.shortDate(s.shiftDate)} · ${Formatters.cleanTimeText(s.startTime)} – ${Formatters.cleanTimeText(s.endTime)}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Ez.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        _payWithUnit(s),
                        softWrap: false,
                        style: EzText.moneyInline.copyWith(fontSize: 15),
                      ),
                      const SizedBox(height: 4),
                      EzStatusChip(
                        status: s.status,
                        hasEnded: s.hasEnded,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              EzSegmentedSlotBar(
                totalSlots: s.slotsTotal,
                confirmedSlots: s.slotsFilled,
                unconfirmedSlots: s.pendingApplicantCount,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (s.isInstantBook) const InstantBookBadge(compact: true),
                  if (!s.employerVerified)
                    const SoftPill(
                      text: 'Unverified employer',
                      bgColor: Ez.warningSoft,
                      textColor: Ez.warningFg,
                      icon: Icons.info_outline_rounded,
                    ),
                  if (s.isPrivateFavorites)
                    const SoftPill(
                      text: 'Private · Favorites Only',
                      bgColor: Ez.tint,
                      textColor: Ez.indigo,
                    )
                  else if (s.isInFavoritesWindow)
                    SoftPill.urgent(
                      'Favorites First · ${s.favoritesWindowRemainingLabel}',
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
                  Text(
                    '${s.slotsFilled}/${s.slotsTotal} Booked',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Ez.primaryDeep,
                    ),
                  ),
                  Text(
                    '· ${s.appliedCount} Applied',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Ez.inkSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: s.pendingApplicantCount > 0 && !s.isPastShift
                        ? FilledButton(
                            onPressed: () => widget.onOpenShift(s.id),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 44),
                            ),
                            child: Text(_contextualCtaLabel(s)),
                          )
                        : OutlinedButton(
                            onPressed: () => widget.onOpenShift(s.id),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 44),
                            ),
                            child: Text(_contextualCtaLabel(s)),
                          ),
                  ),
                  if (canManageLive) ...[
                    const SizedBox(width: 6),
                    PopupMenuButton<String>(
                      tooltip: 'More actions',
                      icon: const Icon(
                        Icons.more_vert_rounded,
                        size: 22,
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
                    ),
                  ],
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
  final bool highlight;
  final VoidCallback onTap;

  const _ShiftFilterTab({
    required this.label,
    required this.count,
    required this.selected,
    this.highlight = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = selected
        ? Ez.primary
        : (highlight ? Ez.warningSoft : Ez.surface);
    final fg = selected
        ? Colors.white
        : (highlight ? Ez.warningFg : Ez.inkSecondary);
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Ez.rControl),
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(Ez.rControl),
            border: Border.all(
              color: selected
                  ? Ez.primary
                  : (highlight ? const Color(0xFFFCD34D) : Ez.divider),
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
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: selected
                        ? Colors.white.withValues(alpha: 0.22)
                        : (highlight
                            ? Ez.coral.withValues(alpha: 0.14)
                            : Ez.tint),
                    borderRadius: BorderRadius.circular(Ez.rChip),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: selected ? Colors.white : fg,
                      fontFeatures: EzText.tabular,
                    ),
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
