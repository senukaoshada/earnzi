import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../models/shift_model.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../worker/verification_screen.dart';

/// Standalone Employer Profile Screen (Blueprint Section 4 · Screen 11):
/// - Brand-gradient header: ringed avatar, name, town, verification chip.
/// - 4 glass stat tiles: Shifts posted, Fill rate, Worker rating, Paid on time ("—" when no data).
/// - Verification checklist card: Phone, NIC, Business (if applicable), with one next action.
/// - Settings rows: Business details, Payment history, Language (English, සිංහල, தமிழ்),
///   Notifications, Help & safety, Privacy & account deletion.
/// - Formatted Sri Lankan phone (+94 70 569 1210), quiet Sign Out text button last.
class EmployerProfileScreen extends StatefulWidget {
  final UserProfile profile;
  final VoidCallback onProfileChanged;
  final VoidCallback onSignOut;
  final VoidCallback? onSwitchDemoRole;
  final VoidCallback? onOpenNotifications;
  final VoidCallback? onViewShifts;

  const EmployerProfileScreen({
    super.key,
    required this.profile,
    required this.onProfileChanged,
    required this.onSignOut,
    this.onSwitchDemoRole,
    this.onOpenNotifications,
    this.onViewShifts,
  });

  /// Formats local or international SL phone numbers cleanly as `+94 70 569 1210`.
  static String formatPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return 'Not added';
    String local9;
    if (digits.startsWith('94') && digits.length == 11) {
      local9 = digits.substring(2);
    } else if (digits.startsWith('0') && digits.length == 10) {
      local9 = digits.substring(1);
    } else if (digits.length == 9) {
      local9 = digits;
    } else {
      return raw.trim();
    }
    return '+94 ${local9.substring(0, 2)} ${local9.substring(2, 5)} ${local9.substring(5)}';
  }

  @override
  State<EmployerProfileScreen> createState() => _EmployerProfileScreenState();
}

class _EmployerProfileScreenState extends State<EmployerProfileScreen> {
  static const _langPrefKey = 'earnzi_preferred_language';
  List<ShiftModel> _shifts = [];
  bool _loadedShifts = false;
  String _language = 'English';

