import 'package:flutter_test/flutter_test.dart';
import 'package:microplanner/core/constants/app_constants.dart';
import 'package:microplanner/core/data/workspace_delta.dart';
import 'package:microplanner/core/data/workspace_limits.dart';
import 'package:microplanner/core/data/workspace_snapshot.dart';
import 'package:microplanner/features/tasks/data/models/task.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_actions.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_plan.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_view_storage.dart';
import 'support/fakes.dart';

WorkspaceSnapshot fixture() {
  final base = snapshot('Board').upgraded();
  final task = Task.create(
    id: 'task',
    name: 'Canonical task',
    boardId: 'default-board',
    description: 'Details',
    deadline: DateTime(2030, 1, 1, 12),
    type: TaskType.unassigned,
    priority: TaskPriority.high,
  );
  return base.copyWith(
    tasks: [task],
    weeklyItems: [WeeklyItem.fromTask('item', task)],
    weeklyPlacements: const [
      WeeklyPlacement(
        id: 'monday',
        itemId: 'item',
        date: '2026-12-07',
        position: 0,
      ),
      WeeklyPlacement(
        id: 'wednesday',
        itemId: 'item',
        date: '2026-12-09',
        position: 0,
      ),
    ],
  );
}

void main() {
  test(
    'optional priority survives serialization, copies, unlinking and rebasing',
    () {
      final old = fixture();
      final standalone = old.weeklyItems.single.copyWith(taskId: null);
      final initial = old.copyWith(weeklyItems: [standalone]);
      final cleared = initial.copyWith(
        weeklyItems: [standalone.copyWith(priorityIndex: null)],
      );
      final delta = WorkspaceDelta.between(initial, cleared);
      final restored = WorkspaceDelta.fromJson(delta.toJson()).apply(initial)!;
      expect(restored.schemaVersion, 5);
      expect(restored.clone().weeklyItems.single.priorityIndex, isNull);
      expect(
        restored.weeklyItems.single.copyWith(name: 'Rename').priorityIndex,
        isNull,
      );
      expect(WorkspaceLimits.validate(restored), isNull);
      for (final linked in [true, false]) {
        final copy = WeeklyData.duplicate(
          restored,
          'monday',
          linked,
          newItemId: 'copy',
          newPlacementId: 'copy-day',
        )!;
        expect(copy.weeklyItems.every((i) => i.priorityIndex == null), isTrue);
        expect(copy.weeklyPlacements, hasLength(3));
      }
      final invalid = old.copyWith(
        weeklyItems: [old.weeklyItems.single.copyWith(priorityIndex: null)],
      );
      expect(WorkspaceLimits.validate(invalid), isNotNull);
      expect(const WeeklyItem(id: 'new', name: 'New').priorityIndex, isNull);
      expect(old.weeklyItems.single.priorityIndex, 2);
    },
  );
  test(
    'unlink snapshots the whole group without touching task or daily history',
    () async {
      final h = Harness();
      await h.initialize();
      await h.login('A');
      final initial = fixture();
      await h.workspace.mutate(
        (s) => initial.copyWith(
          weeklyPlacements: [
            initial.weeklyPlacements.first.copyWith(isCompleted: true),
            initial.weeklyPlacements.last.copyWith(date: '2027-01-15'),
          ],
        ),
      );
      final actions = WeeklyActions(h.workspace);
      final original = actions.data.clone();
      final visibleColor = WeeklyData.color(
        original,
        original.weeklyItems.single,
      );
      expect(await actions.unlink('monday'), isTrue);
      final result = actions.data;
      expect(result.toJson()['tasks'], original.toJson()['tasks']);
      expect(
        result.weeklyPlacements.map((p) => p.toJson()).toList(),
        original.weeklyPlacements.map((p) => p.toJson()).toList(),
      );
      expect(result.weeklyItems.single.taskId, isNull);
      expect(result.weeklyItems.single.name, 'Canonical task');
      expect(result.weeklyItems.single.description, 'Details');
      expect(result.weeklyItems.single.priorityIndex, 2);
      expect(result.weeklyItems.single.textColor, visibleColor);
      expect(
        await actions.saveTask(
          original,
          original.tasks.single.copyWith(name: 'Stale editor'),
          'item',
          null,
        ),
        isFalse,
      );
      expect(
        await actions.save(
          original,
          WeeklyData.resolve(
            original,
            original.weeklyItems.single,
          ).copyWith(name: 'Stale minimal draft'),
        ),
        isFalse,
      );
      await h.workspace.mutate(
        (s) => s.copyWith(
          tasks: [
            s.tasks.single.copyWith(
              name: 'Later board edit',
              isCompleted: true,
            ),
          ],
        ),
      );
      expect(actions.data.weeklyItems.single.name, 'Canonical task');
      expect(actions.data.weeklyPlacements.map((p) => p.isCompleted), [
        true,
        false,
      ]);
      expect(await actions.unlink('monday'), isFalse);
      h.dispose();
    },
  );
  test(
    'retired reopening changes do not block other accepted preference edits',
    () {
      final initial = fixture();
      final before = {
        ...initial.weeklyPreferences.toJson(),
        'id': 'notifications',
        'reopenLinkedItems': true,
      };
      final delta = WorkspaceDelta([
        WorkspaceDeltaItem('weeklyPreferences', 'notifications', before, {
          ...before,
          'reopenLinkedItems': false,
          'showWeekNumbers': true,
        }),
      ]);
      final applied = delta.apply(initial)!;
      expect(applied.weeklyPreferences.showWeekNumbers, isTrue);
      expect(
        applied.weeklyPreferences.toJson(),
        isNot(contains('reopenLinkedItems')),
      );
    },
  );
  test(
    'an accepted legacy standalone group-completion intent survives the upgrade',
    () {
      final initial = fixture().copyWith(
        weeklyItems: [fixture().weeklyItems.single.copyWith(taskId: null)],
      );
      final before = initial.weeklyItems.single.toJson();
      final intent = WorkspaceDelta([
        WorkspaceDeltaItem('weeklyItems', 'item', before, {
          ...before,
          'isCompleted': true,
        }),
      ]);
      final restored = intent.apply(initial)!;
      expect(restored.weeklyPlacements.every((p) => p.isCompleted), isTrue);
      expect(restored.tasks.single.isCompleted, isFalse);
    },
  );
  test(
    'legacy visible completion migrates once and explicit daily states survive a round trip',
    () {
      final old = fixture().toJson();
      old['schemaVersion'] = 3;
      (old['tasks'] as List).single['isCompleted'] = true;
      for (final row in old['weeklyPlacements'] as List) {
        (row as Map).remove('isCompleted');
      }
      final preferences = old['weeklyPreferences'] as Map;
      preferences.remove('completeLinkedItems');
      preferences.remove('reopenLinkedItems');
      final migrated = WorkspaceSnapshot.fromJson(old);
      expect(migrated.weeklyPlacements.every((p) => p.isCompleted), isTrue);
      final daily = migrated.copyWith(
        weeklyPlacements: [
          migrated.weeklyPlacements.first.copyWith(isCompleted: false),
          migrated.weeklyPlacements.last,
        ],
      );
      expect(daily.schemaVersion, 5);
      expect(daily.clone().weeklyPlacements.map((p) => p.isCompleted), [
        false,
        true,
      ]);
      expect(daily.weeklyPreferences.completeLinkedItems, isTrue);
      expect(
        daily.weeklyPreferences.toJson(),
        isNot(contains('reopenLinkedItems')),
      );
      final retired = {
        ...daily.weeklyPreferences.toJson(),
        'reopenLinkedItems': true,
      };
      expect(
        WeeklyPreferences.fromJson(retired).toJson(),
        isNot(contains('reopenLinkedItems')),
      );
    },
  );

  test(
    'canonical completion derives on each rebase using current preferences and never on refresh',
    () {
      final initial = fixture();
      final finish = WorkspaceDelta.between(
        initial,
        initial.copyWith(
          tasks: [initial.tasks.single.copyWith(isCompleted: true)],
        ),
      );
      expect(finish.items.map((i) => i.kind), ['tasks']);
      final complete = finish.apply(initial)!;
      expect(complete.weeklyPlacements.every((p) => p.isCompleted), isTrue);
      final overridden = complete.copyWith(
        weeklyPlacements: [
          complete.weeklyPlacements.first.copyWith(isCompleted: false),
          complete.weeklyPlacements.last,
        ],
      );
      expect(
        const WorkspaceDelta(
          [],
        ).apply(overridden)!.weeklyPlacements.map((p) => p.isCompleted),
        [false, true],
      );
      final disabled = initial.copyWith(
        weeklyPreferences: initial.weeklyPreferences.copyWith(
          completeLinkedItems: false,
        ),
      );
      expect(
        finish.apply(disabled)!.weeklyPlacements.every((p) => !p.isCompleted),
        isTrue,
      );
      final reopen = WorkspaceDelta.between(
        complete,
        complete.copyWith(
          tasks: [complete.tasks.single.copyWith(isCompleted: false)],
        ),
      );
      expect(
        reopen.apply(overridden)!.weeklyPlacements.map((p) => p.isCompleted),
        [false, true],
      );
    },
  );

  test(
    'new scheduling obeys completion preference while copies inherit only the source daily state',
    () async {
      final h = Harness();
      await h.initialize();
      await h.login('A');
      final task = fixture().tasks.single.copyWith(isCompleted: true);
      await h.workspace.mutate((s) => s.copyWith(tasks: [task]));
      final actions = WeeklyActions(h.workspace);
      await actions.schedule(task.id, '2026-12-14');
      final first = actions.data.weeklyPlacements.single.id;
      expect(actions.data.weeklyPlacements.single.isCompleted, isTrue);
      await actions.preferences(
        actions.data.weeklyPreferences.copyWith(completeLinkedItems: false),
      );
      await actions.schedule(task.id, '2026-12-16');
      expect(actions.data.weeklyPlacements.last.isCompleted, isFalse);
      await actions.duplicate(first, true);
      await actions.duplicate(first, false);
      expect(
        actions.data.weeklyPlacements
            .where((p) => p.date == '2026-12-14')
            .every((p) => p.isCompleted),
        isTrue,
      );
      await actions.toggleCompletion(first);
      expect(
        actions.data.weeklyPlacements
            .where((p) => p.date == '2026-12-14' && p.isCompleted)
            .length,
        2,
      );
      expect(actions.data.tasks.single.isCompleted, isTrue);
      h.dispose();
    },
  );

  test(
    'legacy highlighted days are ignored while other preferences survive',
    () {
      final preferences = WeeklyPreferences.fromJson({
        ...const WeeklyPreferences(
          firstWeekday: 7,
          showWeekNumbers: true,
        ).toJson(),
        'highlightDays': [1, 2, 3, 4, 5, 6, 7],
      });
      expect(preferences.toJson()['highlightDays'], isEmpty);
      expect(preferences.firstWeekday, 7);
      expect(preferences.showWeekNumbers, isTrue);
    },
  );
  test('ISO labels distinguish partial weeks and ISO years at New Year', () {
    expect(PlanDate.isoLabel(DateTime(2026, 12, 7)), 'ISO 2026-W50');
    expect(PlanDate.isoLabel(DateTime(2026, 12, 6)), 'ISO 2026-W49 / 2026-W50');
    expect(
      PlanDate.isoLabel(DateTime(2026, 12, 29)),
      'ISO 2026-W53 / 2027-W01',
    );
    expect(PlanDate.isoLabel(DateTime(2027, 1, 1)), 'ISO 2026-W53 / 2027-W01');
  });
  test(
    'Add to board converts a linked group once and preserves every planned appearance',
    () async {
      final h = Harness();
      await h.initialize();
      await h.login('A');
      final actions = WeeklyActions(h.workspace);
      await actions.create(
        '2026-12-07',
        const WeeklyItem(
          id: 'shared',
          name: 'Prepare',
          description: 'Notes',
          isCompleted: true,
        ),
      );
      final first = actions.data.weeklyPlacements.single.id;
      await actions.duplicate(first, true);
      final second = actions.data.weeklyPlacements.last.id;
      await actions.move(second, '2026-12-09');
      final before = actions.data.clone();
      final task = Task.create(
        id: 'converted-task',
        name: 'Prepare in board',
        boardId: 'default-board',
        deadline: DateTime(2027, 2, 1, 12),
        type: TaskType.unassigned,
        priority: TaskPriority.high,
      );
      expect(
        await actions.convert(before, before.weeklyItems.single, task),
        isTrue,
      );
      final after = actions.data;
      expect(after.tasks.single.name, 'Prepare in board');
      expect(after.tasks.single.isCompleted, isFalse);
      expect(after.weeklyPlacements.every((p) => p.isCompleted), isTrue);
      expect(after.weeklyItems.single.taskId, 'converted-task');
      expect(after.weeklyPlacements.map((p) => p.date).toSet(), {
        '2026-12-07',
        '2026-12-09',
      });
      expect(after.weeklyPlacements.every((p) => p.itemId == 'shared'), isTrue);
      expect(after.tasks.single.deadline, DateTime(2027, 2, 1, 12));
      h.dispose();
    },
  );

  test(
    'completion changes only one appearance and preserves the board task and both copy modes',
    () async {
      final h = Harness();
      await h.initialize();
      await h.login('A');
      final source = fixture().tasks.single;
      await h.workspace.mutate((s) => s.copyWith(tasks: [source]));
      final actions = WeeklyActions(h.workspace);
      await actions.schedule(source.id, '2026-12-07');
      final originalPlacement = actions.data.weeklyPlacements.single.id;
      await actions.duplicate(originalPlacement, true);
      await actions.duplicate(originalPlacement, false);
      final before = actions.data.clone();
      final linked = before.weeklyItems.firstWhere(
        (item) => item.taskId != null,
      );
      expect(
        await actions.save(
          before,
          WeeklyData.resolve(before, linked).copyWith(isCompleted: true),
          placementId: originalPlacement,
        ),
        isTrue,
      );
      expect(actions.data.tasks.single.isCompleted, isFalse);
      expect(
        actions.data.weeklyPlacements.where((p) => p.isCompleted).single.id,
        originalPlacement,
      );
      expect(
        actions.data.weeklyItems
            .firstWhere((item) => item.taskId == null)
            .isCompleted,
        isFalse,
      );
      final count = h.server.writes;
      expect(
        await actions.move(
          originalPlacement,
          '2026-12-07',
          beforeId: originalPlacement,
        ),
        isTrue,
      );
      expect(
        h.server.writes,
        count,
        reason: 'Unchanged drops must not enqueue writes',
      );
      h.dispose();
    },
  );

  test(
    'an open command cannot save an old account draft into the next account',
    () async {
      final h = Harness();
      await h.initialize();
      await h.login('A');
      final actions = WeeklyActions(h.workspace);
      await actions.create(
        '2026-12-11',
        const WeeklyItem(id: 'private-a', name: 'A private draft'),
      );
      final before = actions.data.clone();
      await h.auth.signOut();
      await h.login('B');
      expect(
        await actions.save(
          before,
          before.weeklyItems.single.copyWith(name: 'Stale A'),
        ),
        isFalse,
      );
      expect(h.server.states['B']!.weeklyItems, isEmpty);
      expect(h.server.states['A']!.weeklyItems.single.name, 'A private draft');
      h.dispose();
    },
  );

  test(
    'device view erasure prevents late writes without touching another account',
    () async {
      final storage = MemoryPrivateStorage();
      final views = WeeklyViewStorage(storage);
      await views.write('A', {'anchor': '2026-12-11'});
      await views.write('B', {'anchor': '2027-01-01'});
      await views.erase('A');
      await views.write('A', {'anchor': '2026-12-12'});
      expect(await views.read('A'), isNull);
      expect((await views.read('B'))!['anchor'], '2027-01-01');
    },
  );

  test(
    'weekly upgrade preserves customization, source IDs, deadlines and dates',
    () {
      final old = snapshot('Board').upgraded();
      final next = old.copyWith(
        weeklyPreferences: const WeeklyPreferences(firstWeekday: 7),
      );
      final applied = WorkspaceDelta.between(old, next).apply(old)!;
      expect(applied.schemaVersion, 5);
      expect(applied.boardTypes.length, old.boardTypes.length);
      expect(applied.weeklyPreferences.firstWeekday, 7);
      expect(applied.weeklyPlacements, isEmpty);
      expect(WorkspaceLimits.validate(applied), isNull);
      final data = fixture().clone();
      expect(data.tasks.single.deadline, fixture().tasks.single.deadline);
      expect(data.weeklyPlacements.map((p) => p.date), [
        '2026-12-07',
        '2026-12-09',
      ]);
    },
  );

  test(
    'calendar dates handle week/year, leap day and DST without elapsed-time drift',
    () {
      expect(
        PlanDate.key(PlanDate.start(DateTime(2027, 1, 1), 1)),
        '2026-12-28',
      );
      expect(
        PlanDate.key(PlanDate.start(DateTime(2027, 1, 1), 7)),
        '2026-12-27',
      );
      expect(
        PlanDate.key(PlanDate.add(DateTime(2028, 2, 28), 1)),
        '2028-02-29',
      );
      expect(
        PlanDate.key(PlanDate.add(DateTime(2027, 3, 28), 1)),
        '2027-03-29',
      );
      expect(PlanDate.isoWeek(DateTime(2027, 1, 1)), 53);
      expect(() => PlanDate.parse('2027-02-29'), throwsFormatException);
      expect(
        () => PlanDate.parse('2026-12-07T00:00:00Z'),
        throwsFormatException,
      );
    },
  );

  test(
    'moving one linked appearance never moves another or changes its deadline',
    () {
      final data = fixture();
      final moved = WeeklyData.move(data, 'monday', '2027-01-03')!;
      expect(
        moved.weeklyPlacements.firstWhere((p) => p.id == 'wednesday').date,
        '2026-12-09',
      );
      expect(
        moved.weeklyPlacements.firstWhere((p) => p.id == 'monday').date,
        '2027-01-03',
      );
      expect(moved.tasks.single.deadline, data.tasks.single.deadline);
      expect(moved.weeklyItems.single.taskId, 'task');
    },
  );

  test(
    'both duplicate modes insert adjacent; independent board copy is standalone',
    () {
      final data = fixture();
      final linked = WeeklyData.duplicate(
        data,
        'monday',
        true,
        newItemId: 'unused',
        newPlacementId: 'linked',
      )!;
      expect(WeeklyData.day(linked, '2026-12-07').map((p) => p.id), [
        'monday',
        'linked',
      ]);
      expect(linked.weeklyItems.length, 1);
      final independent = WeeklyData.duplicate(
        data,
        'monday',
        false,
        newItemId: 'independent',
        newPlacementId: 'copy',
      )!;
      final copy = independent.weeklyItems.last;
      expect(copy.taskId, isNull);
      expect(copy.name, 'Canonical task');
      expect(copy.description, 'Details');
      expect(copy.priorityIndex, 2);
      expect(copy.textColor, data.boards.single.color);
      expect(independent.tasks.length, 1);
      final renamed = independent.copyWith(
        tasks: [data.tasks.single.copyWith(name: 'Changed', isCompleted: true)],
      );
      expect(WeeklyData.resolve(renamed, copy).name, 'Canonical task');
      expect(WeeklyData.resolve(renamed, copy).isCompleted, isFalse);
    },
  );

  test(
    'removal affects only the selected placement and retains the board task',
    () {
      final removed = WeeklyData.remove(fixture(), 'monday')!;
      expect(removed.weeklyPlacements.single.id, 'wednesday');
      expect(removed.weeklyItems.single.id, 'item');
      expect(removed.tasks.single.id, 'task');
    },
  );

  test(
    'task deletion atomically detaches all appearances with their shared identity and color',
    () {
      final data = fixture();
      final completed = data.copyWith(
        tasks: [data.tasks.single.copyWith(name: 'Latest', isCompleted: true)],
      );
      final deleted = completed.copyWith(tasks: []);
      final detached = deleted.weeklyItems.single;
      expect(detached.taskId, isNull);
      expect(detached.name, 'Latest');
      expect(detached.isCompleted, isTrue);
      expect(detached.textColor, data.boards.single.color);
      expect(deleted.weeklyPlacements.map((p) => p.itemId), ['item', 'item']);
      final delta = WorkspaceDelta.between(completed, deleted);
      expect(delta.items.map((i) => i.kind).toSet(), {'tasks', 'weeklyItems'});
      expect(WorkspaceLimits.validate(delta.apply(completed)!), isNull);
      final remote = completed.copyWith(
        tasks: [completed.tasks.single.copyWith(name: 'Remote edit')],
      );
      expect(
        delta.apply(remote),
        isNull,
        reason: 'Must not erase newer task content',
      );
    },
  );

  test(
    'concurrent moves in one day conflict while unrelated dates can rebase',
    () {
      final data = fixture();
      final first = WorkspaceDelta.between(
        data,
        WeeklyData.move(data, 'monday', '2026-12-08')!,
      );
      final competing = WeeklyData.move(data, 'monday', '2026-12-10')!;
      expect(first.apply(competing), isNull);
      final unrelated = WeeklyData.move(data, 'wednesday', '2026-12-11')!;
      final result = first.apply(unrelated)!;
      expect(result.weeklyPlacements.map((p) => p.date).toSet(), {
        '2026-12-08',
        '2026-12-11',
      });
    },
  );

  test(
    'shared fields resolve from the canonical task and reset follows live board color',
    () {
      final data = fixture();
      final edited = data.copyWith(
        tasks: [data.tasks.single.copyWith(name: 'Renamed', isCompleted: true)],
        boards: [data.boards.single.copyWith(color: 0xff123456)],
      );
      expect(
        WeeklyData.resolve(edited, data.weeklyItems.single).isCompleted,
        isTrue,
      );
      expect(
        WeeklyData.resolve(edited, data.weeklyItems.single).name,
        'Renamed',
      );
      expect(WeeklyData.color(edited, data.weeklyItems.single), 0xff123456);
      expect(
        WeeklyData.color(
          edited,
          data.weeklyItems.single.copyWith(textColor: 0xff112233),
        ),
        0xff112233,
      );
    },
  );

  test(
    'validation rejects broken links, duplicate day positions and invalid preferences',
    () {
      final data = fixture();
      expect(
        WorkspaceLimits.validate(
          data.copyWith(
            weeklyPlacements: [
              ...data.weeklyPlacements,
              const WeeklyPlacement(
                id: 'bad',
                itemId: 'item',
                date: '2026-12-07',
                position: 0,
              ),
            ],
          ),
        ),
        isNotNull,
      );
      expect(
        WorkspaceLimits.validate(
          data.copyWith(
            weeklyPreferences: const WeeklyPreferences(firstWeekday: 0),
          ),
        ),
        isNotNull,
      );
      expect(
        WorkspaceLimits.validate(
          data.copyWith(
            weeklyItems: [data.weeklyItems.single.copyWith(taskId: 'unknown')],
          ),
        ),
        isNotNull,
      );
    },
  );
}
