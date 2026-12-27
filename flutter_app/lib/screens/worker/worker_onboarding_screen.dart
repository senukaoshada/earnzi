import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../config/worker_skills.dart';
import '../../models/town_model.dart';
import '../../models/user_profile.dart';
import '../../services/r2_storage_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/earnzi_logo.dart';
import '../../widgets/skill_tags_selector.dart';

/// Frictionless Worker Onboarding (Steps 2 & 3 after instant Step 1 Sign-Up):
/// - Step 2: Full Name, WhatsApp/Phone (no OTP), Searchable Home Town (Sri Lankan towns),
///   Optional Profile Photo with lightweight compression + clear "Skip" button.
/// - Step 3: Tap-to-Select 1-8 Skill Tags + 1-Tap Quick Badges -> "Start Finding Shifts".
/// Signed-in workers who leave mid-onboarding are brought back here before applying.
class WorkerOnboardingScreen extends StatefulWidget {
  final UserProfile profile;
  final VoidCallback onCompleted;
  final VoidCallback onSignOut;

  const WorkerOnboardingScreen({
    super.key,
    required this.profile,
    required this.onCompleted,
    required this.onSignOut,
  });

  @override
  State<WorkerOnboardingScreen> createState() => _WorkerOnboardingScreenState();
}

class _WorkerOnboardingScreenState extends State<WorkerOnboardingScreen> {
  // 0 = Step 2 (Quick Setup), 1 = Step 3 (Skill Tags & Quick Badges)
  int _pageIndex = 0;

  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();

  List<SriLankaTown> _towns = SriLankaTown.builtInFallbackTowns;
  SriLankaTown? _selectedTown;

  Uint8List? _localAvatarBytes;
  String? _uploadedAvatarUrl;
  bool _uploadingAvatar = false;
  bool _photoSkipped = false;
  bool _isUniStudent = false;

  // Step 3 state
  final Set<String> _selectedSkills = {};
  final Set<String> _selectedLanguages = {};
  bool _hasBike = false;
  bool _hasLicense = false;
  final Set<String> _selectedAvailability = {};

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.profile;
    final cleanName = p.fullName == 'EarnZI User' ? '' : p.fullName;
    _nameCtrl.text = cleanName;
    _phoneCtrl.text = p.whatsapp.isNotEmpty ? p.whatsapp : p.phone;
    _uploadedAvatarUrl = p.hasAvatar ? p.avatarUrl : null;
    _isUniStudent = p.isUniStudent;
    _selectedSkills.addAll(p.skills.take(WorkerSkillCatalog.maxSkills));
    _selectedLanguages.addAll(p.languages);
    _hasBike = p.hasBike;
    _hasLicense = p.hasLicense;
    _selectedAvailability.addAll(p.availability);
    _loadTowns();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadTowns() async {
    final towns = await EarnziService.instance.fetchSriLankaTowns();
    if (!mounted) return;
    SriLankaTown? matched;
    if (widget.profile.homeTownId != null) {
      for (final t in towns) {
        if (t.id == widget.profile.homeTownId) {
          matched = t;
          break;
        }
      }
    }
    if (matched == null && widget.profile.city.trim().isNotEmpty) {
      final q = widget.profile.city.trim().toLowerCase();
      for (final t in towns) {
        if (t.nameEn.toLowerCase() == q) {
          matched = t;
          break;
        }
      }
    }
    setState(() {
      _towns = towns;
      _selectedTown ??= matched;
    });
  }

