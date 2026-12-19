import 'workspace_delta.dart';
import 'workspace_limits.dart';
import 'workspace_snapshot.dart';

/// A durable command captures its own values and stable references. Presentation
/// drafts can be replayed freely; the network compiler always uses strict checks.
abstract final class WorkspaceIntent {
  /// Positional renumbering of neighbors is an effect of an ordered move, not
  /// an edit to those neighbors. It must not resurrect a later removed row or
  /// create a dependency/conflict when recovering the actual moved records.
  static WorkspaceDelta semanticDelta(WorkspaceDelta delta) => WorkspaceDelta([
    for (final item in delta.items)
      if (item.before == null ||
          item.after == null ||
          !['boards', 'weeklyPlacements'].contains(item.kind))
        item
      else if (!WorkspaceDelta.equal(item.before, {
        ...item.after!,
        if (item.kind == 'boards') 'sortOrder': item.before!['sortOrder'],
        if (item.kind == 'weeklyPlacements')
          'position': item.before!['position'],
      }))
        WorkspaceDeltaItem(item.kind, item.id, item.before, {
          ...item.after!,
          if (item.kind == 'boards') 'sortOrder': item.before!['sortOrder'],
          if (item.kind == 'weeklyPlacements')
            'position': item.before!['position'],
        }),
  ]);
  static Map<String, Map<String, dynamic>> rows(WorkspaceSnapshot snapshot) {
    final data = snapshot.data;
    return {
      for (final kind in WorkspaceDelta.kinds)
        for (final row
            in data[kind] is Map
                ? [
                    {'id': 'notifications', ...data[kind] as Map},
                  ]
                : data[kind] as List? ?? const [])
          '$kind:${row['id']}': Map<String, dynamic>.from(row as Map),
    };
  }

  static Set<String> references(WorkspaceDeltaItem item) {
    final row = item.after;
    if (row == null) return {};
    return {
      if (row['boardId'] case final String id) 'boards:$id',
      if (row['subjectId'] case final String id) 'subjects:$id',
      if (row['typeId'] case final String id) 'boardTypes:$id',
      if (row['taskId'] case final String id) 'tasks:$id',
      if (row['itemId'] case final String id) 'weeklyItems:$id',
    };
  }

  static bool dependsOn(
    WorkspaceDelta later,
    WorkspaceDelta earlier, {
    List<WorkspaceOrder>? laterOrder,
    List<WorkspaceOrder>? earlierOrder,
  }) {
    Set<String> fields(WorkspaceDeltaItem item, List<WorkspaceOrder>? order) {
      final result = item.fields;
      if (order != null &&
          !order.any((o) => o.kind == item.kind && o.id == item.id)) {
        if (item.kind == 'boards') result.remove('sortOrder');
        if (item.kind == 'weeklyPlacements') result.remove('position');
      }
      return result;
    }

    final prior = {for (final item in earlier.items) item.key: item};
    for (final item in later.items) {
      final writing = fields(item, laterOrder);
      if (writing.isEmpty) continue;
      final old = prior[item.key];
      final previousFields = old == null
          ? <String>{}
          : fields(old, earlierOrder);
      if (old != null &&
          (previousFields.contains('*') ||
              writing.contains('*') && previousFields.isNotEmpty ||
              previousFields.any(writing.contains))) {
        return true;
      }
      for (final ref in references(item)) {
        final producer = prior[ref];
        if (producer != null &&
            (producer.before == null ||
                producer.after == null ||
                producer.fields.contains('*'))) {
          return true;
        }
      }
      // Completing a task reads the propagation preference and its linked group.
      if (item.kind == 'tasks' &&
          item.fields.contains('isCompleted') &&
          earlier.items.any(
            (old) =>
                old.kind == 'weeklyPreferences' ||
                old.kind == 'weeklyItems' && old.after?['taskId'] == item.id,
          )) {
        return true;
      }
    }
    for (final order in laterOrder ?? <WorkspaceOrder>[]) {
      if (order.checkPosition &&
          (earlierOrder ?? <WorkspaceOrder>[]).any(
            (o) =>
                o.kind == order.kind &&
                [order.id, order.previousId, order.followingId].contains(o.id),
          )) {
        return true;
      }
      final anchor = order.successors.firstOrNull;
      final producer = prior['${order.kind}:$anchor'];
      if (producer != null &&
          (producer.before == null ||
              producer.after == null ||
              producer.fields.contains('date'))) {
        return true;
      }
    }
    return false;
  }

  /// Parent rows are recovery context only and never sent as implicit creations.
  static List<WorkspaceDeltaItem> context(
    WorkspaceSnapshot before,
    WorkspaceDelta delta,
  ) {
    final all = rows(before);
    final needed = <String>{};
    final pending = <String>[
      for (final item in delta.items) ...references(item),
    ];
    while (pending.isNotEmpty) {
      final key = pending.removeLast();
      if (!needed.add(key)) continue;
      final row = all[key];
      if (row == null) continue;
      final split = key.indexOf(':');
      pending.addAll(
        references(
          WorkspaceDeltaItem(
            key.substring(0, split),
            key.substring(split + 1),
            null,
            row,
          ),
        ),
      );
    }
    return [
      for (final key in needed)
        if (all[key] case final Map<String, dynamic> row)
          WorkspaceDeltaItem(
            key.substring(0, key.indexOf(':')),
            key.substring(key.indexOf(':') + 1),
            null,
            row,
          ),
    ];
  }

