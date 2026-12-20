import 'dart:convert';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:microplanner/core/constants/app_constants.dart';
import 'package:microplanner/core/data/api_client.dart';
import 'package:microplanner/core/data/workspace_delta.dart';
import 'package:microplanner/core/data/workspace_snapshot.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_actions.dart';
import 'package:microplanner/features/weekly_plan/data/weekly_plan.dart';
import 'support/continuous_rig.dart';
import 'support/fakes.dart';

// The oracle owns simple maps/lists; it does not call production reducers,
// completion propagation, delta replay or ordering algorithms.
class _Model {
  final tasks = <String, Map<String, dynamic>>{};
  final items = <String, Map<String, dynamic>>{};
  final placements = <String, Map<String, dynamic>>{};
  final days = <String, List<String>>{};
  bool propagate = true;
  Map<String, dynamic> content(String id) {
    final item = items[id]!;
    final source = tasks[item['task']];
    return {
      ...item,
      if (source != null) ...source,
      'color': item['color'] ?? (source == null ? 0xff000000 : 0xff7986cb),
    };
  }

  Map<String, dynamic> digest() => {
    'tasks': tasks,
    'items': {for (final id in items.keys) id: content(id)},
    'placements': placements,
    'days': {
      for (final e in days.entries)
        if (e.value.isNotEmpty) e.key: e.value,
    },
    'propagate': propagate,
  };
}

Map<String, dynamic> _digest(WorkspaceSnapshot s) {
  final tasks = {
    for (final t in s.tasks)
      t.id: {
        'name': t.name,
        'description': t.description,
        'priority': t.priorityIndex,
        'completed': t.isCompleted,
      },
  };
  final items = {
    for (final i in s.weeklyItems)
      i.id: {
        'task': i.taskId,
        'name': i.name,
        'description': i.description,
        'priority': i.priorityIndex,
        'completed': i.isCompleted,
        if (tasks[i.taskId] != null) ...tasks[i.taskId]!,
        'color': i.textColor ?? (i.taskId == null ? 0xff000000 : 0xff7986cb),
      },
  };
  final days = <String, List<String>>{};
  final sorted = [...s.weeklyPlacements]
    ..sort((a, b) => a.position.compareTo(b.position));
  for (final p in sorted) {
    days.putIfAbsent(p.date, () => []).add(p.id);
  }
  return {
    'tasks': tasks,
    'items': items,
    'placements': {
      for (final p in s.weeklyPlacements)
        p.id: {'item': p.itemId, 'date': p.date, 'completed': p.isCompleted},
    },
    'days': days,
    'propagate': s.weeklyPreferences.completeLinkedItems,
  };
}

