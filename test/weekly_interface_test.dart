import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:microplanner/core/data/workspace_controller.dart';
import 'package:microplanner/core/data/workspace_storage.dart';
import 'package:microplanner/core/theme/app_theme.dart';
import 'package:microplanner/core/theme/app_colors.dart';
import 'package:microplanner/core/constants/app_constants.dart';
import 'package:microplanner/features/boards/data/models/board.dart';
import 'package:microplanner/features/tasks/data/models/task.dart';
import 'package:microplanner/features/tasks/presentation/widgets/task_completion.dart';
import 'package:microplanner/features/tasks/presentation/widgets/task_transition_visual.dart';
import 'package:microplanner/features/boards/providers/boards_provider.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_actions.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_plan.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_view_storage.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_dialogs.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_action_dialogs.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_plan_screen.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_settings_page.dart';
import 'support/fakes.dart';
import 'support/weekly_pump.dart';

class _WeeklyJournal extends MemoryCache implements WorkspaceJournal {
  final journals = <String, String>{};
  @override
  Future<String?> readJournal(String ownerId) async => journals[ownerId];
  @override
  Future<void> writeJournal(String ownerId, String json) async {
    journals[ownerId] = json;
  }
}

Future<(Harness, BoardsProvider, WeeklyViewStorage)> setup(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(392, 820),
  TargetPlatform platform = TargetPlatform.android,
  double scale = 1,
  bool reducedMotion = false,
  bool durable = false,
  ThemeData Function()? theme,
}) async {
  final h = Harness(cache: durable ? _WeeklyJournal() : null);
  await tester.runAsync(() async {
    await h.initialize();
    await h.login('A');
  });
  final boards = BoardsProvider(h.workspace);
  final views = WeeklyViewStorage(h.storage);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(() {
    boards.dispose();
    h.dispose();
  });
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<WorkspaceController>.value(value: h.workspace),
        ChangeNotifierProvider<BoardsProvider>.value(value: boards),
        Provider<WeeklyViewStorage>.value(value: views),
      ],
      child: MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('en', 'GB')],
        theme:
            theme?.call() ??
            ThemeData(
              platform: platform,
              colorScheme: AppTheme.lightColorScheme,
              useMaterial3: true,
            ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: reducedMotion,
          ),
          child: child!,
        ),
        home: Scaffold(body: child),
      ),
    ),
  );
  await tester.runAsync(settleAsync);
  await settleWeeklyUI(tester);
  return (h, boards, views);
}

Future<TestGesture> hoverWeeklyAction(
  WidgetTester tester,
  Finder item,
  WeeklyDropAction action,
) async {
  final gesture = await tester.startGesture(tester.getCenter(item));
  await tester.pump(const Duration(milliseconds: 600));
  await gesture.moveBy(const Offset(20, 0));
  await tester.pump();
  final target = find.byKey(ValueKey('weekly-drop:${action.name}')).first;
  await tester.ensureVisible(target);
  await tester.pump();
  await gesture.moveTo(tester.getCenter(target));
  await tester.pump();
  await gesture.moveBy(const Offset(1, 0));
  await tester.pump();
  return gesture;
}

Future<void> dropWeeklyAction(
  WidgetTester tester,
  Finder item,
  WeeklyDropAction action,
) async {
  final gesture = await hoverWeeklyAction(tester, item, action);
  await gesture.up();
  await settleWeeklyUI(tester);
}

