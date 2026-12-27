import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import '../../models/user_profile.dart';
import '../../services/r2_storage_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';

/// ID Verification Screen (PDPA-ready for 1 Jan 2027 rules):
/// - Plain-language Privacy Notice before NIC upload (purpose, legal basis,
///   private storage behind short-lived authenticated links, logged admin access)
/// - Explicit consent checkbox recorded before upload
/// - NIC Front + NIC Back required (NO selfie required)
/// - Optional University Student ID (Workers) or Business Registration BR (Employers)
class VerificationScreen extends StatefulWidget {
  final UserProfile profile;
  const VerificationScreen({super.key, required this.profile});

  @override
  State<VerificationScreen> createState() => _VerificationScreenState();
}

class _VerificationScreenState extends State<VerificationScreen> {
  final _nicNumberCtrl = TextEditingController();
  final _uniCtrl = TextEditingController();
  final _businessCtrl = TextEditingController();

  Uint8List? _nicFrontBytes;
  Uint8List? _nicBackBytes;
  Uint8List? _extraDocBytes; // Uni Student ID or Business BR
  bool _isUniStudent = false;
  String _employerType = 'business';
  bool _pdpaConsentAccepted = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _isUniStudent = widget.profile.isUniStudent;
    _uniCtrl.text = widget.profile.universityName ?? '';
    _businessCtrl.text = widget.profile.businessName ?? '';
    _employerType = widget.profile.employerType ?? 'business';
  }

  @override
  void dispose() {
    _nicNumberCtrl.dispose();
    _uniCtrl.dispose();
    _businessCtrl.dispose();
    super.dispose();
  }

  String _detectImageMime(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45) {
      return 'image/webp';
    }
    return 'image/jpeg';
  }

  Future<void> _pickImage(String slot) async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1400,
      maxHeight: 1400,
      imageQuality: 75,
    );
    if (picked == null || !mounted) return;
    final bytes = await picked.readAsBytes();
    if (!mounted) return;
    if (bytes.lengthInBytes > 5 * 1024 * 1024) {
      _msg('Please choose a smaller image (under 5 MB).', isError: true);
      return;
    }
    setState(() {
      if (slot == 'front') _nicFrontBytes = bytes;
      if (slot == 'back') _nicBackBytes = bytes;
      if (slot == 'extra') _extraDocBytes = bytes;
    });
  }

  Future<void> _submit() async {
    if (!_pdpaConsentAccepted) {
      HapticFeedback.vibrate();
      _msg(
        'Please confirm that you understand the NIC Privacy Notice before uploading.',
        isError: true,
      );
      return;
    }
    final normalizedNic =
        _nicNumberCtrl.text.trim().toUpperCase().replaceAll(RegExp(r'\s+'), '');
    final validSlNic = RegExp(r'^(\d{9}[VX]|\d{12})$').hasMatch(normalizedNic);
    if (!validSlNic) {
      HapticFeedback.vibrate();
      _msg(
        'Enter a valid Sri Lankan NIC (e.g. 200112345678 or 981234567V).',
        isError: true,
      );
      return;
    }
    if (_nicFrontBytes == null || _nicBackBytes == null) {
      HapticFeedback.vibrate();
      _msg('Please upload both NIC Front and NIC Back photos.', isError: true);
      return;
    }

    setState(() => _submitting = true);
    try {
      final frontKey = await R2StorageService.instance.uploadPrivateDoc(
        bytes: _nicFrontBytes!,
        docType: 'nic_front',
        contentType: _detectImageMime(_nicFrontBytes!),
      );
      final backKey = await R2StorageService.instance.uploadPrivateDoc(
        bytes: _nicBackBytes!,
        docType: 'nic_back',
        contentType: _detectImageMime(_nicBackBytes!),
      );

      String? studentIdKey;
      String? brDocKey;
      final includeExtra = widget.profile.isEmployer
          ? _employerType == 'business'
          : _isUniStudent;
      if (_extraDocBytes != null && includeExtra) {
        if (widget.profile.isEmployer) {
          brDocKey = await R2StorageService.instance.uploadPrivateDoc(
            bytes: _extraDocBytes!,
            docType: 'br_doc',
            contentType: _detectImageMime(_extraDocBytes!),
          );
        } else {
          studentIdKey = await R2StorageService.instance.uploadPrivateDoc(
            bytes: _extraDocBytes!,
            docType: 'student_id',
            contentType: _detectImageMime(_extraDocBytes!),
          );
        }
      }

      await EarnziService.instance.submitVerification(
        nicNumber: _nicNumberCtrl.text,
        nicFrontKey: frontKey,
        nicBackKey: backKey,
        studentIdKey: studentIdKey,
        brDocKey: brDocKey,
        employerType: widget.profile.isEmployer ? _employerType : null,
        businessName: widget.profile.isEmployer ? _businessCtrl.text : null,
        isUniStudent: !widget.profile.isEmployer && _isUniStudent,
        universityName: !widget.profile.isEmployer ? _uniCtrl.text : null,
      );

      if (!mounted) return;
      HapticFeedback.mediumImpact();
      _msg('Verification submitted! Our team will review your documents shortly.');
      Navigator.pop(context, true);
    } catch (e) {
      HapticFeedback.vibrate();
      _msg('Submission failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _msg(String text, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: isError ? AppColors.danger : AppColors.primaryDark,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEmp = widget.profile.isEmployer;
    final status = widget.profile.verificationStatus;

    // Prevent accidental destructive re-submission over Approved or Pending verification
    if (widget.profile.isVerified || status == 'approved' || status == 'pending') {
      final isApproved = widget.profile.isVerified || status == 'approved';
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(title: const Text('Identity Verification')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isApproved
                          ? Icons.verified_rounded
                          : Icons.hourglass_top_rounded,
                      size: 54,
                      color: isApproved ? AppColors.emerald : AppColors.amber,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      isApproved
                          ? 'Identity Verified'
                          : 'Verification Under Review',
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      isApproved
                          ? 'Your Sri Lankan NIC has been verified and safely archived in private storage.'
                          : 'Our team is reviewing your NIC documents. You will be notified as soon as verification completes.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: AppColors.textSecondary,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return PopScope(
      canPop: !_submitting,
      child: Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Identity Verification')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (status == 'rejected' &&
              (widget.profile.verificationNote ?? '').trim().isNotEmpty) ...[
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.dangerSoft,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFFCA5A5)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: AppColors.danger,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Previous submission needs correction',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: AppColors.danger,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          widget.profile.verificationNote!.trim(),
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textPrimary,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          // PDPA Plain-Language Privacy Notice (Sri Lanka Personal Data Protection Act)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.primaryBorder),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.privacy_tip_outlined,
                      color: AppColors.primaryDark,
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'NIC Privacy Notice (PDPA Sri Lanka)',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 8),
                Text(
                  '• Why we collect this: To verify your identity and protect workers and employers from fraud before your first booking.\n'
                  '• Legal basis: Your explicit consent and safety verification required to use EarnZI.\n'
                  '• How it is protected: Stored in private encrypted storage behind authenticated access. Never shown publicly. Every admin view is watermarked and logged.\n'
                  '• Your rights: You may request access, correction, or account data review by contacting EarnZI support.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Explicit PDPA Consent Checkbox
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _pdpaConsentAccepted
                    ? AppColors.primary
                    : AppColors.border,
              ),
            ),
            child: CheckboxListTile(
              value: _pdpaConsentAccepted,
              onChanged: (v) =>
                  setState(() => _pdpaConsentAccepted = v ?? false),
              activeColor: AppColors.primary,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text(
                'I consent to EarnZI securely storing and reviewing my NIC documents solely for identity verification and platform safety.',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                  height: 1.4,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          TextField(
            controller: _nicNumberCtrl,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'NIC Number',
              hintText: 'e.g. 200123456789 or 981234567V',
              prefixIcon: Icon(Icons.badge_outlined),
            ),
          ),
          const SizedBox(height: 14),

          Row(
            children: [
              Expanded(
                child: _DocUploadBox(
                  title: 'NIC Front *',
                  bytes: _nicFrontBytes,
                  onTap: () => _pickImage('front'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _DocUploadBox(
                  title: 'NIC Back *',
                  bytes: _nicBackBytes,
                  onTap: () => _pickImage('back'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          if (!isEmp) ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              activeTrackColor: AppColors.primary,
              thumbColor: const WidgetStatePropertyAll(Colors.white),
              title: const Text(
                'University Student Badge (Optional)',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
              ),
              subtitle:
                  const Text('Employers love hiring verified uni students'),
              value: _isUniStudent,
              onChanged: (v) => setState(() => _isUniStudent = v),
            ),
            if (_isUniStudent) ...[
              TextField(
                controller: _uniCtrl,
                decoration: const InputDecoration(
                  labelText: 'University Name',
                  hintText: 'e.g. University of Sri Jayewardenepura',
                ),
              ),
              const SizedBox(height: 12),
              _DocUploadBox(
                title: 'University Student ID (Optional)',
                bytes: _extraDocBytes,
                onTap: () => _pickImage('extra'),
              ),
            ],
          ] else ...[
            const Text(
              'Employer Account Type',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ChoiceChip(
                    label: const Text('Business / Cafe / Shop'),
                    selected: _employerType == 'business',
                    selectedColor: AppColors.primarySoft,
                    onSelected: (_) =>
                        setState(() => _employerType = 'business'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    label: const Text('Individual'),
                    selected: _employerType == 'individual',
                    selectedColor: AppColors.primarySoft,
                    onSelected: (_) =>
                        setState(() => _employerType = 'individual'),
                  ),
                ),
              ],
            ),
            if (_employerType == 'business') ...[
              const SizedBox(height: 12),
              TextField(
                controller: _businessCtrl,
                decoration: const InputDecoration(
                  labelText: 'Business / Brand Name',
                ),
              ),
              const SizedBox(height: 12),
              _DocUploadBox(
                title: 'Business Registration / Proof (Optional)',
                bytes: _extraDocBytes,
                onTap: () => _pickImage('extra'),
              ),
            ],
          ],

          const SizedBox(height: 24),
          ElevatedButton(
            onPressed: _submitting ? null : _submit,
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(double.infinity, 52),
            ),
            child: _submitting
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2.5,
                    ),
                  )
                : const Text('Submit for Verification'),
          ),
        ],
      ),
      ),
    );
  }
}

class _DocUploadBox extends StatelessWidget {
  final String title;
  final Uint8List? bytes;
  final VoidCallback onTap;

  const _DocUploadBox({
    required this.title,
    required this.bytes,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 132,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: bytes != null ? AppColors.primary : AppColors.border,
            width: bytes != null ? 1.8 : 1.2,
          ),
        ),
        child: bytes != null
            ? ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.memory(bytes!, fit: BoxFit.cover),
                    Positioned(
                      right: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: AppColors.primary,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.check_rounded,
                          size: 14,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.upload_file_rounded,
                    size: 30,
                    color: AppColors.primary,
                  ),
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  const Text(
                    'Tap to choose photo',
                    style: TextStyle(fontSize: 11, color: AppColors.textMuted),
                  ),
                ],
              ),
      ),
    );
  }
}
