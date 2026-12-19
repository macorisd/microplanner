import 'dart:async';
import 'package:flutter/animation.dart';
import '../../../core/data/workspace_operation.dart';
import '../../../core/data/workspace_delta.dart';
import '../../../core/data/workspace_snapshot.dart';
import '../../../core/theme/app_motion.dart';
import '../data/models/task.dart';

enum TaskColumnKind { completed, late, upcoming }

enum TaskTransitionPhase {
  source,
  destination,
  rollback,
  creating,
  editing,
  creationFinish,
}

typedef TaskTransitionCarry = ({
  TaskColumnKind? target,
  DateTime started,
  DateTime destinationAt,
  DateTime capturedAt,
  TaskTransitionPhase phase,
  List<TaskTransitionLayer> layers,
  double strike,
});

class TaskTransitionLayer {
  final TaskColumnKind? target;
  final double strength;
  final DateTime started, at;
  const TaskTransitionLayer(this.target, this.strength, this.started, this.at);
}

class TaskTransition {
  final String id;
  final String? operationId;
  final Task? before;
  Task? after;
  final TaskColumnKind? from;
  TaskColumnKind? to;
  final DateTime started;
  final TaskTransitionCarry? carry;
  TaskTransitionPhase phase;
  DateTime phaseAt;
  bool confirmed;
  bool failed = false;

  TaskTransition({
    required this.id,
    required this.operationId,
    required this.before,
    required this.after,
    required this.from,
    required this.to,
    required this.started,
    required this.phase,
    this.carry,
    this.confirmed = false,
  }) : phaseAt = started;
}

/// Tracks transitions independently of rendered rows, scroll position and page.
class TaskTransitions {
  static const baseDuration = Duration(seconds: 1);
  static const settleDuration = Duration(seconds: 1);
  static const destinationDuration = Duration(milliseconds: 2500);
  static const destinationHoldDuration = Duration(milliseconds: 1500);
  static const standaloneDuration = Duration(milliseconds: 2500);
  final DateTime Function() now;
  final void Function() changed;
  final Map<String, TaskTransition> _items = {};
  Map<String, Task> _previous = {};
  DateTime? _previousAt;
  String? _owner;
  Timer? _timer;
  bool _syncing = false;
  DateTime? _noticeClearedAt;
  int revision = 0;

  TaskTransitions({required this.now, required this.changed});
  TaskTransition? operator [](String id) => _items[id];
  // Animation phases never own the logical task or prevent another action.
  bool locked(String id) => false;

  static bool _arrived(TaskTransitionPhase phase) =>
      phase == TaskTransitionPhase.destination ||
      phase == TaskTransitionPhase.creationFinish;

  static DateTime _creationFadeAt(TaskTransition t) {
    final hold = t.started.add(standaloneDuration - settleDuration);
    return t.phaseAt.isAfter(hold) ? t.phaseAt : hold;
  }

  static Duration _sourceMinimum(TaskTransition t) =>
      t.before == null || t.after == null
      ? (t.failed ? standaloneDuration - settleDuration : standaloneDuration)
      : baseDuration;

  static double _fraction(Duration elapsed, Duration total) =>
      (elapsed.inMicroseconds / total.inMicroseconds).clamp(0.0, 1.0);

  static bool blendsCarry(TaskTransitionPhase phase) =>
      phase == TaskTransitionPhase.source ||
      phase == TaskTransitionPhase.editing ||
      phase == TaskTransitionPhase.creating;

