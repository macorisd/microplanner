import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:microplanner/core/constants/app_constants.dart';
import 'package:microplanner/core/theme/app_colors.dart';
import 'package:microplanner/core/widgets/form_actions.dart';
import 'package:microplanner/features/boards/data/board_catalog.dart';
import 'package:microplanner/features/tasks/data/models/task.dart';
import 'package:microplanner/features/tasks/presentation/widgets/category_editor.dart';
import 'package:microplanner/features/tasks/presentation/widgets/edit_task_dialog.dart';
import 'package:microplanner/features/tasks/presentation/widgets/task_completion.dart';
import 'package:microplanner/features/tasks/presentation/widgets/task_priority_selector.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_actions.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_plan.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_plan_screen.dart';
import 'support/fakes.dart';
import 'weekly_interface_test.dart' show setup;

Finder button(String text) => find.ancestor(
  of: find.text(text),
  matching: find.byWidgetPredicate((w) => w is TextButton),
);

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets(
      '$platform + opens focused planned form with matching controls',
      (tester) async {
        await setup(
          tester,
          const WeeklyPlanScreen(),
          platform: platform,
          size: platform == TargetPlatform.windows
              ? const Size(1000, 1000)
              : const Size(392, 820),
        );
        await tester.tap(find.byTooltip(RegExp('Add to ')).first);
        await tester.pumpAndSettle();
        expect(find.text('New planned item'), findsOneWidget);
        expect(find.text('From board'), findsNothing);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText).first)
              .focusNode
              .hasFocus,
          isTrue,
        );
        final name = InputDecorator.containerOf(
          tester.element(find.byType(EditableText).first),
        )!;
        expect(
          tester
              .widget<TextButton>(button('Add existing task from board'))
              .style!
              .backgroundColor!
              .resolve({}),
          AppColors.primaryLight,
        );
        final add = tester.getRect(button('Add existing task from board'));
        final nameRect = name.localToGlobal(Offset.zero) & name.size;
        expect(add.left, closeTo(nameRect.left, .01));
        expect(add.width, closeTo(nameRect.width, .01));
        expect(add.bottom, lessThan(nameRect.top));
        expect(
          tester
              .widget<TaskFormCompletion>(find.byType(TaskFormCompletion))
              .completed,
          isFalse,
        );
        expect(
          tester.getSize(find.byType(TaskCompletionMark)),
          const Size(28, 28),
        );
        expect(find.byType(ColorChoices), findsOneWidget);
        expect(find.byTooltip('Black'), findsNothing);
        expect(find.byType(Slider), findsNothing);
        expect(find.text('Default color'), findsOneWidget);
        final swatch = tester.widget<Container>(
          find.byKey(const ValueKey('weekly-default-color-swatch')),
        );
        expect((swatch.decoration! as BoxDecoration).color, Colors.black);
        await tester.ensureVisible(find.byType(ColorChoices));
        await tester.pumpAndSettle();
        final choices = find.descendant(
          of: find.byType(ColorChoices),
          matching: find.byType(InkWell),
        );
        expect(choices, findsNWidgets(21));
        final rows = <double, int>{};
        for (var i = 0; i < 21; i++) {
          final rect = tester.getRect(choices.at(i));
          expect(rect.size, const Size(40, 40));
          rows.update(rect.top, (count) => count + 1, ifAbsent: () => 1);
        }
        expect(rows.values, [7, 7, 7]);
        if (platform == TargetPlatform.windows) {
          expect(
            tester.getSize(
              find.byKey(const ValueKey('weekly-default-color-swatch')),
            ),
            const Size(40, 40),
          );
          final defaultRect = tester.getRect(
            find.byKey(const ValueKey('weekly-default-color')),
          );
          final paletteRect = tester.getRect(find.byType(ColorChoices));
          expect(defaultRect.right, lessThan(paletteRect.left));
          expect(defaultRect.top, closeTo(paletteRect.top, .01));
          expect(defaultRect.bottom, closeTo(paletteRect.bottom, .01));
        }
        await tester.ensureVisible(find.byType(TaskPrioritySelector));
        await tester.pumpAndSettle();
        final selector = find.byType(TaskPrioritySelector);
        expect(
          find.descendant(of: selector, matching: find.text('!')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: selector, matching: find.text('!!')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: selector, matching: find.text('!!!')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '$platform standalone priority starts empty and can be cleared on edit',
      (tester) async {
        final (h, _, _) = await setup(
          tester,
          const WeeklyPlanScreen(),
          platform: platform,
          size: const Size(700, 1100),
        );
        await tester.tap(find.byTooltip(RegExp('Add to ')).first);
        await tester.pumpAndSettle();
        TaskPriority? selected() => tester
            .widget<TaskPrioritySelector>(find.byType(TaskPrioritySelector))
            .value;
        expect(selected(), isNull);
        await tester.enterText(
          find.byType(TextFormField).first,
          'Optional priority',
        );
        await tester.ensureVisible(find.text('High'));
        await tester.tap(find.text('High'));
        await tester.pump();
        expect(selected(), TaskPriority.high);
        await tester.tap(find.text('High'));
        await tester.pump();
        expect(selected(), isNull);
        await tester.tap(find.text('Create item'));
        await tester.runAsync(settleAsync);
        await tester.pumpAndSettle();
        expect(h.workspace.snapshot.weeklyItems.single.priorityIndex, isNull);
        expect(find.text('!'), findsNothing);
        expect(find.text('!!'), findsNothing);
        expect(find.text('!!!'), findsNothing);
        await tester.tap(find.text('Optional priority'));
        await tester.pumpAndSettle();
        expect(selected(), isNull);
        await tester.ensureVisible(find.text('Low'));
        await tester.tap(find.text('Low'));
        await tester.pump();
        expect(selected(), TaskPriority.low);
        await tester.tap(find.text('Save changes'));
        await tester.runAsync(settleAsync);
        await tester.pumpAndSettle();
        expect(h.workspace.snapshot.weeklyItems.single.priorityIndex, 0);
        await tester.tap(find.text('Optional priority'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Low'));
        await tester.tap(find.text('Low'));
        await tester.pump();
        expect(selected(), isNull);
        await tester.tap(find.text('Save changes'));
        await tester.runAsync(settleAsync);
        await tester.pumpAndSettle();
        expect(h.workspace.snapshot.weeklyItems.single.priorityIndex, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '$platform blank day space creates while rows still edit and full days keep no gap',
      (tester) async {
        final (h, _, _) = await setup(
          tester,
          const WeeklyPlanScreen(),
          platform: platform,
        );
        final date = PlanDate.key(PlanDate.start(DateTime.now(), 1));
        final actions = WeeklyActions(h.workspace);
        final blank = find.byKey(ValueKey('weekly-day-empty:$date'));
        await tester.tap(blank);
        await tester.pumpAndSettle();
        expect(find.text('New planned item'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => actions.create(
            date,
            const WeeklyItem(id: 'existing', name: 'Existing row'),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Existing row'));
        await tester.pumpAndSettle();
        expect(find.text('Edit planned item'), findsOneWidget);
        expect(find.text('New planned item'), findsNothing);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.tap(blank);
        await tester.pumpAndSettle();
        expect(find.text('New planned item'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mon').first);
        await tester.pumpAndSettle();
        await tester.tap(blank);
        await tester.pumpAndSettle();
        expect(find.text('New planned item'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          for (var index = 0; index < 20; index++) {
            await actions.create(
              date,
              WeeklyItem(id: 'fill-$index', name: 'Full day row $index'),
            );
          }
        });
        await tester.pumpAndSettle();
        expect(blank.hitTestable(), findsNothing);
        expect(find.text('New planned item'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '$platform existing-task selection preserves cancel draft and schedules directly',
      (tester) async {
        final (h, _, _) = await setup(
          tester,
          const WeeklyPlanScreen(),
          platform: platform,
        );
        final date = PlanDate.key(PlanDate.start(DateTime.now(), 1));
        await tester.runAsync(
          () => h.workspace.mutate(
            (s) => s.copyWith(
              tasks: [
                Task.create(
                  id: 'existing',
                  name: 'Existing task',
                  boardId: 'default-board',
                  deadline: DateTime(2030),
                  type: TaskType.unassigned,
                  priority: TaskPriority.high,
                ),
              ],
            ),
          ),
        );
        await tester.tap(find.byTooltip(RegExp('Add to ')).first);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextFormField).first,
          'Retained draft',
        );
        await tester.tap(find.text('Add existing task from board'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancel').last);
        await tester.pumpAndSettle();
        expect(find.text('Retained draft'), findsOneWidget);
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText).first)
              .focusNode
              .hasFocus,
          isFalse,
        );
        await tester.tap(find.text('Add existing task from board'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('weekly-board:default-board')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('weekly-task:existing')));
        await tester.runAsync(settleAsync);
        await tester.pumpAndSettle();
        expect(find.text('New planned item'), findsNothing);
        expect(h.workspace.snapshot.weeklyItems.single.taskId, 'existing');
        expect(
          h.workspace.snapshot.weeklyItems.any(
            (i) => i.name == 'Retained draft',
          ),
          isFalse,
        );
        expect(h.workspace.snapshot.weeklyPlacements.single.date, date);
        expect(h.workspace.snapshot.tasks.single.deadline, DateTime(2030));
      },
    );
  }

  testWidgets(
    'linked form shares description and priority and offers black without duplicating default',
    (tester) async {
      final (h, _, _) = await setup(
        tester,
        const WeeklyPlanScreen(),
        size: const Size(900, 1100),
        platform: TargetPlatform.windows,
      );
      final actions = WeeklyActions(h.workspace);
      final date = PlanDate.key(PlanDate.start(DateTime.now(), 1));
      await tester.runAsync(() async {
        await h.workspace.mutate(
          (s) => s.copyWith(
            tasks: [
              Task.create(
                id: 'source',
                name: 'Linked source',
                description: 'Original description',
                boardId: 'default-board',
                deadline: DateTime(2030),
                type: TaskType.unassigned,
                priority: TaskPriority.high,
              ),
            ],
          ),
        );
        await actions.schedule('source', date);
        await actions.duplicate(actions.data.weeklyPlacements.single.id, true);
      });
      await tester.pumpAndSettle();
      await tester.tap(find.text('Linked source').first);
      await tester.pumpAndSettle();
      expect(find.text('Add existing task from board'), findsNothing);
      final edit = tester.widget<TextButton>(button('Edit board task'));
      final boardColor = Color(h.workspace.snapshot.boards.single.color);
      expect(edit.style!.foregroundColor!.resolve({}), boardColor);
      expect(
        edit.style!.backgroundColor!.resolve({}),
        boardRowBackground(boardColor),
      );
      expect(find.text('Original description'), findsOneWidget);
      expect(find.textContaining('Content changes apply'), findsNothing);
      final priority = find.byType(TaskPrioritySelector);
      expect(
        tester.widget<TaskPrioritySelector>(priority).onChanged,
        isNotNull,
      );
      expect(
        find.descendant(of: priority, matching: find.byType(InkWell)),
        findsNWidgets(3),
      );
      expect(
        find.descendant(of: priority, matching: find.text('Priority')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: priority, matching: find.text('High')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: priority, matching: find.text('Low')),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('High'));
      await tester.tap(find.text('High'));
      await tester.pump();
      expect(
        tester.widget<TaskPrioritySelector>(priority).value,
        TaskPriority.high,
      );
      await tester.ensureVisible(find.text('Low'));
      await tester.tap(find.text('Low'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(TextFormField).at(1));
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'Shared description',
      );
      await tester.tap(find.text('Completed'));
      await tester.ensureVisible(find.byTooltip('Color 1'));
      await tester.tap(find.byTooltip('Color 1'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).style!.color,
        Colors.black,
      );
      expect(find.text('Default color (from board)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('weekly-default-color')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Edit board task'));
      await tester.tap(find.text('Edit board task'));
      await tester.pumpAndSettle();
      final fullDescription = find
          .descendant(
            of: find.byType(EditTaskDialog),
            matching: find.byType(TextFormField),
          )
          .last;
      expect(
        tester.widget<TextFormField>(fullDescription).controller!.text,
        'Shared description',
      );
      expect(
        tester
            .widget<TaskPrioritySelector>(
              find.descendant(
                of: find.byType(EditTaskDialog),
                matching: find.byType(TaskPrioritySelector),
              ),
            )
            .value,
        TaskPriority.low,
      );
      await tester.tap(find.text('Cancel').last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TaskFormCompletion>(find.byType(TaskFormCompletion))
            .completed,
        isTrue,
      );
      await tester.tap(find.text('Save changes'));
      await tester.runAsync(settleAsync);
      await tester.pumpAndSettle();
      expect(actions.data.tasks.single.description, 'Shared description');
      expect(actions.data.tasks.single.priority, TaskPriority.low);
      expect(
        WeeklyData.resolve(
          actions.data,
          actions.data.weeklyItems.single,
        ).priorityIndex,
        TaskPriority.low.index,
      );
      expect(actions.data.tasks.single.isCompleted, isFalse);
      expect(actions.data.weeklyItems.single.textColor, isNull);
      expect(actions.data.weeklyPlacements.map((p) => p.isCompleted), [
        true,
        false,
      ]);
      await tester.tap(find.text('Linked source').first);
      await tester.pumpAndSettle();
      final swatches = find.descendant(
        of: find.byType(ColorChoices),
        matching: find.byType(Container),
      );
      final colors = tester
          .widgetList<Container>(swatches)
          .map((w) => (w.decoration! as BoxDecoration).color);
      expect(colors, hasLength(21));
      expect(colors, isNot(contains(boardColor)));
      expect(colors.last, Colors.black);
      await tester.ensureVisible(find.byTooltip('Black'));
      await tester.tap(find.byTooltip('Black'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save changes'));
      await tester.runAsync(settleAsync);
      await tester.pumpAndSettle();
      expect(actions.data.weeklyItems.single.textColor, 0xff000000);
      expect(actions.data.boards.single.color, boardColor.toARGB32());
    },
  );

  testWidgets(
    'standalone editing omits source actions and preserves legacy color until reset',
    (tester) async {
      final (h, _, _) = await setup(
        tester,
        const WeeklyPlanScreen(),
        size: const Size(900, 1100),
      );
      final actions = WeeklyActions(h.workspace);
      final date = PlanDate.key(PlanDate.start(DateTime.now(), 1));
      await tester.runAsync(
        () => actions.create(
          date,
          const WeeklyItem(
            id: 'standalone',
            name: 'Standalone',
            textColor: 0xff123456,
            priorityIndex: 0,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Standalone'));
      await tester.pumpAndSettle();
      expect(find.text('Add existing task from board'), findsNothing);
      expect(find.text('Edit board task'), findsNothing);
      expect(
        tester
            .widget<TaskPrioritySelector>(find.byType(TaskPrioritySelector))
            .onChanged,
        isNotNull,
      );
      expect(find.text('Default color'), findsOneWidget);
      await tester.enterText(
        find.byType(TextFormField).first,
        'Renamed standalone',
      );
      await tester.tap(find.text('Save changes'));
      await tester.runAsync(settleAsync);
      await tester.pumpAndSettle();
      expect(actions.data.weeklyItems.single.textColor, 0xff123456);
      await tester.tap(find.text('Renamed standalone'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Default color'));
      await tester.tap(find.text('Default color'));
      await tester.tap(find.text('Save changes'));
      await tester.runAsync(settleAsync);
      await tester.pumpAndSettle();
      expect(actions.data.weeklyItems.single.textColor, isNull);
      expect(
        WeeklyData.color(actions.data, actions.data.weeklyItems.single),
        0xff000000,
      );
    },
  );

  testWidgets(
    'small enlarged planned form scrolls with the footer above the keyboard',
    (tester) async {
      await setup(
        tester,
        const WeeklyPlanScreen(),
        size: const Size(360, 740),
        scale: 1.8,
      );
      await tester.tap(find.byTooltip(RegExp('Add to ')).first);
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 250);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(TaskPrioritySelector));
      await tester.pumpAndSettle();
      expect(
        tester.getBottomLeft(find.byType(FormFooter)).dy,
        lessThanOrEqualTo(490),
      );
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
