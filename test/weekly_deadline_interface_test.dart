import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
import 'package:microplanner/features/weekly_plan/presentation/weekly_drop_cue.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_day_header.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_plan_screen.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_view_control.dart';
import 'support/fakes.dart';
import 'support/weekly_pump.dart';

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
  double textScale = 1,
  bool reducedMotion = false,
  double bodyLetterSpacing = 0,
}) async {
  final date = PlanDate.add(PlanDate.start(DateTime.now(), 1), weekOffset * 7);
  final key = PlanDate.key(date);
  Task task(String id, int hour, bool complete) => Task.create(
    id: id.replaceAll(' ', '-'),
    name: id,
    boardId: 'default-board',
    deadline: DateTime(date.year, date.month, date.day, hour),
    type: TaskType.unassigned,
    priority: hour == 9
        ? TaskPriority.low
        : hour == 12
        ? TaskPriority.medium
        : TaskPriority.high,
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
        builder: (context, child) => RepaintBoundary(
          key: const ValueKey('weekly-test-frame'),
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              disableAnimations: reducedMotion,
            ),
            child: child!,
          ),
        ),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('en', 'GB')],
        theme: ThemeData(
          platform: platform,
          colorScheme: AppTheme.lightColorScheme,
          useMaterial3: true,
          textTheme: TextTheme(
            bodyMedium: TextStyle(letterSpacing: bodyLetterSpacing),
          ),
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
  await settleWeeklyUI(tester);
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
  await settleWeeklyUI(tester);
}

Future<(int, ByteData, Offset)> captureWeeklyFrame(WidgetTester tester) async {
  final finder = find.byKey(const ValueKey('weekly-test-frame'));
  final boundary = tester.renderObject<RenderRepaintBoundary>(finder);
  final image = (await tester.runAsync(() => boundary.toImage(pixelRatio: 1)))!;
  final bytes = (await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  ))!;
  final width = image.width;
  image.dispose();
  return (width, bytes, tester.getTopLeft(finder));
}

Color framePixel((int, ByteData, Offset) frame, Offset point) {
  final local = point - frame.$3;
  final index = (local.dy.floor() * frame.$1 + local.dx.floor()) * 4;
  return Color.fromARGB(
    frame.$2.getUint8(index + 3),
    frame.$2.getUint8(index),
    frame.$2.getUint8(index + 1),
    frame.$2.getUint8(index + 2),
  );
}

