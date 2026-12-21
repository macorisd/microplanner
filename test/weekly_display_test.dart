import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:microplanner/core/data/workspace_delta.dart';
import 'package:microplanner/features/boards/providers/boards_provider.dart';
import 'package:microplanner/features/tasks/data/models/task.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_deadlines.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_display.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_drag.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_plan.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_view_storage.dart';
import 'support/fakes.dart';

Future<Harness> account() async {
  final h = Harness();
  await h.initialize();
  await h.login('A');
  addTearDown(h.dispose);
  return h;
}

void main() {
  test('account switches preserve each account view and date state independently', () async {
    final h = await account();
    final store = WeeklyViewStorage(h.storage);
    await store.write('B', {'display': 'deadlines'});
    final view = WeeklyDisplayController(h.workspace, storage: store);
    addTearDown(view.dispose);
    view.enter(android: true);
    await settleAsync();
    view.select(WeeklyDisplay.plan);
    view.beginDrag(const DayDrag('2030-01-02', WeeklyDisplay.plan));
    await h.auth.signOut();
    await h.login('B');
    view.enter(android: true);
    await settleAsync();
    expect(view.drag, isNull);
    expect(view.display, WeeklyDisplay.deadlines);
    expect(view.exceptions, isEmpty);
    expect((await store.read('A'))?['display'], 'plan');
    expect((await store.read('B'))?['display'], 'deadlines');
  });
  test(
    'deleting a held task cancels only its drag and keeps view navigation usable',
    () async {
      final h = await account();
      final task = Task(
        id: 'source',
        name: 'Source',
        deadline: DateTime(2030),
        createdAt: DateTime(2026),
        typeIndex: 0,
        priorityIndex: 0,
        subject: '',
        boardId: 'default-board',
      );
      await h.workspace.mutate((s) => s.copyWith(tasks: [task]));
      final view = WeeklyDisplayController(h.workspace);
      addTearDown(view.dispose);
      view.enter(android: true);
      view.beginDrag(const DeadlineDrag('source'));
      await h.workspace.mutate((s) => s.copyWith(tasks: []));
      expect(view.drag, isNull);
      view.select(WeeklyDisplay.deadlines);
      expect(view.display, WeeklyDisplay.deadlines);
    },
  );

  test(
    'navigation preload restores the first face synchronously without a flip',
    () async {
      final h = await account();
      final store = WeeklyViewStorage(h.storage);
      await store.write('A', {
        'destination': 'weeklyPlan',
        'display': 'deadlines',
      });
      final boards = BoardsProvider(h.workspace, weeklyViewStorage: store);
      addTearDown(boards.dispose);
      await settleAsync();
      expect(boards.page, DashboardPage.weeklyPlan);
      boards.weeklyDisplay.enter(android: true);
      expect(boards.weeklyDisplay.display, WeeklyDisplay.deadlines);
      expect(boards.weeklyDisplay.animateChanges, isFalse);
    },
  );

  test(
    'damaged local views cannot erase another account or task data',
    () async {
      final h = await account();
      h.storage.values['weekly-view:A'] = 'broken JSON';
      h.storage.values['weekly-view:B'] = '{"display":"deadlines"}';
      final view = WeeklyDisplayController(
        h.workspace,
        storage: WeeklyViewStorage(h.storage),
      );
      addTearDown(view.dispose);
      view.enter(android: true);
      await settleAsync();
      expect(view.display, WeeklyDisplay.plan);
      view.select(WeeklyDisplay.deadlines);
      await settleAsync();
      expect(h.storage.values['weekly-view:B'], '{"display":"deadlines"}');
      expect(h.server.writes, 0);
      expect(h.workspace.snapshot.boards.single.name, 'A private');
    },
  );
  test(
    'deadline calendar ignores completion, duplicates and manual plan order',
    () {
      final base = snapshot('Board').upgraded();
      Task task(
        String id,
        int hour,
        int priority,
        bool completed,
        int created,
      ) => Task(
        id: id,
        name: id,
        deadline: DateTime(2030, 1, 2, hour),
        typeIndex: 0,
        priorityIndex: priority,
        subject: '',
        boardId: 'default-board',
        isCompleted: completed,
        createdAt: DateTime(2029, 1, created),
      );
      final tasks = [
        task('late', 18, 2, false, 1),
        task('done', 9, 0, true, 1),
        task('new-high', 12, 2, false, 2),
        task('low', 12, 0, false, 1),
        task('old-high', 12, 2, true, 1),
      ];
      final data = base.copyWith(
        tasks: tasks,
        weeklyItems: [WeeklyItem.fromTask('shared', tasks.first)],
        weeklyPlacements: const [
          WeeklyPlacement(
            id: 'one',
            itemId: 'shared',
            date: '2030-01-02',
            position: 0,
          ),
          WeeklyPlacement(
            id: 'two',
            itemId: 'shared',
            date: '2030-01-03',
            position: 0,
          ),
        ],
      );
      final index = WeeklyDeadlines(data);
      expect(index.day('2030-01-02').map((t) => t.id), [
        'done',
        'old-high',
        'new-high',
        'low',
        'late',
      ]);
      expect(index.day('2030-01-03'), isEmpty);
      expect(
        WeeklyDeadlines(
          data.copyWith(
            tasks: [tasks.first.copyWith(deadline: DateTime(2030, 1, 3))],
          ),
        ).day('2030-01-03').single.id,
        'late',
      );
      expect(
        WeeklyDeadlines(data.copyWith(boards: [])).day('2030-01-02'),
        isEmpty,
      );
    },
  );

  test(
    'temporary Plan is never saved and only a landing date keeps Plan',
    () async {
      final h = await account();
      final store = WeeklyViewStorage(h.storage);
      final view = WeeklyDisplayController(h.workspace, storage: store);
      addTearDown(view.dispose);
      view.enter(android: true);
      await settleAsync();
      view.select(WeeklyDisplay.deadlines);
      view.showDate('2030-01-02', WeeklyDisplay.plan);
      view.beginDrag(const PlannedDrag('held'));
      expect(view.face('2030-01-10'), WeeklyDisplay.plan);
      expect(view.display, WeeklyDisplay.deadlines);
      await store.drain('A');
      expect((await store.read('A'))?['display'], 'deadlines');
      expect((await store.read('A'))?['flippedDates'], isEmpty);
      view.endDrag();
      view.showDate('2030-01-10', WeeklyDisplay.plan);
      expect(view.face('2030-01-10'), WeeklyDisplay.plan);
      expect(view.face('2030-01-11'), WeeklyDisplay.deadlines);
      expect(view.face('2030-01-02'), WeeklyDisplay.plan);
      view.leave();
      view.enter(android: true);
      expect(view.face('2030-01-10'), WeeklyDisplay.deadlines);
    },
  );

  test(
    'date exceptions persist when enabled, global choice clears them',
    () async {
      final h = await account();
      await h.workspace.mutate(
        (s) => s.copyWith(
          weeklyPreferences: s.weeklyPreferences.copyWith(
            rememberFlippedDays: true,
          ),
        ),
      );
      final store = WeeklyViewStorage(h.storage);
      var view = WeeklyDisplayController(h.workspace, storage: store);
      view.enter(android: true);
      await settleAsync();
      view.showDate('2030-01-02', WeeklyDisplay.deadlines);
      expect(view.face('2030-01-09'), WeeklyDisplay.plan);
      view.leave();
      await store.drain('A');
      view.dispose();
      view = WeeklyDisplayController(h.workspace, storage: store);
      view.enter(android: true);
      await settleAsync();
      expect(view.face('2030-01-02'), WeeklyDisplay.deadlines);
      view.select(WeeklyDisplay.deadlines);
      expect(view.exceptions, isEmpty);
      view.select(WeeklyDisplay.plan);
      view.leave();
      await store.drain('A');
      expect((await store.read('A'))?['flippedDates'], isEmpty);
      view.dispose();
    },
  );

  test(
    'Windows starts dual, never flips dates, and disabled remember reenters Plan',
    () async {
      final h = await account();
      final view = WeeklyDisplayController(h.workspace);
      addTearDown(view.dispose);
      view.enter(android: false);
      expect(view.display, WeeklyDisplay.both);
      view.showDate('2030-01-02', WeeklyDisplay.deadlines);
      expect(view.exceptions, isEmpty);
      view.select(WeeklyDisplay.deadlines);
      view.beginDrag(const PlannedDrag('held'));
      expect(view.face('2030-01-02'), WeeklyDisplay.deadlines);
      view.endDrag();
      await h.workspace.mutate(
        (s) => s.copyWith(
          weeklyPreferences: s.weeklyPreferences.copyWith(
            rememberLastView: false,
            rememberFlippedDays: true,
          ),
        ),
      );
      view.leave();
      view.enter(android: false);
      expect(view.display, WeeklyDisplay.plan);
      expect(
        h.workspace.snapshot.weeklyPreferences.rememberFlippedDays,
        isFalse,
      );
    },
  );

  test(
    'local view merge retains week, navigation and view across concurrent writers',
    () async {
      final store = WeeklyViewStorage(MemoryPrivateStorage());
      await Future.wait([
        store.write('A', {'anchor': '2030-01-02', 'focus': null}),
        store.write('A', {
          'display': 'deadlines',
          'flippedDates': <String, String>{},
        }),
        store.write('A', {'destination': 'weeklyPlan'}),
      ]);
      final saved = await store.read('A');
      expect(saved?['anchor'], '2030-01-02');
      expect(saved?['display'], 'deadlines');
      expect(saved?['destination'], 'weeklyPlan');
      await store.erase('A');
      await store.write('A', {'display': 'plan'});
      expect(await store.read('A'), isNull);
    },
  );

  test('newer user choice wins over delayed view restore', () async {
    final h = await account();
    final memory = _GatedStorage();
    final view = WeeklyDisplayController(
      h.workspace,
      storage: WeeklyViewStorage(memory),
    );
    addTearDown(view.dispose);
    view.enter(android: true);
    view.select(WeeklyDisplay.deadlines);
    memory.readGate.complete('{"display":"plan"}');
    await settleAsync();
    expect(view.display, WeeklyDisplay.deadlines);
  });

  test(
    'last content restores Weekly Plan without changing last board',
    () async {
      final h = await account();
      final store = WeeklyViewStorage(h.storage);
      var boards = BoardsProvider(h.workspace, weeklyViewStorage: store);
      await settleAsync();
      boards.navigate(DashboardPage.weeklyPlan);
      boards.navigate(DashboardPage.settings);
      await store.drain('A');
      boards.dispose();
      boards = BoardsProvider(h.workspace, weeklyViewStorage: store);
      await settleAsync();
      expect(boards.page, DashboardPage.weeklyPlan);
      expect(boards.currentBoardId, 'default-board');
      boards.dispose();
    },
  );

  test('legacy setting delta preserves new display choices during rebase', () {
    final old = snapshot(
      'Board',
    ).upgraded().copyWith(weeklyPreferences: const WeeklyPreferences());
    final settings = WorkspaceDelta.between(
      old,
      old.copyWith(
        weeklyPreferences: old.weeklyPreferences.copyWith(
          showWeekNumbers: true,
        ),
      ),
    );
    final remote = old.copyWith(
      weeklyPreferences: old.weeklyPreferences.copyWith(
        showCompletedDeadlines: false,
        rememberLastView: false,
      ),
    );
    final merged = settings.apply(remote)!;
    expect(merged.weeklyPreferences.showCompletedDeadlines, isFalse);
    expect(merged.weeklyPreferences.rememberLastView, isFalse);
    expect(merged.weeklyPreferences.showWeekNumbers, isTrue);
  });
}

class _GatedStorage extends MemoryPrivateStorage {
  final readGate = Completer<String?>();
  bool first = true;
  @override
  Future<String?> read(String key) {
    if (first) {
      first = false;
      return readGate.future;
    }
    return super.read(key);
  }
}
