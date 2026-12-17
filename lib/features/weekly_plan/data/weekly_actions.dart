import 'package:uuid/uuid.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/data/workspace_controller.dart';
import '../../../core/data/workspace_delta.dart';
import '../../../core/data/workspace_snapshot.dart';
import '../../tasks/data/models/task.dart';
import 'weekly_plan.dart';

abstract final class WeeklyData {
  static String retentionNotice(WorkspaceSnapshot data, Set<String> taskIds) {
    final content = data.weeklyItems
        .where((item) => taskIds.contains(item.taskId))
        .map((item) => item.id)
        .toSet();
    final count = data.weeklyPlacements
        .where((p) => content.contains(p.itemId))
        .length;
    return count == 0
        ? ''
        : ' $count planned ${count == 1 ? 'appearance will' : 'appearances will'} be kept as items without a board.';
  }

  static WeeklyItem resolve(WorkspaceSnapshot data, WeeklyItem item) {
    final task = data.tasks.where((task) => task.id == item.taskId).firstOrNull;
    return task == null
        ? item
        : WeeklyItem.fromTask(item.id, task, textColor: item.textColor);
  }

  static int color(WorkspaceSnapshot data, WeeklyItem item) {
    if (item.textColor != null) return item.textColor!;
    final task = data.tasks.where((task) => task.id == item.taskId).firstOrNull;
    return data.boards
            .where((board) => board.id == task?.boardId)
            .firstOrNull
            ?.color ??
        0xff000000;
  }

  static List<WeeklyPlacement> day(WorkspaceSnapshot data, String date) =>
      data.weeklyPlacements.where((p) => p.date == date).toList()..sort((a, b) {
        final order = a.position.compareTo(b.position);
        return order != 0 ? order : a.id.compareTo(b.id);
      });

  static WorkspaceSnapshot order(
    WorkspaceSnapshot data,
    Map<String, List<WeeklyPlacement>> days,
  ) => data.copyWith(
    weeklyPlacements: [
      ...data.weeklyPlacements.where(
        (placement) => !days.containsKey(placement.date),
      ),
      for (final entry in days.entries)
        for (var i = 0; i < entry.value.length; i++)
          entry.value[i].copyWith(date: entry.key, position: i),
    ],
  );

  static WorkspaceSnapshot? move(
    WorkspaceSnapshot data,
    String id,
    String date, {
    String? beforeId,
  }) {
    PlanDate.parse(date);
    final placement = data.weeklyPlacements
        .where((p) => p.id == id)
        .firstOrNull;
    if (placement == null || beforeId == id) return null;
    final origin = day(data, placement.date)..removeWhere((p) => p.id == id);
    final target = placement.date == date ? origin : day(data, date);
    final index = beforeId == null
        ? target.length
        : target.indexWhere((p) => p.id == beforeId);
    if (index < 0) return null;
    target.insert(index, placement.copyWith(date: date));
    return order(data, {placement.date: origin, date: target});
  }

  static WorkspaceSnapshot? duplicate(
    WorkspaceSnapshot data,
    String placementId,
    bool linked, {
    required String newItemId,
    required String newPlacementId,
  }) {
    final placement = data.weeklyPlacements
        .where((p) => p.id == placementId)
        .firstOrNull;
    final original = data.weeklyItems
        .where((i) => i.id == placement?.itemId)
        .firstOrNull;
    if (placement == null || original == null) return null;
    final content = resolve(data, original);
    final copy = linked
        ? original
        : content.copyWith(
            id: newItemId,
            taskId: null,
            textColor: color(data, original),
          );
    final rows = day(data, placement.date);
    rows.insert(
      rows.indexWhere((p) => p.id == placementId) + 1,
      WeeklyPlacement(
        id: newPlacementId,
        itemId: copy.id,
        date: placement.date,
        position: 0,
        isCompleted: placement.isCompleted,
      ),
    );
    return order(
      data.copyWith(weeklyItems: [...data.weeklyItems, if (!linked) copy]),
      {placement.date: rows},
    );
  }

