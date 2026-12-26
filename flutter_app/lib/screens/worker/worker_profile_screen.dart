import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../config/worker_skills.dart';
import '../../models/application_model.dart';
import '../../models/reliability_event_model.dart';
import '../../models/town_model.dart';
import '../../models/user_profile.dart';
import '../../services/r2_storage_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/phase2_worker_cards.dart';
import '../../widgets/skill_tags_selector.dart';
import '../../widgets/trust_badges.dart';
import '../../widgets/verified_badge.dart';
import 'verification_screen.dart';

/// Worker Profile Screen matching Mockup 2 (Right Phone).
class WorkerProfileScreen extends StatefulWidget {
  final UserProfile profile;
  final VoidCallback onProfileChanged;
  final VoidCallback onSignOut;
  final VoidCallback? onSwitchDemoRole;

  const WorkerProfileScreen({
    super.key,
    required this.profile,
    required this.onProfileChanged,
    required this.onSignOut,
    this.onSwitchDemoRole,
  });

  @override
  State<WorkerProfileScreen> createState() => _WorkerProfileScreenState();
}

class _WorkerProfileScreenState extends State<WorkerProfileScreen> {
  List<ApplicationModel> _completed = [];
  List<ReliabilityEventModel> _scoreHistory = [];
  bool _uploadingAvatar = false;
  bool _nudgeDismissed = false;
  bool _togglingStandby = false;
  late bool _standbyEnabled;

  @override
  void initState() {
    super.initState();
    _standbyEnabled = widget.profile.standbyAlertsEnabled;
    _loadHistory();
  }

