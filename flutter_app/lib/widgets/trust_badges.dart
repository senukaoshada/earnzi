import 'package:flutter/material.dart';
import '../models/user_profile.dart';
import '../theme/app_theme.dart';
import 'shift_card.dart';

/// Visual styling tokens & next-tier progress helpers for EarnZI's Tier System
/// (Bronze/New -> Silver "Reliable" -> Gold [Instant Book + Priority] -> Pro [Top Priority + Instant Book]).
class TierStyle {
  final String label;
  final String subtitle;
  final Color bg;
  final Color fg;
  final Color border;
  final IconData icon;

  const TierStyle({
    required this.label,
    required this.subtitle,
    required this.bg,
    required this.fg,
    required this.border,
    required this.icon,
  });

  static TierStyle forProfile(UserProfile p) {
    return forTier(p.normalizedTier, isNew: p.isNewWorker);
  }

  static TierStyle forTier(String tier, {bool isNew = false}) {
    switch (tier.toLowerCase()) {
      case 'pro':
        return const TierStyle(
          label: 'Pro',
          subtitle: '1st Priority • Instant Book',
          bg: Color(0xFFEEF2FF),
          fg: Color(0xFF4338CA),
          border: Color(0xFFC7D2FE),
          icon: Icons.workspace_premium_rounded,
        );
      case 'gold':
        return const TierStyle(
          label: 'Gold',
          subtitle: 'Priority List • Instant Book',
          bg: Color(0xFFFEF3C7),
          fg: Color(0xFFB45309),
          border: Color(0xFFFCD34D),
          icon: Icons.military_tech_rounded,
        );
      case 'silver':
        return const TierStyle(
          label: 'Silver • Reliable',
          subtitle: 'Reliable Worker Badge',
          bg: Color(0xFFF1F5F9),
          fg: Color(0xFF334155),
          border: Color(0xFFCBD5E1),
          icon: Icons.verified_rounded,
        );
      default:
        if (isNew) {
          return const TierStyle(
            label: 'New',
            subtitle: 'Complete 3 shifts to unlock Silver',
            bg: AppColors.primarySoft,
            fg: AppColors.primaryDark,
            border: AppColors.primaryBorder,
            icon: Icons.auto_awesome_rounded,
          );
        }
        return const TierStyle(
          label: 'Bronze',
          subtitle: 'Building Reliability',
          bg: Color(0xFFFFF7ED),
          fg: Color(0xFF9A3412),
          border: Color(0xFFFED7AA),
          icon: Icons.shield_outlined,
        );
    }
  }
}

class NextTierProgress {
  final String? nextTierName;
  final double progress; // 0.0..1.0
  final List<String> remainingChecklist;
  final String headline;

  const NextTierProgress({
    required this.nextTierName,
    required this.progress,
    required this.remainingChecklist,
    required this.headline,
  });

  static NextTierProgress compute(UserProfile p) {
    final tier = p.normalizedTier;
    final shifts = p.effectiveTierShifts;
    final score = p.reliabilityScore;
    final hasRating = p.reviewCount > 0;
    final rating = p.ratingAvg;
    final uniqueEmp = p.uniqueEmployersCompleted;

    if (tier == 'pro') {
      return const NextTierProgress(
        nextTierName: null,
        progress: 1.0,
        remainingChecklist: [],
        headline: 'Top Tier Unlocked! You get 1st-priority sorting & Instant Book.',
      );
    }

    if (tier == 'gold') {
      final shiftsLeft = (25 - shifts).clamp(0, 25);
      final empLeft = (2 - uniqueEmp).clamp(0, 2);
      final reqs = <String>[];
      if (shiftsLeft > 0) {
        reqs.add('$shiftsLeft more qualifying shift${shiftsLeft == 1 ? '' : 's'} (max 1/day/employer)');
      }
      if (score < 95) {
        reqs.add('95%+ Reliability (currently $score%)');
      }
      if (hasRating && rating < 4.7) {
        reqs.add('4.7+ Avg Rating (currently ${rating.toStringAsFixed(1)}★)');
      }
      if (empLeft > 0) {
        reqs.add('$empLeft more distinct employer${empLeft == 1 ? '' : 's'} (need 2+)');
      }
      final ratio = ((shifts / 25.0).clamp(0.0, 1.0) * 0.65) +
          ((score / 95.0).clamp(0.0, 1.0) * 0.2) +
          ((uniqueEmp / 2.0).clamp(0.0, 1.0) * 0.15);
      return NextTierProgress(
        nextTierName: 'Pro',
        progress: reqs.isEmpty ? 1.0 : ratio.clamp(0.05, 0.96),
        remainingChecklist: reqs,
        headline: reqs.isEmpty
            ? 'Pro Tier ready on your next shift update!'
            : 'Next Tier: Pro (1st-Priority Sorting & Instant Book)',
      );
    }

    if (tier == 'silver') {
      final shiftsLeft = (10 - shifts).clamp(0, 10);
      final reqs = <String>[];
      if (shiftsLeft > 0) {
        reqs.add('$shiftsLeft more qualifying shift${shiftsLeft == 1 ? '' : 's'}');
      }
      if (score < 90) {
        reqs.add('90%+ Reliability (currently $score%)');
      }
      if (hasRating && rating < 4.4) {
        reqs.add('4.4+ Avg Rating (currently ${rating.toStringAsFixed(1)}★)');
      }
      final ratio = ((shifts / 10.0).clamp(0.0, 1.0) * 0.7) +
          ((score / 90.0).clamp(0.0, 1.0) * 0.3);
      return NextTierProgress(
        nextTierName: 'Gold',
        progress: reqs.isEmpty ? 1.0 : ratio.clamp(0.08, 0.96),
        remainingChecklist: reqs,
        headline: 'Next Tier: Gold (Unlocks Instant Book & Priority Sorting)',
      );
    }

    // Bronze / New -> Silver
    final shiftsLeft = (3 - shifts).clamp(0, 3);
    final reqs = <String>[];
    if (shiftsLeft > 0) {
      reqs.add('$shiftsLeft more completed shift${shiftsLeft == 1 ? '' : 's'}');
    }
    if (score < 85) {
      reqs.add('85%+ Reliability (currently $score%)');
    }
    if (hasRating && rating < 4.0) {
      reqs.add('4.0+ Avg Rating (currently ${rating.toStringAsFixed(1)}★)');
    }
    final ratio = ((shifts / 3.0).clamp(0.0, 1.0) * 0.75) +
        ((score / 85.0).clamp(0.0, 1.0) * 0.25);
    return NextTierProgress(
      nextTierName: 'Silver',
      progress: reqs.isEmpty ? 1.0 : ratio.clamp(0.05, 0.96),
      remainingChecklist: reqs,
      headline: 'Next Tier: Silver ("Reliable" Badge)',
    );
  }
}

