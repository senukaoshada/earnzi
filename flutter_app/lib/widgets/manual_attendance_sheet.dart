import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/application_model.dart';
import '../models/earning_model.dart';
import '../models/shift_model.dart';
import '../services/supabase_service.dart';
import '../theme/app_theme.dart';
import 'checkout_payment_sheet.dart';

enum ManualAttendanceMode { checkIn, checkOut }

/// Single OR Bulk (All / Multi-Select) Manual Check-in / Check-out Sheet
/// with Current Time vs Manual Time Picker and strict check-out > check-in validation.
Future<int?> showManualAttendanceSheet({
  required BuildContext context,
  required ManualAttendanceMode mode,
  required List<ApplicationModel> eligibleApplications,
  ShiftModel? shift,
  String? singleApplicationId,
}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _ManualAttendanceSheet(
      mode: mode,
      eligibleApplications: eligibleApplications,
      shift: shift,
      singleApplicationId: singleApplicationId,
    ),
  );
}

class _ManualAttendanceSheet extends StatefulWidget {
  final ManualAttendanceMode mode;
  final List<ApplicationModel> eligibleApplications;
  final ShiftModel? shift;
  final String? singleApplicationId;

  const _ManualAttendanceSheet({
    required this.mode,
    required this.eligibleApplications,
    this.shift,
    this.singleApplicationId,
  });

  @override
  State<_ManualAttendanceSheet> createState() => _ManualAttendanceSheetState();
}

class _ManualAttendanceSheetState extends State<_ManualAttendanceSheet> {
  late Set<String> _selectedIds;
  bool _useCurrentTime = true;
  late DateTime _customDateTime;
  bool _payNow = true;
  String _paymentMethod = 'cash';
  final _noteCtrl = TextEditingController();
  final Map<String, int> _ratings = {};
  final Map<String, bool> _favoriteState = {};
  final Map<String, bool> _initialFavorites = {};
  bool _submitting = false;
  String? _error;

  bool get _isCheckIn => widget.mode == ManualAttendanceMode.checkIn;
  bool get _isSingleMode => widget.singleApplicationId != null;

