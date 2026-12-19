import 'dart:convert';
import 'workspace_snapshot.dart';
import '../../features/weekly_plan/data/weekly_plan.dart';

/// Keep these limits aligned with server/src/domain.ts.
class WorkspaceLimits {
  WorkspaceLimits._();
  static const name = 300;
  static const boardName = 50;
  static const categoryName = 50;
  static const categoriesPerBoard = 25;
  static const description = 20000;
  static const boards = 300;
  static const subjects = 3000;
  static const tasks = 10000;
  static const weeklyItems = 10000;
  static const weeklyPlacements = 20000;
  static const bytes = 4000000;
  static final _id = RegExp(r'^[\w-]{1,150}$');

  static String? nameError(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'Please enter a name.';
    if (text.length > name) return 'Use at most $name characters.';
    return null;
  }

  static String? boardNameError(String? value) {
    final error = nameError(value);
    if (error != null) return error;
    return value!.trim().length > boardName
        ? 'Use at most $boardName characters.'
        : null;
  }

  static String nameKey(String value) => value.trim().toLowerCase();

  static String? namedItemError(
    String? value, {
    int limit = categoryName,
    String? originalName,
    Iterable<String> otherNames = const [],
    String kind = 'item',
  }) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'Please enter a name.';
    if (text.length > limit && text != originalName?.trim()) {
      return 'Use at most $limit characters.';
    }
    if (nameKey(text) !=
            (originalName == null ? null : nameKey(originalName)) &&
        otherNames.any((name) => nameKey(name) == nameKey(text))) {
      return 'A $kind with this name already exists.';
    }
    return null;
  }

  /// Preserve legacy collisions only for the same entries and normalized names.
  static String? _duplicateError(
    Iterable<(String, String, String)> rows,
    Iterable<(String, String, String)> previous,
    String kind,
  ) {
    Map<(String, String), int> counts(
      Iterable<(String, String, String)> values,
    ) {
      final result = <(String, String), int>{};
      for (final (scope, _, name) in values) {
        final key = (scope, nameKey(name));
        result[key] = (result[key] ?? 0) + 1;
      }
      return result;
    }

    final old = counts(previous);
    final oldEntries = previous
        .map((row) => (row.$1, row.$2, nameKey(row.$3)))
        .toSet();
    final introduced = rows
        .where((row) => !oldEntries.contains((row.$1, row.$2, nameKey(row.$3))))
        .map((row) => (row.$1, nameKey(row.$3)))
        .toSet();
    for (final entry in counts(rows).entries) {
      if (entry.value > 1 &&
          (entry.value > (old[entry.key] ?? 0) ||
              introduced.contains(entry.key))) {
        return 'A $kind with this name already exists.';
      }
    }
    return null;
  }

  static String? descriptionError(String? value) =>
      (value?.length ?? 0) > description
      ? 'Use at most $description characters.'
      : null;

  static bool validDate(DateTime date) =>
      date.year >= 1 &&
      date.year <= 9999 &&
      date.toUtc().year >= 1 &&
      date.toUtc().year <= 9999;

  static String? validate(
    WorkspaceSnapshot data, {
    WorkspaceSnapshot? previous,
    Set<String> importedBoardIds = const {},
    bool local = false,
  }) {
    // A failed draft may become invalid after a remote change. Local acceptance
    // validates new effects without making that older problem a global lock.
    // The writer always performs the complete validation before transmission.
    final oldRows = local && previous != null
        ? _ValidationRows(previous)
        : null;
    final newRows = oldRows == null ? null : _ValidationRows(data);
    bool unchanged(String kind, String id) =>
        oldRows != null && newRows!.same(oldRows, kind, id);
    bool exceeds(int count, int limit, int? old) =>
        count > limit && !(local && old != null && old > limit);
    if (data.revision < 0 || data.revision >= 9007199254740991) {
      return 'Invalid workspace revision. Refresh and try again.';
    }
    if (data.boards.isEmpty && !(local && previous?.boards.isEmpty == true)) {
      return 'Keep at least one board.';
    }
    if (exceeds(data.boards.length, boards, previous?.boards.length)) {
      return 'You can keep up to $boards boards.';
    }
    if (exceeds(data.subjects.length, subjects, previous?.subjects.length)) {
      return 'You can keep up to $subjects subjects.';
    }
    if (exceeds(data.tasks.length, tasks, previous?.tasks.length)) {
      return 'You can keep up to $tasks tasks.';
    }
    final advance = data.notificationPreferences?.advanceMinutes;
    if (advance != null &&
        (advance < 1 || advance > 10080) &&
        !(local &&
            previous?.notificationPreferences?.advanceMinutes == advance)) {
      return 'Choose a reminder from 1 minute to 7 days.';
    }
    final duplicate =
        _duplicateError(
          data.boards.map((item) => ('', item.id, item.name)),
          previous?.boards.map((item) => ('', item.id, item.name)) ?? const [],
          'board',
        ) ??
        _duplicateError(
          data.subjects.map((item) => (item.boardId, item.id, item.name)),
          previous?.subjects.map(
                (item) => (item.boardId, item.id, item.name),
              ) ??
              const [],
          'subject',
        ) ??
        _duplicateError(
          data.boardTypes.map((item) => (item.boardId, item.id, item.name)),
          previous?.boardTypes.map(
                (item) => (item.boardId, item.id, item.name),
              ) ??
              const [],
          'task type',
        ) ??
        _duplicateError(
          data.typeLists.expand(
            (list) => list.types.map(
              (item) => (list.id, nameKey(item.name), item.name),
            ),
          ),
          previous?.typeLists.expand(
                (list) => list.types.map(
                  (item) => (list.id, nameKey(item.name), item.name),
                ),
              ) ??
              const [],
          'task type',
        );
    if (duplicate != null) return duplicate;
    final boardIds = <String>{};
    final subjectBoards = <String, String>{};
    final typeBoards = <String, String>{};
    final taskIds = <String>{};
    for (final board in data.boards) {
      if (unchanged('boards', board.id)) {
        boardIds.add(board.id);
        continue;
      }
      if (!_id.hasMatch(board.id) ||
          !boardIds.add(board.id) ||
          board.sortOrder < 0 ||
          board.sortOrder > 9007199254740991 ||
          !validDate(board.createdAt) ||
          (data.schemaVersion >= 2 &&
              (board.color < 0 ||
                  board.color > 0xffffffff ||
                  !_validIcon(board.icon)))) {
        return 'Invalid board data. Refresh and try again.';
      }
      // Unchanged legacy names never block unrelated saves or get truncated.
      final unchangedName =
          previous?.boards.any(
            (old) => old.id == board.id && old.name == board.name,
          ) ??
          false;
      final error = unchangedName
          ? nameError(board.name)
          : boardNameError(board.name);
      if (error != null) return 'Board name: $error';
    }
    for (final subject in data.subjects) {
      if (unchanged('subjects', subject.id)) {
        subjectBoards[subject.id] = subject.boardId;
        continue;
      }
      if (!_id.hasMatch(subject.id) ||
          subjectBoards.containsKey(subject.id) ||
          !boardIds.contains(subject.boardId) ||
          subject.color < 0 ||
          subject.color > 0xffffffff) {
        return 'Invalid subject data. Refresh and try again.';
      }
      subjectBoards[subject.id] = subject.boardId;
      final error = nameError(subject.name);
      if (error != null) return 'Subject name: $error';
      if (data.schemaVersion >= 2 &&
          !importedBoardIds.contains(subject.boardId) &&
          subject.name.trim().length > categoryName &&
          !(previous?.subjects.any(
                (old) => old.id == subject.id && old.name == subject.name,
              ) ??
              false)) {
        return 'Subject name: Use at most $categoryName characters.';
      }
    }
    if (data.schemaVersion >= 2) {
      final counts = <String, int>{};
      final previousCounts = <String, int>{};
      for (final subject in data.subjects) {
        counts[subject.boardId] = (counts[subject.boardId] ?? 0) + 1;
      }
      for (final subject in previous?.subjects ?? const []) {
        previousCounts[subject.boardId] =
            (previousCounts[subject.boardId] ?? 0) + 1;
      }
      for (final entry in counts.entries) {
        final old = previousCounts[entry.key] ?? 0;
        if (!importedBoardIds.contains(entry.key) &&
            entry.value > categoriesPerBoard &&
            !(local && old > categoriesPerBoard) &&
            entry.value > old) {
          return 'You can keep up to $categoriesPerBoard subjects per board.';
        }
      }
      final typeCounts = <String, int>{};
      for (final type in data.boardTypes) {
        if (!unchanged('boardTypes', type.id) &&
            (!_id.hasMatch(type.id) ||
                typeBoards.containsKey(type.id) ||
                !boardIds.contains(type.boardId) ||
                !_validIcon(type.icon) ||
                type.sortOrder < 0 ||
                nameError(type.name) != null ||
                type.name.trim().length > categoryName)) {
          return 'Invalid task type data.';
        }
        typeBoards[type.id] = type.boardId;
        typeCounts[type.boardId] = (typeCounts[type.boardId] ?? 0) + 1;
      }
      if (typeCounts.entries.any(
        (entry) => exceeds(
          entry.value,
          categoriesPerBoard,
          previous?.boardTypes.where((t) => t.boardId == entry.key).length,
        ),
      )) {
        return 'You can keep up to $categoriesPerBoard task types per board.';
      }
      final listIds = <String>{};
      if (exceeds(data.typeLists.length, 300, previous?.typeLists.length)) {
        return 'Too many default lists.';
      }
      for (final list in data.typeLists) {
        if (unchanged('typeLists', list.id)) {
          listIds.add(list.id);
          continue;
        }
        if (!_id.hasMatch(list.id) ||
            !listIds.add(list.id) ||
            nameError(list.name) != null ||
            list.name.trim().length > categoryName ||
            list.types.length > categoriesPerBoard ||
            list.types.any(
              (type) =>
                  nameError(type.name) != null ||
                  type.name.trim().length > categoryName ||
                  !_validIcon(type.icon),
            )) {
          return 'Invalid default task type list.';
        }
      }
    }
    for (final task in data.tasks) {
      if (unchanged('tasks', task.id)) {
        taskIds.add(task.id);
        continue;
      }
      if (!_id.hasMatch(task.id) ||
          !taskIds.add(task.id) ||
          !boardIds.contains(task.boardId) ||
          (task.subjectId != null &&
              subjectBoards[task.subjectId] != task.boardId) ||
          (data.schemaVersion >= 2 &&
              task.typeId != null &&
              typeBoards[task.typeId] != task.boardId) ||
          task.typeIndex < 0 ||
          task.typeIndex > 6 ||
          task.priorityIndex < 0 ||
          task.priorityIndex > 2 ||
          (task.reminderMinutes != null &&
              (task.reminderMinutes! < 0 || task.reminderMinutes! > 10080)) ||
          !validDate(task.deadline) ||
          !validDate(task.createdAt)) {
        return 'Invalid task data. Refresh and try again.';
      }
      final error = nameError(task.name) ?? descriptionError(task.description);
      if (error != null) return 'Task: $error';
    }
    if (exceeds(
          data.weeklyItems.length,
          weeklyItems,
          previous?.weeklyItems.length,
        ) ||
        exceeds(
          data.weeklyPlacements.length,
          weeklyPlacements,
          previous?.weeklyPlacements.length,
        )) {
      return 'The weekly planner is full. Remove unused items before adding more.';
    }
    final contentIds = <String>{};
    final linkedTasks = <String>{};
    for (final item in data.weeklyItems) {
      if (unchanged('weeklyItems', item.id)) {
        contentIds.add(item.id);
        if (item.taskId != null) linkedTasks.add(item.taskId!);
        continue;
      }
      if (!_id.hasMatch(item.id) ||
          !contentIds.add(item.id) ||
          nameError(item.name) != null ||
          descriptionError(item.description) != null ||
          (item.priorityIndex == null
              ? item.taskId != null || data.schemaVersion < 5
              : item.priorityIndex! < 0 || item.priorityIndex! > 2) ||
          (item.textColor != null &&
              (item.textColor! < 0xff000000 || item.textColor! > 0xffffffff)) ||
          (item.taskId != null &&
              (!taskIds.contains(item.taskId) ||
                  !linkedTasks.add(item.taskId!)))) {
        return 'Invalid weekly item. Refresh and try again.';
      }
    }
    final placementIds = <String>{};
    final positions = <String>{};
    for (final placement in data.weeklyPlacements) {
      if (unchanged('weeklyPlacements', placement.id)) {
        placementIds.add(placement.id);
        positions.add('${placement.date}:${placement.position}');
        continue;
      }
      try {
        PlanDate.parse(placement.date);
      } catch (_) {
        return 'Invalid planned date.';
      }
      if (!_id.hasMatch(placement.id) ||
          !placementIds.add(placement.id) ||
          !contentIds.contains(placement.itemId) ||
          placement.position < 0 ||
          placement.position > 9007199254740991 ||
          !positions.add('${placement.date}:${placement.position}')) {
        return 'Invalid weekly order. Refresh and try again.';
      }
    }
    final preferences = data.weeklyPreferences;
    if (!(local &&
            jsonEncode(preferences.toJson()) ==
                jsonEncode(previous?.weeklyPreferences.toJson())) &&
        (preferences.firstWeekday < 1 ||
            preferences.firstWeekday > 7 ||
            preferences.defaultPriorityIndex < 0 ||
            preferences.defaultPriorityIndex > 2)) {
      return 'Invalid weekly planner preferences.';
    }
    int size(WorkspaceSnapshot value) => utf8
        .encode(jsonEncode({...value.data, 'revision': value.revision + 1}))
        .length;
    if (size(data) > bytes &&
        !(local && previous != null && size(previous) > bytes)) {
      return 'The workspace is too large. Reduce its size before saving.';
    }
    return null;
  }

  static bool _validIcon(String value) =>
      value.length <= 50 && RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(value);
}

