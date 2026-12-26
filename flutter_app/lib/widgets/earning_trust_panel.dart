import 'package:flutter/material.dart';
import '../models/earning_model.dart';
import '../models/earning_trust_info.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';

/// Worker-facing transparency panel for a single completed-shift earning:
///  * the exact pay rule used ("flat fee" vs "hours × rate")
///  * the audit trail of any hours an employer entered or edited
///  * Confirm / Dispute actions when hourly pay depends on employer-entered hours
///  * "Marked paid" vs "Receipt confirmed" payment state
///
/// All state comes from the backend (`get_earning_trust_info`); nothing is
/// decided on the client clock.
class EarningTrustPanel extends StatefulWidget {
  final EarningModel earning;
  final EarningTrustInfo info;

  /// Called after any successful action so the parent can reload.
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

  String _payRuleLabel() => widget.earning.payRuleLabel;

  String _time(DateTime? dt) => dt == null ? '—' : Formatters.clockTime(dt);

  String _editLine(TimeEditEntry edit) {
    final who = edit.editedByRole == 'admin' ? 'EarnZI support' : 'Employer';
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
    final changed = parts.isEmpty ? 'times' : parts.join(', ');
    return '$who set $changed';
  }

  Future<void> _run(Future<void> Function() action, String doneMessage) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(doneMessage),
          behavior: SnackBarBehavior.floating,
        ),
      );
      await widget.onChanged();
    } catch (err) {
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
    final controller = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('What is wrong with the hours?'),
          content: TextField(
            controller: controller,
            maxLength: 300,
            maxLines: 3,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'e.g. I started at 8:00 AM, not 8:30 AM',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
              child: const Text('Send'),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (note == null || note.length < 3 || !mounted) return;
    await _run(
      () => EarnziService.instance.workerDisputeShiftTimes(
        widget.earning.applicationId,
        note,
      ),
      'Sent to your employer. We will keep your earning on hold until it is sorted.',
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
            child: Icon(Icons.calculate_outlined, size: 15, color: Ez.inkMuted),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _payRuleLabel(),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Ez.inkSecondary,
                fontFeatures: EzText.tabular,
              ),
            ),
          ),
        ],
      ),
    ];

    // Edit trail (always visible when the employer changed any time)
    if (info.hasEdits) {
      children.add(const SizedBox(height: 6));
      for (final edit in info.edits) {
        children.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.edit_note_rounded, size: 15, color: Ez.warningFg),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _editLine(edit),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Ez.warningFg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }

    // Worker confirmation of employer-entered hours (hourly pay only)
    if (info.needsTimeConfirmation) {
      children.add(const SizedBox(height: 8));
      children.add(
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Ez.warningSoft,
            borderRadius: BorderRadius.circular(Ez.rControl),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Please confirm your hours',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: Ez.warningFg,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Your employer entered these hours. Your pay of '
                '${Formatters.lkr(e.baseAmount)} depends on them.',
                style: const TextStyle(fontSize: 12, color: Ez.warningFg),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : _dispute,
                      child: const Text('Something is wrong'),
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
                      child: const Text('Hours are correct'),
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
            color: Ez.dangerSoft,
            borderRadius: BorderRadius.circular(Ez.rControl),
          ),
          child: Text(
            'You disputed these hours'
            '${(info.timeDisputeNote ?? '').trim().isEmpty ? '' : ': "${info.timeDisputeNote!.trim()}"'}.'
            ' Your employer has been notified.',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Ez.danger,
            ),
          ),
        ),
      );
    } else if (info.timesConfirmed) {
      children.add(const SizedBox(height: 6));
      children.add(
        const Row(
          children: [
            Icon(Icons.check_circle_rounded, size: 15, color: Ez.money),
            SizedBox(width: 6),
            Text(
              'You confirmed these hours',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: Ez.money,
              ),
            ),
          ],
        ),
      );
    }

    // Payment receipt state: "Marked paid" until the worker confirms
    if (e.isPaid) {
      children.add(const SizedBox(height: 8));
      if (info.paymentConfirmed || e.cashReceiptDismissedAt != null) {
        children.add(
          const Row(
            children: [
              Icon(Icons.verified_rounded, size: 15, color: Ez.money),
              SizedBox(width: 6),
              Text(
                'Receipt confirmed by you',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Ez.money,
                ),
              ),
            ],
          ),
        );
      } else if (!e.isCash) {
        children.add(
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Marked paid by employer. Check your bank, then confirm.',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Ez.inkSecondary,
                  ),
                ),
              ),
              const SizedBox(width: Ez.s8),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _run(
                          () => EarnziService.instance
                              .workerConfirmPaymentReceived(e.applicationId),
                          'Thanks. Receipt confirmed.',
                        ),
                child: Text('I received ${Formatters.lkr(e.calculatedAmount)}'),
              ),
            ],
          ),
        );
      }
    }

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Ez.canvas,
        borderRadius: BorderRadius.circular(Ez.rControl),
        border: Border.all(color: Ez.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}
