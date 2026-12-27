import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../../config/worker_skills.dart';
import '../../models/reliability_event_model.dart';
import '../../models/town_model.dart';
import '../../models/user_profile.dart';
import '../../services/notification_service.dart';
import '../../services/r2_storage_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/notifications_sheet.dart';
import '../../widgets/phase2_worker_cards.dart';
import '../../widgets/skill_tags_selector.dart';
import '../../widgets/trust_badges.dart';
import 'verification_screen.dart';

/// Worker Profile Screen matching AFTER mockup #1 & Blueprint Section 4:
/// - Gradient header with left-aligned "Profile", notification bell & settings gear,
///   and avatar overlapping the lower curved edge
/// - Verified tick ONLY when server verification passed (isVerified && approved)
/// - Name, city & member-since, self-declared university pill, clickable Bronze Tier >
/// - 3 clean stat tiles: Shifts done, Rating ("New" if none), Show-up rate ("New" if 0 shifts)
/// - Separated Photo card ("Add a photo so employers can recognise you" / "Not now" / "Add Photo")
/// - Separated Verification card (NIC / Student ID)
/// - Urgent Standby Alerts card (amber bolt; coral when ON; requests notification permission)
/// - Grouped tags: Skills (first 6 then "+N more"), Languages, Availability, Self-declared credentials
class WorkerProfileScreen extends StatefulWidget {
  final UserProfile profile;
  final VoidCallback onProfileChanged;
  final VoidCallback onSignOut;
  final VoidCallback? onSwitchDemoRole;
  final int unreadNotifications;
  final VoidCallback? onOpenNotifications;

  const WorkerProfileScreen({
    super.key,
    required this.profile,
    required this.onProfileChanged,
    required this.onSignOut,
    this.onSwitchDemoRole,
    this.unreadNotifications = 0,
    this.onOpenNotifications,
  });

  @override
  State<WorkerProfileScreen> createState() => _WorkerProfileScreenState();
}

class _WorkerProfileScreenState extends State<WorkerProfileScreen> {
  List<ReliabilityEventModel> _scoreHistory = [];
  bool _uploadingAvatar = false;
  bool _photoCardDismissed = false;
  bool _togglingStandby = false;
  bool _showAllSkills = false;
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
    HapticFeedback.selectionClick();
    setState(() {
      _togglingStandby = true;
      _standbyEnabled = enabled;
    });

    String permStatus = 'granted';
    if (enabled) {
      permStatus =
          await NotificationService.instance.requestNotificationPermission();
    }

