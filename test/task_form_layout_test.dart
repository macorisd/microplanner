import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:microplanner/core/constants/app_constants.dart';
import 'package:microplanner/core/data/workspace_controller.dart';
import 'package:microplanner/core/theme/app_motion.dart';
import 'package:microplanner/core/theme/app_theme.dart';
import 'package:microplanner/core/theme/app_colors.dart';
import 'package:microplanner/core/widgets/form_actions.dart';
import 'package:microplanner/features/boards/providers/boards_provider.dart';
import 'package:microplanner/features/tasks/data/models/task.dart';
import 'package:microplanner/features/tasks/presentation/widgets/add_task_dialog.dart';
import 'package:microplanner/features/tasks/presentation/widgets/edit_task_dialog.dart';
import 'package:microplanner/features/tasks/presentation/widgets/task_completion.dart';
import 'package:microplanner/features/tasks/presentation/widgets/subject_dropdown.dart';
import 'package:microplanner/features/tasks/providers/tasks_provider.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_plan.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_actions.dart';

import 'support/fakes.dart';

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    for (final dismissal in ['Cancel', 'Close', 'Outside']) {
      testWidgets('$platform Plan task stays with the form during $dismissal', (
        tester,
      ) async {
        final f = _Fixture();
        await f.open(tester, platform: platform);
        final panel = find.byKey(const ValueKey('task-form-panel'));
        final plan = find.ancestor(
          of: find.text('Plan task'),
          matching: find.byWidgetPredicate((widget) => widget is TextButton),
        );
        Rect relativePlanBounds() =>
            tester.getRect(plan).shift(-tester.getTopLeft(panel));
        final before = relativePlanBounds();
        if (dismissal == 'Outside') {
          await tester.tapAt(const Offset(5, 100));
        } else if (dismissal == 'Close') {
          await tester.tap(
            find.widgetWithIcon(IconButton, Icons.close_rounded),
          );
        } else {
          await tester.tap(find.text('Cancel'));
        }
        await tester.pump();
        for (final elapsed in [40, 80]) {
          await tester.pump(Duration(milliseconds: elapsed));
          expect(find.byType(EditTaskDialog), findsOneWidget);
          expect(plan, findsOneWidget);
            final current = relativePlanBounds();
            expect(current.left, closeTo(before.left, 0.01));
            expect(current.top, closeTo(before.top, 0.01));
            expect(current.width, closeTo(before.width, 0.01));
            expect(current.height, closeTo(before.height, 0.01));
            if (dismissal != 'Outside') {
              expect(tester.widget<TextButton>(plan).onPressed, isNull);
            }
          expect(find.text('Task name'), findsOneWidget);
        }
        await tester.pumpAndSettle();
        expect(find.byType(EditTaskDialog), findsNothing);
        expect(plan, findsNothing);
        expect(f.h.server.writes, 0);
        expect(f.planned, isNull);
        await f.finish(tester);
      });
    }
  }
  for (final creating in [false, true]) {
    testWidgets(
      'phone ${creating ? 'new' : 'edit'} form preserves field order and shared rows',
      (tester) async {
        final f = _Fixture();
        await f.open(tester, creating: creating);
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
        // Test-font metrics differ from Inter. Check actual no-scroll fitting
        // on the physical phone using the production theme and system insets.
        expect(find.text('Completed').hitTestable(), findsOneWidget);
        final nameSurface = InputDecorator.containerOf(
          tester.element(find.byType(EditableText).at(0)),
        )!;
        final descriptionSurface = InputDecorator.containerOf(
          tester.element(find.byType(EditableText).at(1)),
        )!;
        final nameRect =
            nameSurface.localToGlobal(Offset.zero) & nameSurface.size;
        final descriptionRect =
            descriptionSurface.localToGlobal(Offset.zero) &
            descriptionSurface.size;
        final completionRect = tester.getRect(find.byType(TaskFormCompletion));
        expect(descriptionRect.top - nameRect.bottom, closeTo(8, 0.1));
        expect(completionRect.top - descriptionRect.bottom, closeTo(8, 0.1));
        expect(
          tester.getRect(find.byType(SubjectDropdown)).top -
              completionRect.bottom,
          closeTo(8, 0.1),
        );
        final mark = tester.getRect(find.byType(TaskCompletionMark));
        expect(mark.left, nameRect.left);
        expect(mark.size, const Size(28, 28));
        expect(find.text('!'), findsOneWidget);
        expect(find.text('!!'), findsOneWidget);
        expect(find.text('!!!'), findsOneWidget);
        final deadline = tester.getCenter(find.text('Deadline'));
        final time = tester.getCenter(find.text('Time'));
        expect(deadline.dy, time.dy);
        expect(deadline.dx, lessThan(time.dx));
        final completed = tester.getCenter(find.text('Completed'));
        if (!creating) {
          expect(
            completed.dy,
            closeTo(tester.getCenter(find.text('Plan task')).dy, 1),
          );
        }
        expect(
          completed.dy,
          greaterThan(tester.getCenter(find.text('Description (optional)')).dy),
        );
        expect(
          completed.dy,
          lessThan(tester.getCenter(find.text('No Subject').first).dy),
        );
        await tester.ensureVisible(find.text('High'));
        await tester.pumpAndSettle();
        expect(find.text('High').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await f.finish(tester);
      },
    );
  }

  testWidgets(
    'small phone with keyboard scrolls while footer stays reachable',
    (tester) async {
      final f = _Fixture();
      await f.open(tester, size: const Size(360, 640), keyboard: 240);
      expect(find.text('Save changes').hitTestable(), findsOneWidget);
      final scroll = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(SingleChildScrollView).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      expect(scroll.maxScrollExtent, greaterThan(0));
      await tester.ensureVisible(find.text('High'));
      await tester.pumpAndSettle();
      expect(find.text('High').hitTestable(), findsOneWidget);
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      final footerBefore = tester.getRect(find.byType(FormFooter));
      await tester.ensureVisible(find.byType(EditableText).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, '');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Please enter a name.'));
      await tester.pumpAndSettle();
      expect(find.text('Please enter a name.'), findsOneWidget);
      // Floating labels forward taps to their field. Check their visible
      // position rather than requiring the label itself to receive input.
      expect(
        tester.getTopLeft(find.text('Please enter a name.')).dy,
        inInclusiveRange(0, 400),
      );
      expect(tester.getRect(find.byType(FormFooter)), footerBefore);
      expect(
        find.descendant(
          of: find.byType(FormFooter),
          matching: find.text('Please enter a name.'),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await f.finish(tester);
    },
  );

  testWidgets(
    'completion is a reversible edit draft and cancel preserves task',
    (tester) async {
      final f = _Fixture();
      await f.open(tester);
      ElevatedButton save() => tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Save changes'),
      );
      expect(save().onPressed, isNull);
      await tester.tap(find.text('Completed'));
      await tester.pumpAndSettle();
      expect(save().onPressed, isNotNull);
      expect(f.h.workspace.snapshot.tasks.single.isCompleted, isFalse);
      await tester.tap(find.text('Completed'));
      await tester.pumpAndSettle();
      expect(save().onPressed, isNull);
      await tester.tap(find.text('Completed'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(f.h.workspace.snapshot.tasks.single.isCompleted, isFalse);
      expect(f.h.server.writes, 0);
      await f.finish(tester);
    },
  );

  testWidgets('saving completion updates all linked weekly appearances', (
    tester,
  ) async {
    final f = _Fixture();
    await f.open(tester);
    await tester.tap(find.text('Completed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.runAsync(settleAsync);
    await tester.pumpAndSettle();
    expect(f.h.workspace.snapshot.tasks.single.isCompleted, isTrue);
    expect(
      WeeklyData.resolve(
        f.h.workspace.snapshot,
        f.h.workspace.snapshot.weeklyItems.single,
      ).isCompleted,
      isTrue,
    );
    expect(f.h.workspace.snapshot.weeklyPlacements.length, 2);
    expect(f.h.server.writes, 1);
    await f.finish(tester);
  });

  testWidgets(
    'new task defaults incomplete and can be created completed atomically',
    (tester) async {
      final f = _Fixture();
      await f.open(tester, creating: true);
      expect(
        tester
            .widget<TaskFormCompletion>(find.byType(TaskFormCompletion))
            .completed,
        isFalse,
      );
      await tester.enterText(find.byType(EditableText).first, 'Already done');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Completed'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create task'));
      await tester.runAsync(settleAsync);
      await tester.pumpAndSettle();
      final created = f.h.workspace.snapshot.tasks.last;
      expect(created.name, 'Already done');
      expect(created.isCompleted, isTrue);
      expect(f.tasks.latestCreatedTask!.columnIndex, 0);
      expect(f.h.server.writes, 1);
      await f.finish(tester);
    },
  );

  testWidgets(
    'Plan task receives the completion draft without saving the task',
    (tester) async {
      final f = _Fixture();
      await f.open(tester);
      await tester.tap(find.text('Completed'));
      await tester.pumpAndSettle();
      final planButton = find
          .ancestor(
            of: find.text('Plan task'),
            matching: find.byWidgetPredicate((widget) => widget is TextButton),
          )
          .first;
      Color background() => tester
          .widget<Material>(
            find
                .descendant(of: planButton, matching: find.byType(Material))
                .first,
          )
          .color!;
      final idle = background();
      expect(idle, AppColors.primaryLight);
      final press = await tester.startGesture(tester.getCenter(planButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        background().computeLuminance(),
        lessThan(idle.computeLuminance()),
      );
      expect(f.planned, isNull);
      await press.up();
      await tester.pumpAndSettle();
      expect(f.planned!.isCompleted, isTrue);
      expect(f.h.workspace.snapshot.tasks.single.isCompleted, isFalse);
      expect(find.byType(EditTaskDialog), findsOneWidget);
      expect(f.h.server.writes, 0);
      await f.finish(tester);
    },
  );
  testWidgets(
    'name errors replace the floating label until corrected without moving fields',
    (tester) async {
      final f = _Fixture();
      await f.open(tester, creating: true);
      final name = find.byType(TextFormField).first;
      InputDecoration decoration() => tester
          .widget<InputDecorator>(
            find
                .descendant(of: name, matching: find.byType(InputDecorator))
                .first,
          )
          .decoration;
      final fieldBefore = tester.getRect(name);
      final footerBefore = tester.getRect(find.byType(FormFooter));
      expect(decoration().labelText, 'Task name');
      expect(find.text('Please enter a name.'), findsNothing);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(decoration().labelText, 'Please enter a name.');
      expect(decoration().floatingLabelBehavior, FloatingLabelBehavior.always);
      expect(decoration().floatingLabelStyle!.color, Colors.red.shade700);
      final semantics = tester.getSemantics(name).getSemanticsData();
      expect('${semantics.label} ${semantics.hint}', contains('Task name'));
      expect(
        '${semantics.label} ${semantics.hint}',
        contains('Please enter a name.'),
      );
      expect(tester.getRect(name), fieldBefore);
      expect(tester.getRect(find.byType(FormFooter)), footerBefore);
      await tester.enterText(name, 'Corrected name');
      await tester.pumpAndSettle();
      expect(decoration().labelText, 'Task name');
      expect(find.text('Please enter a name.'), findsNothing);
      expect(tester.getRect(name), fieldBefore);
      await f.finish(tester);
    },
  );

  testWidgets(
    'oversized recovery drafts show both limits in their field labels',
    (tester) async {
      final f = _Fixture();
      await f.open(
        tester,
        draft: f.task.copyWith(name: 'N' * 301, description: 'D' * 20001),
      );
      final panelBefore = tester.getRect(
        find.byKey(const ValueKey('task-form-panel')),
      );
      expect(tester.state<FormState>(find.byType(Form)).validate(), isFalse);
      await tester.pumpAndSettle();
      expect(find.text('Max. 300 characters.'), findsOneWidget);
      expect(find.text('Max. 20,000 characters.'), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const ValueKey('task-form-panel'))),
        panelBefore,
      );
      expect(
        find.byKey(const ValueKey('task-form-error-notice')),
        findsNothing,
      );
      await f.finish(tester);
    },
  );

  testWidgets(
    'general failure notice preserves geometry and draft across dismissal and retry',
    (tester) async {
      final f = _Fixture();
      var attempts = 0;
      await f.open(
        tester,
        save: (task) async {
          if (++attempts < 3) return false;
          return f.tasks.updateTask(task, original: f.task);
        },
      );
      final name = find.byType(TextFormField).first;
      await tester.enterText(name, 'Retried task');
      await tester.pumpAndSettle();
      final fieldBefore = tester.getRect(name);
      final footerBefore = tester.getRect(find.byType(FormFooter));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('task-form-error-notice')),
        findsOneWidget,
      );
      expect(
        find.text('The action could not be completed. Please try again.'),
        findsOneWidget,
      );
      expect(tester.getRect(name), fieldBefore);
      expect(tester.getRect(find.byType(FormFooter)), footerBefore);
      await tester.tap(find.byTooltip('Dismiss error'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('task-form-error-notice')),
        findsNothing,
      );
      expect(find.text('Retried task'), findsOneWidget);
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('task-form-error-notice')),
        findsOneWidget,
      );
      await tester.tap(find.text('Try again'));
      await tester.runAsync(settleAsync);
      await tester.pumpAndSettle();
      expect(attempts, 3);
      expect(find.byType(EditTaskDialog), findsNothing);
      expect(f.h.workspace.snapshot.tasks.single.name, 'Retried task');
      expect(f.h.server.writes, 1);
      await f.finish(tester);
    },
  );

  testWidgets(
    'short windows keep the complete general error and retry reachable',
    (tester) async {
      final f = _Fixture();
      await f.open(
        tester,
        size: const Size(342, 162),
        platform: TargetPlatform.windows,
        save: (_) async => false,
      );
      await tester.enterText(find.byType(TextFormField).first, 'Changed task');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      final notice = find.byKey(const ValueKey('task-form-error-notice'));
      expect(notice, findsOneWidget);
      await tester.ensureVisible(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Try again').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await f.finish(tester);
    },
  );
}

