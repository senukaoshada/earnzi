import '../models/application_model.dart';
import '../theme/app_theme.dart';

enum ShiftActorRole { worker, employer }

enum ShiftPrimaryActionType {
  // Worker actions
  applied,
  confirmAttendance,
  headingToWorkplace,
  checkIn,
  startWork,
  checkOut,
  submitWork,
  awaitingPayment,
  confirmPayment,
  rateEmployer,
  dispute,
  findSimilarShifts,

  // Employer actions
  acceptStandby,
  sendReminder,
  requestStandby,
  approveCheckIn,
  approveHours,
  waitingConfirm,
  acceptApplicant,
  markAsPaid,
  rateWorker,
}

enum ShiftSubtleActionType {
  withdraw,
  maps,
  cancel,
  runningLate,
  reportProblem,
  summary,
  checkOutEarly,
  notReceived,
  receipt,
  rate,
  decline,
  callWorker,
  editHours,
  profile,
  bookAgain,
}

class ShiftPrimaryAction {
  final ShiftPrimaryActionType type;
  final String label;
  final bool enabled;
  final bool requiresConfirmation;

  const ShiftPrimaryAction({
    required this.type,
    required this.label,
    this.enabled = true,
    this.requiresConfirmation = false,
  });

  @override
  bool operator ==(Object other) =>
      other is ShiftPrimaryAction &&
      other.type == type &&
      other.label == label &&
      other.enabled == enabled &&
      other.requiresConfirmation == requiresConfirmation;

  @override
  int get hashCode => Object.hash(type, label, enabled, requiresConfirmation);
}

class ShiftActionState {
  /// 0 = Applied (before step 1), 1 = Booked, 2 = Confirmed,
  /// 3 = Checked In, 4 = Completed, 5 = Paid
  final int stepIndex;
  final bool isException;
  final String? exceptionLabel;
  final bool isPaid;
  final bool isRemote;
  final ShiftPrimaryAction? primaryAction;
  final List<ShiftSubtleActionType> subtleActions;
  final String hint;
  final String semanticLabel;

  /// Employer priority bucket (1 = highest urgency, 6 = completed/paid).
  final int employerPriority;

  const ShiftActionState({
    required this.stepIndex,
    this.isException = false,
    this.exceptionLabel,
    this.isPaid = false,
    this.isRemote = false,
    this.primaryAction,
    this.subtleActions = const [],
    required this.hint,
    required this.semanticLabel,
    this.employerPriority = 4,
  });

  /// True only when the user actually has an enabled action to take right now
  /// (used for the My Shifts tab badge so passive/completed items never inflate it).
  bool get needsImmediateAction {
    final a = primaryAction;
    if (a == null || !a.enabled) return false;
    return a.type == ShiftPrimaryActionType.confirmAttendance ||
        a.type == ShiftPrimaryActionType.headingToWorkplace ||
        a.type == ShiftPrimaryActionType.checkIn ||
        a.type == ShiftPrimaryActionType.startWork ||
        a.type == ShiftPrimaryActionType.checkOut ||
        a.type == ShiftPrimaryActionType.submitWork ||
        a.type == ShiftPrimaryActionType.confirmPayment;
  }

  String get stepTitle {
    if (isException && exceptionLabel != null) return exceptionLabel!;
    switch (stepIndex) {
      case 1:
        return 'Booked';
      case 2:
        return 'Confirmed';
      case 3:
        return 'Checked In';
      case 4:
        return 'Completed';
      case 5:
        return 'Paid';
      default:
        return 'Applied';
    }
  }
}