void main() {
  testWidgets(
    'rapid green-zone drops on the last Coding appearance keep every normal waiting command',
    (tester) async {
      final (h, _, _) = await setup(
        tester,
        const WeeklyPlanScreen(),
        durable: true,
      );
      final date = PlanDate.key(DateTime.now());
      await tester.runAsync(
        () => h.workspace.mutate(
          (s) => s.copyWith(
            weeklyItems: const [WeeklyItem(id: 'coding', name: 'Coding')],
            weeklyPlacements: [
              for (var n = 0; n < 3; n++)
                WeeklyPlacement(
                  id: 'coding-$n',
                  itemId: 'coding',
                  date: date,
                  position: n,
                ),
            ],
          ),
        ),
      );
      await settleWeeklyUI(tester);
      final baseline = h.server.writes;
      late Completer<http.Response> firstGate, secondGate;
      await tester.runAsync(() async {
        firstGate = Completer<http.Response>();
        secondGate = Completer<http.Response>();
      });
      h.server.nextWrite = firstGate;
      final row = find.byKey(const ValueKey('weekly-row:coding-2'));
      Future<void> toggle() async {
        final gesture = await hoverWeeklyAction(
          tester,
          row,
          WeeklyDropAction.complete,
        );
        await gesture.up();
        await tester.pump();
        await tester.runAsync(settleAsync);
        await tester.pump(const Duration(milliseconds: 100));
      }

      await toggle();
      expect(h.server.writes, baseline + 1);
      final firstResponse = h.server.states['A']!;
      h.server.nextWrite = secondGate;
      await toggle();
      await toggle();
      await tester.runAsync(() async {
        firstGate.complete(jsonResponse(firstResponse.toJson()));
        await settleAsync();
      });
      await tester.pump();
      await tester.runAsync(settleAsync);
      expect(h.server.writes, baseline + 2);
      final secondResponse = h.server.states['A']!;
      expect(h.workspace.outbox!.operations.last.blockedBy, isNotNull);
      for (var n = 0; n < 5; n++) {
        await toggle();
      }
      expect(h.workspace.outbox!.operations, hasLength(7));
      expect(find.byType(SnackBar), findsNothing);
      expect(h.workspace.outbox!.hasFailures, isFalse);
      await tester.runAsync(() async {
        secondGate.complete(jsonResponse(secondResponse.toJson()));
        await settleAsync();
      });
      await tester.pump();
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(h.workspace.outbox!.operations, isEmpty);
      expect(h.server.writes, baseline + 8);
      expect(
        h.workspace.confirmedSnapshot.weeklyPlacements.every(
          (p) => !p.isCompleted,
        ),
        isTrue,
      );
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets(
      '$platform nested task editing saves the draft and keeps daily completion separate',
      (tester) async {
        final (h, _, _) = await setup(
          tester,
          const WeeklyPlanScreen(),
          platform: platform,
        );
        final actions = WeeklyActions(h.workspace);
        final date = PlanDate.key(PlanDate.start(DateTime.now(), 1));
        await tester.runAsync(() async {
          await h.workspace.mutate(
            (s) => s.copyWith(
              tasks: [
                Task.create(
                  id: 'nested-source',
                  name: 'Nested source',
                  boardId: 'default-board',
                  deadline: DateTime(2030, 1, 1),
                  type: TaskType.unassigned,
                  priority: TaskPriority.high,
                ),
              ],
            ),
          );
          await actions.schedule('nested-source', date);
          await actions.duplicate(
            actions.data.weeklyPlacements.single.id,
            true,
          );
        });
        await settleWeeklyUI(tester);
        await tester.tap(find.text('Nested source').first);
        await settleWeeklyUI(tester);
        await tester.enterText(
          find.byType(TextFormField).first,
          'Nested draft',
        );
        await tester.tap(find.text('Completed'));
        await settleWeeklyUI(tester);
        await tester.tap(find.text('Edit board task'));
        await settleWeeklyUI(tester);
        expect(
          tester
              .widget<TaskFormCompletion>(find.byType(TaskFormCompletion).last)
              .completed,
          isFalse,
        );
        expect(find.text('Nested draft'), findsWidgets);
        await tester.tap(find.text('Save changes').last);
        await tester.runAsync(settleAsync);
        await settleWeeklyUI(tester);
        expect(find.text('Edit planned item'), findsNothing);
        expect(find.text('Edit Task'), findsNothing);
        expect(actions.data.tasks.single.name, 'Nested draft');
        expect(actions.data.tasks.single.isCompleted, isFalse);
        expect(actions.data.weeklyPlacements.map((p) => p.isCompleted), [
          true,
          false,
        ]);
        expect(tester.takeException(), isNull);
      },
    );
    for (final reduced in [false, true]) {
      testWidgets(
        '$platform daily strike reverses smoothly across pending writes, reduced=$reduced',
        (tester) async {
          final (h, _, _) = await setup(
            tester,
            const WeeklyPlanScreen(),
            platform: platform,
            reducedMotion: reduced,
            durable: true,
          );
          final actions = WeeklyActions(h.workspace);
          final day = PlanDate.key(PlanDate.start(DateTime.now(), 1));
          const name =
              'Daily work with a long title that spans more than two full lines and must remain truncated';
          await tester.runAsync(
            () => actions.create(
              day,
              const WeeklyItem(id: 'animated', name: name, priorityIndex: 2),
            ),
          );
          await tester.runAsync(settleAsync);
          await settleWeeklyUI(tester);
          final id = h.workspace.snapshot.weeklyPlacements.single.id;
          final row = find.byKey(ValueKey('weekly-row:$id'));
          AnimatedTaskTitle title() => tester.widget<AnimatedTaskTitle>(
            find.descendant(of: row, matching: find.byType(AnimatedTaskTitle)),
          );
          final bounds = tester.getRect(row);
          expect(title().strikeProgress, 0);
          final pending = Completer<http.Response>();
          h.server.nextWrite = pending;
          await tester.runAsync(() async {
            unawaited(actions.toggleCompletion(id));
            await settleAsync();
          });
          await tester.pump();
          expect(actions.dayLocked(day), isFalse);
          expect(actions.data.weeklyPlacements.single.isCompleted, isTrue);
          expect(title().completed, isTrue);
          expect(title().strikeProgress, reduced ? 1 : 0);
          await tester.pump(const Duration(milliseconds: 400));
          final partial = title().strikeProgress!;
          expect(partial, reduced ? equals(1) : inExclusiveRange(0, 1));
          expect(
            find.descendant(of: row, matching: find.text('!!!')),
            findsOneWidget,
          );
          expect(find.text('✓'), findsNothing);
          expect(title().maxLines, 2);
          expect(title().overflow, TextOverflow.ellipsis);
          expect(tester.getRect(row), bounds);
          await tester.runAsync(() async {
            pending.complete(jsonResponse(h.server.states['A']!.toJson()));
            await settleAsync();
          });
          await tester.pump();
          expect(actions.dayLocked(day), isFalse);
          expect(title().strikeProgress, partial);
          await tester.pump(const Duration(milliseconds: 600));
          expect(title().strikeProgress, 1);
          await tester.runAsync(() => actions.toggleCompletion(id));
          await tester.pump();
          expect(title().strikeProgress, reduced ? 0 : 1);
          await tester.pump(const Duration(milliseconds: 500));
          expect(
            title().strikeProgress,
            reduced ? equals(0) : inExclusiveRange(0, 1),
          );
          expect(tester.getRect(row), bounds);
          await settleWeeklyUI(tester);
          expect(title().strikeProgress, 0);
          expect(tester.takeException(), isNull);
        },
      );
    }
    testWidgets(
      '$platform hidden completed rows finish the strike before disappearing',
      (tester) async {
        final (h, _, _) = await setup(
          tester,
          const WeeklyPlanScreen(),
          platform: platform,
        );
        final actions = WeeklyActions(h.workspace);
        final day = PlanDate.key(PlanDate.start(DateTime.now(), 1));
        await tester.runAsync(() async {
          await actions.preferences(
            actions.data.weeklyPreferences.copyWith(showCompleted: false),
          );
          await actions.create(
            day,
            const WeeklyItem(
              id: 'hold',
              name: 'Finish daily work',
              priorityIndex: 1,
            ),
          );
        });
        await tester.runAsync(settleAsync);
        await settleWeeklyUI(tester);
        final id = h.workspace.snapshot.weeklyPlacements.single.id;
        final row = find.byKey(ValueKey('weekly-row:$id'));
        await tester.runAsync(() => actions.toggleCompletion(id));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(row, findsOneWidget);
        final title = tester.widget<AnimatedTaskTitle>(
          find.descendant(of: row, matching: find.byType(AnimatedTaskTitle)),
        );
        expect(title.strikeProgress, inExclusiveRange(0, 1));
        await tester.pump(const Duration(milliseconds: 501));
        expect(row, findsNothing);
        expect(find.text('1 completed hidden'), findsOneWidget);
      },
    );
    testWidgets(
      '$platform completion drop changes one linked appearance and reverses its label',
      (tester) async {
        final (h, _, _) = await setup(
          tester,
          const WeeklyPlanScreen(),
          platform: platform,
        );
        final day = PlanDate.key(PlanDate.start(DateTime.now(), 1));
        await tester.runAsync(() async {
          final task = Task.create(
            id: 'daily-source',
            name: 'Daily work',
            boardId: 'default-board',
            deadline: DateTime(2030, 1, 1),
            type: TaskType.unassigned,
            priority: TaskPriority.medium,
          );
          await h.workspace.mutate((s) => s.copyWith(tasks: [task]));
          final actions = WeeklyActions(h.workspace);
          await actions.schedule(task.id, day);
          await actions.duplicate(
            actions.data.weeklyPlacements.single.id,
            true,
          );
        });
        await settleWeeklyUI(tester);
        final id = h.workspace.snapshot.weeklyPlacements.first.id;
        final row = find.byKey(ValueKey('weekly-row:$id'));
        var gesture = await hoverWeeklyAction(
          tester,
          row,
          WeeklyDropAction.complete,
        );
        expect(find.text('Mark as completed'), findsOneWidget);
        final check = tester.widget<Icon>(
          find.descendant(
            of: find.byKey(const ValueKey('weekly-drop:complete')),
            matching: find.byType(Icon),
          ),
        );
        expect(check.color, Colors.green.shade700);
        expect(check.color, isNot(AppColors.primary));
        await gesture.up();
        await tester.runAsync(settleAsync);
        await settleWeeklyUI(tester);
        expect(
          h.workspace.snapshot.weeklyPlacements
              .where((p) => p.isCompleted)
              .single
              .id,
          id,
        );
        expect(h.workspace.snapshot.tasks.single.isCompleted, isFalse);
        gesture = await hoverWeeklyAction(
          tester,
          row,
          WeeklyDropAction.complete,
        );
        expect(find.text('Mark as incomplete'), findsOneWidget);
        await gesture.up();
        await tester.runAsync(settleAsync);
        await settleWeeklyUI(tester);
        expect(
          h.workspace.snapshot.weeklyPlacements.every((p) => !p.isCompleted),
          isTrue,
        );
        await tester.runAsync(() async {
          final actions = WeeklyActions(h.workspace);
          await actions.toggleCompletion(id);
          await actions.preferences(
            actions.data.weeklyPreferences.copyWith(showCompleted: false),
          );
        });
        await settleWeeklyUI(tester);
        expect(find.text('Daily work'), findsOneWidget);
        expect(find.byKey(ValueKey('weekly-row:$id')), findsNothing);
      },
    );
  }

  testWidgets(
    'completion preference is configurable without a reopening setting',
    (tester) async {
      final (h, _, _) = await setup(
        tester,
        const SingleChildScrollView(child: WeeklySettingsPage()),
      );
      Future<void> toggle() async {
        await tester.ensureVisible(find.text('Complete linked plan items'));
        await tester.tap(find.text('Complete linked plan items'));
        await tester.runAsync(settleAsync);
        await settleWeeklyUI(tester);
      }

      await toggle();
      expect(find.text('Reopen linked plan items'), findsNothing);
      expect(
        h.workspace.snapshot.weeklyPreferences.completeLinkedItems,
        isFalse,
      );
      await toggle();
      expect(
        h.workspace.snapshot.weeklyPreferences.completeLinkedItems,
        isTrue,
      );
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets('$platform distant Today honors reduced motion', (
      tester,
    ) async {
      await setup(
        tester,
        const WeeklyPlanScreen(),
        platform: platform,
        reducedMotion: true,
      );
      final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
      final initial = pages.page!;
      pages.jumpToPage(initial.toInt() + 1000);
      await settleWeeklyUI(tester);
      await tester.tap(find.byKey(const ValueKey('weekly-today')));
      await tester.pump();
      expect(pages.page, initial);
      expect(pages.position.isScrollingNotifier.value, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
    testWidgets(
      '$platform distant Today can be interrupted by week navigation',
      (tester) async {
        await setup(tester, const WeeklyPlanScreen(), platform: platform);
        final pages = tester
            .widget<PageView>(find.byType(PageView))
            .controller!;
        final initial = pages.page!;
        pages.jumpToPage(initial.toInt() + 1000);
        await settleWeeklyUI(tester);
        await tester.tap(find.byKey(const ValueKey('weekly-today')));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tap(find.byTooltip('Next week'));
        await settleWeeklyUI(tester);
        expect(pages.page, initial + 1);
        final next = PlanDate.add(PlanDate.start(DateTime.now(), 1), 7);
        expect(
          find.byKey(ValueKey('weekly-week:${PlanDate.key(next)}')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
    for (final weeks in [-1000, -2, 2, 1000]) {
      testWidgets('$platform Today slides directly from $weeks weeks away', (
        tester,
      ) async {
        await setup(tester, const WeeklyPlanScreen(), platform: platform);
        final current = PlanDate.start(DateTime.now(), 1);
        final source = PlanDate.add(current, weeks * 7);
        final pages = tester
            .widget<PageView>(find.byType(PageView))
            .controller!;
        final initial = pages.page!;
        pages.jumpToPage(initial.toInt() + weeks);
        await settleWeeklyUI(tester);
        expect(
          find.byKey(ValueKey('weekly-week:${PlanDate.key(source)}')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('weekly-today')));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        final sourcePanel = find.byKey(
          ValueKey('weekly-week:${PlanDate.key(source)}'),
        );
        final destination = find.byKey(
          ValueKey('weekly-week:${PlanDate.key(current)}'),
        );
        expect(sourcePanel, findsOneWidget);
        expect(destination, findsOneWidget);
        final sourceRect = tester.getRect(sourcePanel);
        final destRect = tester.getRect(destination);
        expect(
          (sourceRect.left - destRect.left).abs(),
          closeTo(sourceRect.width, 0.1),
        );
        expect(sourceRect.left.abs(), greaterThan(1));
        expect(destRect.left.abs(), greaterThan(1));
        // The animation travels one viewport, regardless of calendar distance.
        expect((pages.page! - (initial + weeks)).abs(), lessThan(1));
        await settleWeeklyUI(tester);
        expect(pages.page, initial);
        expect(tester.getRect(destination).left, closeTo(0, 0.1));
        expect(find.byKey(const ValueKey('weekly-today')), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    for (final direction in [-1, 1]) {
      testWidgets(
        '$platform Today retains a held item from week direction $direction',
        (tester) async {
          final (h, _, _) = await setup(
            tester,
            const WeeklyPlanScreen(),
            platform: platform,
            size: platform == TargetPlatform.windows
                ? const Size(1550, 900)
                : const Size(392, 820),
          );
          final current = PlanDate.start(DateTime.now(), 1);
          final date = PlanDate.key(PlanDate.add(current, direction * 14));
          await tester.runAsync(
            () => WeeklyActions(h.workspace).create(
              date,
              const WeeklyItem(id: 'today-drag', name: 'Return held item'),
            ),
          );
          await settleWeeklyUI(tester);
          for (var i = 0; i < 2; i++) {
            await tester.tap(
              find.byTooltip(direction < 0 ? 'Previous week' : 'Next week'),
            );
            await settleWeeklyUI(tester);
          }
          final placement = h.workspace.snapshot.weeklyPlacements.single.id;
          final row = find.byKey(ValueKey('weekly-row:$placement'));
          final gesture = await tester.startGesture(tester.getCenter(row));
          await tester.pump(const Duration(milliseconds: 600));
          if (platform == TargetPlatform.windows) {
            await gesture.moveBy(const Offset(20, 0));
            await tester.pump();
          }
          BoxDecoration surface(String key) =>
              tester.widget<Container>(find.byKey(ValueKey(key))).decoration!
                  as BoxDecoration;
          expect(surface('weekly-today-surface'), surface('weekly-edge:1'));
          final edgePoint = Offset(
            tester.view.physicalSize.width - 10,
            tester.view.physicalSize.height / 2,
          );
          await gesture.moveTo(edgePoint);
          await tester.pump();
          final activeEdge = surface('weekly-edge:1');
          final today = tester.getCenter(
            find.byKey(const ValueKey('weekly-today')),
          );
          await gesture.moveTo(today);
          await tester.pump();
          expect(surface('weekly-today-surface'), activeEdge);
          await tester.pump(const Duration(milliseconds: 200));
          await gesture.moveTo(Offset(today.dx, today.dy + 65));
          await tester.pump();
          expect(surface('weekly-today-surface'), surface('weekly-edge:1'));
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.byKey(const ValueKey('weekly-today')), findsOneWidget);
          await gesture.moveTo(today);
          await tester.pump(const Duration(milliseconds: 449));
          expect(find.byKey(const ValueKey('weekly-today')), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 1));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 80));
          expect(find.byKey(ValueKey('weekly-week:$date')), findsOneWidget);
          expect(
            find.byKey(ValueKey('weekly-week:${PlanDate.key(current)}')),
            findsOneWidget,
          );
          await settleWeeklyUI(tester);
          expect(find.byKey(const ValueKey('weekly-today')), findsNothing);
          expect(
            find.byKey(ValueKey('weekly-day-header:${PlanDate.key(current)}')),
            findsOneWidget,
          );
          expect(
            find.byKey(ValueKey('weekly-row:$placement:feedback')),
            findsOneWidget,
          );
          expect(h.workspace.snapshot.weeklyPlacements.single.date, date);
          await gesture.cancel();
          await settleWeeklyUI(tester);
          expect(
            find.byKey(const ValueKey('weekly-action-zones')),
            findsNothing,
          );
          expect(h.workspace.snapshot.weeklyPlacements.single.date, date);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
  for (final (platform, size, scale) in [
    (TargetPlatform.android, const Size(392, 820), 1.0),
    (TargetPlatform.android, const Size(360, 740), 1.8),
    (TargetPlatform.windows, const Size(1550, 900), 1.0),
    (TargetPlatform.windows, const Size(768, 456), 1.0),
  ]) {
    testWidgets(
      '$platform drag actions occupy the spare cell or bottom strip at scale $scale',
      (tester) async {
        final (h, _, _) = await setup(
          tester,
          const WeeklyPlanScreen(),
          platform: platform,
          size: size,
          scale: scale,
        );
        final monday = PlanDate.key(PlanDate.start(DateTime.now(), 1));
        await tester.runAsync(
          () => WeeklyActions(
            h.workspace,
          ).create(monday, const WeeklyItem(id: 'zones', name: 'Zone item')),
        );
        await settleWeeklyUI(tester);
        expect(find.byKey(const ValueKey('weekly-action-zones')), findsNothing);
        final row = find.byKey(
          ValueKey(
            'weekly-row:${h.workspace.snapshot.weeklyPlacements.single.id}',
          ),
        );
        final before = tester.getRect(row);
        final gesture = await tester.startGesture(before.center);
        await tester.pump(const Duration(milliseconds: 600));
        if (platform == TargetPlatform.windows) {
          await gesture.moveBy(const Offset(20, 0));
          await tester.pump();
        }
        expect(
          find.byKey(const ValueKey('weekly-action-zones')),
          findsOneWidget,
        );
        expect(tester.getRect(row), before);
        if (tester
                .getCenter(find.byKey(const ValueKey('weekly-drop:remove')))
                .dy >=
            size.height) {
          await gesture.moveTo(Offset(size.width - 80, size.height - 8));
          for (var frame = 0; frame < 40; frame++) {
            await tester.pump(const Duration(milliseconds: 32));
          }
        }
        final remove = tester.getRect(
          find.byKey(const ValueKey('weekly-drop:remove')),
        );
        final duplicate = tester.getRect(
          find.byKey(const ValueKey('weekly-drop:duplicate')),
        );
        final board = tester.getRect(
          find.byKey(const ValueKey('weekly-drop:board')),
        );
        final complete = tester.getRect(
          find.byKey(const ValueKey('weekly-drop:complete')),
        );
        expect(complete.center.dx, lessThan(remove.center.dx));
        if (platform == TargetPlatform.android &&
            size.width < 1050 &&
            scale == 1) {
          expect(duplicate.top, greaterThan(complete.bottom));
          expect(duplicate.left, complete.left);
          expect(board.top, duplicate.top);
          expect(board.left, remove.left);
        } else {
          expect(board.center.dy, complete.center.dy);
          expect(duplicate.left, greaterThan(remove.right));
          expect(board.left, greaterThan(duplicate.right));
        }
        await gesture.moveTo(duplicate.center);
        await tester.pump();
        await gesture.moveBy(const Offset(1, 0));
        await tester.pump();
        final zoneBounds = tester.getRect(
          find.byKey(const ValueKey('weekly-action-zones')),
        );
        final pages = tester
            .widget<PageView>(find.byType(PageView))
            .controller!;
        final initialPage = pages.page!;
        for (final direction in [1, -1]) {
          await gesture.moveTo(
            Offset(direction == 1 ? size.width - 10 : 10, size.height / 2),
          );
          for (var frame = 0; frame < 45; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            expect(
              find.byKey(const ValueKey('weekly-action-zones')),
              findsNothing,
            );
          }
          expect(pages.page, direction == 1 ? initialPage + 1 : initialPage);
        }
        await gesture.moveTo(duplicate.center);
        await tester.pump();
        await gesture.moveBy(const Offset(1, 0));
        await tester.pump();
        expect(
          tester.getRect(find.byKey(const ValueKey('weekly-action-zones'))),
          zoneBounds,
        );
        await tester.pump();
        expect(find.text('Copy'), findsOneWidget);
        expect(find.text('Copy item'), findsNothing);
        await gesture.cancel();
        await settleWeeklyUI(tester);
        expect(find.byKey(const ValueKey('weekly-action-zones')), findsNothing);
        expect(find.text('Copy'), findsNothing);
        tester
            .widget<GridView>(find.byType(GridView).first)
            .controller!
            .jumpTo(0);
        await tester.pump();
        expect(tester.getRect(row), before);
        expect(h.workspace.snapshot.weeklyPlacements.length, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'drop actions duplicate in place and confirm removal of only one appearance',
    (tester) async {
      final (h, _, _) = await setup(tester, const WeeklyPlanScreen());
      final date = PlanDate.key(PlanDate.start(DateTime.now(), 1));
      final actions = WeeklyActions(h.workspace);
      await tester.runAsync(
        () => actions.create(
          date,
          const WeeklyItem(id: 'original', name: 'Original'),
        ),
      );
      await settleWeeklyUI(tester);
      final original = actions.data.weeklyPlacements.single.id;
      await dropWeeklyAction(
        tester,
        find.text('Original').first,
        WeeklyDropAction.duplicate,
      );
      final lastOption = tester.getRect(
        find.widgetWithText(ListTile, 'Copy without link'),
      );
      expect(
        tester.getRect(find.widgetWithText(TextButton, 'Cancel')).top -
            lastOption.bottom,
        closeTo(16, .01),
      );
      await tester.tap(find.text('Cancel'));
      await settleWeeklyUI(tester);
      expect(actions.data.weeklyPlacements.length, 1);
      await dropWeeklyAction(
        tester,
        find.text('Original').first,
        WeeklyDropAction.duplicate,
      );
      await tester.tap(find.text('Copy with link'));
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(WeeklyData.day(actions.data, date).map((p) => p.itemId), [
        'original',
        'original',
      ]);
      await dropWeeklyAction(
        tester,
        find.text('Original').first,
        WeeklyDropAction.duplicate,
      );
      await tester.tap(find.text('Copy without link'));
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      final rows = WeeklyData.day(actions.data, date);
      expect(rows.first.id, original);
      expect(rows[1].itemId, isNot('original'));
      expect(rows[2].itemId, 'original');
      await dropWeeklyAction(
        tester,
        find.text('Original').first,
        WeeklyDropAction.remove,
      );
      expect(find.text('Remove from plan?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settleWeeklyUI(tester);
      expect(actions.data.weeklyPlacements.length, 3);
      await dropWeeklyAction(
        tester,
        find.text('Original').first,
        WeeklyDropAction.remove,
      );
      await tester.tap(find.text('Delete'));
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(actions.data.weeklyPlacements.length, 2);
      expect(
        actions.data.weeklyPlacements.any((p) => p.id == original),
        isFalse,
      );
      expect(actions.data.weeklyItems.any((i) => i.id == 'original'), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'board target unlinks and the date target preserves its cancel behavior',
    (tester) async {
      final (h, _, _) = await setup(tester, const WeeklyPlanScreen());
      final date = PlanDate.key(PlanDate.start(DateTime.now(), 1));
      await tester.runAsync(() async {
        await h.workspace.mutate(
          (s) => s.copyWith(
            tasks: [
              Task.create(
                id: 'source',
                name: 'Linked source',
                boardId: 'default-board',
                deadline: DateTime(2030, 1, 1),
                type: TaskType.unassigned,
                priority: TaskPriority.medium,
              ),
            ],
          ),
        );
        await WeeklyActions(h.workspace).schedule('source', date);
      });
      await settleWeeklyUI(tester);
      await tester.tap(find.text('Linked source'));
      await settleWeeklyUI(tester);
      await tester.tap(find.text('Edit board task'));
      await settleWeeklyUI(tester);
      expect(find.text('Edit Task'), findsOneWidget);
      await tester.tap(find.text('Cancel').last);
      await settleWeeklyUI(tester);
      expect(find.text('Edit planned item'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settleWeeklyUI(tester);
      final gesture = await hoverWeeklyAction(
        tester,
        find.text('Linked source'),
        WeeklyDropAction.board,
      );
      expect(find.text('Unlink from board'), findsOneWidget);
      expect(find.text('Add to board'), findsNothing);
      await gesture.up();
      await tester.pump();
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(find.text('Edit Task'), findsNothing);
      expect(h.workspace.snapshot.weeklyItems.single.taskId, isNull);
      expect(h.workspace.snapshot.tasks.single.name, 'Linked source');
      final moveGesture = await tester.startGesture(
        tester.getCenter(find.text('Linked source')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      await moveGesture.moveTo(
        tester.getCenter(find.byKey(const ValueKey('weekly-week-selector'))),
      );
      await tester.pump();
      expect(
        find.byType(CalendarDatePicker),
        findsNothing,
        reason: 'Hovering must not open the picker',
      );
      await moveGesture.up();
      await settleWeeklyUI(tester);
      expect(find.byType(CalendarDatePicker), findsOneWidget);
      expect(find.text('Move to date'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settleWeeklyUI(tester);
      expect(h.workspace.snapshot.weeklyPlacements.single.date, date);
      expect(h.workspace.snapshot.tasks.single.deadline, DateTime(2030, 1, 1));
      await tester.tap(find.text('Mon').first);
      await settleWeeklyUI(tester);
      await dropWeeklyAction(
        tester,
        find.text('Linked source'),
        WeeklyDropAction.board,
      );
      expect(find.text('Choose a board'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settleWeeklyUI(tester);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'long weekly names keep two-line previews and complete editor data',
    (tester) async {
      final (h, _, _) = await setup(tester, const WeeklyPlanScreen());
      final monday = PlanDate.key(PlanDate.start(DateTime.now(), 1));
      const name =
          'Renew a membership and visit the shop to buy presents for the whole family';
      await tester.runAsync(
        () => WeeklyActions(
          h.workspace,
        ).create(monday, const WeeklyItem(id: 'long-preview', name: name)),
      );
      await settleWeeklyUI(tester);
      final placement = h.workspace.snapshot.weeklyPlacements.single.id;
      Finder row() => find.byKey(ValueKey('weekly-row:$placement'));
      final header = tester.getRect(
        find.byKey(ValueKey('weekly-day-header:$monday')),
      );
      final original = tester.getRect(row());
      expect(original.top - header.bottom, closeTo(8, .01));
      final preview = tester.widget<Text>(find.text(name));
      expect(preview.maxLines, 2);
      expect(preview.overflow, TextOverflow.ellipsis);
      expect(original.height, lessThan(40));
      final gesture = await tester.startGesture(original.center);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(const Offset(20, 12));
      await tester.pump();
      final feedback = find.byKey(ValueKey('weekly-row:$placement:feedback'));
      expect(tester.getSize(feedback), original.size);
      expect(
        tester
            .widget<Text>(
              find.descendant(of: feedback, matching: find.text(name)),
            )
            .maxLines,
        2,
      );
      await gesture.up();
      await settleWeeklyUI(tester);
      await tester.tap(row());
      await settleWeeklyUI(tester);
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).first)
            .controller!
            .text,
        name,
      );
      await tester.tap(find.text('Cancel'));
      await settleWeeklyUI(tester);
      await tester.tap(find.text('Mon').first);
      await settleWeeklyUI(tester);
      expect(tester.widget<Text>(find.text(name)).maxLines, 2);
      expect(h.workspace.snapshot.weeklyItems.single.name, name);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets(
      '$platform insertion line covers stationary rows but not feedback',
      (tester) async {
        final (h, _, _) = await setup(
          tester,
          const WeeklyPlanScreen(),
          platform: platform,
        );
        final monday = PlanDate.key(PlanDate.start(DateTime.now(), 1));
        await tester.runAsync(
          () => h.workspace.mutate(
            (s) => s.copyWith(
              weeklyItems: [
                for (var i = 0; i < 3; i++)
                  WeeklyItem(id: 'line$i', name: ['Coding', 'GTA', 'ICAI'][i]),
              ],
              weeklyPlacements: [
                for (var i = 0; i < 3; i++)
                  WeeklyPlacement(
                    id: 'line-row$i',
                    itemId: 'line$i',
                    date: monday,
                    position: i,
                  ),
              ],
            ),
          ),
        );
        await settleWeeklyUI(tester);
        final target = tester.getRect(
          find.byKey(const ValueKey('weekly-row:line-row1')),
        );
        final source = tester.getRect(
          find.byKey(const ValueKey('weekly-row:line-row2')),
        );
        final gesture = await tester.startGesture(source.center);
        await tester.pump(const Duration(milliseconds: 600));
        await gesture.moveBy(const Offset(20, 0));
        await tester.pump();
        await gesture.moveTo(Offset(target.center.dx + 40, target.top + 3));
        await tester.pump();
        await gesture.moveBy(const Offset(1, 0));
        await tester.pump();
        final feedback = tester.getRect(
          find.byKey(const ValueKey('weekly-row:line-row2:feedback')),
        );
        final lineY = target.top.ceilToDouble() + 0.5;
        final exposedPoint = Offset(target.left + 18, lineY);
        final coveredPoint = Offset(feedback.center.dx, lineY);
        expect(feedback.contains(exposedPoint), isFalse);
        expect(feedback.contains(coveredPoint), isTrue);
        final layer =
            tester.binding.renderViews.single.debugLayer! as OffsetLayer;
        final pixels = await tester.runAsync(() async {
          final image = await layer.toImage(
            Offset.zero & tester.view.physicalSize,
          );
          try {
            final data = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            return (bytes: data!.buffer.asUint8List(), width: image.width);
          } finally {
            image.dispose();
          }
        });
        Color pixel(Offset point) {
          final offset =
              (point.dy.floor() * pixels!.width + point.dx.floor()) * 4;
          final bytes = pixels.bytes;
          return Color.fromARGB(
            bytes[offset + 3],
            bytes[offset],
            bytes[offset + 1],
            bytes[offset + 2],
          );
        }

        expect(pixel(exposedPoint), AppColors.primary);
        expect(pixel(coveredPoint), AppColors.surface);
        await gesture.cancel();
        await settleWeeklyUI(tester);
        expect(WeeklyData.day(h.workspace.snapshot, monday).map((p) => p.id), [
          'line-row0',
          'line-row1',
          'line-row2',
        ]);
        expect(
          tester.getRect(find.byKey(const ValueKey('weekly-row:line-row2'))),
          source,
        );
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'dense rows have exact tap bounds and retain their gap and feedback geometry',
    (tester) async {
      final (h, _, _) = await setup(tester, const WeeklyPlanScreen());
      final monday = PlanDate.key(PlanDate.start(DateTime.now(), 1));
      await tester.runAsync(
        () => h.workspace.mutate(
          (s) => s.copyWith(
            weeklyItems: [
              for (var i = 0; i < 8; i++)
                WeeklyItem(id: 'dense$i', name: 'Task $i'),
            ],
            weeklyPlacements: [
              for (var i = 0; i < 8; i++)
                WeeklyPlacement(
                  id: 'dense-row$i',
                  itemId: 'dense$i',
                  date: monday,
                  position: i,
                ),
            ],
          ),
        ),
      );
      await settleWeeklyUI(tester);
      Finder row(int i) => find.byKey(ValueKey('weekly-row:dense-row$i'));
      final first = tester.getRect(row(0));
      final second = tester.getRect(row(1));
      final sixth = tester.getRect(row(5));
      final panel = tester.getRect(find.byKey(ValueKey('panel:$monday')));
      expect(first.height, inInclusiveRange(20, 22));
      expect(first.bottom, second.top);
      expect(sixth.bottom, lessThan(panel.bottom));
      for (final (index, point) in [
        (0, Offset(first.center.dx, first.bottom - 1)),
        (1, Offset(second.center.dx, second.top + 1)),
      ]) {
        await tester.tapAt(point);
        await settleWeeklyUI(tester);
        final name = tester.widget<TextFormField>(
          find.byType(TextFormField).first,
        );
        expect(name.controller!.text, 'Task $index');
        await tester.tap(find.text('Cancel'));
        await settleWeeklyUI(tester);
      }
      final gesture = await tester.startGesture(first.center);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(Offset(first.center.dx, panel.top + 15));
      await tester.pump();
      expect(tester.getRect(row(1)), second);
      await gesture.moveTo(const Offset(250, 80));
      await tester.pump();
      final feedback = find.byKey(
        const ValueKey('weekly-row:dense-row0:feedback'),
      );
      expect(tester.getSize(feedback), first.size);
      expect(tester.getRect(row(1)), second);
      final sourceOpacity = find.ancestor(
        of: row(0),
        matching: find.byType(Opacity),
      );
      expect(
        sourceOpacity.evaluate().any((e) => (e.widget as Opacity).opacity == 0),
        isTrue,
      );
      await gesture.up();
      await settleWeeklyUI(tester);
      expect(feedback, findsNothing);
      expect(tester.getRect(row(0)), first);
      expect(
        sourceOpacity.evaluate().every(
          (e) => (e.widget as Opacity).opacity == 1,
        ),
        isTrue,
      );
      expect(
        h.workspace.snapshot.weeklyPlacements.every((p) => p.date == monday),
        isTrue,
      );
      final order = WeeklyData.day(
        h.workspace.snapshot,
        monday,
      ).map((p) => p.id).toList();
      final returned = await tester.startGesture(first.center);
      await tester.pump(const Duration(milliseconds: 600));
      await returned.moveTo(const Offset(250, 80));
      await tester.pump();
      await returned.moveTo(first.center);
      await tester.pump();
      await returned.up();
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(
        WeeklyData.day(h.workspace.snapshot, monday).map((p) => p.id),
        order,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'swipe and arrow transitions both settle within 220 milliseconds',
    (tester) async {
      await setup(tester, const WeeklyPlanScreen());
      final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
      final initial = pages.page!;
      await tester.tap(find.byTooltip('Next week'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(pages.page!, inExclusiveRange(initial, initial + 1));
      await tester.pump(const Duration(milliseconds: 120));
      expect(pages.page, initial + 1);
      final gesture = await tester.startGesture(const Offset(300, 400));
      await gesture.moveBy(const Offset(-30, 0));
      await gesture.moveBy(const Offset(-240, 0));
      await tester.pump();
      final before = pages.page!;
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(pages.page!, inExclusiveRange(before, initial + 2));
      await tester.pump(const Duration(milliseconds: 120));
      expect(pages.page, initial + 2);
      expect(pages.position.isScrollingNotifier.value, isFalse);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a held drag repeats animated weeks both ways and restores a remounted source',
    (tester) async {
      final (h, _, _) = await setup(tester, const WeeklyPlanScreen());
      final monday = PlanDate.key(PlanDate.start(DateTime.now(), 1));
      await tester.runAsync(
        () => WeeklyActions(
          h.workspace,
        ).create(monday, const WeeklyItem(id: 'held', name: 'Held item')),
      );
      await settleWeeklyUI(tester);
      final placement = h.workspace.snapshot.weeklyPlacements.single.id;
      final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
      final initial = pages.page!;
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Held item')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      final actions = find.byKey(const ValueKey('weekly-action-zones'));
      final actionBounds = tester.getRect(actions);
      expect(
        find.ancestor(of: actions, matching: find.byType(PageView)),
        findsNothing,
      );
      await gesture.moveTo(const Offset(382, 410));
      Future<void> frames(
        int count, {
        bool held = true,
        bool overEdge = true,
      }) async {
        for (var i = 0; i < count; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (held) {
            expect(actions, overEdge ? findsNothing : findsOneWidget);
            if (!overEdge) expect(tester.getRect(actions), actionBounds);
          }
        }
      }

      await frames(30);
      await frames(6);
      expect(pages.page!, inExclusiveRange(initial, initial + 1));
      await frames(80);
      expect(pages.page, initial + 3);
      expect(h.workspace.snapshot.weeklyPlacements.single.date, monday);
      await gesture.moveTo(const Offset(10, 410));
      await frames(116);
      expect(pages.page, initial);
      final source = find.byKey(ValueKey('weekly-row:$placement'));
      expect(source, findsOneWidget);
      expect(
        find
            .ancestor(of: source, matching: find.byType(Opacity))
            .evaluate()
            .any((e) => (e.widget as Opacity).opacity == 0),
        isTrue,
      );
      await gesture.moveTo(const Offset(250, 80));
      await frames(50, overEdge: false);
      expect(pages.page, initial);
      await gesture.up();
      await settleWeeklyUI(tester);
      expect(
        find
            .ancestor(of: source, matching: find.byType(Opacity))
            .evaluate()
            .every((e) => (e.widget as Opacity).opacity == 1),
        isTrue,
      );
      await frames(100, held: false);
      expect(actions, findsNothing);
      expect(pages.page, initial);
      expect(h.workspace.snapshot.weeklyPlacements.single.date, monday);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'neighboring weeks track the finger continuously through reversal, cancellation and release',
    (tester) async {
      final (h, _, _) = await setup(tester, const WeeklyPlanScreen());
      final monday = PlanDate.start(DateTime.now(), 1);
      await tester.runAsync(() async {
        await WeeklyActions(h.workspace).create(
          PlanDate.key(monday),
          const WeeklyItem(id: 'current', name: 'Current week item'),
        );
        await WeeklyActions(h.workspace).create(
          PlanDate.key(PlanDate.add(monday, 7)),
          const WeeklyItem(id: 'following', name: 'Following week item'),
        );
      });
      await settleWeeklyUI(tester);
      Finder week(int offset) => find.byKey(
        ValueKey(
          'weekly-week:${PlanDate.key(PlanDate.add(monday, offset * 7))}',
        ),
      );
      final viewport = tester.getRect(
        find.byKey(const ValueKey('weekly-week-pager')),
      );
      final gesture = await tester.startGesture(const Offset(300, 400));
      await gesture.moveBy(const Offset(-30, 0));
      await gesture.moveBy(const Offset(-80, 0));
      await tester.pump();
      expect(find.text('Current week item'), findsOneWidget);
      expect(find.text('Following week item'), findsOneWidget);
      final firstPosition = tester.getRect(week(1));
      expect(
        firstPosition.left,
        inExclusiveRange(viewport.left, viewport.right),
      );
      expect(tester.getRect(week(0)).right, closeTo(firstPosition.left, .01));
      await gesture.moveBy(const Offset(-40, 0));
      await tester.pump();
      expect(
        tester.getRect(week(1)).left,
        closeTo(firstPosition.left - 40, .01),
      );
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      expect(tester.getRect(week(1)).left, closeTo(firstPosition.left, .01));
      await gesture.moveBy(const Offset(-160, 0));
      await tester.pump();
      await gesture.cancel();
      await settleWeeklyUI(tester);
      expect(tester.getRect(week(0)).left, viewport.left);

      final release = await tester.startGesture(const Offset(300, 400));
      await release.moveBy(const Offset(-30, 0));
      await release.moveBy(const Offset(-260, 0));
      await tester.pump();
      final beforeRelease = tester.getRect(week(1)).left;
      expect(beforeRelease, inExclusiveRange(viewport.left, viewport.right));
      await release.up();
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(week(1)).left, lessThanOrEqualTo(beforeRelease));
      expect(
        tester.getRect(week(0)).right,
        closeTo(tester.getRect(week(1)).left, .01),
      );
      await settleWeeklyUI(tester);
      expect(tester.getRect(week(1)).left, viewport.left);
      await tester.tap(find.byTooltip('Previous week'));
      await tester.tap(find.byTooltip('Next week'));
      await settleWeeklyUI(tester);
      expect(tester.getRect(week(1)).left, viewport.left);
      await tester.tap(find.byTooltip('Next week'));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.tap(find.text('Today'));
      await settleWeeklyUI(tester);
      expect(tester.getRect(week(0)).left, viewport.left);
      expect(h.workspace.snapshot.weeklyPlacements.map((p) => p.date), [
        PlanDate.key(monday),
        PlanDate.key(PlanDate.add(monday, 7)),
      ]);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('week navigation respects reduced motion', (tester) async {
    await setup(tester, const WeeklyPlanScreen(), reducedMotion: true);
    final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
    final original = pages.page!;
    final gesture = await tester.startGesture(const Offset(300, 400));
    await gesture.moveBy(const Offset(-30, 0));
    await gesture.moveBy(const Offset(-100, 0));
    await tester.pump();
    expect(pages.page, original);
    await gesture.up();
    await settleWeeklyUI(tester);
    expect(pages.page, original + 1);
    await tester.tap(find.byTooltip('Next week'));
    await tester.pump();
    expect(pages.page, original + 2);
    expect(pages.position.isScrollingNotifier.value, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'Alt+Left and Alt+Right change the week even without weekly focus',
    (tester) async {
      await setup(
        tester,
        const WeeklyPlanScreen(),
        size: const Size(1400, 900),
        platform: TargetPlatform.windows,
      );
      expect(find.text('Today'), findsNothing);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await settleWeeklyUI(tester);
      expect(find.text('Today'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await settleWeeklyUI(tester);
      expect(find.text('Today'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Today from an expanded day keeps the same weekday in the current week',
    (tester) async {
      await setup(tester, const WeeklyPlanScreen());
      final monday = PlanDate.start(DateTime.now(), 1);
      await tester.tap(find.byTooltip('Next week'));
      await settleWeeklyUI(tester);
      await tester.tap(find.text('Mon').first);
      await settleWeeklyUI(tester);
      expect(find.byTooltip('Back to week'), findsOneWidget);
      expect(find.byKey(const ValueKey('weekly-today')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('weekly-today')));
      await settleWeeklyUI(tester);
      expect(find.byKey(const ValueKey('weekly-today')), findsNothing);
      expect(find.byTooltip('Back to week'), findsOneWidget);
      expect(
        find.byKey(ValueKey('weekly-expanded-day:${PlanDate.key(monday)}')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'paging an expanded day keeps its weekday and Back keeps the new week',
    (tester) async {
      await setup(tester, const WeeklyPlanScreen());
      final monday = PlanDate.start(DateTime.now(), 1);
      await tester.tap(find.text('Mon').first);
      await settleWeeklyUI(tester);
      await tester.timedDragFrom(
        const Offset(300, 450),
        const Offset(-280, 0),
        const Duration(milliseconds: 350),
      );
      await settleWeeklyUI(tester);
      final nextMonday = PlanDate.key(PlanDate.add(monday, 7));
      expect(find.byTooltip('Back to week'), findsOneWidget);
      expect(
        find.byKey(ValueKey('weekly-day-header:$nextMonday')),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await settleWeeklyUI(tester);
      expect(find.byTooltip('Back to week'), findsNothing);
      expect(
        find.byKey(ValueKey('weekly-day-header:$nextMonday')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('each week retains its own vertical position while paging', (
    tester,
  ) async {
    await setup(
      tester,
      const WeeklyPlanScreen(),
      size: const Size(360, 740),
      scale: 1.8,
    );
    Finder gridScroll() => find
        .descendant(
          of: find.byType(GridView).first,
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.drag(gridScroll(), const Offset(0, -350));
    await settleWeeklyUI(tester);
    final original = tester
        .state<ScrollableState>(gridScroll())
        .position
        .pixels;
    expect(original, greaterThan(200));
    await tester.timedDragFrom(
      const Offset(300, 450),
      const Offset(-280, 0),
      const Duration(milliseconds: 350),
    );
    await settleWeeklyUI(tester);
    expect(tester.state<ScrollableState>(gridScroll()).position.pixels, 0);
    await tester.timedDragFrom(
      const Offset(60, 450),
      const Offset(280, 0),
      const Duration(milliseconds: 350),
    );
    await settleWeeklyUI(tester);
    expect(
      tester.state<ScrollableState>(gridScroll()).position.pixels,
      original,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'held weeks share target alignment and restore their own scroll on cancel',
    (tester) async {
      final (h, _, _) = await setup(
        tester,
        const WeeklyPlanScreen(),
        size: const Size(392, 500),
      );
      final monday = PlanDate.start(DateTime.now(), 1);
      final next = PlanDate.add(monday, 7);
      await tester.runAsync(
        () => WeeklyActions(h.workspace).create(
          PlanDate.key(monday),
          const WeeklyItem(id: 'scroll-drag', name: 'Scroll drag'),
        ),
      );
      await settleWeeklyUI(tester);
      Finder grid(DateTime week) => find.descendant(
        of: find.byKey(ValueKey('weekly-week:${PlanDate.key(week)}')),
        matching: find.byType(GridView),
      );
      await tester.tap(find.byTooltip('Next week'));
      await settleWeeklyUI(tester);
      tester.widget<GridView>(grid(next)).controller!.jumpTo(90);
      await tester.pump();
      await tester.tap(find.byTooltip('Previous week'));
      await settleWeeklyUI(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Scroll drag')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      final bounds = tester.getRect(
        find.byKey(const ValueKey('weekly-action-zones')),
      );
      await gesture.moveTo(const Offset(382, 250));
      for (var frame = 0; frame < 45; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(find.byKey(const ValueKey('weekly-action-zones')), findsNothing);
      }
      await gesture.moveTo(const Offset(250, 250));
      await tester.pump();
      expect(
        tester.getRect(find.byKey(const ValueKey('weekly-action-zones'))),
        bounds,
      );
      expect(tester.widget<GridView>(grid(next)).controller!.offset, 0);
      await gesture.cancel();
      await settleWeeklyUI(tester);
      expect(find.byKey(const ValueKey('weekly-action-zones')), findsNothing);
      expect(tester.widget<GridView>(grid(next)).controller!.offset, 90);
      expect(
        h.workspace.snapshot.weeklyPlacements.single.date,
        PlanDate.key(monday),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('the first partial week retains a valid stored anchor', (
    tester,
  ) async {
    final (h, _, views) = await setup(tester, const WeeklyPlanScreen());
    await tester.runAsync(
      () => h.workspace.mutate(
        (data) => data.copyWith(
          weeklyPreferences: data.weeklyPreferences.copyWith(firstWeekday: 7),
        ),
      ),
    );
    await settleWeeklyUI(tester);
    tester.widget<PageView>(find.byType(PageView)).controller!.jumpToPage(1);
    await settleWeeklyUI(tester);
    await tester.timedDragFrom(
      const Offset(60, 400),
      const Offset(280, 0),
      const Duration(milliseconds: 350),
    );
    await settleWeeklyUI(tester);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(settleAsync);
    final saved = await tester.runAsync(() => views.read('A'));
    expect(PlanDate.parse(saved!['anchor'] as String).year, 1900);
    expect(
      find.byKey(const ValueKey('weekly-day-header:1900-01-01')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a dense expanded day remains reachable with large phone text', (
    tester,
  ) async {
    final (h, _, _) = await setup(
      tester,
      const WeeklyPlanScreen(),
      size: const Size(360, 740),
      scale: 1.8,
    );
    final monday = PlanDate.key(PlanDate.start(DateTime.now(), 1));
    String label(int index) =>
        index == 0 ? 'Short' : 'Dense item $index with a long title that wraps';
    await tester.runAsync(
      () => h.workspace.mutate(
        (s) => s.copyWith(
          weeklyItems: [
            for (var index = 0; index < 40; index++)
              WeeklyItem(id: 'dense$index', name: label(index)),
          ],
          weeklyPlacements: [
            for (var index = 0; index < 40; index++)
              WeeklyPlacement(
                id: 'row$index',
                itemId: 'dense$index',
                date: monday,
                position: index,
              ),
          ],
        ),
      ),
    );
    await settleWeeklyUI(tester);
    final shortRow = find
        .ancestor(of: find.text('Short'), matching: find.byType(InkWell))
        .first;
    expect(tester.getSize(shortRow).height, inInclusiveRange(30, 42));
    await tester.tap(find.text('Mon').first);
    await settleWeeklyUI(tester);
    await tester.scrollUntilVisible(
      find.text(label(39)),
      250,
      scrollable: find
          .descendant(
            of: find.byKey(ValueKey('panel:$monday')),
            matching: find.byType(Scrollable),
          )
          .last,
      maxScrolls: 100,
    );
    await settleWeeklyUI(tester);
    expect(find.text(label(39)), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(h.workspace.snapshot.weeklyPlacements.last.position, 39);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'the minimal editor saves its own draft and omits relocated actions',
    (tester) async {
      final (h, _, _) = await setup(
        tester,
        const WeeklyPlanScreen(),
        size: const Size(1000, 1000),
        platform: TargetPlatform.windows,
      );
      final monday = PlanDate.key(PlanDate.start(DateTime.now(), 1));
      await tester.runAsync(() async {
        await h.workspace.mutate(
          (s) => s.copyWith(
            tasks: [
              Task.create(
                id: 'source',
                name: 'Board source',
                boardId: 'default-board',
                deadline: DateTime(2030, 1, 1),
                type: TaskType.unassigned,
                priority: TaskPriority.medium,
              ),
            ],
          ),
        );
        await WeeklyActions(h.workspace).schedule('source', monday);
      });
      await settleWeeklyUI(tester);
      await tester.tap(find.text('Board source'));
      await settleWeeklyUI(tester);
      await tester.enterText(find.byType(TextFormField).first, 'Mini draft');
      await settleWeeklyUI(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).style!.color,
        Colors.black,
      );
      expect(find.text('Default color (from board)'), findsOneWidget);
      expect(
        (tester
                    .widget<Container>(
                      find.byKey(const ValueKey('weekly-default-color-swatch')),
                    )
                    .decoration!
                as BoxDecoration)
            .color,
        Color(
          h.workspace.snapshot.boards
              .firstWhere((b) => b.id == 'default-board')
              .color,
        ),
      );
      await tester.tap(find.byTooltip('Color 1'));
      await settleWeeklyUI(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).style!.color,
        Colors.black,
      );
      for (final label in [
        'Add to board',
        'Copy',
        'Move to date',
        'Remove from plan',
      ]) {
        expect(find.text(label), findsNothing);
      }
      await tester.tap(find.text('Edit board task'));
      await settleWeeklyUI(tester);
      expect(find.text('Edit Task'), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).last)
            .controller,
        isNotNull,
      );
      expect(find.text('Mini draft'), findsWidgets);
      await tester.tap(find.text('Cancel').last);
      await settleWeeklyUI(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        'Mini draft',
      );
      expect(h.workspace.snapshot.tasks.single.name, 'Board source');
      await tester.tap(find.text('Save changes'));
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(h.workspace.snapshot.tasks.single.name, 'Mini draft');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Add to board prefills the chosen board form and converts the whole group once',
    (tester) async {
      final (h, boards, _) = await setup(
        tester,
        const WeeklyPlanScreen(),
        size: const Size(1000, 1100),
        platform: TargetPlatform.windows,
      );
      final monday = PlanDate.key(PlanDate.start(DateTime.now(), 1));
      await tester.runAsync(() async {
        await h.workspace.mutate(
          (s) => s.copyWith(
            boards: [
              ...s.boards,
              Board.create(
                id: 'destination',
                name: 'Destination',
                sortOrder: 1,
              ),
            ],
          ),
        );
        final actions = WeeklyActions(h.workspace);
        await actions.create(
          monday,
          const WeeklyItem(
            id: 'shared',
            name: 'Convert me',
            isCompleted: true,
            description: 'Existing notes',
            priorityIndex: 2,
          ),
        );
        await actions.duplicate(actions.data.weeklyPlacements.single.id, true);
      });
      await settleWeeklyUI(tester);
      await dropWeeklyAction(
        tester,
        find.text('Convert me').first,
        WeeklyDropAction.board,
      );
      expect(
        find.text('Creates one task for all 2 linked appearances.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Destination'));
      await settleWeeklyUI(tester);
      expect(find.text('Create task'), findsOneWidget);
      expect(find.text('23:55'), findsOneWidget);
      expect(find.text('Existing notes'), findsWidgets);
      expect(
        tester
            .widget<TaskFormCompletion>(find.byType(TaskFormCompletion).last)
            .completed,
        isFalse,
      );
      await tester.tap(find.text('Cancel').last);
      await settleWeeklyUI(tester);
      expect(h.workspace.snapshot.tasks, isEmpty);
      expect(h.workspace.snapshot.weeklyItems.single.taskId, isNull);
      await dropWeeklyAction(
        tester,
        find.text('Convert me').first,
        WeeklyDropAction.board,
      );
      await tester.tap(find.text('Destination'));
      await settleWeeklyUI(tester);
      await tester.tap(find.text('Completed').last);
      await settleWeeklyUI(tester);
      await tester.tap(find.text('Create task'));
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(h.workspace.snapshot.tasks.single.boardId, 'destination');
      expect(h.workspace.snapshot.tasks.single.name, 'Convert me');
      expect(h.workspace.snapshot.tasks.single.description, 'Existing notes');
      expect(h.workspace.snapshot.tasks.single.priorityIndex, 2);
      expect(h.workspace.snapshot.tasks.single.isCompleted, isTrue);
      expect(
        h.workspace.snapshot.tasks.single.deadline,
        DateTime.parse('${monday}T23:55:00'),
      );
      expect(
        h.workspace.snapshot.weeklyPlacements.every((p) => p.isCompleted),
        isTrue,
      );
      expect(h.workspace.snapshot.weeklyPlacements.length, 2);
      expect(
        h.workspace.snapshot.weeklyItems.single.taskId,
        h.workspace.snapshot.tasks.single.id,
      );
      expect(boards.currentBoardId, 'default-board');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a phone drag retains its item while changing to the following week',
    (tester) async {
      final (h, _, _) = await setup(tester, const WeeklyPlanScreen());
      final monday = PlanDate.key(PlanDate.start(DateTime.now(), 1));
      await tester.runAsync(
        () => WeeklyActions(h.workspace).create(
          monday,
          const WeeklyItem(id: 'drag', name: 'Drag across weeks'),
        ),
      );
      await settleWeeklyUI(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Drag across weeks')),
      );
      await tester.pump(const Duration(milliseconds: 650));
      await gesture.moveTo(const Offset(382, 410));
      for (var frame = 0; frame < 44; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.moveTo(const Offset(100, 210));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(
        h.workspace.snapshot.weeklyPlacements.single.date,
        PlanDate.key(PlanDate.add(PlanDate.parse(monday), 7)),
      );
      expect(h.workspace.snapshot.weeklyItems.single.name, 'Drag across weeks');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'keyboard reordering changes visible order and retains the planning day',
    (tester) async {
      final (h, _, _) = await setup(
        tester,
        const WeeklyPlanScreen(),
        size: const Size(1400, 900),
        platform: TargetPlatform.windows,
      );
      final monday = PlanDate.key(PlanDate.start(DateTime.now(), 1));
      await tester.runAsync(() async {
        await WeeklyActions(
          h.workspace,
        ).create(monday, const WeeklyItem(id: 'first', name: 'First item'));
        await WeeklyActions(
          h.workspace,
        ).create(monday, const WeeklyItem(id: 'second', name: 'Second item'));
      });
      await settleWeeklyUI(tester);
      Focus.of(tester.element(find.text('Second item'))).requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(
        WeeklyData.day(h.workspace.snapshot, monday).map((p) => p.itemId),
        ['second', 'first'],
      );
      expect(
        h.workspace.snapshot.weeklyPlacements.every((p) => p.date == monday),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final (platform, size, scale) in [
    (TargetPlatform.android, const Size(392, 820), 1.0),
    (TargetPlatform.android, const Size(360, 740), 1.8),
    (TargetPlatform.windows, const Size(1550, 900), 1.0),
    (TargetPlatform.windows, const Size(768, 456), 1.0),
  ]) {
    testWidgets(
      '$platform weekly view is readable at $size and text scale $scale',
      (tester) async {
        await setup(
          tester,
          const WeeklyPlanScreen(),
          size: size,
          platform: platform,
          scale: scale,
        );
        expect(find.byTooltip('Next week'), findsOneWidget);
        expect(find.text('Today'), findsNothing);
        expect(find.text('Add item'), findsNothing);
        final navigation = find.byKey(const ValueKey('weekly-week-navigation'));
        final initialWidth = tester.getSize(navigation).width;
        expect(tester.getCenter(navigation).dx, size.width / 2);
        for (var index = 0; index < 7; index++) {
          final date = PlanDate.key(
            PlanDate.add(PlanDate.start(DateTime.now(), 1), index),
          );
          final header = find.byKey(ValueKey('weekly-day-header:$date'));
          if (header.evaluate().isEmpty) {
            await tester.scrollUntilVisible(
              header,
              160,
              scrollable: find
                  .descendant(
                    of: find.byType(GridView).first,
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
          }
          expect(
            tester
                .widget<Material>(
                  find
                      .descendant(of: header, matching: find.byType(Material))
                      .first,
                )
                .color,
            AppColors.primaryLight,
          );
          if (scale == 1) {
            expect(
              tester.getSize(header).height,
              lessThanOrEqualTo(36),
              reason: date,
            );
          }
        }
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Next week'));
        await settleWeeklyUI(tester);
        final today = tester.getRect(
          find.byKey(const ValueKey('weekly-today')),
        );
        expect(today.right, lessThan(tester.getRect(navigation).left));
        expect(today.center.dy, closeTo(tester.getCenter(navigation).dy, .5));
        expect(tester.getSize(navigation).width, initialWidth);
        final previousArrowX = tester
            .getCenter(find.byTooltip('Previous week'))
            .dx;
        final nextArrowX = tester.getCenter(find.byTooltip('Next week')).dx;
        await tester.tap(find.byTooltip('Next week'));
        await settleWeeklyUI(tester);
        expect(
          tester.getCenter(find.byTooltip('Previous week')).dx,
          previousArrowX,
        );
        expect(tester.getCenter(find.byTooltip('Next week')).dx, nextArrowX);
        expect(find.text('Add item'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Today'));
        await settleWeeklyUI(tester);
        expect(find.text('Today'), findsNothing);
        expect(tester.getCenter(navigation).dx, size.width / 2);
        expect(tester.getSize(navigation).width, initialWidth);
        await tester.tap(find.byTooltip('Previous week'));
        await settleWeeklyUI(tester);
        expect(
          tester.getRect(find.byKey(const ValueKey('weekly-today'))).left,
          greaterThan(tester.getRect(navigation).right),
        );
        expect(tester.getSize(navigation).width, initialWidth);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'standalone creation and editing preserve manual completion and do not invent deadlines',
    (tester) async {
      final (h, _, _) = await setup(
        tester,
        const WeeklyPlanScreen(),
        size: const Size(900, 1000),
        platform: TargetPlatform.windows,
      );
      final date = PlanDate.key(PlanDate.start(DateTime.now(), 1));
      final add = find.byTooltip(RegExp('Add to ')).first;
      await tester.tap(add);
      await settleWeeklyUI(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).autofocus,
        isTrue,
      );
      await tester.enterText(
        find.byType(TextFormField).first,
        'A planned item',
      );
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'Its description',
      );
      await tester.tap(find.text('Create item'));
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(h.workspace.snapshot.weeklyItems.single.name, 'A planned item');
      expect(h.workspace.snapshot.tasks, isEmpty);
      expect(h.workspace.snapshot.weeklyPlacements.single.date, date);
      await tester.tap(find.text('A planned item'));
      await settleWeeklyUI(tester);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).autofocus,
        isFalse,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save changes'),
            )
            .onPressed,
        isNull,
      );
      await tester.ensureVisible(find.text('Completed'));
      await tester.tap(find.text('Completed'));
      await settleWeeklyUI(tester);
      await tester.tap(find.text('Save changes'));
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(h.workspace.snapshot.weeklyPlacements.single.isCompleted, isTrue);
      expect(h.workspace.snapshot.weeklyPlacements.single.position, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'day focus unwinds with Back repeatedly and does not lose the week',
    (tester) async {
      await setup(tester, const WeeklyPlanScreen());
      for (var attempt = 0; attempt < 2; attempt++) {
        await tester.tap(find.text('Mon').first);
        await settleWeeklyUI(tester);
        expect(find.byTooltip('Back to week'), findsOneWidget);
        await tester.binding.handlePopRoute();
        await settleWeeklyUI(tester);
        expect(find.byTooltip('Back to week'), findsNothing);
        expect(find.text('Mon'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'settings omit the retired default and preserve existing item priorities',
    (tester) async {
      final (h, _, _) = await setup(
        tester,
        const SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: WeeklySettingsPage(),
          ),
        ),
        size: const Size(500, 1000),
        platform: TargetPlatform.windows,
      );
      final actions = WeeklyActions(h.workspace);
      await tester.runAsync(
        () => actions.create(
          '2026-12-11',
          const WeeklyItem(id: 'i', name: 'Keep', priorityIndex: 2),
        ),
      );
      await settleWeeklyUI(tester);
      expect(find.text('Week starts on'), findsOneWidget);
      expect(find.text('Highlight days'), findsNothing);
      expect(find.text('Show completed items'), findsOneWidget);
      expect(find.text('Show week numbers'), findsOneWidget);
      expect(find.text('Default item priority'), findsNothing);
      expect(find.text('On opening Weekly Plan'), findsOneWidget);
      await tester.tap(find.byType(Switch).first);
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(h.workspace.snapshot.weeklyPreferences.showCompleted, isFalse);
      expect(h.workspace.snapshot.weeklyPlacements.single.date, '2026-12-11');
      expect(h.workspace.snapshot.weeklyItems.single.priorityIndex, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Enter submits a valid new item with focus outside its text fields',
    (tester) async {
      final date = PlanDate.key(DateTime.now());
      final (h, _, _) = await setup(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => WeeklyItemDialog(date: date),
            ),
            child: const Text('Open'),
          ),
        ),
        size: const Size(700, 1000),
        platform: TargetPlatform.windows,
      );
      await tester.tap(find.text('Open'));
      await settleWeeklyUI(tester);
      await tester.enterText(find.byType(TextFormField).first, 'Keyboard item');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.runAsync(settleAsync);
      await settleWeeklyUI(tester);
      expect(h.workspace.snapshot.weeklyItems.single.name, 'Keyboard item');
      expect(find.text('New planned item'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
