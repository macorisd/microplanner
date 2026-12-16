import '../../tasks/data/models/task.dart';

/// Calendar-day grouping keeps all of today's completed work together.
List<Task> orderedWeeklyTasks(Iterable<Task> tasks, DateTime now) {
  final local = now.toLocal();
  final today = DateTime(local.year, local.month, local.day);
  return tasks.toList()..sort((a, b) {
    if (a.isCompleted != b.isCompleted) return a.isCompleted ? 1 : -1;
    var order = 0;
    if (a.isCompleted) {
      final aPast = a.deadline.toLocal().isBefore(today);
      final bPast = b.deadline.toLocal().isBefore(today);
      if (aPast != bPast) return aPast ? 1 : -1;
      order = aPast
          ? b.deadline.compareTo(a.deadline)
          : a.deadline.compareTo(b.deadline);
    } else {
      order = a.deadline.compareTo(b.deadline);
    }
    if (order != 0) return order;
    order = b.priorityIndex.compareTo(a.priorityIndex);
    if (order != 0) return order;
    order = a.createdAt.compareTo(b.createdAt);
    return order != 0 ? order : a.id.compareTo(b.id);
  });
}
