import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../logic/shift_action_resolver.dart';
import '../theme/app_theme.dart';

/// EarnZI's signature 5-step Shift Path stepper:
/// Booked -> Confirmed -> Checked In -> Completed -> Paid.
///
/// - Done steps: filled with a tick (450 ms easeOutCubic connector fill + node pop)
/// - Current step: ringed (#A5F3FC [Ez.stepRing] on hero gradients, royal blue on white)
/// - Later steps: outlined
/// - Exception (Absent / Cancelled / Disputed): stops at that node in red with a text label
/// - Hero shows all 5 labels; compact list cards show dots + "Step 2 of 5 · Confirmed"
class ShiftPathStepper extends StatelessWidget {
  final int currentStep; // 0..5
  final bool isException;
  final String? exceptionLabel;
  final bool isPaid;
  final bool onGradient;
  final bool compact;
  final String? semanticLabel;

  static const _labels = [
    'Booked',
    'Confirmed',
    'Checked In',
    'Completed',
    'Paid',
  ];

  const ShiftPathStepper({
    super.key,
    required this.currentStep,
    this.isException = false,
    this.exceptionLabel,
    this.isPaid = false,
    this.onGradient = false,
    this.compact = false,
    this.semanticLabel,
  });

  factory ShiftPathStepper.fromState(
    ShiftActionState state, {
    bool onGradient = false,
    bool compact = false,
  }) {
    return ShiftPathStepper(
      currentStep: state.stepIndex,
      isException: state.isException,
      exceptionLabel: state.exceptionLabel,
      isPaid: state.isPaid,
      onGradient: onGradient,
      compact: compact,
      semanticLabel: state.semanticLabel,
    );
  }

