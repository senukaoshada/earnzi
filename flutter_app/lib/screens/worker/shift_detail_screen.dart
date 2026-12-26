import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/shift_model.dart';
import '../../models/user_profile.dart';
import '../../services/map_launcher_service.dart';
import '../../services/supabase_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/ez_components.dart';
import '../../widgets/quick_signup_sheet.dart';
import '../../widgets/shift_card.dart';
import '../../widgets/trust_badges.dart';
import '../../widgets/verified_badge.dart';

/// Shift Details & Map Sheet:
/// - Physical shifts with coordinates use a DraggableScrollableSheet (0.3 / 0.6 / 0.9)
///   over an interactive OpenStreetMap view:
///   collapsed shows venue, distance, time, pay; expanded adds landmark, meals,
///   transport, dress code/requirements & secondary "Open in Maps" button.
/// - Sticky action bar above SafeArea.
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
  RealtimeChannel? _shiftChannel;

  @override
  void initState() {
    super.initState();
    _shift = widget.shift;
    _applied = widget.alreadyApplied;
    _saved = EarnziService.instance.isShiftSaved(_shift.id);
    _shiftChannel = EarnziService.instance.subscribeToShiftsRealtime((row) {
      if (!mounted) return;
      if (row['id']?.toString() != _shift.id) return;
      final newFilled = (row['slots_filled'] as num?)?.toInt();
      final newTotal = (row['slots_total'] as num?)?.toInt();
      final newStatus = row['status']?.toString();
      setState(() {
        _shift = _shift.copyWith(
          slotsFilled: newFilled ?? _shift.slotsFilled,
          slotsTotal: newTotal ?? _shift.slotsTotal,
          status: newStatus ?? _shift.status,
        );
      });
    });
  }

  @override
  void dispose() {
    EarnziService.instance.unsubscribeChannel(_shiftChannel);
    super.dispose();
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
      onGoogleOAuthStarted: () {
        if (mounted) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      },
    );
  }

  Future<void> _apply() async {
    if (!EarnziService.instance.isLoggedIn) {
      await _promptGuestAuth();
      return;
    }

    HapticFeedback.selectionClick();
    setState(() => _submitting = true);
    try {
      final res = await EarnziService.instance.bookShiftSlot(_shift.id);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      final autoBooked = res['auto_booked'] == true;
      final showNudge = res['instant_book_nudge'] == true;
      final shiftsNeeded =
          (res['shifts_needed_for_gold'] as num?)?.toInt() ?? 10;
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
            ? 'Applied to Pending Review! Complete $shiftsNeeded more shift${shiftsNeeded == 1 ? '' : 's'} with 90%+ Reliability to unlock Gold Tier.'
            : 'Applied to Pending Review! Maintain 90%+ Reliability to unlock Gold Tier.';
      } else {
        snackMsg =
            'Application sent! You will be notified once the employer accepts you.';
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(snackMsg),
          backgroundColor: autoBooked ? Ez.money : Ez.primaryDeep,
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: showNudge ? 5 : 4),
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      HapticFeedback.vibrate();
      // Refresh shift state in case another worker took the last slot
      try {
        final refreshed = await EarnziService.instance.fetchShiftById(_shift.id);
        if (refreshed != null && mounted) {
          setState(() => _shift = refreshed);
        }
      } catch (_) {}
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: Ez.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _openInMapsGetDirections() async {
    await MapLauncherService.openShiftDirections(context, _shift);
  }

  void _reportShiftDialog() {
    final reasonCtrl = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Report Suspicious Shift', style: EzText.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Jobs asking for registration fees or deposits are strictly banned on EarnZI.',
              style: EzText.body.copyWith(color: Ez.inkSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Reason',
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
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Ez.danger),
            onPressed: () async {
              final reason = reasonCtrl.text.trim();
              if (reason.isEmpty) return;
              Navigator.pop(ctx);
              try {
                await EarnziService.instance.reportShift(_shift.id, reason);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Report submitted. Thank you for keeping EarnZI safe.',
                      ),
                      backgroundColor: Ez.primaryDeep,
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        e.toString().replaceFirst('Exception: ', ''),
                      ),
                      backgroundColor: Ez.danger,
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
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

  Widget _buildDetailContent(ShiftModel s, {ScrollController? controller}) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header: Category tile + Title + Venue/Distance + Emerald Pay
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            EzCategoryTile(
              category: s.category,
              workMode: s.workMode,
              size: 48,
            ),
            const SizedBox(width: Ez.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.title, style: EzText.title),
                  const SizedBox(height: 3),
                  Text(
                    s.distanceKm != null
                        ? '${s.venueName} • ${ShiftCard.formatDistance(s.distanceKm!)} away'
                        : '${s.venueName} • ${s.city}',
                    style: const TextStyle(
                      fontSize: 13.5,
                      color: Ez.inkSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: Ez.s8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  Formatters.lkr(s.payAmount),
                  softWrap: false,
                  style: EzText.moneyInline.copyWith(fontSize: 20),
                ),
                Text(
                  '${Formatters.lkr(s.hourlyRate)}/hr',
                  softWrap: false,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Ez.inkMuted,
                    fontWeight: FontWeight.w600,
                    fontFeatures: EzText.tabular,
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: Ez.s12),

        // Time & Slots Summary Row
        Row(
          children: [
            const Icon(
              Icons.access_time_rounded,
              size: 16,
              color: Ez.inkSecondary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${Formatters.shortDate(s.shiftDate)} • ${Formatters.cleanTimeText(s.startTime)} – ${Formatters.cleanTimeText(s.endTime)}',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: Ez.ink,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: Ez.s8),

        // Compact Status & Verification Badges
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (s.isUrgent) const EzUrgentChip(),
            if (s.isInstantBook) const InstantBookBadge(compact: false),
            if (!s.employerVerified)
              const SoftPill(
                text: 'Unverified employer',
                bgColor: Ez.warningSoft,
                textColor: Ez.warningFg,
                icon: Icons.info_outline_rounded,
              ),
            if (s.employerVerified)
              VerifiedPartnerLabel(label: 'Verified • ${s.employerName}'),
            SoftPill(
              text: s.isFull
                  ? 'Full'
                  : '${s.slotsRemaining} of ${s.slotsTotal} slots open',
              bgColor: s.isFull || s.isLowSlots ? Ez.dangerSoft : Ez.tint,
              textColor:
                  s.isFull || s.isLowSlots ? Ez.danger : Ez.primaryDeep,
            ),
          ],
        ),

        const SizedBox(height: Ez.s16),
        const Divider(color: Ez.divider),
        const SizedBox(height: Ez.s12),

        // Landmark / Address + Secondary "Open in Maps"
        if (s.workMode == 'physical') ...[
          if (s.address.isNotEmpty) ...[
            const Text('Landmark & Address', style: EzText.cardTitle),
            const SizedBox(height: 4),
            Text(
              s.address,
              style: EzText.body.copyWith(color: Ez.inkSecondary),
            ),
            const SizedBox(height: Ez.s12),
          ],
          OutlinedButton.icon(
            onPressed: _openInMapsGetDirections,
            icon: const Icon(Icons.directions_rounded, size: 18),
            label: const Text('Open in Maps'),
          ),
          const SizedBox(height: Ez.s16),
        ],

        // Perks: Transport, Meals, Direct Payout info
        const Text('Perks & Payout', style: EzText.cardTitle),
        const SizedBox(height: Ez.s8),
        if (s.mealsIncluded)
          const _PerkRow(
            icon: Icons.restaurant_rounded,
            label: 'Meals provided during shift',
          ),
        if (s.transportAllowance)
          const _PerkRow(
            icon: Icons.directions_car_rounded,
            label: 'Transport allowance included',
          ),
        if (s.workMode == 'online')
          const _PerkRow(
            icon: Icons.laptop_mac_rounded,
            label: 'Remote shift (Start Work & Submit Work in-app)',
          ),
        const _PerkRow(
          icon: Icons.payments_outlined,
          label: 'Direct payout via Cash or Bank Transfer once hours are approved',
        ),

        const SizedBox(height: Ez.s16),
        const Text('Shift Details', style: EzText.cardTitle),
        const SizedBox(height: 6),
        Text(
          s.description.isEmpty
              ? 'Assist our team with shift duties smoothly and professionally.'
              : s.description,
          style: EzText.body.copyWith(color: Ez.inkSecondary),
        ),
        const SizedBox(height: Ez.s16),

        const Text('Dress Code & Requirements', style: EzText.cardTitle),
        const SizedBox(height: 6),
        Text(
          s.requirements.isEmpty
              ? 'Neat casual attire, punctual arrival, and friendly attitude.'
              : s.requirements,
          style: EzText.body.copyWith(color: Ez.inkSecondary),
        ),
        const SizedBox(height: 32),
      ],
    );

    if (controller == null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        child: content,
      );
    }

    return ListView(
      controller: controller,
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 32),
      children: [
        Center(
          child: Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: Ez.divider,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        content,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _shift;
    final showInteractiveMapSheet =
        s.workMode == 'physical' && s.hasCoordinates;

    return Scaffold(
      backgroundColor: Ez.canvas,
      appBar: AppBar(
        title: const Text('Shift Details'),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: 'Report suspicious post',
            onPressed: () {
              if (widget.isGuest || !EarnziService.instance.isLoggedIn) {
                _promptGuestAuth();
                return;
              }
              _reportShiftDialog();
            },
            icon: const Icon(Icons.flag_outlined, color: Ez.inkSecondary),
          ),
          IconButton(
            tooltip: 'Save shift',
            onPressed: () async {
              if (!EarnziService.instance.isLoggedIn) {
                await _promptGuestAuth();
                return;
              }
              try {
                await EarnziService.instance.toggleSaveShift(s.id);
                if (mounted) {
                  setState(() => _saved = EarnziService.instance.isShiftSaved(s.id));
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        e.toString().replaceFirst('Exception: ', ''),
                      ),
                      backgroundColor: Ez.danger,
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                }
              }
            },
            icon: Icon(
              _saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
              color: _saved ? Ez.primary : Ez.ink,
            ),
          ),
        ],
      ),
      body: showInteractiveMapSheet
          ? Stack(
              children: [
                // Full Map Backdrop
                Positioned.fill(
                  child: FlutterMap(
                    options: MapOptions(
                      initialCenter: LatLng(s.lat!, s.lng!),
                      initialZoom: 15.6,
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
                            width: 48,
                            height: 48,
                            alignment: Alignment.topCenter,
                            child: const Icon(
                              Icons.location_pin,
                              size: 46,
                              color: Ez.primary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const Positioned(
                  right: 12,
                  top: 12,
                  child: OsmAttributionBadge(),
                ),

                // DraggableScrollableSheet at 0.25, 0.55, 0.92
                DraggableScrollableSheet(
                  initialChildSize: 0.55,
                  minChildSize: 0.25,
                  maxChildSize: 0.92,
                  snap: true,
                  snapSizes: const [0.25, 0.55, 0.92],
                  builder: (ctx, scrollCtrl) => Container(
                    decoration: const BoxDecoration(
                      color: Ez.surface,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(Ez.rSheet),
                      ),
                      boxShadow: Ez.e3,
                    ),
                    child: _buildDetailContent(s, controller: scrollCtrl),
                  ),
                ),
              ],
            )
          : Container(
              color: Ez.surface,
              child: _buildDetailContent(s),
            ),
      // Sticky Action Bar above SafeArea
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Ez.surface,
          border: Border(top: BorderSide(color: Ez.divider)),
          boxShadow: Ez.e2,
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(
              children: [
                if (s.workMode == 'physical') ...[
                  OutlinedButton.icon(
                    onPressed: _openInMapsGetDirections,
                    icon: const Icon(Icons.directions_rounded, size: 18),
                    label: const Text('Maps'),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: FilledButton(
                    onPressed:
                        (_applied || s.isFull || _submitting) ? null : _apply,
                    style: s.isFull && !_applied
                        ? FilledButton.styleFrom(
                            disabledBackgroundColor: Ez.dangerSoft,
                            disabledForegroundColor: Ez.danger,
                            minimumSize: const Size(double.infinity, 50),
                          )
                        : FilledButton.styleFrom(
                            minimumSize: const Size(double.infinity, 50),
                          ),
                    child: _submitting
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2.4,
                            ),
                          )
                        : Text(
                            _applied
                                ? 'Applied'
                                : (s.isFull ? 'Shift Full' : 'Apply for Shift'),
                          ),
                  ),
                ),
              ],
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: Ez.primaryDeep),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: Ez.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