class _Fixture {
  final h = Harness();
  late final boards = BoardsProvider(h.workspace);
  late final tasks = TasksProvider(h.workspace, boards);
  final task = Task.create(
    id: 'task',
    name: 'Existing task',
    boardId: 'default-board',
    description: 'Existing description',
    deadline: DateTime(2030, 12, 14, 23, 55),
    type: TaskType.unassigned,
    priority: TaskPriority.medium,
  );
  Task? planned;

  Future<void> open(
    WidgetTester tester, {
    bool creating = false,
    Size size = const Size(393, 873),
    double keyboard = 0,
    Task? draft,
    Future<bool> Function(Task)? save,
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    h.server.states['A'] = snapshot('Board').copyWith(
      tasks: [task],
      weeklyItems: [WeeklyItem.fromTask('linked', task)],
      weeklyPlacements: const [
        WeeklyPlacement(
          id: 'mon',
          itemId: 'linked',
          date: '2030-12-09',
          position: 0,
        ),
        WeeklyPlacement(
          id: 'wed',
          itemId: 'linked',
          date: '2030-12-11',
          position: 0,
        ),
      ],
    );
    await tester.runAsync(() async {
      await h.initialize();
      boards;
      tasks;
      await h.login('A');
    });
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<WorkspaceController>.value(value: h.workspace),
          ChangeNotifierProvider<BoardsProvider>.value(value: boards),
        ],
        child: MaterialApp(
          theme: ThemeData(
            useMaterial3: true,
            platform: platform,
            colorScheme: AppTheme.lightColorScheme,
          ),
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en', 'GB')],
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: platform == TargetPlatform.android
                  ? const EdgeInsets.only(top: 34, bottom: 16)
                  : EdgeInsets.zero,
              viewInsets: EdgeInsets.only(bottom: keyboard),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                child: const Text('Open'),
                onPressed: () => showMotionDialog<void>(
                  context: context,
                  builder: (_) => creating
                      ? AddTaskDialog(
                          onSave: tasks.addTask,
                          onSaveWithType: tasks.addTask,
                        )
                      : EditTaskDialog(
                          task: task,
                          draft: draft,
                          onSave:
                              save ??
                              (updated) =>
                                  tasks.updateTask(updated, original: task),
                          onPlanTask: (draft) async {
                            planned = draft;
                          },
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.runAsync(settleAsync);
    await tester.pumpWidget(const SizedBox());
    tasks.dispose();
    boards.dispose();
    h.dispose();
  }
}