  static WorkspaceSnapshot? remove(WorkspaceSnapshot data, String placementId) {
    final placement = data.weeklyPlacements
        .where((p) => p.id == placementId)
        .firstOrNull;
    if (placement == null) return null;
    final remaining = data.weeklyPlacements
        .where((p) => p.id != placementId)
        .toList();
    final used = remaining.map((p) => p.itemId).toSet();
    final next = data.copyWith(
      weeklyPlacements: remaining,
      weeklyItems: data.weeklyItems
          .where((item) => used.contains(item.id))
          .toList(),
    );
    return order(next, {placement.date: day(next, placement.date)});
  }
}

/// Commands use the existing secure outbox, account isolation and delta rebasing.
class WeeklyActions {
  WeeklyActions(this.workspace) : _owner = workspace.ownerId;
  final WorkspaceController workspace;
  final String? _owner;
  bool get active => _owner != null && workspace.ownerId == _owner;
  WorkspaceSnapshot get data =>
      workspace.outbox?.projected ?? workspace.snapshot;
  String _id() => const Uuid().v4();

  bool itemLocked(String itemId) {
    final taskId = data.weeklyItems
        .where((i) => i.id == itemId)
        .firstOrNull
        ?.taskId;
    return !active ||
        !workspace.canWrite ||
        (workspace.outbox?.operations.any(
              (operation) =>
                  operation.failure == null &&
                  operation.delta.items.any(
                    (change) =>
                        (change.kind == 'weeklyItems' && change.id == itemId) ||
                        (change.kind == 'tasks' && change.id == taskId),
                  ),
            ) ??
            false);
  }

  bool dayLocked(String date) =>
      !active ||
      !workspace.canWrite ||
      (workspace.outbox?.operations.any(
            (operation) =>
                operation.failure == null &&
                operation.delta.items.any(
                  (change) =>
                      change.kind == 'weeklyPlacements' &&
                      (change.before?['date'] == date ||
                          change.after?['date'] == date),
                ),
          ) ??
          false);

  Future<bool> create(String date, WeeklyItem item) {
    if (dayLocked(date)) return Future.value(false);
    PlanDate.parse(date);
    final placementId = _id();
    return workspace.mutate(
      (s) =>
          WeeklyData.order(s.copyWith(weeklyItems: [...s.weeklyItems, item]), {
            date: [
              ...WeeklyData.day(s, date),
              WeeklyPlacement(
                id: placementId,
                itemId: item.id,
                date: date,
                position: 0,
                isCompleted: item.isCompleted,
              ),
            ],
          }),
    );
  }

  Future<bool> schedule(String taskId, String date) {
    if (dayLocked(date) ||
        (workspace.outbox?.pendingTaskIds.contains(taskId) ?? false)) {
      return Future.value(false);
    }
    PlanDate.parse(date);
    final itemId = _id();
    final placementId = _id();
    return workspace.mutate((s) {
      final task = s.tasks.where((t) => t.id == taskId).firstOrNull;
      if (task == null) return null;
      final existing = s.weeklyItems
          .where((i) => i.taskId == taskId)
          .firstOrNull;
      final item = existing ?? WeeklyItem.fromTask(itemId, task);
      return WeeklyData.order(
        s.copyWith(weeklyItems: [...s.weeklyItems, if (existing == null) item]),
        {
          date: [
            ...WeeklyData.day(s, date),
            WeeklyPlacement(
              id: placementId,
              itemId: item.id,
              date: date,
              position: 0,
              isCompleted:
                  task.isCompleted && s.weeklyPreferences.completeLinkedItems,
            ),
          ],
        },
      );
    });
  }