/// Single pure function deriving stepper state, primary action, quiet actions,
/// hint text, semantics, and employer priority from status, role, and server time.
ShiftActionState resolveShiftAction({
  required ApplicationModel app,
  required ShiftActorRole role,
  DateTime? serverTime,
  bool isRated = false,
}) {
  final now = (serverTime ?? DateTime.now()).toLocal();
  final shift = app.shift;
  final isRemote = shift?.workMode.toLowerCase() == 'online';
  final startDt = shift?.startDateTime;
  final endDt = shift?.endDateTime ??
      startDt?.add(
        Duration(minutes: ((shift?.durationHours ?? 5.0) * 60).round()),
      );

  final confirmOpenAt = startDt?.subtract(const Duration(hours: 3));
  final headingOpenAt = startDt?.subtract(const Duration(hours: 1));
  final checkInOpenAt = startDt?.subtract(const Duration(minutes: 15));

  final double expectedPay = app.earning?.calculatedAmount ??
      ((shift?.payAmount ?? 0) +
          (app.isStandbyReplacement ? app.surgeBonusAmount : 0));
  final payText = Formatters.lkr(expectedPay);

  final isDisputed = app.earning?.isIssueReported == true;
  final isPaidConfirmed = app.earning?.isPaid == true &&
      (app.earning?.isPaymentConfirmed == true);
  final isEmployerMarkedPaidAwaitingConfirm =
      app.earning?.isAwaitingWorkerPaymentConfirm == true;

  String stepName(int step) {
    switch (step) {
      case 1:
        return 'Booked';
      case 2:
        return 'Confirmed';
      case 3:
        return 'Checked In';
      case 4:
        return 'Completed';
      case 5:
        return 'Paid';
      default:
        return 'Applied';
    }
  }

  String buildSemantics(int step, String? nextAction) {
    if (step <= 0) {
      return 'Application pending. Waiting for employer confirmation.';
    }
    final nextPart =
        nextAction != null && nextAction.isNotEmpty ? ' Next: $nextAction.' : '';
    return 'Step $step of 5, ${stepName(step)}.$nextPart';
  }

  // Exceptions freeze the stepper at that node in red with a clear text label.
  if (app.isAbsent) {
    final frozenStep = app.checkInAt != null
        ? 3
        : (app.isAttendanceConfirmed || app.isEnRoute ? 2 : 1);
    return ShiftActionState(
      stepIndex: frozenStep,
      isException: true,
      exceptionLabel: 'Absent',
      isRemote: isRemote,
      primaryAction: role == ShiftActorRole.worker
          ? ShiftPrimaryAction(
              type: ShiftPrimaryActionType.dispute,
              label: app.hasAbsenceDispute ? 'Disputed' : 'Dispute',
              enabled: !app.hasAbsenceDispute,
            )
          : null,
      subtleActions: const [ShiftSubtleActionType.summary],
      hint: app.hasAbsenceDispute
          ? 'Dispute submitted. Employer and EarnZI support notified.'
          : 'Marked absent. Dispute if this is wrong',
      semanticLabel: 'Absent at Step $frozenStep of 5. Marked absent.',
      employerPriority: 6,
    );
  }

  if (app.isCancelled || app.isWithdrawn || app.status == 'rejected') {
    final frozenStep = app.checkInAt != null
        ? 3
        : (app.isAttendanceConfirmed || app.isEnRoute ? 2 : 1);
    final label = app.status == 'rejected' ? 'Declined' : 'Cancelled';
    return ShiftActionState(
      stepIndex: frozenStep,
      isException: true,
      exceptionLabel: label,
      isRemote: isRemote,
      primaryAction: role == ShiftActorRole.worker
          ? const ShiftPrimaryAction(
              type: ShiftPrimaryActionType.findSimilarShifts,
              label: 'Find Similar Shifts',
              enabled: true,
            )
          : null,
      subtleActions: const [ShiftSubtleActionType.summary],
      hint: app.isReleasedUnconfirmed
          ? 'Released because attendance was not confirmed in time.'
          : 'This shift was cancelled',
      semanticLabel: '$label at Step $frozenStep of 5. This shift was cancelled.',
      employerPriority: 6,
    );
  }

  if (isDisputed) {
    return ShiftActionState(
      stepIndex: 4,
      isException: true,
      exceptionLabel: 'Disputed',
      isRemote: isRemote,
      hint: 'Payment issue reported. Under employer & EarnZI review.',
      semanticLabel:
          'Disputed at Step 4 of 5. Payment issue reported and under review.',
      employerPriority: 2,
      primaryAction: role == ShiftActorRole.employer
          ? const ShiftPrimaryAction(
              type: ShiftPrimaryActionType.markAsPaid,
              label: 'Resolve & Mark Paid',
            )
          : null,
      subtleActions: const [
        ShiftSubtleActionType.summary,
        ShiftSubtleActionType.reportProblem,
      ],
    );
  }

  // Ended shifts offer no live actions if never started.
  if (endDt != null &&
      now.isAfter(endDt) &&
      app.earning == null &&
      app.checkInAt == null &&
      (app.isNotStarted || app.isPending)) {
    final endedStep = app.isPending
        ? 0
        : (app.isAttendanceConfirmed || app.isEnRoute ? 2 : 1);
    return ShiftActionState(
      stepIndex: endedStep,
      isRemote: isRemote,
      employerPriority: 6,
      subtleActions: const [ShiftSubtleActionType.summary],
      hint: 'This shift has ended.',
      semanticLabel: 'This shift has ended. No actions are available.',
    );
  }

  // ---------------------------------------------------------------------------
  // EMPLOYER ACTION MATRIX (Priority Order 1 -> 6)
  // ---------------------------------------------------------------------------
  if (role == ShiftActorRole.employer) {
    // 1. Urgent standby response
    if (app.isStandbyPendingResponse) {
      return const ShiftActionState(
        stepIndex: 0,
        employerPriority: 1,
        primaryAction: ShiftPrimaryAction(
          type: ShiftPrimaryActionType.acceptStandby,
          label: 'Accept',
        ),
        subtleActions: [ShiftSubtleActionType.decline],
        hint: 'Available now. Accept to book',
        semanticLabel: 'Priority 1, Urgent standby response. Next: Accept.',
      );
    }

    // 2. No-show risk (before T-1h -> Send Reminder; T-1h or later -> Find Standby)
    if (app.isNotStarted && app.isUnconfirmedRisk) {
      final isWithin1h = headingOpenAt != null && !now.isBefore(headingOpenAt);
      if (isWithin1h) {
        return ShiftActionState(
          stepIndex: 1,
          isRemote: isRemote,
          employerPriority: 2,
          primaryAction: const ShiftPrimaryAction(
            type: ShiftPrimaryActionType.requestStandby,
            label: 'Find Standby',
          ),
          subtleActions: const [ShiftSubtleActionType.callWorker],
          hint: 'Shift starts soon with no confirmation',
          semanticLabel:
              'Priority 2, No-show risk within 1 hour. Next: Find Standby.',
        );
      }
      return ShiftActionState(
        stepIndex: 1,
        isRemote: isRemote,
        employerPriority: 2,
        primaryAction: const ShiftPrimaryAction(
          type: ShiftPrimaryActionType.sendReminder,
          label: 'Send Reminder',
        ),
        subtleActions: const [ShiftSubtleActionType.callWorker],
        hint: 'No confirmation yet',
        semanticLabel: 'Priority 2, No-show risk. Next: Send Reminder.',
      );
    }

    // 3. Pending check-in
    if (app.isCheckInPending) {
      return ShiftActionState(
        stepIndex: 2,
        isRemote: isRemote,
        employerPriority: 3,
        primaryAction: ShiftPrimaryAction(
          type: ShiftPrimaryActionType.approveCheckIn,
          label: isRemote ? 'Confirm Start' : 'Confirm Check-in',
        ),
        subtleActions: const [ShiftSubtleActionType.reportProblem],
        hint: isRemote
            ? 'Worker says they started remote tasks'
            : 'Worker says they’ve arrived',
        semanticLabel: buildSemantics(2, 'Confirm Check-in'),
      );
    }

    // 3. Pending check-out
    if (app.isCheckOutPending) {
      return ShiftActionState(
        stepIndex: 3,
        isRemote: isRemote,
        employerPriority: 3,
        primaryAction: const ShiftPrimaryAction(
          type: ShiftPrimaryActionType.approveHours,
          label: 'Confirm Check-out',
        ),
        subtleActions: const [
          ShiftSubtleActionType.editHours,
          ShiftSubtleActionType.reportProblem,
        ],
        hint: 'Check the hours before confirming',
        semanticLabel: buildSemantics(3, 'Confirm Check-out'),
      );
    }

    // 5. Applicant
    if (app.isPending) {
      return ShiftActionState(
        stepIndex: 0,
        isRemote: isRemote,
        employerPriority: 5,
        primaryAction: const ShiftPrimaryAction(
          type: ShiftPrimaryActionType.acceptApplicant,
          label: 'Accept',
        ),
        subtleActions: const [
          ShiftSubtleActionType.profile,
          ShiftSubtleActionType.decline,
        ],
        hint: 'Review and accept to book',
        semanticLabel: 'Pending applicant. Next: Accept.',
      );
    }

    // 6. Completed (unpaid stays expanded & counted in Needs Attention; only fully paid collapses)
    if (app.isCompleted) {
      if (isPaidConfirmed) {
        return ShiftActionState(
          stepIndex: 5,
          isPaid: true,
          isRemote: isRemote,
          employerPriority: 6,
          primaryAction: isRated
              ? null
              : const ShiftPrimaryAction(
                  type: ShiftPrimaryActionType.rateWorker,
                  label: 'Rate Worker',
                ),
          subtleActions: const [
            ShiftSubtleActionType.summary,
            ShiftSubtleActionType.bookAgain,
          ],
          hint: 'Worker confirmed payment',
          semanticLabel: buildSemantics(5, isRated ? null : 'Rate Worker'),
        );
      }
      if (isEmployerMarkedPaidAwaitingConfirm) {
        return ShiftActionState(
          stepIndex: 4,
          isPaid: false,
          isRemote: isRemote,
          employerPriority: 4,
          primaryAction: null,
          subtleActions: const [ShiftSubtleActionType.summary],
          hint: 'Marked paid · waiting for worker confirmation',
          semanticLabel: buildSemantics(4, null),
        );
      }
      return ShiftActionState(
        stepIndex: 4,
        isRemote: isRemote,
        employerPriority: 3, // kept expanded & counted in Needs Attention
        primaryAction: const ShiftPrimaryAction(
          type: ShiftPrimaryActionType.markAsPaid,
          label: 'Mark Paid',
        ),
        subtleActions: const [ShiftSubtleActionType.summary],
        hint: 'Pay the worker, then mark it paid',
        semanticLabel: buildSemantics(4, 'Mark Paid'),
      );
    }

    // 4. Booked, by date
    final step = app.isCheckedIn
        ? 3
        : ((app.isAttendanceConfirmed || app.isEnRoute) ? 2 : 1);
    final openTime = confirmOpenAt != null
        ? Formatters.clockTime(confirmOpenAt)
        : 'T-3h';
    final hint = app.isCheckedIn
        ? 'Worker is checked in and working'
        : (app.isEnRoute
            ? 'Worker is heading to the workplace'
            : (app.isAttendanceConfirmed
                ? 'Worker confirmed attendance'
                : 'Worker confirms 3 hours before start'));
    return ShiftActionState(
      stepIndex: step,
      isRemote: isRemote,
      employerPriority: 4,
      primaryAction: (!app.isCheckedIn &&
              !app.isAttendanceConfirmed &&
              !app.isEnRoute)
          ? ShiftPrimaryAction(
              type: ShiftPrimaryActionType.waitingConfirm,
              label: 'Confirms at $openTime',
              enabled: false,
            )
          : null,
      subtleActions: const [
        ShiftSubtleActionType.cancel,
        ShiftSubtleActionType.summary,
      ],
      hint: hint,
      semanticLabel: buildSemantics(step, null),
    );
  }

  // ---------------------------------------------------------------------------
  // WORKER ACTION MATRIX
  // ---------------------------------------------------------------------------

  // Applied (before step 1)
  if (app.isPending) {
    return ShiftActionState(
      stepIndex: 0,
      isRemote: isRemote,
      primaryAction: const ShiftPrimaryAction(
        type: ShiftPrimaryActionType.applied,
        label: 'Applied',
        enabled: false,
      ),
      subtleActions: const [ShiftSubtleActionType.withdraw],
      hint: 'Waiting for employer confirmation',
      semanticLabel: buildSemantics(0, null),
    );
  }

  // Completed (Step 4) or Paid (Step 5)
  if (app.isCompleted) {
    if (isPaidConfirmed) {
      return ShiftActionState(
        stepIndex: 5,
        isPaid: true,
        isRemote: isRemote,
        primaryAction: isRated
            ? null
            : const ShiftPrimaryAction(
                type: ShiftPrimaryActionType.rateEmployer,
                label: 'Rate Employer',
              ),
        subtleActions: const [
          ShiftSubtleActionType.summary,
          ShiftSubtleActionType.receipt,
        ],
        hint: isRated ? 'All done' : 'Payment received. How was the shift?',
        semanticLabel: buildSemantics(5, isRated ? null : 'Rate Employer'),
      );
    }
    if (isEmployerMarkedPaidAwaitingConfirm) {
      final method = app.earning?.isBankTransfer == true ? 'bank transfer' : 'cash';
      return ShiftActionState(
        stepIndex: 4,
        isRemote: isRemote,
        primaryAction: const ShiftPrimaryAction(
          type: ShiftPrimaryActionType.confirmPayment,
          label: 'I Got the Money',
        ),
        subtleActions: const [ShiftSubtleActionType.notReceived],
        hint: 'Employer says they paid by $method. Did you get it?',
        semanticLabel: buildSemantics(4, 'I Got the Money'),
      );
    }
    return ShiftActionState(
      stepIndex: 4,
      isRemote: isRemote,
      primaryAction: const ShiftPrimaryAction(
        type: ShiftPrimaryActionType.awaitingPayment,
        label: 'Awaiting payment',
        enabled: false,
      ),
      subtleActions: const [
        ShiftSubtleActionType.summary,
        ShiftSubtleActionType.reportProblem,
      ],
      hint: 'Waiting for employer to pay $payText',
      semanticLabel: buildSemantics(4, 'Awaiting payment'),
    );
  }

  // Checked out, not approved yet (Step 3)
  if (app.isCheckOutPending) {
    return ShiftActionState(
      stepIndex: 3,
      isRemote: isRemote,
      primaryAction: const ShiftPrimaryAction(
        type: ShiftPrimaryActionType.awaitingPayment,
        label: 'Awaiting approval',
        enabled: false,
      ),
      subtleActions: const [ShiftSubtleActionType.summary],
      hint: 'Waiting for employer to confirm your check-out',
      semanticLabel: buildSemantics(3, 'Awaiting check-out approval'),
    );
  }

  // Checked In (Step 3)
  if (app.isCheckedIn) {
    final atOrAfterShiftEnd =
        endDt == null || !now.isBefore(endDt.subtract(const Duration(minutes: 10)));
    if (atOrAfterShiftEnd) {
      final label = isRemote ? 'Submit Work' : 'Check Out';
      return ShiftActionState(
        stepIndex: 3,
        isRemote: isRemote,
        primaryAction: ShiftPrimaryAction(
          type: isRemote
              ? ShiftPrimaryActionType.submitWork
              : ShiftPrimaryActionType.checkOut,
          label: label,
          requiresConfirmation: true,
        ),
        subtleActions: const [ShiftSubtleActionType.summary],
        hint: isRemote
            ? 'Submit your completed work before finishing'
            : 'Check out before you leave',
        semanticLabel: buildSemantics(3, label),
      );
    }
    final endLabel = Formatters.clockTime(endDt);
    return ShiftActionState(
      stepIndex: 3,
      isRemote: isRemote,
      primaryAction: ShiftPrimaryAction(
        type: isRemote
            ? ShiftPrimaryActionType.submitWork
            : ShiftPrimaryActionType.checkOut,
        label: isRemote ? 'Submit at $endLabel' : 'Check out at $endLabel',
        enabled: false,
      ),
      subtleActions: const [ShiftSubtleActionType.checkOutEarly],
      hint: 'You’re on shift',
      semanticLabel: buildSemantics(3, isRemote ? 'Submit Work' : 'Check Out'),
    );
  }

  // Check-in requested, waiting employer approval (Step 2)
  if (app.isCheckInPending) {
    return ShiftActionState(
      stepIndex: 2,
      isRemote: isRemote,
      primaryAction: const ShiftPrimaryAction(
        type: ShiftPrimaryActionType.checkIn,
        label: 'Waiting confirmation',
        enabled: false,
      ),
      subtleActions: [
        if (!isRemote) ShiftSubtleActionType.maps,
        ShiftSubtleActionType.reportProblem,
      ],
      hint: 'Waiting for employer to confirm your arrival',
      semanticLabel: buildSemantics(2, 'Employer check-in confirmation'),
    );
  }

  // Confirmed (Step 2)
  final isConfirmed = app.isAttendanceConfirmed || app.isEnRoute;
  if (isConfirmed) {
    final isLate = startDt != null && now.isAfter(startDt);
    final inCheckInWindow = checkInOpenAt == null || !now.isBefore(checkInOpenAt);
    final inHeadingWindow = headingOpenAt == null || !now.isBefore(headingOpenAt);

    if (isLate || inCheckInWindow) {
      final label = isRemote ? 'Start Work' : 'Check In';
      return ShiftActionState(
        stepIndex: 2,
        isRemote: isRemote,
        primaryAction: ShiftPrimaryAction(
          type: isRemote
              ? ShiftPrimaryActionType.startWork
              : ShiftPrimaryActionType.checkIn,
          label: label,
          enabled: true,
        ),
        subtleActions: [
          if (!isRemote) ShiftSubtleActionType.maps,
        ],
        hint: isLate
            ? 'You’re late. Check in or message the employer'
            : (isRemote
                ? 'Start your remote shift tasks now'
                : 'Check in when you reach the workplace'),
        semanticLabel: buildSemantics(2, label),
      );
    }

    if (app.isEnRoute) {
      return ShiftActionState(
        stepIndex: 2,
        isRemote: isRemote,
        primaryAction: ShiftPrimaryAction(
          type: isRemote
              ? ShiftPrimaryActionType.startWork
              : ShiftPrimaryActionType.checkIn,
          label: isRemote ? 'Start Work' : 'Check In',
          enabled: true,
        ),
        subtleActions: [
          if (!isRemote) ShiftSubtleActionType.maps,
        ],
        hint: isRemote
            ? 'Start your remote shift when ready'
            : 'Check in when you reach the workplace',
        semanticLabel: buildSemantics(2, isRemote ? 'Start Work' : 'Check In'),
      );
    }

    // Remote shifts skip "Heading to Workplace"
    if (inHeadingWindow && !isRemote) {
      return ShiftActionState(
        stepIndex: 2,
        isRemote: false,
        primaryAction: const ShiftPrimaryAction(
          type: ShiftPrimaryActionType.headingToWorkplace,
          label: 'Heading to Workplace',
        ),
        subtleActions: const [ShiftSubtleActionType.maps],
        hint: 'Tap when you leave so the employer knows',
        semanticLabel: buildSemantics(2, 'Heading to Workplace'),
      );
    }

    final unlockTime = isRemote ? checkInOpenAt : headingOpenAt;
    final unlockLabel = unlockTime != null
        ? Formatters.clockTime(unlockTime)
        : (isRemote ? '15 minutes before start' : '1 hour before start');
    return ShiftActionState(
      stepIndex: 2,
      isRemote: isRemote,
      primaryAction: ShiftPrimaryAction(
        type: isRemote
            ? ShiftPrimaryActionType.startWork
            : ShiftPrimaryActionType.headingToWorkplace,
        label: isRemote ? 'Start from $unlockLabel' : 'Leave from $unlockLabel',
        enabled: false,
      ),
      subtleActions: [
        if (!isRemote) ShiftSubtleActionType.maps,
        ShiftSubtleActionType.cancel,
      ],
      hint: isRemote
          ? 'All set. Start work 15 minutes before shift time'
          : 'All set. We’ll remind you when to leave',
      semanticLabel: buildSemantics(
        2,
        isRemote ? 'Start Work' : 'Heading to Workplace',
      ),
    );
  }

  // Booked (Step 1): Before T-3h vs T-3h (flexible/unparseable start time unlocks confirm immediately)
  final inConfirmWindow = app.isPendingConfirm ||
      app.isUnconfirmedRisk ||
      confirmOpenAt == null ||
      !now.isBefore(confirmOpenAt);
  if (inConfirmWindow) {
    return ShiftActionState(
      stepIndex: 1,
      isRemote: isRemote,
      primaryAction: const ShiftPrimaryAction(
        type: ShiftPrimaryActionType.confirmAttendance,
        label: 'Confirm Attendance',
      ),
      subtleActions: const [ShiftSubtleActionType.cancel],
      hint: 'Confirm now to keep your spot',
      semanticLabel: buildSemantics(1, 'Confirm Attendance'),
    );
  }

  final confirmAt = confirmOpenAt != null
      ? Formatters.clockTime(confirmOpenAt)
      : '3 hours before start';
  return ShiftActionState(
    stepIndex: 1,
    isRemote: isRemote,
    primaryAction: ShiftPrimaryAction(
      type: ShiftPrimaryActionType.confirmAttendance,
      label: 'Confirm from $confirmAt',
      enabled: false,
    ),
    subtleActions: [
      if (!isRemote) ShiftSubtleActionType.maps,
      ShiftSubtleActionType.cancel,
    ],
    hint: 'You’re booked. Confirm 3 hours before',
    semanticLabel: buildSemantics(1, 'Confirm Attendance'),
  );
}