  static double strengthAt(
    TaskTransitionPhase phase,
    DateTime started,
    DateTime phaseAt,
    DateTime at,
  ) {
    final base = Curves.easeOutCubic.transform(
      _fraction(at.difference(started), baseDuration),
    );
    if (blendsCarry(phase)) return base;
    if (phase == TaskTransitionPhase.destination) {
      return 1 -
          Curves.easeOutCubic.transform(
            _fraction(
              at.difference(phaseAt) - destinationHoldDuration,
              destinationDuration - destinationHoldDuration,
            ),
          );
    }
    if (phase == TaskTransitionPhase.creationFinish) {
      final hold = started.add(standaloneDuration - settleDuration);
      final fadeAt = phaseAt.isAfter(hold) ? phaseAt : hold;
      return base *
          (1 -
              Curves.easeOutCubic.transform(
                _fraction(at.difference(fadeAt), settleDuration),
              ));
    }
    final initial = phase == TaskTransitionPhase.rollback
        ? Curves.easeOutCubic.transform(
            _fraction(phaseAt.difference(started), baseDuration),
          )
        : 1.0;
    return initial *
        (1 -
            Curves.easeOutCubic.transform(
              _fraction(at.difference(phaseAt), settleDuration),
            ));
  }

  static double strikeAt(
    TaskTransitionPhase phase,
    bool beforeCompleted,
    bool afterCompleted,
    DateTime started,
    DateTime phaseAt,
    DateTime at, {
    double? initialStrike,
  }) {
    final from = initialStrike ?? (beforeCompleted ? 1.0 : 0.0);
    final to = afterCompleted ? 1.0 : 0.0;
    if (_arrived(phase) || phase == TaskTransitionPhase.creating) return to;
    final progress = Curves.easeInOutCubic.transform(
      _fraction(at.difference(started), baseDuration),
    );
    if (phase == TaskTransitionPhase.source ||
        phase == TaskTransitionPhase.editing) {
      return from + (to - from) * progress;
    }
    final failedAt = Curves.easeInOutCubic.transform(
      _fraction(phaseAt.difference(started), baseDuration),
    );
    final reverse = Curves.easeInOutCubic.transform(
      _fraction(at.difference(phaseAt), settleDuration),
    );
    return (from + (to - from) * failedAt) * (1 - reverse) + from * reverse;
  }

  TaskTransitionCarry? _carry(TaskTransition? previous, DateTime time) {
    if (previous == null || previous.after == null) return null;
    final strength = strengthAt(
      previous.phase,
      previous.started,
      previous.phaseAt,
      time,
    );
    var layers = <TaskTransitionLayer>[
      if (blendsCarry(previous.phase))
        for (final layer in previous.carry?.layers ?? <TaskTransitionLayer>[])
          if (layer.strength * (1 - strength) > 0.0001)
            TaskTransitionLayer(
              layer.target,
              layer.strength * (1 - strength),
              layer.started,
              layer.at,
            ),
      if (strength > 0.0001)
        TaskTransitionLayer(previous.to, strength, previous.started, time),
    ];
    // Human interactions retain the exact composite. Bound adversarial bursts
    // by summarizing only the oldest layers of the same tint.
    if (layers.length > 64) {
      final tail = layers.sublist(0, layers.length - 60);
      final summary = <TaskColumnKind?, TaskTransitionLayer>{};
      for (final layer in tail) {
        final old = summary[layer.target];
        summary[layer.target] = TaskTransitionLayer(
          layer.target,
          (old?.strength ?? 0) + layer.strength,
          layer.started,
          layer.at,
        );
      }
      layers = [...summary.values, ...layers.sublist(layers.length - 60)];
    }
    return (
      target: previous.to,
      started: previous.started,
      destinationAt: previous.phaseAt,
      capturedAt: time,
      phase: previous.phase,
      layers: List.unmodifiable(layers),
      strike: strikeAt(
        previous.phase,
        previous.before?.isCompleted ?? false,
        previous.after?.isCompleted ?? false,
        previous.started,
        previous.phaseAt,
        time,
        initialStrike: previous.carry?.strike,
      ),
    );
  }

  void seed(String owner, List<Task> tasks, DateTime seenAt) {
    _timer?.cancel();
    _items.clear();
    _owner = owner;
    _previous = {for (final task in tasks) task.id: task};
    _previousAt = seenAt;
    revision++;
  }

  static TaskColumnKind column(Task task, DateTime at) => task.isCompleted
      ? TaskColumnKind.completed
      : at.isAfter(task.deadline)
      ? TaskColumnKind.late
      : TaskColumnKind.upcoming;

