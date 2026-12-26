import 'package:flutter/material.dart';
import '../models/shift_model.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';

/// Employer Standby Pool & Optional Direct-Ledger Surge Bonus Trigger Sheet.
/// Used from:
/// 1) T-2h Unconfirmed Worker ("Release & Call Standby")
/// 2) Worker Late Cancel alert banner
/// 3) Mark as Absent backup flow
Future<Map<String, dynamic>?> showStandbyTriggerSheet({
  required BuildContext context,
  required ShiftModel shift,
  String? unconfirmedApplicationId,
  String? unconfirmedWorkerName,
}) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _StandbyTriggerSheet(
      shift: shift,
      unconfirmedApplicationId: unconfirmedApplicationId,
      unconfirmedWorkerName: unconfirmedWorkerName,
    ),
  );
}

class _StandbyTriggerSheet extends StatefulWidget {
  final ShiftModel shift;
  final String? unconfirmedApplicationId;
  final String? unconfirmedWorkerName;

  const _StandbyTriggerSheet({
    required this.shift,
    this.unconfirmedApplicationId,
    this.unconfirmedWorkerName,
  });

  @override
  State<_StandbyTriggerSheet> createState() => _StandbyTriggerSheetState();
}

class _StandbyTriggerSheetState extends State<_StandbyTriggerSheet> {
  static const _radiusOptions = [5.0, 10.0, 15.0];
  static const _bonusPresets = [0.0, 200.0, 300.0, 500.0];

  double _radiusKm = 10.0;
  double _selectedPreset = 0.0;
  bool _useCustomBonus = false;
  final _customBonusCtrl = TextEditingController();
  bool _submitting = false;
  String? _error;

  bool get _isReleaseMode => widget.unconfirmedApplicationId != null;

  @override
  void initState() {
    super.initState();
    if (widget.shift.standbySurgeBonus > 0) {
      if (_bonusPresets.contains(widget.shift.standbySurgeBonus)) {
        _selectedPreset = widget.shift.standbySurgeBonus;
      } else {
        _useCustomBonus = true;
        _customBonusCtrl.text = widget.shift.standbySurgeBonus.round().toString();
      }
    }
  }

  @override
  void dispose() {
    _customBonusCtrl.dispose();
    super.dispose();
  }

  double get _effectiveSurgeBonus {
    if (_useCustomBonus) {
      final parsed =
          double.tryParse(_customBonusCtrl.text.replaceAll(',', '').trim()) ??
              0;
      return parsed > 0 ? parsed : 0;
    }
    return _selectedPreset;
  }

