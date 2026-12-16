import 'package:flutter/material.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_motion.dart';
import '../../../../core/theme/app_theme.dart';

/// Shared task-form geometry, including the inherited, informational variant.
class TaskPrioritySelector extends StatelessWidget {
  const TaskPrioritySelector({
    super.key,
    required this.value,
    this.onChanged,
    this.label = 'Priority',
    this.readOnly = false,
  });
  final TaskPriority value;
  final ValueChanged<TaskPriority>? onChanged;
  final String label;
  final bool readOnly;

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
    if (readOnly) {
      return Semantics(label: '$label: ${priority.label}', child: surface);
    }
    return Semantics(
      selected: selected,
      child: InkWell(
        onTap: onChanged == null
            ? null
            : () {
                FocusManager.instance.primaryFocus?.unfocus();
                onChanged!(priority);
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
      Text(label, style: Theme.of(context).textTheme.labelMedium),
      const SizedBox(height: 8),
      if (readOnly)
        LayoutBuilder(
          builder: (context, constraints) => SizedBox(
            width: (constraints.maxWidth - 16) / 3,
            child: _card(context, value),
          ),
        )
      else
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
