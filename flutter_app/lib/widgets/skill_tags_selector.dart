import 'package:flutter/material.dart';
import '../config/worker_skills.dart';
import '../theme/app_theme.dart';

/// Reusable tap-to-select Skill Tags (1-8) and 1-tap Quick Badges selector.
/// Used in Step 3 of Worker Onboarding and in the Profile "Edit Skills" sheet.
class SkillTagsSelector extends StatelessWidget {
  final Set<String> selectedSkills;
  final Set<String> selectedLanguages;
  final bool hasBike;
  final bool hasLicense;
  final Set<String> selectedAvailability;
  final ValueChanged<String> onToggleSkill;
  final ValueChanged<String> onToggleLanguage;
  final ValueChanged<bool> onChangedBike;
  final ValueChanged<bool> onChangedLicense;
  final ValueChanged<String> onToggleAvailability;

  const SkillTagsSelector({
    super.key,
    required this.selectedSkills,
    required this.selectedLanguages,
    required this.hasBike,
    required this.hasLicense,
    required this.selectedAvailability,
    required this.onToggleSkill,
    required this.onToggleLanguage,
    required this.onChangedBike,
    required this.onChangedLicense,
    required this.onToggleAvailability,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Counter header
        Row(
          children: [
            const Expanded(
              child: Text(
                'Pick 1 to 8 skills you can do',
                style: TextStyle(
                  fontSize: 13.5,
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: selectedSkills.isEmpty
                    ? AppColors.background
                    : AppColors.primarySoft,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: selectedSkills.isEmpty
                      ? AppColors.border
                      : AppColors.primaryBorder,
                ),
              ),
              child: Text(
                '${selectedSkills.length}/${WorkerSkillCatalog.maxSkills} selected',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selectedSkills.isEmpty
                      ? AppColors.textSecondary
                      : AppColors.primaryDark,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Grouped Sri Lankan part-time skill categories
        for (final entry in WorkerSkillCatalog.groupedSkills.entries) ...[
          Text(
            entry.key,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: entry.value.map((skill) {
              final selected = selectedSkills.contains(skill);
              return _TapChip(
                label: skill,
                selected: selected,
                onTap: () => onToggleSkill(skill),
              );
            }).toList(),
          ),
          const SizedBox(height: 16),
        ],

        const Divider(height: 24, color: AppColors.border),

        const Text(
          'Quick Badges (Optional — 1 Tap)',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Help employers pick you faster — tap any that apply.',
          style: TextStyle(
            fontSize: 12.5,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 12),

        // Languages
        const _SubLabel(icon: Icons.translate_rounded, text: 'Languages'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: WorkerSkillCatalog.languages.map((lang) {
            return _TapChip(
              label: lang,
              selected: selectedLanguages.contains(lang),
              accentEmerald: true,
              onTap: () => onToggleLanguage(lang),
            );
          }).toList(),
        ),
        const SizedBox(height: 14),

        // Vehicle
        const _SubLabel(icon: Icons.two_wheeler_rounded, text: 'Vehicle'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _TapChip(
              label: 'Has Bike',
              selected: hasBike,
              accentEmerald: true,
              onTap: () => onChangedBike(!hasBike),
            ),
            _TapChip(
              label: 'Has License',
              selected: hasLicense,
              accentEmerald: true,
              onTap: () => onChangedLicense(!hasLicense),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Availability
        const _SubLabel(icon: Icons.schedule_rounded, text: 'Availability'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: WorkerSkillCatalog.availabilityOptions.map((opt) {
            return _TapChip(
              label: opt,
              selected: selectedAvailability.contains(opt),
              accentEmerald: true,
              onTap: () => onToggleAvailability(opt),
            );
          }).toList(),
        ),
      ],
    );
  }
}

class _SubLabel extends StatelessWidget {
  final IconData icon;
  final String text;

  const _SubLabel({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 15, color: AppColors.textSecondary),
        const SizedBox(width: 6),
        Text(
          text,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _TapChip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool accentEmerald;
  final VoidCallback onTap;

  const _TapChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentEmerald = false,
  });

  @override
  Widget build(BuildContext context) {
    final activeBg =
        accentEmerald ? AppColors.emeraldSoft : AppColors.primarySoft;
    final activeBorder =
        accentEmerald ? AppColors.emerald : AppColors.primary;
    final activeText =
        accentEmerald ? const Color(0xFF047857) : AppColors.primaryDark;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(22),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? activeBg : AppColors.surface,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(
            color: selected ? activeBorder : AppColors.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) ...[
              Icon(Icons.check_rounded, size: 15, color: activeText),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: selected ? activeText : AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
