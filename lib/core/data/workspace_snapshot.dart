import 'dart:convert';
import '../notifications/notification_preferences.dart';
import 'package:crypto/crypto.dart';
import '../../features/boards/data/models/board.dart';
import '../../features/boards/data/models/board_task_type.dart';
import '../../features/boards/data/models/subject.dart';
import '../../features/boards/data/board_catalog.dart';
import '../../features/tasks/data/models/task.dart';
import '../../features/weekly_plan/data/weekly_plan.dart';

class WorkspaceSnapshot {
  final int revision;
  final List<Board> boards;
  final List<Subject> subjects;
  final List<Task> tasks;
  final int schemaVersion;
  final List<BoardTaskType> boardTypes;
  final List<TaskTypeList> typeLists;
  final NotificationPreferences? notificationPreferences;
  final List<WeeklyItem> weeklyItems;
  final List<WeeklyPlacement> weeklyPlacements;
  final WeeklyPreferences weeklyPreferences;
  const WorkspaceSnapshot({
    this.revision = 0,
    this.boards = const [],
    this.subjects = const [],
    this.tasks = const [],
    this.schemaVersion = 1,
    this.boardTypes = const [],
    this.typeLists = const [],
    this.notificationPreferences,
    this.weeklyItems = const [],
    this.weeklyPlacements = const [],
    this.weeklyPreferences = const WeeklyPreferences(),
  });

  factory WorkspaceSnapshot.fromJson(
    Map<String, dynamic> json, {
    bool upgradeLegacy = true,
  }) {
    final version = json['schemaVersion'] as int? ?? 1;
    if (version < 1 || version > 4) {
      throw const FormatException(
        'Update microplanner to read this workspace.',
      );
    }
    final oldTaskCompletion = {
      for (final row in json['tasks'] as List? ?? const [])
        row['id'] as String: row['isCompleted'] as bool,
    };
    final oldItemCompletion = {
      for (final row in json['weeklyItems'] as List? ?? const [])
        row['id'] as String:
            oldTaskCompletion[row['taskId']] ?? row['isCompleted'] as bool,
    };
    final parsed = WorkspaceSnapshot(
      weeklyItems: ((json['weeklyItems'] as List?) ?? const [])
          .map(
            (row) => WeeklyItem.fromJson(Map<String, dynamic>.from(row as Map)),
          )
          .toList(),
      weeklyPlacements: ((json['weeklyPlacements'] as List?) ?? const [])
          .map(
            (row) => WeeklyPlacement.fromJson(
              Map<String, dynamic>.from(row as Map),
              legacyCompleted: oldItemCompletion[row['itemId']] ?? false,
            ),
          )
          .toList(),
      weeklyPreferences: json['weeklyPreferences'] == null
          ? const WeeklyPreferences()
          : WeeklyPreferences.fromJson(
              Map<String, dynamic>.from(json['weeklyPreferences'] as Map),
            ),
      revision: json['revision'] as int? ?? 0,
      notificationPreferences: json['notificationPreferences'] == null
          ? null
          : NotificationPreferences.fromJson(
              Map<String, dynamic>.from(json['notificationPreferences'] as Map),
            ),
      schemaVersion: json['schemaVersion'] as int? ?? 1,
      // Entity deltas update sortOrder without rearranging their backing array.
      // Normalize both cloud and journal/cache snapshots to the saved order.
      boards:
          ((json['boards'] as List)
              .map(
                (b) => Board(
                  id: b['id'] as String,
                  name: b['name'] as String,
                  createdAt: DateTime.parse(b['createdAt'] as String).toLocal(),
                  sortOrder: b['sortOrder'] as int,
                  icon: b['icon'] as String? ?? 'board',
                  color: b['color'] as int? ?? 0xff7986cb,
                ),
              )
              .toList()
            ..sort((a, b) {
              final order = a.sortOrder.compareTo(b.sortOrder);
              return order != 0 ? order : a.createdAt.compareTo(b.createdAt);
            })),
      subjects: (json['subjects'] as List)
          .map(
            (s) => Subject(
              id: s['id'] as String,
              name: s['name'] as String,
              boardId: s['boardId'] as String,
              color: s['color'] as int,
              sortOrder: s['sortOrder'] as int? ?? 0,
            ),
          )
          .toList(),
      tasks: (json['tasks'] as List)
          .map(
            (t) => Task(
              id: t['id'] as String,
              name: t['name'] as String,
              deadline: DateTime.parse(t['deadline'] as String).toLocal(),
              createdAt: DateTime.parse(t['createdAt'] as String).toLocal(),
              typeIndex: t['typeIndex'] as int,
              priorityIndex: t['priorityIndex'] as int,
              subject: '',
              subjectId: t['subjectId'] as String?,
              boardId: t['boardId'] as String,
              description: t['description'] as String?,
              isCompleted: t['isCompleted'] as bool,
              typeId: t['typeId'] as String?,
              reminderMinutes: t['reminderMinutes'] as int?,
            ),
          )
          .toList(),
      boardTypes: ((json['boardTypes'] as List?) ?? const [])
          .map(
            (t) => BoardTaskType.fromJson(Map<String, dynamic>.from(t as Map)),
          )
          .toList(),
      typeLists: ((json['typeLists'] as List?) ?? const [])
          .map(
            (t) => TaskTypeList.fromJson(Map<String, dynamic>.from(t as Map)),
          )
          .toList(),
    );
    return parsed.schemaVersion == 1 && upgradeLegacy
        ? parsed.upgraded()
        : parsed;
  }