void main() {
  for (final expanded in [false, true]) {
    testWidgets(
      '${expanded ? "day tabs" : "day view target"} pulse follows the visible surface, leaving touch padding clear',
      (tester) async {
        final (_, boards, date) = await showWeek(tester);
        if (expanded) {
          await tester.tap(find.byKey(ValueKey('weekly-day-header:$date')));
          await settleWeeklyUI(tester);
        }
        final targets = expanded
            ? [
                for (var index = 0; index < 2; index++)
                  find.byKey(
                    ValueKey(
                      'weekly-day-tab:${PlanDate.key(PlanDate.add(PlanDate.parse(date), index))}',
                    ),
                  ),
              ]
            : [find.byKey(const ValueKey('weekly-view-control'))];
        final bounds = [for (final target in targets) tester.getRect(target)];
        final before = await captureWeeklyFrame(tester);
        boards.weeklyDisplay.beginDrag(
          expanded
              ? const PlannedDrag('appearance')
              : DayDrag(date, WeeklyDisplay.plan),
        );
        await tester.pump();
        for (final elapsed in [200, 400, 400]) {
          await tester.pump(Duration(milliseconds: elapsed));
          final after = await captureWeeklyFrame(tester);
          for (var index = 0; index < targets.length; index++) {
            final target = targets[index];
            final material = find
                .descendant(of: target, matching: find.byType(Material))
                .last;
            final surface = tester.getRect(material);
            expect(tester.getRect(target), bounds[index]);
            expect(surface.height, lessThanOrEqualTo(bounds[index].height));
            // A border around the larger touch box used to paint these rows.
            for (
              var y = bounds[index].top.floor() - 2;
              y < bounds[index].bottom.ceil() + 2;
              y++
            ) {
              // Fractional physical edges may antialias into the adjacent pixel.
              if (y + .5 >= surface.top - 1 && y + .5 < surface.bottom + 1) {
                continue;
              }
              final point = Offset(surface.center.dx, y + .5);
              expect(
                framePixel(after, point),
                framePixel(before, point),
                reason: 'Touch padding must remain unpainted at $point',
              );
            }
          }
        }
        boards.weeklyDisplay.endDrag();
        await settleWeeklyUI(tester);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('action pulse has one perimeter with no underlying gray border', (
    tester,
  ) async {
    final (_, boards, _) = await showWeek(tester);
    boards.weeklyDisplay.beginDrag(const PlannedDrag('appearance'));
    await tester.pump();
    final action = find.byKey(const ValueKey('weekly-drop:remove'));
    final bounds = tester.getRect(action);
    for (final elapsed in [100, 400, 600]) {
      await tester.pump(Duration(milliseconds: elapsed));
      final surface = tester.widget<Container>(
        find.descendant(of: action, matching: find.byType(Container)).first,
      );
      final fill = surface.decoration! as BoxDecoration;
      expect(fill.border, isNull);
      final outline =
          (surface.foregroundDecoration! as BoxDecoration).border!.top;
      final expected = Color.alphaBlend(outline.color, fill.color!);
      final frame = await captureWeeklyFrame(tester);
      final actual = framePixel(
        frame,
        Offset(bounds.left.ceil() + .5, bounds.center.dy),
      );
      expect((actual.r - expected.r).abs(), lessThan(.015));
      expect((actual.g - expected.g).abs(), lessThan(.015));
      expect((actual.b - expected.b).abs(), lessThan(.015));
      expect(tester.getRect(action), bounds);
    }
    boards.weeklyDisplay.endDrag();
    await settleWeeklyUI(tester);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets(
      '$platform keeps borderless view controls with platform-specific widths',
      (tester) async {
        final (_, boards, date) = await showWeek(
          tester,
          platform: platform,
          size: platform == TargetPlatform.windows
              ? const Size(1280, 800)
              : const Size(392, 900),
        );
        final control = find.byKey(const ValueKey('weekly-view-control'));
        final width = tester.getSize(control).width;
        if (platform == TargetPlatform.android) {
          final shape = tester
              .widget<TextButton>(control)
              .style!
              .shape!
              .resolve({})!;
          expect(shape.side, BorderSide.none);
        } else {
          expect(
            (tester.widget<Container>(control).decoration! as BoxDecoration)
                .border,
            isNull,
          );
        }
        final widths = <WeeklyDisplay, double>{};
        for (final mode in [
          WeeklyDisplay.plan,
          WeeklyDisplay.deadlines,
          WeeklyDisplay.both,
        ]) {
          if (platform == TargetPlatform.android &&
              mode == WeeklyDisplay.both) {
            continue;
          }
          boards.weeklyDisplay.select(mode);
          await settleWeeklyUI(tester);
          widths[mode] = tester.getSize(control).width;
          if (platform == TargetPlatform.android) {
            expect(tester.getSize(control).width, closeTo(width, .01));
          }
        }
        if (platform == TargetPlatform.windows) {
          expect(
            widths[WeeklyDisplay.plan]!,
            lessThan(widths[WeeklyDisplay.deadlines]!),
          );
          expect(
            widths[WeeklyDisplay.deadlines]!,
            lessThan(widths[WeeklyDisplay.both]!),
          );
        }
        if (platform == TargetPlatform.android) {
          boards.weeklyDisplay.beginDrag(DayDrag(date, WeeklyDisplay.plan));
          await settleWeeklyUI(tester);
          expect(tester.getSize(control).width, closeTo(width, .01));
          boards.weeklyDisplay.endDrag();
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final scale in [1.0, 1.4]) {
    testWidgets(
      'expanded date shares compact equal sections and stable tabs at scale $scale',
      (tester) async {
        final (_, _, date) = await showWeek(tester, textScale: scale);
        await tester.tap(find.byKey(ValueKey('weekly-day-header:$date')));
        await settleWeeklyUI(tester);
        final dates = [
          for (var i = 0; i < 7; i++)
            PlanDate.key(PlanDate.add(PlanDate.parse(date), i)),
        ];
        Rect tab(String day) =>
            tester.getRect(find.byKey(ValueKey('weekly-day-tab:$day')));
        final initial = [for (final day in dates) tab(day)];
        expect(initial[4].top, greaterThan(initial[0].top));
        expect(initial[4].top, initial[5].top);
        expect(initial[5].top, initial[6].top);
        Rect surface(String day) => tester.getRect(
          find
              .descendant(
                of: find.byKey(ValueKey('weekly-day-tab:$day')),
                matching: find.byType(Material),
              )
              .last,
        );
        expect(
          surface(dates[4]).top - surface(dates[0]).bottom,
          closeTo(surface(dates[1]).left - surface(dates[0]).right, .01),
        );
        for (final day in dates.reversed) {
          await tester.tap(find.byKey(ValueKey('weekly-day-tab:$day')));
          await settleWeeklyUI(tester);
          for (var i = 0; i < dates.length; i++) {
            expect(tab(dates[i]), initial[i]);
          }
          final parent = find.byKey(ValueKey('weekly-expanded-day:$day'));
          expect(parent, findsOneWidget);
          expect(
            find.descendant(
              of: parent,
              matching: find.text(
                DateFormat('d MMM').format(PlanDate.parse(day)),
              ),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(of: parent, matching: find.text('Plan')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: parent, matching: find.text('Deadlines')),
            findsOneWidget,
          );
          final plan = tester.getRect(find.byKey(ValueKey('panel:$day')));
          final deadlines = tester.getRect(
            find.byKey(ValueKey('deadline:$day')),
          );
          expect(plan.height, closeTo(deadlines.height, .01));
          expect(deadlines.top - plan.bottom, closeTo(1, .01));
          for (final container in [
            tester.widget<Container>(
              find
                  .descendant(
                    of: find.byKey(ValueKey('panel:$day')),
                    matching: find.byType(Container),
                  )
                  .first,
            ),
            tester.widget<Container>(
              find.byKey(ValueKey('deadline-panel:$day')),
            ),
          ]) {
            final decoration = container.decoration! as BoxDecoration;
            expect(decoration.border, isNull);
            expect(decoration.borderRadius, BorderRadius.zero);
          }
        }
        await tester.tap(find.byTooltip('Next week, same day'));
        await settleWeeklyUI(tester);
        final nextDay = PlanDate.key(PlanDate.add(PlanDate.parse(date), 7));
        expect(
          find.byKey(ValueKey('weekly-expanded-day:$nextDay')),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('Previous week, same day'));
        await settleWeeklyUI(tester);
        expect(
          find.byKey(ValueKey('weekly-expanded-day:$date')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'deadline time and priority columns stay aligned across priorities at scale $scale',
      (tester) async {
        final (_, _, date) = await showWeek(
          tester,
          textScale: scale,
          bodyLetterSpacing: 2,
        );
        await tester.tap(find.byKey(ValueKey('weekly-day-header:$date')));
        await settleWeeklyUI(tester);
        final times = [
          for (final id in ['Early-done', 'Middle', 'Late'])
            tester.getRect(find.byKey(ValueKey('deadline-time:$id'))),
        ];
        final priorities = [
          for (final id in ['Early-done', 'Middle', 'Late'])
            tester.getRect(find.byKey(ValueKey('deadline-priority:$id'))),
        ];
        for (final id in ['Early-done', 'Middle', 'Late']) {
          final time = find.byKey(ValueKey('deadline-time:$id'));
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: time, matching: find.byType(RichText)),
          );
          expect(
            paragraph.getMaxIntrinsicWidth(double.infinity),
            lessThanOrEqualTo(tester.getSize(time).width),
          );
          expect(paragraph.maxLines, 1);
        }
        for (var i = 1; i < 3; i++) {
          expect(times[i].left, times[0].left);
          expect(times[i].right, times[0].right);
          expect(priorities[i].left, priorities[0].left);
          expect(priorities[i].right, priorities[0].right);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final (platform, size, scale) in [
    (TargetPlatform.android, const Size(392, 900), 1.0),
    (TargetPlatform.android, const Size(320, 640), 1.0),
    (TargetPlatform.android, const Size(600, 900), 1.8),
    (TargetPlatform.windows, const Size(768, 456), 1.0),
  ]) {
    testWidgets(
      '$platform expanded actions keep gray hover labels above stationary icons at scale $scale',
      (tester) async {
        final (h, _, date) = await showWeek(
          tester,
          platform: platform,
          size: size,
          textScale: scale,
        );
        await tester.tap(find.byKey(ValueKey('weekly-day-header:$date')));
        await settleWeeklyUI(tester);
        final label = find.byKey(const ValueKey('weekly-drop-label'));
        Future<void> checkHover(
          TestGesture gesture,
          String action,
          String name,
        ) async {
          final target = find.byKey(ValueKey('weekly-drop:$action'));
          final bounds = tester.getRect(target);
          final icon = find.descendant(of: target, matching: find.byType(Icon));
          final iconBounds = tester.getRect(icon);
          expect(label, findsNothing);
          await gesture.moveTo(bounds.center);
          await tester.pump();
          await gesture.moveBy(const Offset(1, 0));
          await tester.pump();
          await tester.pump();
          expect(label, findsOneWidget);
          expect(
            find.descendant(of: label, matching: find.text(name)),
            findsOneWidget,
          );
          expect(tester.widget<Material>(label).color, AppColors.textPrimary);
          expect(
            tester.getRect(label).bottom,
            lessThanOrEqualTo(bounds.top - 8),
          );
          expect(tester.getRect(label).left, greaterThanOrEqualTo(8));
          expect(
            tester.getRect(label).right,
            lessThanOrEqualTo(size.width - 8),
          );
          expect(find.descendant(of: target, matching: label), findsNothing);
          expect(tester.getRect(icon), iconBounds);
          expect(tester.getRect(target), bounds);
          await gesture.moveTo(
            tester.getCenter(find.byKey(ValueKey('weekly-day-tab:$date'))),
          );
          await tester.pump();
          await gesture.moveBy(const Offset(1, 0));
          await tester.pump();
          await tester.pump();
          expect(label, findsNothing);
        }

        var gesture = await hold(
          tester,
          find.byKey(const ValueKey('weekly-row:appearance')),
        );
        await gesture.moveBy(const Offset(20, 0));
        await tester.pump();
        for (final (action, name) in [
          ('complete', 'Mark as completed'),
          ('remove', 'Delete'),
          ('duplicate', 'Copy'),
          ('board', 'Unlink from board'),
        ]) {
          await checkHover(gesture, action, name);
        }
        await gesture.cancel();
        await settleWeeklyUI(tester);
        expect(label, findsNothing);
        for (final (id, name) in [
          ('Late', 'Mark as completed'),
          ('Early-done', 'Mark as incomplete'),
        ]) {
          await tester.ensureVisible(find.byKey(ValueKey('deadline-row:$id')));
          await tester.pump();
          gesture = await hold(
            tester,
            find.byKey(ValueKey('deadline-row:$id')),
          );
          await gesture.moveBy(const Offset(20, 0));
          await tester.pump();
          await checkHover(gesture, 'complete', name);
          await gesture.cancel();
          await settleWeeklyUI(tester);
          expect(label, findsNothing);
        }
        expect(h.server.writes, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final (platform, size) in [
    (TargetPlatform.android, const Size(320, 640)),
    (TargetPlatform.windows, const Size(768, 456)),
  ]) {
    testWidgets(
      '$platform expanded layout fits $size without overlapping actions',
      (tester) async {
        final (_, _, date) = await showWeek(
          tester,
          platform: platform,
          size: size,
        );
        await tester.tap(find.byKey(ValueKey('weekly-day-header:$date')));
        await settleWeeklyUI(tester);
        final gesture = await hold(
          tester,
          find.byKey(const ValueKey('weekly-row:appearance')),
        );
        if (platform == TargetPlatform.windows) {
          await gesture.moveBy(const Offset(30, 0));
          await tester.pump();
        }
        await settleWeeklyUI(tester);
        final tray = tester.getRect(
          find.byKey(const ValueKey('weekly-action-tray')),
        );
        final deadline = tester.getRect(find.byKey(ValueKey('deadline:$date')));
        expect(deadline.bottom, lessThanOrEqualTo(tray.top));
        expect(tester.takeException(), isNull);
        await gesture.cancel();
        await settleWeeklyUI(tester);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'valid destination cues animate in place and respect drag kinds',
    (tester) async {
      final (_, boards, date) = await showWeek(tester, weekOffset: -1);
      final range = find.byKey(const ValueKey('weekly-week-selector'));
      final view = find.byKey(const ValueKey('weekly-view-control'));
      WeeklyDropCue cue(Finder target) => tester.widget<WeeklyDropCue>(
        find.ancestor(of: target, matching: find.byType(WeeklyDropCue)).first,
      );
      BorderSide outline(Finder target) =>
          (tester
                      .widget<DecoratedBox>(
                        find
                            .ancestor(
                              of: target,
                              matching: find.byType(DecoratedBox),
                            )
                            .first,
                      )
                      .decoration
                  as BoxDecoration)
              .border!
              .top;
      boards.weeklyDisplay.beginDrag(const PlannedDrag('appearance'));
      await tester.pump();
      final bounds = tester.getRect(range);
      final before = outline(range).width;
      await tester.pump(const Duration(milliseconds: 150));
      expect(outline(range).width, greaterThan(before));
      expect(tester.getRect(range), bounds);
      expect(cue(range).enabled, isTrue);
      expect(cue(view).enabled, isFalse);
      await tester.pump(const Duration(seconds: 4));
      final late = outline(range).width;
      await tester.pump(const Duration(milliseconds: 150));
      expect(outline(range).width, isNot(closeTo(late, .01)));
      expect(tester.binding.hasScheduledFrame, isTrue);
      expect(tester.getRect(range), bounds);
      boards.weeklyDisplay.endDrag();
      boards.weeklyDisplay.beginDrag(DayDrag(date, WeeklyDisplay.plan));
      await tester.pump();
      expect(cue(range).enabled, isFalse);
      expect(cue(view).enabled, isTrue);
      boards.weeklyDisplay.endDrag();
      boards.weeklyDisplay.beginDrag(const DeadlineDrag('Late'));
      await tester.pump();
      expect(cue(range).enabled, isFalse);
      expect(cue(view).enabled, isFalse);
      expect(find.byKey(const ValueKey('weekly-edge:-1')), findsNothing);
      expect(
        find.byKey(const ValueKey('weekly-drop:complete')),
        findsOneWidget,
      );
      boards.weeklyDisplay.endDrag();
      await settleWeeklyUI(tester);
      expect(
        find
            .byType(WeeklyDropCue)
            .evaluate()
            .map((e) => e.widget as WeeklyDropCue)
            .where((w) => w.enabled),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final face in [WeeklyDisplay.plan, WeeklyDisplay.deadlines]) {
    testWidgets('both day destinations pulse toward white from $face', (
      tester,
    ) async {
      final (_, boards, date) = await showWeek(tester);
      boards.weeklyDisplay.beginDrag(DayDrag(date, face));
      await tester.pump();
      final purple = face == WeeklyDisplay.plan;
      final target = find.byKey(const ValueKey('weekly-view-control'));
      final bounds = tester.getRect(target);
      TextButton button() => tester.widget<TextButton>(target);
      BorderSide border() => button().style!.side!.resolve({})!;
      final fill = button().style!.backgroundColor!.resolve({
        WidgetState.disabled,
      });
      final before = border();
      expect(
        find.text(purple ? "Day's Deadlines" : "Day's Plan"),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 300));
      final middle = border().color;
      await tester.pump(const Duration(milliseconds: 300));
      final peak = border();
      expect(peak.color, Colors.white);
      expect(
        middle.computeLuminance(),
        greaterThan(before.color.computeLuminance()),
      );
      expect(
        middle.computeLuminance(),
        lessThan(peak.color.computeLuminance()),
      );
      expect(peak.width, greaterThan(before.width));
      expect(
        button().style!.backgroundColor!.resolve({WidgetState.disabled}),
        fill,
      );
      expect(tester.getRect(target), bounds);
      await tester.pump(const Duration(milliseconds: 600));
      expect(border(), before);
      boards.weeklyDisplay.endDrag();
      boards.weeklyDisplay.beginDrag(const PlannedDrag('appearance'));
      await tester.pump();
      expect(
        find
            .byType(WeeklyDropCue)
            .evaluate()
            .map((e) => e.widget as WeeklyDropCue)
            .where((cue) => cue.peakColor != null),
        isEmpty,
      );
      boards.weeklyDisplay.endDrag();
      await settleWeeklyUI(tester);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('reduced motion keeps valid destination outlines stationary', (
    tester,
  ) async {
    final (_, boards, date) = await showWeek(tester, reducedMotion: true);
    boards.weeklyDisplay.beginDrag(const PlannedDrag('appearance'));
    await settleWeeklyUI(tester);
    final range = find.byKey(const ValueKey('weekly-week-selector'));
    BorderSide border() =>
        (tester
                    .widget<DecoratedBox>(
                      find
                          .ancestor(
                            of: range,
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration)
            .border!
            .top;
    final before = border();
    final bounds = tester.getRect(range);
    await tester.pump(const Duration(seconds: 4));
    expect(border(), before);
    expect(tester.getRect(range), bounds);
    expect(tester.binding.hasScheduledFrame, isFalse);
    boards.weeklyDisplay.endDrag();
    for (final face in [WeeklyDisplay.plan, WeeklyDisplay.deadlines]) {
      boards.weeklyDisplay.beginDrag(DayDrag(date, face));
      await settleWeeklyUI(tester);
      final target = find.byKey(const ValueKey('weekly-view-control'));
      BorderSide dayBorder() =>
          tester.widget<TextButton>(target).style!.side!.resolve({})!;
      final dayBefore = dayBorder();
      await tester.pump(const Duration(seconds: 4));
      expect(dayBorder(), dayBefore);
      expect(dayBorder().color, isNot(Colors.white));
      expect(tester.binding.hasScheduledFrame, isFalse);
      boards.weeklyDisplay.endDrag();
    }
    await settleWeeklyUI(tester);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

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
        expect(material.color, AppColors.primaryLight);
        if (platform == TargetPlatform.android) {
          boards.weeklyDisplay.select(WeeklyDisplay.deadlines);
          await settleWeeklyUI(tester);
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
        await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
      expect(find.byType(EditTaskDialog), findsOneWidget);
      expect(
        tester.widget<EditTaskDialog>(find.byType(EditTaskDialog)).task.id,
        'Late',
      );
      await tester.tap(find.text('Cancel'));
      await settleWeeklyUI(tester);
      expect(h.server.writes, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'deadline pickup has one action, rejects navigation, and preserves daily history on reopen',
    (tester) async {
      final (h, boards, date) = await showWeek(tester, weekOffset: -1);
      boards.weeklyDisplay.select(WeeklyDisplay.deadlines);
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
      final gesture = await hold(
        tester,
        find.byKey(const ValueKey('weekly-row:appearance')),
      );
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
      final gesture = await hold(
        tester,
        find.byKey(const ValueKey('weekly-row:appearance')),
      );
      await settleWeeklyUI(tester);
      await gesture.cancel();
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
      await tester.tap(find.byKey(ValueKey('deadline-day-header:$date')));
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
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
    await settleWeeklyUI(tester);
    expect(
      tester
          .widgetList<CheckedPopupMenuItem<WeeklyDisplay>>(
            find.byType(CheckedPopupMenuItem<WeeklyDisplay>),
          )
          .map((item) => item.value),
      [WeeklyDisplay.both, WeeklyDisplay.plan, WeeklyDisplay.deadlines],
    );
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<WeeklyDisplay>, 'Deadline View'),
    );
    await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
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
      await settleWeeklyUI(tester);
      expect(late, findsNothing);
      expect(find.byKey(const ValueKey('deadline-row:Middle')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