/// Comparing references as well as row values detects new dangling references
/// caused by a parent deletion, and new link/order collisions on unchanged rows.
class _ValidationRows {
  final rows = <String, Map<String, dynamic>>{};
  final links = <String, Set<String>>{};
  final positions = <String, Set<String>>{};
  _ValidationRows(WorkspaceSnapshot snapshot) {
    for (final entry in snapshot.data.entries) {
      if (entry.value is! List) continue;
      for (final raw in entry.value as List) {
        final row = Map<String, dynamic>.from(raw as Map);
        final id = row['id'] as String;
        rows['${entry.key}:$id'] = row;
        if (entry.key == 'weeklyItems' && row['taskId'] != null) {
          links.putIfAbsent(row['taskId'] as String, () => {}).add(id);
        } else if (entry.key == 'weeklyPlacements') {
          positions
              .putIfAbsent('${row['date']}:${row['position']}', () => {})
              .add(id);
        }
      }
    }
  }
  Object? reference(
    Map<String, dynamic> row,
    String field,
    String kind, [
    String? value,
  ]) {
    if (row[field] == null) return null;
    final parent = rows['$kind:${row[field]}'];
    return value == null ? parent != null : parent?[value];
  }

  List<Object?> signature(String kind, Map<String, dynamic> row) =>
      switch (kind) {
        'subjects' || 'boardTypes' => [reference(row, 'boardId', 'boards')],
        'tasks' => [
          reference(row, 'boardId', 'boards'),
          reference(row, 'subjectId', 'subjects', 'boardId'),
          reference(row, 'typeId', 'boardTypes', 'boardId'),
        ],
        'weeklyItems' => [
          reference(row, 'taskId', 'tasks'),
          ...((links[row['taskId']] ?? {}).toList()..sort()),
        ],
        'weeklyPlacements' => [
          reference(row, 'itemId', 'weeklyItems'),
          ...((positions['${row['date']}:${row['position']}'] ?? {}).toList()
            ..sort()),
        ],
        _ => const [],
      };
  bool same(_ValidationRows before, String kind, String id) {
    final key = '$kind:$id';
    final row = rows[key];
    final old = before.rows[key];
    return row != null &&
        old != null &&
        jsonEncode(row) == jsonEncode(old) &&
        jsonEncode(signature(kind, row)) ==
            jsonEncode(before.signature(kind, old));
  }
}