    try {
      await EarnziService.instance.setStandbyAlertsEnabled(enabled);
      HapticFeedback.mediumImpact();
      widget.onProfileChanged();
      if (mounted) {
        final String msg;
        final Color bg;
        if (enabled && permStatus == 'denied') {
          msg =
              'Standby alerts saved, but notifications are blocked. Enable notifications in phone settings.';
          bg = Ez.warn;
        } else if (enabled) {
          msg = 'Urgent Standby Alerts turned on!';
          bg = Ez.money;
        } else {
          msg = 'Urgent Standby Alerts turned off.';
          bg = Ez.blue;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: bg,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      HapticFeedback.vibrate();
      if (mounted) {
        setState(() => _standbyEnabled = !enabled);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: Ez.danger,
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
      final hist = await EarnziService.instance.fetchMyReliabilityHistory(
        limit: 15,
      );
      if (mounted) {
        setState(() => _scoreHistory = hist);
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
    if (picked == null || !mounted) return;

    setState(() => _uploadingAvatar = true);
    try {
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      if (bytes.lengthInBytes > 3 * 1024 * 1024) {
        throw Exception('Please choose an image under 3 MB.');
      }
      final mime = (bytes.length >= 4 &&
              bytes[0] == 0x89 &&
              bytes[1] == 0x50 &&
              bytes[2] == 0x4E &&
              bytes[3] == 0x47)
          ? 'image/png'
          : (bytes.length >= 12 &&
                  bytes[0] == 0x52 &&
                  bytes[1] == 0x49 &&
                  bytes[8] == 0x57 &&
                  bytes[9] == 0x45)
              ? 'image/webp'
              : 'image/jpeg';
      final url = await R2StorageService.instance.uploadPublicAvatar(
        bytes: bytes,
        contentType: mime,
      );
      await EarnziService.instance.updateProfile({'avatar_url': url});
      HapticFeedback.mediumImpact();
      widget.onProfileChanged();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Profile photo updated!'),
            backgroundColor: Ez.money,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      HapticFeedback.vibrate();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Upload failed: $e'),
            backgroundColor: Ez.danger,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingAvatar = false);
    }
  }

  void _showTierExplainerSheet(UserProfile p) {
    HapticFeedback.selectionClick();
    final tierStyle = TierStyle.forProfile(p);
    final next = NextTierProgress.compute(p);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Ez.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ez.rHero)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          MediaQuery.of(ctx).padding.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Ez.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${p.displayTierLabel} Tier',
                      style: EzText.title,
                    ),
                  ),
                  WorkerTierBadge.fromProfile(p, compact: false),
                ],
              ),
              const SizedBox(height: 4),
              Text(tierStyle.subtitle, style: EzText.meta),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Ez.bg,
                  borderRadius: BorderRadius.circular(Ez.rCard),
                  border: Border.all(color: Ez.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      next.headline,
                      style: EzText.body.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: next.progress,
                        minHeight: 8,
                        backgroundColor: Ez.blueTint,
                        color: next.nextTierName == null ? Ez.money : Ez.blue,
                      ),
                    ),
                    if (next.remainingChecklist.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      for (final req in next.remainingChecklist)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.check_circle_outline_rounded,
                                size: 16,
                                color: Ez.blue,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(req, style: EzText.meta),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Tier roadmap',
                style: EzText.meta.copyWith(
                  fontWeight: FontWeight.w700,
                  color: Ez.ink,
                ),
              ),
              const SizedBox(height: 8),
              const _TierRow(
                name: 'Bronze',
                detail: 'Starting tier for all workers on EarnZI.',
              ),
              const _TierRow(
                name: 'Silver (Reliable)',
                detail: '3+ completed shifts, 85%+ show-up rate, 4.0+ rating.',
              ),
              const _TierRow(
                name: 'Gold',
                detail:
                    '10+ qualifying shifts, 90%+ show-up rate. Unlocks Instant Book & priority.',
              ),
              const _TierRow(
                name: 'Pro',
                detail:
                    '25+ qualifying shifts across 2+ employers, 95%+ show-up rate. 1st priority.',
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Got it'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _changeHomeTown() async {
    final List<SriLankaTown> towns =
        await EarnziService.instance.fetchSriLankaTowns();
    if (!mounted) return;
    final searchCtrl = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Ez.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ez.rHero)),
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
                      Text('Set Home Town', style: EzText.title),
                      const SizedBox(height: 4),
                      Text(
                        'Used automatically as your fallback location when GPS is off.',
                        style: EzText.meta,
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
                const Divider(height: 1, color: Ez.border),
                Expanded(
                  child: ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) =>
                        const Divider(height: 1, color: Ez.border),
                    itemBuilder: (_, i) {
                      final t = filtered[i];
                      return ListTile(
                        leading:
                            const Icon(Icons.home_outlined, color: Ez.blue),
                        title: Text(
                          '${t.nameEn} · ${t.nameSi}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text('${t.district} District'),
                        onTap: () async {
                          Navigator.pop(ctx);
                          await EarnziService.instance.saveHomeTown(t);
                          HapticFeedback.mediumImpact();
                          widget.onProfileChanged();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Home Town saved as ${t.nameEn}!'),
                                backgroundColor: Ez.money,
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
      backgroundColor: Ez.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ez.rHero)),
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
                  color: Ez.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('Edit Skills & Credentials', style: EzText.title),
                    ),
                    IconButton(
                      onPressed: saving ? null : () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Ez.border),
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
                  color: Ez.surface,
                  border: Border(top: BorderSide(color: Ez.border)),
                ),
                child: SafeArea(
                  top: false,
                  child: SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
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
                                HapticFeedback.mediumImpact();
                                widget.onProfileChanged();
                                if (ctx.mounted) Navigator.pop(ctx);
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Profile updated!'),
                                      backgroundColor: Ez.money,
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              } catch (e) {
                                HapticFeedback.vibrate();
                                if (ctx.mounted) {
                                  setModalState(() => saving = false);
                                }
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('Could not save: $e'),
                                      backgroundColor: Ez.danger,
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

  Future<void> _openVerification(UserProfile p) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VerificationScreen(profile: p),
      ),
    );
    widget.onProfileChanged();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final bool serverVerified =
        p.isVerified && p.verificationStatus == 'approved';

    final selfDeclaredCredentials = <String>[
      if (p.hasLicense) 'Driving License',
      if (p.hasBike) 'Own Motorbike',
    ];
    final visibleSkills = _showAllSkills ? p.skills : p.skills.take(6).toList();
    final hiddenSkillCount = (p.skills.length - 6).clamp(0, 99);

    return Scaffold(
      backgroundColor: Ez.bg,
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          // Gradient Header with Overlapping Avatar (Matches AFTER Mockup #1)
          Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.topCenter,
            children: [
              // Curved Royal Blue -> Indigo Header Banner
              ClipPath(
                clipper: _HeaderArcClipper(),
                child: Container(
                  width: double.infinity,
                  height: MediaQuery.of(context).padding.top + 134,
                  decoration: const BoxDecoration(gradient: Ez.hero),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(
                              'Profile',
                              style: EzText.title.copyWith(color: Colors.white),
                            ),
                          ),
                          const Spacer(),
                          if (widget.onOpenNotifications != null)
                            NotificationBellButton(
                              unreadCount: widget.unreadNotifications,
                              onTap: widget.onOpenNotifications!,
                              onDark: true,
                            ),
                          PopupMenuButton<String>(
                            tooltip: 'Profile settings',
                            icon: const Icon(
                              Icons.settings_outlined,
                              color: Colors.white,
                            ),
                            onSelected: (value) async {
                              if (value == 'verify') {
                                await _openVerification(p);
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
                                child: Text(
                                  'Sign Out',
                                  style: TextStyle(color: Ez.danger),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // Overlapping Avatar on the lower edge
              Positioned(
                top: MediaQuery.of(context).padding.top + 74,
                child: GestureDetector(
                  onTap: _uploadingAvatar ? null : _pickAndUploadAvatar,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: Ez.surface,
                          shape: BoxShape.circle,
                          boxShadow: Ez.e1,
                        ),
                        child: CircleAvatar(
                          radius: 40,
                          backgroundColor: Ez.blueTint,
                          backgroundImage: p.hasAvatar
                              ? NetworkImage(p.avatarUrl!)
                              : null,
                          onBackgroundImageError:
                              p.hasAvatar ? (_, __) {} : null,
                          child: _uploadingAvatar
                              ? const CircularProgressIndicator(color: Ez.blue)
                              : !p.hasAvatar
                                  ? Text(
                                      p.fullName.isNotEmpty
                                          ? p.fullName[0].toUpperCase()
                                          : 'E',
                                      style: EzText.display.copyWith(
                                        color: Ez.ink,
                                        fontSize: 30,
                                      ),
                                    )
                                  : null,
                        ),
                      ),
                      // P0 #1: Show verified tick ONLY when server verification passed
                      if (serverVerified)
                        Positioned(
                          right: 2,
                          bottom: 2,
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: Ez.money,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                            child: const Icon(
                              Icons.check_rounded,
                              size: 13,
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 46),

          // Name, Location, Self-Declared University & Clickable Tier Pill
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                Text(
                  p.fullName,
                  textAlign: TextAlign.center,
                  style: EzText.title,
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.location_on_outlined,
                      size: 15,
                      color: Ez.ink2,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      '${p.city} · Member since ${Formatters.monthYear(p.createdAt)}',
                      style: EzText.meta,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (p.isUniStudent)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Ez.blueTint,
                      borderRadius: BorderRadius.circular(Ez.rPill),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.school_rounded,
                          size: 15,
                          color: Ez.indigo,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '${p.universityName?.isNotEmpty == true ? p.universityName! : 'University Student'}${serverVerified ? '' : ' · Self-declared'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: EzText.chip.copyWith(
                              color: Ez.indigo,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                // Clickable Tier Pill (Bronze Tier > explains exact route to Silver)
                InkWell(
                  onTap: () => _showTierExplainerSheet(p),
                  borderRadius: BorderRadius.circular(Ez.rPill),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: TierStyle.forProfile(p).bg,
                      borderRadius: BorderRadius.circular(Ez.rPill),
                      border: Border.all(color: TierStyle.forProfile(p).border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          TierStyle.forProfile(p).icon,
                          size: 15,
                          color: TierStyle.forProfile(p).fg,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${p.displayTierLabel} Tier',
                          style: EzText.chip.copyWith(
                            color: TierStyle.forProfile(p).fg,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 16,
                          color: TierStyle.forProfile(p).fg,
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 18),

                // 3 Stat Tiles: Shifts done, Rating ("New" if none), Show-up rate ("New" if 0 shifts)
                Row(
                  children: [
                    Expanded(
                      child: _ProfileStatCard(
                        label: 'Shifts done',
                        value: '${p.shiftsCompleted}',
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ProfileStatCard(
                        label: 'Rating',
                        value: p.reviewCount == 0
                            ? 'New'
                            : '${p.ratingAvg.toStringAsFixed(1)} ★',
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ProfileStatCard(
                        label: 'Show-up rate',
                        value: p.shiftsCompleted == 0
                            ? 'New'
                            : '${p.reliabilityScore}%',
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: Ez.s16),

                // Separated Profile Photo Card (P1 #13 & #15: no "2x faster", no "Verify Later")
                if (!p.hasAvatar && !_photoCardDismissed)
                  Container(
                    margin: const EdgeInsets.only(bottom: Ez.s12),
                    padding: const EdgeInsets.all(Ez.s16),
                    decoration: BoxDecoration(
                      color: Ez.surface,
                      borderRadius: BorderRadius.circular(Ez.rCard),
                      border: Border.all(color: Ez.border),
                      boxShadow: Ez.e1,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Add a photo so employers can recognise you',
                          style: EzText.body.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                setState(() => _photoCardDismissed = true);
                              },
                              child: const Text('Not now'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: _uploadingAvatar
                                  ? null
                                  : _pickAndUploadAvatar,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 42),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 10,
                                ),
                              ),
                              child: const Text('Add Photo'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                // Separated Verification Card (P1 #15)
                if (!serverVerified)
                  Container(
                    margin: const EdgeInsets.only(bottom: Ez.s12),
                    padding: const EdgeInsets.all(Ez.s16),
                    decoration: BoxDecoration(
                      color: p.verificationStatus == 'pending'
                          ? Ez.warnTint
                          : Ez.surface,
                      borderRadius: BorderRadius.circular(Ez.rCard),
                      border: Border.all(color: Ez.border),
                      boxShadow: Ez.e1,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: p.verificationStatus == 'pending'
                                ? Colors.white
                                : Ez.blueTint,
                            borderRadius: BorderRadius.circular(Ez.rTile),
                          ),
                          child: Icon(
                            p.verificationStatus == 'pending'
                                ? Icons.hourglass_top_rounded
                                : Icons.badge_outlined,
                            color: p.verificationStatus == 'pending'
                                ? Ez.warn
                                : Ez.blue,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                p.verificationStatus == 'pending'
                                    ? 'NIC verification pending'
                                    : 'Verify your identity',
                                style: EzText.body.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                p.verificationStatus == 'pending'
                                    ? 'Admin is reviewing your NIC documents.'
                                    : 'Upload NIC front & back to earn a verified badge.',
                                style: EzText.meta,
                              ),
                            ],
                          ),
                        ),
                        if (p.verificationStatus != 'pending') ...[
                          const SizedBox(width: 8),
                          OutlinedButton(
                            onPressed: () => _openVerification(p),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                            ),
                            child: const Text('Verify'),
                          ),
                        ],
                      ],
                    ),
                  ),

                // Urgent Standby Alerts Card (amber bolt; coral when ON)
                Padding(
                  padding: const EdgeInsets.only(bottom: Ez.s12),
                  child: StandbyOptInCard(
                    enabled: _standbyEnabled,
                    busy: _togglingStandby,
                    onChanged: _toggleStandby,
                  ),
                ),

                // Grouped Tags Card: Skills (6 then +more), Languages, Availability, Self-declared credentials
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: Ez.s12),
                  padding: const EdgeInsets.all(Ez.s16),
                  decoration: BoxDecoration(
                    color: Ez.surface,
                    borderRadius: BorderRadius.circular(Ez.rCard),
                    border: Border.all(color: Ez.border),
                    boxShadow: Ez.e1,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Skills',
                            style: EzText.meta.copyWith(
                              fontWeight: FontWeight.w700,
                              color: Ez.ink,
                            ),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            onPressed: _editSkillsAndBadges,
                            style: TextButton.styleFrom(
                              minimumSize: const Size(0, 36),
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                            ),
                            icon: const Icon(Icons.edit_outlined, size: 15),
                            label: const Text('Edit'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (p.skills.isEmpty)
                        TextButton.icon(
                          onPressed: _editSkillsAndBadges,
                          icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                          label: const Text('Add your skills'),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final skill in visibleSkills)
                              _ProfileTagPill(label: skill),
                            if (!_showAllSkills && hiddenSkillCount > 0)
                              InkWell(
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _showAllSkills = true);
                                },
                                borderRadius: BorderRadius.circular(Ez.rPill),
                                child: _ProfileTagPill(
                                  label: '+$hiddenSkillCount more',
                                  highlighted: true,
                                ),
                              ),
                          ],
                        ),

                      if (p.languages.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text(
                          'Languages',
                          style: EzText.meta.copyWith(
                            fontWeight: FontWeight.w700,
                            color: Ez.ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final lang in p.languages)
                              _ProfileTagPill(label: lang),
                          ],
                        ),
                      ],

                      if (p.availability.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text(
                          'Availability',
                          style: EzText.meta.copyWith(
                            fontWeight: FontWeight.w700,
                            color: Ez.ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final avail in p.availability)
                              _ProfileTagPill(label: avail),
                          ],
                        ),
                      ],

                      if (selfDeclaredCredentials.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text(
                          'Self-declared credentials',
                          style: EzText.meta.copyWith(
                            fontWeight: FontWeight.w700,
                            color: Ez.ink,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final cred in selfDeclaredCredentials)
                              _ProfileTagPill(
                                label: cred,
                                icon: Icons.badge_outlined,
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                // Score History (calm card, border, no shadow)
                if (_scoreHistory.isNotEmpty)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: Ez.s12),
                    padding: const EdgeInsets.all(Ez.s16),
                    decoration: BoxDecoration(
                      color: Ez.surface,
                      borderRadius: BorderRadius.circular(Ez.rCard),
                      border: Border.all(color: Ez.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Reliability History', style: EzText.cardTitle),
                        const SizedBox(height: 8),
                        for (int i = 0; i < _scoreHistory.length; i++) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                Icon(
                                  _scoreHistory[i].isPositive
                                      ? Icons.check_circle_rounded
                                      : Icons.info_outline_rounded,
                                  size: 18,
                                  color: _scoreHistory[i].isPositive
                                      ? Ez.money
                                      : Ez.warn,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _scoreHistory[i].summary,
                                        style: EzText.meta.copyWith(
                                          color: Ez.ink,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Text(
                                        Formatters.timeAgo(
                                          _scoreHistory[i].createdAt,
                                        ),
                                        style: EzText.chip.copyWith(
                                          color: Ez.ink3,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (i < _scoreHistory.length - 1)
                            const Divider(height: 1, color: Ez.border),
                        ],
                      ],
                    ),
                  ),

                if (widget.onSwitchDemoRole != null) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: widget.onSwitchDemoRole,
                      icon: const Icon(Icons.swap_horiz_rounded),
                      label: const Text('Switch to Employer Preview'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderArcClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    final path = Path()
      ..lineTo(0, size.height - 22)
      ..quadraticBezierTo(
        size.width / 2,
        size.height + 16,
        size.width,
        size.height - 22,
      )
      ..lineTo(size.width, 0)
      ..close();
    return path;
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _ProfileStatCard extends StatelessWidget {
  final String label;
  final String value;

  const _ProfileStatCard({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      decoration: BoxDecoration(
        color: Ez.surface,
        borderRadius: BorderRadius.circular(Ez.rCard),
        border: Border.all(color: Ez.border),
        boxShadow: Ez.e1,
      ),
      child: Column(
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: EzText.chip.copyWith(color: Ez.ink2),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: EzText.cardTitle.copyWith(
              fontWeight: FontWeight.w800,
              fontFeatures: EzText.tabular,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProfileTagPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool highlighted;

  const _ProfileTagPill({
    required this.label,
    this.icon,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: highlighted ? Ez.blueTint : Ez.bg,
        borderRadius: BorderRadius.circular(Ez.rPill),
        border: Border.all(color: highlighted ? Ez.blue : Ez.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: Ez.ink2),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: EzText.chip.copyWith(
              color: highlighted ? Ez.blue : Ez.ink,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _TierRow extends StatelessWidget {
  final String name;
  final String detail;

  const _TierRow({required this.name, required this.detail});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              name,
              style: EzText.meta.copyWith(
                fontWeight: FontWeight.w700,
                color: Ez.ink,
              ),
            ),
          ),
          Expanded(child: Text(detail, style: EzText.meta)),
        ],
      ),
    );
  }
}
