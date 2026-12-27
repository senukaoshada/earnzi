import 'package:flutter/material.dart';
import '../models/shift_model.dart';
import '../models/user_profile.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';
import 'verified_badge.dart';

/// 1-Tap "Invite to Shift" Picker opened from Employer "My Crew" (Favorites).
Future<bool?> showInviteFavoriteToShiftSheet({
  required BuildContext context,
  required UserProfile worker,
  required List<ShiftModel> openShifts,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _InviteFavoriteToShiftSheet(
      worker: worker,
      openShifts: openShifts,
    ),
  );
}

class _InviteFavoriteToShiftSheet extends StatefulWidget {
  final UserProfile worker;
  final List<ShiftModel> openShifts;

  const _InviteFavoriteToShiftSheet({
    required this.worker,
    required this.openShifts,
  });

  @override
  State<_InviteFavoriteToShiftSheet> createState() =>
      _InviteFavoriteToShiftSheetState();
}

class _InviteFavoriteToShiftSheetState
    extends State<_InviteFavoriteToShiftSheet> {
  String? _sendingShiftId;
  String? _error;

  Future<void> _sendInvite(ShiftModel shift) async {
    setState(() {
      _sendingShiftId = shift.id;
      _error = null;
    });
    try {
      await EarnziService.instance.employerInviteFavoriteWorkers(
        shift.id,
        workerIds: [widget.worker.id],
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sendingShiftId = null;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final eligible = widget.openShifts.where((s) {
      final d = DateTime(s.shiftDate.year, s.shiftDate.month, s.shiftDate.day);
      return s.status == 'open' && !s.isFull && !s.hasEnded && !d.isBefore(today);
    }).toList();

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.78,
      ),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.of(context).padding.bottom + 18,
      ),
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
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.send_rounded,
                  color: AppColors.primary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Invite ${widget.worker.fullName}',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const Text(
                      'Pick an open shift — invited favorites can 1-tap accept directly',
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
          const SizedBox(height: 14),
          if (eligible.isEmpty)
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border),
              ),
              child: const Column(
                children: [
                  Icon(
                    Icons.event_available_outlined,
                    size: 36,
                    color: AppColors.textMuted,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'No open upcoming shifts',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Post a new shift (Public, Favorites First, or Private Only) to invite your Favorite Crew.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: eligible.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (_, i) {
                  final s = eligible[i];
                  final busy = _sendingShiftId == s.id;
                  return Container(
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.title,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${Formatters.shortDate(s.shiftDate)} • ${s.startTime} - ${s.endTime}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  SoftPill(
                                    text:
                                        '${s.slotsRemaining} of ${s.slotsTotal} left',
                                  ),
                                  SoftPill(
                                    text: Formatters.lkr(s.payAmount),
                                    bgColor: AppColors.emeraldSoft,
                                    textColor: const Color(0xFF047857),
                                  ),
                                  if (s.isPrivateFavorites)
                                    const SoftPill(
                                      text: 'Private Only',
                                      bgColor: AppColors.uniBlueSoft,
                                      textColor: AppColors.uniBlue,
                                    )
                                  else if (s.isInFavoritesWindow)
                                    SoftPill.urgent('Favorites First'),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton(
                          onPressed: _sendingShiftId != null
                              ? null
                              : () => _sendInvite(s),
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                          ),
                          child: busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Invite'),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
