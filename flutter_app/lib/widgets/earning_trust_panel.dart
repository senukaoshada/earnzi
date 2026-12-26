import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/earning_model.dart';
import '../models/earning_trust_info.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';

/// Worker-facing transparency panel for a single completed-shift earning:
///  * the exact pay rule used ("Flat shift pay" vs "hours × rate")
///  * unusual short-hours review notice if flagged by the server
///  * "Times added by employer" audit trail (who & when)
///  * Confirm / Dispute actions when hourly pay depends on employer-entered hours
///  * "Marked paid" vs "Receipt confirmed" payment state ("I Got the Money")
class EarningTrustPanel extends StatefulWidget {
  final EarningModel earning;
  final EarningTrustInfo info;
  final Future<void> Function() onChanged;

  const EarningTrustPanel({
    super.key,
    required this.earning,
    required this.info,
    required this.onChanged,
  });

  @override
  State<EarningTrustPanel> createState() => _EarningTrustPanelState();
}

class _EarningTrustPanelState extends State<EarningTrustPanel> {
  bool _busy = false;

  String _time(DateTime? dt) => dt == null ? '—' : Formatters.clockTime(dt);

  String _editLine(TimeEditEntry edit) {
    final who = edit.editedByRole == 'admin' ? 'EarnZI support' : 'Employer';
    final when = edit.createdAt != null
        ? ' (${Formatters.clockTimeWithDate(edit.createdAt!)})'
        : '';
    final parts = <String>[];
    if (edit.changedCheckIn) {
      parts.add(
        'check-in ${_time(edit.oldCheckInAt)} → ${_time(edit.newCheckInAt)}',
      );
    }
    if (edit.changedCheckOut) {
      parts.add(
        'check-out ${_time(edit.oldCheckOutAt)} → ${_time(edit.newCheckOutAt)}',
      );
    }
    final changed = parts.isEmpty ? 'shift times' : parts.join(', ');
    return 'Times added by $who$when: $changed';
  }

  Future<void> _run(Future<void> Function() action, String doneMessage) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      HapticFeedback.mediumImpact();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(doneMessage),
          backgroundColor: Ez.money,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await widget.onChanged();
    } catch (err) {
      HapticFeedback.vibrate();
      if (!mounted) return;
      final msg = err.toString().replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: Ez.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _dispute() async {
    final note = await showDialog<String>(
      context: context,
      builder: (_) => const _DisputeShiftTimesDialog(),
    );
    if (note == null || note.length < 3 || !mounted) return;
    await _run(
      () => EarnziService.instance.workerDisputeShiftTimes(
        widget.earning.applicationId,
        note,
      ),
      'Sent to your employer. Held for review until resolved.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.earning;
    final info = widget.info;

    final children = <Widget>[
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(Icons.calculate_outlined, size: 15, color: Ez.ink3),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              e.payRuleLabel,
              style: EzText.chip.copyWith(
                color: Ez.ink2,
                fontFeatures: EzText.tabular,
              ),
            ),
          ),
        ],
      ),
    ];

    // Unusual short-hours review notice
    if (e.needsReview) {
      children.add(const SizedBox(height: 8));
      children.add(
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Ez.warnTint,
            borderRadius: BorderRadius.circular(Ez.rTile),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.policy_outlined, size: 16, color: Ez.warn),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  e.reviewReason?.trim().isNotEmpty == true
                      ? 'Held for review: ${e.reviewReason}'
                      : 'Held for review: worked duration is much shorter than scheduled.',
                  style: EzText.chip.copyWith(color: Ez.warn),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // "Times added by employer" audit trail
    if (info.hasEdits) {
      children.add(const SizedBox(height: 6));
      for (final edit in info.edits) {
        children.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.edit_note_rounded, size: 15, color: Ez.warn),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _editLine(edit),
                    style: EzText.chip.copyWith(color: Ez.warn),
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }

    // Worker Confirm / Dispute when employer added hours on an hourly shift
    if (info.needsTimeConfirmation) {
      children.add(const SizedBox(height: 8));
      children.add(
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Ez.warnTint,
            borderRadius: BorderRadius.circular(Ez.rTile),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Times added by employer',
                style: EzText.meta.copyWith(
                  fontWeight: FontWeight.w700,
                  color: Ez.warn,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Confirm these hours for ${Formatters.lkr(e.baseAmount)}, or dispute if incorrect.',
                style: EzText.chip.copyWith(color: Ez.warn),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : _dispute,
                      child: const Text('Dispute'),
                    ),
                  ),
                  const SizedBox(width: Ez.s8),
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy
                          ? null
                          : () => _run(
                                () => EarnziService.instance
                                    .workerConfirmShiftTimes(e.applicationId),
                                'Hours confirmed. Thank you!',
                              ),
                      child: const Text('Confirm'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    } else if (info.timesDisputed) {
      children.add(const SizedBox(height: 8));
      children.add(
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Ez.dangerTint,
            borderRadius: BorderRadius.circular(Ez.rTile),
          ),
          child: Text(
            'You disputed these hours'
            '${(info.timeDisputeNote ?? '').trim().isEmpty ? '' : ': "${info.timeDisputeNote!.trim()}"'}.'
            ' Your employer has been notified.',
            style: EzText.chip.copyWith(color: Ez.danger),
          ),
        ),
      );
    } else if (info.timesConfirmed) {
      children.add(const SizedBox(height: 6));
      children.add(
        Row(
          children: [
            const Icon(Icons.check_circle_rounded, size: 15, color: Ez.money),
            const SizedBox(width: 6),
            Text(
              'Hours confirmed by you',
              style: EzText.chip.copyWith(color: Ez.money, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      );
    }

    // Payment confirmation state ("I Got the Money")
    if (e.isPaid) {
      children.add(const SizedBox(height: 8));
      if (info.paymentConfirmed || e.cashReceiptDismissedAt != null) {
        children.add(
          Row(
            children: [
              const Icon(Icons.verified_rounded, size: 15, color: Ez.money),
              const SizedBox(width: 6),
              Text(
                'Payment confirmed by you',
                style: EzText.chip.copyWith(color: Ez.money, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        );
      } else if (!e.isCash) {
        children.add(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Employer says they paid by bank transfer. Check your bank, then confirm.',
                style: EzText.chip.copyWith(color: Ez.ink2),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _run(
                          () => EarnziService.instance
                              .workerConfirmPaymentReceived(e.applicationId),
                          'Payment confirmed.',
                        ),
                child: const Text('I Got the Money'),
              ),
            ],
          ),
        );
      }
    }

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Ez.bg,
        borderRadius: BorderRadius.circular(Ez.rTile),
        border: Border.all(color: Ez.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

class _DisputeShiftTimesDialog extends StatefulWidget {
  const _DisputeShiftTimesDialog();

  @override
  State<_DisputeShiftTimesDialog> createState() =>
      _DisputeShiftTimesDialogState();
}

class _DisputeShiftTimesDialogState extends State<_DisputeShiftTimesDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.length < 3) {
      setState(() => _error = 'Please explain the issue (at least 3 characters).');
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text('Dispute shift times', style: EzText.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            maxLength: 300,
            maxLines: 3,
            autofocus: true,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              hintText: 'e.g. I started at 8:00 AM, not 8:30 AM',
              errorText: _error,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Dispute'),
        ),
      ],
    );
  }
}
