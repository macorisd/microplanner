import 'package:flutter/material.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_motion.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/form_section_title.dart';

/// Shared task-form priority choices and geometry.
class TaskPrioritySelector extends StatelessWidget {
  const TaskPrioritySelector({
    super.key,
    required this.value,
    this.onChanged,
    this.onClear,
    this.label = 'Priority',
  });
  final TaskPriority? value;
  final ValueChanged<TaskPriority>? onChanged;
  final VoidCallback? onClear;
  final String label;

  Widget _card(BuildContext context, TaskPriority priority) {
    final selected = value == priority;
    final surface = AnimatedContainer(
      duration: AppMotion.duration(context, AppMotion.fast),
      padding: EdgeInsets.symmetric(
        vertical: MediaQuery.sizeOf(context).width < 600 ? 8 : 16,
      ),
      decoration: BoxDecoration(
        color: selected
            ? AppColors.textSecondary.withValues(alpha: 0.1)
            : AppColors.surfaceVariant,
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        border: Border.all(
          color: selected ? AppColors.textSecondary : AppColors.divider,
          width: selected ? 2 : 1,
        ),
      ),
      child: Column(
        children: [
          Text(
            '!' * (priority.index + 1),
            style: TextStyle(
              color: selected ? AppColors.textPrimary : AppColors.textSecondary,
              fontWeight: FontWeight.w900,
              fontSize: 14,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            priority.label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: selected ? AppColors.textPrimary : AppColors.textSecondary,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
    return Semantics(
      selected: selected,
      child: InkWell(
        onTap: onChanged == null
            ? null
            : () {
                FocusManager.instance.primaryFocus?.unfocus();
                if (selected && onClear != null) {
                  onClear!();
                } else {
                  onChanged!(priority);
                }
              },
        borderRadius: BorderRadius.circular(AppTheme.radiusMedium),
        child: surface,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      FormSectionTitle(label),
      const SizedBox(height: 8),
      Row(
        children: [
          for (final priority in TaskPriority.values) ...[
            if (priority != TaskPriority.low) const SizedBox(width: 8),
            Expanded(child: _card(context, priority)),
          ],
        ],
      ),
    ],
  );
}