  Future<bool> move(String placementId, String date, {String? beforeId}) {
    if (beforeId == placementId) return Future.value(true);
    final placement = data.weeklyPlacements
        .where((p) => p.id == placementId)
        .firstOrNull;
    if (placement == null ||
        itemLocked(placement.itemId) ||
        dayLocked(placement.date) ||
        dayLocked(date)) {
      return Future.value(false);
    }
    if (placement.date == date) {
      final rows = WeeklyData.day(data, date);
      final index = rows.indexWhere((row) => row.id == placementId);
      if ((beforeId == null && index == rows.length - 1) ||
          (index + 1 < rows.length && rows[index + 1].id == beforeId)) {
        return Future.value(true);
      }
    }
    return workspace.mutate(
      (s) => WeeklyData.move(s, placementId, date, beforeId: beforeId),
    );
  }

  Future<bool> duplicate(String placementId, bool linked) {
    final placement = data.weeklyPlacements
        .where((p) => p.id == placementId)
        .firstOrNull;
    if (placement == null ||
        itemLocked(placement.itemId) ||
        dayLocked(placement.date)) {
      return Future.value(false);
    }
    final contentId = _id();
    final placementCopyId = _id();
    return workspace.mutate(
      (s) => WeeklyData.duplicate(
        s,
        placementId,
        linked,
        newItemId: contentId,
        newPlacementId: placementCopyId,
      ),
    );
  }

  Future<bool> remove(String placementId) {
    final placement = data.weeklyPlacements
        .where((p) => p.id == placementId)
        .firstOrNull;
    if (placement == null ||
        itemLocked(placement.itemId) ||
        dayLocked(placement.date)) {
      return Future.value(false);
    }
    return workspace.mutate((s) => WeeklyData.remove(s, placementId));
  }

  Future<bool> save(
    WorkspaceSnapshot original,
    WeeklyItem edited, {
    String? placementId,
    String? date,
    bool? duplicateLinked,
  }) {
    if (itemLocked(edited.id)) return Future.value(false);
    final source = original.weeklyItems
        .where((i) => i.id == edited.id)
        .firstOrNull;
    final current = data.weeklyItems
        .where((i) => i.id == edited.id)
        .firstOrNull;
    if (source == null ||
        source.taskId != edited.taskId ||
        current?.taskId != edited.taskId ||
        current == null) {
      return Future.value(false);
    }
    final task = original.tasks.where((t) => t.id == source.taskId).firstOrNull;
    if (task != null && edited.priorityIndex == null) {
      return Future.value(false);
    }
    final updatedTask = task?.copyWith(
      name: edited.name,
      description: edited.description,
      priority: TaskPriority.values[edited.priorityIndex!],
    );
    var next = original.copyWith(
      weeklyItems: original.weeklyItems
          .map(
            (i) => i.id == edited.id
                ? edited.copyWith(isCompleted: source.isCompleted)
                : i,
          )
          .toList(),
      weeklyPlacements: original.weeklyPlacements
          .map(
            (p) => p.id == placementId
                ? p.copyWith(isCompleted: edited.isCompleted)
                : p,
          )
          .toList(),
      tasks: original.tasks
          .map((t) => t.id == updatedTask?.id ? updatedTask! : t)
          .toList(),
    );
    if (placementId != null && date != null) {
      final placement = original.weeklyPlacements
          .where((p) => p.id == placementId)
          .firstOrNull;
      if (placement == null || dayLocked(placement.date) || dayLocked(date)) {
        return Future.value(false);
      }
      if (placement.date != date) {
        next = WeeklyData.move(next, placementId, date)!;
      }
    }
    if (duplicateLinked != null && placementId != null) {
      final placement = next.weeklyPlacements.firstWhere(
        (p) => p.id == placementId,
      );
      if (dayLocked(placement.date)) return Future.value(false);
      next = WeeklyData.duplicate(
        next,
        placementId,
        duplicateLinked,
        newItemId: _id(),
        newPlacementId: _id(),
      )!;
    }
    return workspace.applyDelta(WorkspaceDelta.between(original, next));
  }