  Future<void> _pickProfilePhoto() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 600,
      maxHeight: 600,
      imageQuality: 65, // Lightweight compression for low-data SL networks
    );
    if (picked == null || !mounted) return;

    final bytes = await picked.readAsBytes();
    if (!mounted) return;
    if (bytes.lengthInBytes > 3 * 1024 * 1024) {
      _showSnack('Please choose a smaller image (under 3 MB).', isError: true);
      return;
    }

    final mime = _detectImageMime(bytes, picked.mimeType);

    setState(() {
      _localAvatarBytes = bytes;
      _photoSkipped = false;
      _uploadingAvatar = true;
    });

    try {
      final url = await R2StorageService.instance.uploadPublicAvatar(
        bytes: bytes,
        contentType: mime,
      );
      if (mounted) {
        setState(() {
          _uploadedAvatarUrl = url;
          _uploadingAvatar = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _uploadingAvatar = false);
        _showSnack(
          'Photo upload failed. You can skip and add it later.',
          isError: true,
        );
      }
    }
  }

  Future<void> _openHomeTownPicker() async {
    final searchCtrl = TextEditingController();
    final chosen = await showModalBottomSheet<SriLankaTown>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final filtered =
              _towns.where((t) => t.matchesQuery(searchCtrl.text)).toList();
          return SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.75,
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
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Select Your Home Town',
                        style: TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        'Shows shifts near you automatically even when GPS is off.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: searchCtrl,
                        autofocus: true,
                        onChanged: (_) => setModalState(() {}),
                        decoration: const InputDecoration(
                          hintText:
                              'Search town (e.g. Nugegoda, නුගේගොඩ, Kandy)...',
                          prefixIcon: Icon(Icons.search_rounded),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: AppColors.border),
                Expanded(
                  child: filtered.isEmpty
                      ? const Center(
                          child: Text(
                            'No matching town found.',
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                        )
                      : ListView.separated(
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) =>
                              const Divider(height: 1, color: AppColors.border),
                          itemBuilder: (_, i) {
                            final t = filtered[i];
                            final selected = _selectedTown?.nameEn == t.nameEn;
                            return ListTile(
                              leading: Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: selected
                                      ? AppColors.emeraldSoft
                                      : AppColors.primarySoft,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  Icons.location_on_rounded,
                                  size: 19,
                                  color: selected
                                      ? AppColors.emerald
                                      : AppColors.primary,
                                ),
                              ),
                              title: Text(
                                '${t.nameEn}  •  ${t.nameSi}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: Text(
                                '${t.district} District',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              trailing: selected
                                  ? const Icon(
                                      Icons.check_circle_rounded,
                                      color: AppColors.emerald,
                                    )
                                  : null,
                              onTap: () => Navigator.pop(ctx, t),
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
    if (chosen != null && mounted) {
      setState(() => _selectedTown = chosen);
    }
  }

  void _goToStep3() {
    final name = _nameCtrl.text.trim();
    final digits = _phoneCtrl.text.replaceAll(RegExp(r'[^0-9]'), '');

    if (name.length < 2) {
      _showSnack('Please enter your full name.', isError: true);
      return;
    }
    if (digits.length < 9 || digits.length > 12) {
      _showSnack(
        'Please enter a valid Sri Lankan WhatsApp / Phone number (e.g. 077 123 4567).',
        isError: true,
      );
      return;
    }
    if (_selectedTown == null) {
      _showSnack('Please select your Home Town.', isError: true);
      return;
    }
    if (_uploadingAvatar) {
      _showSnack('Photo is still uploading — please wait a second.');
      return;
    }
    setState(() => _pageIndex = 1);
  }

  void _toggleSkill(String skill) {
    setState(() {
      if (_selectedSkills.contains(skill)) {
        _selectedSkills.remove(skill);
      } else {
        if (_selectedSkills.length >= WorkerSkillCatalog.maxSkills) {
          _showSnack(
            'You can select up to ${WorkerSkillCatalog.maxSkills} skills.',
          );
          return;
        }
        _selectedSkills.add(skill);
      }
    });
  }

  String _detectImageMime(Uint8List bytes, String? fallback) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    final clean = (fallback ?? '').trim().toLowerCase();
    if (clean == 'image/png' || clean == 'image/webp' || clean == 'image/jpeg') {
      return clean;
    }
    return 'image/jpeg';
  }

  Future<void> _finishOnboarding() async {
    if (_selectedSkills.isEmpty) {
      _showSnack('Tap at least 1 skill tag to continue.', isError: true);
      return;
    }
    final town = _selectedTown ?? SriLankaTown.builtInFallbackTowns.first;

    setState(() => _saving = true);
    try {
      await EarnziService.instance.completeWorkerOnboarding(
        fullName: _nameCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        homeTown: town,
        skills: _selectedSkills.toList(),
        languages: _selectedLanguages.toList(),
        hasBike: _hasBike,
        hasLicense: _hasLicense,
        availability: _selectedAvailability.toList(),
        avatarUrl: _photoSkipped ? null : _uploadedAvatarUrl,
        isUniStudent: _isUniStudent,
      );
      if (mounted) {
        widget.onCompleted();
      }
    } catch (e) {
      if (mounted) {
        _showSnack(
          e.toString().replaceFirst('Exception: ', ''),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AppColors.danger : AppColors.primaryDark,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final stepNumber = _pageIndex == 0 ? 2 : 3;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: _pageIndex == 1
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: _saving ? null : () => setState(() => _pageIndex = 0),
              )
            : null,
        title: const EarnziLogo(iconSize: 28, fontSize: 18),
        actions: [
          TextButton(
            onPressed: _saving
                ? null
                : () async {
                    await EarnziService.instance.signOut();
                    widget.onSignOut();
                  },
            child: const Text(
              'Sign Out',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // 3-Step Progress Bar
            Container(
              color: AppColors.surface,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Step $stepNumber of 3',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: Ez.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _pageIndex == 0
                              ? 'About you'
                              : 'Skills & verification',
                          style: const TextStyle(
                            fontSize: 13,
                            color: Ez.inkSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: List.generate(3, (i) {
                      final active = i < stepNumber;
                      return Expanded(
                        child: Container(
                          height: 5,
                          margin: EdgeInsets.only(right: i < 2 ? 6 : 0),
                          decoration: BoxDecoration(
                            color: active ? Ez.primary : Ez.tint,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.border),

            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
                    child: _pageIndex == 0
                        ? _buildStep2QuickSetup()
                        : _buildStep3SkillTags(),
                  ),
                ),
              ),
            ),

            // Fixed Bottom CTA Bar
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                border: Border(top: BorderSide(color: AppColors.border)),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton(
                      onPressed: _saving
                          ? null
                          : (_pageIndex == 0
                              ? _goToStep3
                              : (_selectedSkills.isEmpty
                                  ? null
                                  : _finishOnboarding)),
                      child: _saving
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              _pageIndex == 0
                                  ? 'Next: Pick Skill Tags'
                                  : 'Start Finding Shifts',
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStep2QuickSetup() {
    final hasPhoto =
        !_photoSkipped && (_localAvatarBytes != null || _uploadedAvatarUrl != null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Almost ready to earn!',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'No CV or NIC needed right now — just the basics so employers can contact you.',
          style: TextStyle(
            fontSize: 13.5,
            color: AppColors.textSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 18),

        // Optional Profile Photo Card with clear Skip button
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              GestureDetector(
                onTap: _uploadingAvatar ? null : _pickProfilePhoto,
                child: Stack(
                  children: [
                    CircleAvatar(
                      radius: 30,
                      backgroundColor: AppColors.primarySoft,
                      backgroundImage: !_photoSkipped
                          ? (_localAvatarBytes != null
                              ? MemoryImage(_localAvatarBytes!)
                              : (_uploadedAvatarUrl != null
                                  ? NetworkImage(_uploadedAvatarUrl!)
                                      as ImageProvider
                                  : null))
                          : null,
                      child: _uploadingAvatar
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: AppColors.primary,
                              ),
                            )
                          : (!hasPhoto
                              ? const Icon(
                                  Icons.add_a_photo_outlined,
                                  color: AppColors.primary,
                                  size: 24,
                                )
                              : null),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Profile Photo (Optional)',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _photoSkipped
                          ? 'Skipped — you can add a photo anytime on your Profile.'
                          : (hasPhoto
                              ? 'Looking great! Auto-compressed for fast loading.'
                              : 'Workers with photos get picked faster.'),
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: _uploadingAvatar ? null : _pickProfilePhoto,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: Text(hasPhoto ? 'Change' : 'Upload'),
                  ),
                  TextButton(
                    onPressed: _uploadingAvatar
                        ? null
                        : () => setState(() {
                              _photoSkipped = true;
                              _localAvatarBytes = null;
                            }),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: AppColors.textSecondary,
                    ),
                    child: const Text('Skip'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Full Name
        const Text(
          'Full Name',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _nameCtrl,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            hintText: 'e.g. Kasun Perera',
            prefixIcon: Icon(Icons.person_outline_rounded),
          ),
        ),
        const SizedBox(height: 14),

        // WhatsApp / Phone Number (Regular input — zero SMS OTP)
        const Text(
          'WhatsApp / Phone Number',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _phoneCtrl,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            hintText: '077 123 4567',
            helperText: 'Used by employers to contact you on WhatsApp (no OTP required).',
            prefixIcon: Icon(Icons.phone_outlined),
          ),
        ),
        const SizedBox(height: 14),

        // Searchable Home Town Picker (reuses existing sri_lanka_towns table)
        const Text(
          'Home Town',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        InkWell(
          onTap: _openHomeTownPicker,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _selectedTown != null
                    ? AppColors.primary
                    : AppColors.border,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.location_on_outlined,
                  color: _selectedTown != null
                      ? AppColors.primary
                      : AppColors.textSecondary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _selectedTown != null
                        ? '${_selectedTown!.nameEn} • ${_selectedTown!.nameSi} (${_selectedTown!.district})'
                        : 'Tap to search your town (English / සිංහල)...',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: _selectedTown != null
                          ? FontWeight.w700
                          : FontWeight.w400,
                      color: _selectedTown != null
                          ? AppColors.textPrimary
                          : AppColors.textMuted,
                    ),
                  ),
                ),
                const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Lightweight optional Uni Student toggle (zero extra forms)
        Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border),
          ),
          child: CheckboxListTile(
            value: _isUniStudent,
            onChanged: (v) => setState(() => _isUniStudent = v ?? false),
            activeColor: AppColors.uniBlue,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text(
              'I am a University Student',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            subtitle: const Text(
              'Adds a Uni Student badge on your profile card (optional).',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStep3SkillTags() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'What shifts can you do?',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Zero typing — just tap the roles you want to work.',
          style: TextStyle(
            fontSize: 13.5,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 16),
        SkillTagsSelector(
          selectedSkills: _selectedSkills,
          selectedLanguages: _selectedLanguages,
          hasBike: _hasBike,
          hasLicense: _hasLicense,
          selectedAvailability: _selectedAvailability,
          onToggleSkill: _toggleSkill,
          onToggleLanguage: (lang) => setState(() {
            if (_selectedLanguages.contains(lang)) {
              _selectedLanguages.remove(lang);
            } else {
              _selectedLanguages.add(lang);
            }
          }),
          onChangedBike: (v) => setState(() => _hasBike = v),
          onChangedLicense: (v) => setState(() => _hasLicense = v),
          onToggleAvailability: (opt) => setState(() {
            if (_selectedAvailability.contains(opt)) {
              _selectedAvailability.remove(opt);
            } else {
              _selectedAvailability.add(opt);
            }
          }),
        ),
      ],
    );
  }
}