  @override
  void initState() {
    super.initState();
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedLang = prefs.getString(_langPrefKey);
      if (savedLang != null && savedLang.isNotEmpty && mounted) {
        setState(() => _language = savedLang);
      }
    } catch (_) {}
    try {
      final list = await EarnziService.instance.fetchEmployerShifts();
      if (mounted) {
        setState(() {
          _shifts = list;
          _loadedShifts = true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadedShifts = true);
    }
  }

  Future<void> _openVerification() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VerificationScreen(profile: widget.profile),
      ),
    );
    widget.onProfileChanged();
  }

  Future<void> _pickLanguage() async {
    const options = ['English', 'සිංහල', 'தமிழ்'];
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Ez.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ez.rSheet)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Language',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              for (final lang in options)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    lang,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  trailing: _language == lang
                      ? const Icon(Icons.check_circle_rounded, color: Ez.primary)
                      : null,
                  onTap: () => Navigator.pop(ctx, lang),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    HapticFeedback.selectionClick();
    setState(() => _language = chosen);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_langPrefKey, chosen);
    } catch (_) {}
  }

  void _showInfoSheet(String title, String body) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Ez.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ez.rSheet)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Ez.ink,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                body,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: Ez.inkSecondary,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final displayName =
        p.businessName?.trim().isNotEmpty == true ? p.businessName! : p.fullName;
    final formattedPhone = EmployerProfileScreen.formatPhone(
      p.phone.isNotEmpty ? p.phone : p.whatsapp,
    );

    // Honest stats from real records ("—" when no data; never invent scores)
    final totalShifts = _shifts.length;
    final totalSlots = _shifts.fold<int>(0, (s, x) => s + x.slotsTotal);
    final filledSlots = _shifts.fold<int>(0, (s, x) => s + x.slotsFilled);
    final fillRateLabel = (!_loadedShifts || totalSlots == 0)
        ? '—'
        : '${((filledSlots / totalSlots) * 100).round()}%';
    final shiftsPostedLabel = !_loadedShifts ? '—' : '$totalShifts';
    final workerRatingLabel =
        p.reviewCount > 0 ? '${p.ratingAvg.toStringAsFixed(1)} ★' : '—';
    const paidOnTimeLabel = '—';

    final hasPhone = p.phone.trim().isNotEmpty || p.whatsapp.trim().isNotEmpty;
    final nicDone = p.isVerified;
    final nicPending = !p.isVerified && p.verificationStatus == 'pending';
    final isBusiness = (p.employerType ?? '').toLowerCase() == 'business' ||
        (p.businessName?.trim().isNotEmpty == true);
    final brDone = p.isVerified || (p.brDocKey?.trim().isNotEmpty == true);

    final avatarUrl = p.avatarUrl?.trim();
    final initial =
        displayName.trim().isNotEmpty ? displayName.trim()[0].toUpperCase() : 'E';

    return Scaffold(
      backgroundColor: Ez.canvas,
      appBar: AppBar(title: const Text('Employer Profile')),
      body: RefreshIndicator(
        color: Ez.primary,
        onRefresh: _loadMeta,
        child: ListView(
          padding: const EdgeInsets.all(Ez.s16),
          children: [
            // Brand-Gradient Header with ringed avatar, name, town, verification chip & 4 glass stats
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: Ez.hero,
                borderRadius: BorderRadius.circular(Ez.rSheet),
                boxShadow: Ez.e3,
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.75),
                            width: 2,
                          ),
                        ),
                        child: CircleAvatar(
                          radius: 28,
                          backgroundColor: Ez.glassTile(alpha: 0.22),
                          backgroundImage:
                              (avatarUrl != null && avatarUrl.isNotEmpty)
                                  ? NetworkImage(avatarUrl)
                                  : null,
                          child: (avatarUrl == null || avatarUrl.isEmpty)
                              ? Text(
                                  initial,
                                  style: const TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                )
                              : null,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              displayName,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${p.city.isNotEmpty ? p.city : 'Sri Lanka'} · $formattedPhone',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white.withValues(alpha: 0.88),
                                fontFeatures: EzText.tabular,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: p.isVerified
                                    ? Ez.moneySoft
                                    : Ez.warningSoft,
                                borderRadius: BorderRadius.circular(Ez.rChip),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    p.isVerified
                                        ? Icons.verified_rounded
                                        : Icons.info_outline_rounded,
                                    size: 14,
                                    color: p.isVerified
                                        ? Ez.money
                                        : Ez.warningFg,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    p.isVerified
                                        ? 'Verified Employer'
                                        : (nicPending
                                            ? 'Verification Pending'
                                            : 'Unverified Employer'),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w800,
                                      color: p.isVerified
                                          ? Ez.money
                                          : Ez.warningFg,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _ProfileGlassStat(
                          label: 'Shifts posted',
                          value: shiftsPostedLabel,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _ProfileGlassStat(
                          label: 'Fill rate',
                          value: fillRateLabel,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _ProfileGlassStat(
                          label: 'Worker rating',
                          value: workerRatingLabel,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _ProfileGlassStat(
                          label: 'Paid on time',
                          value: paidOnTimeLabel,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: Ez.s16),

            // Verification Checklist Card (Phone, NIC, Business + one next action)
            Container(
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
                  const Text(
                    'Verification Checklist',
                    style: EzText.cardTitle,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    p.isVerified
                        ? 'Your account is verified. Workers see a Verified Partner badge on your shifts.'
                        : 'Your shifts show an "Unverified employer" label to workers until verified.',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Ez.inkSecondary,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _ChecklistRow(
                    label: 'Phone number',
                    status: hasPhone ? formattedPhone : 'Missing',
                    done: hasPhone,
                  ),
                  const SizedBox(height: 8),
                  _ChecklistRow(
                    label: 'NIC (Front & Back)',
                    status: nicDone
                        ? 'Verified'
                        : (nicPending ? 'Under review' : 'Not submitted'),
                    done: nicDone,
                    pending: nicPending,
                  ),
                  if (isBusiness) ...[
                    const SizedBox(height: 8),
                    _ChecklistRow(
                      label: 'Business Registration (Optional)',
                      status: brDone ? 'Submitted' : 'Optional',
                      done: brDone,
                    ),
                  ],
                  if (!p.isVerified) ...[
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _openVerification,
                        icon: const Icon(Icons.verified_user_outlined, size: 18),
                        label: Text(
                          nicPending
                              ? 'View Verification Status'
                              : 'Submit NIC / Business Verification',
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: Ez.s16),

            // Settings & Account Rows
            Container(
              decoration: BoxDecoration(
                color: Ez.surface,
                borderRadius: BorderRadius.circular(Ez.rCard),
                border: Border.all(color: Ez.divider),
                boxShadow: Ez.e1,
              ),
              child: Column(
                children: [
                  _SettingsRow(
                    icon: Icons.storefront_outlined,
                    title: 'Business details',
                    subtitle:
                        '${p.businessName?.trim().isNotEmpty == true ? p.businessName! : p.fullName} · ${p.city}',
                    onTap: () => _showInfoSheet(
                      'Business Details',
                      'Business / Display Name: $displayName\n'
                          'Contact Person: ${p.fullName}\n'
                          'City: ${p.city}\n'
                          'Phone: $formattedPhone\n'
                          'Email: ${p.email}',
                    ),
                  ),
                  const Divider(height: 1, color: Ez.divider),
                  _SettingsRow(
                    icon: Icons.receipt_long_outlined,
                    title: 'Payment history',
                    subtitle: totalShifts > 0
                        ? '$totalShifts shift${totalShifts == 1 ? '' : 's'} posted · open Past shifts to inspect receipts'
                        : 'No shift payouts yet',
                    onTap: () {
                      if (widget.onViewShifts != null) {
                        widget.onViewShifts!();
                      } else {
                        _showInfoSheet(
                          'Payment History',
                          'Open Posted Shifts → Past to view shift summaries, worked hours, and worker payment confirmations.',
                        );
                      }
                    },
                  ),
                  const Divider(height: 1, color: Ez.divider),
                  _SettingsRow(
                    icon: Icons.translate_rounded,
                    title: 'Language',
                    subtitle: _language,
                    onTap: _pickLanguage,
                  ),
                  const Divider(height: 1, color: Ez.divider),
                  _SettingsRow(
                    icon: Icons.notifications_none_rounded,
                    title: 'Notifications',
                    subtitle: 'View live shift and applicant alerts',
                    onTap: widget.onOpenNotifications ??
                        () => _showInfoSheet(
                              'Notifications',
                              'In-app notifications update live for new applicants, attendance check-ins, and payment confirmations.',
                            ),
                  ),
                  const Divider(height: 1, color: Ez.divider),
                  _SettingsRow(
                    icon: Icons.health_and_safety_outlined,
                    title: 'Help & safety',
                    subtitle: 'Emergency guidelines & support',
                    onTap: () => _showInfoSheet(
                      'Help & Safety',
                      '• Keep all shift communication inside EarnZI in-app chat.\n'
                          '• Confirm check-in and check-out times accurately; workers are asked to confirm employer-edited hourly times.\n'
                          '• For urgent support or safety issues, contact support@earnzi.lk.',
                    ),
                  ),
                  const Divider(height: 1, color: Ez.divider),
                  _SettingsRow(
                    icon: Icons.privacy_tip_outlined,
                    title: 'Privacy & account deletion',
                    subtitle: 'NIC privacy & data rights (PDPA)',
                    onTap: () => _showInfoSheet(
                      'Privacy & Account Deletion',
                      '• NIC and Business Registration documents are stored in private encrypted storage and accessed only for verification.\n'
                          '• Worker phone numbers stay hidden until a booking is confirmed.\n'
                          '• To request a copy of your data or permanent account deletion, email support@earnzi.lk from your registered address (${p.email}).',
                    ),
                  ),
                ],
              ),
            ),

            if (widget.onSwitchDemoRole != null) ...[
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: widget.onSwitchDemoRole,
                icon: const Icon(Icons.swap_horiz_rounded),
                label: const Text('Switch to Worker Preview'),
              ),
            ],
            const SizedBox(height: 14),

            // Sign Out last as a quiet text button
            Center(
              child: TextButton.icon(
                onPressed: () async {
                  await EarnziService.instance.signOut();
                  widget.onSignOut();
                },
                style: TextButton.styleFrom(
                  foregroundColor: Ez.danger,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                ),
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text(
                  'Sign Out',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

class _ProfileGlassStat extends StatelessWidget {
  final String label;
  final String value;

  const _ProfileGlassStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Ez.glassTile(alpha: 0.14),
        borderRadius: BorderRadius.circular(Ez.rControl),
        border: Border.all(color: Ez.glassEdge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: Colors.white.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              fontFeatures: EzText.tabular,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChecklistRow extends StatelessWidget {
  final String label;
  final String status;
  final bool done;
  final bool pending;

  const _ChecklistRow({
    required this.label,
    required this.status,
    required this.done,
    this.pending = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = done
        ? Ez.money
        : (pending ? Ez.warningFg : Ez.inkMuted);
    final icon = done
        ? Icons.check_circle_rounded
        : (pending ? Icons.hourglass_top_rounded : Icons.radio_button_unchecked);
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: Ez.ink,
            ),
          ),
        ),
        Text(
          status,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: color,
            fontFeatures: EzText.tabular,
          ),
        ),
      ],
    );
  }
}

class _SettingsRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SettingsRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: Ez.tint,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, size: 19, color: Ez.primaryDeep),
      ),
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: Ez.ink,
        ),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: Ez.inkSecondary),
      ),
      trailing: const Icon(
        Icons.chevron_right_rounded,
        color: Ez.inkMuted,
      ),
    );
  }
}
