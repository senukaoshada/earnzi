import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Matches the EarnZI emerald rounded-square badge + "EarnZI" wordmark from mockups.
class EarnziLogo extends StatelessWidget {
  final double iconSize;
  final double fontSize;
  final String? subtitle;

  const EarnziLogo({
    super.key,
    this.iconSize = 34,
    this.fontSize = 20,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: iconSize,
          height: iconSize,
          decoration: BoxDecoration(
            color: AppColors.primary,
            borderRadius: BorderRadius.circular(iconSize * 0.28),
          ),
          child: Center(
            child: Icon(
              Icons.bolt_rounded,
              color: Colors.white,
              size: iconSize * 0.65,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            RichText(
              text: TextSpan(
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
                children: const [
                  TextSpan(
                    text: 'Earn',
                    style: TextStyle(color: AppColors.textPrimary),
                  ),
                  TextSpan(
                    text: 'ZI',
                    style: TextStyle(color: AppColors.primary),
                  ),
                ],
              ),
            ),
            if (subtitle != null)
              Text(
                subtitle!,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
          ],
        ),
      ],
    );
  }
}
