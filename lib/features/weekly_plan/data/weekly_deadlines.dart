import '../../../core/data/workspace_snapshot.dart';
import '../../tasks/data/models/task.dart';
import 'weekly_plan.dart';

/// A read-only calendar index of the latest working tasks, never placements.
class WeeklyDeadlines {
  WeeklyDeadlines(WorkspaceSnapshot data) {
    final boards = data.boards.map((board) => board.id).toSet();
    for (final task in data.tasks) {
      if (!boards.contains(task.boardId)) continue;
      final date = task.deadline.toLocal();
      if (date.year < 1900 || date.year > 2999) continue;
      (_days[PlanDate.key(date)] ??= []).add(task);
    }
    for (final tasks in _days.values) {
      tasks.sort(compare);
    }
  }
  final Map<String, List<Task>> _days = {};
  List<Task> day(String date) => _days[date] ?? const [];

  static int compare(Task a, Task b) {
    var order = a.deadline.compareTo(b.deadline);
    if (order != 0) return order;
    order = b.priorityIndex.compareTo(a.priorityIndex);
    if (order != 0) return order;
    order = a.createdAt.compareTo(b.createdAt);
    return order != 0 ? order : a.id.compareTo(b.id);
  }
}
