import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:microplanner/core/constants/app_constants.dart';
import 'package:microplanner/core/theme/app_colors.dart';
import 'package:microplanner/core/theme/app_theme.dart';
import 'package:microplanner/core/widgets/form_actions.dart';
import 'package:microplanner/core/widgets/form_heading.dart';
import 'package:microplanner/core/widgets/form_section_title.dart';
import 'package:microplanner/features/tasks/data/models/task.dart';
import 'package:microplanner/features/tasks/presentation/widgets/task_date_picker.dart';
import 'package:microplanner/features/tasks/presentation/widgets/task_time_picker.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_actions.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_plan.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_action_dialogs.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_dialogs.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_plan_screen.dart';
import 'weekly_interface_test.dart' show setup;

ThemeData testTheme(TargetPlatform platform) => ThemeData(
  platform: platform,
  colorScheme: AppTheme.lightColorScheme,
  useMaterial3: true,
  textTheme: const TextTheme(
    titleMedium: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
  ),
);

void expectBalancedFooter(WidgetTester tester, TargetPlatform platform) {
  final footer = find.byType(FormFooter).last;
  final bounds = tester.getRect(footer);
  final buttons = find.descendant(
    of: footer,
    matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
  );
  final surfaces = buttons.evaluate().map((element) {
    final material = find.descendant(
      of: find.byWidget(element.widget),
      matching: find.byType(Material),
    );
    return tester.getRect(material.first);
  }).toList();
  final top = surfaces.map((r) => r.top).reduce((a, b) => a < b ? a : b);
  final bottom = surfaces.map((r) => r.bottom).reduce((a, b) => a > b ? a : b);
  final right = surfaces.map((r) => r.right).reduce((a, b) => a > b ? a : b);
  final inset = platform == TargetPlatform.android
      ? 16.0
      : (tester.view.physicalSize.width < 600 ? 8.0 : 12.0);
  expect(top - bounds.top, closeTo(inset, .01));
  expect(bounds.bottom - bottom, closeTo(inset, .01));
  expect(bounds.right - right, closeTo(inset, .01));
}

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    for (final kind in ['new', 'standalone', 'linked']) {
      testWidgets(
        '$platform $kind planned form preserves its footer and complete description frame',
        (tester) async {
          final (h, _, _) = await setup(
            tester,
            const WeeklyPlanScreen(),
            platform: platform,
            size: platform == TargetPlatform.android
                ? const Size(392, 820)
                : const Size(1000, 720),
            theme: () => testTheme(platform),
          );
          final actions = WeeklyActions(h.workspace);
          final date = PlanDate.key(PlanDate.start(DateTime.now(), 1));
          if (kind == 'linked') {
            await tester.runAsync(() async {
              await h.workspace.mutate(
                (s) => s.copyWith(
                  tasks: [
                    Task.create(
                      id: 'source',
                      name: 'Board source',
                      boardId: 'default-board',
                      deadline: DateTime(2030),
                      type: TaskType.unassigned,
                      priority: TaskPriority.high,
                    ),
                  ],
                ),
              );
              await actions.schedule('source', date);
            });
          } else if (kind == 'standalone') {
            await tester.runAsync(
              () => actions.create(
                date,
                const WeeklyItem(id: 'own', name: 'Independent'),
              ),
            );
          }
          await tester.pumpAndSettle();
          if (kind == 'new') {
            await tester.tap(find.byTooltip(RegExp('Add to ')).first);
          } else {
            await tester.tap(
              find.text(kind == 'linked' ? 'Board source' : 'Independent'),
            );
          }
          await tester.pumpAndSettle();
          expectBalancedFooter(tester, platform);
          expect(find.byType(FormIcon), findsOneWidget);
          for (final label in ['Text color', 'Priority']) {
            final title = find.descendant(
              of: find.byWidgetPredicate(
                (w) => w is FormSectionTitle && w.text == label,
              ),
              matching: find.byType(Text),
            );
            final style = tester.widget<Text>(title).style!;
            expect(style.color, AppColors.textPrimary);
            expect(style.fontWeight, FontWeight.w600);
            expect(
              style.fontSize,
              Theme.of(tester.element(title)).textTheme.titleMedium!.fontSize,
            );
          }
          // Ahem wraps the inherited-color label differently from Inter.
          // Check the no-scroll budget on the Redmi with production fonts;
          // here check exact frame equality, including after the IME closes.
          final frame = tester.getRect(
            find.byKey(const ValueKey('editor-panel-frame')).last,
          );
          await tester.tap(find.byTooltip('Expand description'));
          await tester.pumpAndSettle();
          expect(
            tester.getRect(
              find.byKey(const ValueKey('expanded-description-panel')),
            ),
            frame,
          );
          await tester.enterText(
            find.byType(TextFormField).last,
            'Retained details',
          );
          await tester.tap(find.byType(BackButton));
          await tester.pumpAndSettle();
          expect(find.text('Retained details'), findsOneWidget);
          await tester.tap(find.byType(TextFormField).first);
          tester.view.viewInsets = const FakeViewPadding(bottom: 280);
          addTearDown(tester.view.resetViewInsets);
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Expand description'));
          await tester.pumpAndSettle();
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          expect(
            tester.getRect(
              find.byKey(const ValueKey('expanded-description-panel')),
            ),
            frame,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
    testWidgets(
      '$platform copy and board selectors use the symmetric action strip',
      (tester) async {
        await setup(
          tester,
          const WeeklyPlanScreen(),
          platform: platform,
          theme: () => testTheme(platform),
        );
        final context = tester.element(find.byType(WeeklyPlanScreen));
        chooseWeeklyDuplicate(context);
        await tester.pumpAndSettle();
        expectBalancedFooter(tester, platform);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        chooseWeeklyBoard(context, appearances: 1);
        await tester.pumpAndSettle();
        expectBalancedFooter(tester, platform);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      },
    );
    for (final time in [false, true]) {
      testWidgets(
        '$platform ${time ? 'time' : 'date'} footer stays fixed in both modes and with keyboard',
        (tester) async {
          await setup(
            tester,
            time
                ? const TaskTimePickerDialog(
                    initialTime: TimeOfDay(hour: 14, minute: 30),
                  )
                : TaskDatePickerDialog(
                    initialDate: DateTime(2030, 4, 2),
                    firstDate: DateTime(1900),
                    lastDate: DateTime(2999, 12, 31),
                  ),
            platform: platform,
            size: const Size(360, 500),
            theme: () => testTheme(platform),
          );
          expectBalancedFooter(tester, platform);
          final before = tester.getRect(find.byType(FormFooter));
          await tester.drag(
            find.byType(SingleChildScrollView),
            const Offset(0, -180),
          );
          await tester.pumpAndSettle();
          expect(tester.getRect(find.byType(FormFooter)), before);
          await tester.tap(find.byTooltip('Switch to input'));
          await tester.pumpAndSettle();
          expectBalancedFooter(tester, platform);
          tester.view.viewInsets = const FakeViewPadding(bottom: 200);
          addTearDown(tester.view.resetViewInsets);
          await tester.pumpAndSettle();
          expectBalancedFooter(tester, platform);
          expect(
            tester.getBottomLeft(find.byType(FormFooter)).dy,
            lessThanOrEqualTo(300),
          );
          expect(find.text('Cancel').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
