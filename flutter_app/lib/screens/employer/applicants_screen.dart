import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/application_model.dart';
import '../../models/shift_model.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/earnzi_logo.dart';
import '../../widgets/verified_badge.dart';

/// Employer Applicants & Favorite Crew Screen matching Mockup 1 (Right Phone).
class ApplicantsScreen extends StatefulWidget {
  final int initialTab; // 0 = Applicants, 1 = Favorite Crew
  const ApplicantsScreen({super.key, this.initialTab = 0});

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

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final shifts = await EarnziService.instance.fetchEmployerShifts();
      final favs = await EarnziService.instance.fetchFavoriteCrew();
      ShiftModel? selected = _activeShift;
      if (selected == null && shifts.isNotEmpty) {
        selected = shifts.first;
      } else if (selected != null && shifts.isNotEmpty) {
        selected = shifts.firstWhere(
          (s) => s.id == selected!.id,
          orElse: () => shifts.first,
        );
      }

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

  Future<void> _openWhatsApp(UserProfile? worker) async {
    final raw = worker?.whatsapp.isNotEmpty == true
        ? worker!.whatsapp
        : (worker?.phone ?? '');
    if (raw.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Worker WhatsApp number unavailable.')),
      );
      return;
    }
    var digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.startsWith('0')) {
      digits = '94${digits.substring(1)}';
    }
    final title = _activeShift?.title ?? 'our EarnZI shift';
    final msg = Uri.encodeComponent(
        'Hi ${worker?.fullName ?? ''}! Regarding your application on EarnZI for "$title".');
    final uri = Uri.parse('https://wa.me/$digits?text=$msg');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _updateStatus(ApplicationModel app, String newStatus) async {
    await EarnziService.instance.updateApplicationStatus(app.id, newStatus);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          newStatus == 'accepted'
              ? '${app.worker?.fullName ?? 'Worker'} accepted for shift!'
              : 'Status updated to $newStatus',
        ),
        backgroundColor: AppColors.primaryDark,
        behavior: SnackBarBehavior.floating,
      ),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeShift;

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
                  if (_shifts.length > 1)
                    TextButton.icon(
                      onPressed: () {
                        showModalBottomSheet(
                          context: context,
                          builder: (ctx) => SafeArea(
                            child: ListView(
                              shrinkWrap: true,
                              children: [
                                for (final s in _shifts)
                                  ListTile(
                                    title: Text(s.title),
                                    subtitle: Text(
                                        '${s.slotsFilled}/${s.slotsTotal} Filled'),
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
                      label: const Text('Switch Shift'),
                    ),
                ],
              ),
              const SizedBox(height: 14),

              // Active Shift Progress Card (Matching Mockup 1 Right!)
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
                      Text(
                        '${active.title} • ${active.slotsFilled}/${active.slotsTotal} Filled',
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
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
                      Text(
                        '${Formatters.shortDate(active.shiftDate)} • ${active.startTime} - ${active.endTime}',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 16),

              // Tabs: Applicants (N) | Favorite Crew
              Row(
                children: [
                  Expanded(
                    child: _TabButton(
                      label: 'Applicants (${_applicants.length})',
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
                    child: CircularProgressIndicator(color: AppColors.primary),
                  ),
                )
              else if (_tabIndex == 0)
                ..._buildApplicantsList()
              else
                ..._buildFavoriteCrewList(),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildApplicantsList() {
    if (_applicants.isEmpty) {
      return [
        Container(
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: const Text(
            'No applicants yet for this shift. Verified workers nearby will start applying soon!',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
      ];
    }

    return _applicants.map((app) {
      final w = app.worker;
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stack(
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: AppColors.primarySoft,
                      backgroundImage: w?.avatarUrl != null
                          ? NetworkImage(w!.avatarUrl!)
                          : null,
                      child: w?.avatarUrl == null
                          ? Text(
                              (w?.fullName.isNotEmpty == true
                                      ? w!.fullName[0]
                                      : 'W')
                                  .toUpperCase(),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                color: AppColors.primaryDark,
                                fontSize: 18,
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
                            border: Border.all(color: Colors.white, width: 1.8),
                          ),
                          child: const Icon(Icons.check,
                              size: 10, color: Colors.white),
                        ),
                      ),
                  ],
                ),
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
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(width: 3),
                          const Icon(Icons.star_rounded,
                              size: 18, color: AppColors.starGold),
                        ],
                      ),
                      const SizedBox(height: 3),
                      if (w?.city.isNotEmpty == true)
                        Row(
                          children: [
                            const Icon(
                              Icons.location_on_outlined,
                              size: 13.5,
                              color: AppColors.textSecondary,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              w!.city,
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          SoftPill(
                              text: '${w?.reliabilityScore ?? 100}% Reliability'),
                          if (w?.isUniStudent == true)
                            SoftPill.uniStudent('Uni Student'),
                        ],
                      ),
                      if (w != null && w.skills.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 5,
                          runSpacing: 5,
                          children: w.skills
                              .map((skill) => SoftPill(text: skill))
                              .toList(),
                        ),
                      ],
                      if (w != null && w.quickBadges.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 5,
                          runSpacing: 5,
                          children: w.quickBadges
                              .map(
                                (badge) => Container(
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
                                    badge,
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
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _openWhatsApp(w),
                    icon: const Icon(Icons.chat_bubble_outline_rounded,
                        size: 16, color: AppColors.primaryDark),
                    label: const Text('Chat'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: app.status == 'accepted'
                      ? ElevatedButton(
                          onPressed: () => _updateStatus(app, 'completed'),
                          style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primaryDark),
                          child: const Text('Mark Done ✓'),
                        )
                      : app.status == 'completed'
                          ? OutlinedButton(
                              onPressed: null,
                              child: const Text('Completed ✓'),
                            )
                          : ElevatedButton(
                              onPressed: () => _updateStatus(app, 'accepted'),
                              child: const Text('Accept'),
                            ),
                ),
              ],
            ),
          ],
        ),
      );
    }).toList();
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
          child: const Text(
            'Save your most reliable workers here to invite them again quickly!',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
      ];
    }

    return _favoriteCrew.map((w) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 22,
              backgroundColor: AppColors.primarySoft,
              child: Text(
                w.fullName.isNotEmpty ? w.fullName[0].toUpperCase() : 'W',
                style: const TextStyle(
                    fontWeight: FontWeight.w800, color: AppColors.primaryDark),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(w.fullName,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    '${w.reliabilityScore}% Reliability • ${w.ratingAvg.toStringAsFixed(1)} ★',
                    style: const TextStyle(
                        fontSize: 12.5, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            OutlinedButton(
              onPressed: () => _openWhatsApp(w),
              child: const Text('WhatsApp'),
            ),
          ],
        ),
      );
    }).toList();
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