  bool get hasRetiredCategoryColors =>
      boards.any((board) => retiredCategoryColors.containsKey(board.color)) ||
      subjects.any(
        (subject) => retiredCategoryColors.containsKey(subject.color),
      );

  WorkspaceSnapshot withCurrentCategoryColors() => copyWith(
    boards: [
      for (final board in boards)
        board.copyWith(
          color: retiredCategoryColors[board.color] ?? board.color,
        ),
    ],
    subjects: [
      for (final subject in subjects)
        subject.copyWith(
          color: retiredCategoryColors[subject.color] ?? subject.color,
        ),
    ],
  );

  static String legacyTypeId(String boardId, int index) =>
      'bt-${sha256.convert(utf8.encode('$boardId:$index'))}';

  static List<BoardTaskType> defaultBoardTypes(String boardId) {
    final academic = initialTypeLists.first.types;
    return [
      for (var i = 0; i < academic.length; i++)
        BoardTaskType(
          id: legacyTypeId(boardId, i + 1),
          boardId: boardId,
          name: academic[i].name,
          icon: academic[i].icon,
          sortOrder: i,
        ),
    ];
  }

  WorkspaceSnapshot upgraded() {
    if (schemaVersion >= 2) return this;
    final order = <String, int>{};
    final migratedSubjects = subjects.map((subject) {
      final next = order[subject.boardId] ?? 0;
      order[subject.boardId] = next + 1;
      return subject.copyWith(sortOrder: next);
    }).toList();
    const ids = [
      'default-academic',
      'default-software',
      'default-work',
      'default-personal',
      'default-creative',
    ];
    return copyWith(
      schemaVersion: 2,
      subjects: migratedSubjects,
      tasks: tasks
          .map(
            (task) => task.copyWith(
              typeId: task.typeIndex == 0 || task.boardId == null
                  ? null
                  : legacyTypeId(task.boardId!, task.typeIndex),
            ),
          )
          .toList(),
      boardTypes: [for (final board in boards) ...defaultBoardTypes(board.id)],
      typeLists: [
        for (var i = 0; i < initialTypeLists.length; i++)
          TaskTypeList(
            id: ids[i],
            name: initialTypeLists[i].name,
            types: List.of(initialTypeLists[i].types),
          ),
      ],
    );
  }

