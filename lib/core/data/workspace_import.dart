import 'package:uuid/uuid.dart';
import 'workspace_snapshot.dart';

/// Preallocates every destination ID once so imported records are immediately
/// usable as parents of later local commands, including across restart.
abstract final class WorkspaceImport {
  static const kinds = [
    'boards',
    'subjects',
    'boardTypes',
    'tasks',
    'weeklyItems',
    'weeklyPlacements',
  ];

  static WorkspaceSnapshot source(WorkspaceSnapshot snapshot) =>
      (snapshot.schemaVersion < 2 ? snapshot.upgraded() : snapshot).copyWith(
        schemaVersion: 5,
      );

  static Map<String, String> allocate(WorkspaceSnapshot snapshot) => {
    for (final kind in kinds)
      for (final row in snapshot.data[kind] as List? ?? const [])
        '$kind:${row['id']}': const Uuid().v4(),
  };

  static WorkspaceSnapshot merge(
    WorkspaceSnapshot base,
    WorkspaceSnapshot source,
    Map<String, String> ids,
  ) {
    final existing = (base.schemaVersion < 2 ? base.upgraded() : base).toJson();
    final imported = source.toJson();
    String mapped(String kind, Object? id) {
      final result = ids['$kind:$id'];
      if (result == null) {
        throw const FormatException('Incomplete import ID map');
      }
      return result;
    }

    final ends = <String, int>{};
    for (final p in base.weeklyPlacements) {
      if ((ends[p.date] ?? -1) < p.position) ends[p.date] = p.position;
    }
    for (final kind in kinds) {
      final old = existing[kind] as List? ?? const [];
      final rows = (imported[kind] as List? ?? const [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
      if (kind == 'weeklyPlacements') {
        rows.sort(
          (a, b) => (a['position'] as int).compareTo(b['position'] as int),
        );
      }
      for (var i = 0; i < rows.length; i++) {
        final row = rows[i];
        row['id'] = mapped(kind, row['id']);
        if (row['boardId'] != null) {
          row['boardId'] = mapped('boards', row['boardId']);
        }
        if (row['subjectId'] != null) {
          row['subjectId'] = mapped('subjects', row['subjectId']);
        }
        if (row['typeId'] != null) {
          row['typeId'] = mapped('boardTypes', row['typeId']);
        }
        if (row['taskId'] != null) {
          row['taskId'] = mapped('tasks', row['taskId']);
        }
        if (row['itemId'] != null) {
          row['itemId'] = mapped('weeklyItems', row['itemId']);
        }
        if (kind == 'boards') row['sortOrder'] = old.length + i;
        if (kind == 'weeklyPlacements') {
          final day = row['date'] as String;
          row['position'] = ends[day] = (ends[day] ?? -1) + 1;
        }
      }
      existing[kind] = [...old, ...rows];
    }
    existing['schemaVersion'] = 5;
    existing['weeklyPreferences'] = base.weeklyPreferences.toJson(
      includeDailyCompletion: true,
    );
    return WorkspaceSnapshot.fromJson(existing);
  }
}
