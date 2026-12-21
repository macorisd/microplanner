import '../../tasks/data/models/task.dart';

/// A planned day is a calendar date, never an instant in a time zone.
abstract final class PlanDate {
  static String key(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  static DateTime parse(String value, {bool checkBounds = true}) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw const FormatException('Invalid planned date');
    }
    final parts = value.split('-').map(int.parse).toList();
    final date = DateTime.utc(parts[0], parts[1], parts[2]);
    if ((checkBounds && (date.year < 1900 || date.year > 2999)) ||
        key(date) != value) {
      throw const FormatException('Invalid planned date');
    }
    return date;
  }

  static DateTime add(DateTime date, int days) =>
      DateTime.utc(date.year, date.month, date.day + days);

  static DateTime start(DateTime date, int firstWeekday) =>
      add(date, -((date.weekday - firstWeekday + 7) % 7));

  static int isoWeek(DateTime date) {
    final thursday = add(date, 4 - date.weekday);
    final first = DateTime.utc(thursday.year, 1, 4);
    return 1 + thursday.difference(add(first, 4 - first.weekday)).inDays ~/ 7;
  }

  static String isoLabel(DateTime start) {
    String week(DateTime date) =>
        '${add(date, 4 - date.weekday).year}-W${isoWeek(date).toString().padLeft(2, '0')}';
    final first = week(start);
    final last = week(add(start, 6));
    return 'ISO $first${first == last ? '' : ' / $last'}';
  }
}

const _unset = Object();

/// Shared content. For a board link, task fields resolve from the canonical task.
/// The saved fields are also useful when atomically detaching a deleted source.
class WeeklyItem {
  const WeeklyItem({
    required this.id,
    required this.name,
    this.taskId,
    this.description,
    this.priorityIndex,
    this.isCompleted = false,
    this.textColor,
  });
  final String id;
  final String? taskId;
  final String name;
  final String? description;
  final int? priorityIndex;
  final bool isCompleted;
  final int? textColor;

  factory WeeklyItem.fromTask(String id, Task task, {int? textColor}) =>
      WeeklyItem(
        id: id,
        taskId: task.id,
        name: task.name,
        description: task.description,
        priorityIndex: task.priorityIndex,
        isCompleted: task.isCompleted,
        textColor: textColor,
      );

  factory WeeklyItem.fromJson(Map<String, dynamic> json) => WeeklyItem(
    id: json['id'] as String,
    taskId: json['taskId'] as String?,
    name: json['name'] as String,
    description: json['description'] as String?,
    priorityIndex: json['priorityIndex'] as int?,
    isCompleted: json['isCompleted'] as bool,
    textColor: json['textColor'] as int?,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'taskId': taskId,
    'name': name,
    'description': description,
    'priorityIndex': priorityIndex,
    'isCompleted': isCompleted,
    'textColor': textColor,
  };

  WeeklyItem copyWith({
    String? id,
    Object? taskId = _unset,
    String? name,
    Object? description = _unset,
    Object? priorityIndex = _unset,
    bool? isCompleted,
    Object? textColor = _unset,
  }) => WeeklyItem(
    id: id ?? this.id,
    taskId: identical(taskId, _unset) ? this.taskId : taskId as String?,
    name: name ?? this.name,
    description: identical(description, _unset)
        ? this.description
        : description as String?,
    priorityIndex: identical(priorityIndex, _unset)
        ? this.priorityIndex
        : priorityIndex as int?,
    isCompleted: isCompleted ?? this.isCompleted,
    textColor: identical(textColor, _unset)
        ? this.textColor
        : textColor as int?,
  );
}

class WeeklyPlacement {
  const WeeklyPlacement({
    required this.id,
    required this.itemId,
    required this.date,
    required this.position,
    this.isCompleted = false,
  });
  final String id;
  final String itemId;
  final String date;
  final int position;
  final bool isCompleted;

