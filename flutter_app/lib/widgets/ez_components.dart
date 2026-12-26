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

    // Red top-left arc
    paint.color = const Color(0xFFEA4335);
    canvas.drawArc(rect, -math.pi * 0.80, math.pi * 0.56, false, paint);

    // Yellow left arc
    paint.color = const Color(0xFFFBBC05);
    canvas.drawArc(rect, math.pi * 0.78, math.pi * 0.42, false, paint);

    // Green bottom arc
    paint.color = const Color(0xFF34A853);
    canvas.drawArc(rect, math.pi * 0.16, math.pi * 0.62, false, paint);

    // Blue right arc
    paint.color = const Color(0xFF4285F4);
    canvas.drawArc(rect, -math.pi * 0.02, math.pi * 0.24, false, paint);

    // Blue horizontal bar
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

/// 48 dp Category Icon Tile using exact category tint & rounded Material icon.
class EzCategoryTile extends StatelessWidget {
  final String? category;
  final String? workMode;
  final double size;

  const EzCategoryTile({
    super.key,
    required this.category,
    this.workMode,
    this.size = 48,
  });

  @override
  Widget build(BuildContext context) {
    final style = EzCategoryStyle.of(category, workMode: workMode);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(Ez.rControl),
      ),
      alignment: Alignment.center,
      child: Icon(style.icon, color: style.fg, size: size * 0.50),
    );
  }
}

/// Urgent Surge overlay chip (amber fill with bolt icon + dark text).
class EzUrgentChip extends StatelessWidget {
  final String label;

  const EzUrgentChip({super.key, this.label = 'Urgent'});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Ez.warningSoft,
        borderRadius: BorderRadius.circular(Ez.rChip),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.bolt_rounded, size: 13.5, color: Ez.warningFg),
          const SizedBox(width: 3),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: Ez.warningFg,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared 1,200 ms Shimmer Skeleton Loader matching real ShiftCard layout
/// (48 dp tile, 2 text lines, pay block, 5 stepper dots, and button).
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

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (reduced && _ctrl.isAnimating) {
      _ctrl.stop();
    } else if (!reduced && !_ctrl.isAnimating) {
      _ctrl.repeat();
    }

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = reduced ? 0.5 : _ctrl.value;
        final color = Color.lerp(
          Ez.tint,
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
        border: Border.all(color: Ez.divider),
        boxShadow: Ez.e1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _block(48, 48, radius: Ez.rControl),
              const SizedBox(width: Ez.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _block(160, 15),
                    const SizedBox(height: Ez.s8),
                    _block(120, 12),
                  ],
                ),
              ),
              const SizedBox(width: Ez.s12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _block(74, 16),
                  const SizedBox(height: 6),
                  _block(54, 11),
                ],
              ),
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
          _block(double.infinity, 44, radius: Ez.rControl),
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
                color: Ez.dangerSoft,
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

/// Unified Empty State: 96 dp tinted circle with category icon,
/// one headline, one supporting line, and one primary button.
class EzEmptyState extends StatelessWidget {
  final IconData icon;
  final String headline;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Widget? fallback;

  const EzEmptyState({
    super.key,
    required this.icon,
    required this.headline,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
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
              color: Ez.tint,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 42, color: Ez.primaryDeep),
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
            style: EzText.body.copyWith(color: Ez.inkSecondary),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: Ez.s24),
            FilledButton(
              onPressed: onAction,
              child: Text(actionLabel!),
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
