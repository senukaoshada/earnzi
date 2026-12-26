import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/shift_model.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/ez_components.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/trust_badges.dart';
import '../../widgets/verified_badge.dart';
import '../worker/verification_screen.dart';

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
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text(
          'Cancel This Shift?',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        content: Text(
          'Cancel "${shift.title}"?\n\nAll booked workers will be notified immediately. Workers will NOT receive any Reliability Score or Streak penalty.',
          style: const TextStyle(fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep Shift'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cancel Shift'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await EarnziService.instance.employerCancelShift(shift.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Shift cancelled & workers notified (zero worker penalty).'),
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
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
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
                : ListView.separated(
                    padding: const EdgeInsets.all(Ez.s16),
                    itemCount: _shifts.length + 1,
                    separatorBuilder: (_, __) => const SizedBox(height: Ez.s12),
                    itemBuilder: (_, i) {
                      if (i == 0) {
                        final totalPendingApps = _shifts.fold<int>(
                          0,
                          (sum, s) => sum + s.pendingApplicantCount,
                        );
                        final pendingAdmin = _shifts
                            .where((s) => s.status == 'pending_approval')
                            .length;
                        final needsAttention = totalPendingApps + pendingAdmin;
                        if (needsAttention > 0) {
                          final firstPendingShift = _shifts.firstWhere(
                            (s) => s.pendingApplicantCount > 0,
                            orElse: () => _shifts.first,
                          );
                          return InkWell(
                            onTap: () =>
                                widget.onOpenShift(firstPendingShift.id),
                            borderRadius: BorderRadius.circular(Ez.rCard),
                            child: Container(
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
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Needs Attention',
                                          style: TextStyle(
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
                                            fontSize: 13,
                                            color: Colors.white
                                                .withValues(alpha: 0.92),
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Icon(
                                    Icons.chevron_right_rounded,
                                    color: Colors.white,
                                  ),
                                ],
                              ),
                            ),
                          );
                        }
                        return Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Ez.tint,
                            borderRadius: BorderRadius.circular(Ez.rCard),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.check_circle_outline_rounded,
                                color: Ez.primaryDeep,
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
                        );
                      }
                      final s = _shifts[i - 1];
                      return InkWell(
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
                                    size: 44,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          s.title,
                                          style: EzText.cardTitle,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${Formatters.shortDate(s.shiftDate)} • ${Formatters.cleanTimeText(s.startTime)} – ${Formatters.cleanTimeText(s.endTime)}',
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
                                        Formatters.lkr(s.payAmount),
                                        softWrap: false,
                                        style: EzText.moneyInline,
                                      ),
                                      const SizedBox(height: 4),
                                      SoftPill(
                                        text: s.status == 'pending_approval'
                                            ? 'Pending Admin'
                                            : s.status.toUpperCase(),
                                        bgColor: s.status == 'pending_approval'
                                            ? Ez.warningSoft
                                            : Ez.tint,
                                        textColor: s.status == 'pending_approval'
                                            ? Ez.warningFg
                                            : Ez.primaryDeep,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(5),
                                child: LinearProgressIndicator(
                                  value: s.fillProgress,
                                  minHeight: 7,
                                  backgroundColor: Ez.divider,
                                  color: Ez.primary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        if (s.isInstantBook)
                                          const InstantBookBadge(compact: true),
                                        if (s.isPrivateFavorites)
                                          const SoftPill(
                                            text: 'Private • Favorites Only',
                                            bgColor: Ez.tint,
                                            textColor: Ez.indigo,
                                          )
                                        else if (s.isInFavoritesWindow)
                                          SoftPill.urgent(
                                            'Favorites First • ${s.favoritesWindowRemainingLabel}',
                                          ),
                                        if (s.standbyActive)
                                          SoftPill(
                                            text: s.standbySurgeBonus > 0
                                                ? 'Standby (+${Formatters.lkr(s.standbySurgeBonus)})'
                                                : 'Standby Active',
                                            bgColor: Ez.warningSoft,
                                            textColor: Ez.warningFg,
                                            icon: Icons.bolt_rounded,
                                          ),
                                        Text(
                                          '${s.slotsFilled}/${s.slotsTotal} Confirmed',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: Ez.primaryDeep,
                                          ),
                                        ),
                                        Text(
                                          '• ${s.appliedCount} Applied',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: Ez.inkSecondary,
                                          ),
                                        ),
                                        if (s.pendingApplicantCount > 0)
                                          SoftPill.urgent(
                                            '${s.pendingApplicantCount} Pending',
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              if (s.status == 'open' || s.status == 'filled') ...[
                                const SizedBox(height: 6),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    if (s.status == 'open' &&
                                        (s.isPrivateFavorites ||
                                            s.isInFavoritesWindow)) ...[
                                      TextButton.icon(
                                        onPressed: () => _publishPublicNow(s),
                                        style: TextButton.styleFrom(
                                          foregroundColor: AppColors.primaryDark,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          minimumSize: Size.zero,
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        icon: const Icon(
                                          Icons.public_rounded,
                                          size: 14,
                                        ),
                                        label: const Text(
                                          'Publish to Public Now',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                    TextButton.icon(
                                      onPressed: () => _promptCancelShift(s),
                                      style: TextButton.styleFrom(
                                        foregroundColor: AppColors.danger,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      icon: const Icon(
                                        Icons.cancel_outlined,
                                        size: 14,
                                      ),
                                      label: const Text(
                                        'Cancel Shift',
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
                    },
                  ),
      ),
    );
  }
}

class EmployerProfileScreen extends StatelessWidget {
  final UserProfile profile;
  final VoidCallback onProfileChanged;
  final VoidCallback onSignOut;
  final VoidCallback? onSwitchDemoRole;

  const EmployerProfileScreen({
    super.key,
    required this.profile,
    required this.onProfileChanged,
    required this.onSignOut,
    this.onSwitchDemoRole,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Employer Profile')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 38,
                  backgroundColor: AppColors.primarySoft,
                  child: Text(
                    profile.fullName.isNotEmpty
                        ? profile.fullName[0].toUpperCase()
                        : 'E',
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primaryDark,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  profile.businessName?.isNotEmpty == true
                      ? profile.businessName!
                      : profile.fullName,
                  style: const TextStyle(
                      fontSize: 19, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                Text(
                  '${profile.city} • ${profile.phone}',
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 8),
                if (profile.isVerified)
                  const VerifiedPartnerLabel(label: 'Verified Employer')
                else
                  SoftPill.urgent(
                    profile.verificationStatus == 'pending'
                        ? 'Verification Pending'
                        : 'Not Verified Yet',
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (!profile.isVerified)
            ElevatedButton.icon(
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => VerificationScreen(profile: profile),
                  ),
                );
                onProfileChanged();
              },
              icon: const Icon(Icons.verified_user_outlined),
              label: const Text('Verify NIC / Business to Post Instantly'),
            ),
          if (onSwitchDemoRole != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: onSwitchDemoRole,
              icon: const Icon(Icons.swap_horiz_rounded),
              label: const Text('Switch to Worker Preview'),
            ),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () async {
              await EarnziService.instance.signOut();
              onSignOut();
            },
            icon: const Icon(Icons.logout_rounded, color: AppColors.danger),
            label: const Text('Sign Out',
                style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
  }
}