void main() {
  for (final seed in [1700, 1701, 1702]) {
    test(
      'mixed reference model seed $seed survives rejection, lost response and restart',
      () async {
        final random = Random(seed);
        final model = _Model();
        var rig = Rig(
          snapshot('Board').upgraded().copyWith(
            schemaVersion: 5,
            tasks: [task('t0'), task('t1')],
          ),
        );
        for (final id in ['t0', 't1']) {
          model.tasks[id] = {
            'name': id,
            'description': null,
            'priority': 0,
            'completed': false,
          };
        }
        await rig.start(online: false);
        var serial = 0;
        const dates = ['2030-01-01', '2030-01-02', '2030-01-09'];
        String pick(Iterable<String> values) =>
            values.elementAt(random.nextInt(values.length));
        void check(WorkspaceSnapshot s, String stage) =>
            expect(_digest(s), model.digest(), reason: '$seed $stage');
        for (var step = 0; step < 80; step++) {
          final action = random.nextInt(10);
          final id = 's${serial++}';
          late WorkspaceSnapshot Function(WorkspaceSnapshot) reduce;
          if (action == 0 || model.placements.isEmpty) {
            final linked = random.nextBool();
            final source = linked ? pick(model.tasks.keys) : null;
            final existing = linked
                ? model.items.entries
                      .where((e) => e.value['task'] == source)
                      .firstOrNull
                      ?.key
                : null;
            final itemId = existing ?? 'i$id';
            if (existing == null) {
              model.items[itemId] = {
                'task': source,
                'name': source ?? id,
                'description': null,
                'priority': source == null
                    ? null
                    : model.tasks[source]!['priority'],
                'color': null,
                'completed': false,
              };
            }
            final day = pick(dates);
            final complete =
                source != null &&
                model.tasks[source]!['completed'] == true &&
                model.propagate;
            model.placements[id] = {
              'item': itemId,
              'date': day,
              'completed': complete,
            };
            model.days.putIfAbsent(day, () => []).add(id);
            reduce = (s) => WeeklyData.order(
              s.copyWith(
                weeklyItems: [
                  ...s.weeklyItems,
                  if (existing == null)
                    source == null
                        ? WeeklyItem(id: itemId, name: id)
                        : WeeklyItem.fromTask(
                            itemId,
                            s.tasks.firstWhere((t) => t.id == source),
                          ),
                ],
              ),
              {
                day: [
                  ...WeeklyData.day(s, day),
                  WeeklyPlacement(
                    id: id,
                    itemId: itemId,
                    date: day,
                    position: 0,
                    isCompleted: complete,
                  ),
                ],
              },
            );
          } else if (action == 1 || action == 8) {
            final t = pick(model.tasks.keys);
            final value = action == 1 ? 'Name $id' : null;
            final priority = random.nextInt(3);
            if (value != null) {
              model.tasks[t]!['name'] = value;
            } else {
              model.tasks[t]!['priority'] = priority;
            }
            reduce = (s) => s.copyWith(
              tasks: [
                for (final row in s.tasks)
                  row.id != t
                      ? row
                      : row.copyWith(
                          name: value ?? row.name,
                          priority: value == null
                              ? TaskPriority.values[priority]
                              : row.priority,
                        ),
              ],
            );
          } else if (action == 2) {
            final t = pick(model.tasks.keys);
            final complete = !(model.tasks[t]!['completed'] as bool);
            model.tasks[t]!['completed'] = complete;
            if (complete && model.propagate) {
              for (final p in model.placements.values) {
                if (model.items[p['item']]!['task'] == t) p['completed'] = true;
              }
            }
            reduce = (s) => s.copyWith(
              tasks: [
                for (final row in s.tasks)
                  row.id == t ? row.copyWith(isCompleted: complete) : row,
              ],
            );
          } else if (action == 3) {
            final p = pick(model.placements.keys);
            final original = model.placements[p]!;
            final linked = random.nextBool();
            final oldId = original['item'] as String;
            final itemId = linked ? oldId : 'i$id';
            if (!linked) {
              model.items[itemId] = {...model.content(oldId), 'task': null};
            }
            model.placements[id] = {...original, 'item': itemId};
            final list = model.days[original['date']]!;
            list.insert(list.indexOf(p) + 1, id);
            reduce = (s) => WeeklyData.duplicate(
              s,
              p,
              linked,
              newItemId: itemId,
              newPlacementId: id,
            )!;
          } else if (action == 4) {
            final p = pick(model.placements.keys);
            final target = pick(dates);
            final row = model.placements[p]!;
            final source = row['date'] as String;
            final candidates = model.days
                .putIfAbsent(target, () => [])
                .where((x) => x != p)
                .toList();
            final beforeId = candidates.isNotEmpty && random.nextBool()
                ? pick(candidates)
                : null;
            model.days[source]!.remove(p);
            final list = model.days[target]!;
            list.insert(
              beforeId == null ? list.length : list.indexOf(beforeId),
              p,
            );
            row['date'] = target;
            reduce = (s) => WeeklyData.move(s, p, target, beforeId: beforeId)!;
          } else if (action == 5) {
            final p = pick(model.placements.keys);
            final complete = !(model.placements[p]!['completed'] as bool);
            model.placements[p]!['completed'] = complete;
            reduce = (s) => s.copyWith(
              weeklyPlacements: [
                for (final row in s.weeklyPlacements)
                  row.id == p ? row.copyWith(isCompleted: complete) : row,
              ],
            );
          } else if (action == 6) {
            final p = pick(model.placements.keys);
            final row = model.placements.remove(p)!;
            model.days[row['date']]!.remove(p);
            if (!model.placements.values.any((v) => v['item'] == row['item'])) {
              model.items.remove(row['item']);
            }
            reduce = (s) => WeeklyData.remove(s, p)!;
          } else if (action == 7) {
            model.propagate = !model.propagate;
            final value = model.propagate;
            reduce = (s) => s.copyWith(
              weeklyPreferences: s.weeklyPreferences.copyWith(
                completeLinkedItems: value,
              ),
            );
          } else {
            final itemId = pick(model.items.keys);
            final item = model.items[itemId]!;
            final source = item['task'] as String?;
            final description = 'Description $id';
            if (source != null) {
              model.tasks[source]!['description'] = description;
            } else {
              item['description'] = description;
            }
            reduce = (s) => s.copyWith(
              tasks: [
                for (final t in s.tasks)
                  t.id == source ? t.copyWith(description: description) : t,
              ],
              weeklyItems: [
                for (final i in s.weeklyItems)
                  i.id == itemId && source == null
                      ? i.copyWith(description: description)
                      : i,
              ],
            );
          }
          final before = rig.queue.projected;
          final next = reduce(before);
          if (WorkspaceDelta.between(before, next).items.isNotEmpty) {
            expect(
              await rig.change(reduce).accepted,
              isTrue,
              reason: '$seed step $step action $action: ${rig.queue.rejection}',
            );
          }
          check(rig.queue.projected, 'step $step');
          if (step == 39) {
            final journal = rig.journal;
            final cloud = rig.cloud;
            rig.queue.dispose();
            rig = Rig(cloud, journal: journal);
            await rig.start(online: false);
            check(rig.queue.projected, 'restart');
          }
        }
        var calls = 0;
        final receipts = <String, WorkspaceSnapshot>{};
        final bodies = <String, String>{};
        rig.intercept = (body) async {
          final id = body['operationId'] as String;
          if (receipts.containsKey(id)) {
            expect(
              jsonEncode(body),
              bodies[id],
              reason: 'uncertain retry is immutable',
            );
            return receipts[id]!;
          }
          calls++;
          if (calls == 3) {
            throw const ApiException(400, 'validation', 'Injected rejection');
          }
          final result = rig.cloud = WorkspaceSnapshot.fromJson({
            ...body['data'] as Map,
            'revision': (body['revision'] as int) + 1,
          });
          receipts[id] = result;
          bodies[id] = jsonEncode(body);
          if (calls == 6) {
            throw const ApiException(
              0,
              'offline',
              'Lost response after commit',
            );
          }
          return result;
        };
        rig.queue.updateConfirmed(rig.cloud, online: true);
        await rig.queue.idle;
        check(rig.queue.projected, 'after fault');
        // Reconcile the unknown receipt before explicitly reviewing rejected groups.
        rig.queue.updateConfirmed(rig.cloud, online: true);
        await rig.queue.idle;
        for (
          var attempts = 0;
          rig.queue.operations.isNotEmpty && attempts < 20;
          attempts++
        ) {
          final failed = rig.queue.operations
              .where((o) => o.failure != null)
              .firstOrNull;
          expect(
            failed,
            isNotNull,
            reason: 'all remaining commands have a recovery path',
          );
          final recovery = rig.queue.resolveFailure(failed!.id);
          final recovered = await recovery;
          expect(
            recovered,
            isTrue,
            reason:
                'resolve ${failed.failureCode}: ${failed.failure}, group ${rig.queue.recoveryGroup(failed.id).map((o) => o.id).toList()}',
          );
          await rig.queue.idle;
          check(rig.queue.projected, 'recovery $attempts');
        }
        expect(rig.queue.operations, isEmpty);
        check(rig.cloud, 'final cloud');
        expect(calls, greaterThan(6));
        rig.queue.dispose();
      },
    );
  }
}
