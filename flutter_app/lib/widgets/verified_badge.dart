import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class VerifiedPartnerLabel extends StatelessWidget {
  final String label;
  const VerifiedPartnerLabel({super.key, this.label = 'Verified Partner'});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.verified_rounded, color: AppColors.primary, size: 16),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(
            color: AppColors.primaryDark,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class SoftPill extends StatelessWidget {
  final String text;
  final Color bgColor;
  final Color textColor;
  final IconData? icon;

  const SoftPill({
    super.key,
    required this.text,
    this.bgColor = AppColors.primarySoft,
    this.textColor = AppColors.primaryDark,
    this.icon,
  });

  factory SoftPill.urgent([String text = 'Urgent']) {
    return SoftPill(
      text: text,
      bgColor: Ez.warningSoft,
      textColor: Ez.warningFg,
      icon: Icons.bolt_rounded,
    );
  }

  factory SoftPill.uniStudent([String text = 'Uni Student']) {
    return SoftPill(
      text: text,
      bgColor: Ez.tint,
      textColor: Ez.indigo,
      icon: Icons.school_rounded,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(Ez.rChip),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: textColor),
            const SizedBox(width: 4),
          ],
          Text(
            text,
            style: TextStyle(
              color: textColor,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