  Future<void> _submit({bool triggerStandby = true}) async {
    if (triggerStandby && _useCustomBonus) {
      final raw = _customBonusCtrl.text.replaceAll(',', '').trim();
      final parsed = double.tryParse(raw);
      if (parsed == null || parsed <= 0) {
        setState(
          () => _error = 'Enter a valid custom Surge Bonus amount in LKR.',
        );
        return;
      }
      if (parsed > 25000) {
        setState(
          () => _error =
              'Surge Bonus cannot exceed Rs. 25,000 per replacement slot.',
        );
        return;
      }
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final bonus = _effectiveSurgeBonus;
      final Map<String, dynamic> res;
      if (_isReleaseMode) {
        res = await EarnziService.instance.employerReleaseUnconfirmedWorker(
          widget.unconfirmedApplicationId!,
          triggerStandby: triggerStandby,
          surgeBonus: bonus,
          radiusKm: _radiusKm,
        );
      } else {
        res = await EarnziService.instance.employerTriggerStandby(
          widget.shift.id,
          surgeBonus: bonus,
          radiusKm: _radiusKm,
        );
      }
      if (!mounted) return;
      Navigator.pop(context, {
        ...res,
        'triggered_standby': triggerStandby,
        'surge_bonus': bonus,
        'radius_km': _radiusKm,
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bonus = _effectiveSurgeBonus;
    final replacementTotal = widget.shift.payAmount + bonus;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.9,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.of(context).viewInsets.bottom +
            MediaQuery.of(context).padding.bottom +
            18,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.amberSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.bolt_rounded,
                    color: AppColors.urgentText,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _isReleaseMode
                            ? 'Release & Call Standby'
                            : 'Call Urgent Standby Pool',
                        style: const TextStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        _isReleaseMode
                            ? 'Release ${widget.unconfirmedWorkerName ?? 'unconfirmed worker'} & alert nearby standby crew'
                            : 'Notify nearby opted-in workers & waiting applicants',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Nearby Radius Picker
            const Text(
              'Nearby Standby Radius',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: _radiusOptions.map((km) {
                final selected = _radiusKm == km;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: km == 15.0 ? 0 : 8),
                    child: ChoiceChip(
                      label: Center(
                        child: Text(
                          '${km.round()} km',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: selected
                                ? AppColors.primaryDark
                                : AppColors.textSecondary,
                          ),
                        ),
                      ),
                      selected: selected,
                      selectedColor: AppColors.primarySoft,
                      side: BorderSide(
                        color: selected
                            ? AppColors.primary
                            : AppColors.border,
                      ),
                      onSelected: (_) => setState(() => _radiusKm = km),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),

            // Optional Urgent Surge Bonus (Direct Ledger, Zero Escrow)
            const Text(
              'Optional Urgent Surge Bonus (Direct Payout)',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Added automatically to the replacement worker\'s Direct Ledger total at check-out (Cash or Bank Transfer). Does not affect originally booked crew.',
              style: TextStyle(
                fontSize: 11.5,
                color: AppColors.textSecondary,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final amt in _bonusPresets)
                  ChoiceChip(
                    label: Text(
                      amt == 0 ? 'None' : '+Rs. ${amt.round()}',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: (!_useCustomBonus && _selectedPreset == amt)
                            ? const Color(0xFF047857)
                            : AppColors.textPrimary,
                      ),
                    ),
                    selected: !_useCustomBonus && _selectedPreset == amt,
                    selectedColor: AppColors.emeraldSoft,
                    side: BorderSide(
                      color: (!_useCustomBonus && _selectedPreset == amt)
                          ? AppColors.emerald
                          : AppColors.border,
                    ),
                    onSelected: (_) => setState(() {
                      _useCustomBonus = false;
                      _selectedPreset = amt;
                    }),
                  ),
                ChoiceChip(
                  label: Text(
                    'Custom LKR',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: _useCustomBonus
                          ? const Color(0xFF047857)
                          : AppColors.textPrimary,
                    ),
                  ),
                  selected: _useCustomBonus,
                  selectedColor: AppColors.emeraldSoft,
                  side: BorderSide(
                    color: _useCustomBonus
                        ? AppColors.emerald
                        : AppColors.border,
                  ),
                  onSelected: (_) => setState(() => _useCustomBonus = true),
                ),
              ],
            ),
            if (_useCustomBonus) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _customBonusCtrl,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  prefixText: '+Rs. ',
                  labelText: 'Custom Surge Bonus (LKR)',
                  hintText: 'e.g. 400',
                ),
              ),
            ],

            const SizedBox(height: 14),

            // Live Replacement Payout & Tier Enforcement Preview
            Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.primaryBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        'Replacement Worker Pay',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryDark,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        Formatters.lkr(replacementTotal),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: AppColors.primaryDark,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    bonus > 0
                        ? '${Formatters.lkr(widget.shift.payAmount)} base + ${Formatters.lkr(bonus)} Surge Bonus • Direct Ledger'
                        : '${Formatters.lkr(widget.shift.payAmount)} base shift pay • No extra surge bonus',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Tier Rule: Gold, Pro & Favorite Crew can 1-tap Instant Accept. Silver, Bronze & New responders appear at the top of your list for 1-tap approval.',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.primaryDark,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),

            if (_error != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.dangerSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],

            const SizedBox(height: 16),
            SizedBox(
              height: 48,
              child: ElevatedButton.icon(
                onPressed: _submitting ? null : () => _submit(triggerStandby: true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                ),
                icon: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.bolt_rounded, size: 19),
                label: Text(
                  _isReleaseMode
                      ? (bonus > 0
                          ? 'Release & Send Standby (+Rs. ${bonus.round()})'
                          : 'Release & Send Standby Alert')
                      : (bonus > 0
                          ? 'Send Standby Alert (+Rs. ${bonus.round()})'
                          : 'Send Standby Alert Now'),
                ),
              ),
            ),
            if (_isReleaseMode) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed:
                    _submitting ? null : () => _submit(triggerStandby: false),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  side: const BorderSide(color: Color(0xFFFCA5A5)),
                ),
                child: const Text('Release Slot Only (No Standby Alert)'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
