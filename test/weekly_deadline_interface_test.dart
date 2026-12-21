import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:microplanner/core/constants/app_constants.dart';
import 'package:microplanner/core/data/workspace_controller.dart';
import 'package:microplanner/core/data/workspace_storage.dart';
import 'package:microplanner/core/theme/app_colors.dart';
import 'package:microplanner/core/theme/app_theme.dart';
import 'package:microplanner/features/boards/providers/boards_provider.dart';
import 'package:microplanner/features/tasks/data/models/task.dart';
import 'package:microplanner/features/tasks/presentation/widgets/edit_task_dialog.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_display.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_drag.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_plan.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_view_storage.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_day_flip.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_day_header.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_plan_screen.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_view_control.dart';
import 'support/fakes.dart';

class _Journal extends MemoryCache implements WorkspaceJournal {
  final Map<String, String> journals = {};
  @override
  Future<String?> readJournal(String ownerId) async => journals[ownerId];
  @override
  Future<void> writeJournal(String ownerId, String json) async {
    journals[ownerId] = json;
  }
}

Future<(Harness, BoardsProvider, String)> showWeek(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.android,
  Size size = const Size(392, 900),
  int weekOffset = 0,
}) async {
  final date = PlanDate.add(PlanDate.start(DateTime.now(), 1), weekOffset * 7);
  final key = PlanDate.key(date);
  Task task(String id, int hour, bool complete) => Task.create(
    id: id.replaceAll(' ', '-'),
    name: id,
    boardId: 'default-board',
    deadline: DateTime(date.year, date.month, date.day, hour),
    type: TaskType.unassigned,
    priority: TaskPriority.high,
  ).copyWith(isCompleted: complete);
  final h = Harness(cache: _Journal());
  h.server.states['A'] = snapshot('Board A').upgraded().copyWith(
    tasks: [
      task('Early done', 9, true),
      task('Middle', 12, false),
      task('Late', 18, false),
    ],
    weeklyPreferences: const WeeklyPreferences(openLastWeek: true),
    weeklyItems: const [
      WeeklyItem(id: 'planned', taskId: 'Late', name: 'Late', priorityIndex: 2),
    ],
    weeklyPlacements: [
      WeeklyPlacement(
        id: 'appearance',
        itemId: 'planned',
        date: key,
        position: 0,
      ),
      WeeklyPlacement(
        id: 'history',
        itemId: 'planned',
        date: PlanDate.key(PlanDate.add(date, 2)),
        position: 0,
        isCompleted: true,
      ),
    ],
  );
  await tester.runAsync(() async {
    await h.initialize();
    await h.login('A');
  });
  final storage = WeeklyViewStorage(h.storage);
  await tester.runAsync(() => storage.write('A', {'anchor': key}));
  final boards = BoardsProvider(h.workspace);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<WorkspaceController>.value(value: h.workspace),
        ChangeNotifierProvider<BoardsProvider>.value(value: boards),
        Provider<WeeklyViewStorage>.value(value: storage),
      ],
      child: MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('en', 'GB')],
        theme: ThemeData(
          platform: platform,
          colorScheme: AppTheme.lightColorScheme,
          useMaterial3: true,
        ),
        home: Scaffold(
          appBar: platform == TargetPlatform.android
              ? AppBar(
                  title: const Text('Weekly Plan'),
                  actions: [
                    WeeklyViewControl(controller: boards.weeklyDisplay),
                  ],
                )
              : null,
          body: const WeeklyPlanScreen(),
        ),
      ),
    ),
  );
  await tester.runAsync(settleAsync);
  await tester.pumpAndSettle();
  addTearDown(() {
    boards.dispose();
    h.dispose();
  });
  return (h, boards, key);
}

Future<TestGesture> hold(WidgetTester tester, Finder row) async {
  final gesture = await tester.startGesture(tester.getCenter(row));
  await tester.pump(const Duration(milliseconds: 600));
  return gesture;
}

