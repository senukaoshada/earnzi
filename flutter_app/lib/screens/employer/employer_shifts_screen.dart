import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/shift_model.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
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
        color: AppColors.primary,
        onRefresh: _load,
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.primary))
            : _shifts.isEmpty
                ? ListView(
                    children: const [
                      SizedBox(height: 120),
                      Icon(Icons.post_add_rounded,
                          size: 48, color: AppColors.textMuted),
                      SizedBox(height: 10),
                      Center(
                        child: Text(
                          'No shifts posted yet',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                      ),
                      SizedBox(height: 4),
                      Center(
                        child: Text(
                          'Tap Post below to hire verified crew fast!',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _shifts.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (_, i) {
                      final s = _shifts[i];
                      return InkWell(
                        onTap: () => widget.onOpenShift(s.id),
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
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
                                      s.title,
                                      style: const TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  SoftPill(
                                    text: s.status == 'pending_approval'
                                        ? 'Pending Admin'
                                        : s.status.toUpperCase(),
                                    bgColor: s.status == 'pending_approval'
                                        ? AppColors.urgentBg
                                        : AppColors.primarySoft,
                                    textColor: s.status == 'pending_approval'
                                        ? AppColors.urgentText
                                        : AppColors.primaryDark,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${Formatters.shortDate(s.shiftDate)} • ${s.startTime} - ${s.endTime}',
                                style: const TextStyle(
                                    fontSize: 12.5,
                                    color: AppColors.textSecondary),
                              ),
                              const SizedBox(height: 10),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(5),
                                child: LinearProgressIndicator(
                                  value: s.fillProgress,
                                  minHeight: 7,
                                  backgroundColor: AppColors.border,
                                  color: AppColors.primary,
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
                                            bgColor: AppColors.uniBlueSoft,
                                            textColor: AppColors.uniBlue,
                                          )
                                        else if (s.isInFavoritesWindow)
                                          SoftPill.urgent(
                                            'Favorites First • ${s.favoritesWindowRemainingLabel}',
                                          ),
                                        if (s.standbyActive)
                                          SoftPill(
                                            text: s.standbySurgeBonus > 0
                                                ? '⚡ Standby (+${Formatters.lkr(s.standbySurgeBonus)})'
                                                : '⚡ Standby Active',
                                            bgColor: AppColors.amberSoft,
                                            textColor: AppColors.urgentText,
                                          ),
                                        Text(
                                          '${s.slotsFilled}/${s.slotsTotal} Confirmed',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.primaryDark,
                                          ),
                                        ),
                                        Text(
                                          '• ${s.appliedCount} Applied',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                        if (s.pendingApplicantCount > 0)
                                          SoftPill.urgent(
                                            '${s.pendingApplicantCount} Pending',
                                          ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    Formatters.lkr(s.payAmount),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 14.5,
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