  Future<bool> saveTask(
    WorkspaceSnapshot original,
    Task updated,
    String itemId,
    int? color, {
    String? placementId,
    String? date,
    bool? appearanceCompleted,
  }) {
    if (itemLocked(itemId) ||
        !data.weeklyItems.any(
          (i) => i.id == itemId && i.taskId == updated.id,
        )) {
      return Future.value(false);
    }
    var next = original.copyWith(
      tasks: original.tasks
          .map((t) => t.id == updated.id ? updated : t)
          .toList(),
      weeklyItems: original.weeklyItems
          .map((i) => i.id == itemId ? i.copyWith(textColor: color) : i)
          .toList(),
      weeklyPlacements: [
        for (final p in original.weeklyPlacements)
          p.id == placementId && appearanceCompleted != null
              ? p.copyWith(isCompleted: appearanceCompleted)
              : p,
      ],
    );
    if (placementId != null && date != null) {
      final placement = original.weeklyPlacements
          .where((p) => p.id == placementId)
          .firstOrNull;
      if (placement == null || dayLocked(placement.date) || dayLocked(date)) {
        return Future.value(false);
      }
      if (placement.date != date) {
        next = WeeklyData.move(next, placementId, date)!;
      }
    }
    return workspace.applyDelta(WorkspaceDelta.between(original, next));
  }

  Future<bool> unlink(String placementId) {
    final placement = data.weeklyPlacements
        .where((p) => p.id == placementId)
        .firstOrNull;
    if (placement == null ||
        itemLocked(placement.itemId) ||
        dayLocked(placement.date)) {
      return Future.value(false);
    }
    return workspace.mutate((current) {
      final stored = current.weeklyItems
          .where((i) => i.id == placement.itemId)
          .firstOrNull;
      if (stored == null || stored.taskId == null) return null;
      final content = WeeklyData.resolve(
        current,
        stored,
      ).copyWith(taskId: null, textColor: WeeklyData.color(current, stored));
      return current.copyWith(
        weeklyItems: [
          for (final item in current.weeklyItems)
            item.id == stored.id ? content : item,
        ],
      );
    });
  }

  Future<bool> convert(
    WorkspaceSnapshot original,
    WeeklyItem edited,
    Task created, {
    String? placementId,
    String? date,
    bool? isCompleted,
  }) {
    if (itemLocked(edited.id) || edited.taskId != null) {
      return Future.value(false);
    }
    final task = created.copyWith(
      isCompleted: isCompleted ?? created.isCompleted,
    );
    final content = WeeklyItem.fromTask(
      edited.id,
      task,
      textColor: edited.textColor,
    );
    var next = original.copyWith(
      tasks: [...original.tasks, task],
      weeklyItems: original.weeklyItems
          .map((i) => i.id == edited.id ? content : i)
          .toList(),
    );
    if (placementId != null && date != null) {
      final placement = original.weeklyPlacements
          .where((p) => p.id == placementId)
          .firstOrNull;
      if (placement == null || dayLocked(placement.date) || dayLocked(date)) {
        return Future.value(false);
      }
      if (placement.date != date) {
        next = WeeklyData.move(next, placementId, date)!;
      }
    }
    return workspace.applyDelta(WorkspaceDelta.between(original, next));
  }

  Future<bool> preferences(WeeklyPreferences preferences) => active
      ? workspace.mutate((s) => s.copyWith(weeklyPreferences: preferences))
      : Future.value(false);

  Future<bool> toggleCompletion(String placementId) {
    final placement = data.weeklyPlacements
        .where((p) => p.id == placementId)
        .firstOrNull;
    if (placement == null ||
        itemLocked(placement.itemId) ||
        dayLocked(placement.date)) {
      return Future.value(false);
    }
    return workspace.mutate(
      (s) => s.copyWith(
        weeklyPlacements: [
          for (final p in s.weeklyPlacements)
            p.id == placementId ? p.copyWith(isCompleted: !p.isCompleted) : p,
        ],
      ),
    );
  }
}
