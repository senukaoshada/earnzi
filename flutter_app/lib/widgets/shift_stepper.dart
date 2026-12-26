import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../logic/shift_action_resolver.dart';
import '../theme/app_theme.dart';

/// EarnZI's signature 5-step Shift Path stepper:
/// Booked -> Confirmed -> Checked In -> Completed -> Paid.
///
/// - Done steps: blue with check mark (animated 450 ms easeOutCubic connector fill)
/// - Current step: blue halo
/// - Future steps: outlined
/// - Paid (step 5): emerald fill (500 ms)
/// - Exception (Cancelled / No-show / Disputed): frozen in rose (#BE123C)
/// - Responsive labels: shows all 5 labels when width allows, or current + next when tight
/// - Full Semantics label for screen readers
class ShiftPathStepper extends StatelessWidget {
  final int currentStep; // 0..5
  final bool isException;
  final bool isPaid;
  final bool onGradient;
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
    this.isPaid = false,
    this.onGradient = false,
    this.semanticLabel,
  });

  factory ShiftPathStepper.fromState(
    ShiftActionState state, {
    bool onGradient = false,
  }) {
    return ShiftPathStepper(
      currentStep: state.stepIndex,
      isException: state.isException,
      isPaid: state.isPaid,
      onGradient: onGradient,
      semanticLabel: state.semanticLabel,
    );
  }

  @override
  Widget build(BuildContext context) {
    final connectorDuration = ezMotion(context, 450);
    final paidDuration = ezMotion(context, 500);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);

    return Semantics(
      label: semanticLabel ??
          'Step ${currentStep.clamp(1, 5)} of 5, ${_labels[(currentStep.clamp(1, 5)) - 1]}',
      container: true,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showAllLabels = constraints.maxWidth >= 280 && textScale <= 1.25;
          final effectiveStep = currentStep.clamp(0, 5);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Dots + animated connectors
              Row(
                children: List.generate(9, (idx) {
                  if (idx.isEven) {
                    final stepNum = (idx ~/ 2) + 1;
                    final isDone = isPaid
                        ? true
                        : (stepNum < effectiveStep ||
                            (stepNum == 5 && isPaid));
                    final isCurrent =
                        !isPaid && stepNum == effectiveStep && effectiveStep > 0;
                    final isPaidDot = stepNum == 5 && (isPaid || effectiveStep >= 5);

                    return _StepNode(
                      isDone: isDone,
                      isCurrent: isCurrent,
                      isException: isException && isCurrent,
                      isPaidDot: isPaidDot,
                      onGradient: onGradient,
                      duration: isPaidDot ? paidDuration : connectorDuration,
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
              const SizedBox(height: 6),

              // Responsive labels
              if (showAllLabels)
                Row(
                  children: List.generate(5, (i) {
                    final stepNum = i + 1;
                    final isCurrent = stepNum == effectiveStep;
                    final isPaidStep = stepNum == 5 && isPaid;
                    Color textColor;
                    if (onGradient) {
                      textColor = isPaidStep
                          ? Ez.mintOnBlue
                          : (isCurrent
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.78));
                    } else if (isException && isCurrent) {
                      textColor = Ez.danger;
                    } else if (isPaidStep) {
                      textColor = Ez.money;
                    } else if (isCurrent) {
                      textColor = Ez.primaryDeep;
                    } else {
                      textColor = Ez.inkSecondary;
                    }
                    return Expanded(
                      child: Text(
                        _labels[i],
                        textAlign: i == 0
                            ? TextAlign.left
                            : (i == 4 ? TextAlign.right : TextAlign.center),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.25,
                          fontWeight: (isCurrent || isPaidStep)
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: textColor,
                        ),
                      ),
                    );
                  }),
                )
              else
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        effectiveStep <= 0
                            ? 'Applied'
                            : _labels[(effectiveStep - 1).clamp(0, 4)],
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: onGradient
                              ? Colors.white
                              : (isException
                                  ? Ez.danger
                                  : (isPaid ? Ez.money : Ez.primaryDeep)),
                        ),
                      ),
                    ),
                    if (effectiveStep < 5 && !isException)
                      Flexible(
                        child: Text(
                          'Next: ${_labels[effectiveStep.clamp(0, 4)]}',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: onGradient
                                ? Colors.white.withValues(alpha: 0.82)
                                : Ez.inkSecondary,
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
  final Duration duration;

  const _StepNode({
    required this.isDone,
    required this.isCurrent,
    required this.isException,
    required this.isPaidDot,
    required this.onGradient,
    required this.duration,
  });

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color border;
    Color iconColor = Colors.white;

    if (isException) {
      bg = Ez.danger;
      border = Ez.danger;
    } else if (isPaidDot) {
      bg = onGradient ? Ez.mintOnBlue : Ez.money;
      border = bg;
      iconColor = onGradient ? Ez.ink : Colors.white;
    } else if (isDone) {
      bg = onGradient ? Colors.white : Ez.primary;
      border = bg;
      iconColor = onGradient ? Ez.primaryDeep : Colors.white;
    } else if (isCurrent) {
      bg = onGradient ? Colors.white : Ez.primary;
      border = onGradient ? Colors.white : Ez.primary;
    } else {
      bg = onGradient ? Colors.transparent : Ez.surface;
      border = onGradient
          ? Colors.white.withValues(alpha: 0.45)
          : Ez.controlBorder;
    }

    return AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: bg,
        border: Border.all(color: border, width: 1.8),
        boxShadow: isCurrent
            ? [
                BoxShadow(
                  color: (isException
                          ? Ez.danger
                          : (onGradient ? Colors.white : Ez.primary))
                      .withValues(alpha: 0.28),
                  blurRadius: 0,
                  spreadRadius: 4,
                ),
              ]
            : null,
      ),
      alignment: Alignment.center,
      child: isException
          ? const Icon(Icons.priority_high_rounded, size: 13, color: Colors.white)
          : (isDone || isPaidDot)
              ? AnimatedScale(
                  scale: 1.0,
                  duration: ezMotion(context, 300),
                  child: Icon(Icons.check_rounded, size: 13.5, color: iconColor),
                )
              : isCurrent
                  ? Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: onGradient ? Ez.primaryDeep : Colors.white,
                      ),
                    )
                  : null,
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
        onGradient ? Colors.white.withValues(alpha: 0.26) : Ez.divider;
    final fillColor = isPaid
        ? (onGradient ? Ez.mintOnBlue : Ez.money)
        : (onGradient ? Colors.white : Ez.primary);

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