  factory WeeklyPlacement.fromJson(
    Map<String, dynamic> json, {
    bool legacyCompleted = false,
  }) => WeeklyPlacement(
    id: json['id'] as String,
    itemId: json['itemId'] as String,
    date: json['date'] as String,
    position: json['position'] as int,
    isCompleted: json['isCompleted'] as bool? ?? legacyCompleted,
  );
  Map<String, dynamic> toJson({bool includeDailyCompletion = true}) => {
    'id': id,
    'itemId': itemId,
    'date': date,
    'position': position,
    if (includeDailyCompletion) 'isCompleted': isCompleted,
  };
  WeeklyPlacement copyWith({String? date, int? position, bool? isCompleted}) =>
      WeeklyPlacement(
        id: id,
        itemId: itemId,
        date: date ?? this.date,
        position: position ?? this.position,
        isCompleted: isCompleted ?? this.isCompleted,
      );
}

class WeeklyPreferences {
  const WeeklyPreferences({
    this.firstWeekday = 1,
    this.showCompleted = true,
    this.showWeekNumbers = false,
    this.defaultPriorityIndex = 1,
    this.openLastWeek = false,
    this.completeLinkedItems = true,
    this.showCompletedDeadlines = true,
    this.rememberLastView = true,
    this.rememberFlippedDays = false,
  });
  final int firstWeekday;
  final bool showCompleted;
  final bool showWeekNumbers;
  // Retained for old cached/queued workspaces only; new items have no priority.
  final int defaultPriorityIndex;
  final bool openLastWeek;
  final bool completeLinkedItems;
  final bool showCompletedDeadlines;
  final bool rememberLastView;
  final bool rememberFlippedDays;

  factory WeeklyPreferences.fromJson(Map<String, dynamic> json) =>
      WeeklyPreferences(
        firstWeekday: json['firstWeekday'] as int,
        showCompleted: json['showCompleted'] as bool,
        showWeekNumbers: json['showWeekNumbers'] as bool,
        defaultPriorityIndex: json['defaultPriorityIndex'] as int,
        openLastWeek: json['openLastWeek'] as bool,
        completeLinkedItems: json['completeLinkedItems'] as bool? ?? true,
        showCompletedDeadlines: json['showCompletedDeadlines'] as bool? ?? true,
        rememberLastView: json['rememberLastView'] as bool? ?? true,
        rememberFlippedDays:
            (json['rememberLastView'] as bool? ?? true) &&
            (json['rememberFlippedDays'] as bool? ?? false),
      );
  Map<String, dynamic> toJson({bool includeDailyCompletion = true}) => {
    'firstWeekday': firstWeekday,
    // Kept only for compatibility with the deployed schema; headers are fixed.
    'highlightDays': const <int>[],
    'showCompleted': showCompleted,
    'showWeekNumbers': showWeekNumbers,
    'defaultPriorityIndex': defaultPriorityIndex,
    'openLastWeek': openLastWeek,
    if (includeDailyCompletion) 'completeLinkedItems': completeLinkedItems,
    'showCompletedDeadlines': showCompletedDeadlines,
    'rememberLastView': rememberLastView,
    'rememberFlippedDays': rememberLastView && rememberFlippedDays,
  };
  WeeklyPreferences copyWith({
    int? firstWeekday,
    bool? showCompleted,
    bool? showWeekNumbers,
    int? defaultPriorityIndex,
    bool? openLastWeek,
    bool? completeLinkedItems,
    bool? showCompletedDeadlines,
    bool? rememberLastView,
    bool? rememberFlippedDays,
  }) => WeeklyPreferences(
    firstWeekday: firstWeekday ?? this.firstWeekday,
    showCompleted: showCompleted ?? this.showCompleted,
    showWeekNumbers: showWeekNumbers ?? this.showWeekNumbers,
    defaultPriorityIndex: defaultPriorityIndex ?? this.defaultPriorityIndex,
    openLastWeek: openLastWeek ?? this.openLastWeek,
    completeLinkedItems: completeLinkedItems ?? this.completeLinkedItems,
    showCompletedDeadlines:
        showCompletedDeadlines ?? this.showCompletedDeadlines,
    rememberLastView: rememberLastView ?? this.rememberLastView,
    rememberFlippedDays:
        (rememberLastView ?? this.rememberLastView) &&
        (rememberFlippedDays ?? this.rememberFlippedDays),
  );
}
