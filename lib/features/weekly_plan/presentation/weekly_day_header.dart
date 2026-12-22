import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/theme/app_colors.dart';
import '../data/weekly_plan.dart';

/// Shared compact geometry for Plan and Deadline day headings.
class WeeklyDayHeader extends StatelessWidget {
  const WeeklyDayHeader({
    super.key,
    required this.date,
    required this.expanded,
    required this.deadlines,
    required this.onFocus,
    this.onAdd,
    this.headerBuilder,
  });

  final DateTime date;
  final bool expanded, deadlines;
  final VoidCallback? onFocus, onAdd;
  final Widget Function(Widget)? headerBuilder;

  @override
  Widget build(BuildContext context) {
    final accent = deadlines ? AppColors.deadline : AppColors.primaryDark;
    const textStyle = TextStyle(
      fontSize: 13,
      height: 1.4,
      fontWeight: FontWeight.w600,
    );
    Widget heading = InkWell(
      onTap: onFocus,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: expanded
            ? Text(
                deadlines ? 'Deadlines' : 'Plan',
                style: textStyle.copyWith(color: accent),
              )
            : WeeklyDateHeading(date: date, accent: accent),
      ),
    );
    heading = headerBuilder?.call(heading) ?? heading;
    return Material(
      color: deadlines ? AppColors.deadlineLight : AppColors.primaryLight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 32),
        child: Row(
          children: [
            Expanded(child: heading),
            if (!deadlines)
              IconButton(
                tooltip: 'Add to ${DateFormat.MMMEd().format(date)}',
                onPressed: onAdd,
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 32),
                  maximumSize: const Size(36, 32),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.standard,
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
              ),
          ],
        ),
      ),
    );
  }
}

/// A date is shared by the two sections in an expanded day.
class WeeklyDateHeading extends StatelessWidget {
  const WeeklyDateHeading({
    super.key,
    required this.date,
    this.expanded = false,
    this.accent = AppColors.primaryDark,
  });
  final DateTime date;
  final bool expanded;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final today = PlanDate.key(date) == PlanDate.key(DateTime.now());
    final weekday = DateFormat(expanded ? 'EEEE' : 'EEE').format(date);
    final dayMonth = DateFormat('d MMM').format(date);
    const style = TextStyle(
      fontSize: 13,
      height: 1.4,
      fontWeight: FontWeight.w600,
    );
    return Tooltip(
      message: '$weekday $dayMonth',
      triggerMode: TooltipTriggerMode.manual,
      child: Row(
        children: [
          Flexible(
            child: Text(
              weekday,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(
                color: today ? accent : AppColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              dayMonth,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(color: AppColors.textSecondary),
            ),
          ),
          if (today) ...[
            const SizedBox(width: 4),
            Icon(Icons.today_rounded, size: 15, color: accent),
          ],
        ],
      ),
    );
  }
}
