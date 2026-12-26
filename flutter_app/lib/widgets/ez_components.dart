import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Official 4-color Google "G" mark painted cleanly in Flutter (no asset needed,
/// zero Shorebird asset diff).
class OfficialGoogleGLogo extends StatelessWidget {
  final double size;

  const OfficialGoogleGLogo({super.key, this.size = 20});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _GoogleGPainter()),
    );
  }
}

class _GoogleGPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w / 2, h / 2);
    final stroke = w * 0.20;
    final radius = (w - stroke) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.butt
      ..isAntiAlias = true;

    paint.color = const Color(0xFFEA4335);
    canvas.drawArc(rect, -math.pi * 0.80, math.pi * 0.56, false, paint);

    paint.color = const Color(0xFFFBBC05);
    canvas.drawArc(rect, math.pi * 0.78, math.pi * 0.42, false, paint);

    paint.color = const Color(0xFF34A853);
    canvas.drawArc(rect, math.pi * 0.16, math.pi * 0.62, false, paint);

    paint.color = const Color(0xFF4285F4);
    canvas.drawArc(rect, -math.pi * 0.02, math.pi * 0.24, false, paint);

    final barPaint = Paint()
      ..color = const Color(0xFF4285F4)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawRect(
      Rect.fromLTWH(w * 0.50, h * 0.41, w * 0.46, stroke),
      barPaint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 44 dp Category Icon Tile using exact category tint & rounded Material icon.
class EzCategoryTile extends StatelessWidget {
  final String? category;
  final String? workMode;
  final bool isUrgent;
  final double size;

  const EzCategoryTile({
    super.key,
    required this.category,
    this.workMode,
    this.isUrgent = false,
    this.size = 44,
  });

  @override
  Widget build(BuildContext context) {
    final style = EzCategoryStyle.of(
      category,
      workMode: workMode,
      isUrgent: isUrgent,
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(Ez.rTile),
      ),
      alignment: Alignment.center,
      child: Icon(style.icon, color: style.fg, size: size * 0.50),
    );
  }
}

/// Two gentle pulses when a surge card appears, then completely still.
/// Respects reduced motion (`MediaQuery.disableAnimationsOf`).
class EzSurgePulse extends StatefulWidget {
  final Widget child;

  const EzSurgePulse({super.key, required this.child});

  @override
  State<EzSurgePulse> createState() => _EzSurgePulseState();
}

class _EzSurgePulseState extends State<EzSurgePulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;
  int _completedPulses = 0;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _scale = Tween<double>(begin: 1.0, end: 1.018).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
    _ctrl.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _ctrl.reverse();
      } else if (status == AnimationStatus.dismissed) {
        _completedPulses++;
        if (_completedPulses < 2 && mounted) {
          _ctrl.forward();
        }
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !MediaQuery.disableAnimationsOf(context)) {
        _ctrl.forward();
      }
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    return ScaleTransition(scale: _scale, child: widget.child);
  }
}

/// Small "© OpenStreetMap contributors" credit (required by OSM tile usage policy).
class OsmAttributionBadge extends StatelessWidget {
  const OsmAttributionBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.white.withAlpha(225),
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Text(
          '© OpenStreetMap',
          style: TextStyle(fontSize: 10.5, color: Ez.ink2, fontWeight: FontWeight.w500),
        ),
      ),
    );
  }
}

/// Single consistent status chip used across all EarnZI screens.
class EzStatusChip extends StatelessWidget {
  final String status;
  final bool hasEnded;

  const EzStatusChip({
    super.key,
    required this.status,
    this.hasEnded = false,
  });

