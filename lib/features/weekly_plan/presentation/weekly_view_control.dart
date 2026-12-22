import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/disclosure_icon.dart';
import '../data/weekly_display.dart';
import '../data/weekly_drag.dart';
import 'weekly_drop_cue.dart';

class WeeklyViewControl extends StatelessWidget {
  const WeeklyViewControl({super.key, required this.controller});
  final WeeklyDisplayController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      if (controller.focused != null) return const SizedBox.shrink();
      final held = controller.drag;
      final day = held is DayDrag ? held : null;
      final destination = day?.face == WeeklyDisplay.plan
          ? WeeklyDisplay.deadlines
          : WeeklyDisplay.plan;
      final purple = day != null
          ? destination == WeeklyDisplay.deadlines
          : controller.display == WeeklyDisplay.deadlines;
      final base = purple ? AppColors.deadline : AppColors.primary;
      final pale = purple ? AppColors.deadlineLight : AppColors.primaryLight;
      final label = day == null
          ? controller.display.label
          : destination == WeeklyDisplay.deadlines
          ? "Day's Deadlines"
          : "Day's Plan";
      final textStyle = Theme.of(
        context,
      ).textTheme.labelLarge!.copyWith(fontWeight: FontWeight.w600);
      double labelWidth(String text) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: textStyle),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final width = painter.width;
        painter.dispose();
        return width;
      }

      final labels = [
        'Plan View',
        'Deadline View',
        "Day's Deadlines",
        "Day's Plan",
      ];
      final width = labels.map(labelWidth).reduce((a, b) => a > b ? a : b) + 26;
      ButtonStyle style({bool hovered = false}) =>
          TextButton.styleFrom(
            backgroundColor: day == null
                ? pale
                : hovered
                ? base
                : purple
                ? AppColors.deadlineNavigable
                : base.withValues(alpha: .6),
            foregroundColor: day == null
                ? purple
                      ? base
                      : AppColors.primaryDark
                : hovered || !purple
                ? Colors.white
                : AppColors.deadlineOnNavigable,
            overlayColor: day == null ? base : Colors.transparent,
            animationDuration: day == null ? null : Duration.zero,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            textStyle: textStyle,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ).copyWith(
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              if (day == null &&
                  states.contains(WidgetState.pressed) &&
                  purple) {
                return AppColors.deadlinePressed;
              }
              return day == null
                  ? pale
                  : hovered
                  ? base
                  : purple
                  ? AppColors.deadlineNavigable
                  : base.withValues(alpha: .6);
            }),
            foregroundColor: WidgetStateProperty.resolveWith((states) {
              if (day == null &&
                  states.contains(WidgetState.pressed) &&
                  purple) {
                return Colors.white;
              }
              return day == null
                  ? purple
                        ? base
                        : AppColors.primaryDark
                  : hovered || !purple
                  ? Colors.white
                  : AppColors.deadlineOnNavigable;
            }),
          );
      if (!controller.android) {
        return PopupMenuButton<WeeklyDisplay>(
          tooltip: 'Select weekly view',
          enabled: held == null,
          onSelected: controller.select,
          itemBuilder: (_) => [
            for (final mode in const [
              WeeklyDisplay.both,
              WeeklyDisplay.plan,
              WeeklyDisplay.deadlines,
            ])
              CheckedPopupMenuItem(
                value: mode,
                checked: mode == controller.display,
                child: Text(mode.label),
              ),
          ],
          child: Container(
            key: const ValueKey('weekly-view-control'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: pale,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: purple ? base : AppColors.primaryDark,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                DisclosureIcon(color: purple ? base : AppColors.primaryDark),
              ],
            ),
          ),
        );
      }
      return SizedBox(
        width: width,
        child: DragTarget<WeeklyDrag>(
          onWillAcceptWithDetails: (details) =>
              day != null && identical(held, details.data),
          onAcceptWithDetails: (_) {
            controller.showDate(day!.date, destination);
            controller.endDrag();
          },
          builder: (_, candidates, _) => WeeklyDropCue(
            enabled: day != null,
            color: purple ? AppColors.deadline : AppColors.primaryDark,
            peakColor: day != null ? Colors.white : null,
            builder: (context, border) => TextButton(
              key: const ValueKey('weekly-view-control'),
              onPressed: held != null
                  ? null
                  : () => controller.select(
                      controller.display == WeeklyDisplay.plan
                          ? WeeklyDisplay.deadlines
                          : WeeklyDisplay.plan,
                    ),
              style: style(
                hovered: candidates.isNotEmpty,
              ).copyWith(side: WidgetStatePropertyAll(border)),
              child: Text(label, maxLines: 2, textAlign: TextAlign.center),
            ),
          ),
        ),
      );
    },
  );
}
