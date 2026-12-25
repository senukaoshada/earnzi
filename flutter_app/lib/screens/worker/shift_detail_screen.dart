import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../models/shift_model.dart';
import '../../models/user_profile.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/quick_signup_sheet.dart';
import '../../widgets/shift_card.dart';
import '../../widgets/trust_badges.dart';
import '../../widgets/verified_badge.dart';

/// Shift Details Screen with exact OpenStreetMap destination preview,
/// free "Open in Maps / Get Directions" action, guest quick sign-up prompt,
/// and atomic slot booking.
class ShiftDetailScreen extends StatefulWidget {
  final ShiftModel shift;
  final bool alreadyApplied;
  final bool isGuest;
  final void Function({bool signUp})? onOpenAuth;
  final ValueChanged<UserProfile>? onAuthenticated;

  const ShiftDetailScreen({
    super.key,
    required this.shift,
    this.alreadyApplied = false,
    this.isGuest = false,
    this.onOpenAuth,
    this.onAuthenticated,
  });

  @override
  State<ShiftDetailScreen> createState() => _ShiftDetailScreenState();
}

class _ShiftDetailScreenState extends State<ShiftDetailScreen> {
  late ShiftModel _shift;
  late bool _applied;
  bool _saved = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _shift = widget.shift;
    _applied = widget.alreadyApplied;
    _saved = EarnziService.instance.isShiftSaved(_shift.id);
  }

  Future<void> _promptGuestAuth() async {
    await showQuickSignUpSheet(
      context: context,
      shift: _shift,
      onChooseEmailSignUp: () {
        Navigator.of(context).popUntil((route) => route.isFirst);
        widget.onOpenAuth?.call(signUp: true);
      },
      onChooseSignIn: () {
        Navigator.of(context).popUntil((route) => route.isFirst);
        widget.onOpenAuth?.call(signUp: false);
      },
      onDemoAuthenticated: (profile) {
        Navigator.of(context).popUntil((route) => route.isFirst);
        widget.onAuthenticated?.call(profile);
      },
    );
  }

  Future<void> _apply() async {
    if (widget.isGuest || !EarnziService.instance.isLoggedIn) {
      await _promptGuestAuth();
      return;
    }

    setState(() => _submitting = true);
    try {
      final res = await EarnziService.instance.bookShiftSlot(_shift.id);
      if (!mounted) return;
      final autoBooked = res['auto_booked'] == true;
      final showNudge = res['instant_book_nudge'] == true;
      final shiftsNeeded = (res['shifts_needed_for_gold'] as num?)?.toInt() ?? 10;
      final nextFilled = (res['slots_filled'] as num?)?.toInt() ??
          (autoBooked ? _shift.slotsFilled + 1 : _shift.slotsFilled);
      final nextStatus = res['status']?.toString() ??
          (nextFilled >= _shift.slotsTotal ? 'filled' : _shift.status);
      setState(() {
        _shift = _shift.copyWith(slotsFilled: nextFilled, status: nextStatus);
        _applied = true;
        _submitting = false;
      });
      final String snackMsg;
      if (autoBooked) {
        snackMsg =
            'Instant Booked! Your slot is confirmed immediately — check My Shifts.';
      } else if (showNudge) {
        snackMsg = shiftsNeeded > 0
            ? 'Applied to Pending Review! Complete $shiftsNeeded more shift${shiftsNeeded == 1 ? '' : 's'} with 90%+ Reliability to unlock Gold Tier & Instant Booking.'
            : 'Applied to Pending Review! Maintain 90%+ Reliability to unlock Gold Tier & Instant Booking.';
      } else {
        snackMsg =
            'Application sent! You will be notified once the employer accepts you.';
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(snackMsg),
          backgroundColor: autoBooked ? AppColors.emerald : AppColors.primaryDark,
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: showNudge ? 5 : 4),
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
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  /// Launches the device's native maps app directly to exact `lat, lng` coordinates
  /// with zero paid API keys required.
  Future<void> _openInMapsGetDirections() async {
    final Uri uri;
    if (_shift.hasCoordinates) {
      uri = Uri.parse(
        'https://www.google.com/maps/dir/?api=1&destination=${_shift.lat},${_shift.lng}',
      );
    } else if (_shift.mapUrl?.isNotEmpty == true) {
      uri = Uri.parse(_shift.mapUrl!);
    } else {
      final query = Uri.encodeComponent(
        '${_shift.venueName}, ${_shift.address}, ${_shift.city}, Sri Lanka',
      );
      uri = Uri.parse('https://www.google.com/maps/search/?api=1&query=$query');
    }

    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else if (_shift.hasCoordinates) {
      // Fallback to OpenStreetMap directions URL
      final osm = Uri.parse(
        'https://www.openstreetmap.org/?mlat=${_shift.lat}&mlon=${_shift.lng}#map=16/${_shift.lat}/${_shift.lng}',
      );
      await launchUrl(osm, mode: LaunchMode.externalApplication);
    }
  }

  void _reportShiftDialog() {
    final reasonCtrl = TextEditingController();
    showDialog<void>(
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
                  .reportShift(_shift.id, reasonCtrl.text);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'Report submitted. Thank you for keeping EarnZI safe!',
                    ),
                  ),
                );
              }
            },
            child: const Text('Submit Report'),
          ),
        ],
      ),
    ).whenComplete(() {
      Future<void>.delayed(
        const Duration(milliseconds: 350),
        reasonCtrl.dispose,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = _shift;

    return Scaffold(
      backgroundColor: AppColors.surface,
      appBar: AppBar(
        title: const Text('Shift Details'),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Report Scam',
            onPressed: () {
              if (widget.isGuest || !EarnziService.instance.isLoggedIn) {
                _promptGuestAuth();
                return;
              }
              _reportShiftDialog();
            },
            icon:
                const Icon(Icons.flag_outlined, color: AppColors.textSecondary),
          ),
          IconButton(
            tooltip: 'Save Shift',
            onPressed: () async {
              if (widget.isGuest || !EarnziService.instance.isLoggedIn) {
                await _promptGuestAuth();
                return;
              }
              await EarnziService.instance.toggleSaveShift(s.id);
              if (mounted) setState(() => _saved = !_saved);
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
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (s.isInstantBook) const InstantBookBadge(compact: false),
                if (s.employerVerified)
                  VerifiedPartnerLabel(
                    label: 'Verified Partner • ${s.employerName}',
                  ),
                if (s.distanceKm != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: ShiftCard.distanceStyle(s.distanceKm!).bg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${ShiftCard.formatDistance(s.distanceKm!)} away',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: ShiftCard.distanceStyle(s.distanceKm!).fg,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 18),

            // Big LKR Pay & Live Slots
            Text(
              Formatters.lkr(s.payAmount),
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
                color: AppColors.primaryDark,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${s.durationHours.toStringAsFixed(s.durationHours % 1 == 0 ? 0 : 1)} Hours (${Formatters.lkr(s.hourlyRate)}/hr) • ${s.isFull ? 'FULL' : '${s.slotsRemaining} of ${s.slotsTotal} slots remaining'}',
              style: TextStyle(
                fontSize: 13.5,
                color: s.isFull || s.isLowSlots
                    ? AppColors.danger
                    : AppColors.textSecondary,
                fontWeight: FontWeight.w600,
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

            if (s.isInstantBook) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.emeraldSoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFA7F3D0)),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.bolt_rounded,
                      size: 18,
                      color: Color(0xFF047857),
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Instant Book enabled: Gold & Pro workers are confirmed automatically. Silver, Bronze & New workers can still apply normally into Pending Review.',
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.35,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF047857),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            if (s.isUrgent) ...[
              const SizedBox(height: 12),
              SoftPill.urgent('Urgent Shift'),
            ],

            const SizedBox(height: 16),

            // Perks & Allowances (only when available)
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

            // Exact Destination OSM Map Preview + Free "Open in Maps / Get Directions"
            if (s.workMode == 'physical') ...[
              const Text(
                'Exact Workplace Location',
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.border),
                  color: AppColors.background,
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (s.hasCoordinates)
                      SizedBox(
                        height: 165,
                        child: FlutterMap(
                          options: MapOptions(
                            initialCenter: LatLng(s.lat!, s.lng!),
                            initialZoom: 15.8,
                            interactionOptions: const InteractionOptions(
                              flags: InteractiveFlag.none,
                            ),
                            onTap: (_, __) => _openInMapsGetDirections(),
                          ),
                          children: [
                            TileLayer(
                              urlTemplate:
                                  'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                              userAgentPackageName: 'com.earnzi.earnzi',
                            ),
                            MarkerLayer(
                              markers: [
                                Marker(
                                  point: LatLng(s.lat!, s.lng!),
                                  width: 44,
                                  height: 44,
                                  alignment: Alignment.topCenter,
                                  child: const Icon(
                                    Icons.location_pin,
                                    size: 42,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (s.hasCoordinates)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                '${s.venueName} (${s.lat!.toStringAsFixed(5)}, ${s.lng!.toStringAsFixed(5)})',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          OutlinedButton.icon(
                            onPressed: _openInMapsGetDirections,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.primaryDark,
                              side: const BorderSide(
                                  color: AppColors.primaryBorder),
                              backgroundColor: AppColors.primarySoft,
                            ),
                            icon: const Icon(Icons.directions_rounded, size: 19),
                            label: const Text('Open in Maps / Get Directions'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
            ],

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
              onPressed: (_applied || s.isFull || _submitting) ? null : _apply,
              style: s.isFull && !_applied
                  ? ElevatedButton.styleFrom(
                      disabledBackgroundColor: AppColors.dangerSoft,
                      disabledForegroundColor: AppColors.danger,
                    )
                  : null,
              child: _submitting
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 2.5),
                    )
                  : Text(
                      _applied
                          ? 'Applied ✓'
                          : (s.isFull ? 'Shift FULL' : 'One-Tap Apply'),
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