/// Compact pill displaying Worker Tier (Pro, Gold, Silver, Bronze, or New).
class WorkerTierBadge extends StatelessWidget {
  final String tier;
  final bool isNew;
  final bool compact;

  const WorkerTierBadge({
    super.key,
    required this.tier,
    this.isNew = false,
    this.compact = true,
  });

  factory WorkerTierBadge.fromProfile(UserProfile p, {bool compact = true}) {
    return WorkerTierBadge(
      tier: p.normalizedTier,
      isNew: p.isNewWorker,
      compact: compact,
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = TierStyle.forTier(tier, isNew: isNew);
    final label = (compact && tier.toLowerCase() == 'silver')
        ? 'Silver'
        : style.label;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 3 : 5,
      ),
      decoration: BoxDecoration(
        color: style.bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: style.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(style.icon, size: compact ? 12.5 : 14.5, color: style.fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: compact ? 11 : 12.5,
              fontWeight: FontWeight.w800,
              color: style.fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// Clean "Instant Book" badge shown on qualifying shifts in Discovery & Shift Details.
class InstantBookBadge extends StatelessWidget {
  final bool compact;

  const InstantBookBadge({super.key, this.compact = true});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 4 : 5,
      ),
      decoration: BoxDecoration(
        color: AppColors.emeraldSoft,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF6EE7B7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.bolt_rounded,
            size: compact ? 13 : 15,
            color: const Color(0xFF047857),
          ),
          const SizedBox(width: 3),
          Text(
            compact ? 'Instant Book' : 'Instant Book · Gold/Pro',
            style: TextStyle(
              fontSize: compact ? 11.5 : 12.5,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF047857),
            ),
          ),
        ],
      ),
    );
  }
}

/// Active On-Time Streak flame pill.
class StreakBadge extends StatelessWidget {
  final int streak;
  final bool compact;

  const StreakBadge({super.key, required this.streak, this.compact = true});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 3 : 5,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFFDBA74)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.local_fire_department_rounded,
            size: compact ? 13 : 15,
            color: const Color(0xFFEA580C),
          ),
          const SizedBox(width: 3),
          Text(
            '$streak Streak',
            style: TextStyle(
              fontSize: compact ? 11 : 12.5,
              fontWeight: FontWeight.w800,
              color: const Color(0xFFC2410C),
            ),
          ),
        ],
      ),
    );
  }
}

/// Scannable Employer Applicant Trust Strip:
/// Tier badge (or New) • Reliability % • Completed Shifts • Distance from workplace
/// + clean future KYC Verified badge hook (displayed when worker.kycVerified is true).
class ApplicantTrustStrip extends StatelessWidget {
  final UserProfile worker;
  final double? distanceKm;

  const ApplicantTrustStrip({
    super.key,
    required this.worker,
    this.distanceKm,
  });

  @override
  Widget build(BuildContext context) {
    final dist = distanceKm ?? worker.workerDistanceKm;
    return Wrap(
      spacing: 6,
      runSpacing: 5,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        WorkerTierBadge.fromProfile(worker, compact: true),
        if (worker.kycVerified)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: AppColors.primarySoft,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppColors.primaryBorder),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.verified_user_rounded,
                    size: 11.5, color: AppColors.primaryDark),
                SizedBox(width: 3),
                Text(
                  'KYC Verified',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryDark,
                  ),
                ),
              ],
            ),
          ),
        if (!worker.isNewWorker)
          _MiniStatChip(
            icon: Icons.verified_outlined,
            label: '${worker.reliabilityScore}%',
            bg: AppColors.primarySoft,
            fg: AppColors.primaryDark,
          ),
        _MiniStatChip(
          icon: Icons.work_history_outlined,
          label:
              '${worker.shiftsCompleted} shift${worker.shiftsCompleted == 1 ? '' : 's'}',
          bg: AppColors.background,
          fg: AppColors.textPrimary,
        ),
        if (dist != null)
          _MiniStatChip(
            icon: Icons.near_me_rounded,
            label: ShiftCard.formatDistance(dist),
            bg: ShiftCard.distanceStyle(dist).bg,
            fg: ShiftCard.distanceStyle(dist).fg,
          ),
      ],
    );
  }
}

class _MiniStatChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color bg;
  final Color fg;

  const _MiniStatChip({
    required this.icon,
    required this.label,
    required this.bg,
    required this.fg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11.5, color: fg),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