/// Consistent Shift Action Bar:
/// - Chat on the left (outlined, flex 2)
/// - Primary action on the right (filled, flex 3)
/// - When no primary action is due, Chat stays on the left & nothing replaces Primary
/// - AnimatedSwitcher 200 ms fade + 600 ms tap-transition guard against double-tap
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
      // 600 ms guard so a fast double-tap cannot trigger consecutive transitions
      _transitionLocked = true;
      _guardTimer?.cancel();
      _guardTimer = Timer(const Duration(milliseconds: 600), () {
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
                color: Colors.white.withValues(alpha: 0.65),
                width: 1.4,
              ),
              minimumSize: const Size(48, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Ez.rControl),
              ),
            )
          : OutlinedButton.styleFrom(
              foregroundColor: Ez.ink,
              side: const BorderSide(color: Ez.controlBorder, width: 1.2),
              minimumSize: const Size(48, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(Ez.rControl),
              ),
            ),
      icon: Icon(
        Icons.chat_bubble_outline_rounded,
        size: 17,
        color: widget.onGradient ? Colors.white : Ez.primaryDeep,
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
            duration: ezMotion(context, 200),
            child: action == null
                ? const SizedBox.shrink(key: ValueKey('no-primary'))
                : FilledButton(
                    key: ValueKey('${action.type}-${action.enabled}'),
                    onPressed:
                        canTapPrimary ? () => _handlePrimaryTap(action) : null,
                    style: widget.onGradient
                        ? FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Ez.primaryDeep,
                            disabledBackgroundColor:
                                Colors.white.withValues(alpha: 0.30),
                            disabledForegroundColor:
                                Colors.white.withValues(alpha: 0.80),
                            minimumSize: const Size(double.infinity, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(Ez.rControl),
                            ),
                          )
                        : FilledButton.styleFrom(
                            backgroundColor:
                                action.type == ShiftPrimaryActionType.confirmPayment
                                    ? Ez.money
                                    : Ez.primary,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(double.infinity, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(Ez.rControl),
                            ),
                          ),
                    child: widget.busy
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: widget.onGradient
                                  ? Ez.primaryDeep
                                  : Colors.white,
                            ),
                          )
                        : Text(
                            action.label,
                            maxLines: 2,
                            textAlign: TextAlign.center,
                          ),
                  ),
          ),
        ),
      ],
    );
  }
}