  Map<String, dynamic> toJson() => {
    if (schemaVersion >= 3) ...{
      'weeklyItems': weeklyItems.map((item) => item.toJson()).toList(),
      'weeklyPlacements': weeklyPlacements
          .map(
            (item) => item.toJson(includeDailyCompletion: schemaVersion >= 4),
          )
          .toList(),
      'weeklyPreferences': weeklyPreferences.toJson(
        includeDailyCompletion: schemaVersion >= 4,
      ),
    },
    if (notificationPreferences != null)
      'notificationPreferences': notificationPreferences!.toJson(),
    'revision': revision,
    'boards': boards
        .map(
          (b) => {
            'id': b.id,
            'name': b.name,
            'createdAt': b.createdAt.toUtc().toIso8601String(),
            'sortOrder': b.sortOrder,
            if (schemaVersion >= 2) 'icon': b.icon,
            if (schemaVersion >= 2) 'color': b.color,
          },
        )
        .toList(),
    'subjects': subjects
        .map(
          (s) => {
            'id': s.id,
            'name': s.name,
            'boardId': s.boardId,
            'color': s.color,
            if (schemaVersion >= 2) 'sortOrder': s.sortOrder,
          },
        )
        .toList(),
    'tasks': tasks
        .map(
          (t) => {
            'id': t.id,
            'name': t.name,
            'deadline': t.deadline.toUtc().toIso8601String(),
            'createdAt': t.createdAt.toUtc().toIso8601String(),
            'typeIndex': t.typeIndex,
            'priorityIndex': t.priorityIndex,
            'isCompleted': t.isCompleted,
            'boardId': t.boardId,
            'subjectId': t.subjectId,
            'description': t.description,
            if (schemaVersion >= 2) 'typeId': t.typeId,
            'reminderMinutes': t.reminderMinutes,
          },
        )
        .toList(),
    if (schemaVersion >= 2) 'schemaVersion': schemaVersion,
    if (schemaVersion >= 2)
      'boardTypes': boardTypes.map((type) => type.toJson()).toList(),
    if (schemaVersion >= 2)
      'typeLists': typeLists.map((list) => list.toJson()).toList(),
  };
  Map<String, dynamic> get data =>
      Map<String, dynamic>.from(toJson())..remove('revision');
  WorkspaceSnapshot copyWith({
    List<Board>? boards,
    List<Subject>? subjects,
    List<Task>? tasks,
    int? schemaVersion,
    List<BoardTaskType>? boardTypes,
    List<TaskTypeList>? typeLists,
    NotificationPreferences? notificationPreferences,
    List<WeeklyItem>? weeklyItems,
    List<WeeklyPlacement>? weeklyPlacements,
    WeeklyPreferences? weeklyPreferences,
  }) {
    final nextTasks = tasks ?? this.tasks;
    final taskIds = nextTasks.map((task) => task.id).toSet();
    final oldTasks = {for (final task in this.tasks) task.id: task};
    final oldBoards = {for (final board in this.boards) board.id: board};
    final items = (weeklyItems ?? this.weeklyItems).map((item) {
      final source = oldTasks[item.taskId];
      if (item.taskId == null ||
          taskIds.contains(item.taskId) ||
          source == null) {
        return item;
      }
      return item.copyWith(
        taskId: null,
        name: source.name,
        description: source.description,
        priorityIndex: source.priorityIndex,
        isCompleted: source.isCompleted,
        textColor:
            item.textColor ?? oldBoards[source.boardId]?.color ?? 0xff000000,
      );
    }).toList();
    return WorkspaceSnapshot(
      revision: revision,
      boards: boards ?? this.boards,
      subjects: subjects ?? this.subjects,
      tasks: tasks ?? this.tasks,
      schemaVersion:
          weeklyItems != null ||
              weeklyPlacements != null ||
              weeklyPreferences != null
          ? 4
          : schemaVersion ?? this.schemaVersion,
      boardTypes: boardTypes ?? this.boardTypes,
      typeLists: typeLists ?? this.typeLists,
      notificationPreferences:
          notificationPreferences ?? this.notificationPreferences,
      weeklyItems: items,
      weeklyPlacements: weeklyPlacements ?? this.weeklyPlacements,
      weeklyPreferences: weeklyPreferences ?? this.weeklyPreferences,
    );
  }

  WorkspaceSnapshot clone() =>
      WorkspaceSnapshot.fromJson(toJson(), upgradeLegacy: false);

  /// Derived from the task edit on each rebase, never from an ordinary refresh.
  /// Keeping this out of the stored intent preserves newer preference choices.
  WorkspaceSnapshot withTaskCompletionFrom(WorkspaceSnapshot previous) {
    if (schemaVersion < 4) return this;
    final oldTasks = {for (final task in previous.tasks) task.id: task};
    final changed = <String, bool>{};
    for (final task in tasks) {
      final old = oldTasks[task.id];
      if (old?.isCompleted == task.isCompleted ||
          (old == null && !task.isCompleted)) {
        continue;
      }
      if (task.isCompleted
          ? weeklyPreferences.completeLinkedItems
          : weeklyPreferences.completeLinkedItems &&
                weeklyPreferences.reopenLinkedItems) {
        changed[task.id] = task.isCompleted;
      }
    }
    if (changed.isEmpty) return this;
    final content = {
      for (final item in weeklyItems)
        if (changed.containsKey(item.taskId)) item.id: changed[item.taskId]!,
    };
    return copyWith(
      weeklyPlacements: [
        for (final placement in weeklyPlacements)
          content.containsKey(placement.itemId)
              ? placement.copyWith(isCompleted: content[placement.itemId])
              : placement,
      ],
    );
  }
}
