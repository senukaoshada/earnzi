import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/shift_model.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/verified_badge.dart';

/// Shift Details Screen matching Mockup 2 (Center Phone).
class ShiftDetailScreen extends StatefulWidget {
  final ShiftModel shift;
  final bool alreadyApplied;

  const ShiftDetailScreen({
    super.key,
    required this.shift,
    this.alreadyApplied = false,
  });

  @override
  State<ShiftDetailScreen> createState() => _ShiftDetailScreenState();
}

class _ShiftDetailScreenState extends State<ShiftDetailScreen> {
  late bool _applied;
  bool _saved = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _applied = widget.alreadyApplied;
    _saved = EarnziService.instance.isShiftSaved(widget.shift.id);
  }

  Future<void> _apply() async {
    setState(() => _submitting = true);
    try {
      await EarnziService.instance.applyToShift(widget.shift.id);
      if (!mounted) return;
      setState(() {
        _applied = true;
        _submitting = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Application sent! You will be notified once accepted.'),
          backgroundColor: AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _openMaps() async {
    final query = Uri.encodeComponent(
        '${widget.shift.venueName}, ${widget.shift.address}, ${widget.shift.city}, Sri Lanka');
    final url = widget.shift.mapUrl?.isNotEmpty == true
        ? widget.shift.mapUrl!
        : 'https://www.google.com/maps/search/?api=1&query=$query';
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _reportShiftDialog() {
    final reasonCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Report Suspicious Shift'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Jobs asking for registration fees or deposits are strictly banned on EarnZI.',
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'Describe the issue...',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () async {
              if (reasonCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx);
              await EarnziService.instance
                  .reportShift(widget.shift.id, reasonCtrl.text);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Report submitted. Thank you for keeping EarnZI safe!'),
                  ),
                );
              }
            },
            child: const Text('Submit Report'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.shift;

    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        title: const Text('Shift Details'),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Report Scam',
            onPressed: _reportShiftDialog,
            icon: const Icon(Icons.flag_outlined, color: AppColors.textSecondary),
          ),
          IconButton(
            tooltip: 'Save Shift',
            onPressed: () async {
              await EarnziService.instance.toggleSaveShift(s.id);
              setState(() => _saved = !_saved);
            },
            icon: Icon(
              _saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
              color: _saved ? AppColors.primary : AppColors.textPrimary,
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 100),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              s.title,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${s.venueName}${s.address.isNotEmpty ? ' • ${s.address}' : ''}',
              style: const TextStyle(
                fontSize: 13.5,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            if (s.employerVerified)
              VerifiedPartnerLabel(label: 'Verified Partner • ${s.employerName}'),

            const SizedBox(height: 18),

            // Big Pay Section
            Text(
              Formatters.lkr(s.payAmount),
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
                color: AppColors.textPrimary,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${s.durationHours.toStringAsFixed(s.durationHours % 1 == 0 ? 0 : 1)} Hours (${Formatters.lkr(s.hourlyRate)}/hr) • ${s.slotsFilled}/${s.slotsTotal} Filled',
              style: const TextStyle(
                fontSize: 13.5,
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 12),

            Row(
              children: [
                const Icon(Icons.access_time_rounded,
                    size: 18, color: AppColors.textSecondary),
                const SizedBox(width: 8),
                Text(
                  '${Formatters.shortDate(s.shiftDate)}, ${s.startTime} - ${s.endTime}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),

            if (s.isUrgent) ...[
              const SizedBox(height: 12),
              SoftPill.urgent('Urgent Shift'),
            ],

            const SizedBox(height: 16),

            // Perks List (Matching Mockup 2 Center)
            if (s.mealsIncluded)
              const _PerkRow(
                  icon: Icons.restaurant_rounded, label: 'Meals Provided'),
            if (s.transportAllowance)
              const _PerkRow(
                  icon: Icons.directions_car_rounded,
                  label: 'Transport Allowance'),
            if (s.instantPayout)
              const _PerkRow(
                  icon: Icons.bolt_rounded, label: 'Instant Payout'),
            if (s.workMode == 'online')
              const _PerkRow(
                  icon: Icons.laptop_mac_rounded, label: 'Online / Remote Work'),

            const SizedBox(height: 16),

            // Location Map Preview Card
            if (s.workMode == 'physical')
              InkWell(
                onTap: _openMaps,
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  height: 118,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFEAF2FF), Color(0xFFDCEBFF)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: const BoxDecoration(
                              color: AppColors.primary,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.location_on_rounded,
                                color: Colors.white, size: 24),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Open ${s.city} Location in Google Maps',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

            const SizedBox(height: 22),

            const Text(
              'Job Description',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              s.description.isEmpty
                  ? 'Assist our team with shift duties smoothly and professionally.'
                  : s.description,
              style: const TextStyle(
                fontSize: 14,
                height: 1.5,
                color: AppColors.textSecondary,
              ),
            ),

            const SizedBox(height: 18),

            const Text(
              'Requirements',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              s.requirements.isEmpty
                  ? 'Punctual, reliable, and friendly attitude.'
                  : s.requirements,
              style: const TextStyle(
                fontSize: 14,
                height: 1.5,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.border)),
          ),
          child: SizedBox(
            height: 52,
            child: ElevatedButton(
              onPressed: (_applied || _submitting) ? null : _apply,
              child: _submitting
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 2.5),
                    )
                  : Text(
                      _applied ? 'Already Applied ✓' : 'One-Tap Apply',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PerkRow extends StatelessWidget {
  final IconData icon;
  final String label;

  const _PerkRow({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.primary),
          const SizedBox(width: 10),
          Text(
            label,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
