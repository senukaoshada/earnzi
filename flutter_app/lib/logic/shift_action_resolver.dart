import '../models/application_model.dart';
import '../theme/app_theme.dart';

enum ShiftActorRole { worker, employer }

enum ShiftPrimaryActionType {
  // Worker actions
  confirmAttendance,
  headingToWorkplace,
  checkIn,
  startWork,
  checkOut,
  submitWork,
  confirmPayment,

  // Employer actions
  acceptStandby,
  requestStandby,
  approveCheckIn,
  approveHours,
  acceptApplicant,
  markAsPaid,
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
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(type, label, enabled);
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
}

/// Single pure function deriving stepper state, primary action, subtle actions,
/// hint text, semantics, and employer priority from status, role, and server time.
ShiftActionState resolveShiftAction({
  required ApplicationModel app,
  required ShiftActorRole role,
  DateTime? serverTime,
}) {
  final now = (serverTime ?? DateTime.now()).toLocal();
  final shift = app.shift;
  final isRemote = shift?.workMode.toLowerCase() == 'online';
  final startDt = shift?.startDateTime;
  final endDt = startDt?.add(
    Duration(minutes: ((shift?.durationHours ?? 5.0) * 60).round()),
  );

  final confirmOpenAt = startDt?.subtract(const Duration(hours: 3));
  final confirmDeadlineAt = startDt?.subtract(const Duration(hours: 2));
  final headingOpenAt = startDt?.subtract(const Duration(hours: 1));
  final checkInOpenAt = startDt?.subtract(const Duration(minutes: 15));

  final double expectedPay = app.earning?.calculatedAmount ??
      ((shift?.payAmount ?? 0) +
          (app.isStandbyReplacement ? app.surgeBonusAmount : 0));
  final payText = Formatters.lkr(expectedPay);

  final isDisputed = app.earning?.isIssueReported == true;
  final isPaidConfirmed = app.earning?.isPaid == true &&
      !(app.earning?.needsCashReceipt == true);
  final isEmployerMarkedPaidAwaitingConfirm =
      app.earning?.needsCashReceipt == true;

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

  // Exceptions freeze the stepper and highlight the current step in rose.
  if (app.isAbsent || app.isCancelled || app.isWithdrawn || app.status == 'rejected') {
    final frozenStep = app.checkInAt != null
        ? 3
        : (app.isAttendanceConfirmed || app.isEnRoute ? 2 : 1);
    final label = app.isAbsent
        ? 'No-show'
        : (app.status == 'rejected' ? 'Declined' : 'Cancelled');
    final hint = app.isAbsent
        ? 'Marked as no-show. Your slot was reopened for a standby worker.'
        : (app.isReleasedUnconfirmed
            ? 'Released because attendance was not confirmed in time.'
            : (app.cancelledBy == 'employer'
                ? 'Cancelled by the employer. No impact on your reliability.'
                : 'This booking is closed.'));
    return ShiftActionState(
      stepIndex: frozenStep,
      isException: true,
      exceptionLabel: label,
      isRemote: isRemote,
      hint: hint,
      semanticLabel: '$label at Step $frozenStep of 5. $hint',
      employerPriority: 6,
      subtleActions: const [ShiftSubtleActionType.summary],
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

  // Ended shifts offer no live actions: if the shift is over and this booking
  // never started (no check-in, no earning), nothing is actionable anymore.
  // (Server-side guards + `expire_ended_shifts` enforce the same rule.)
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
    // Priority 1: Standby responded
    if (app.isStandbyPendingResponse) {
      final startLabel =
          shift != null ? Formatters.cleanTimeText(shift.startTime) : 'shift start';
      return ShiftActionState(
        stepIndex: 0,
        isRemote: isRemote,
        employerPriority: 1,
        primaryAction: const ShiftPrimaryAction(
          type: ShiftPrimaryActionType.acceptStandby,
          label: 'Accept Standby',
        ),
        subtleActions: const [ShiftSubtleActionType.decline],
        hint: 'Can start at $startLabel',
        semanticLabel: 'Priority 1, Standby responded. Next: Accept Standby.',
      );
    }

    // Priority 2: Unconfirmed, no-show risk
    if (app.isNotStarted && app.isUnconfirmedRisk) {
      final dl = confirmDeadlineAt != null
          ? Formatters.clockTime(confirmDeadlineAt)
          : 'start deadline';
      return ShiftActionState(
        stepIndex: 1,
        isRemote: isRemote,
        employerPriority: 2,
        primaryAction: const ShiftPrimaryAction(
          type: ShiftPrimaryActionType.requestStandby,
          label: 'Request Standby',
        ),
        subtleActions: const [ShiftSubtleActionType.callWorker],
        hint: 'No confirmation yet. Deadline $dl',
        semanticLabel: 'Priority 2, Unconfirmed no-show risk. Next: Request Standby.',
      );
    }

    // Priority 3: Worker at site (check-in pending)
    if (app.isCheckInPending) {
      return ShiftActionState(
        stepIndex: 2,
        isRemote: isRemote,
        employerPriority: 3,
        primaryAction: ShiftPrimaryAction(
          type: ShiftPrimaryActionType.approveCheckIn,
          label: isRemote ? 'Approve Start' : 'Approve Check In',
        ),
        subtleActions: const [ShiftSubtleActionType.reportProblem],
        hint: isRemote
            ? 'Confirm worker started remote tasks, then approve'
            : 'Check the person, then approve',
        semanticLabel: buildSemantics(2, 'Approve Check In'),
      );
    }

    // Priority 3: Worker checked out (check-out pending)
    if (app.isCheckOutPending) {
      return ShiftActionState(
        stepIndex: 3,
        isRemote: isRemote,
        employerPriority: 3,
        primaryAction: const ShiftPrimaryAction(
          type: ShiftPrimaryActionType.approveHours,
          label: 'Approve Hours',
        ),
        subtleActions: const [
          ShiftSubtleActionType.editHours,
          ShiftSubtleActionType.reportProblem,
        ],
        hint: 'Review times before approving',
        semanticLabel: buildSemantics(3, 'Approve Hours'),
      );
    }

    // Priority 5: Pending applicant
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
          ShiftSubtleActionType.decline,
          ShiftSubtleActionType.profile,
        ],
        hint: 'Accepting books this worker',
        semanticLabel: 'Pending applicant. Next: Accept.',
      );
    }

    // Completed: paid & confirmed = Priority 6 (History);
    // marked paid awaiting worker confirmation = Priority 4;
    // unpaid = Priority 3 (never collapse money still owed).
    if (app.isCompleted) {
      if (isPaidConfirmed) {
        return ShiftActionState(
          stepIndex: 5,
          isPaid: true,
          isRemote: isRemote,
          employerPriority: 6,
          primaryAction: null,
          subtleActions: const [
            ShiftSubtleActionType.receipt,
            ShiftSubtleActionType.bookAgain,
          ],
          hint: 'Worker confirmed payment',
          semanticLabel: buildSemantics(5, null),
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
        employerPriority: 3,
        primaryAction: ShiftPrimaryAction(
          type: ShiftPrimaryActionType.markAsPaid,
          label: 'Mark Paid · $payText',
        ),
        subtleActions: const [ShiftSubtleActionType.summary],
        hint: 'Pay the worker, then mark it here',
        semanticLabel: buildSemantics(4, 'Mark Paid'),
      );
    }

    // Priority 4: Booked / Confirmed / Working
    final step = app.isCheckedIn
        ? 3
        : ((app.isAttendanceConfirmed || app.isEnRoute) ? 2 : 1);
    final openTime = confirmOpenAt != null
        ? Formatters.clockTime(confirmOpenAt)
        : '3 hours before start';
    final hint = app.isCheckedIn
        ? 'Worker is checked in and working'
        : (app.isEnRoute
            ? 'Worker is heading to the workplace'
            : (app.isAttendanceConfirmed
                ? 'Worker confirmed attendance'
                : 'Worker confirms from $openTime'));
    return ShiftActionState(
      stepIndex: step,
      isRemote: isRemote,
      employerPriority: 4,
      primaryAction: null,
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
      primaryAction: null,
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
        primaryAction: null,
        subtleActions: const [
          ShiftSubtleActionType.receipt,
          ShiftSubtleActionType.rate,
        ],
        hint: '$payText received',
        semanticLabel: buildSemantics(5, null),
      );
    }
    if (isEmployerMarkedPaidAwaitingConfirm) {
      return ShiftActionState(
        stepIndex: 4,
        isRemote: isRemote,
        primaryAction: const ShiftPrimaryAction(
          type: ShiftPrimaryActionType.confirmPayment,
          label: 'Confirm Payment',
        ),
        subtleActions: const [ShiftSubtleActionType.notReceived],
        hint: 'Confirm once the money reaches you',
        semanticLabel: buildSemantics(4, 'Confirm Payment'),
      );
    }
    final dueDateLabel = shift != null
        ? Formatters.shortDate(shift.shiftDate.add(const Duration(days: 2)))
        : 'settlement date';
    return ShiftActionState(
      stepIndex: 4,
      isRemote: isRemote,
      primaryAction: null,
      subtleActions: const [
        ShiftSubtleActionType.summary,
        ShiftSubtleActionType.reportProblem,
      ],
      hint: 'Your employer owes $payText by $dueDateLabel',
      semanticLabel: buildSemantics(4, 'Await payment'),
    );
  }

  // Checked out, not approved yet (Step 3)
  if (app.isCheckOutPending) {
    return ShiftActionState(
      stepIndex: 3,
      isRemote: isRemote,
      primaryAction: null,
      subtleActions: const [ShiftSubtleActionType.summary],
      hint: 'Waiting for employer to approve your hours',
      semanticLabel: buildSemantics(3, 'Await hours approval'),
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
        subtleActions: const [
          ShiftSubtleActionType.summary,
          ShiftSubtleActionType.reportProblem,
        ],
        hint: isRemote
            ? 'Submit your completed work for employer approval'
            : 'Check out before you leave',
        semanticLabel: buildSemantics(3, label),
      );
    }
    final endLabel = Formatters.clockTime(endDt);
    return ShiftActionState(
      stepIndex: 3,
      isRemote: isRemote,
      primaryAction: null,
      subtleActions: const [
        ShiftSubtleActionType.summary,
        ShiftSubtleActionType.checkOutEarly,
        ShiftSubtleActionType.reportProblem,
      ],
      hint: isRemote
          ? 'Submit Work opens at $endLabel'
          : 'Check out opens at $endLabel',
      semanticLabel: buildSemantics(3, isRemote ? 'Submit Work' : 'Check Out'),
    );
  }

  // Check-in requested, waiting employer approval (Step 2)
  if (app.isCheckInPending) {
    return ShiftActionState(
      stepIndex: 2,
      isRemote: isRemote,
      primaryAction: null,
      subtleActions: [
        if (!isRemote) ShiftSubtleActionType.maps,
        ShiftSubtleActionType.reportProblem,
      ],
      hint: 'Waiting for employer to confirm your arrival',
      semanticLabel: buildSemantics(2, 'Employer check-in approval'),
    );
  }

  // Confirmed (Step 2): Before T-1h, Heading window (T-1h..T-15m), On the way, Check-in window (from T-15m)
  final isConfirmed = app.isAttendanceConfirmed || app.isEnRoute;
  if (isConfirmed) {
    final inCheckInWindow = checkInOpenAt == null || !now.isBefore(checkInOpenAt);
    final inHeadingWindow = headingOpenAt == null || !now.isBefore(headingOpenAt);

    if (inCheckInWindow) {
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
          ShiftSubtleActionType.reportProblem,
        ],
        hint: isRemote
            ? 'Start your remote shift tasks now'
            : 'Scan the site QR code or tap Check In at the workplace',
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
          enabled: false,
        ),
        subtleActions: [
          if (!isRemote) ShiftSubtleActionType.maps,
          ShiftSubtleActionType.runningLate,
        ],
        hint: isRemote
            ? 'Start Work unlocks 15 minutes before shift start'
            : 'Check in when you reach the workplace',
        semanticLabel: buildSemantics(2, isRemote ? 'Start Work' : 'Check In'),
      );
    }

    if (inHeadingWindow && !isRemote) {
      return ShiftActionState(
        stepIndex: 2,
        isRemote: false,
        primaryAction: const ShiftPrimaryAction(
          type: ShiftPrimaryActionType.headingToWorkplace,
          label: 'Heading to Workplace',
        ),
        subtleActions: const [
          ShiftSubtleActionType.maps,
          ShiftSubtleActionType.runningLate,
        ],
        hint: 'Tell your employer you’re on the way',
        semanticLabel: buildSemantics(2, 'Heading to Workplace'),
      );
    }

    final remindAt = headingOpenAt != null
        ? Formatters.clockTime(headingOpenAt)
        : '1 hour before start';
    return ShiftActionState(
      stepIndex: 2,
      isRemote: isRemote,
      primaryAction: null,
      subtleActions: [
        if (!isRemote) ShiftSubtleActionType.maps,
        ShiftSubtleActionType.cancel,
      ],
      hint: 'You’re set. We’ll remind you at $remindAt',
      semanticLabel: buildSemantics(
        2,
        isRemote ? 'Start Work' : 'Heading to Workplace',
      ),
    );
  }

  // Booked (Step 1): Before T-3h vs From T-3h (Confirm Attendance)
  final inConfirmWindow = app.isPendingConfirm ||
      app.isUnconfirmedRisk ||
      (confirmOpenAt != null && !now.isBefore(confirmOpenAt));
  if (inConfirmWindow) {
    final dl = confirmDeadlineAt != null
        ? Formatters.clockTime(confirmDeadlineAt)
        : 'shift deadline';
    return ShiftActionState(
      stepIndex: 1,
      isRemote: isRemote,
      primaryAction: const ShiftPrimaryAction(
        type: ShiftPrimaryActionType.confirmAttendance,
        label: 'Confirm Attendance',
      ),
      subtleActions: [
        if (!isRemote) ShiftSubtleActionType.maps,
        ShiftSubtleActionType.cancel,
      ],
      hint: 'Confirm by $dl to keep your spot',
      semanticLabel: buildSemantics(1, 'Confirm Attendance'),
    );
  }

  final askAt = confirmOpenAt != null
      ? Formatters.clockTime(confirmOpenAt)
      : '3 hours before start';
  return ShiftActionState(
    stepIndex: 1,
    isRemote: isRemote,
    primaryAction: null,
    subtleActions: [
      if (!isRemote) ShiftSubtleActionType.maps,
      ShiftSubtleActionType.cancel,
    ],
    hint: 'We’ll ask you to confirm at $askAt',
    semanticLabel: buildSemantics(1, 'Confirm Attendance'),
  );
}