Future<void> releaseOn(
  WidgetTester tester,
  TestGesture gesture,
  Finder target,
) async {
  await gesture.moveTo(tester.getCenter(target));
  await tester.pump(const Duration(milliseconds: 30));
  await gesture.moveBy(const Offset(1, 0));
  await tester.pump();
  await gesture.up();
  await tester.runAsync(settleAsync);
  await tester.pumpAndSettle();
}

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets(
      '$platform shares compact headers with gray dates and distinct surfaces',
      (tester) async {
        final (_, boards, date) = await showWeek(tester, platform: platform);
        final plan = find.byKey(ValueKey('weekly-day-header:$date'));
        final initial = tester.getSize(plan).height;
        expect(initial, closeTo(32, .01));
        final material = tester.widget<Material>(
          find.descendant(of: plan, matching: find.byType(Material)).first,
        );
        expect(material.color, AppColors.surfaceVariant);
        if (platform == TargetPlatform.android) {
          boards.weeklyDisplay.select(WeeklyDisplay.deadlines);
          await tester.pumpAndSettle();
        }
        final deadline = find.byKey(ValueKey('deadline-day-header:$date'));
        expect(tester.getSize(deadline).height, closeTo(initial, .01));
        expect(
          tester
              .widget<Material>(
                find
                    .descendant(of: deadline, matching: find.byType(Material))
                    .first,
              )
              .color,
          AppColors.deadlineLight,
        );
        final dayMonth = tester.widget<Text>(
          find.descendant(
            of: deadline,
            matching: find.text(
              DateFormat('d MMM').format(PlanDate.parse(date)),
            ),
          ),
        );
        expect(dayMonth.style?.color, AppColors.textSecondary);
        expect(dayMonth.style?.fontSize, 13);
        expect(dayMonth.style?.fontWeight, FontWeight.w600);
        await tester.tap(deadline);
        await tester.pumpAndSettle();
        final headings = find
            .byType(WeeklyDayHeader)
            .evaluate()
            .map((e) => e.widget as WeeklyDayHeader)
            .where((w) => PlanDate.key(w.date) == date)
            .toList();
        expect(headings.where((w) => w.expanded).length, 2);
        expect(
          tester
              .getSize(find.byKey(ValueKey('weekly-day-header:$date')))
              .height,
          closeTo(
            tester
                .getSize(find.byKey(ValueKey('deadline-day-header:$date')))
                .height,
            .01,
          ),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'rapid canonical deadline toggles remain usable behind a gated save',
    (tester) async {
      final (h, boards, _) = await showWeek(tester);
      boards.weeklyDisplay.select(WeeklyDisplay.deadlines);
      await tester.pumpAndSettle();
      final gate = Completer<http.Response>();
      h.server.nextWrite = gate;
      for (var index = 0; index < 6; index++) {
        final gesture = await hold(
          tester,
          find.byKey(const ValueKey('deadline-row:Late')),
        );
        await releaseOn(
          tester,
          gesture,
          find.byKey(const ValueKey('weekly-drop:complete')),
        );
        expect(
          h.workspace.snapshot.tasks
              .singleWhere((t) => t.id == 'Late')
              .isCompleted,
          index.isEven,
        );
        expect(find.textContaining('could not be completed'), findsNothing);
      }
      expect(h.server.writes, 1);
      expect(
        h.workspace.snapshot.weeklyPlacements.every((p) => p.isCompleted),
        isTrue,
      );
      gate.complete(jsonResponse(h.server.states['A']!.toJson()));
      await tester.runAsync(() => h.workspace.outbox!.idle);
      await tester.pumpAndSettle();
      expect(h.server.writes, 6);
      expect(
        h.server.states['A']!.tasks
            .singleWhere((t) => t.id == 'Late')
            .isCompleted,
        isFalse,
      );
      expect(
        h.server.states['A']!.weeklyPlacements.every((p) => p.isCompleted),
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Move to date retains only its accepted date as a Plan exception',
    (tester) async {
      final (h, boards, date) = await showWeek(tester);
      boards.weeklyDisplay.select(WeeklyDisplay.deadlines);
      boards.weeklyDisplay.showDate(date, WeeklyDisplay.plan);
      await tester.pumpAndSettle();
      final gesture = await hold(
        tester,
        find.byKey(const ValueKey('weekly-row:appearance')),
      );
      await releaseOn(
        tester,
        gesture,
        find.byKey(const ValueKey('weekly-week-selector')),
      );
      expect(find.text('Move to date'), findsOneWidget);
      final destination = PlanDate.add(PlanDate.parse(date), 1);
      await tester.tap(find.text('${destination.day}').last);
      await tester.runAsync(settleAsync);
      await tester.pumpAndSettle();
      final key = PlanDate.key(destination);
      expect(
        h.workspace.snapshot.weeklyPlacements
            .singleWhere((p) => p.id == 'appearance')
            .date,
        key,
      );
      expect(boards.weeklyDisplay.face(key), WeeklyDisplay.plan);
      expect(
        boards.weeklyDisplay.face(PlanDate.key(PlanDate.add(destination, 1))),
        WeeklyDisplay.deadlines,
      );
      expect(
        h.workspace.snapshot.tasks
            .singleWhere((t) => t.id == 'Late')
            .deadline
            .day,
        PlanDate.parse(date).day,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'a stationary release after temporary flip needs no extra pointer move',
    (tester) async {
      final (h, boards, date) = await showWeek(tester);
      boards.weeklyDisplay.select(WeeklyDisplay.deadlines);
      boards.weeklyDisplay.showDate(date, WeeklyDisplay.plan);
      await tester.pumpAndSettle();
      final gesture = await hold(
        tester,
        find.byKey(const ValueKey('weekly-row:appearance')),
      );
      final destination = PlanDate.key(PlanDate.add(PlanDate.parse(date), 1));
      await gesture.moveTo(
        tester.getCenter(find.byKey(ValueKey('flip:$destination'))),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await gesture.up();
      await tester.runAsync(settleAsync);
      await tester.pumpAndSettle();
      expect(
        h.workspace.snapshot.weeklyPlacements
            .singleWhere((p) => p.id == 'appearance')
            .date,
        destination,
      );
      expect(boards.weeklyDisplay.face(destination), WeeklyDisplay.plan);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'Android Deadline order interleaves completion and edits the real task',
    (tester) async {
      final (h, boards, _) = await showWeek(tester);
      await tester.tap(find.byKey(const ValueKey('weekly-view-control')));
      await tester.pumpAndSettle();
      expect(boards.weeklyDisplay.display, WeeklyDisplay.deadlines);
      final early = find.byKey(const ValueKey('deadline-row:Early-done'));
      final middle = find.byKey(const ValueKey('deadline-row:Middle'));
      final late = find.byKey(const ValueKey('deadline-row:Late'));
      expect(
        tester.getTopLeft(early).dy,
        lessThan(tester.getTopLeft(middle).dy),
      );
      expect(
        tester.getTopLeft(middle).dy,
        lessThan(tester.getTopLeft(late).dy),
      );
      expect(find.byTooltip('Add planned item'), findsNothing);
      await tester.tap(late);
      await tester.pumpAndSettle();
      expect(find.byType(EditTaskDialog), findsOneWidget);
      expect(
        tester.widget<EditTaskDialog>(find.byType(EditTaskDialog)).task.id,
        'Late',
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(h.server.writes, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'deadline pickup has one action, rejects navigation, and preserves daily history on reopen',
    (tester) async {
      final (h, boards, date) = await showWeek(tester, weekOffset: -1);
      boards.weeklyDisplay.select(WeeklyDisplay.deadlines);
      await tester.pumpAndSettle();
      var gesture = await hold(
        tester,
        find.byKey(const ValueKey('deadline-row:Late')),
      );
      expect(boards.weeklyDisplay.drag, isA<DeadlineDrag>());
      expect(
        find.byKey(const ValueKey('weekly-drop:complete')),
        findsOneWidget,
      );
      for (final name in ['remove', 'duplicate', 'board']) {
        expect(find.byKey(ValueKey('weekly-drop:$name')), findsNothing);
      }
      expect(find.byKey(const ValueKey('weekly-edge:1')), findsNothing);
      expect(
        tester
            .widget<Container>(
              find.byKey(const ValueKey('weekly-today-surface')),
            )
            .decoration,
        isNull,
      );
      final width = tester
          .getSize(find.byKey(const ValueKey('weekly-drop:complete')))
          .width;
      expect(width, lessThan(120));
      await releaseOn(
        tester,
        gesture,
        find.byKey(const ValueKey('weekly-today')),
      );
      expect(
        h.workspace.snapshot.tasks
            .singleWhere((t) => t.id == 'Late')
            .deadline
            .day,
        PlanDate.parse(date).day,
      );
      expect(h.server.writes, 0);
      for (var index = 0; index < 2; index++) {
        gesture = await hold(
          tester,
          find.byKey(const ValueKey('deadline-row:Late')),
        );
        await releaseOn(
          tester,
          gesture,
          find.byKey(const ValueKey('weekly-drop:complete')),
        );
        expect(
          h.workspace.snapshot.tasks
              .singleWhere((t) => t.id == 'Late')
              .isCompleted,
          index == 0,
          reason:
              'Deadline drop $index: ${h.workspace.error}; writes ${h.server.writes}',
        );
      }
      expect(
        h.workspace.snapshot.tasks
            .singleWhere((t) => t.id == 'Late')
            .isCompleted,
        isFalse,
      );
      expect(
        h.workspace.snapshot.weeklyPlacements.every((p) => p.isCompleted),
        isTrue,
      );
      expect(find.byKey(const ValueKey('deadline-row:Late')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'day hold immediately reveals the purple target and flips only its concrete date',
    (tester) async {
      final (h, boards, date) = await showWeek(tester);
      final header = find.byKey(ValueKey('weekly-day-header:$date'));
      final rect = tester.getRect(header);
      final gesture = await tester.startGesture(
        Offset(rect.left + 20, rect.center.dy),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(boards.weeklyDisplay.drag, isA<DayDrag>());
      expect(find.text("Day's Deadlines"), findsOneWidget);
      expect(find.byKey(const ValueKey('weekly-drop:complete')), findsNothing);
      final control = tester.widget<TextButton>(
        find.byKey(const ValueKey('weekly-view-control')),
      );
      expect(
        control.style!.backgroundColor!.resolve({WidgetState.disabled}),
        AppColors.deadlineNavigable,
      );
      await releaseOn(
        tester,
        gesture,
        find.byKey(const ValueKey('weekly-view-control')),
      );
      expect(boards.weeklyDisplay.face(date), WeeklyDisplay.deadlines);
      expect(
        boards.weeklyDisplay.face(
          PlanDate.key(PlanDate.add(PlanDate.parse(date), 7)),
        ),
        WeeklyDisplay.plan,
      );
      expect(h.server.writes, 0);
      // The visible date text must not let its tooltip consume the reverse hold.
      final reverse = await hold(
        tester,
        find.descendant(
          of: find.byKey(ValueKey('deadline-day-header:$date')),
          matching: find.text(DateFormat('d MMM').format(PlanDate.parse(date))),
        ),
      );
      expect(boards.weeklyDisplay.drag, isA<DayDrag>());
      expect(find.text("Day's Plan"), findsOneWidget);
      await releaseOn(
        tester,
        reverse,
        find.byKey(const ValueKey('weekly-view-control')),
      );
      expect(boards.weeklyDisplay.face(date), WeeklyDisplay.plan);
      expect(h.server.writes, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'planned pickup temporarily reveals all dates and only the landing keeps Plan',
    (tester) async {
      final (h, boards, date) = await showWeek(tester);
      boards.weeklyDisplay.select(WeeklyDisplay.deadlines);
      boards.weeklyDisplay.showDate(date, WeeklyDisplay.plan);
      await tester.pumpAndSettle();
      final gesture = await hold(
        tester,
        find.byKey(const ValueKey('weekly-row:appearance')),
      );
      await tester.pumpAndSettle();
      final destination = PlanDate.key(PlanDate.add(PlanDate.parse(date), 1));
      final other = PlanDate.key(PlanDate.add(PlanDate.parse(date), 3));
      expect(boards.weeklyDisplay.display, WeeklyDisplay.deadlines);
      expect(boards.weeklyDisplay.face(other), WeeklyDisplay.plan);
      final panel = find.byKey(ValueKey('panel:$destination'));
      await releaseOn(tester, gesture, panel);
      expect(
        h.workspace.snapshot.weeklyPlacements
            .singleWhere((p) => p.id == 'appearance')
            .date,
        destination,
      );
      expect(boards.weeklyDisplay.face(destination), WeeklyDisplay.plan);
      expect(boards.weeklyDisplay.face(other), WeeklyDisplay.deadlines);
      expect(boards.weeklyDisplay.face(date), WeeklyDisplay.plan);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'canceled planned drag restores the earlier mixed faces without a task write',
    (tester) async {
      final (h, boards, date) = await showWeek(tester);
      boards.weeklyDisplay.select(WeeklyDisplay.deadlines);
      boards.weeklyDisplay.showDate(date, WeeklyDisplay.plan);
      await tester.pumpAndSettle();
      final gesture = await hold(
        tester,
        find.byKey(const ValueKey('weekly-row:appearance')),
      );
      await tester.pumpAndSettle();
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(boards.weeklyDisplay.exceptions, {date: WeeklyDisplay.plan});
      expect(h.server.writes, 0);
      expect(boards.weeklyDisplay.drag, isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'expanded Plan and Deadline halves shrink equally above the action tray',
    (tester) async {
      final (_, boards, date) = await showWeek(tester);
      boards.weeklyDisplay.select(WeeklyDisplay.deadlines);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('deadline-day-header:$date')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('weekly-view-control')), findsNothing);
      final range = tester.widget<TextButton>(
        find.byKey(const ValueKey('weekly-week-selector')),
      );
      expect(range.style?.foregroundColor?.resolve({}), AppColors.primaryDark);
      final plan = find.byKey(ValueKey('panel:$date'));
      final deadline = find.byKey(ValueKey('deadline:$date'));
      final original = tester.getSize(plan).height;
      expect(tester.getSize(deadline).height, closeTo(original, .01));
      expect(find.text('18:00'), findsOneWidget);
      final gesture = await hold(
        tester,
        find.byKey(const ValueKey('weekly-row:appearance')),
      );
      final tray = tester.getRect(
        find.byKey(const ValueKey('weekly-action-tray')),
      );
      final planBounds = tester.getRect(plan);
      final deadlineBounds = tester.getRect(deadline);
      expect(planBounds.height, lessThan(original));
      expect(planBounds.height, closeTo(deadlineBounds.height, .01));
      expect(deadlineBounds.bottom, lessThanOrEqualTo(tray.top));
      expect(boards.weeklyDisplay.display, WeeklyDisplay.deadlines);
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tester.getSize(plan).height, closeTo(original, .01));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Windows defaults to dual without any day flip mechanics', (
    tester,
  ) async {
    final (_, boards, _) = await showWeek(
      tester,
      platform: TargetPlatform.windows,
      size: const Size(1450, 900),
    );
    expect(boards.weeklyDisplay.display, WeeklyDisplay.both);
    expect(find.byType(WeeklyDayFlip), findsNothing);
    expect(find.byType(LongPressDraggable<WeeklyDrag>), findsNothing);
    expect(find.text('Plan and Deadline View'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('weekly-view-control')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<WeeklyDisplay>, 'Deadline View'),
    );
    await tester.pumpAndSettle();
    expect(boards.weeklyDisplay.display, WeeklyDisplay.deadlines);
    expect(find.byType(WeeklyDayFlip), findsNothing);
    expect(find.byKey(const ValueKey('deadline-row:Late')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'day drags reject plan, add, date and Today targets without side effects',
    (tester) async {
      final (h, boards, date) = await showWeek(tester, weekOffset: -1);
      final next = PlanDate.key(PlanDate.add(PlanDate.parse(date), 1));
      final panel = find.byKey(ValueKey('panel:$next'));
      final targets = [
        panel,
        find.descendant(of: panel, matching: find.byType(IconButton)).first,
        find.byKey(const ValueKey('weekly-week-selector')),
        find.byKey(const ValueKey('weekly-today')),
      ];
      for (final target in targets) {
        final rect = tester.getRect(
          find.byKey(ValueKey('weekly-day-header:$date')),
        );
        final gesture = await tester.startGesture(
          Offset(rect.left + 20, rect.center.dy),
        );
        await tester.pump(const Duration(milliseconds: 600));
        await gesture.moveTo(
          tester.getCenter(find.byKey(const ValueKey('weekly-view-control'))),
        );
        await tester.pump();
        expect(
          boards.weeklyDisplay.face(date),
          WeeklyDisplay.plan,
          reason: 'Hover alone must not flip',
        );
        expect(
          find.byKey(const ValueKey('weekly-drop:complete')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('weekly-edge:1')), findsNothing);
        await releaseOn(tester, gesture, target);
        expect(boards.weeklyDisplay.exceptions, isEmpty);
        expect(h.server.writes, 0);
        expect(find.text('New planned item'), findsNothing);
        expect(find.text('Move to date'), findsNothing);
        expect(boards.weeklyDisplay.focused, isNull);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'deadline drags reject view, range, Plan body and expanded day tabs',
    (tester) async {
      final (h, boards, date) = await showWeek(tester);
      boards.weeklyDisplay.select(WeeklyDisplay.deadlines);
      await tester.pumpAndSettle();
      for (final target in [
        find.byKey(const ValueKey('weekly-view-control')),
        find.byKey(const ValueKey('weekly-week-selector')),
      ]) {
        final gesture = await hold(
          tester,
          find.byKey(const ValueKey('deadline-row:Late')),
        );
        await releaseOn(tester, gesture, target);
        expect(boards.weeklyDisplay.display, WeeklyDisplay.deadlines);
        expect(find.text('Move to date'), findsNothing);
        expect(h.server.writes, 0);
      }
      await tester.tap(find.byKey(ValueKey('deadline-day-header:$date')));
      await tester.pumpAndSettle();
      for (final target in [
        find.byKey(ValueKey('panel:$date')),
        find.text('Tue').first,
      ]) {
        final gesture = await hold(
          tester,
          find.byKey(const ValueKey('deadline-row:Late')),
        );
        await releaseOn(tester, gesture, target);
        expect(boards.weeklyDisplay.focused, date);
        expect(h.server.writes, 0);
        expect(find.text('New planned item'), findsNothing);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'hidden completed deadlines finish their strike before filtering',
    (tester) async {
      final (h, boards, _) = await showWeek(tester);
      await tester.runAsync(
        () => h.workspace.mutate(
          (s) => s.copyWith(
            weeklyPreferences: s.weeklyPreferences.copyWith(
              showCompletedDeadlines: false,
            ),
          ),
        ),
      );
      boards.weeklyDisplay.select(WeeklyDisplay.deadlines);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('deadline-row:Early-done')),
        findsNothing,
      );
      final late = find.byKey(const ValueKey('deadline-row:Late'));
      final gesture = await hold(tester, late);
      await gesture.moveTo(
        tester.getCenter(find.byKey(const ValueKey('weekly-drop:complete'))),
      );
      await tester.pump();
      await gesture.up();
      await tester.runAsync(settleAsync);
      await tester.pump();
      expect(
        h.workspace.snapshot.tasks
            .singleWhere((t) => t.id == 'Late')
            .isCompleted,
        isTrue,
      );
      expect(late, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 80));
      expect(late, findsOneWidget);
      await tester.pumpAndSettle();
      expect(late, findsNothing);
      expect(find.byKey(const ValueKey('deadline-row:Middle')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