  @override
  Widget build(BuildContext context) {
    final String label;
    final Color bg;
    final Color fg;
    final IconData icon;

    switch (status.toLowerCase()) {
      case 'pending_approval':
        label = 'Pending Admin';
        bg = Ez.warnTint;
        fg = Ez.warn;
        icon = Icons.hourglass_top_rounded;
        break;
      case 'cancelled':
        label = 'Cancelled';
        bg = Ez.dangerTint;
        fg = Ez.danger;
        icon = Icons.cancel_outlined;
        break;
      case 'hidden':
        label = 'Hidden';
        bg = Ez.border;
        fg = Ez.ink2;
        icon = Icons.visibility_off_outlined;
        break;
      case 'completed':
        label = 'Completed';
        bg = Ez.moneyTint;
        fg = Ez.money;
        icon = Icons.check_circle_outline_rounded;
        break;
      case 'filled':
        if (hasEnded) {
          label = 'Ended';
          bg = Ez.border;
          fg = Ez.ink2;
          icon = Icons.event_busy_rounded;
        } else {
          label = 'Filled';
          bg = Ez.moneyTint;
          fg = Ez.money;
          icon = Icons.groups_rounded;
        }
        break;
      case 'open':
      default:
        if (hasEnded) {
          label = 'Ended';
          bg = Ez.border;
          fg = Ez.ink2;
          icon = Icons.event_busy_rounded;
        } else {
          label = 'Open';
          bg = Ez.blueTint;
          fg = Ez.blue;
          icon = Icons.radio_button_checked_rounded;
        }
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Ez.rPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: EzText.chip.copyWith(color: fg, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

/// Segmented slot fill indicator: one segment per slot.
class EzSegmentedSlotBar extends StatelessWidget {
  final int totalSlots;
  final int confirmedSlots;
  final int unconfirmedSlots;

  const EzSegmentedSlotBar({
    super.key,
    required this.totalSlots,
    required this.confirmedSlots,
    this.unconfirmedSlots = 0,
  });

  @override
  Widget build(BuildContext context) {
    final count = totalSlots.clamp(1, 20);
    final confirmed = confirmedSlots.clamp(0, count);
    final unconfirmed = unconfirmedSlots.clamp(0, count - confirmed);
    return Semantics(
      label:
          '$confirmed of $totalSlots slots filled${unconfirmed > 0 ? ', $unconfirmed pending' : ''}',
      child: Row(
        children: List.generate(count, (i) {
          final Color color;
          if (i < confirmed) {
            color = Ez.money;
          } else if (i < confirmed + unconfirmed) {
            color = Ez.warning;
          } else {
            color = Ez.border;
          }
          return Expanded(
            child: Container(
              height: 7,
              margin: EdgeInsets.only(right: i < count - 1 ? 4 : 0),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          );
        }),
      ),
    );
  }
}

/// Compact "Live" dot badge (no looping pulse animation).
class EzLiveDot extends StatelessWidget {
  final String label;
  final bool onDark;

  const EzLiveDot({super.key, this.label = 'Live', this.onDark = false});

  @override
  Widget build(BuildContext context) {
    final fg = onDark ? Ez.mintOnBlue : Ez.money;
    final bg = onDark ? Ez.glass : Ez.moneyTint;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Ez.rPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: EzText.chip.copyWith(
              color: onDark ? Colors.white : Ez.money,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class EzUrgentChip extends StatelessWidget {
  final String label;

  const EzUrgentChip({super.key, this.label = 'Urgent Surge'});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F2),
        borderRadius: BorderRadius.circular(Ez.rPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.bolt_rounded, size: 13.5, color: Ez.rose),
          const SizedBox(width: 3),
          Text(
            label,
            style: EzText.chip.copyWith(
              fontWeight: FontWeight.w700,
              color: Ez.rose,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared 1,200 ms Shimmer Skeleton Loader matching each card layout
/// (base #E8EDFB, highlight #F8FAFF, shown after 200 ms delay).
/// Automatically falls back to static blocks when reduced motion is enabled.
class EzShiftSkeletonList extends StatefulWidget {
  final int count;
  final bool showStepperDots;

  const EzShiftSkeletonList({
    super.key,
    this.count = 3,
    this.showStepperDots = true,
  });

  @override
  State<EzShiftSkeletonList> createState() => _EzShiftSkeletonListState();
}

class _EzShiftSkeletonListState extends State<EzShiftSkeletonList>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  Timer? _delayTimer;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _delayTimer = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      setState(() => _visible = true);
      if (!MediaQuery.disableAnimationsOf(context)) {
        _ctrl.repeat();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_visible) return;
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced && _ctrl.isAnimating) {
      _ctrl.stop();
    } else if (!reduced && !_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();

    final reduced = MediaQuery.disableAnimationsOf(context);

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = reduced ? 0.0 : _ctrl.value;
        final color = Color.lerp(
          Ez.shimmerBase,
          Ez.shimmerHighlight,
          (math.sin(t * math.pi * 2) + 1) / 2,
        )!;
        return ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(Ez.s16),
          itemCount: widget.count,
          separatorBuilder: (_, __) => const SizedBox(height: Ez.s12),
          itemBuilder: (_, __) => _SkeletonShiftCard(
            fill: color,
            showStepperDots: widget.showStepperDots,
          ),
        );
      },
    );
  }
}

class _SkeletonShiftCard extends StatelessWidget {
  final Color fill;
  final bool showStepperDots;

  const _SkeletonShiftCard({
    required this.fill,
    required this.showStepperDots,
  });

  Widget _block(double width, double height, {double radius = 8}) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(Ez.s16),
      decoration: BoxDecoration(
        color: Ez.surface,
        borderRadius: BorderRadius.circular(Ez.rCard),
        border: Border.all(color: Ez.border),
        boxShadow: Ez.e1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _block(44, 44, radius: Ez.rTile),
              const SizedBox(width: Ez.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _block(160, 16),
                    const SizedBox(height: Ez.s8),
                    _block(120, 12),
                  ],
                ),
              ),
              const SizedBox(width: Ez.s12),
              _block(78, 22, radius: Ez.rPill),
            ],
          ),
          if (showStepperDots) ...[
            const SizedBox(height: Ez.s16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: List.generate(5, (i) => _block(20, 20, radius: 999)),
            ),
          ],
          const SizedBox(height: Ez.s16),
          Row(
            children: [
              Expanded(flex: 2, child: _block(double.infinity, 44, radius: Ez.rButton)),
              const SizedBox(width: 10),
              Expanded(flex: 3, child: _block(double.infinity, 44, radius: Ez.rButton)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Replaces skeletons when loading fails, with clear error message & Retry button.
class EzErrorRetry extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const EzErrorRetry({
    super.key,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Ez.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: const BoxDecoration(
                color: Ez.dangerTint,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.cloud_off_rounded,
                size: 32,
                color: Ez.danger,
              ),
            ),
            const SizedBox(height: Ez.s16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: EzText.cardTitle,
            ),
            const SizedBox(height: Ez.s16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Unified Empty State: 96 dp tinted circle with icon,
/// one headline, one supporting line, one primary button, and optional secondary link/tiles.
class EzEmptyState extends StatelessWidget {
  final IconData icon;
  final String headline;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final Widget? fallback;

  const EzEmptyState({
    super.key,
    required this.icon,
    required this.headline,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.fallback,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Ez.s24, vertical: Ez.s32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 96,
            height: 96,
            decoration: const BoxDecoration(
              color: Ez.blueTint,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 42, color: Ez.blue),
          ),
          const SizedBox(height: Ez.s24),
          Text(
            headline,
            textAlign: TextAlign.center,
            style: EzText.title,
          ),
          const SizedBox(height: Ez.s8),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: EzText.body.copyWith(color: Ez.ink2),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: Ez.s24),
            FilledButton(
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
          ],
          if (secondaryLabel != null && onSecondary != null) ...[
            const SizedBox(height: Ez.s8),
            TextButton(
              onPressed: onSecondary,
              child: Text(secondaryLabel!),
            ),
          ],
          if (fallback != null) ...[
            const SizedBox(height: Ez.s24),
            fallback!,
          ],
        ],
      ),
    );
  }
}
