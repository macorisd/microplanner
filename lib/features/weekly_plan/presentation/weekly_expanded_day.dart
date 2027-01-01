import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../data/weekly_plan.dart';
import 'weekly_day_header.dart';

/// One date, two equally sized and independently scrollable sections.
class WeeklyExpandedDay extends StatelessWidget {
  const WeeklyExpandedDay({
    super.key,
    required this.date,
    required this.plan,
    required this.deadlines,
  });
  final String date;
  final Widget plan, deadlines;

  @override
  Widget build(BuildContext context) {
    final today = date == PlanDate.key(DateTime.now());
    return Container(
      key: ValueKey('weekly-expanded-day:$date'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.divider),
      ),
      foregroundDecoration: today
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: AppColors.primary.withValues(alpha: .55),
              ),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: WeeklyDateHeading(
              key: ValueKey('weekly-expanded-date:$date'),
              date: PlanDate.parse(date, checkBounds: false),
              expanded: true,
            ),
          ),
          Expanded(child: plan),
          const Divider(height: 1, thickness: 1, color: AppColors.divider),
          Expanded(child: deadlines),
        ],
      ),
    );
  }
}