  static WorkspaceSnapshot project(
    WorkspaceSnapshot base,
    WorkspaceDelta delta,
    List<WorkspaceDeltaItem> context,
  ) {
    final present = rows(base);
    final missing = [
      for (final row in context)
        if (!present.containsKey(row.key)) row,
    ];
    final hydrated = missing.isEmpty
        ? base
        : WorkspaceDelta(missing).apply(base, draft: true) ?? base;
    return delta.apply(hydrated, draft: true) ?? hydrated;
  }

  /// Minimal stable-ID moves, with surviving successor anchors. Updating one
  /// day never replays positional numbers over another device's insertions.
  static List<WorkspaceOrder> ordering(
    WorkspaceSnapshot before,
    WorkspaceSnapshot after,
    WorkspaceDelta delta,
  ) {
    final result = <WorkspaceOrder>[];
    final days = <String>{
      for (final item in delta.items)
        if (item.kind == 'weeklyPlacements') ...{
          if (item.before?['date'] case final String date) date,
          if (item.after?['date'] case final String date) date,
        },
    };
    List<String> day(WorkspaceSnapshot s, String date) {
      final rows = s.weeklyPlacements.where((p) => p.date == date).toList()
        ..sort((a, b) => a.position.compareTo(b.position));
      return rows.map((p) => p.id).toList();
    }

    void moves(String kind, String? date, List<String> old, List<String> next) {
      final keep = _stable(old, next);
      // Reverse application establishes successor anchors before their movers.
      for (var i = next.length - 1; i >= 0; i--) {
        if (!keep.contains(next[i])) {
          final originalDate = kind == 'boards'
              ? null
              : before.weeklyPlacements
                    .where((p) => p.id == next[i])
                    .firstOrNull
                    ?.date;
          final source = kind == 'boards'
              ? old
              : originalDate == null
              ? <String>[]
              : day(before, originalDate);
          final index = source.indexOf(next[i]);
          result.add(
            WorkspaceOrder(
              kind,
              next[i],
              date,
              next.sublist(i + 1),
              checkPosition: index >= 0,
              originDate: originalDate,
              previousId: index > 0 ? source[index - 1] : null,
              followingId: index >= 0 && index + 1 < source.length
                  ? source[index + 1]
                  : null,
            ),
          );
        }
      }
    }

    for (final date in days) {
      moves('weeklyPlacements', date, day(before, date), day(after, date));
    }
    if (delta.items.any(
      (item) =>
          item.kind == 'boards' &&
          (item.before == null ||
              item.after == null ||
              item.fields.contains('sortOrder')),
    )) {
      List<String> boards(WorkspaceSnapshot s) =>
          (s.boards.toList()
                ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)))
              .map((b) => b.id)
              .toList();
      moves('boards', null, boards(before), boards(after));
    }
    return result;
  }

  // Longest increasing subsequence, O(n log n), rather than a quadratic diff.
  static Set<String> _stable(List<String> old, List<String> next) {
    final positions = {for (var i = 0; i < old.length; i++) old[i]: i};
    final tails = <int>[];
    final indices = <int>[];
    final previous = List<int>.filled(next.length, -1);
    for (var i = 0; i < next.length; i++) {
      final value = positions[next[i]];
      if (value == null) continue;
      var lo = 0;
      var hi = tails.length;
      while (lo < hi) {
        final mid = (lo + hi) ~/ 2;
        if (tails[mid] < value) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      if (lo > 0) previous[i] = indices[lo - 1];
      if (lo == tails.length) {
        tails.add(value);
        indices.add(i);
      } else {
        tails[lo] = value;
        indices[lo] = i;
      }
    }
    final keep = <String>{};
    var cursor = indices.isEmpty ? -1 : indices.last;
    while (cursor >= 0) {
      keep.add(next[cursor]);
      cursor = previous[cursor];
    }
    return keep;
  }

  static WorkspaceSnapshot? compile(
    WorkspaceSnapshot base,
    WorkspaceDelta delta,
    List<WorkspaceOrder> orders, {
    bool draft = false,
    bool validate = true,
    bool completeCreatedTasks = true,
    Set<String> importedBoardIds = const {},
  }) {
    final ordered =
        orders.isNotEmpty ||
        delta.items.any(
          (item) =>
              item.kind == 'weeklyPlacements' ||
              item.kind == 'boards' &&
                  (item.before == null ||
                      item.after == null ||
                      item.fields.contains('sortOrder')),
        );
    if (!ordered) {
      return delta.apply(
        base,
        draft: draft,
        validate: validate,
        completeCreatedTasks: completeCreatedTasks,
        importedBoardIds: importedBoardIds,
      );
    }
    final currentRows = rows(base);
    final stripped = WorkspaceDelta([
      for (final item in semanticDelta(delta).items)
        WorkspaceDeltaItem(
          item.kind,
          item.id,
          item.before != null &&
                  item.after == null &&
                  ['boards', 'weeklyPlacements'].contains(item.kind)
              ? {
                  ...item.before!,
                  if (item.kind == 'boards')
                    'sortOrder':
                        currentRows[item.key]?['sortOrder'] ??
                        item.before!['sortOrder'],
                  if (item.kind == 'weeklyPlacements')
                    'position':
                        currentRows[item.key]?['position'] ??
                        item.before!['position'],
                }
              : item.before,
          item.after == null || item.before == null
              ? item.after
              : {
                  ...item.after!,
                  if (item.kind == 'weeklyPlacements')
                    'position': item.before!['position'],
                  if (item.kind == 'weeklyPlacements' &&
                      orders.any((o) => o.kind == item.kind && o.id == item.id))
                    'date': item.before!['date'],
                  if (item.kind == 'boards')
                    'sortOrder': item.before!['sortOrder'],
                },
        ),
    ]);
    final next = stripped.apply(
      base,
      validate: false,
      draft: draft,
      completeCreatedTasks: completeCreatedTasks,
    );
    if (next == null) return null;
    final data = next.toJson();
    for (final kind in ['boards', 'weeklyPlacements']) {
      final all = (data[kind] as List? ?? const [])
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList();
      final field = kind == 'boards' ? 'sortOrder' : 'position';
      final scopes = <String?, List<Map<String, dynamic>>>{};
      for (final row in all) {
        final scope = kind == 'boards' ? null : row['date'] as String;
        scopes.putIfAbsent(scope, () => []).add(row);
      }
      for (final rows in scopes.values) {
        rows.sort((a, b) => (a[field] as int).compareTo(b[field] as int));
      }
      for (final order in orders.where((o) => o.kind == kind)) {
        final row = all.where((r) => r['id'] == order.id).firstOrNull;
        if (row == null) {
          if (delta.items.any(
            (i) => i.kind == kind && i.id == order.id && i.after == null,
          )) {
            continue;
          }
          return null;
        }
        final origin = kind == 'boards' ? null : row['date'] as String;
        final from = scopes[origin]!;
        final index = from.indexOf(row);
        if (!draft && order.checkPosition) {
          if (kind == 'weeklyPlacements' && origin != order.originDate) {
            return null;
          }
          final previous = from.indexWhere((r) => r['id'] == order.previousId);
          final following = from.indexWhere(
            (r) => r['id'] == order.followingId,
          );
          if (previous >= index && previous >= 0 ||
              following >= 0 && following <= index) {
            return null;
          }
        }
        from.remove(row);
        final target = scopes.putIfAbsent(order.date, () => []);
        final anchor = order.successors
            .where((id) => target.any((r) => r['id'] == id))
            .firstOrNull;
        target.insert(
          anchor == null
              ? target.length
              : target.indexWhere((r) => r['id'] == anchor),
          row,
        );
        if (kind == 'weeklyPlacements') row['date'] = order.date;
      }
      for (final rows in scopes.values) {
        for (var i = 0; i < rows.length; i++) {
          rows[i][field] = i;
        }
      }
      data[kind] = all;
    }
    final result = WorkspaceSnapshot.fromJson(data);
    return draft ||
            !validate ||
            WorkspaceLimits.validate(
                  result,
                  previous: base,
                  importedBoardIds: importedBoardIds,
                ) ==
                null
        ? result
        : null;
  }
}