  static Task? _read(Map<String, dynamic>? row) {
    if (row == null) return null;
    try {
      // Delta rows do not carry the workspace schema. A task row with typeId
      // is already current; decoding it as legacy would overwrite that ID from
      // typeIndex, which is intentionally unassigned for board-specific types.
      return WorkspaceSnapshot.fromJson({
        'schemaVersion': row.containsKey('typeId') ? 2 : 1,
        'boards': [],
        'subjects': [],
        'tasks': [row],
      }).tasks.single;
    } catch (_) {
      return null;
    }
  }

  void update(
    String? owner,
    List<Task> tasks,
    List<WorkspaceOperation> operations, {
    bool syncing = false,
    List<Task>? workingTasks,
  }) {
    final time = now();
    if (_syncing && !syncing) {
      // The notice has an outgoing animation after the network queue drains.
      _noticeClearedAt = time.add(AppMotion.fast);
    } else if (syncing) {
      _noticeClearedAt = null;
    }
    _syncing = syncing;
    if (_owner != owner) {
      _timer?.cancel();
      _items.clear();
      _previous = {};
      _previousAt = null;
      _owner = owner;
      revision++;
    }
    final current = {for (final task in workingTasks ?? tasks) task.id: task};
    final byOperation = {
      for (final operation in operations) operation.id: operation,
    };
    final taskOperations = <String>{};
    final latest = <String, (WorkspaceOperation, WorkspaceDeltaItem)>{};
    for (final operation in operations) {
      for (final item in operation.delta.items.where(
        (item) => item.kind == 'tasks',
      )) {
        latest[item.id] = (operation, item);
      }
    }
    for (final pair in latest.values) {
      final operation = pair.$1;
      final item = pair.$2;
      taskOperations.add(item.id);
      final previous = _items[item.id];
      if (operation.failure != null || previous?.operationId == operation.id) {
        continue;
      }
      final before = item.before == null
          ? null
          : previous?.phase == TaskTransitionPhase.source
          ? previous!.before
          : _previous[item.id] ?? _read(item.before);
      // A stale editor's unchanged deadline/type is not part of its command.
      // Geometry follows the applied working target, never the raw form row.
      final after = workingTasks == null ? _read(item.after) : current[item.id];
      final from = before == null ? null : column(before, time);
      final to = after == null ? null : column(after, time);
      final sameColumnEdit =
          before != null &&
          after != null &&
          from == to &&
          before.boardId == after.boardId;
      _items[item.id] = TaskTransition(
        id: item.id,
        operationId: operation.id,
        before: before,
        after: after,
        from: from,
        to: to,
        started: time,
        carry: _carry(previous, time),
        phase: before == null
            ? TaskTransitionPhase.creating
            : sameColumnEdit
            ? TaskTransitionPhase.editing
            : TaskTransitionPhase.source,
      );
      revision++;
    }
    for (final transition in _items.values.toList()) {
      if (transition.operationId == null) continue;
      final operation = byOperation[transition.operationId];
      if (operation?.failure != null && !transition.failed) {
        transition.failed = true;
        revision++;
      } else if ((operation == null || operation.settled) &&
          !transition.confirmed &&
          !transition.failed &&
          transition.phase != TaskTransitionPhase.rollback) {
        transition.confirmed = true;
        // A receipt retry can return a newer workspace than the original
        // response; present the authoritative state, not a stale target.
        transition.after = current[transition.id];
        transition.to = transition.after == null
            ? null
            : column(transition.after!, time);
        revision++;
      }
    }
    // Changes from a refresh or elapsed deadline have no request to await.
    if (_previousAt != null) {
      for (final entry in _previous.entries) {
        final old = entry.value;
        final next = current[entry.key];
        if (_items.containsKey(entry.key) ||
            taskOperations.contains(entry.key)) {
          continue;
        }
        final from = column(old, _previousAt!);
        final to = next == null ? null : column(next, time);
        if (next == null || from != to || old.boardId != next.boardId) {
          _items[entry.key] = TaskTransition(
            id: entry.key,
            operationId: null,
            before: old,
            after: next,
            from: from,
            to: to,
            started: time,
            carry: _carry(_items[entry.key], time),
            phase: TaskTransitionPhase.source,
            confirmed: true,
          );
          revision++;
        }
      }
    }
    _previous = current;
    _previousAt = time;
    _advance(time);
  }

