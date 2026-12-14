import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_motion.dart';

/// The same completion mark is used on board cards and inside task forms.
class TaskCompletionMark extends StatelessWidget {
  const TaskCompletionMark({
    super.key,
    required this.completed,
    this.size = 24,
  });

  final bool completed;
  final double size;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: AppMotion.duration(context, AppMotion.fast),
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: completed ? AppColors.success : Colors.transparent,
      borderRadius: BorderRadius.circular(size / 4),
      border: Border.all(
        width: 2,
        color: completed ? AppColors.success : AppColors.textTertiary,
      ),
    ),
    child: MotionSwap(
      child: completed
          ? Icon(
              Icons.check_rounded,
              key: const ValueKey('checked'),
              size: size * 2 / 3,
              color: Colors.white,
            )
          : const SizedBox.shrink(key: ValueKey('unchecked')),
    ),
  );
}

class TaskFormCompletion extends StatelessWidget {
  const TaskFormCompletion({
    super.key,
    required this.completed,
    required this.onChanged,
    this.onPlanTask,
    this.enabled = true,
  });

  final bool completed;
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onPlanTask;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Semantics(
          label: 'Completed',
          checked: completed,
          enabled: enabled && onChanged != null,
          child: InkWell(
            onTap: !enabled || onChanged == null
                ? null
                : () => onChanged!(!completed),
            borderRadius: BorderRadius.circular(6),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: ExcludeSemantics(
                  child: Row(
                    children: [
                      TaskCompletionMark(completed: completed, size: 28),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Completed',
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      if (onPlanTask != null) ...[
        const SizedBox(width: 8),
        Expanded(
          child: TextButton.icon(
            onPressed: enabled ? onPlanTask : null,
            style:
                TextButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  backgroundColor: AppColors.primaryLight,
                  minimumSize: const Size(0, 48),
                ).copyWith(
                  backgroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.pressed)) {
                      return Color.alphaBlend(
                        AppColors.primary.withValues(alpha: 0.24),
                        AppColors.primaryLight,
                      );
                    }
                    return AppColors.primaryLight;
                  }),
                ),
            icon: const Icon(Icons.event_available_outlined),
            label: const Text('Plan task'),
          ),
        ),
      ],
    ],
  );
}
