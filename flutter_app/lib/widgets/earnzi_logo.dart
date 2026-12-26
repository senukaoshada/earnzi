import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Official EarnZI Blue rounded-square icon + "EarnZI" wordmark.
/// Supports [onGradient] mode for white text on the hero gradient header.
class EarnziLogo extends StatelessWidget {
  final double iconSize;
  final double fontSize;
  final String? subtitle;
  final bool onGradient;
  final bool vertical;

  const EarnziLogo({
    super.key,
    this.iconSize = 34,
    this.fontSize = 20,
    this.subtitle,
    this.onGradient = false,
    this.vertical = false,
  });

  @override
  Widget build(BuildContext context) {
    final iconWidget = Container(
      width: iconSize,
      height: iconSize,
      decoration: BoxDecoration(
        color: onGradient ? Colors.white : Ez.primary,
        borderRadius: BorderRadius.circular(iconSize * 0.24),
        boxShadow: onGradient ? Ez.e1 : null,
      ),
      padding: onGradient ? const EdgeInsets.all(2) : EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(iconSize * 0.21),
        child: Image.asset(
          'assets/icon/earnzi_icon.png',
          width: iconSize,
          height: iconSize,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
            color: Ez.primary,
            alignment: Alignment.center,
            child: Icon(
              Icons.trending_up_rounded,
              color: Colors.white,
              size: iconSize * 0.58,
            ),
          ),
        ),
      ),
    );

    final textBlock = Column(
      crossAxisAlignment:
          vertical ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        RichText(
          text: TextSpan(
            style: TextStyle(
              fontFamily: 'PlusJakartaSans',
              fontSize: fontSize,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
            children: [
              TextSpan(
                text: 'Earn',
                style: TextStyle(
                  color: onGradient ? Colors.white : Ez.ink,
                ),
              ),
              TextSpan(
                text: 'ZI',
                style: TextStyle(
                  color: onGradient ? Colors.white : Ez.primary,
                ),
              ),
            ],
          ),
        ),
        if (subtitle != null)
          Text(
            subtitle!,
            style: TextStyle(
              fontSize: 12.5,
              color: onGradient
                  ? Colors.white.withValues(alpha: 0.90)
                  : Ez.inkSecondary,
              fontWeight: FontWeight.w500,
            ),
          ),
      ],
    );

    if (vertical) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          iconWidget,
          const SizedBox(height: 10),
          textBlock,
        ],
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        iconWidget,
        const SizedBox(width: 10),
        textBlock,
      ],
    );
  }
}