  void _advance(DateTime time) {
    final noticeFinished =
        !_syncing &&
        (_noticeClearedAt == null || !time.isBefore(_noticeClearedAt!));
    for (final entry in _items.entries.toList()) {
      final t = entry.value;
      final elapsed = time.difference(t.phaseAt);
      final standalone =
          t.operationId != null &&
          (t.before == null ||
              t.after == null ||
              t.phase == TaskTransitionPhase.editing);
      if (standalone && (t.confirmed || t.failed)) {
        _items.remove(entry.key);
        revision++;
      } else if (t.phase == TaskTransitionPhase.rollback &&
          elapsed >= settleDuration) {
        _items.remove(entry.key);
        revision++;
      } else if (t.phase == TaskTransitionPhase.creationFinish &&
          !time.isBefore(_creationFadeAt(t).add(settleDuration))) {
        _items.remove(entry.key);
        revision++;
      } else if ((t.phase == TaskTransitionPhase.source ||
              t.phase == TaskTransitionPhase.creating) &&
          (t.failed || (t.confirmed && noticeFinished)) &&
          ((!t.failed &&
                  t.phase == TaskTransitionPhase.creating &&
                  t.after != null) ||
              time.difference(t.started) >= _sourceMinimum(t))) {
        if (t.failed) {
          _items.remove(entry.key);
          revision++;
        } else if (t.after == null) {
          _items.remove(entry.key);
          revision++;
        } else {
          t.phase = t.before == null
              ? TaskTransitionPhase.creationFinish
              : TaskTransitionPhase.destination;
          t.phaseAt = time;
          revision++;
        }
      } else if (t.phase == TaskTransitionPhase.destination &&
          elapsed >= destinationDuration) {
        _items.remove(entry.key);
        revision++;
      }
    }
    _timer?.cancel();
    Duration? next;
    for (final t in _items.values) {
      DateTime? deadline;
      if (t.phase == TaskTransitionPhase.rollback ||
          t.phase == TaskTransitionPhase.destination) {
        deadline = t.phaseAt.add(
          t.phase == TaskTransitionPhase.destination
              ? destinationDuration
              : settleDuration,
        );
      } else if (t.phase == TaskTransitionPhase.creationFinish) {
        deadline = _creationFadeAt(t).add(settleDuration);
      } else if (t.failed || (t.confirmed && !_syncing)) {
        deadline =
            !t.failed &&
                t.phase == TaskTransitionPhase.creating &&
                t.after != null
            ? time
            : t.started.add(_sourceMinimum(t));
        if (!t.failed &&
            _noticeClearedAt != null &&
            _noticeClearedAt!.isAfter(deadline)) {
          deadline = _noticeClearedAt;
        }
      }
      if (deadline == null) continue;
      final remaining = deadline.difference(time);
      final delay = remaining.isNegative ? Duration.zero : remaining;
      if (next == null || delay < next) next = delay;
    }
    if (next != null) {
      _timer = Timer(next + const Duration(milliseconds: 1), () {
        _advance(now());
        changed();
      });
    }
  }

  List<Task> present(List<Task> current) {
    return current;
  }

  TaskColumnKind displayedColumn(Task task, DateTime time) {
    final t = _items[task.id];
    if ((t?.phase == TaskTransitionPhase.source ||
            t?.phase == TaskTransitionPhase.rollback) &&
        t?.from != null) {
      return t!.from!;
    }
    return column(task, time);
  }

  void dispose() {
    _timer?.cancel();
  }
}