  @override
  void initState() {
    super.initState();
    _customDateTime = DateTime.now();
    for (final a in widget.eligibleApplications) {
      final isFav = a.worker?.isFavorite == true;
      _favoriteState[a.workerId] = isFav;
      _initialFavorites[a.workerId] = isFav;
    }
    if (_isSingleMode) {
      _selectedIds = {widget.singleApplicationId!};
    } else {
      _selectedIds = widget.eligibleApplications.map((a) => a.id).toSet();
    }
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  DateTime get _effectiveTime =>
      _useCurrentTime ? DateTime.now() : _customDateTime;

  double? _calculatedAmountFor(ApplicationModel app) {
    final shift = widget.shift ?? app.shift;
    if (shift == null) return null;
    int mins = (shift.durationHours * 60).round().clamp(1, 1440);
    if (app.checkInAt != null && _effectiveTime.isAfter(app.checkInAt!)) {
      mins = _effectiveTime.difference(app.checkInAt!).inMinutes.clamp(1, 99999);
    }
    return EarningModel.calculateAmount(
      shift: shift,
      workedMinutes: mins,
      surgeBonus: app.isStandbyReplacement ? app.surgeBonusAmount : 0,
    );
  }

  double get _selectedTotalAmount {
    double sum = 0;
    for (final app in widget.eligibleApplications) {
      if (!_selectedIds.contains(app.id)) continue;
      sum += _calculatedAmountFor(app) ?? 0;
    }
    return sum;
  }

  /// Validates that manual timestamps are not in the future, and Check-out time
  /// is strictly after EVERY selected worker's check_in_at.
  String? _computeValidationError() {
    if (_selectedIds.isEmpty) {
      return 'Select at least one worker.';
    }

    final target = _effectiveTime;
    if (!_useCurrentTime &&
        target.isAfter(DateTime.now().add(const Duration(minutes: 2)))) {
      return 'Attendance time cannot be set in the future. Pick a time up to now.';
    }

    if (_isCheckIn) return null;

    final conflicts = <String>[];
    for (final app in widget.eligibleApplications) {
      if (!_selectedIds.contains(app.id)) continue;
      final name = app.worker?.fullName.isNotEmpty == true
          ? app.worker!.fullName
          : 'Worker';
      if (app.checkInAt == null) {
        conflicts.add('$name (missing check-in time)');
      } else if (!target.isAfter(app.checkInAt!)) {
        conflicts.add('$name (checked in at ${Formatters.clockTimeWithDate(app.checkInAt!)})');
      }
    }

    if (conflicts.isEmpty) return null;
    if (conflicts.length == 1) {
      return 'Check-out time must be strictly after ${conflicts.first}. Pick a later time or unselect this worker.';
    }
    return 'Check-out time is too early for ${conflicts.length} selected workers: ${conflicts.join(', ')}. Pick a later time or unselect them.';
  }

  Future<void> _pickTime() async {
    final initial = TimeOfDay.fromDateTime(_customDateTime);
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _useCurrentTime = false;
      _error = null;
      _customDateTime = DateTime(
        _customDateTime.year,
        _customDateTime.month,
        _customDateTime.day,
        picked.hour,
        picked.minute,
      );
    });
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final initial = _customDateTime.isAfter(today) ? today : _customDateTime;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: today.subtract(const Duration(days: 7)),
      lastDate: today,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _useCurrentTime = false;
      _error = null;
      _customDateTime = DateTime(
        picked.year,
        picked.month,
        picked.day,
        _customDateTime.hour,
        _customDateTime.minute,
      );
    });
  }

  Future<void> _submit() async {
    final err = _computeValidationError();
    if (err != null) {
      setState(() => _error = err);
      return;
    }

    if (!_isCheckIn &&
        _payNow &&
        _paymentMethod == 'bank_transfer' &&
        _noteCtrl.text.trim().length < 3) {
      setState(
        () => _error =
            'Please enter a Bank Transfer reference (at least 3 characters) before marking paid.',
      );
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final ids = _selectedIds.toList();
      final DateTime? manualTime = _useCurrentTime ? null : _customDateTime;
      final int updatedCount;
      if (_isCheckIn) {
        updatedCount = await EarnziService.instance.employerManualCheckIn(
          ids,
          checkInAt: manualTime,
        );
      } else {
        final selectedRatings = <String, int>{};
        for (final id in ids) {
          if (_ratings.containsKey(id)) {
            selectedRatings[id] = _ratings[id]!;
          }
        }
        updatedCount = await EarnziService.instance.employerManualCheckOut(
          ids,
          checkOutAt: manualTime,
          payNow: _payNow,
          paymentMethod: _payNow ? _paymentMethod : null,
          paymentNote: _payNow ? _noteCtrl.text.trim() : '',
          ratings: selectedRatings.isNotEmpty ? selectedRatings : null,
        );
        for (final app in widget.eligibleApplications
            .where((a) => _selectedIds.contains(a.id))) {
          final desired = _favoriteState[app.workerId] == true;
          final initial = _initialFavorites[app.workerId] == true;
          if (desired != initial) {
            try {
              await EarnziService.instance.toggleFavoriteWorker(app.workerId);
            } catch (_) {}
          }
        }
      }
      if (!mounted) return;
      Navigator.pop(context, updatedCount);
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
    final validationError = _computeValidationError();
    final allSelected = _selectedIds.length == widget.eligibleApplications.length;
    final title = _isSingleMode
        ? (_isCheckIn ? 'Manual Check-in' : 'Manual Check-out')
        : (_isCheckIn ? 'Bulk Manual Check-in' : 'Bulk Manual Check-out');

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.88,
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
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  _isCheckIn ? Icons.login_rounded : Icons.logout_rounded,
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
                      title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      widget.shift?.payRateType.toLowerCase() == 'hourly'
                          ? 'Times added by employer • hourly pay: the worker will be asked to confirm these hours'
                          : 'Times added by employer • flat pay is not changed by these times',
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
          const SizedBox(height: 16),

          // Time Mode Toggle: Current Time vs Pick Exact Time
          Row(
            children: [
              Expanded(
                child: _ChoicePill(
                  label: 'Use Current Time',
                  icon: Icons.bolt_rounded,
                  selected: _useCurrentTime,
                  onTap: () => setState(() {
                    _useCurrentTime = true;
                    _error = null;
                  }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _ChoicePill(
                  label: 'Pick Exact Time',
                  icon: Icons.access_time_rounded,
                  selected: !_useCurrentTime,
                  onTap: () {
                    setState(() {
                      _useCurrentTime = false;
                      _error = null;
                    });
                    _pickTime();
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Selected Timestamp Preview Box
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _useCurrentTime ? AppColors.border : AppColors.primaryBorder,
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.schedule_rounded,
                  size: 18,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _useCurrentTime
                            ? 'Recording Current Time'
                            : 'Manual Time Selected',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        Formatters.clockTimeWithDate(_effectiveTime),
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!_useCurrentTime) ...[
                  TextButton(
                    onPressed: _pickDate,
                    child: const Text('Date'),
                  ),
                  TextButton(
                    onPressed: _pickTime,
                    child: const Text('Time'),
                  ),
                ],
              ],
            ),
          ),

          // Worker Multi-Select List (when Bulk Mode or >1 worker)
          if (!_isSingleMode) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Text(
                  'Select Workers (${_selectedIds.length}/${widget.eligibleApplications.length})',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () {
                    setState(() {
                      _error = null;
                      if (allSelected) {
                        _selectedIds.clear();
                      } else {
                        _selectedIds =
                            widget.eligibleApplications.map((a) => a.id).toSet();
                      }
                    });
                  },
                  child: Text(allSelected ? 'Clear All' : 'Select All'),
                ),
              ],
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: widget.eligibleApplications.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (_, i) {
                  final app = widget.eligibleApplications[i];
                  final selected = _selectedIds.contains(app.id);
                  final workerName = app.worker?.fullName.isNotEmpty == true
                      ? app.worker!.fullName
                      : 'Worker';
                  final hasConflict = !_isCheckIn &&
                      selected &&
                      (app.checkInAt == null ||
                          !_effectiveTime.isAfter(app.checkInAt!));

                  return InkWell(
                    onTap: () {
                      setState(() {
                        _error = null;
                        if (selected) {
                          _selectedIds.remove(app.id);
                        } else {
                          _selectedIds.add(app.id);
                        }
                      });
                    },
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: hasConflict
                            ? AppColors.dangerSoft
                            : (selected
                                ? AppColors.primarySoft
                                : AppColors.background),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: hasConflict
                              ? AppColors.danger
                              : (selected
                                  ? AppColors.primaryBorder
                                  : AppColors.border),
                        ),
                      ),
                      child: Row(
                        children: [
                          Checkbox(
                            value: selected,
                            activeColor: AppColors.primary,
                            onChanged: (v) {
                              setState(() {
                                _error = null;
                                if (v == true) {
                                  _selectedIds.add(app.id);
                                } else {
                                  _selectedIds.remove(app.id);
                                }
                              });
                            },
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  workerName,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                if (!_isCheckIn && app.checkInAt != null)
                                  Text(
                                    'Checked in: ${Formatters.clockTimeWithDate(app.checkInAt!)}${_calculatedAmountFor(app) != null ? ' • ${Formatters.lkr(_calculatedAmountFor(app)!)}' : ''}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: hasConflict
                                          ? AppColors.danger
                                          : AppColors.textSecondary,
                                      fontWeight: hasConflict
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  )
                                else
                                  Text(
                                    app.isCheckInPending
                                        ? 'Check-in pending'
                                        : 'Booked • Upcoming',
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
                    ),
                  );
                },
              ),
            ),
          ] else ...[
            const SizedBox(height: 12),
            Builder(
              builder: (_) {
                final single = widget.eligibleApplications.firstWhere(
                  (a) => a.id == widget.singleApplicationId,
                  orElse: () => widget.eligibleApplications.first,
                );
                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 18,
                        backgroundColor: AppColors.primarySoft,
                        child: Text(
                          (single.worker?.fullName.isNotEmpty == true
                                  ? single.worker!.fullName[0]
                                  : 'W')
                              .toUpperCase(),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: AppColors.primaryDark,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              single.worker?.fullName ?? 'Worker',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14.5,
                              ),
                            ),
                            if (!_isCheckIn && single.checkInAt != null)
                              Text(
                                'Checked in: ${Formatters.clockTimeWithDate(single.checkInAt!)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (!_isCheckIn && _calculatedAmountFor(single) != null)
                        Text(
                          Formatters.lkr(_calculatedAmountFor(single)!),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primaryDark,
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],

          // Combined Payment & Optional Rating for Manual Check-out
          if (!_isCheckIn) ...[
            const SizedBox(height: 14),
            if (_selectedIds.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.background,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.star_rounded,
                          size: 16,
                          color: AppColors.starGold,
                        ),
                        const SizedBox(width: 5),
                        const Expanded(
                          child: Text(
                            'Optional Rating (Skip = Neutral)',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        if (_selectedIds.length > 1)
                          TextButton(
                            onPressed: () => setState(() {
                              for (final id in _selectedIds) {
                                _ratings[id] = 5;
                              }
                            }),
                            style: TextButton.styleFrom(
                              foregroundColor: AppColors.urgentText,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text(
                              'All 5★',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        if (_ratings.isNotEmpty)
                          TextButton(
                            onPressed: () => setState(() => _ratings.clear()),
                            style: TextButton.styleFrom(
                              foregroundColor: AppColors.textSecondary,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text(
                              'Skip',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    for (final app in widget.eligibleApplications
                        .where((a) => _selectedIds.contains(a.id)))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                app.worker?.fullName.isNotEmpty == true
                                    ? app.worker!.fullName
                                    : 'Worker',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ...List.generate(5, (idx) {
                                  final star = idx + 1;
                                  final current = _ratings[app.id] ?? 0;
                                  return InkWell(
                                    onTap: () => setState(() {
                                      if (current == star) {
                                        _ratings.remove(app.id);
                                      } else {
                                        _ratings[app.id] = star;
                                      }
                                    }),
                                    child: Padding(
                                      padding: const EdgeInsets.all(2.5),
                                      child: Icon(
                                        star <= current
                                            ? Icons.star_rounded
                                            : Icons.star_outline_rounded,
                                        size: 22,
                                        color: star <= current
                                            ? AppColors.starGold
                                            : AppColors.textMuted,
                                      ),
                                    ),
                                  );
                                }),
                                const SizedBox(width: 4),
                                InkWell(
                                  onTap: () => setState(() {
                                    _favoriteState[app.workerId] =
                                        !(_favoriteState[app.workerId] == true);
                                  }),
                                  child: Padding(
                                    padding: const EdgeInsets.all(3),
                                    child: Icon(
                                      (_favoriteState[app.workerId] == true)
                                          ? Icons.favorite_rounded
                                          : Icons.favorite_border_rounded,
                                      size: 20,
                                      color: (_favoriteState[app.workerId] == true)
                                          ? AppColors.danger
                                          : AppColors.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            if (_selectedIds.isNotEmpty && _selectedTotalAmount > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.primaryBorder),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.payments_rounded,
                      size: 18,
                      color: AppColors.primaryDark,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Calculated Payout (${_selectedIds.length} worker${_selectedIds.length == 1 ? '' : 's'})',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryDark,
                        ),
                      ),
                    ),
                    Text(
                      Formatters.lkr(_selectedTotalAmount),
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w900,
                        color: AppColors.primaryDark,
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _ChoicePill(
                    label: 'Paid Now',
                    icon: Icons.check_circle_outline_rounded,
                    selected: _payNow,
                    onTap: () => setState(() => _payNow = true),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _ChoicePill(
                    label: 'Pay Later (Pending)',
                    icon: Icons.schedule_rounded,
                    selected: !_payNow,
                    onTap: () => setState(() => _payNow = false),
                  ),
                ),
              ],
            ),
            if (_payNow) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _ChoicePill(
                      label: 'Cash',
                      icon: Icons.payments_outlined,
                      selected: _paymentMethod == 'cash',
                      onTap: () => setState(() => _paymentMethod = 'cash'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ChoicePill(
                      label: 'Bank Transfer',
                      icon: Icons.account_balance_rounded,
                      selected: _paymentMethod == 'bank_transfer',
                      onTap: () =>
                          setState(() => _paymentMethod = 'bank_transfer'),
                    ),
                  ),
                ],
              ),
              if (_isSingleMode && _paymentMethod == 'bank_transfer') ...[
                Builder(
                  builder: (_) {
                    final single = widget.eligibleApplications.firstWhere(
                      (a) => a.id == widget.singleApplicationId,
                      orElse: () => widget.eligibleApplications.first,
                    );
                    if (single.worker?.hasBankDetails != true) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: WorkerBankDetailsCard(
                        worker: single.worker!,
                        onCopy: () {
                          Clipboard.setData(
                            ClipboardData(
                              text: single.worker!.formattedBankDetailsForCopy,
                            ),
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Worker bank details copied!'),
                              backgroundColor: AppColors.emerald,
                              behavior: SnackBarBehavior.floating,
                              duration: Duration(seconds: 2),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: _noteCtrl,
                maxLength: 200,
                decoration: InputDecoration(
                  labelText: _paymentMethod == 'bank_transfer'
                      ? 'Bank Transfer Reference (Required)'
                      : 'Reference / Note (Optional)',
                  hintText: _paymentMethod == 'bank_transfer'
                      ? 'e.g. Bank Ref #1234'
                      : 'e.g. Paid in cash at venue',
                  counterText: '',
                ),
              ),
            ],
          ],

          // Validation / Conflict Error Banner
          if (validationError != null || _error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.dangerSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFCA5A5)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    size: 18,
                    color: AppColors.danger,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _error ?? validationError!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.danger,
                        fontWeight: FontWeight.w600,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: (_submitting || validationError != null) ? null : _submit,
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    (!_isCheckIn && _payNow) ? AppColors.emerald : AppColors.primary,
              ),
              child: _submitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      _isCheckIn
                          ? (_isSingleMode
                              ? 'Confirm Manual Check-in'
                              : 'Check In ${_selectedIds.length} Worker${_selectedIds.length == 1 ? '' : 's'}')
                          : (_payNow
                              ? 'Check Out & Mark Paid (${_paymentMethod == 'cash' ? 'Cash' : 'Bank'})'
                              : 'Check Out ${_selectedIds.length} Worker${_selectedIds.length == 1 ? '' : 's'} (Pay Later)'),
                    ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _ChoicePill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _ChoicePill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? AppColors.primarySoft : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.primary : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected ? AppColors.primary : AppColors.textSecondary,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? AppColors.primaryDark : AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
