import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:microplanner/core/constants/app_constants.dart';
import 'package:microplanner/core/data/workspace_limits.dart';
import 'package:microplanner/core/data/workspace_storage.dart';
import 'package:microplanner/core/data/workspace_submission.dart';
import 'package:microplanner/features/boards/data/models/board_task_type.dart';
import 'package:microplanner/features/boards/providers/boards_provider.dart';
import 'package:microplanner/features/tasks/data/models/task.dart';
import 'package:microplanner/features/tasks/providers/tasks_provider.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_actions.dart';
import 'support/fakes.dart';

class _Cache extends MemoryCache implements WorkspaceJournal {
  final journals = <String, String>{};
  @override
  Future<String?> readJournal(String ownerId) async => journals[ownerId];
  @override
  Future<void> writeJournal(String ownerId, String value) async =>
      journals[ownerId] = value;
}

void main() {
  test(
    'board, categories, canonical task and planner authority compose behind one unresolved request',
    () async {
      final h = Harness(cache: _Cache());
      await h.initialize();
      await h.login('A');
      final boards = BoardsProvider(h.workspace);
      final tasks = TasksProvider(h.workspace, boards);
      final weekly = WeeklyActions(h.workspace);
      addTearDown(() {
        tasks.dispose();
        boards.dispose();
        h.dispose();
      });
      final gate = Completer<http.Response>();
      h.server.nextWrite = gate;
      var steps = 0;
      Future<void> accept(Future<bool> Function() action) async {
        expect(
          await WorkspaceSubmission.capture(action).accepted,
          isTrue,
          reason: 'step ${++steps}',
        );
        expect(
          WorkspaceLimits.validate(h.workspace.snapshot),
          isNull,
          reason: 'step $steps',
        );
      }

      await accept(() => boards.addBoard(name: 'Chained board'));
      final boardId = boards.currentBoardId!;
      expect(boardId, isNot('default-board'));
      await accept(
        () => boards.updateBoard(
          boards.currentBoard!.copyWith(
            name: 'Edited chained board',
            color: 0xffef5350,
          ),
        ),
      );
      await accept(() => boards.addSubject(name: 'Chained subject'));
      final subjectId = boards.subjects.single.id;
      await accept(
        () => h.workspace.mutate(
          (s) => s.copyWith(
            boardTypes: [
              ...s.boardTypes,
              BoardTaskType(
                id: 'chained-type',
                boardId: boardId,
                name: 'Chained type',
                icon: 'book',
                sortOrder: 6,
              ),
            ],
          ),
        ),
      );
      await accept(
        () => tasks.addTask(
          name: 'Chained task',
          deadline: DateTime(2030, 1, 1, 23, 55),
          type: TaskType.unassigned,
          priority: TaskPriority.low,
          subjectId: subjectId,
          typeId: 'chained-type',
        ),
      );
      final taskId = tasks.latestCreatedTask!.id;
      await accept(() => weekly.schedule(taskId, '2030-01-01'));
      final first = weekly.data.weeklyPlacements.single.id;
      await accept(() => weekly.duplicate(first, true));
      final second = weekly.data.weeklyPlacements
          .singleWhere((p) => p.id != first)
          .id;
      await accept(() => weekly.move(second, '2030-01-02'));
      await accept(() => weekly.toggleCompletion(first));
      expect(weekly.data.tasks.single.isCompleted, isFalse);
      expect(
        weekly.data.weeklyPlacements
            .firstWhere((p) => p.id == second)
            .isCompleted,
        isFalse,
      );
      await accept(() => tasks.toggleTaskCompletion(taskId));
      await accept(() => tasks.toggleTaskCompletion(taskId));
      expect(weekly.data.tasks.single.isCompleted, isFalse);
      expect(weekly.data.weeklyPlacements.every((p) => p.isCompleted), isTrue);
      final editedFromPlan = weekly.data;
      final content =
          WeeklyData.resolve(
            editedFromPlan,
            editedFromPlan.weeklyItems.single,
          ).copyWith(
            name: 'Shared latest name',
            priorityIndex: 2,
            isCompleted: true,
          );
      await accept(
        () => weekly.save(editedFromPlan, content, placementId: first),
      );
      expect(weekly.data.tasks.single.name, 'Shared latest name');
      expect(weekly.data.tasks.single.priorityIndex, 2);
      await accept(() => weekly.unlink(first));
      expect(weekly.data.weeklyItems.single.taskId, isNull);
      expect(weekly.data.weeklyItems.single.textColor, 0xffef5350);
      final detached = weekly.data;
      await accept(
        () => weekly.save(
          detached,
          detached.weeklyItems.single.copyWith(
            name: 'Independent daily work',
            isCompleted: true,
          ),
          placementId: first,
        ),
      );
      final conversionBase = weekly.data;
      final converted = Task.create(
        id: 'converted-task',
        name: 'New board authority',
        boardId: 'default-board',
        deadline: DateTime(2030, 1, 1, 23, 55),
        type: TaskType.unassigned,
        priority: TaskPriority.high,
      );
      await accept(
        () => weekly.convert(
          conversionBase,
          conversionBase.weeklyItems.single,
          converted,
          placementId: first,
        ),
      );
      expect(weekly.data.weeklyItems.single.taskId, converted.id);
      final oldTask = weekly.data.tasks.singleWhere((t) => t.id == taskId);
      await accept(
        () => tasks.updateTask(
          oldTask.copyWith(name: 'Old task edited after relinking'),
          original: oldTask,
        ),
      );
      expect(
        WeeklyData.resolve(weekly.data, weekly.data.weeklyItems.single).name,
        'New board authority',
      );
      await accept(() => boards.deleteBoard(boardId));
      expect(weekly.data.tasks.map((t) => t.id), [converted.id]);
      expect(weekly.data.subjects, isEmpty);
      expect(weekly.data.weeklyPlacements.every((p) => p.isCompleted), isTrue);
      await accept(() => weekly.duplicate(first, false));
      final independent = weekly.data.weeklyItems.singleWhere(
        (i) => i.taskId == null,
      );
      expect(independent.name, 'New board authority');
      await accept(
        () => tasks.updateTask(
          converted.copyWith(name: 'Canonical later edit'),
          original: converted,
        ),
      );
      expect(
        weekly.data.weeklyItems.singleWhere((i) => i.taskId == null).name,
        independent.name,
      );
      expect(
        WeeklyData.resolve(
          weekly.data,
          weekly.data.weeklyItems.singleWhere((i) => i.taskId != null),
        ).name,
        'Canonical later edit',
      );
      await accept(() => tasks.deleteTask(converted.id));
      expect(weekly.data.tasks, isEmpty);
      expect(weekly.data.weeklyItems.every((i) => i.taskId == null), isTrue);
      expect(weekly.data.weeklyPlacements.every((p) => p.isCompleted), isTrue);
      expect(
        h.server.writes,
        1,
        reason:
            'All later deliberate actions remain local while the first request waits.',
      );
      gate.complete(jsonResponse(h.server.states['A']!.toJson()));
      await h.workspace.outbox!.idle;
      expect(h.workspace.outbox!.hasFailures, isFalse);
      expect(h.workspace.outbox!.operations, isEmpty);
      expect(h.workspace.confirmedSnapshot.tasks, isEmpty);
      expect(h.workspace.confirmedSnapshot.weeklyPlacements, hasLength(3));
      expect(
        h.workspace.confirmedSnapshot.weeklyPlacements.every(
          (p) => p.isCompleted,
        ),
        isTrue,
      );
      expect(h.workspace.confirmedSnapshot.boards.single.id, 'default-board');
      expect(h.server.writes, steps);
    },
  );
}
