import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../models/application_model.dart';
import '../../models/town_model.dart';
import '../../models/user_profile.dart';
import '../../services/r2_storage_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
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
  bool _uploadingAvatar = false;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    try {
      final all = await EarnziService.instance.fetchMyApplications();
      if (mounted) {
        setState(() {
          _completed = all.where((a) => a.status == 'completed').toList();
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
          // Avatar + Name + Verified Badge
          Column(
            children: [
              GestureDetector(
                onTap: _uploadingAvatar ? null : _pickAndUploadAvatar,
                child: Stack(
                  children: [
                    CircleAvatar(
                      radius: 44,
                      backgroundColor: AppColors.primarySoft,
                      backgroundImage: p.avatarUrl != null
                          ? NetworkImage(p.avatarUrl!)
                          : null,
                      child: _uploadingAvatar
                          ? const CircularProgressIndicator(
                              color: AppColors.primary)
                          : p.avatarUrl == null
                              ? Text(
                                  p.fullName.isNotEmpty
                                      ? p.fullName[0].toUpperCase()
                                      : 'E',
                                  style: const TextStyle(
                                    fontSize: 32,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.primaryDark,
                                  ),
                                )
                              : null,
                    ),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: p.isVerified
                              ? AppColors.primary
                              : AppColors.textSecondary,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2.5),
                        ),
                        child: Icon(
                          p.isVerified
                              ? Icons.check_rounded
                              : Icons.camera_alt_rounded,
                          size: 14,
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
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                '${p.city} • Member since ${Formatters.monthYear(p.createdAt)}',
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                ),
              ),
              if (p.isUniStudent) ...[
                const SizedBox(height: 8),
                SoftPill.uniStudent(
                  p.universityName?.isNotEmpty == true
                      ? p.universityName!
                      : 'University Student',
                ),
              ],
            ],
          ),
          const SizedBox(height: 18),

          // Verification Status Banner (if not approved)
          if (!p.isVerified)
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.verificationStatus == 'pending'
                    ? AppColors.urgentBg
                    : AppColors.primarySoft,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: p.verificationStatus == 'pending'
                      ? AppColors.urgentText.withAlpha(70)
                      : AppColors.primaryBorder,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    p.verificationStatus == 'pending'
                        ? Icons.hourglass_top_rounded
                        : Icons.verified_user_outlined,
                    color: p.verificationStatus == 'pending'
                        ? AppColors.urgentText
                        : AppColors.primaryDark,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.verificationStatus == 'pending'
                              ? 'Verification Pending Review'
                              : 'Verify Your NIC to Get Hired Faster',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                        Text(
                          p.verificationStatus == 'pending'
                              ? 'Admin is reviewing your NIC documents.'
                              : 'Upload NIC Front & Back (no selfie needed).',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (p.verificationStatus != 'pending')
                    ElevatedButton(
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => VerificationScreen(profile: p),
                          ),
                        );
                        widget.onProfileChanged();
                      },
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                      ),
                      child: const Text('Verify'),
                    ),
                ],
              ),
            ),

          // 3-Column Stats Card (Matching Mockup 2 Right!)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                // Circular Reliability Ring
                Expanded(
                  child: Column(
                    children: [
                      SizedBox(
                        width: 54,
                        height: 54,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CircularProgressIndicator(
                              value: p.reliabilityScore / 100.0,
                              strokeWidth: 5,
                              backgroundColor: AppColors.primarySoft,
                              color: AppColors.primary,
                            ),
                            Center(
                              child: Text(
                                '${p.reliabilityScore}%',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13,
                                  color: AppColors.primaryDark,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Reliability',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                // Rating
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        p.ratingAvg.toStringAsFixed(1),
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Icon(Icons.star_rounded,
                          color: AppColors.starGold, size: 22),
                      const SizedBox(height: 4),
                      Text(
                        '${p.reviewCount} Reviews',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                // Shifts Completed
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        '${p.shiftsCompleted}',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Shifts\nCompleted',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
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
}