class WorkspaceOrder {
  final String kind;
  final String id;
  final String? date;
  final List<String> successors;
  final bool checkPosition;
  final String? previousId, followingId, originDate;
  const WorkspaceOrder(
    this.kind,
    this.id,
    this.date,
    this.successors, {
    this.checkPosition = false,
    this.previousId,
    this.followingId,
    this.originDate,
  });
  Map<String, dynamic> toJson() => {
    'kind': kind,
    'id': id,
    'date': date,
    'successors': successors,
    'checkPosition': checkPosition,
    'previousId': previousId,
    'followingId': followingId,
    'originDate': originDate,
  };
  factory WorkspaceOrder.fromJson(Map<String, dynamic> json) {
    if (!['boards', 'weeklyPlacements'].contains(json['kind']) ||
        json['id'] is! String ||
        json['successors'] is! List ||
        (json['successors'] as List).length >
            WorkspaceLimits.weeklyPlacements) {
      throw const FormatException('Invalid ordering command');
    }
    return WorkspaceOrder(
      json['kind'] as String,
      json['id'] as String,
      json['date'] as String?,
      List<String>.from(json['successors'] as List),
      checkPosition: json['checkPosition'] as bool? ?? false,
      previousId: json['previousId'] as String?,
      followingId: json['followingId'] as String?,
      originDate: json['originDate'] as String?,
    );
  }
}