  @override
  void didUpdateWidget(covariant WorkerProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile.standbyAlertsEnabled !=
        widget.profile.standbyAlertsEnabled) {
      _standbyEnabled = widget.profile.standbyAlertsEnabled;
    }
  }

  Future<void> _toggleStandby(bool enabled) async {
    setState(() {
      _togglingStandby = true;
      _standbyEnabled = enabled;
    });
    try {
      await EarnziService.instance.setStandbyAlertsEnabled(enabled);
      widget.onProfileChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              enabled
                  ? '⚡ Urgent Standby Alerts enabled!'
                  : 'Urgent Standby Alerts turned off.',
            ),
            backgroundColor: enabled ? AppColors.emerald : AppColors.primaryDark,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _standbyEnabled = !enabled);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: AppColors.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _togglingStandby = false);
    }
  }

  Future<void> _loadHistory() async {
    try {
      final results = await Future.wait([
        EarnziService.instance.fetchMyApplications(),
        EarnziService.instance.fetchMyReliabilityHistory(limit: 20),
      ]);
      if (mounted) {
        final all = results[0] as List<ApplicationModel>;
        final hist = results[1] as List<ReliabilityEventModel>;
        setState(() {
          _completed = all.where((a) => a.status == 'completed').toList();
          _scoreHistory = hist;
        });
      }
    } catch (_) {}
  }

  Future<void> _pickAndUploadAvatar() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 800,
      maxHeight: 800,
      imageQuality: 72,
    );
    if (picked == null) return;

    setState(() => _uploadingAvatar = true);
    try {
      final bytes = await picked.readAsBytes();
      final url = await R2StorageService.instance.uploadPublicAvatar(
        bytes: bytes,
        contentType: 'image/jpeg',
      );
      await EarnziService.instance.updateProfile({'avatar_url': url});
      widget.onProfileChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Profile photo updated!'),
            backgroundColor: AppColors.primaryDark,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Upload failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  Future<void> _changeHomeTown() async {
    final List<SriLankaTown> towns =
        await EarnziService.instance.fetchSriLankaTowns();
    if (!mounted) return;
    final searchCtrl = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final filtered =
              towns.where((t) => t.matchesQuery(searchCtrl.text)).toList();
          return SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.72,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Set Saved Home Town',
                        style: TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Used automatically as your fallback location whenever GPS is off.',
                        style: TextStyle(
                            fontSize: 12.5, color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: searchCtrl,
                        onChanged: (_) => setModalState(() {}),
                        decoration: const InputDecoration(
                          hintText: 'Search town (English or සිංහල)...',
                          prefixIcon: Icon(Icons.search_rounded),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: AppColors.border),
                Expanded(
                  child: ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) =>
                        const Divider(height: 1, color: AppColors.border),
                    itemBuilder: (_, i) {
                      final t = filtered[i];
                      return ListTile(
                        leading: const Icon(Icons.home_outlined,
                            color: AppColors.primary),
                        title: Text(
                          '${t.nameEn} • ${t.nameSi}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text('${t.district} District'),
                        onTap: () async {
                          Navigator.pop(ctx);
                          await EarnziService.instance.saveHomeTown(t);
                          widget.onProfileChanged();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Home Town saved as ${t.nameEn}!'),
                                backgroundColor: AppColors.emerald,
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                          }
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    Future<void>.delayed(
      const Duration(milliseconds: 350),
      searchCtrl.dispose,
    );
  }

  Future<void> _editSkillsAndBadges() async {
    final p = widget.profile;
    final selectedSkills = p.skills.take(WorkerSkillCatalog.maxSkills).toSet();
    final selectedLangs = p.languages.toSet();
    bool hasBike = p.hasBike;
    bool hasLicense = p.hasLicense;
    final selectedAvail = p.availability.toSet();
    bool saving = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.84,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 12, 10),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Edit Skill Tags & Quick Badges',
                        style: TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: saving ? null : () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppColors.border),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: SkillTagsSelector(
                    selectedSkills: selectedSkills,
                    selectedLanguages: selectedLangs,
                    hasBike: hasBike,
                    hasLicense: hasLicense,
                    selectedAvailability: selectedAvail,
                    onToggleSkill: (skill) {
                      setModalState(() {
                        if (selectedSkills.contains(skill)) {
                          selectedSkills.remove(skill);
                        } else if (selectedSkills.length <
                            WorkerSkillCatalog.maxSkills) {
                          selectedSkills.add(skill);
                        }
                      });
                    },
                    onToggleLanguage: (lang) => setModalState(() {
                      if (selectedLangs.contains(lang)) {
                        selectedLangs.remove(lang);
                      } else {
                        selectedLangs.add(lang);
                      }
                    }),
                    onChangedBike: (v) => setModalState(() => hasBike = v),
                    onChangedLicense: (v) => setModalState(() => hasLicense = v),
                    onToggleAvailability: (opt) => setModalState(() {
                      if (selectedAvail.contains(opt)) {
                        selectedAvail.remove(opt);
                      } else {
                        selectedAvail.add(opt);
                      }
                    }),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
                decoration: const BoxDecoration(
                  color: AppColors.surface,
                  border: Border(top: BorderSide(color: AppColors.border)),
                ),
                child: SafeArea(
                  top: false,
                  child: SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: (saving || selectedSkills.isEmpty)
                          ? null
                          : () async {
                              setModalState(() => saving = true);
                              try {
                                await EarnziService.instance.updateProfile({
                                  'skills': selectedSkills.toList(),
                                  'languages': selectedLangs.toList(),
                                  'has_bike': hasBike,
                                  'has_license': hasLicense,
                                  'availability': selectedAvail.toList(),
                                });
                                widget.onProfileChanged();
                                if (ctx.mounted) Navigator.pop(ctx);
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Skills & badges updated!'),
                                      backgroundColor: AppColors.emerald,
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              } catch (e) {
                                if (ctx.mounted) {
                                  setModalState(() => saving = false);
                                }
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('Could not save: $e'),
                                      backgroundColor: AppColors.danger,
                                    ),
                                  );
                                }
                              }
                            },
                      child: saving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: Colors.white,
                              ),
                            )
                          : const Text('Save Changes'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleCompleteProfileNow(UserProfile p) async {
    if (!p.hasAvatar) {
      await _pickAndUploadAvatar();
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VerificationScreen(profile: p),
      ),
    );
    widget.onProfileChanged();
  }

  String _nudgeSubtitle(UserProfile p) {
    if (!p.hasAvatar && !p.hasNicSubmitted) {
      return 'Add Photo & NIC to get hired 2x faster';
    }
    if (!p.hasAvatar) {
      return 'Add a Profile Photo to get hired 2x faster';
    }
    return 'Verify your NIC to get hired 2x faster';
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('My Profile'),
        centerTitle: true,
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.settings_outlined),
            onSelected: (value) async {
              if (value == 'verify') {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => VerificationScreen(profile: p),
                  ),
                );
                widget.onProfileChanged();
              } else if (value == 'home_town') {
                await _changeHomeTown();
              } else if (value == 'switch_role' &&
                  widget.onSwitchDemoRole != null) {
                widget.onSwitchDemoRole!();
              } else if (value == 'logout') {
                await EarnziService.instance.signOut();
                widget.onSignOut();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'verify',
                child: Text('NIC & Student Verification'),
              ),
              const PopupMenuItem(
                value: 'home_town',
                child: Text('Change Saved Home Town'),
              ),
              if (widget.onSwitchDemoRole != null)
                const PopupMenuItem(
                  value: 'switch_role',
                  child: Text('Switch to Employer Preview'),
                ),
              const PopupMenuItem(
                value: 'logout',
                child: Text('Sign Out',
                    style: TextStyle(color: AppColors.danger)),
              ),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Hero Gradient Banner with Verification Badges & 3 Glass Stat Tiles
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: Ez.hero,
              borderRadius: BorderRadius.circular(Ez.rSheet),
              boxShadow: Ez.e3,
            ),
            child: Column(
              children: [
                GestureDetector(
                  onTap: _uploadingAvatar ? null : _pickAndUploadAvatar,
                  child: Stack(
                    children: [
                      CircleAvatar(
                        radius: 42,
                        backgroundColor: Colors.white.withValues(alpha: 0.2),
                        backgroundImage: p.avatarUrl != null
                            ? NetworkImage(p.avatarUrl!)
                            : null,
                        child: _uploadingAvatar
                            ? const CircularProgressIndicator(
                                color: Colors.white,
                              )
                            : p.avatarUrl == null
                                ? Text(
                                    p.fullName.isNotEmpty
                                        ? p.fullName[0].toUpperCase()
                                        : 'E',
                                    style: const TextStyle(
                                      fontSize: 30,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  )
                                : null,
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: p.isVerified ? Ez.money : Ez.primary,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2.2),
                          ),
                          child: Icon(
                            p.isVerified
                                ? Icons.check_rounded
                                : Icons.camera_alt_rounded,
                            size: 13,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  p.fullName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${p.city} • Member since ${Formatters.monthYear(p.createdAt)}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.white.withValues(alpha: 0.85),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.center,
                  children: [
                    if (p.isVerified)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Ez.glassTile(alpha: 0.16),
                          borderRadius: BorderRadius.circular(Ez.rChip),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.verified_rounded,
                              size: 14,
                              color: Ez.mintOnBlue,
                            ),
                            SizedBox(width: 4),
                            Text(
                              'NIC Verified',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (p.isUniStudent)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Ez.glassTile(alpha: 0.14),
                          borderRadius: BorderRadius.circular(Ez.rChip),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.school_rounded,
                              size: 14,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              p.universityName?.isNotEmpty == true
                                  ? p.universityName!
                                  : 'Uni Student',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    WorkerTierBadge.fromProfile(p, compact: false),
                    if (p.onTimeStreak > 0)
                      StreakBadge(streak: p.onTimeStreak, compact: false),
                  ],
                ),
                const SizedBox(height: 16),
                // Three Glass Stat Tiles (show "New" instead of 0% or 0 stars)
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          vertical: 12,
                          horizontal: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Ez.glassTile(alpha: 0.14),
                          borderRadius: BorderRadius.circular(Ez.rControl),
                        ),
                        child: Column(
                          children: [
                            Text(
                              '${p.shiftsCompleted}',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                fontFeatures: EzText.tabular,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Shifts',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Colors.white.withValues(alpha: 0.85),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          vertical: 12,
                          horizontal: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Ez.glassTile(alpha: 0.14),
                          borderRadius: BorderRadius.circular(Ez.rControl),
                        ),
                        child: Column(
                          children: [
                            Text(
                              p.shiftsCompleted == 0
                                  ? 'New'
                                  : '${p.reliabilityScore}%',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                fontFeatures: EzText.tabular,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'On-time',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Colors.white.withValues(alpha: 0.85),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          vertical: 12,
                          horizontal: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Ez.glassTile(alpha: 0.14),
                          borderRadius: BorderRadius.circular(Ez.rControl),
                        ),
                        child: Column(
                          children: [
                            Text(
                              p.reviewCount == 0
                                  ? 'New'
                                  : '${p.ratingAvg.toStringAsFixed(1)}★',
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                fontFeatures: EzText.tabular,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Rating',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: Colors.white.withValues(alpha: 0.85),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Non-Blocking Progressive Profile-Strength Nudge
          if (p.completionPercent < 100 && !_nudgeDismissed)
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.primaryBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.auto_awesome_rounded,
                        color: AppColors.primary,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Profile ${p.completionPercent}% Complete',
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: p.completionPercent / 100.0,
                      minHeight: 6,
                      backgroundColor: Colors.white,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _nudgeSubtitle(p),
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => setState(() => _nudgeDismissed = true),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.textSecondary,
                        ),
                        child: const Text('Verify Later'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: () => _handleCompleteProfileNow(p),
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                        ),
                        child: const Text('Complete Now'),
                      ),
                    ],
                  ),
                ],
              ),
            )
          else if (!p.isVerified && p.verificationStatus == 'pending')
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.urgentBg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppColors.urgentText.withAlpha(70),
                ),
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.hourglass_top_rounded,
                    color: AppColors.urgentText,
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Verification Pending Review',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                        Text(
                          'Admin is reviewing your NIC documents.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

          // Urgent Standby Alerts Opt-In Toggle
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: StandbyOptInCard(
              enabled: _standbyEnabled,
              busy: _togglingStandby,
              onChanged: _toggleStandby,
            ),
          ),

          // Skill Tags & Quick Badges Card
          Container(
            margin: const EdgeInsets.only(bottom: 14),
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
                    const Expanded(
                      child: Text(
                        'Skill Tags & Quick Badges',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _editSkillsAndBadges,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        foregroundColor: AppColors.primary,
                      ),
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: const Text('Edit'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                InkWell(
                  onTap: _changeHomeTown,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.home_outlined,
                          size: 16,
                          color: AppColors.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Home Town: ${p.city}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: AppColors.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (p.skills.isEmpty)
                  TextButton.icon(
                    onPressed: _editSkillsAndBadges,
                    icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                    label: const Text('Tap to add your Skill Tags'),
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: p.skills
                        .map((skill) => SoftPill(text: skill))
                        .toList(),
                  ),
                if (p.quickBadges.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: p.quickBadges
                        .map(
                          (badge) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.emeraldSoft,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: const Color(0xFFA7F3D0),
                              ),
                            ),
                            child: Text(
                              badge,
                              style: const TextStyle(
                                fontSize: 11.5,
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

          // Worker Trust, Tier, On-Time Streak & Next-Tier Progress Card (Feature 1.5)
          _buildTrustDashboardCard(p),
          const SizedBox(height: 14),

          // Transparent Reliability & Streak Score History
          _buildScoreHistoryCard(),
          const SizedBox(height: 14),

          // Total Earned Card (Matching Mockup 2 Right!)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Total Earned',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  Formatters.lkr(p.totalEarned),
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Last 30 Days: ${Formatters.lkr(p.totalEarned * 0.4)}',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Recent Completed Shifts
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: _completed.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(18),
                    child: Text(
                      'Your completed shifts will be listed here.',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  )
                : Column(
                    children: List.generate(_completed.length, (i) {
                      final s = _completed[i].shift;
                      return Column(
                        children: [
                          ListTile(
                            title: Text(
                              s?.title ?? 'Shift',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 14.5),
                            ),
                            subtitle: Text(
                              s?.venueName ?? '',
                              style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppColors.textSecondary),
                            ),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  Formatters.lkr(s?.payAmount ?? 0),
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800),
                                ),
                                const Text(
                                  'Completed ✓',
                                  style: TextStyle(
                                    color: AppColors.primary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (i < _completed.length - 1)
                            const Divider(height: 1, color: AppColors.border),
                        ],
                      );
                    }),
                  ),
          ),
          if (widget.onSwitchDemoRole != null) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: widget.onSwitchDemoRole,
              icon: const Icon(Icons.swap_horiz_rounded),
              label: const Text('Switch to Employer Dashboard Preview'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTrustDashboardCard(UserProfile p) {
    final tierStyle = TierStyle.forProfile(p);
    final next = NextTierProgress.compute(p);

    return Container(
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
              const Expanded(
                child: Text(
                  'Trust & Tier Dashboard',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              WorkerTierBadge.fromProfile(p, compact: true),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            tierStyle.subtitle,
            style: const TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 14),

          // 4-Metric Trust Strip: Reliability Ring, Rating, Streak, Completed
          Row(
            children: [
              Expanded(
                child: Column(
                  children: [
                    SizedBox(
                      width: 52,
                      height: 52,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          CircularProgressIndicator(
                            value: p.isNewWorker
                                ? (p.shiftsCompleted / 3.0).clamp(0.08, 1.0)
                                : (p.reliabilityScore / 100.0).clamp(0.0, 1.0),
                            strokeWidth: 5,
                            backgroundColor: AppColors.primarySoft,
                            color: AppColors.primary,
                          ),
                          Center(
                            child: Text(
                              p.isNewWorker ? 'New' : '${p.reliabilityScore}%',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 12,
                                color: AppColors.primaryDark,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Reliability',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      p.reviewCount == 0
                          ? 'New'
                          : p.ratingAvg.toStringAsFixed(1),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Icon(Icons.star_rounded,
                        color: AppColors.starGold, size: 19),
                    const SizedBox(height: 3),
                    Text(
                      '${p.reviewCount} Rating${p.reviewCount == 1 ? '' : 's'}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          Icons.local_fire_department_rounded,
                          color: Color(0xFFEA580C),
                          size: 20,
                        ),
                        Text(
                          '${p.onTimeStreak}',
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFC2410C),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'On-Time\nStreak',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      '${p.shiftsCompleted}',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Shifts\nDone',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),
          const Divider(height: 1, color: AppColors.border),
          const SizedBox(height: 12),

          // Next-Tier Progress Bar & Remaining Requirements
          Text(
            next.headline,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: next.progress,
              minHeight: 7,
              backgroundColor: AppColors.primarySoft,
              color: next.nextTierName == null
                  ? AppColors.emerald
                  : AppColors.primary,
            ),
          ),
          if (next.remainingChecklist.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final req in next.remainingChecklist)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Row(
                  children: [
                    const Icon(
                      Icons.radio_button_unchecked_rounded,
                      size: 13,
                      color: AppColors.textMuted,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        req,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 6),
          const Text(
            'Reliability is calculated over your last 20 shifts (max 1 shift/day per same employer counts toward Tier & Reliability).',
            style: TextStyle(
              fontSize: 11,
              color: AppColors.textMuted,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildScoreHistoryCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.history_rounded, size: 18, color: AppColors.primary),
              SizedBox(width: 7),
              Text(
                'Transparent Score History',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_scoreHistory.isEmpty)
            const Text(
              'Every completed shift, arrival check, streak update, and zero-penalty cancellation will appear here clearly.',
              style: TextStyle(
                fontSize: 12.5,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            )
          else
            Column(
              children: List.generate(_scoreHistory.length, (i) {
                final ev = _scoreHistory[i];
                final Color dotColor;
                final IconData icon;
                if (!ev.isScored) {
                  dotColor = AppColors.textSecondary;
                  icon = Icons.shield_outlined;
                } else if (ev.isPositive) {
                  dotColor = AppColors.emerald;
                  icon = Icons.check_circle_rounded;
                } else {
                  dotColor = ev.eventType == 'completed_late'
                      ? AppColors.urgentText
                      : AppColors.danger;
                  icon = ev.eventType == 'completed_late'
                      ? Icons.schedule_rounded
                      : Icons.error_outline_rounded;
                }

                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: dotColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Icon(icon, size: 17, color: dotColor),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ev.summary,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${Formatters.timeAgo(ev.createdAt)}'
                                  '${ev.scoreAfter != null ? ' • Score: ${ev.scoreAfter}%' : ''}'
                                  '${ev.streakAfter != null ? ' • Streak: ${ev.streakAfter}' : ''}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!ev.isScored)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.background,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: AppColors.border),
                              ),
                              child: const Text(
                                'No Penalty',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (i < _scoreHistory.length - 1)
                      const Divider(height: 1, color: AppColors.border),
                  ],
                );
              }),
            ),
        ],
      ),
    );
  }
}
