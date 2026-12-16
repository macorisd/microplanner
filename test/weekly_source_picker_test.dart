import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:microplanner/features/boards/data/models/board.dart';
import 'package:microplanner/features/tasks/data/models/task.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_task_order.dart';
import 'package:microplanner/features/weekly_plan/presentation/weekly_dialogs.dart';
import 'support/fakes.dart';
import 'weekly_interface_test.dart' show setup;

Task task(
  String id,
  DateTime deadline, {
  bool completed = false,
  int priority = 1,
  DateTime? created,
  String board = 'default-board',
}) => Task(
  id: id.replaceAll(' ', '-'),
  name: id,
  deadline: deadline,
  isCompleted: completed,
  priorityIndex: priority,
  typeIndex: 0,
  subject: '',
  createdAt: created ?? DateTime(2026, 1, 1),
  boardId: board,
);

void main() {
  test('calendar-day deadline groups precede priority and creation', () {
    final now = DateTime(2026, 12, 16, 10);
    final tasks = [
      task('past-old', DateTime(2026, 12, 12), completed: true),
      task('future-far', DateTime(2026, 12, 20), completed: true),
      task('past-recent', DateTime(2026, 12, 15), completed: true),
      task('today-evening', DateTime(2026, 12, 16, 18), completed: true),
      task('future-near', DateTime(2026, 12, 17), completed: true),
      task('today-morning', DateTime(2026, 12, 16, 9), completed: true),
      task('open-future', DateTime(2026, 12, 30), priority: 2),
      task('open-overdue', DateTime(2026, 12, 1), priority: 0),
      task('open-today', DateTime(2026, 12, 16)),
    ];
    expect(orderedWeeklyTasks(tasks, now).map((t) => t.id), [
      'open-overdue',
      'open-today',
      'open-future',
      'today-morning',
      'today-evening',
      'future-near',
      'future-far',
      'past-recent',
      'past-old',
    ]);
    expect(tasks.first.id, 'past-old'); // Sorting must not mutate source order.
  });

  test('equal full deadlines use higher priority then oldest creation', () {
    final deadline = DateTime(2026, 12, 12, 12);
    for (final completed in [false, true]) {
      final values = [
        task('low-old', deadline, priority: 0, completed: completed),
        task(
          'high-new',
          deadline,
          priority: 2,
          completed: completed,
          created: DateTime(2026, 2),
        ),
        task('high-old', deadline, priority: 2, completed: completed),
        task(
          'earlier-time',
          deadline.subtract(const Duration(hours: 1)),
          priority: 0,
          completed: completed,
        ),
      ];
      expect(
        orderedWeeklyTasks(values, DateTime(2026, 12, 16)).map((t) => t.id),
        completed
            ? ['high-old', 'high-new', 'low-old', 'earlier-time']
            : ['earlier-time', 'high-old', 'high-new', 'low-old'],
      );
    }
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets('$platform boards first, task search, back and selection', (
      tester,
    ) async {
      String? selected;
      final (h, _, _) = await setup(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected = await showDialog<String>(
                context: context,
                builder: (_) => const WeeklyTaskPicker(),
              );
            },
            child: const Text('Open picker'),
          ),
        ),
        platform: platform,
      );
      await tester.runAsync(() async {
        final saved = await h.workspace.mutate(
          (s) => s.copyWith(
            boards: [
              Board(
                id: 'default-board',
                name: 'First board',
                createdAt: DateTime(2026),
              ),
              Board(
                id: 'second',
                name: 'Second board',
                createdAt: DateTime(2026),
                sortOrder: 1,
              ),
            ],
            tasks: [
              task('Completed source', DateTime.now(), completed: true),
              task('Open source', DateTime.now().add(const Duration(days: 1))),
              task('Other board source', DateTime.now(), board: 'second'),
            ],
          ),
        );
        expect(saved, isTrue, reason: h.workspace.error);
      });
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      expect(find.text('Search boards'), findsNothing);
      expect(find.text('Search tasks'), findsNothing);
      expect(find.text('Open source'), findsNothing);
      await tester.tap(find.text('First board'));
      await tester.pumpAndSettle();
      expect(find.text('Search tasks'), findsOneWidget);
      expect(find.text('Other board source'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Open source')).dy,
        lessThan(tester.getTopLeft(find.text('Completed source')).dy),
      );
      await tester.enterText(find.byType(TextField), 'COMPLETED');
      await tester.pumpAndSettle();
      expect(find.text('Open source'), findsNothing);
      expect(find.text('Completed source'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('First board'), findsOneWidget);
      expect(find.text('Second board'), findsOneWidget);
      await tester.tap(find.text('Second board'));
      await tester.pumpAndSettle();
      expect(find.text('Search tasks'), findsOneWidget);
      await tester.tap(find.text('Other board source'));
      await tester.pumpAndSettle();
      expect(selected, 'Other-board-source');
      expect(find.text('Search tasks'), findsNothing);
      expect(h.workspace.snapshot.weeklyPlacements, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  for (final fromBoard in [false, true]) {
    testWidgets(
      'board search follows real overflow, filtering and resizing: from=$fromBoard',
      (tester) async {
        final (h, _, _) = await setup(
          tester,
          Builder(
            builder: (context) => TextButton(
              onPressed: () {
                if (fromBoard) {
                  showDialog<String>(
                    context: context,
                    builder: (_) => const WeeklyTaskPicker(),
                  );
                } else {
                  chooseWeeklyBoard(context, appearances: 2);
                }
              },
              child: const Text('Open picker'),
            ),
          ),
        );
        final boards = List.generate(
          8,
          (i) => Board(
            id: i == 0 ? 'default-board' : 'board-$i',
            name: 'Board $i',
            sortOrder: i,
            createdAt: DateTime(2026),
          ),
        );
        await tester.runAsync(
          () => h.workspace.mutate((s) => s.copyWith(boards: boards)),
        );
        await tester.tap(find.text('Open picker'));
        await tester.pumpAndSettle();
        expect(find.text('Search boards'), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'Board 7');
        await tester.pumpAndSettle();
        expect(find.text('Search boards'), findsOneWidget);
        expect(find.text('Board 0'), findsNothing);
        expect(
          find.byKey(const ValueKey('weekly-board:board-7')),
          findsOneWidget,
        );
        if (fromBoard) {
          await tester.tap(find.byKey(const ValueKey('weekly-board:board-7')));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Back to boards'));
          await tester.pumpAndSettle();
          expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            'Board 7',
          );
          expect(
            find.byKey(const ValueKey('weekly-board:board-7')),
            findsOneWidget,
          );
        }
        await tester.enterText(find.byType(TextField), 'missing');
        await tester.pumpAndSettle();
        expect(find.text('Search boards'), findsOneWidget);
        expect(find.text('No matching boards.'), findsOneWidget);
        await tester.enterText(find.byType(TextField), '');
        await tester.pumpAndSettle();
        expect(find.text('Search boards'), findsOneWidget);
        await tester.runAsync(
          () => h.workspace.mutate(
            (s) => s.copyWith(boards: boards.take(2).toList()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Search boards'), findsNothing);
        // The same two rows need search when the actual viewport becomes short.
        tester.view.physicalSize = const Size(392, 260);
        await tester.pumpAndSettle();
        expect(find.text('Search boards'), findsOneWidget);
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = const Size(392, 820);
        await tester.pumpAndSettle();
        expect(find.text('Search boards'), findsNothing);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(h.workspace.snapshot.weeklyPlacements, isEmpty);
      },
    );
  }

  testWidgets(
    'task search stays visible for an empty board and enlarged text',
    (tester) async {
      await setup(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<String>(
              context: context,
              builder: (_) => const WeeklyTaskPicker(),
            ),
            child: const Text('Open picker'),
          ),
        ),
        size: const Size(360, 740),
        scale: 1.8,
      );
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ListTile).first);
      await tester.pumpAndSettle();
      expect(find.text('Search tasks'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(tester.takeException(), isNull);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.enterText(find.byType(TextField), 'missing');
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(find.text('Cancel')).dy, lessThan(440));
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back to boards'));
      await tester.pumpAndSettle();
      expect(find.text('Search tasks'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      await tester.runAsync(settleAsync);
    },
  );
}
