import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_drop_cue.dart';

/// Settle weekly transitions while allowing intentional, persistent drag cues.
/// Idle screens still use pumpAndSettle so unexpected idle animation is caught.
Future<void> settleWeeklyUI(WidgetTester tester) async {
  // Apply a just-started/ended drag before deciding whether motion is infinite.
  await tester.pump();
  final pulsing = find
      .byType(WeeklyDropCue)
      .evaluate()
      .any(
        (element) =>
            (element.widget as WeeklyDropCue).enabled &&
            !MediaQuery.disableAnimationsOf(element),
      );
  if (pulsing) {
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  } else {
    await tester.pumpAndSettle();
  }
}