  @override
  Widget build(BuildContext context) {
    final connectorDuration = ezMotion(context, 450);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final effectiveStep = currentStep.clamp(0, 5);
    final currentLabel = isException && exceptionLabel != null
        ? exceptionLabel!
        : (effectiveStep <= 0 ? 'Applied' : _labels[(effectiveStep - 1).clamp(0, 4)]);

    return Semantics(
      label: semanticLabel ??
          'Step ${effectiveStep.clamp(1, 5)} of 5, $currentLabel',
      container: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showAllLabels =
              !compact && constraints.maxWidth >= 270 && textScale <= 1.25;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: List.generate(9, (idx) {
                  if (idx.isEven) {
                    final stepNum = (idx ~/ 2) + 1;
                    final isDone = isPaid
                        ? true
                        : (!isException && stepNum < effectiveStep) ||
                            (isException && stepNum < effectiveStep);
                    final isCurrent =
                        !isPaid && stepNum == effectiveStep && effectiveStep > 0;
                    final isPaidDot = stepNum == 5 && (isPaid || effectiveStep >= 5);

                    return _StepNode(
                      isDone: isDone,
                      isCurrent: isCurrent,
                      isException: isException && isCurrent,
                      isPaidDot: isPaidDot,
                      onGradient: onGradient,
                      compact: compact,
                      duration: connectorDuration,
                    );
                  } else {
                    final leftStep = (idx ~/ 2) + 1;
                    final filled = isPaid || effectiveStep > leftStep;
                    final isPaidConnector = leftStep == 4 && isPaid;
                    return Expanded(
                      child: _AnimatedConnector(
                        filled: filled,
                        isPaid: isPaidConnector,
                        onGradient: onGradient,
                        duration: connectorDuration,
                      ),
                    );
                  }
                }),
              ),
              const SizedBox(height: 8),

              if (showAllLabels)
                Row(
                  children: List.generate(5, (i) {
                    final stepNum = i + 1;
                    final isCurrent = stepNum == effectiveStep;
                    final isPaidStep = stepNum == 5 && isPaid;
                    Color textColor;
                    if (onGradient) {
                      // WCAG AA: solid white text on hero gradients
                      textColor = Colors.white;
                    } else if (isException && isCurrent) {
                      textColor = Ez.danger;
                    } else if (isPaidStep) {
                      textColor = Ez.money;
                    } else if (isCurrent) {
                      textColor = Ez.blue;
                    } else {
                      textColor = Ez.ink2;
                    }
                    final labelText = (isException && isCurrent && exceptionLabel != null)
                        ? exceptionLabel!
                        : _labels[i];
                    return Expanded(
                      child: Text(
                        labelText,
                        textAlign: i == 0
                            ? TextAlign.left
                            : (i == 4 ? TextAlign.right : TextAlign.center),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: ezText(
                          12,
                          15,
                          (isCurrent || isPaidStep)
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ).copyWith(color: textColor),
                      ),
                    );
                  }),
                )
              else
                Row(
                  children: [
                    if (isException) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Ez.dangerTint,
                          borderRadius: BorderRadius.circular(Ez.rPill),
                        ),
                        child: Text(
                          currentLabel,
                          style: EzText.chip.copyWith(
                            color: Ez.danger,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        effectiveStep <= 0
                            ? 'Applied · Waiting for employer'
                            : 'Step $effectiveStep of 5 · $currentLabel',
                        style: EzText.chip.copyWith(
                          fontWeight: FontWeight.w700,
                          color: onGradient
                              ? Colors.white
                              : (isException
                                  ? Ez.danger
                                  : (isPaid ? Ez.money : Ez.blue)),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

class _StepNode extends StatelessWidget {
  final bool isDone;
  final bool isCurrent;
  final bool isException;
  final bool isPaidDot;
  final bool onGradient;
  final bool compact;
  final Duration duration;

  const _StepNode({
    required this.isDone,
    required this.isCurrent,
    required this.isException,
    required this.isPaidDot,
    required this.onGradient,
    required this.compact,
    required this.duration,
  });

  @override
  Widget build(BuildContext context) {
    final size = compact ? 18.0 : 22.0;
    Color bg;
    Color border;
    Color iconColor = Colors.white;

    if (isException) {
      bg = Ez.danger;
      border = Ez.danger;
    } else if (isPaidDot) {
      bg = onGradient ? Colors.white : Ez.money;
      border = bg;
      iconColor = onGradient ? Ez.money : Colors.white;
    } else if (isDone) {
      bg = onGradient ? Colors.white : Ez.blue;
      border = bg;
      iconColor = onGradient ? Ez.blue : Colors.white;
    } else if (isCurrent) {
      bg = onGradient ? Ez.blue : Ez.surface;
      border = onGradient ? Ez.stepRing : Ez.blue;
    } else {
      bg = Colors.transparent;
      border = onGradient
          ? Colors.white.withValues(alpha: 0.55)
          : Ez.border;
    }

    return AnimatedScale(
      scale: isCurrent ? 1.08 : 1.0,
      duration: ezMotion(context, 280),
      curve: Curves.easeOutBack,
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: bg,
          border: Border.all(
            color: border,
            width: isCurrent ? 2.4 : 1.8,
          ),
          boxShadow: isCurrent
              ? [
                  BoxShadow(
                    color: (isException
                            ? Ez.danger
                            : (onGradient ? Ez.stepRing : Ez.blue))
                        .withValues(alpha: onGradient ? 0.42 : 0.24),
                    blurRadius: 0,
                    spreadRadius: 4,
                  ),
                ]
              : null,
        ),
        alignment: Alignment.center,
        child: isException
            ? Icon(
                Icons.close_rounded,
                size: compact ? 11 : 13,
                color: Colors.white,
              )
            : (isDone || isPaidDot)
                ? Icon(
                    Icons.check_rounded,
                    size: compact ? 11 : 13.5,
                    color: iconColor,
                  )
                : isCurrent
                    ? Container(
                        width: compact ? 6 : 7,
                        height: compact ? 6 : 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: onGradient ? Ez.stepRing : Ez.blue,
                        ),
                      )
                    : null,
      ),
    );
  }
}

class _AnimatedConnector extends StatelessWidget {
  final bool filled;
  final bool isPaid;
  final bool onGradient;
  final Duration duration;

  const _AnimatedConnector({
    required this.filled,
    required this.isPaid,
    required this.onGradient,
    required this.duration,
  });

  @override
  Widget build(BuildContext context) {
    final trackColor =
        onGradient ? Colors.white.withValues(alpha: 0.30) : Ez.border;
    final fillColor = isPaid
        ? (onGradient ? Colors.white : Ez.money)
        : (onGradient ? Ez.stepRing : Ez.blue);

    return Container(
      height: 2.5,
      margin: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        color: trackColor,
        borderRadius: BorderRadius.circular(2),
      ),
      alignment: Alignment.centerLeft,
      child: LayoutBuilder(
        builder: (context, constraints) => AnimatedContainer(
          duration: duration,
          curve: Curves.easeOutCubic,
          width: filled ? constraints.maxWidth : 0,
          height: 2.5,
          decoration: BoxDecoration(
            color: fillColor,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}

/// Live-region status hint line announced to screen readers when status changes.
class ShiftHintLine extends StatelessWidget {
  final String hint;
  final bool onGradient;
  final bool isException;
  final bool isPaid;

  const ShiftHintLine({
    super.key,
    required this.hint,
    this.onGradient = false,
    this.isException = false,
    this.isPaid = false,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: onGradient
          ? Row(
              children: [
                const Icon(
                  Icons.info_outline_rounded,
                  size: 15,
                  color: Colors.white,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    hint,
                    style: EzText.meta.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            )
          : Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: isException
                    ? Ez.dangerTint
                    : (isPaid ? Ez.moneyTint : Ez.bg),
                borderRadius: BorderRadius.circular(Ez.rTile),
              ),
              child: Row(
                children: [
                  Icon(
                    isException
                        ? Icons.error_outline_rounded
                        : (isPaid
                            ? Icons.check_circle_rounded
                            : Icons.info_outline_rounded),
                    size: 16,
                    color: isException
                        ? Ez.danger
                        : (isPaid ? Ez.money : Ez.blue),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      hint,
                      style: EzText.meta.copyWith(
                        fontWeight: FontWeight.w600,
                        color: isException
                            ? Ez.danger
                            : (isPaid ? Ez.money : Ez.ink),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// Consistent Shift Action Bar:
/// - Chat outlined on the left (flex 2)
/// - Primary filled on the right (flex 3) — Royal Blue everywhere (white on hero gradient)
/// - AnimatedSwitcher 220 ms fade + slide, keyed by action
/// - Spinner inside button blocking repeat taps
class ShiftActionBar extends StatefulWidget {
  final ShiftPrimaryAction? primaryAction;
  final bool busy;
  final bool onGradient;
  final VoidCallback? onChat;
  final ValueChanged<ShiftPrimaryAction>? onPrimary;

  const ShiftActionBar({
    super.key,
    required this.primaryAction,
    this.busy = false,
    this.onGradient = false,
    this.onChat,
    this.onPrimary,
  });

  @override
  State<ShiftActionBar> createState() => _ShiftActionBarState();
}

class _ShiftActionBarState extends State<ShiftActionBar> {
  bool _transitionLocked = false;
  Timer? _guardTimer;

  @override
  void didUpdateWidget(covariant ShiftActionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.primaryAction?.type != widget.primaryAction?.type &&
        widget.primaryAction != null) {
      _transitionLocked = true;
      _guardTimer?.cancel();
      _guardTimer = Timer(const Duration(milliseconds: 500), () {
        if (mounted) setState(() => _transitionLocked = false);
      });
    }
  }

  @override
  void dispose() {
    _guardTimer?.cancel();
    super.dispose();
  }

  void _handlePrimaryTap(ShiftPrimaryAction action) {
    if (widget.busy || _transitionLocked || !action.enabled) return;
    HapticFeedback.selectionClick();
    widget.onPrimary?.call(action);
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.primaryAction;
    final canTapPrimary =
        action != null && action.enabled && !widget.busy && !_transitionLocked;
    final switchDuration = ezMotion(context, 220);

    final chatButton = OutlinedButton.icon(
      onPressed: widget.onChat == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              widget.onChat!();
            },
      style: widget.onGradient
          ? OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: BorderSide(
                color: Colors.white.withValues(alpha: 0.72),
                width: 1.4,
              ),
              minimumSize: const Size(48, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Ez.rButton),
              ),
            )
          : OutlinedButton.styleFrom(
              foregroundColor: Ez.ink,
              side: const BorderSide(color: Ez.border, width: 1.3),
              minimumSize: const Size(48, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Ez.rButton),
              ),
            ),
      icon: Icon(
        Icons.chat_bubble_outline_rounded,
        size: 17,
        color: widget.onGradient ? Colors.white : Ez.blue,
      ),
      label: const Text(
        'Chat',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );

    return Row(
      children: [
        Expanded(flex: 2, child: chatButton),
        const SizedBox(width: 10),
        Expanded(
          flex: 3,
          child: AnimatedSwitcher(
            duration: switchDuration,
            transitionBuilder: (child, anim) {
              if (switchDuration == Duration.zero) return child;
              return FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.12),
                    end: Offset.zero,
                  ).animate(CurvedAnimation(
                    parent: anim,
                    curve: Curves.easeOutCubic,
                  )),
                  child: child,
                ),
              );
            },
            child: action == null
                ? const SizedBox.shrink(key: ValueKey('no-primary'))
                : FilledButton(
                    key: ValueKey('${action.type}-${action.enabled}-${action.label}'),
                    onPressed:
                        canTapPrimary ? () => _handlePrimaryTap(action) : null,
                    style: widget.onGradient
                        ? FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Ez.blue,
                            disabledBackgroundColor: Ez.glass,
                            disabledForegroundColor: Colors.white,
                            minimumSize: const Size(double.infinity, 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(Ez.rButton),
                            ),
                          )
                        : FilledButton.styleFrom(
                            backgroundColor:
                                action.type == ShiftPrimaryActionType.dispute
                                    ? Ez.danger
                                    : Ez.blue,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor: Ez.bg,
                            disabledForegroundColor: Ez.ink2,
                            minimumSize: const Size(double.infinity, 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(Ez.rButton),
                            ),
                          ),
                    child: widget.busy
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: widget.onGradient ? Ez.blue : Colors.white,
                            ),
                          )
                        : Text(
                            action.label,
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                          ),
                  ),
          ),
        ),
      ],
    );
  }
}
